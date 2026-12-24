import Foundation

/// Eine freie Zeit an einem Tag (Spec 2026-12-24 §4.1): die Lichtung im Kalender.
public struct FreeGap: Hashable, Sendable, Identifiable {
    public var start: Date
    public var end: Date
    /// Länge in ganzen Minuten.
    public var minutes: Int
    /// Reicht bis zum Ende des Tagesrahmens, danach kommt nichts mehr.
    public var isOpenEnded: Bool
    /// Beginnt jetzt (heute, ab `now`).
    public var startsNow: Bool

    public var id: Date { start }

    public init(start: Date, end: Date, minutes: Int, isOpenEnded: Bool, startsNow: Bool) {
        self.start = start
        self.end = end
        self.minutes = minutes
        self.isOpenEnded = isOpenEnded
        self.startsNow = startsNow
    }
}

public enum FreeTime {
    /// Lücken eines Tages im Rahmen `window` (volle Stunden, `7...22` = 07:00 bis 22:00).
    /// Belegt sind zeitgebundene, belegte, nicht abgesagte Vorkommen. Heute beginnt der
    /// Rahmen frühestens bei `now` (auf die Minute abgerundet), vergangene Tage haben keine Lücken.
    public static func gaps(
        _ occurrences: [Occurrence], on day: LocalDate, now: Date, calendar cal: Calendar,
        window: ClosedRange<Int> = 7...22, minimumMinutes: Int = 30
    ) -> [FreeGap] {
        let frameStart = day.date(hour: window.lowerBound, minute: 0, in: cal)
        let frameEnd = window.upperBound >= 24
            ? day.adding(days: 1).startDate(in: cal)
            : day.date(hour: window.upperBound, minute: 0, in: cal)
        let nowMinute = cal.dateInterval(of: .minute, for: now)?.start ?? now
        let begin = max(frameStart, nowMinute)
        guard begin < frameEnd else { return [] }
        let startsAtNow = nowMinute > frameStart

        let busy = occurrences
            .filter { !$0.isAllDay && $0.details.status != .cancelled && $0.details.availability == .busy }
            .filter { $0.end > begin && $0.start < frameEnd && $0.end > $0.start }
            .map { DateInterval(start: max($0.start, begin), end: min($0.end, frameEnd)) }
            .sorted { $0.start < $1.start }

        var result: [FreeGap] = []
        var cursor = begin
        func add(_ s: Date, _ e: Date, openEnded: Bool) {
            let minutes = Int(e.timeIntervalSince(s) / 60)
            guard minutes >= minimumMinutes else { return }
            result.append(FreeGap(start: s, end: e, minutes: minutes, isOpenEnded: openEnded,
                                  startsNow: startsAtNow && s == nowMinute))
        }
        for b in busy {
            if b.start > cursor { add(cursor, b.start, openEnded: false) }
            cursor = max(cursor, b.end)
        }
        if cursor < frameEnd { add(cursor, frameEnd, openEnded: true) }
        return result
    }

    /// „Frei bis 11:00“ (läuft gerade), „Ab 18:00 frei“ (bis Rahmenende), sonst `durationText`.
    public static func label(_ gap: FreeGap, calendar cal: Calendar) -> String {
        if gap.isOpenEnded { return gap.startsNow ? "Ab jetzt frei" : "Ab \(AgendaBuilder.clock(gap.start, cal)) frei" }
        if gap.startsNow { return "Frei bis \(AgendaBuilder.clock(gap.end, cal))" }
        return durationText(minutes: gap.minutes)
    }

    /// „45 Minuten frei“, „1 Stunde frei“, „1½ Stunden frei“, „75 Minuten frei“,
    /// ab zwei Stunden auf halbe Stunden abgerundet („3½ Stunden frei“).
    public static func durationText(minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) \(minutes == 1 ? "Minute" : "Minuten") frei" }
        if minutes == 60 { return "1 Stunde frei" }
        if minutes == 90 { return "1½ Stunden frei" }
        if minutes < 120 { return "\(minutes) Minuten frei" }
        let halves = minutes / 30
        let hours = halves / 2
        return halves % 2 == 0 ? "\(hours) Stunden frei" : "\(hours)½ Stunden frei"
    }
}
