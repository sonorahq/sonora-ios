import SwiftUI

/// Listening together: the way into a Sonora Session, and who is in it once the listener is.
struct SessionSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let sessions = app.listening
        SheetPage(title: sessions.current == nil ? Words.playerSessions : Words.session, close: { dismiss() }) {
            if let session = sessions.current {
                SessionRoom(session: session).transition(.opacity)
            } else {
                SessionDoor().transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.3), value: sessions.current == nil)
        .onAppear { sessions.watched = true }
        .onDisappear {
            sessions.watched = false
            sessions.forgetFailure()
        }
    }
}

/// Takes a friend's code or starts a session of the listener's own.
private struct SessionDoor: View {
    @Environment(AppModel.self) private var app
    @State private var code = ""
    /// Whether the server was asked to join rather than to start, which decides the button that waits.
    @State private var joins = false
    @FocusState private var typing: Bool

    var body: some View {
        let sessions = app.listening
        let whole = code.count == CodeSlots.length
        VStack(spacing: 14) {
            if let failure = sessions.failure { FailureNote(text: failure) }
            Text(Words.devicesSessionJoinDetail)
                .type(.subhead)
                .foregroundStyle(Theme.body)
                .multilineTextAlignment(.center)
            CodeSlots(code: $code)
                .focused($typing)
                .padding(.bottom, 8)
            VStack(spacing: 10) {
                CapsuleButton(title: Words.devicesSessionJoinConfirm, filled: whole, busy: sessions.joining && joins) {
                    joins = true
                    typing = false
                    sessions.join(code)
                }
                .disabled(!whole || sessions.joining)
                CapsuleButton(title: Words.devicesSessionStart, filled: !whole, busy: sessions.joining && !joins) {
                    joins = false
                    typing = false
                    sessions.start()
                }
                .disabled(sessions.joining)
            }
        }
        .frame(maxWidth: .infinity)
        .animation(.smooth(duration: 0.3), value: sessions.failure)
        .onChange(of: code) { sessions.forgetFailure() }
        .onChange(of: sessions.failure) { _, failure in
            if let failure { AccessibilityNotification.Announcement(failure).post() }
        }
    }
}

/// Six slots for the digits of a code, in two groups of three. A text field over them takes the
/// typing and what is pasted, and is never seen itself.
private struct CodeSlots: View {
    @Binding var code: String

    static let length = 6

    @FocusState private var typing: Bool

    var body: some View {
        let digits = Array(code)
        HStack(spacing: 8) {
            ForEach(0..<Self.length, id: \.self) { index in
                Text(index < digits.count ? String(digits[index]) : "")
                    .type(.title2)
                    .monospacedDigit()
                    .foregroundStyle(Theme.title)
                    .frame(maxWidth: 46, minHeight: 56)
                    .background(
                        Theme.ink.opacity(typing && index == min(digits.count, Self.length - 1) ? 0.18 : 0.08),
                        in: .smooth(Radius.thumb)
                    )
                    .padding(.trailing, index == 2 ? 10 : 0)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .overlay {
            TextField("", text: $code)
                .keyboardType(.numberPad)
                .focused($typing)
                .foregroundStyle(.clear)
                .tint(.clear)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .accessibilityLabel(Words.devicesSessionCode)
        }
        .onChange(of: code) { before, typed in
            // A digit after a whole code is the first one of another.
            let again = before.count == Self.length && typed.count > Self.length && typed.hasPrefix(before)
            let digits = (again ? String(typed.dropFirst(Self.length)) : typed).filter { $0.isASCII && $0.isNumber }
            let kept = String(digits.prefix(Self.length))
            if kept != typed { code = kept }
        }
    }
}

/// The code of the session and everybody in it.
private struct SessionRoom: View {
    let session: SharedSession

    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 2) {
                CopyCode(code: session.code, shown: spaced)
                if !session.anyService {
                    Text(Words.devicesSessionCodeDetail(provider: session.service))
                        .type(.footnote)
                        .foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.center)
                }
            }
            Panel {
                ForEach(Array(session.members.enumerated()), id: \.element.id) { index, member in
                    if index > 0 { PanelLine(lead: 64) }
                    MemberRow(
                        name: member.name, image: member.image, detail: member.service, host: member.host, you: member.you,
                        remove: session.hosting && !member.you ? { app.listening.remove(member) } : nil)
                }
            }
            .opacity(session.reconnecting ? 0.5 : 1)
            CapsuleButton(title: session.hosting ? Words.devicesSessionEnd : Words.devicesSessionLeave, filled: false) {
                app.listening.leave()
            }
            if session.reconnecting {
                Text(Words.devicesSessionReconnecting).type(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .frame(maxWidth: .infinity)
        .animation(.smooth(duration: 0.3), value: session)
    }

    /// The code in two groups, the way it is read out.
    private var spaced: String { "\(session.code.prefix(3)) \(session.code.dropFirst(3))" }
}

/// Somebody the listener is together with. A tap opens what `open` leads to, and `remove` sends them out.
struct MemberRow: View {
    let name: String
    let image: String?
    var detail: String?
    let host: Bool
    let you: Bool
    var open: (() -> Void)?
    var remove: (() -> Void)?

    var body: some View {
        let shown = you ? Words.devicesJamYou : name.isEmpty ? Words.guest : name
        if let open {
            Button(action: open) { row(shown) }.buttonStyle(RowPressStyle())
        } else {
            row(shown)
        }
    }

    private func row(_ shown: String) -> some View {
        HStack(spacing: 12) {
            AccountBadge(name: name, avatar: image, size: 36).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(shown).type(.calloutMedium).foregroundStyle(Theme.title).fadesOut(shown)
                if let detail {
                    Text(detail).type(.footnote).foregroundStyle(Theme.muted)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            if host { Text(Words.devicesJamHost).type(.footnote).foregroundStyle(Theme.muted) }
            if let remove {
                Button {
                    Haptic.tap()
                    remove()
                } label: {
                    Text(Words.settingsSoloistRemove)
                        .type(.subheadMedium)
                        .foregroundStyle(Theme.title)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 36)
                        .ground(in: Capsule(), fill: Theme.ink.opacity(0.11))
                        .contentShape(Capsule().inset(by: -4))
                }
                .buttonStyle(GroundPress())
                .accessibilityLabel(Words.devicesJamRemoveMember(name: shown))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: Theme.pitch)
    }
}
