import Testing
@testable import StatsyKit

@Suite("GPU reading")
struct GPUReadingTests {
    @Test("a card without a power cap shows its draw alone, never against a limit of zero")
    func uncappedPower() {
        let gpu = GPUReading(id: 0, watts: 6)
        #expect(gpu.powerDescription == "6 W")
        #expect(gpu.powerFraction == 0)
    }
}
