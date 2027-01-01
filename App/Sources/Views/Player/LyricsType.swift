import SwiftUI
import UIKit

/// How large everything of the lyrics is. All of it follows from the size of the sung line, which is
/// the one of Apple Music with its capitals as tall in Inter.
enum LyricsType {
    /// The size of the sung line.
    static let size: CGFloat = 33
    /// The size a line has before and after it is sung.
    static let rest = size * 0.94
    /// The space from one line to the next.
    static let gap = size * 0.79
    /// The voices behind a line, and the readings under both.
    static let backing = size * 0.66
    static let reading = size * 0.55
    static let backingReading = size * 0.48
    /// The row of dots in a long wait.
    static let dots = CGSize(width: size * 2.76, height: size * 1.24)
    /// Lyrics without times, and the space between their lines.
    static let plain = size * 0.76
    static let plainGap = size * 0.36

    /// How wide the longest word of a text is at a size of one point. A script that is written
    /// without spaces may break anywhere and has none.
    static func widest(_ text: String) -> CGFloat {
        guard let font = UIFont(name: "InterDisplay-Bold", size: 100) else { return 0 }
        return text.split { $0.isWhitespace || $0 == "-" || $0 == "–" || $0 == "—" }.reduce(0) { widest, word in
            guard !word.contains(where: \.isWide) else { return widest }
            // The hyphen a word breaks after stays on its row.
            return max(widest, (String(word) + "-" as NSString).size(withAttributes: [.font: font]).width / 100)
        }
    }

    /// `size`, or less for a text with a word that would not fit into `width` and would be broken.
    /// `grown` is how much larger the phone's text size makes it.
    static func fitted(_ size: CGFloat, widest: CGFloat, width: CGFloat, grown: CGFloat) -> CGFloat {
        guard widest > 0, width > 0 else { return size }
        return min(size, width / (widest * grown))
    }
}
