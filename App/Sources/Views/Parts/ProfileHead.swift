import SwiftUI

/// The line under an account's name: how many follow it and how many it follows, which open the lists of
/// them, and its handle. The handle goes first where the line is short.
struct ProfileFacts: View {
    let profile: ProfileModel

    var body: some View {
        let detail = profile.detail
        ViewThatFits(in: .horizontal) {
            line(detail, handle: true)
            line(detail, handle: false)
            line(detail, handle: false).minimumScaleFactor(0.6)
        }
        .type(.footnote)
        .monospacedDigit()
        .foregroundStyle(Theme.muted)
        .lineLimit(1)
        .ghosted(detail == nil && profile.load.waits, as: .footnote, width: 170)
        .padding(.horizontal, 32)
    }

    private func line(_ detail: ProfileDetail?, handle: Bool) -> some View {
        let named = handle ? detail?.handle.map { "@\($0)" } : nil
        let counts = ProfileCircle.allCases.compactMap { circle in detail?.count(of: circle).map { (circle, $0) } }
        return HStack(spacing: 0) {
            // Keeps the place of the line for an account that tells nothing.
            if counts.isEmpty, named == nil { Text(" ") }
            ForEach(Array(counts.enumerated()), id: \.element.0) { index, count in
                if index > 0 { Text(" · ") }
                PeopleCount(profile: profile, circle: count.0, count: count.1)
            }
            if let named {
                if !counts.isEmpty { Text(" · ") }
                Text(named)
            }
        }
    }
}

/// How many people stand on one side of an account, as a link to the list of them where there is one.
private struct PeopleCount: View {
    let profile: ProfileModel
    let circle: ProfileCircle
    let count: UInt64

    @Environment(Shell.self) private var shell

    var body: some View {
        let words = circle.counted(count)
        // A list of nobody is no page worth opening.
        if let detail = profile.detail, detail.listed, count > 0 {
            Button {
                shell.go(.people(provider: profile.provider, id: profile.id, circle: circle, name: detail.account.name))
            } label: {
                Text(words).type(.footnoteMedium).foregroundStyle(Theme.body)
                    .contentShape(Rectangle().inset(by: -13))
            }
            .buttonStyle(PressStyle(scale: 0.97))
        } else {
            Text(words)
        }
    }
}

/// What the page of an account has in the place of Play: the way to follow it, and to the artist it also is.
struct ProfileButtons: View {
    let profile: ProfileModel
    let palette: Palette

    @Environment(Shell.self) private var shell

    /// Whether there is any button, or one may still come.
    static func has(_ profile: ProfileModel) -> Bool {
        profile.mayFollow || profile.followed != nil || profile.detail?.artistId != nil
    }

    var body: some View {
        if let followed = profile.followed {
            Button { profile.toggleFollow() } label: {
                HStack(spacing: 7) {
                    Icon(followed ? "check" : "plus", size: 17, weight: 2.4)
                    Text(followed ? Words.userFollowed : Words.userFollow).type(.calloutSemi).contentTransition(.opacity)
                }
                .foregroundStyle(followed ? Theme.title : palette.ink)
                .frame(width: 142, height: 44)
                .ground(tint: followed ? nil : palette.accent, in: Capsule())
                .animation(.easeOut(duration: 0.18), value: followed)
            }
            .buttonStyle(GroundPress())
            .accessibilityAddTraits(followed ? .isSelected : [])
        } else if profile.mayFollow {
            Capsule().fill(Theme.ink.opacity(0.08)).frame(width: 142, height: 44).accessibilityHidden(true)
        }
        if let artist = profile.artist {
            RoundButton(icon: "guitar", label: Words.menuGoToArtist) { shell.go(artist) }
        }
    }
}

/// What can be done with an account, in the menu of its page.
struct ProfileActions: View {
    let profile: ProfileModel

    @Environment(Shell.self) private var shell

    /// Whether the menu has anything in it.
    static func has(_ profile: ProfileModel) -> Bool {
        profile.followed != nil || profile.artist != nil || profile.detail?.url != nil
    }

    var body: some View {
        if let followed = profile.followed {
            Button { profile.toggleFollow() } label: {
                Label(followed ? Words.unfollow : Words.userFollow, icon: followed ? "x" : "plus")
            }
        }
        if let artist = profile.artist {
            Button { shell.go(artist) } label: { Label(Words.menuGoToArtist, icon: "guitar") }
        }
        if let url = profile.detail?.url {
            Button { Share.present(url) } label: { Label(Words.share, icon: "link") }
        }
    }
}

/// The wide picture an account put at the top of its page. It runs out into the page under it.
struct ProfileBanner: View {
    let address: String?

    @Environment(\.colorScheme) private var scheme
    @State private var picture: UIImage?

    /// How far down from the edge of the screen it reaches.
    private nonisolated static let height: CGFloat = 230

    var body: some View {
        // The ground has its size before the picture, which would slide into its place as it fades in otherwise.
        Color.clear
            .overlay {
                if let picture = picture ?? ImageStore.shared.ready(address) {
                    Image(uiImage: picture).resizable().scaledToFill().transition(.opacity)
                }
            }
            .frame(height: Self.height)
            .clipped()
            // The clock has to read over any picture.
            .overlay(alignment: .top) {
                LinearGradient(
                    stops: [
                        .init(color: Theme.background.opacity(0.55), location: 0.35),
                        .init(color: Theme.background.opacity(0), location: 1),
                    ], startPoint: .top, endPoint: .bottom
                )
                .frame(height: 110)
            }
            .mask {
                LinearGradient(
                    stops: (0...8).map { step in
                        let t = CGFloat(step) / 8
                        return .init(color: .black.opacity(1 - t * t * (3 - 2 * t)), location: 0.2 + t * 0.8)
                    }, startPoint: .top, endPoint: .bottom)
            }
            .opacity(scheme == .light ? 0.75 : 0.6)
            .visualEffect { banner, proxy in
                // A pull past the top makes it grow, so its edge never shows.
                let over = max(0, proxy.frame(in: .named(CardSpace.page)).minY)
                return banner.scaleEffect(1 + over / Self.height, anchor: .top).offset(y: -over)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: address) {
                let found = await ImageStore.shared.image(for: address)
                if !Task.isCancelled { withAnimation(.easeOut(duration: 0.3)) { picture = found } }
            }
    }
}

extension ProfileModel {
    /// The artist page of the same account.
    var artist: Route? {
        guard let detail, let artist = detail.artistId else { return nil }
        return .artist(provider: provider, id: artist, name: detail.account.name, cover: detail.account.cover)
    }
}

extension ProfileDetail {
    func count(of circle: ProfileCircle) -> UInt64? {
        switch circle {
        case .followers: followers
        case .following: following
        }
    }
}

extension ProfileCircle: CaseIterable {
    public static let allCases: [ProfileCircle] = [.followers, .following]

    var title: String {
        switch self {
        case .followers: Words.peopleFollowers
        case .following: Words.peopleFollowing
        }
    }

    /// What a list of nobody says.
    var vacancy: String {
        switch self {
        case .followers: Words.peopleFollowersEmpty
        case .following: Words.peopleFollowingEmpty
        }
    }

    /// How many people are on the side, in words.
    func counted(_ count: UInt64) -> String {
        switch self {
        case .followers: Words.userFollowers(count, value: count.formatted())
        case .following: Words.userFollowing(count, value: count.formatted())
        }
    }
}
