import SwiftUI

/// Listening together on Spotify: the way into a Jam, the one a link leads to, and who is in it once the listener is.
struct JamSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let state = app.jams.state
        SheetPage(title: Words.devicesSpotifyJams, close: { dismiss() }) {
            if let jam = state.jam {
                JamRoom(jam: jam).transition(.opacity)
            } else if let invite = state.invite {
                JamInvitation(jam: invite.jam).transition(.opacity)
            } else {
                JamDoor().transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.3), value: state)
    }
}

/// Starts a Jam or takes the link of a friend's.
private struct JamDoor: View {
    @Environment(AppModel.self) private var app
    @State private var link = ""
    @FocusState private var typing: Bool

    var body: some View {
        let jams = app.jams
        let typed = !link.trimmed.isEmpty
        VStack(spacing: 14) {
            Text(Words.devicesJamJoinDetail)
                .type(.subhead)
                .foregroundStyle(Theme.body)
                .multilineTextAlignment(.center)
            Panel {
                TextField(Words.devicesJamLinkHint, text: $link, prompt: Text(Words.devicesJamLinkHint).foregroundStyle(Theme.muted))
                    .type(.callout)
                    .foregroundStyle(Theme.title)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($typing)
                    .submitLabel(.go)
                    .onSubmit(look)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 52)
            }
            VStack(spacing: 10) {
                CapsuleButton(title: Words.devicesJamJoinTitle, filled: typed, busy: jams.busy && typed, action: look)
                    .disabled(!typed || jams.busy)
                CapsuleButton(title: Words.devicesJamStart, filled: !typed, busy: jams.busy && !typed) { jams.start() }
                    .disabled(jams.busy)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func look() {
        typing = false
        if !link.trimmed.isEmpty { app.jams.peek(link) }
    }
}

/// The Jam a link leads to, for the listener to join or not.
private struct JamInvitation: View {
    let jam: Jam

    @Environment(AppModel.self) private var app

    var body: some View {
        let host = jam.members.first { $0.host }?.name ?? ""
        VStack(spacing: 14) {
            VStack(spacing: 2) {
                Text(host.isEmpty ? Words.devicesJamInviteTitleAnonymous : Words.devicesJamInviteTitle(host: host))
                    .type(.headline)
                    .foregroundStyle(Theme.title)
                Text(Words.devicesJamInviteDetail(jam.members.count)).type(.footnote).foregroundStyle(Theme.muted)
            }
            .multilineTextAlignment(.center)
            JamMembers(jam: jam, removes: false)
            VStack(spacing: 10) {
                CapsuleButton(title: Words.devicesJamInviteJoin, busy: app.jams.busy) { app.jams.join() }
                CapsuleButton(title: Words.commonCancel, filled: false) { app.jams.dismiss() }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// The Jam the listener is in, with its link for the one who started it.
private struct JamRoom: View {
    let jam: Jam

    @Environment(AppModel.self) private var app
    @State private var copied = false

    var body: some View {
        VStack(spacing: 14) {
            JamMembers(jam: jam, removes: jam.owner)
            if let link = jam.link {
                Panel {
                    row(Words.devicesJamCopy, icon: copied ? "check" : "copy") {
                        UIPasteboard.general.string = link
                        copied = true
                    }
                    PanelLine(lead: 52)
                    row(Words.share, icon: "link") { Share.present(link) }
                }
            }
            CapsuleButton(title: jam.owner ? Words.devicesJamEnd : Words.devicesJamLeave, filled: false) {
                app.jams.leave()
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func row(_ title: String, icon: String, run: @escaping () -> Void) -> some View {
        Button {
            Haptic.tap()
            run()
        } label: {
            SettingRow(title: title, icon: icon) {}
        }
        .buttonStyle(RowPressStyle())
    }
}

/// Everybody in the Jam. A tap on somebody else opens their profile, and the one who started it `removes` them.
private struct JamMembers: View {
    let jam: Jam
    let removes: Bool

    @Environment(AppModel.self) private var app
    @Environment(Shell.self) private var shell
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Panel {
            ForEach(Array(jam.members.enumerated()), id: \.element.id) { index, member in
                if index > 0 { PanelLine(lead: 64) }
                MemberRow(
                    name: member.name, image: member.image, host: member.host, you: member.you,
                    open: member.you || member.username.isEmpty ? nil : { open(member) },
                    remove: removes && !member.you ? { app.jams.remove(member) } : nil)
            }
        }
    }

    private func open(_ member: JamMember) {
        dismiss()
        shell.go(.profile(provider: "spotify", id: member.username, name: member.name, cover: member.image))
    }
}
