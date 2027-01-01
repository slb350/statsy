import Foundation
import Testing
@testable import StatsyKit

@Suite("Remote mapper — Strix")
struct RemoteMapperStrixTests {
    @Test("the APU shares RAM and reports uncapped power and a single temperature")
    func sharedGPU() throws {
        let snapshot = FleetFixture.strix.snapshot()
        #expect(snapshot.machine.usesGTT)
        #expect(snapshot.cpu.cores.count == 32)
        #expect(snapshot.storage.volumes.map(\.name) == ["Root"])
        #expect(snapshot.services.endpoints.map(\.name) == ["audio", "trellis"])
        #expect(snapshot.gpus.count == 1)
        let gpu = try #require(snapshot.gpus.first)
        #expect(gpu.memoryLabel == "GTT")
        #expect(gpu.memoryUsed == 95_399_182_336)
        #expect(gpu.watts == 6.062)
        #expect(gpu.wattLimit == 0)
        #expect(snapshot.thermal[.gpu]?.count == 1)
        #expect(snapshot.thermal[.gpu]?.average == 35)
        let memory = snapshot.memory
        #expect(memory.gpuShared == gpu.memoryUsed)
        #expect(memory.inUse == memory.active + memory.wired + memory.compressed + gpu.memoryUsed)
        #expect(memory.total == 134_154_534_912)
    }

    @Test("a missing capacity hides the card but keeps the host's allocation in RAM")
    func partialGPU() {
        var mapper = RemoteMapper(target: FleetFixture.strix.target)
        let metrics = mapper.metrics(from: """
        homelab_gpu_memory_used_bytes{asset_host="strix",gpu="0"} 1024
        homelab_gpu_memory_used_bytes{asset_host="other",gpu="0"} 2048
        """)
        let snapshot = mapper.snapshot(from: metrics, now: Date(), link: LinkStatus(state: .live))
        #expect(snapshot.memory.gpuShared == 1024)
        #expect(snapshot.memory.inUse == 1024)
        #expect(snapshot.gpus.isEmpty)
    }

    @Test("discrete and Apple GPUs keep their existing RAM accounting", arguments: [
        FleetFixture.homelab1, FleetFixture.macStudio
    ])
    func otherGPUs(fixture: FleetFixture) {
        let snapshot = fixture.snapshot()
        #expect(!snapshot.machine.usesGTT)
        #expect(snapshot.memory.gpuShared == 0)
    }
}
