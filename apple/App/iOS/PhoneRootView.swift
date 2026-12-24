import Combine
import LichtungKit
import SwiftUI
import UIKit

/// iPhone (Spec 2026-12-24 §6): Tabs Heute, Kalender, Anfragen und Suche. In
/// Heute und Kalender sitzt unten das Eingabefeld, das das Blatt „Neuer Termin“
/// öffnet (`NewEventSheet`).
struct PhoneRootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    enum Tab: String, Hashable {
        case today, calendar, requests, search
    }

    /// Zuletzt gewählter Tab, bleibt über Neustarts erhalten.
    @AppStorage("phoneTab") private var tab: Tab = .today
    @State private var showsUndoAlert = false
    @State private var showsNewEvent = false
    /// Entwurf, mit dem der Editor aufgeht, sobald das Blatt zu ist (zwei Blätter zeigt SwiftUI nicht).
    @State private var pendingEditorEntry: QuickEntry?

    var body: some View {
        @Bindable var model = model
        TabView(selection: $tab) {
            NavigationStack {
                TodayView()
                    .modifier(PhoneToolbar(showsSettings: true))
                    .safeAreaInset(edge: .bottom, spacing: 0) { entryField }
            }
            .tabItem { Label("Heute", systemImage: "sun.max") }
            .tag(Tab.today)

            NavigationStack {
                PhoneCalendarView()
                    .modifier(PhoneToolbar(showsSettings: false))
                    .safeAreaInset(edge: .bottom, spacing: 0) { entryField }
            }
            .tabItem { Label("Kalender", systemImage: "calendar") }
            .tag(Tab.calendar)

            NavigationStack {
                InvitationsList { model.show($0) }
                    .navigationTitle("Anfragen")
            }
            .tabItem { Label("Anfragen", systemImage: "tray") }
            .badge(model.invitations.badgeCount)
            .tag(Tab.requests)

            NavigationStack {
                PhoneSearchView()
            }
            .tabItem { Label("Suche", systemImage: "magnifyingglass") }
            .tag(Tab.search)
        }
        .sheet(item: $model.selectedOccurrence, onDismiss: { model.detailDismissed() }) { occ in
            EventDetailView(occurrence: occ)
        }
        .sheet(isPresented: $showsNewEvent, onDismiss: openPendingEditor) {
            NewEventSheet { result in
                if case let .editor(entry) = result { pendingEditorEntry = entry }
                showsNewEvent = false
            }
            .environment(model)
        }
        .onShake { if model.undoHistory.canUndo || model.undoHistory.canRedo { showsUndoAlert = true } }
        // Wer in einer anderen App etwas kopiert hat, sieht „Einfügen“ nicht mehr (LIC-54).
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.expireClipboard(pasteboardText: Pasteboard.string) }
        }
        // Erst nach dem laufenden Durchlauf prüfen, sonst verfiele die eigene, gerade gemachte Kopie (LIC-58).
        .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in
            let appModel: AppModel = model
            Task { @MainActor in appModel.expireClipboard(pasteboardText: Pasteboard.string) }
        }
        .alert(undoAlertTitle, isPresented: $showsUndoAlert) { undoAlertActions }
    }

    /// Feld unten: sieht aus wie ein Eingabefeld, öffnet das Blatt mit Fokus.
    private var entryField: some View {
        Button { showsNewEvent = true } label: {
            HStack(spacing: 10) {
                Text("Eintragen, z. B. Zahnarzt Do 14 Uhr")
                    .foregroundStyle(Theme.text2)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Image(systemName: "plus")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.onLight)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Theme.light))
            }
            .padding(.leading, 18)
            .padding(.trailing, 7)
            .frame(height: 48)
            .background(Capsule().fill(.bar))
            .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 8)
        // Inhalt läuft nicht sichtbar um das Feld herum, sondern blendet darunter aus.
        .background(alignment: .bottom) {
            LinearGradient(stops: [.init(color: Theme.shade.opacity(0), location: 0), .init(color: Theme.shade, location: 0.35)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
        }
        .accessibilityLabel("Neuer Termin")
        .accessibilityHint("Öffnet die Eingabe als Satz")
    }

    private func openPendingEditor() {
        guard let entry = pendingEditorEntry else { return }
        pendingEditorEntry = nil
        model.openEditor(from: entry)
    }

    /// Nach dem Schütteln: „Rückgängig: Termin löschen“, sonst Wiederholen.
    private var undoAlertTitle: String {
        model.undoHistory.canUndo ? model.undoHistory.undoTitle : model.undoHistory.redoTitle
    }

    @ViewBuilder
    private var undoAlertActions: some View {
        if model.undoHistory.canUndo {
            Button("Rückgängig") { Task { await model.undo() } }
        }
        if model.undoHistory.canRedo {
            Button("Wiederholen") { Task { await model.redo() } }
        }
        Button("Abbrechen", role: .cancel) {}
    }
}

/// Knöpfe oben rechts: Rückgängig, Einfügen (nach „Kopieren“), Sync-Probleme,
/// in Heute das Zahnrad.
private struct PhoneToolbar: ViewModifier {
    @Environment(AppModel.self) private var model
    let showsSettings: Bool

    func body(content: Content) -> some View {
        let base = content
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { pasteMenu }
                ToolbarItem(placement: .topBarTrailing) { undoMenu }
            }
            .syncProblemsButton() // Konflikte, abgelehnte Änderungen (LIC-70)
        if showsSettings {
            base.phoneSettingsButton() // Einstellungen (LIC-43)
        } else {
            base
        }
    }

    /// Antippen: Rückgängig. Lange drücken: Rückgängig oder Wiederholen mit Beschriftung.
    @ViewBuilder
    private var undoMenu: some View {
        if model.undoHistory.canUndo || model.undoHistory.canRedo {
            Menu {
                Button(model.undoHistory.undoTitle) { Task { await model.undo() } }
                    .disabled(!model.undoHistory.canUndo)
                Button(model.undoHistory.redoTitle) { Task { await model.redo() } }
                    .disabled(!model.undoHistory.canRedo)
            } label: {
                Label("Rückgängig", systemImage: "arrow.uturn.backward") // Text fürs ⋯-Menü (LIC-66)
            } primaryAction: {
                Task { await model.undo() }
            }
            .accessibilityLabel(model.undoHistory.undoTitle)
        }
    }

    /// Nach „Kopieren“: Antippen fügt die Kopie am ausgewählten Tag ein (LIC-50, LIC-54).
    @ViewBuilder
    private var pasteMenu: some View {
        if let clip = model.clipboard {
            let title: String = clip.pasteTitle(on: model.selectedDay)
            Menu {
                Button(title, systemImage: "doc.on.clipboard") { paste() }
                Button("Kopie verwerfen", systemImage: "xmark", role: .destructive) { model.clipboard = nil }
            } label: {
                Label(title, systemImage: "doc.on.clipboard")
            } primaryAction: {
                paste()
            }
            .accessibilityLabel(title)
        }
    }

    private func paste() {
        let text = Pasteboard.string
        Task { await model.paste(pasteboardText: text) }
    }
}

/// Tab „Suche“: Suchfeld und Treffer; ein Treffer springt zum Tag und öffnet das Detail.
private struct PhoneSearchView: View {
    @Environment(AppModel.self) private var model
    @State private var text = ""

    var body: some View {
        Group {
            if text.trimmingCharacters(in: .whitespaces).isEmpty {
                ContentUnavailableView("Termine suchen", systemImage: "magnifyingglass",
                                       description: Text("Sucht in allen Kalendern."))
            } else {
                SearchResultsView(text: text) { model.show($0) }
            }
        }
        .navigationTitle("Suche")
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Termine suchen")
    }
}
