import LichtungKit
import SwiftUI

/// Popover am Termin im Raster (Spec 2026-12-24 §5): Titel, Zeit als Satz,
/// wie lange noch, Beitreten, Zu-/Absage, Kalender, „Steht auch in“, Ort,
/// Notiz; unten Bearbeiten, Duplizieren, Löschen. Ersetzt die rechte Spalte.
struct EventPopover: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let occurrence: Occurrence

    static let width: CGFloat = 316

    var body: some View {
        TimelineView(.everyMinute) { context in
            content(now: context.date)
        }
        .frame(width: Self.width)
    }

    private func content(now: Date) -> some View {
        let occ = occurrence
        let calendar = model.state.calendars[occ.calendarId]
        // Rechnet den Tag neu (`merged`), deshalb nur für diesen einen Termin.
        let alsoIn = model.alsoIn(occ)
        let canEdit = model.canEdit(occ)
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(occ.title)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Theme.text1)
                    .strikethrough(occ.details.status == .cancelled)
                    .fixedSize(horizontal: false, vertical: true)
                Text(AgendaBuilder.sentence(occ, today: model.today, calendar: model.calendar))
                    .monospacedDigit()
                    .foregroundStyle(Theme.text1)
                if let distance = Self.distanceText(occ, now: now) {
                    Text(distance).foregroundStyle(Theme.text2)
                }
            }
            if let link = VideoLinkDetector.detect(in: occ.details), !occ.isPast(now: now) {
                Button { JoinButton.join(link, with: openURL) } label: {
                    Label("Mit \(link.provider.displayName) beitreten", systemImage: "video.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(Theme.PrimaryButtonStyle())
            }
            if InvitationActions.isInvitation(occ), model.canRespond(occ) {
                let status = model.responseStatus(occ) ?? occ.details.selfStatus
                InvitationDetailButtons(occurrence: occ, current: InvitationResponse(status))
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 6) {
                if let calendar {
                    row("Kalender") {
                        HStack(spacing: 6) {
                            CalendarDot(color: model.color(for: calendar.id))
                            Text(calendar.name)
                        }
                    }
                }
                if !alsoIn.isEmpty {
                    row("Steht auch in") {
                        Text(alsoIn.map(\.name).joined(separator: ", "))
                    }
                }
                if let location = occ.details.location, !location.isEmpty {
                    row("Ort") { Text(location) }
                }
                if let notes = occ.details.notes?.trimmingCharacters(in: .whitespacesAndNewlines), !notes.isEmpty {
                    row("Notiz") { Text(notes).lineLimit(4) }
                }
            }
            .font(.system(size: 13))
            Divider()
            HStack(spacing: 8) {
                Button("Bearbeiten") {
                    model.popoverOccurrenceId = nil
                    model.edit(occ)
                }
                .disabled(!canEdit)
                .frame(maxWidth: .infinity)
                Button("Duplizieren") {
                    model.popoverOccurrenceId = nil
                    Task { await model.duplicate(occ) }
                }
                .frame(maxWidth: .infinity)
                Button(role: .destructive) {
                    model.popoverOccurrenceId = nil
                    model.requestDelete(occ)
                } label: {
                    Image(systemName: "trash")
                }
                .disabled(!canEdit)
                .help("Löschen")
                .accessibilityLabel("Löschen")
            }
            .controlSize(.regular)
        }
        .padding(16)
    }

    @ViewBuilder
    private func row(_ label: String, @ViewBuilder value: () -> some View) -> some View {
        GridRow {
            Text(label).foregroundStyle(Theme.text2).gridColumnAlignment(.leading)
            value()
                .foregroundStyle(Theme.text1)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// „In 2 Stunden 31 Minuten“, „Läuft gerade“; `nil` für vergangene und ganztägige.
    static func distanceText(_ occ: Occurrence, now: Date) -> String? {
        guard !occ.isAllDay else { return nil }
        if occ.isRunning(now: now) { return "Läuft gerade" }
        guard occ.start > now else { return nil }
        let minutes = Int((occ.start.timeIntervalSince(now) / 60).rounded(.up))
        guard minutes < 24 * 60 else { return nil }
        let h = minutes / 60, m = minutes % 60
        let hours = h == 1 ? "1 Stunde" : "\(h) Stunden"
        let mins = m == 1 ? "1 Minute" : "\(m) Minuten"
        if h == 0 { return "In \(mins)" }
        return m == 0 ? "In \(hours)" : "In \(hours) \(mins)"
    }
}
