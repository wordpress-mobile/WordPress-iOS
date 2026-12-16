import Foundation
import WordPressAPIInternal
import WordPressCore

/// Forwards to `WordPressErrorLogging.sanitizedSummary(_:)`.
public enum MediaErrorLogging {
    public nonisolated static func sanitizedSummary(_ error: Error) -> String {
        WordPressErrorLogging.sanitizedSummary(error)
    }
}
