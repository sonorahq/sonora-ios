import SwiftUI
import UIKit

/// What the app is, under which licence, whose work is in it, and its log.
struct AboutPage: View {
    @Environment(SettingsModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var log: SharedFile?

    private struct SharedFile: Identifiable {
        let url: URL
        var id: URL { url }
    }

    var body: some View {
        StackPage(title: Words.settingsPageAbout, room: .list) {
            Section {
                VStack(spacing: 0) {
                    Waveform().frame(width: 72, height: 72).accessibilityHidden(true)
                    Text("Sonora").type(.title2).foregroundStyle(Theme.title).padding(.top, 8)
                    Text(version).type(.subhead).foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
            Section {
                LinkRow(title: Words.settingsLicense, value: "GPL-3.0 or later", route: .notice(.sonora))
                webRow(Words.settingsSource, to: "https://github.com/sonorahq/sonora-ios")
                webRow(Words.settingsPrivacy, to: "https://github.com/sonorahq/sonora/blob/main/docs/PRIVACY.md")
            }
            Section {
                ForEach(SheetRoute.Notice.allCases.dropFirst(), id: \.self) { notice in
                    LinkRow(title: notice.title, value: notice.licence, route: .notice(notice))
                }
            } header: {
                ListHead(Words.notices)
            }
            Section {
                Button(action: export) {
                    LabeledContent(Words.shareLog) { Icon("upload", size: 17).foregroundStyle(Theme.faint) }
                }
                .painted()
            }
        }
        .sheet(item: $log) { ShareSheet(file: $0.url).presentationDetents([.medium, .large]).ignoresSafeArea() }
    }

    /// A row that opens a web page in the browser.
    private func webRow(_ title: String, to address: String) -> some View {
        Button {
            if let page = URL(string: address) { openURL(page) }
        } label: {
            LabeledContent(title) {
                Icon("square-arrow-out-up-right", size: 17).foregroundStyle(Theme.faint)
            }
        }
        .painted()
        .accessibilityAddTraits(.isLink)
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        return Words.settingsSoloistReady(version: "\(version) (\(build))")
    }

    private func export() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("sonora.log")
        do {
            try model.core.exportLog(path: file.path)
            log = SharedFile(url: file)
        } catch {
            NSLog("the log is not exported: %@", String(describing: error))
        }
    }
}

/// The system's sheet for sending a file on.
private struct ShareSheet: UIViewControllerRepresentable {
    let file: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [file], applicationActivities: nil)
    }

    func updateUIViewController(_ sheet: UIActivityViewController, context: Context) {}
}

/// One licence, or the licences of every Rust crate, as they ship in the app.
struct NoticePage: View {
    let notice: SheetRoute.Notice

    @State private var blocks: [NoticeBlock] = []

    var body: some View {
        StackPage(title: notice.title) {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                    switch block {
                    case .crates(let names):
                        Text(names)
                            .type(.footnoteSemi)
                            .foregroundStyle(Theme.title)
                            .padding(.top, index > 0 ? 20 : 0)
                            .accessibilityAddTraits(.isHeader)
                    case .paragraph(let text):
                        Text(text).type(.footnote).foregroundStyle(Theme.body)
                    }
                }
            }
        }
        .task {
            // The crates' texts take a moment to read, which must not hold up the way in.
            blocks = await Task.detached { [notice] in notice.blocks }.value
        }
    }
}

/// A piece of a notice small enough to be laid out when it scrolls into view.
private enum NoticeBlock: Sendable {
    /// The crates the paragraphs after it are for.
    case crates(String)
    case paragraph(String)
}

/// The crates under one text, as the core's `crates.json` lists them.
private struct CrateNotice: Decodable {
    struct Crate: Decodable {
        let name: String
        let version: String
    }

    let crates: [Crate]
    let text: String
}

extension SheetRoute.Notice {
    fileprivate var title: String {
        switch self {
        case .sonora: Words.settingsLicense
        case .inter: "Inter"
        case .lucide: "Lucide"
        case .marks: Words.serviceMarks
        case .crates: Words.rustLibraries
        }
    }

    fileprivate var licence: String {
        switch self {
        case .sonora: "GPL-3.0 or later"
        case .inter: "OFL 1.1"
        case .lucide: "ISC"
        case .marks, .crates: ""
        }
    }

    private var file: String {
        switch self {
        case .sonora: "COPYING"
        case .inter: "Fonts/Inter-LICENSE.txt"
        case .lucide: "Icons/LICENSE"
        case .marks: "Marks/LICENSE"
        case .crates: "crates.json"
        }
    }

    /// The file by paragraph.
    fileprivate var blocks: [NoticeBlock] {
        guard let data = try? Data(contentsOf: Bundle.main.bundleURL.appendingPathComponent(file)) else { return [] }
        guard self == .crates else { return Self.paragraphs(String(decoding: data, as: UTF8.self)) }
        let notices = (try? JSONDecoder().decode([CrateNotice].self, from: data)) ?? []
        return notices.flatMap { notice in
            let names = notice.crates.map { "\($0.name) \($0.version)" }.joined(separator: ", ")
            return [.crates(names)] + Self.paragraphs(notice.text)
        }
    }

    /// A text by paragraph, with the line breaks a narrow screen has no use for taken out.
    private static func paragraphs(_ text: String) -> [NoticeBlock] {
        text.components(separatedBy: "\n\n").compactMap { paragraph in
            let joined = paragraph.split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .joined(separator: " ")
            return joined.isEmpty ? nil : .paragraph(joined)
        }
    }
}
