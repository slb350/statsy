import Testing
@testable import StatsyKit

@Suite("Process stream cadence")
struct TopProcessSourceTests {
    @Test("streams the local top at the cost-budgeted interval")
    func localArguments() {
        #expect(TopProcessSource.defaultInterval == 15)
        #expect(
            TopProcessSource.arguments(interval: TopProcessSource.defaultInterval) == [
                "-l", "0", "-s", "15",
                "-stats", "pid,command,cpu,mem", "-n", "9999"
            ]
        )
    }

    @Test("remote Macs keep their own 2s top cadence")
    func remoteMacArguments() {
        #expect(RemotePlatform.macOS.topCommand.contains(" -s 2 "))
    }
}
