import LichtungKit
import SwiftUI

/// Welche Seite gerade zu sehen ist: `scope` trennt die Ansichten (Tag, Woche,
/// Monat, Jahr), `index` zählt die Seiten darin. Nur innerhalb derselben
/// Ansicht gleitet der Inhalt; ein Wechsel der Ansicht blendet über.
struct PageKey: Equatable {
    var scope: Int
    var index: Int

    /// Tag als fortlaufende Zahl, für Tag und 3 Tage.
    static func day(_ day: LocalDate, scope: Int = 0) -> PageKey {
        PageKey(scope: scope, index: epoch.days(until: day))
    }

    /// Monat als fortlaufende Zahl.
    static func month(_ day: LocalDate, scope: Int = 2) -> PageKey {
        PageKey(scope: scope, index: day.year * 12 + day.month)
    }

    private static let epoch = LocalDate(year: 2000, month: 1, day: 1)
}

/// Blättern mit Bewegung.
///
/// Ziehen (iPhone): Der Inhalt folgt dem Finger. Reicht der Zug (`SwipeStep`,
/// auch ein kurzer schneller Wisch), gleitet er hinaus und die neue Seite von
/// der anderen Seite herein; sonst federt er zurück. Senkrecht scrollt
/// weiterhin, solange nur waagerecht geblättert wird.
///
/// Ohne Ziehen (Pfeile, Tastatur, Trackpad, „Heute“, Tipp in den Mini-Monat)
/// gleitet die neue Seite kurz aus der Richtung herein. Mit „Bewegung
/// reduzieren“ wechselt der Inhalt ohne Gleiten.
struct PageMotion: ViewModifier {
    enum Axes { case horizontal, vertical, both }

    let key: PageKey
    var axes: Axes = .horizontal
    /// Richtung des kurzen Hereingleitens bei Wechseln ohne Ziehen.
    var nudgeAxis: Axis = .horizontal
    /// Abschneiden, wenn der Inhalt beim Gleiten über Nachbarn laufen würde.
    var clips = false
    /// −1 zurück, +1 vor. `nil`: kein Ziehen, nur Hereingleiten.
    var onSwipe: (@MainActor (Int) -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offset: CGSize = .zero
    @State private var fade = 1.0
    @State private var size: CGSize = .zero
    /// Richtung des laufenden Zugs, sobald sie feststeht.
    @State private var locked: Axis?
    /// Der nächste Seitenwechsel kommt aus einem Zug und gleitet schon.
    @State private var fromSwipe = false

    func body(content: Content) -> some View {
        content
            .offset(offset)
            .opacity(fade)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .modifier(Clip(active: clips))
            // Ohne Ziehen bleiben nur die Gesten im Inhalt.
            .gesture(drag, including: onSwipe == nil ? .subviews : .all)
            .onChange(of: key) { old, new in
                if fromSwipe {
                    fromSwipe = false
                } else if old.scope == new.scope, old.index != new.index {
                    nudge(new.index > old.index ? 1 : -1)
                }
            }
            #if os(iOS)
            .sensoryFeedback(.selection, trigger: key) { old, new in
                onSwipe != nil && old.scope == new.scope
            }
            #endif
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 20)
            .onChanged { value in
                let t = value.translation
                if locked == nil {
                    fromSwipe = false
                    locked = abs(t.width) >= abs(t.height) ? .horizontal : .vertical
                }
                guard let axis = locked, allows(axis), !reduceMotion else { return }
                offset = axis == .horizontal ? CGSize(width: t.width, height: 0) : CGSize(width: 0, height: t.height)
            }
            .onEnded { value in
                defer { locked = nil }
                guard let axis = locked, allows(axis), let step = step(value, axis: axis) else {
                    withAnimation(.snappy(duration: 0.3)) { offset = .zero }
                    return
                }
                page(step, axis: axis)
            }
    }

    private func allows(_ axis: Axis) -> Bool {
        switch axes {
        case .horizontal: axis == .horizontal
        case .vertical: axis == .vertical
        case .both: true
        }
    }

    /// Schritt aus dem Zug; ein kurzer schneller Wisch zählt mit seinem Schwung.
    private func step(_ value: DragGesture.Value, axis: Axis) -> Int? {
        let pick: (CGSize) -> Int? = { t in
            axis == .horizontal
                ? SwipeStep.horizontal(dx: t.width, dy: t.height)
                : SwipeStep.vertical(dx: t.width, dy: t.height)
        }
        return pick(value.translation) ?? pick(value.predictedEndTranslation)
    }

    private func vector(_ amount: CGFloat, _ axis: Axis) -> CGSize {
        axis == .horizontal ? CGSize(width: amount, height: 0) : CGSize(width: 0, height: amount)
    }

    /// Hinaus, Seite wechseln, von der anderen Seite herein.
    private func page(_ step: Int, axis: Axis) {
        guard let onSwipe else { return }
        guard !reduceMotion else {
            offset = .zero
            onSwipe(step)
            return
        }
        let extent = axis == .horizontal ? size.width : size.height
        let out = -CGFloat(step) * extent
        withAnimation(.easeIn(duration: 0.14)) {
            offset = vector(out, axis)
        } completion: {
            fromSwipe = true
            onSwipe(step)
            offset = vector(-out, axis)
            // Erst im nächsten Durchlauf, sonst liefe die Bewegung von der alten Seite aus.
            DispatchQueue.main.async {
                withAnimation(.snappy(duration: 0.32)) { offset = .zero }
            }
        }
    }

    /// Kurz aus der Richtung herein, ohne Ziehen.
    private func nudge(_ direction: Int) {
        guard !reduceMotion else { return }
        offset = vector(CGFloat(direction) * 28, nudgeAxis)
        fade = 0.4
        DispatchQueue.main.async {
            withAnimation(.snappy(duration: 0.3)) {
                offset = .zero
                fade = 1
            }
        }
    }

    private struct Clip: ViewModifier {
        let active: Bool
        func body(content: Content) -> some View {
            if active { content.clipped() } else { content }
        }
    }
}

extension View {
    func pageMotion(_ key: PageKey, axes: PageMotion.Axes = .horizontal, nudgeAxis: Axis = .horizontal,
                    clips: Bool = false, onSwipe: (@MainActor (Int) -> Void)? = nil) -> some View {
        modifier(PageMotion(key: key, axes: axes, nudgeAxis: nudgeAxis, clips: clips, onSwipe: onSwipe))
    }
}
