import Testing
@testable import Tacto

private func ticks(_ events: [(delta: Double, momentum: Bool, ms: Double)]) -> Int {
    var ticker = ScrollTicker()
    return events.filter { ticker.feed(deltaPoints: $0.delta, momentum: $0.momentum, at: $0.ms / 1_000) }.count
}

@Test func smallDeltasAddUpToOneTick() {
    #expect(ticks((0..<12).map { (1, false, Double($0) * 10) }) == 1)
}

@Test func ticksAreSpacedByTheMinimumInterval() {
    #expect(ticks([(24, false, 0), (24, false, 10)]) == 1)
    #expect(ticks([(12, false, 0), (12, false, 40), (12, false, 80)]) == 3)
}

@Test func momentumScrollingIsSilent() {
    #expect(ticks([(50, true, 0), (50, true, 100)]) == 0)
}

@Test func scrollingUpAlsoTicks() {
    #expect(ticks([(-12, false, 0), (-12, false, 50)]) == 2)
}
