import Foundation
@testable import LichtungKit
import Testing

@Suite("Freie Zeiten (Spec 2026-12-24 §4.1)")
struct FreeTimeTests {
    typealias L = LayoutFixtures

    func at(_ d: Int, _ h: Int, _ m: Int = 0) -> Date { L.day(d).date(hour: h, minute: m, in: L.cal) }

    @Test func gapsBetweenEvents() {
        let occ = [L.timed("Laufen", 23, 7, to: 7, 45), L.timed("Statusrunde", 23, 9, to: 10)]
        let gaps = FreeTime.gaps(occ, on: L.day(23), now: at(23, 6), calendar: L.cal)
        #expect(gaps.map(\.minutes) == [75, 720])
        #expect(gaps[0].start == at(23, 7, 45))
        #expect(gaps[1].isOpenEnded)
        #expect(FreeTime.label(gaps[0], calendar: L.cal) == "75 Minuten frei")
        #expect(FreeTime.label(gaps[1], calendar: L.cal) == "Ab 10:00 frei")
    }

    @Test func todayStartsAtNow() {
        let occ = [L.timed("Sport", 23, 11, to: 11, 45), L.timed("Workshop", 23, 13, to: 15)]
        let gaps = FreeTime.gaps(occ, on: L.day(23), now: at(23, 10, 29), calendar: L.cal)
        #expect(gaps.first?.start == at(23, 10, 29))
        #expect(gaps.first?.startsNow == true)
        #expect(gaps.first.map { FreeTime.label($0, calendar: L.cal) } == "Frei bis 11:00")
        #expect(gaps.map(\.minutes) == [31, 75, 420])
    }

    @Test func shortGapsDropped() {
        let occ = [L.timed("A", 23, 9, to: 10), L.timed("B", 23, 10, 25, to: 22)]
        let gaps = FreeTime.gaps(occ, on: L.day(23), now: at(23, 0), calendar: L.cal)
        #expect(gaps.map(\.minutes) == [120])
    }

    @Test func freeAndCancelledDoNotBlock() {
        var free = L.timed("Frei", 23, 8, to: 20)
        free.details.availability = .free
        var cancelled = L.timed("Abgesagt", 23, 8, to: 20)
        cancelled.details.status = .cancelled
        let gaps = FreeTime.gaps([free, cancelled, L.allDay("Urlaub", 23)], on: L.day(23), now: at(23, 0), calendar: L.cal)
        #expect(gaps.map(\.minutes) == [900])
    }

    @Test func pastDayAndLateEveningHaveNoGaps() {
        #expect(FreeTime.gaps([], on: L.day(22), now: at(23, 9), calendar: L.cal).isEmpty)
        #expect(FreeTime.gaps([], on: L.day(23), now: at(23, 22, 30), calendar: L.cal).isEmpty)
    }

    @Test func overnightEventBlocksMorning() {
        let occ = [L.timed("Nachtdienst", 22, 22, to: 8, endDay: 23)]
        let gaps = FreeTime.gaps(occ, on: L.day(23), now: at(22, 12), calendar: L.cal)
        #expect(gaps.first?.start == at(23, 8))
    }

    @Test func durationTexts() {
        #expect(FreeTime.durationText(minutes: 45) == "45 Minuten frei")
        #expect(FreeTime.durationText(minutes: 60) == "1 Stunde frei")
        #expect(FreeTime.durationText(minutes: 90) == "1½ Stunden frei")
        #expect(FreeTime.durationText(minutes: 75) == "75 Minuten frei")
        #expect(FreeTime.durationText(minutes: 120) == "2 Stunden frei")
        #expect(FreeTime.durationText(minutes: 215) == "3½ Stunden frei")
        #expect(FreeTime.durationText(minutes: 150) == "2½ Stunden frei")
    }
}
