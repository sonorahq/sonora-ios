import SwiftUI
import UIKit

/// The equalizer: a preset or a curve drawn with a finger, bass and treble over it, and the
/// limiter that keeps a boost from clipping.
struct EqualizerSettings: View {
    @Environment(SettingsModel.self) private var model

    var body: some View {
        StackPage(title: Words.settingsEqualizer, room: .list) {
            if let sound = model.preferences.equalizer { controls(sound) }
        }
    }

    @ViewBuilder private func controls(_ sound: EqualizerSound) -> some View {
        Section {
            SwitchRow(title: Words.settingsEqualizer, on: sound.on) { on in model.change { $0.setEqualizer(on: on) } }
            presets(sound)
        }
        Section {
            CurveEditor(sound: sound) { gains, settled in
                model.change { $0.drawCurve(gains: gains, settled: settled) }
            }
            .listRowInsets(EdgeInsets())
        }
        Section {
            tone(Words.equalizerBass, sound.bass, on: sound.on) { model.core.setTone(bass: $0, treble: sound.treble, settled: $1) }
            tone(Words.equalizerTreble, sound.treble, on: sound.on) { model.core.setTone(bass: sound.bass, treble: $0, settled: $1) }
        }
        Section {
            SwitchRow(title: Words.equalizerLimiter, on: sound.limiter) { on in
                model.change { $0.setLimiter(on: on) }
            }
        }
    }

    /// The presets, and the listener's own curve once there is one.
    private func presets(_ sound: EqualizerSound) -> some View {
        Picker(
            selection: Binding(
                get: { sound.preset },
                set: { preset in
                    model.change { if let preset { $0.playPreset(preset: preset) } else { $0.playDrawnCurve() } }
                })
        ) {
            ForEach(EqualizerPreset.all, id: \.self) { Text($0.title).tag(EqualizerPreset?.some($0)) }
            if sound.drawn || sound.preset == nil { Text(Words.settingsEqualizerCustom).tag(EqualizerPreset?.none) }
        } label: {
            RowName(title: Words.preset)
        }
        .pickerStyle(.menu)
        .tint(Theme.muted)
    }

    private func tone(
        _ title: String, _ value: Double, on: Bool, set: @escaping (Double, Bool) -> Void
    ) -> some View {
        ToneRow(title: title, value: value, reach: model.core.toneReach(), on: on) { value, settled in
            model.change { _ in set(value, settled) }
        }
    }
}

/// The system's slider for bass or treble, which fills from its middle and settles when the finger lifts.
private struct ToneRow: View {
    let title: String
    let value: Double
    let reach: Double
    /// Whether the equalizer is on. The line is grey while it is not.
    let on: Bool
    let set: (Double, Bool) -> Void

    @Environment(Player.self) private var player
    /// The value under the finger, which can lift before the view hears of its last move.
    @State private var held: Double?

    private static let step = 0.5

    var body: some View {
        VStack(spacing: 4) {
            LabeledContent {
                Text(decibels(value)).monospacedDigit().foregroundStyle(Theme.muted)
            } label: {
                RowName(title: title)
            }
            .accessibilityHidden(true)
            slider
                .tint(on ? player.palette.accent : .gray)
                .accessibilityValue(decibels(value))
        }
    }

    @ViewBuilder private var slider: some View {
        let place = Binding(get: { held ?? value }, set: slide)
        if #available(iOS 26, *) {
            Slider(value: place, in: -reach...reach, neutralValue: 0) { Text(title) } onEditingChanged: { edit($0) }
        } else {
            Slider(value: place, in: -reach...reach) { Text(title) } onEditingChanged: { edit($0) }
        }
    }

    /// Takes the value the slider is at, on a step.
    private func slide(_ value: Double) {
        let next = (value / Self.step).rounded() * Self.step
        guard next != held ?? self.value else { return }
        if next == 0 { Haptic.tick() }
        if held != nil { held = next }
        // VoiceOver moves the slider without a finger that would lift.
        set(next, held == nil)
    }

    private func edit(_ begins: Bool) {
        if begins { return held = value }
        if let held { set(held, true) }
        held = nil
    }
}

/// The curve over ten bands an octave apart. A finger moves a band only by its point. Anywhere else
/// on the panel it belongs to the page.
private struct CurveEditor: View {
    let sound: EqualizerSound
    /// Takes the gains, and whether the finger lifted.
    let draw: ([Double], Bool) -> Void

    @Environment(Player.self) private var player
    @State private var held: Held?
    /// Where the graph begins below the top of the panel.
    @State private var top: CGFloat = 0

    /// The band under the finger, with its gain when the finger took it. The gains are kept here too,
    /// since the finger can lift before the view hears of its last move.
    private struct Held {
        let band: Int
        let from: Double
        var gains: [Double]
    }

    /// The most a finger can lift or cut a band, in decibels, and what the graph is tall for.
    private static let reach = 12.0
    private static let height: CGFloat = 200
    private static let side: CGFloat = 12
    /// How far from the middle of a point a finger still takes it.
    private static let grip: CGFloat = 24
    private static let panel = "curve"
    private static let names = ["31", "63", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"]

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text(Words.unitDb(value: "+12"))
                Spacer()
                Text(held.map { "\(Words.unitHz(value: Self.names[$0.band]))  \(decibels($0.gains[$0.band]))" } ?? " ")
                    .monospacedDigit()
                    .foregroundStyle(Theme.title)
            }
            .accessibilityHidden(true)
            GeometryReader { box in graph(box.size) }
                .frame(height: Self.height)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.panel)).minY } action: { top = $0 }
            ZStack {
                GeometryReader { box in
                    ForEach(0..<Self.names.count, id: \.self) { band in
                        Text(Self.names[band])
                            .foregroundStyle(held?.band == band ? Theme.title : Theme.muted)
                            .fixedSize()
                            .position(x: Self.x(band, in: box.size.width), y: 8)
                    }
                }
            }
            .frame(height: 16)
            .accessibilityHidden(true)
        }
        .type(.caption2)
        // Ten names have to fit side by side.
        .dynamicTypeSize(...DynamicTypeSize.large)
        .foregroundStyle(Theme.muted)
        .padding(.horizontal, Self.side)
        .padding(.vertical, 14)
        .overlay {
            DragField(
                start: .free, began: take, moved: drag, ended: settle,
                holds: { band(at: $0, in: $1.width) != nil }
            )
            .accessibilityHidden(true)
        }
        .coordinateSpace(.named(Self.panel))
    }

    private func graph(_ size: CGSize) -> some View {
        let line = sound.on ? player.palette.accent : Color(white: 0.52)
        return ZStack(alignment: .topLeading) {
            ForEach([-12.0, -6, 0, 6, 12], id: \.self) { gain in
                Rectangle()
                    .fill(Theme.ink.opacity(gain == 0 ? 0.18 : 0.06))
                    .frame(height: 0.5)
                    .offset(y: Self.y(gain, in: size.height))
            }
            Response(gains: sound.response, reach: Self.reach, closed: true)
                .fill(LinearGradient(colors: [line.opacity(0.28), line.opacity(0.02)], startPoint: .top, endPoint: .bottom))
            Response(gains: sound.response, reach: Self.reach, closed: false)
                .stroke(line, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            ForEach(Array(sound.gains.enumerated()), id: \.offset) { band, gain in
                let lifted = held?.band == band
                Circle()
                    .fill(line)
                    .overlay { Circle().strokeBorder(Theme.surface, lineWidth: 2) }
                    .frame(width: lifted ? 22 : 14, height: lifted ? 22 : 14)
                    .animation(.spring(duration: 0.2), value: lifted)
                    .position(x: Self.x(band, in: size.width), y: Self.y(gain, in: size.height))
                    .accessibilityElement()
                    .accessibilityLabel(Self.spoken(band))
                    .accessibilityValue(decibels(gain))
                    // By frequency. Without it the highest point on the curve is read first.
                    .accessibilitySortPriority(Double(-band))
                    .accessibilityAdjustableAction { way in
                        set(band, Self.fitting(gain + (way == .increment ? 1 : -1)), settled: true)
                    }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func take(at place: CGPoint, of size: CGSize) {
        guard let band = band(at: place, in: size.width) else { return }
        Haptic.tap()
        held = Held(band: band, from: sound.gains[band], gains: sound.gains)
    }

    private func drag(_ offset: CGSize) {
        guard var next = held else { return }
        let last = next.gains[next.band]
        let gain = Self.fitting(next.from - Double(offset.height / Self.height) * Self.reach * 2)
        guard gain != last else { return }
        if (last > 0) != (gain > 0) { Haptic.tick() }
        next.gains[next.band] = gain
        held = next
        draw(next.gains, false)
    }

    private func settle() {
        guard let held else { return }
        draw(held.gains, true)
        self.held = nil
    }

    private func set(_ band: Int, _ gain: Double, settled: Bool) {
        var gains = sound.gains
        gains[band] = gain
        draw(gains, settled)
    }

    /// The band whose point lies under a finger at `place` on a panel this wide.
    private func band(at place: CGPoint, in width: CGFloat) -> Int? {
        let away = sound.gains.enumerated().map { band, gain in
            hypot(
                Self.side + Self.x(band, in: width - Self.side * 2) - place.x,
                top + Self.y(gain, in: Self.height) - place.y)
        }
        guard let least = away.min(), least <= Self.grip else { return nil }
        return away.firstIndex(of: least)
    }

    /// A gain within reach of the graph, in tenths of a decibel.
    private static func fitting(_ gain: Double) -> Double {
        (min(reach, max(-reach, gain)) * 10).rounded() / 10
    }

    /// A band's name as VoiceOver reads it.
    private static func spoken(_ band: Int) -> String {
        let name = names[band]
        return Words.unitHz(value: name.hasSuffix("k") ? "\(name.dropLast())000" : name)
    }

    /// Where a band stands on an axis from 20 Hz to 20 kHz on which every octave is as wide.
    private static func x(_ band: Int, in width: CGFloat) -> CGFloat {
        width * CGFloat(log(31.25 * pow(2, Double(band)) / 20) / log(1000))
    }

    fileprivate static func y(_ gain: Double, in height: CGFloat) -> CGFloat {
        height * CGFloat(0.5 - min(reach, max(-reach, gain)) / (reach * 2))
    }

    /// What is heard, as a line, or with the ground under it when `closed`.
    private struct Response: Shape {
        let gains: [Double]
        let reach: Double
        let closed: Bool

        func path(in rect: CGRect) -> Path {
            guard gains.count > 1 else { return Path() }
            let step = rect.width / CGFloat(gains.count - 1)
            var path = Path()
            path.addLines(
                gains.enumerated().map { index, gain in
                    CGPoint(x: CGFloat(index) * step, y: CurveEditor.y(gain, in: rect.height))
                })
            if closed {
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                path.addLine(to: CGPoint(x: 0, y: rect.maxY))
                path.closeSubpath()
            }
            return path
        }
    }
}

/// A gain with its sign, `+3.5 dB`.
private func decibels(_ gain: Double) -> String {
    let gain = abs(gain) < 0.05 ? 0 : gain
    return Words.unitDb(value: "\(gain > 0 ? "+" : "")\(gain.formatted(.number.precision(.fractionLength(0...1))))")
}

extension EqualizerPreset {
    fileprivate static let all: [EqualizerPreset] = [
        .flat, .bassBoost, .bassReducer, .trebleBoost, .vocal, .rock, .pop, .jazz, .classical, .electronic, .acoustic,
        .loudness,
    ]

    fileprivate var title: String {
        switch self {
        case .flat: Words.settingsEqualizerFlat
        case .bassBoost: Words.settingsEqualizerBassBoost
        case .bassReducer: Words.settingsEqualizerBassReducer
        case .trebleBoost: Words.settingsEqualizerTrebleBoost
        case .vocal: Words.settingsEqualizerVocal
        case .rock: Words.settingsEqualizerRock
        case .pop: Words.settingsEqualizerPop
        case .jazz: Words.settingsEqualizerJazz
        case .classical: Words.settingsEqualizerClassical
        case .electronic: Words.settingsEqualizerElectronic
        case .acoustic: Words.settingsEqualizerAcoustic
        case .loudness: Words.settingsEqualizerLoudness
        }
    }
}
