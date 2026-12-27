import Foundation

/// Ansicht A: Termine als Liste, Tag für Tag (Spec §5, Entwurf „Tagesleiste + Liste“).
public struct AgendaDay: Hashable, Sendable, Identifiable {
    public var date: LocalDate
    /// „Heute, Fr 23.“, „Morgen, Sa 24.“, „So 25. Okt.“
    public var heading: String
    public var isToday: Bool
    public var items: [AgendaItem]

    public var id: LocalDate { date }
}

public struct AgendaItem: Hashable, Sendable, Identifiable {
    public enum Span: Hashable, Sendable {
        /// Beginnt und endet an diesem Tag.
        case single
        /// Mehrtägig: erster Tag, mittlerer Tag, letzter Tag.
        case first, middle, last
    }

    public var occurrence: Occurrence
    public var span: Span
    /// „09:00–09:30“, „ganztägig“, „ab 22:00“, „bis 06:00“, „14:00“ (ohne Dauer).
    public var timeText: String

    public var id: String { "\(occurrence.id)#\(timeText)" }
}

public enum AgendaBuilder {
    /// Tage ab `start` (`days` Tage), jeder Tag mit seinen Vorkommen.
    /// Leere Tage fehlen, außer heute und `anchor` (für „Keine Termine“ und
    /// als Sprungziel der Liste, wenn sie auch vergangene Tage zeigt).
    public static func days(
        _ occurrences: [Occurrence], from start: LocalDate, days count: Int,
        today: LocalDate, calendar cal: Calendar, includeEmpty: Bool = false, anchor: LocalDate? = nil
    ) -> [AgendaDay] {
        let n = max(0, count)
        // Ein Durchlauf über die Vorkommen statt einer je Tag: Die endlose
        // Liste rechnet über Monate, da wäre Tage × Vorkommen zu teuer.
        var buckets = [[AgendaItem]](repeating: [], count: n)
        let windowStart = start.startDate(in: cal)
        let windowEnd = start.adding(days: n).startDate(in: cal)
        for o in occurrences {
            // Termine ohne Dauer zählen an ihrem Beginn.
            let instant = o.end <= o.start
            guard o.start < windowEnd, instant ? o.start >= windowStart : o.end > windowStart else { continue }
            let first = o.start < windowStart ? 0 : start.days(until: LocalDate(o.start, calendar: cal))
            // Letzter berührter Tag: der des Beginns oder der des letzten Augenblicks vor dem Ende.
            let lastDay = instant ? LocalDate(o.start, calendar: cal) : LocalDate(o.end.addingTimeInterval(-0.001), calendar: cal)
            let last = min(n - 1, start.days(until: lastDay))
            guard first <= last else { continue }
            for offset in first...last {
                let day = start.adding(days: offset)
                buckets[offset].append(item(o, dayStart: day.startDate(in: cal), dayEnd: day.adding(days: 1).startDate(in: cal), cal: cal))
            }
        }
        var result: [AgendaDay] = []
        for offset in 0..<n {
            let day = start.adding(days: offset)
            var items = buckets[offset]
            items.sort { a, b in
                let aAll = a.occurrence.isAllDay || a.span == .middle
                let bAll = b.occurrence.isAllDay || b.span == .middle
                if aAll != bAll { return aAll }
                return CalendarQuery.displayOrder(a.occurrence, b.occurrence)
            }
            guard !items.isEmpty || includeEmpty || day == today || day == anchor else { continue }
            result.append(AgendaDay(date: day, heading: heading(day, today: today), isToday: day == today, items: items))
        }
        return result
    }

    static func item(_ o: Occurrence, dayStart: Date, dayEnd: Date, cal: Calendar) -> AgendaItem {
        let startsHere = o.start >= dayStart
        let endsHere = o.end <= dayEnd
        let span: AgendaItem.Span = switch (startsHere, endsHere) {
        case (true, true): .single
        case (true, false): .first
        case (false, false): .middle
        case (false, true): .last
        }
        let text: String
        if o.isAllDay {
            text = "ganztägig"
        } else {
            switch span {
            case .single: text = o.end > o.start ? "\(clock(o.start, cal))–\(clock(o.end, cal))" : clock(o.start, cal)
            case .first: text = "ab \(clock(o.start, cal))"
            case .middle: text = "ganztägig"
            case .last: text = "bis \(clock(o.end, cal))"
            }
        }
        return AgendaItem(occurrence: o, span: o.isAllDay ? .single : span, timeText: text)
    }

    static func clock(_ d: Date, _ cal: Calendar) -> String {
        let c = cal.dateComponents([.hour, .minute], from: d)
        return String(format: "%02d:%02d", c.hour!, c.minute!)
    }

    /// Zeit als Satz für die rechte Spalte am Mac: „Dienstag, 13:00 bis 15:00“.
    /// Tage außerhalb der nächsten sechs bekommen das Datum dazu
    /// („Dienstag, 3. Nov., 08:00 bis 09:00“), ganztägige „Samstag, ganztägig“.
    public static func sentence(_ o: Occurrence, today: LocalDate, calendar cal: Calendar) -> String {
        sentence(from: o.start, to: o.end, allDay: o.isAllDay, today: today, calendar: cal)
    }

    /// Wie `sentence(_:today:calendar:)` für einen Zeitraum, der noch kein Termin ist
    /// (Vorschau der Schnelleingabe). Ganztägig ist `end` exklusiv.
    public static func sentence(from start: Date, to end: Date, allDay: Bool, today: LocalDate, calendar cal: Calendar) -> String {
        func dayText(_ day: LocalDate) -> String {
            let name = QuickEntryPreview.weekdayLong[day.weekday.rawValue - 1]
            guard !(0...6).contains(today.days(until: day)) else { return name }
            let year = day.year == today.year ? "" : " \(day.year)"
            return "\(name), \(day.day). \(QuickEntryPreview.monthShort[day.month - 1])\(year)"
        }
        let first = LocalDate(start, calendar: cal)
        if allDay {
            // Ende ist exklusiv (Mitternacht danach).
            let last = LocalDate(end.addingTimeInterval(-1), calendar: cal)
            return last > first ? "\(dayText(first)) bis \(dayText(last)), ganztägig" : "\(dayText(first)), ganztägig"
        }
        let endDay = LocalDate(end, calendar: cal)
        let endText = endDay == first ? clock(end, cal) : "\(dayText(endDay)), \(clock(end, cal))"
        return "\(dayText(first)), \(clock(start, cal)) bis \(endText)"
    }

    /// Ein Satz zum nächsten Termin von heute für den Kopf am iPhone:
    /// „Sport läuft bis 11:45“, „Sport beginnt in 20 Minuten“, ab einer Stunde
    /// „Sport beginnt um 14:00“, sonst „Heute nichts mehr“. Ganztägige und abgesagte zählen nicht.
    /// Laufen mehrere, gilt der zuletzt begonnene (ein kurzer Termin in einem langen).
    public static func nextSentence(_ occurrences: [Occurrence], now: Date, calendar cal: Calendar) -> String {
        let today = LocalDate(now, calendar: cal)
        let dayEnd = today.adding(days: 1).startDate(in: cal)
        let timed = occurrences.filter { !$0.isAllDay && $0.details.status != .cancelled }
        let running = timed.filter { $0.start <= now && now < $0.end }
            .max { a, b in a.start != b.start ? a.start < b.start : a.end > b.end }
        if let o = running {
            let endDay = LocalDate(o.end, calendar: cal)
            let until: String = switch today.days(until: endDay) {
            case 0: clock(o.end, cal)
            case 1 where o.end == dayEnd: clock(o.end, cal) // Mitternacht
            case 1: "morgen \(clock(o.end, cal))"
            default: "\(QuickEntryPreview.weekdayLong[endDay.weekday.rawValue - 1]) \(clock(o.end, cal))"
            }
            return "\(o.title) läuft bis \(until)"
        }
        guard let o = timed.filter({ $0.start > now && $0.start < dayEnd }).min(by: CalendarQuery.displayOrder) else {
            return "Heute nichts mehr"
        }
        let minutes = Int((o.start.timeIntervalSince(now) / 60).rounded(.up))
        if minutes >= 60 { return "\(o.title) beginnt um \(clock(o.start, cal))" }
        return "\(o.title) beginnt in \(minutes) \(minutes == 1 ? "Minute" : "Minuten")"
    }

    /// „Heute, Fr 23.“, „Morgen, Sa 24.“, „Gestern, Do 22.“, sonst „So 25. Okt.“
    public static func heading(_ day: LocalDate, today: LocalDate) -> String {
        let wd = QuickEntryPreview.weekdayShort[day.weekday.rawValue - 1]
        let short = "\(wd) \(day.day)."
        switch today.days(until: day) {
        case 0: return "Heute, \(short)"
        case 1: return "Morgen, \(short)"
        case -1: return "Gestern, \(short)"
        default:
            let month = QuickEntryPreview.monthShort[day.month - 1]
            let year = day.year == today.year ? "" : " \(day.year)"
            return "\(short) \(month)\(year)"
        }
    }
}

/// Ausschnitt der endlosen Terminliste: Tage von `start` bis vor `end`.
/// Die Liste beginnt um heute und wächst beim Scrollen in beide Richtungen.
public struct AgendaWindow: Hashable, Sendable {
    public enum Edge: Hashable, Sendable { case past, future }

    public var start: LocalDate
    /// Erster Tag nach dem Ausschnitt.
    public var end: LocalDate

    public init(start: LocalDate, end: LocalDate) {
        self.start = start
        self.end = max(start, end)
    }

    /// Erster Ausschnitt um `day`: zwei Monate davor, vier danach.
    public init(around day: LocalDate, past: Int = 60, future: Int = 120) {
        self.init(start: day.adding(days: -past), end: day.adding(days: future))
    }

    public var dayCount: Int { start.days(until: end) }

    public func contains(_ day: LocalDate) -> Bool { start <= day && day < end }

    /// Um `days` Tage zur Kante hin verlängert.
    public func extended(_ edge: Edge, by days: Int) -> AgendaWindow {
        switch edge {
        case .past: AgendaWindow(start: start.adding(days: -days), end: end)
        case .future: AgendaWindow(start: start, end: end.adding(days: days))
        }
    }

    /// Verlängert zur Kante hin in Schritten von `step` Tagen, bis ein neuer
    /// Schritt Termine hat (`hasEvents`), höchstens `maxSteps` Mal. So bleibt die
    /// Liste auch in leeren Zeiten nicht am Rand stehen. `exhausted`: In allen
    /// Schritten lag nichts, weiter zu suchen lohnt nicht.
    public func grown(
        _ edge: Edge, step: Int = 90, maxSteps: Int = 8, hasEvents: (DaySpan) -> Bool
    ) -> (window: AgendaWindow, exhausted: Bool) {
        var window = self
        for _ in 0..<max(1, maxSteps) {
            let chunk = switch edge {
            case .past: DaySpan(start: window.start.adding(days: -step), count: step)
            case .future: DaySpan(start: window.end, count: step)
            }
            window = window.extended(edge, by: step)
            if hasEvents(chunk) { return (window, false) }
        }
        return (window, true)
    }
}

/// Die Tagesleiste über der Liste (Fantasticals DayTicker).
public struct TickerDay: Hashable, Sendable, Identifiable {
    public var date: LocalDate
    public var weekdayShort: String
    public var dayNumber: Int
    public var isToday: Bool
    public var isWeekend: Bool
    /// Kalender mit Terminen an diesem Tag, häufigste zuerst (höchstens 4), für die Farbpunkte.
    public var calendarIds: [String]
    /// Anteil des Tages (8–20 Uhr), der belegt ist, 0…1.
    public var busyFraction: Double

    public var id: LocalDate { date }
}

public enum DayTicker {
    /// Feste Folge ab `start` (`count` Tage). Das Band selbst nutzt `summaries(_:in:today:calendar:)`
    /// für den gerade sichtbaren Ausschnitt (LIC-67).
    public static func days(
        _ occurrences: [Occurrence], from start: LocalDate, count: Int, today: LocalDate, calendar cal: Calendar
    ) -> [TickerDay] {
        let first = index(of: start)
        let byIndex = summaries(occurrences, in: first..<(first + max(0, count)), today: today, calendar: cal)
        return (0..<max(0, count)).map { byIndex[first + $0]! }
    }

    /// Ein Tag des Bands aus den Vorkommen, die ihn berühren (`touching` darf mehr enthalten,
    /// gefiltert wird hier). Ohne Vorkommen: leerer Tag, z. B. solange der Ausschnitt nachlädt.
    public static func day(
        _ day: LocalDate, touching occurrences: [Occurrence] = [], today: LocalDate, calendar cal: Calendar
    ) -> TickerDay {
        let wd = day.weekday
        var result = TickerDay(
            date: day, weekdayShort: QuickEntryPreview.weekdayShort[wd.rawValue - 1], dayNumber: day.day,
            isToday: day == today, isWeekend: wd == .saturday || wd == .sunday,
            calendarIds: [], busyFraction: 0
        )
        guard !occurrences.isEmpty else { return result }
        let dayStart = day.startDate(in: cal)
        let dayEnd = day.adding(days: 1).startDate(in: cal)
        let touching = occurrences.filter { $0.start < dayEnd && $0.end > dayStart }
        var counts: [String: Int] = [:]
        for o in touching { counts[o.calendarId, default: 0] += 1 }
        result.calendarIds = counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(4).map(\.key)
        // Belegung im Kernbereich 8–20 Uhr, Überschneidungen nur einmal gezählt.
        let core = DateInterval(start: day.date(hour: 8, minute: 0, in: cal), end: day.date(hour: 20, minute: 0, in: cal))
        let busy = mergedLength(touching.filter { !$0.isAllDay && $0.details.availability == .busy }
            .compactMap { DateInterval(start: $0.start, end: max($0.start, $0.end)).intersection(with: core) })
        result.busyFraction = min(1, busy / core.duration)
        return result
    }

    static func mergedLength(_ intervals: [DateInterval]) -> TimeInterval {
        var total: TimeInterval = 0
        var current: DateInterval?
        for i in intervals.sorted(by: { $0.start < $1.start }) {
            if let c = current, i.start <= c.end {
                current = DateInterval(start: c.start, end: max(c.end, i.end))
            } else {
                if let c = current { total += c.duration }
                current = i
            }
        }
        return total + (current?.duration ?? 0)
    }
}
