import AVFAudio
import AVKit
import SwiftUI

/// The speaker or the headphones the phone plays on. A tap opens the system's own list of them.
struct OutputRow: View {
    @State private var output = Self.current
    @State private var list = AVRoutePickerView()

    var body: some View {
        Button {
            Haptic.tap()
            open()
        } label: {
            SettingRow(title: Words.settingsGroupOutput, icon: "speaker", detail: output ?? Words.thisPhone) {}
        }
        .buttonStyle(RowPressStyle())
        .background { SystemOutputs(list: list).opacity(0).accessibilityHidden(true) }
        .onReceive(
            NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification).receive(on: DispatchQueue.main)
        ) { _ in output = Self.current }
    }

    /// Presses the system's button for AirPlay, since nothing else can open that list.
    private func open() {
        let button = list.subviews.lazy.compactMap { $0 as? UIButton }.first
        button?.sendActions(for: .touchUpInside)
    }

    /// What the system calls the output, or nothing for the phone's own speaker.
    private static var current: String? {
        let output = AVAudioSession.sharedInstance().currentRoute.outputs.first
        return output?.portType == .builtInSpeaker ? nil : output?.portName
    }
}

/// The system's button for AirPlay, which has to be on the screen for its list to open.
private struct SystemOutputs: UIViewRepresentable {
    let list: AVRoutePickerView

    func makeUIView(context: Context) -> AVRoutePickerView { list }

    func updateUIView(_ list: AVRoutePickerView, context: Context) {}
}
