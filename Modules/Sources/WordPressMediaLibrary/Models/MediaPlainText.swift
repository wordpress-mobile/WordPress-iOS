import Foundation
import WordPressShared

/// Converts raw or rendered media text into plain text for display and
/// share filenames: removes HTML tags, decodes XML/HTML entities, and trims
/// surrounding whitespace.
enum MediaPlainText {
    static func from(_ text: String) -> String {
        (text as NSString).makePlainText()
    }
}
