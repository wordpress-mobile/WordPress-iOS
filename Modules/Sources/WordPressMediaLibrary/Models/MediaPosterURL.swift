import Foundation

/// Validates and resizes VideoPress poster URLs.
///
/// Centralizes poster URL validation and `w` query parameter injection so the
/// grid tile and detail header apply the same rules, and tokenized VideoPress
/// URLs can reuse the same resizing helper.
enum MediaPosterURL {
    static let tileWidth = 300
    static let headerWidth = 1280

    /// Returns a resized poster URL when `rawPoster` is an `http` or `https`
    /// URL with a non-empty host, or `nil` otherwise.
    static func url(from rawPoster: String, width: Int) -> URL? {
        guard let url = usableURL(from: rawPoster) else {
            return nil
        }
        return settingWidth(width, on: url)
    }

    /// Returns `url` with every existing `w` query parameter removed and a
    /// single `w=<width>` parameter appended, preserving all other query
    /// parameters verbatim.
    static func settingWidth(_ width: Int, on url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }
        var items = (components.percentEncodedQueryItems ?? []).filter { $0.name != "w" }
        items.append(URLQueryItem(name: "w", value: String(width)))
        components.percentEncodedQueryItems = items
        return components.url ?? url
    }

    static func usableURL(_ url: URL) -> URL? {
        usableURL(from: url.absoluteString)
    }

    private static func usableURL(from rawPoster: String) -> URL? {
        guard let components = URLComponents(string: rawPoster),
            let scheme = components.scheme?.lowercased(),
            scheme == "http" || scheme == "https",
            let host = components.host,
            !host.isEmpty,
            let url = components.url
        else {
            return nil
        }
        return url
    }
}
