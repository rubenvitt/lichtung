import Foundation
@testable import LichtungKit
import Testing

@Suite("Überschneidungen beim Eintragen (Spec 2026-12-24 §4.3)")
struct QuickEntryConflictTests {
    typealias L = LayoutFixtures

    func at(_ d: Int, _ h: Int, _ m: Int = 0) -> Date { L.day(d).date(hour: h, minute: m, in: L.cal) }

    let day = [
        L.timed("Laufen", 22, 7, to: 7, 45), L.timed("Austausch", 22, 11, to: 12),
        L.timed("Abschluss Werkstatt", 22, 14, to: 15), L.timed("Kurzer Anruf", 22, 15, 30, to: 16),
    ]

    @Test func oneConflictWithSuggestions() {
        let result = QuickEntryConflicts.check(start: at(22, 14), end: at(22, 15), occurrences: day, calendar: L.cal, now: at(21, 9))
        #expect(result.message == "Überschneidet sich mit Abschluss Werkstatt, 14:00 bis 15:00.")
        #expect(result.conflicts.map(\.title) == ["Abschluss Werkstatt"])
        #expect(result.suggestions == [at(22, 12), at(22, 12, 30), at(22, 13), at(22, 16)])
    }

    @Test func twoConflicts() {
        let result = QuickEntryConflicts.check(start: at(22, 14, 30), end: at(22, 15, 45), occurrences: day, calendar: L.cal, now: at(21, 9))
        #expect(result.message == "Überschneidet sich mit 2 Terminen.")
    }

    @Test func noConflict() {
        let result = QuickEntryConflicts.check(start: at(22, 9), end: at(22, 10), occurrences: day, calendar: L.cal, now: at(21, 9))
        #expect(result == .none)
    }

    @Test func freeAndCancelledDoNotConflict() {
        var free = L.timed("Frei", 22, 9, to: 10)
        free.details.availability = .free
        var cancelled = L.timed("Abgesagt", 22, 9, to: 10)
        cancelled.details.status = .cancelled
        let result = QuickEntryConflicts.check(start: at(22, 9), end: at(22, 10), occurrences: [free, cancelled], calendar: L.cal, now: at(21, 9))
        #expect(result.conflicts.isEmpty)
    }

    @Test func fullDayFallsBackToNextWorkday() {
        // Fr 23. ist voll, Sa und So zählen nicht: Vorschlag Mo 26., 07:00.
        let full = [L.timed("Messe", 23, 7, to: 22)]
        let result = QuickEntryConflicts.check(start: at(23, 10), end: at(23, 11), occurrences: full, calendar: L.cal, now: at(22, 9))
        #expect(result.suggestions == [at(26, 7)])
    }
}
