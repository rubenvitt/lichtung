import Foundation
@testable import LichtungKit
import Testing

@Suite("Zeitleiste Heute (Spec 2026-12-24 §4.2)")
struct TodayTimelineTests {
    typealias L = LayoutFixtures

    func at(_ d: Int, _ h: Int, _ m: Int = 0) -> Date { L.day(d).date(hour: h, minute: m, in: L.cal) }

    func kinds(_ rows: [TimelineRow]) -> [String] {
        rows.map { row in
            switch row {
            case let .allDay(item): "ganztägig \(item.occurrence.title)"
            case let .event(item, isPast): "\(isPast ? "vorbei" : "kommt") \(item.occurrence.title)"
            case let .gap(gap): "frei \(gap.minutes)"
            case .now: "jetzt"
            }
        }
    }

    @Test func todayInterleavesGapsAndNow() {
        let occ = [
            L.allDay("Bereitschaft", 23), L.timed("Laufen", 23, 7, to: 7, 45), L.timed("Sport", 23, 11, to: 11, 45),
            L.timed("Workshop", 23, 13, to: 15), L.timed("Retro", 24, 10, to: 11),
        ]
        let sections = TodayTimeline.sections(occ, now: at(23, 10, 29), calendar: L.cal)
        #expect(sections.map(\.heading) == [nil, "Morgen, Sa 24."])
        #expect(kinds(sections[0].rows) == [
            "ganztägig Bereitschaft", "vorbei Laufen", "jetzt", "frei 31", "kommt Sport", "frei 75", "kommt Workshop", "frei 420",
        ])
        #expect(kinds(sections[1].rows) == ["kommt Retro"])
    }

    @Test func hiddenBusyTimeShortensGapsWithoutARow() {
        let occ = [L.timed("Sport", 23, 11, to: 11, 45)]
        let blocker = L.timed("Blocker", 23, 18, to: 20)
        let sections = TodayTimeline.sections(occ, busy: [blocker], now: at(23, 10, 29), calendar: L.cal)
        #expect(kinds(sections[0].rows) == ["jetzt", "frei 31", "kommt Sport", "frei 375", "frei 120"])
    }

    @Test func emptyFollowingDaysAreLeftOut() {
        let sections = TodayTimeline.sections([L.timed("Zahnarzt", 25, 14, to: 15)], now: at(23, 21, 50), calendar: L.cal)
        #expect(sections.map(\.date) == [L.day(23), L.day(25)])
        #expect(kinds(sections[0].rows) == ["jetzt"])
    }

    @Test func nextSentences() {
        let occ = [L.timed("Sport", 23, 11, to: 11, 45), L.timed("Workshop", 23, 14, to: 15)]
        #expect(TodayTimeline.next(occ, now: at(23, 10, 29), calendar: L.cal)?.sentence == "Als Nächstes, in 31 Minuten")
        #expect(TodayTimeline.next(occ, now: at(23, 11, 10), calendar: L.cal)?.sentence == "Läuft noch bis 11:45")
        #expect(TodayTimeline.next(occ, now: at(23, 12, 0), calendar: L.cal)?.sentence == "Als Nächstes, um 14:00")
        #expect(TodayTimeline.next(occ, now: at(23, 15, 0), calendar: L.cal) == nil)
    }
}
