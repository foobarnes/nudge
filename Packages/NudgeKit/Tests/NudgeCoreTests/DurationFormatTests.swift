@testable import NudgeCore
import Testing

@Suite struct DurationFormatTests {
    @Test func compact() {
        #expect(DurationFormat.compact(15_120) == "4h 12m")
        #expect(DurationFormat.compact(183_600) == "2d 3h")
        #expect(DurationFormat.compact(30) == "<1m")
    }

    /// Rounds down, so "4h" appears exactly when the 4h amber threshold is crossed.
    @Test func rounded() {
        #expect(DurationFormat.rounded(30) == "<1m")
        #expect(DurationFormat.rounded(2_880) == "48m")
        #expect(DurationFormat.rounded(10_080) == "2h")       // 2h 48m
        #expect(DurationFormat.rounded(14_399) == "3h")       // 3h 59m 59s
        #expect(DurationFormat.rounded(14_400) == "4h")
        #expect(DurationFormat.rounded(86_400) == "24h")
        #expect(DurationFormat.rounded(126_000) == "35h")     // 1d 11h
        #expect(DurationFormat.rounded(172_799) == "47h")
        #expect(DurationFormat.rounded(172_800) == "2d")
        #expect(DurationFormat.rounded(255_600) == "2d")      // 2d 23h
        #expect(DurationFormat.rounded(-5) == "<1m")
    }

    @Test func style() {
        #expect(DurationFormat.string(10_080, .exact) == "2h 48m")
        #expect(DurationFormat.string(10_080, .rounded) == "2h")
    }

    @Test func clock() {
        #expect(DurationFormat.clock(15_127) == "4:12:07")
    }
}
