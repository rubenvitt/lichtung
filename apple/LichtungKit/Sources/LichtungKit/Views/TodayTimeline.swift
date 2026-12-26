import Foundation

/// Zeile der Zeitleiste „Heute“ am iPhone (Spec 2026-12-24 §4.2).
public enum TimelineRow: Hashable, Sendable, Identifiable {
    /// Ganztägig oder mittlerer Tag eines mehrtägigen Termins.
    case allDay(AgendaItem)
    case event(AgendaItem, isPast: Bool)
    case gap(FreeGap)
    /// Die Jetzt-Linie.
    case now(Date)

    public var id: String {
        switch self {
        case let .allDay(item): "a#\(item.id)"
        case let .event(item, _): "e#\(item.id)"
        case let .gap(gap): "g#\(gap.start.timeIntervalSince1970)"
        case .now: "now"
        }
    }
}

public struct TimelineSection: Hashable, Sendable, Identifiable {
    public var date: LocalDate
    /// `nil` für heute (der Titel sagt „Heute“), sonst „Morgen, Mi 11.“, „Do 12. Nov.“.
    public var heading: String?
    public var rows: [TimelineRow]

    public var id: LocalDate { date }
}

/// Der nächste oder laufende Termin von heute für die Fläche „Als Nächstes“.
public struct NextUp: Hashable, Sendable {
    public var occurrence: Occurrence
    /// „Als Nächstes, in 31 Minuten“, „Als Nächstes, um 14:00“, „Läuft noch bis 11:45“.
    public var sentence: String
}

public enum TodayTimeline {
    /// Heute mit Lücken und Jetzt-Linie, danach die folgenden Tage (`days` insgesamt) ohne Lücken.
    /// Leere Folgetage fehlen, heute ist immer dabei. `busy` belegt für die Lücken
    /// zusätzlich Zeit, ohne angezeigt zu werden (ausgeblendete Blocker).
    public static func sections(_ occurrences: [Occurrence], busy: [Occurrence] = [], now: Date, calendar cal: Calendar, days: Int = 3) -> [TimelineSection] {
        let today = LocalDate(now, calendar: cal)
        let shown = occurrences.filter { $0.details.status != .cancelled || $0.end > now }
        let agenda = AgendaBuilder.days(shown, from: today, days: days, today: today, calendar: cal)
        return agenda.map { day in
            let isToday = day.date == today
            var allDay: [TimelineRow] = []
            var timed: [(Date, Int, TimelineRow)] = []
            for item in day.items {
                if item.occurrence.isAllDay || item.span == .middle {
                    allDay.append(.allDay(item))
                } else {
                    timed.append((item.occurrence.start, 1, .event(item, isPast: item.occurrence.end <= now)))
                }
            }
            if isToday {
                timed.append((now, 0, .now(now)))
                for gap in FreeTime.gaps(day.items.map(\.occurrence) + busy, on: day.date, now: now, calendar: cal) {
                    timed.append((gap.start, 2, .gap(gap)))
                }
            }
            // Stabil sortieren: Zeitpunkt, dann Jetzt vor Termin vor Lücke.
            let ordered = timed.enumerated().sorted { a, b in
                if a.element.0 != b.element.0 { return a.element.0 < b.element.0 }
                if a.element.1 != b.element.1 { return a.element.1 < b.element.1 }
                return a.offset < b.offset
            }.map(\.element.2)
            return TimelineSection(date: day.date, heading: isToday ? nil : day.heading, rows: allDay + ordered)
        }
    }

    /// Laufender (der zuletzt begonnene) oder nächster zeitgebundener Termin von heute.
    /// Ganztägige und abgesagte zählen nicht.
    public static func next(_ occurrences: [Occurrence], now: Date, calendar cal: Calendar) -> NextUp? {
        let today = LocalDate(now, calendar: cal)
        let dayEnd = today.adding(days: 1).startDate(in: cal)
        let timed = occurrences.filter { !$0.isAllDay && $0.details.status != .cancelled }
        if let running = timed.filter({ $0.start <= now && now < $0.end })
            .max(by: { a, b in a.start != b.start ? a.start < b.start : a.end > b.end }) {
            return NextUp(occurrence: running, sentence: "Läuft noch bis \(AgendaBuilder.clock(running.end, cal))")
        }
        guard let o = timed.filter({ $0.start > now && $0.start < dayEnd }).min(by: CalendarQuery.displayOrder) else { return nil }
        let minutes = Int((o.start.timeIntervalSince(now) / 60).rounded(.up))
        let sentence = minutes >= 60
            ? "Als Nächstes, um \(AgendaBuilder.clock(o.start, cal))"
            : "Als Nächstes, in \(minutes) \(minutes == 1 ? "Minute" : "Minuten")"
        return NextUp(occurrence: o, sentence: sentence)
    }
}
