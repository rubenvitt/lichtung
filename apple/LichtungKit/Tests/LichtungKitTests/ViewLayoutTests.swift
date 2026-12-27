import Foundation
@testable import LichtungKit
import Testing

/// Vorkommen für Layout-Tests, Oktober/November 2026 in Berlin (erfunden).
enum LayoutFixtures {
    static let tz = TimeZone(identifier: "Europe/Berlin")!
    static let cal = Calendar.lichtung(timeZone: tz)

    static func day(_ d: Int, month: Int = 10) -> LocalDate { LocalDate(year: 2026, month: month, day: d) }

    static func timed(_ id: String, _ d: Int, _ h: Int, _ m: Int = 0, to eh: Int, _ em: Int = 0, endDay: Int? = nil, month: Int = 10, calendar: String = "cal_1") -> Occurrence {
        let s = DateValue.dateTime(LocalDateTime(date: day(d, month: month), hour: h, minute: m), timeZone: "Europe/Berlin")
        let e = DateValue.dateTime(LocalDateTime(date: day(endDay ?? d, month: month), hour: eh, minute: em), timeZone: "Europe/Berlin")
        let details = EventDetails(title: id, start: s, end: e)
        return Occurrence(eventId: id, calendarId: calendar, recurrenceId: nil, details: details,
                          start: s.instant(deviceTimeZone: tz), end: e.instant(deviceTimeZone: tz), isModified: false)
    }

    static func allDay(_ id: String, _ d: Int, through last: Int? = nil, month: Int = 10, calendar: String = "cal_1") -> Occurrence {
        let s = DateValue.date(day(d, month: month))
        let e = DateValue.date(day(last ?? d, month: month).adding(days: 1))
        let details = EventDetails(title: id, start: s, end: e)
        return Occurrence(eventId: id, calendarId: calendar, recurrenceId: nil, details: details,
                          start: s.instant(deviceTimeZone: tz), end: e.instant(deviceTimeZone: tz), isModified: false)
    }
}

@Suite("Ansicht A: Liste und Tagesleiste")
struct AgendaTests {
    typealias L = LayoutFixtures
    let today = LayoutFixtures.day(23)

    @Test func groupsByDayAllDayFirst() {
        let occ = [
            L.timed("Sport", 23, 11, to: 12), L.timed("Team-Sync", 23, 9, to: 9, 30), L.allDay("Bereitschaft", 24),
            L.timed("Workshop", 24, 10, to: 11),
        ]
        let days = AgendaBuilder.days(occ, from: today, days: 4, today: today, calendar: L.cal)
        #expect(days.map(\.heading) == ["Heute, Fr 23.", "Morgen, Sa 24."])
        #expect(days[0].items.map(\.occurrence.title) == ["Team-Sync", "Sport"])
        #expect(days[0].items.map(\.timeText) == ["09:00–09:30", "11:00–12:00"])
        #expect(days[1].items.map(\.timeText) == ["ganztägig", "10:00–11:00"])
    }

    @Test func todayStaysWhenEmpty() {
        let days = AgendaBuilder.days([L.timed("Zahnarzt", 27, 14, to: 15)], from: today, days: 7, today: today, calendar: L.cal)
        #expect(days.map(\.heading) == ["Heute, Fr 23.", "Di 27. Okt."])
        #expect(days[0].items.isEmpty)
    }

    @Test func pastDaysAndEmptyAnchor() {
        // Liste mit Vorlauf: gestern ist dabei, der leere ausgewählte Tag bleibt als Sprungziel.
        let occ = [L.timed("Kino", 22, 20, to: 22), L.timed("Zahnarzt", 27, 14, to: 15)]
        let days = AgendaBuilder.days(occ, from: L.day(20), days: 10, today: today, calendar: L.cal, anchor: L.day(25))
        #expect(days.map(\.heading) == ["Gestern, Do 22.", "Heute, Fr 23.", "So 25. Okt.", "Di 27. Okt."])
        #expect(days[2].items.isEmpty)
    }

    @Test func multiDayTimedSplitsAcrossDays() {
        let shift = L.timed("Nachtschicht", 23, 22, to: 6, endDay: 24)
        let trip = L.timed("Reise", 23, 18, to: 12, endDay: 25)
        let days = AgendaBuilder.days([shift, trip], from: today, days: 3, today: today, calendar: L.cal)
        #expect(days[0].items.map(\.timeText) == ["ab 18:00", "ab 22:00"])
        #expect(days[1].items.map(\.timeText) == ["ganztägig", "bis 06:00"])
        #expect(days[1].items.map(\.span) == [.middle, .last])
        #expect(days[2].items.map(\.timeText) == ["bis 12:00"])
    }

    @Test func multiDayAllDayAppearsEachDay() {
        let days = AgendaBuilder.days([L.allDay("Urlaub", 3, through: 7, month: 11)], from: L.day(1, month: 11), days: 10,
                                      today: today, calendar: L.cal)
        #expect(days.map(\.date.day) == [3, 4, 5, 6, 7])
        #expect(days.first?.heading == "Di 3. Nov.")
    }

    @Test func occurrencesAtWindowEdges() {
        // Begann vor dem Ausschnitt, endet um Mitternacht, ohne Dauer, ganz außerhalb.
        let occ = [
            L.timed("Reise", 21, 18, to: 12, endDay: 24), L.timed("Feier", 24, 20, to: 0, endDay: 25),
            L.timed("Erinnerung", 25, 9, to: 9), L.timed("Früher", 20, 9, to: 10), L.timed("Später", 26, 9, to: 10),
        ]
        let days = AgendaBuilder.days(occ, from: today, days: 3, today: today, calendar: L.cal)
        #expect(days.map(\.date.day) == [23, 24, 25])
        #expect(days[0].items.map(\.occurrence.title) == ["Reise"])
        #expect(days[1].items.map(\.timeText) == ["bis 12:00", "20:00–00:00"])
        #expect(days[2].items.map(\.timeText) == ["09:00"])
    }

    @Test func windowGrowsUntilItFindsEvents() {
        let window = AgendaWindow(around: today)
        #expect(window.start == today.adding(days: -60))
        #expect(window.end == today.adding(days: 120))
        #expect(window.contains(today) && !window.contains(window.end))
        // Termine erst drei Schritte zurück: Die Liste wächst bis dorthin.
        let target = window.start.adding(days: -200)
        var asked: [DaySpan] = []
        let past = window.grown(.past, step: 90) { span in asked.append(span); return span.contains(target) }
        #expect(!past.exhausted)
        #expect(past.window.start == window.start.adding(days: -270))
        #expect(past.window.end == window.end)
        #expect(asked.map(\.start) == [-90, -180, -270].map { window.start.adding(days: $0) })
        // Nach vorn ohne Termine: nach `maxSteps` ist Schluss.
        let future = window.grown(.future, step: 30, maxSteps: 3) { _ in false }
        #expect(future.exhausted)
        #expect(future.window.end == window.end.adding(days: 90))
    }

    @Test func sentenceForTheRightColumn() {
        // Heute ist Fr 23. Okt.; in den nächsten sechs Tagen reicht der Wochentag.
        #expect(AgendaBuilder.sentence(L.timed("A", 23, 13, to: 15), today: today, calendar: L.cal) == "Freitag, 13:00 bis 15:00")
        #expect(AgendaBuilder.sentence(L.timed("A", 27, 9, 30, to: 10), today: today, calendar: L.cal) == "Dienstag, 09:30 bis 10:00")
        // Weiter weg oder vorbei: mit Datum.
        #expect(AgendaBuilder.sentence(L.timed("A", 22, 8, to: 9), today: today, calendar: L.cal) == "Donnerstag, 22. Okt., 08:00 bis 09:00")
        #expect(AgendaBuilder.sentence(L.timed("A", 3, 8, to: 9, month: 11), today: today, calendar: L.cal) == "Dienstag, 3. Nov., 08:00 bis 09:00")
        // Über Mitternacht: das Ende mit seinem Tag.
        #expect(AgendaBuilder.sentence(L.timed("A", 23, 22, to: 6, endDay: 24), today: today, calendar: L.cal)
            == "Freitag, 22:00 bis Samstag, 06:00")
        #expect(AgendaBuilder.sentence(L.allDay("A", 24), today: today, calendar: L.cal) == "Samstag, ganztägig")
        #expect(AgendaBuilder.sentence(L.allDay("A", 24, through: 26), today: today, calendar: L.cal) == "Samstag bis Montag, ganztägig")
    }

    @Test func nextSentenceForThePhoneHeader() {
        // Fr 23. Okt., 10:40 Uhr.
        let now = L.day(23).date(hour: 10, minute: 40, in: L.cal)
        func next(_ occ: [Occurrence], at time: Date = now) -> String {
            AgendaBuilder.nextSentence(occ, now: time, calendar: L.cal)
        }
        #expect(next([L.timed("Sport", 23, 11, to: 12)]) == "Sport beginnt in 20 Minuten")
        // Aufgerundet: nie „in 0 Minuten“, Einzahl bei einer Minute.
        #expect(next([L.timed("Sport", 23, 10, 41, to: 12)], at: now.addingTimeInterval(30)) == "Sport beginnt in 1 Minute")
        // Ab einer Stunde Abstand die Uhrzeit.
        #expect(next([L.timed("Sport", 23, 14, to: 15)]) == "Sport beginnt um 14:00")
        // Ein laufender Termin geht vor; der zuletzt begonnene ist der genauere (Rahmen 8–17 Uhr).
        #expect(next([L.timed("Arbeit", 23, 8, to: 17), L.timed("Sport", 23, 10, to: 11, 45), L.timed("C", 23, 11, to: 12)])
            == "Sport läuft bis 11:45")
        #expect(next([L.timed("Nacht", 23, 22, to: 6, endDay: 24)], at: L.day(23).date(hour: 23, minute: 0, in: L.cal))
            == "Nacht läuft bis morgen 06:00")
        // Ganztägiges, Vorbeies und Morgiges zählen nicht.
        #expect(next([L.allDay("Urlaub", 23), L.timed("A", 23, 8, to: 9), L.timed("B", 24, 9, to: 10)]) == "Heute nichts mehr")
        #expect(next([]) == "Heute nichts mehr")
        // Abgesagt zählt nicht.
        var cancelled = L.timed("Sport", 23, 11, to: 12)
        cancelled.details.status = .cancelled
        #expect(next([cancelled, L.timed("B", 23, 14, to: 15)]) == "B beginnt um 14:00")
    }

    @Test func headingOtherYearAndYesterday() {
        #expect(AgendaBuilder.heading(LocalDate(year: 2027, month: 1, day: 3), today: today) == "So 3. Jan. 2027")
        #expect(AgendaBuilder.heading(L.day(22), today: today) == "Gestern, Do 22.")
    }

    @Test func tickerShowsCalendarsAndBusyShare() {
        let occ = [
            L.timed("A", 23, 8, to: 11, calendar: "arbeit"), L.timed("B", 23, 10, to: 14, calendar: "arbeit"),
            L.timed("C", 23, 18, to: 19, calendar: "sport"), L.allDay("D", 24, calendar: "privat"),
        ]
        let t = DayTicker.days(occ, from: L.day(19), count: 7, today: today, calendar: L.cal)
        #expect(t.map(\.weekdayShort) == ["Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"])
        #expect(t[4].isToday)
        #expect(t[4].calendarIds == ["arbeit", "sport"])
        // 8–14 und 18–19 Uhr von 12 Stunden: 7/12.
        #expect(abs(t[4].busyFraction - 7.0 / 12.0) < 0.0001)
        #expect(t[5].calendarIds == ["privat"])
        #expect(t[5].busyFraction == 0)
        #expect(t[5].isWeekend && t[6].isWeekend && !t[4].isWeekend)
    }
}

@Suite("Ansicht B/C: Zeitraster")
struct TimelineLayoutTests {
    typealias L = LayoutFixtures

    @Test func singleEventPosition() {
        let b = TimelineLayout.blocks([L.timed("Sync", 23, 9, to: 9, 30)], day: L.day(23), calendar: L.cal)
        #expect(b.count == 1)
        #expect(b[0].top == 9.0 / 24.0)
        #expect(b[0].height == 0.5 / 24.0)
        #expect(b[0].columns == 1 && b[0].span == 1)
    }

    @Test func overlappingGetColumns() {
        let occ = [L.timed("A", 23, 9, to: 11), L.timed("B", 23, 10, to: 12), L.timed("C", 23, 11, to: 13), L.timed("D", 23, 14, to: 15)]
        let b = Dictionary(uniqueKeysWithValues: TimelineLayout.blocks(occ, day: L.day(23), calendar: L.cal).map { ($0.occurrence.title, $0) })
        #expect(b["A"]?.column == 0)
        #expect(b["B"]?.column == 1)
        // C beginnt, wenn A endet: Spalte 0 ist wieder frei.
        #expect(b["C"]?.column == 0)
        #expect(b["A"]?.columns == 2 && b["C"]?.columns == 2)
        #expect(b["D"]?.columns == 1)
    }

    @Test func blockSpansFreeColumnsToTheRight() {
        // A lang, B und C kurz nacheinander rechts daneben, D unter B frei.
        let occ = [L.timed("A", 23, 9, to: 12), L.timed("B", 23, 9, to: 10), L.timed("C", 23, 9, 30, to: 10, 30), L.timed("D", 23, 11, to: 11, 30)]
        let b = Dictionary(uniqueKeysWithValues: TimelineLayout.blocks(occ, day: L.day(23), calendar: L.cal).map { ($0.occurrence.title, $0) })
        #expect(b["A"]?.columns == 3)
        #expect(b["D"]?.column == 1)
        #expect(b["D"]?.span == 2)
        #expect(b["B"]?.span == 1)
    }

    @Test func shortEventsGetMinimumHeight() {
        let occ = [L.timed("A", 23, 9, to: 9, 5), L.timed("B", 23, 9, 10, to: 9, 15)]
        let b = TimelineLayout.blocks(occ, day: L.day(23), calendar: L.cal, minimumMinutes: 15)
        // Mit 15 min Mindesthöhe überschneiden sie sich und stehen nebeneinander.
        #expect(b.map(\.columns) == [2, 2])
        #expect(abs(b[0].height - 15.0 / 1440.0) < 1e-9)
    }

    @Test func clipsAtDayBordersAndAllDayIsSkipped() {
        let occ = [L.timed("Nacht", 23, 22, to: 6, endDay: 24), L.allDay("Frei", 24)]
        let b = TimelineLayout.blocks(occ, day: L.day(24), calendar: L.cal)
        #expect(b.count == 1)
        #expect(b[0].top == 0)
        #expect(b[0].continuesBefore && !b[0].continuesAfter)
        // Der 24.10. ist ein normaler Tag mit 24 Stunden.
        #expect(abs(b[0].height - 6.0 / 24.0) < 1e-9)
    }

    @Test func nowLine() {
        let now = L.day(23).date(hour: 12, minute: 0, in: L.cal)
        #expect(TimelineLayout.nowLine(now, day: L.day(23), calendar: L.cal) == 0.5)
        #expect(TimelineLayout.nowLine(now, day: L.day(24), calendar: L.cal) == nil)
    }
}

/// LIC-41: Das Raster hat immer 24 Wanduhr-Stunden, auch an Umstellungstagen.
@Suite("Zeitraster: Wanduhr-Achse an Umstellungstagen")
struct WallClockAxisTests {
    typealias L = LayoutFixtures

    struct Case: Sendable, CustomTestStringConvertible {
        var name: String
        var day: LocalDate
        var start: (Int, Int)
        var end: (Int, Int)
        /// Erwartete Lage in Minuten der Achse.
        var top: Double
        var height: Double
        var testDescription: String { name }
    }

    static func occurrence(_ day: LocalDate, _ s: (Int, Int), _ e: (Int, Int)) -> Occurrence {
        let sv = DateValue.dateTime(LocalDateTime(date: day, hour: s.0, minute: s.1), timeZone: "Europe/Berlin")
        let ev = DateValue.dateTime(LocalDateTime(date: day, hour: e.0, minute: e.1), timeZone: "Europe/Berlin")
        return Occurrence(eventId: "t", calendarId: "cal_1", recurrenceId: nil, details: EventDetails(title: "T", start: sv, end: ev),
                          start: sv.instant(deviceTimeZone: L.tz), end: ev.instant(deviceTimeZone: L.tz), isModified: false)
    }

    static let autumn = LocalDate(year: 2026, month: 10, day: 25)
    static let spring = LocalDate(year: 2027, month: 3, day: 28)
    static let normal = LocalDate(year: 2026, month: 10, day: 23)

    static let cases: [Case] = [
        Case(name: "normaler Tag 12–13", day: normal, start: (12, 0), end: (13, 0), top: 720, height: 60),
        // Akzeptanz LIC-41: 12:00 steht auf der Linie „12“.
        Case(name: "25.10. 12–13", day: autumn, start: (12, 0), end: (13, 0), top: 720, height: 60),
        Case(name: "28.3. 12–13", day: spring, start: (12, 0), end: (13, 0), top: 720, height: 60),
        // Über die doppelte Stunde: 4 echte Stunden, 3 auf der Uhr.
        Case(name: "25.10. 1–4", day: autumn, start: (1, 0), end: (4, 0), top: 60, height: 180),
        // Über die Lücke: 1 echte Stunde, 2 auf der Uhr.
        Case(name: "28.3. 1:30–3:30", day: spring, start: (1, 30), end: (3, 30), top: 90, height: 120),
        Case(name: "25.10. 23–24", day: autumn, start: (23, 0), end: (23, 59), top: 1380, height: 59),
    ]

    @Test(arguments: cases)
    func blockSitsOnWallClockLine(_ c: Case) {
        let b = TimelineLayout.blocks([Self.occurrence(c.day, c.start, c.end)], day: c.day, calendar: L.cal)
        #expect(b.count == 1)
        #expect(abs(b[0].top * 1440 - c.top) < 1e-6)
        #expect(abs(b[0].height * 1440 - c.height) < 1e-6)
    }

    @Test func nowLineOnChangeoverDays() {
        for day in [Self.autumn, Self.spring] {
            let noon = day.date(hour: 12, minute: 0, in: L.cal)
            #expect(TimelineLayout.nowLine(noon, day: day, calendar: L.cal) == 0.5)
        }
    }

    @Test func doubledHourIsCompressed() {
        let axis = WallClockAxis(day: Self.autumn, calendar: L.cal)
        // 01:00 UTC ist die Umstellung: 03:00 Sommerzeit wird 02:00 Winterzeit.
        let utc = Calendar.gregorianUTC
        let change = utc.date(from: DateComponents(year: 2026, month: 10, day: 25, hour: 1))!
        #expect(axis.minutes(at: change.addingTimeInterval(-3600)) == 120) // 02:00 Sommerzeit
        #expect(axis.minutes(at: change) == 150) // 02:00 Winterzeit
        #expect(axis.minutes(at: change.addingTimeInterval(3600)) == 180) // 03:00 Winterzeit
        #expect(axis.instant(atMinutes: 150) == change)
        #expect(axis.exists(minutes: 150))
    }

    @Test func missingHourIsEmpty() {
        let axis = WallClockAxis(day: Self.spring, calendar: L.cal)
        let change = Calendar.gregorianUTC.date(from: DateComponents(year: 2027, month: 3, day: 28, hour: 1))!
        #expect(axis.minutes(at: change.addingTimeInterval(-60)) == 119) // 01:59 Winterzeit
        #expect(axis.minutes(at: change) == 180) // 03:00 Sommerzeit
        #expect(!axis.exists(minutes: 150))
        #expect(axis.exists(minutes: 180) && axis.exists(minutes: 60))
        // In der Lücke: erster gültiger Zeitpunkt danach.
        #expect(axis.instant(atMinutes: 150) == change)
    }

    @Test(arguments: [autumn, spring, normal])
    func roundTripThroughTheDay(_ day: LocalDate) {
        let axis = WallClockAxis(day: day, calendar: L.cal)
        var t = axis.dayStart
        var last = -1.0
        while t < axis.dayEnd {
            let m = axis.minutes(at: t)
            #expect(m > last) // streng monoton
            #expect(abs(axis.instant(atMinutes: m).timeIntervalSince(t)) < 1e-3)
            last = m
            t = t.addingTimeInterval(7 * 60)
        }
        #expect(axis.instant(atMinutes: 0) == axis.dayStart)
        #expect(axis.instant(atMinutes: 1440) == axis.dayEnd)
    }

    @Test func secondZoneLabelsFollowWallClockRows() {
        let ny = TimeZone(identifier: "America/New_York")!
        // 25.10.: New York noch Sommerzeit (UTC−4), Berlin ab 3:00 Winterzeit.
        let autumn = TimelineLayout.secondaryHourLabels(for: ny, home: L.tz, day: Self.autumn)
        #expect(autumn.count == 24)
        #expect(autumn[0] == "18" && autumn[2] == "20" && autumn[3] == "22" && autumn[12] == "07")
        // 28.3.: Zeile „02“ gibt es in Berlin nicht.
        let spring = TimelineLayout.secondaryHourLabels(for: ny, home: L.tz, day: Self.spring)
        #expect(spring[1] == "20" && spring[2] == nil && spring[3] == "21" && spring[12] == "06")
        let normal = TimelineLayout.secondaryHourLabels(for: ny, home: L.tz, day: Self.normal)
        #expect(normal.compactMap { $0 }.count == 24)
        #expect(normal[12] == "06")
    }
}

@Suite("Bahnen und Monatsraster")
struct LaneAndMonthTests {
    typealias L = LayoutFixtures
    let week = (19...25).map { LayoutFixtures.day($0) }

    @Test func allDayLanesAcrossWeek() {
        let occ = [L.allDay("Urlaub", 21, through: 27), L.allDay("Messe", 19, through: 20), L.allDay("Feiertag", 21), L.allDay("Alt", 15, through: 19)]
        let bars = LaneLayout.bars(occ, days: week, calendar: L.cal)
        let byTitle = Dictionary(uniqueKeysWithValues: bars.map { ($0.occurrence.title, $0) })
        #expect(byTitle["Alt"].map { "\($0.firstColumn)-\($0.lastColumn) \($0.continuesBefore)" } == "0-0 true")
        #expect(byTitle["Messe"].map { "\($0.firstColumn)-\($0.lastColumn)" } == "0-1")
        #expect(byTitle["Urlaub"].map { "\($0.firstColumn)-\($0.lastColumn) \($0.continuesAfter)" } == "2-6 true")
        // Gleicher Beginn: die längere Messe oben. Urlaub nimmt die frei gewordene obere Bahn.
        #expect(byTitle["Messe"]?.lane == 0)
        #expect(byTitle["Alt"]?.lane == 1)
        #expect(byTitle["Urlaub"]?.lane == 0)
        #expect(byTitle["Feiertag"]?.lane == 1)
    }

    @Test func timedEventEndingAtMidnightStaysOnOneDay() {
        let bars = LaneLayout.bars([L.timed("Lesen", 23, 22, to: 0, endDay: 24)], days: week, calendar: L.cal)
        #expect(bars.map { [$0.firstColumn, $0.lastColumn] } == [[4, 4]])
    }

    @Test func overflowCounts() {
        let occ = (0..<4).map { L.timed("T\($0)", 23, 9 + $0, to: 10 + $0) }
        let bars = LaneLayout.bars(occ, days: week, calendar: L.cal)
        #expect(LaneLayout.overflow(bars, columns: 7, visibleLanes: 2) == [0, 0, 0, 0, 2, 0, 0])
    }

    @Test func monthWeeksStartMonday() {
        let weeks = MonthGrid.weeks(year: 2026, month: 10)
        #expect(weeks.count == 5)
        #expect(weeks[0][0] == LocalDate(year: 2026, month: 9, day: 28))
        #expect(weeks[4][6] == LocalDate(year: 2026, month: 11, day: 1))
        // Februar 2027 beginnt an einem Montag und hat genau 4 Wochen.
        #expect(MonthGrid.weeks(year: 2027, month: 2).count == 4)
        #expect(MonthGrid.weeks(year: 2027, month: 2, fixedRows: true).count == 6)
        #expect(MonthGrid.title(year: 2026, month: 10) == "Oktober 2026")
    }

    @Test func isoWeeks() {
        #expect(MonthGrid.isoWeek(LocalDate(year: 2026, month: 10, day: 23)) == 43)
        #expect(MonthGrid.isoWeek(LocalDate(year: 2027, month: 1, day: 1)) == 53)
        #expect(MonthGrid.isoWeek(LocalDate(year: 2026, month: 1, day: 1)) == 1)
        #expect(MonthGrid.isoWeek(LocalDate(year: 2024, month: 12, day: 30)) == 1)
    }

    @Test func countsPerDay() {
        let days = (1...7).map { L.day($0, month: 11) }
        let c = MonthGrid.counts([L.allDay("Urlaub", 3, through: 5, month: 11), L.timed("Arzt", 3, 9, to: 10, month: 11)], days: days, calendar: L.cal)
        #expect(c[L.day(3, month: 11)] == 2)
        #expect(c[L.day(5, month: 11)] == 1)
        #expect(c[L.day(6, month: 11)] == nil)
    }
}

@Suite("Raster: Rahmen und Überlauf")
struct FrameAndOverflowTests {
    typealias L = LayoutFixtures

    func day(_ occ: [Occurrence], _ d: Int = 12, month: Int = 10, maxColumns: Int = 3) -> TimelineDay {
        TimelineLayout.day(occ, day: L.day(d, month: month), calendar: L.cal, maxColumns: maxColumns)
    }

    @Test func longEventBecomesFrame() {
        let d = TimelineLayout.day([L.timed("tech", 12, 8, to: 17), L.timed("a", 12, 11, to: 12),
            L.timed("b", 12, 14, to: 15), L.timed("c", 12, 9, 30, to: 9, 45)], day: L.day(12), calendar: L.cal, maxColumns: 3)
        #expect(d.frames.map(\.occurrence.eventId) == ["tech"])
        #expect(d.blocks.count == 3)
        #expect(d.blocks.allSatisfy { $0.columns == 1 && $0.insetByFrames == 1 })
    }

    @Test func longEventAloneStaysBlock() {
        let d = day([L.timed("a", 12, 9, to: 17)])
        #expect(d.frames.isEmpty && d.blocks.count == 1)
    }

    @Test func twoLongEventsOnlyOverlappingEachOtherStayBlocks() {
        let d = day([L.timed("a", 12, 8, to: 14), L.timed("b", 12, 10, to: 17)])
        #expect(d.frames.isEmpty)
        #expect(d.blocks.map(\.columns) == [2, 2])
    }

    @Test func overnightEventIsNoFrame() {
        let occ = [L.timed("night", 12, 22, to: 6, endDay: 13), L.timed("x", 12, 23, to: 23, 30)]
        #expect(day(occ, 12).frames.isEmpty)
        #expect(day(occ, 13).frames.isEmpty)
    }

    @Test func twoFramesGetIndexes() {
        let d = day([L.timed("a", 12, 8, to: 17), L.timed("b", 12, 9, to: 16), L.timed("c", 12, 12, to: 13)])
        #expect(d.frames.map(\.index) == [0, 1])
        #expect(d.blocks.count == 1 && d.blocks[0].insetByFrames == 2)
    }

    @Test func blockOutsideFrameIsNotInset() {
        let d = day([L.timed("f", 12, 8, to: 12), L.timed("a", 12, 10, to: 11), L.timed("b", 12, 14, to: 15)])
        #expect(d.frames.count == 1)
        #expect(d.blocks.map(\.insetByFrames) == [1, 0])
    }

    @Test func framesThatDoNotOverlapShareTheFirstLine() {
        let d = day([L.timed("f1", 12, 0, to: 4), L.timed("a", 12, 1, to: 2),
                     L.timed("f2", 12, 6, to: 10), L.timed("b", 12, 7, to: 8),
                     L.timed("f3", 12, 12, to: 16), L.timed("c", 12, 13, to: 14)])
        #expect(d.frames.map(\.index) == [0, 0, 0])
        #expect(d.blocks.map(\.insetByFrames) == [1, 1, 1])
    }

    /// A 00–06, B 01–12, C 05–14: C bekommt Linie 2, der Block um 13 Uhr liegt nur unter C.
    let staircase = [L.timed("A", 12, 0, to: 6), L.timed("B", 12, 1, to: 12), L.timed("C", 12, 5, to: 14),
                     L.timed("a", 12, 0, 15, to: 0, 45), L.timed("b", 12, 11, to: 11, 30)]

    @Test func insetClearsTheRightmostOverlappingLine() {
        let d = day(staircase + [L.timed("c", 12, 13, to: 13, 30)])
        #expect(d.frames.map(\.index) == [0, 1, 2])
        #expect(d.blocks.first { $0.occurrence.eventId == "c" }?.insetByFrames == 3)
    }

    @Test func overflowClearsTheRightmostOverlappingLine() {
        let d = day(staircase + (0..<4).map { L.timed("c\($0)", 12, 13, to: 13, 30) })
        #expect(d.overflows.count == 1)
        #expect(d.overflows.first?.insetByFrames == 3)
    }

    @Test func overflowCollapsesExtraColumns() {
        let d = day((0..<10).map { L.timed("e\($0)", 12, 10, to: 11) })
        #expect(d.blocks.count == 2)
        #expect(d.overflows.count == 1)
        #expect(d.overflows[0].hidden.count == 8)
        #expect(d.overflows[0].column == 2 && d.overflows[0].columns == 3)
        #expect(d.blocks.allSatisfy { $0.columns == 3 && $0.column < 2 && $0.span == 1 })
    }

    @Test func shortBackToBackGoSideBySide() {
        let d = day([L.timed("a", 12, 9, to: 9, 5), L.timed("b", 12, 9, 5, to: 9, 30)])
        #expect(d.blocks.map(\.columns) == [2, 2])
    }

    @Test func emptyDay() {
        let d = day([])
        #expect(d.blocks.isEmpty && d.frames.isEmpty && d.overflows.isEmpty)
    }

    // MARK: Trefferflächen und Titel der Rahmen

    func frame(_ id: String, _ index: Int, from h: Double, to e: Double) -> TimelineFrame {
        TimelineFrame(occurrence: L.timed(id, 12, 8, to: 9), top: h / 24, height: (e - h) / 24, index: index)
    }

    @Test func singleFrameOwnsTheBand() {
        let areas = TimelineLayout.frameHitAreas([frame("a", 0, from: 8, to: 17)])
        #expect(areas.count == 1)
        #expect(areas.first?.frameId == "a" && areas.first?.x == 0 && areas.first?.width == 16)
        #expect(abs((areas.first?.height ?? 0) - 9.0 / 24) < 1e-12)
    }

    @Test func overlappingFramesSplitTheBandAtTheMidpoint() {
        let areas = TimelineLayout.frameHitAreas([frame("a", 0, from: 8, to: 17), frame("b", 1, from: 8, to: 17)])
        #expect(areas.map(\.frameId) == ["a", "b"])
        #expect(areas.map(\.x) == [0, 5.5])
        #expect(areas.map(\.width) == [5.5, 10.5])
    }

    @Test func frameAloneBeforeAndAfterOverlapGetsTheWholeBand() {
        let areas = TimelineLayout.frameHitAreas([frame("a", 0, from: 8, to: 17), frame("b", 1, from: 10, to: 12)])
        let a = areas.filter { $0.frameId == "a" }
        #expect(a.map(\.width) == [16, 5.5, 16])
        let tops: [Double] = [8.0 / 24, 10.0 / 24, 12.0 / 24]
        #expect(a.map(\.top) == tops)
        #expect(areas.filter { $0.frameId == "b" }.map(\.x) == [5.5])
    }

    @Test func middleFrameGetsItsOwnSlotAndBandGrows() {
        let areas = TimelineLayout.frameHitAreas([frame("a", 0, from: 8, to: 17), frame("b", 1, from: 8, to: 17), frame("c", 2, from: 8, to: 17)])
        #expect(areas.map(\.x) == [0, 5.5, 10.5])
        #expect(areas.map(\.width) == [5.5, 5, 10.5])
    }

    @Test func titlesStartingTogetherGoBelowEachOther() {
        let rows = TimelineLayout.frameTitleRows([frame("a", 0, from: 8, to: 17), frame("b", 1, from: 8, to: 16)], lineHeight: 0.01)
        #expect(rows == ["a": 0, "b": 1])
    }

    @Test func titlesFarApartStayOnTheirLine() {
        let rows = TimelineLayout.frameTitleRows([frame("a", 0, from: 8, to: 17), frame("b", 1, from: 12, to: 16)], lineHeight: 0.01)
        #expect(rows == ["a": 0, "b": 0])
    }

    @Test func titleJustBelowAnotherMovesDown() {
        // b beginnt 5 Minuten nach a; eine Zeile ist 10 Minuten hoch.
        let rows = TimelineLayout.frameTitleRows([frame("a", 0, from: 8, to: 17), frame("b", 1, from: 8 + 5.0 / 60, to: 16)], lineHeight: 10.0 / 1440)
        #expect(rows == ["a": 0, "b": 1])
    }

    func block(from h: Double, to e: Double) -> TimelineBlock {
        TimelineBlock(occurrence: L.timed("x", 12, 8, to: 9), top: h / 24, height: (e - h) / 24,
                      column: 0, columns: 1, span: 1, continuesBefore: false, continuesAfter: false)
    }

    @Test func titleCoveredByABlockGoesAboveTheStartLine() {
        let rows = TimelineLayout.frameTitleRows([frame("a", 0, from: 8, to: 17)], lineHeight: 0.01, blocks: [block(from: 8, to: 9)])
        #expect(rows == ["a": -1])
    }

    @Test func titleNotCoveredStaysOnItsLine() {
        let rows = TimelineLayout.frameTitleRows([frame("a", 0, from: 8, to: 17)], lineHeight: 0.01, blocks: [block(from: 12, to: 13)])
        #expect(rows == ["a": 0])
    }

    @Test func titleAtMidnightHasNoRowAbove() {
        let rows = TimelineLayout.frameTitleRows([frame("a", 0, from: 0, to: 9)], lineHeight: 0.01, blocks: [block(from: 0, to: 1)])
        #expect(rows == ["a": 0])
    }

    @Test func coveredTitlesStartingTogetherStackAbove() {
        let rows = TimelineLayout.frameTitleRows([frame("a", 0, from: 8, to: 17), frame("b", 1, from: 8, to: 16)],
                                                 lineHeight: 0.01, blocks: [block(from: 8, to: 9)])
        #expect(rows == ["a": -1, "b": -2])
    }

    @Test func dstDayKeepsPositiveHeights() {
        let d = day([L.timed("a", 25, 1, 30, to: 3, 30), L.timed("f", 25, 0, to: 6)], 25)
        #expect(d.frames.count == 1)
        #expect((d.blocks.map(\.height) + d.frames.map(\.height)).allSatisfy { $0 > 0 })
    }
}
