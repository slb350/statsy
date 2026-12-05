import Foundation

// Sensors and discrete graphics, which arrive from two different collectors at
// two different cadences.
extension RemoteMapper {
    /// hwmon chip names that identify a sensor's cluster.
    ///
    /// Matched on the chip's driver rather than its bus path: ai-1's
    /// Threadripper reports through `k10temp` where an Intel host reports
    /// through `coretemp`, and the path differs on every board.
    /// Deliberately no `acpitz`: ai-1's ACPI zone reports a steady 16.8 °C,
    /// which is not the temperature of anything. A desktop board's ACPI zones
    /// are frequently unconnected, and three honest clusters beat four with one
    /// that lies.
    static func cluster(forChip name: String) -> SensorCluster? {
        switch name {
        case "k10temp", "coretemp", "zenpower": .cpu
        case "nvme", "drivetemp": .storage
        // An APU's graphics block. A host whose collector publishes GPU
        // temperatures has those replace it, so this is what an integrated
        // GPU with no collector stage reports through.
        case "amdgpu": .gpu
        default: nil
        }
    }

    /// Temperatures from hwmon, with the GPUs folded in from the fleet textfile.
    ///
    /// The two sources have to be joined: `node_hwmon_temp_celsius` labels a
    /// reading with an opaque chip path, and only `node_hwmon_chip_names` says
    /// what that chip is. Sensors on chips with no cluster — the wireless card,
    /// for one — are dropped rather than averaged into something unrelated.
    mutating func thermal(from metrics: MetricSet) -> (metrics: ThermalMetrics, usesCabinet: Bool) {
        // hwmon paths and their drivers do not change without a reboot, so the
        // chip-to-cluster map is resolved once instead of re-joining two
        // metrics and re-running the driver switch on every scrape.
        let clusters = cachedSensorClusters ?? Self.sensorClusters(from: metrics)
        if !clusters.isEmpty { cachedSensorClusters = clusters }
        var grouped: [SensorCluster: [Double]] = [:]

        for sample in metrics.samples("node_hwmon_temp_celsius") {
            guard let chip = sample.labels["chip"], let cluster = clusters[chip]
            else { continue }
            grouped[cluster, default: []].append(sample.value)
        }

        if target.platform == .macOS, let cpu = metrics.value(collector("cpu_temperature_celsius")) {
            grouped[.cpu] = [cpu]
        }

        let gpuTemperatures = metrics.samples(collector("gpu_temperature_celsius")).map(\.value)
        if !gpuTemperatures.isEmpty {
            grouped[.gpu] = gpuTemperatures
        }

        // A runtime-suspended Radeon has one sampler: the cabinet controller.
        // Its cached temperatures fill only clusters without direct readings.
        var usesCabinet = false
        for sample in metrics.samples(collector("cabinet_temperature_celsius")) {
            let cluster: SensorCluster?
            switch sample.labels["sensor"] {
            case "cpu": cluster = .cpu
            case "gpu": cluster = .gpu
            default: cluster = nil
            }
            if let cluster, grouped[cluster] == nil,
               ThermalCalculator.plausibleRange.contains(sample.value) {
                grouped[cluster] = [sample.value]
                usesCabinet = true
            }
        }

        // No fan telemetry: no host here publishes an hwmon fan, and strix's
        // cabinet fan is an on/off relay rather than a speed.
        return (ThermalCalculator.metrics(grouped: grouped), usesCabinet)
    }

    /// Resolves each hwmon chip path to the cluster its readings belong to.
    static func sensorClusters(from metrics: MetricSet) -> [String: SensorCluster] {
        var result: [String: SensorCluster] = [:]
        for sample in metrics.samples("node_hwmon_chip_names") {
            guard let chip = sample.labels["chip"],
                  let name = sample.labels["chip_name"],
                  let cluster = cluster(forChip: name)
            else { continue }
            result[chip] = cluster
        }
        return result
    }

    /// One reading per card, ordered by device index.
    ///
    /// The fields do not come from one query: on the amdgpu contract they
    /// are six sysfs reads, and `power_limit_watts` is absent for the whole
    /// card, not merely for one field of it. A card is therefore keyed on
    /// `memory_total_bytes` — an integer `gpu` label with a non-zero
    /// capacity — and a card missing from that series draws no card. A
    /// `used` without a `total` still raises the memory headline, because
    /// the fold in `memory(from:)` sums the `used` series label-free: the
    /// pane reports physical occupancy, the band reports cards. Deliberate;
    /// the partial case is pinned by a test.
    func gpus(from metrics: MetricSet) -> [GPUReading] {
        func field(_ name: String) -> [String: Double] {
            metrics.grouped(collector("gpu_\(name)"), by: "gpu")
        }

        let utilization = field("utilization_percent")
        let used = field("memory_used_bytes")
        let total = field("memory_total_bytes")
        let watts = field("power_watts")
        let limits = field("power_limit_watts")
        let temperatures = field("temperature_celsius")

        let memoryLabel = switch target.platform {
        case .macOS: "SHARED"
        case .linux: target.unifiedMemory ? "GTT" : "VRAM"
        }
        return total.compactMap { key, size -> GPUReading? in
            guard let index = Int(key) else { return nil }
            let capacity = Self.bytes(size)
            guard capacity > 0 else { return nil }
            return GPUReading(
                id: index,
                utilization: (utilization[key] ?? 0) / 100,
                memoryUsed: used[key].map(Self.bytes) ?? 0,
                memoryTotal: capacity,
                watts: watts[key] ?? 0,
                wattLimit: limits[key] ?? 0,
                celsius: temperatures[key] ?? 0,
                memoryLabel: memoryLabel
            )
        }
        .sorted { $0.id < $1.id }
    }
}
