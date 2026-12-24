import Foundation

/// Ergebnis der Prüfung beim Eintragen (Spec 2026-12-24 §4.3).
public struct QuickEntryConflict: Hashable, Sendable {
    /// Belegte Termine, die sich mit dem Zeitraum überschneiden, nach Beginn.
    public var conflicts: [Occurrence]
    /// Bis zu vier freie Beginnzeiten gleicher Dauer, zeitlich geordnet.
    public var suggestions: [Date]
    /// „Überschneidet sich mit Abschluss Werkstatt, 14:00 bis 15:00.“; `nil` ohne Konflikt.
    public var message: String?

    public static let none = QuickEntryConflict(conflicts: [], suggestions: [], message: nil)
}

public enum QuickEntryConflicts {
    public static let maxSuggestions = 4

    public static func check(start: Date, end: Date, occurrences: [Occurrence], calendar cal: Calendar, now: Date) -> QuickEntryConflict {
        guard end > start else { return .none }
        let conflicts = occurrences
            .filter { !$0.isAllDay && $0.details.status != .cancelled && $0.details.availability == .busy }
            .filter { $0.start < end && $0.end > start }
            .sorted(by: CalendarQuery.displayOrder)
        guard !conflicts.isEmpty else { return .none }

        let message: String
        if conflicts.count == 1, let c = conflicts.first {
            message = "Überschneidet sich mit \(c.title), \(AgendaBuilder.clock(c.start, cal)) bis \(AgendaBuilder.clock(c.end, cal))."
        } else {
            message = "Überschneidet sich mit \(conflicts.count) Terminen."
        }

        let duration = end.timeIntervalSince(start)
        let day = LocalDate(start, calendar: cal)
        var candidates = fits(on: day, duration: duration, occurrences: occurrences, calendar: cal, now: now)
        var suggestions: [Date]
        if candidates.isEmpty {
            // Der Tag reicht nicht: erste passende Zeit am nächsten Werktag.
            suggestions = []
            var next = day.adding(days: 1)
            for _ in 0..<14 {
                if next.weekday != .saturday && next.weekday != .sunday {
                    candidates = fits(on: next, duration: duration, occurrences: occurrences, calendar: cal, now: now)
                    if let first = candidates.first { suggestions = [first]; break }
                }
                next = next.adding(days: 1)
            }
        } else {
            suggestions = Array(candidates.sorted { abs($0.timeIntervalSince(start)) < abs($1.timeIntervalSince(start)) }
                .prefix(maxSuggestions)).sorted()
        }
        return QuickEntryConflict(conflicts: conflicts, suggestions: suggestions, message: message)
    }

    /// Beginnzeiten auf vollen halben Stunden, zu denen `duration` in eine Lücke des Tages passt.
    static func fits(on day: LocalDate, duration: TimeInterval, occurrences: [Occurrence], calendar cal: Calendar, now: Date) -> [Date] {
        var result: [Date] = []
        for gap in FreeTime.gaps(occurrences, on: day, now: now, calendar: cal, minimumMinutes: 1) {
            var t = roundUpToHalfHour(gap.start, calendar: cal)
            while t.addingTimeInterval(duration) <= gap.end {
                result.append(t)
                t = t.addingTimeInterval(30 * 60)
            }
        }
        return result
    }

    public static func roundUpToHalfHour(_ date: Date, calendar cal: Calendar) -> Date {
        let c = cal.dateComponents([.minute, .second], from: date)
        let minute = c.minute ?? 0, second = c.second ?? 0
        let rest = minute % 30
        guard rest != 0 || second != 0 else { return date }
        return date.addingTimeInterval(TimeInterval((30 - rest) * 60 - second))
    }
}
