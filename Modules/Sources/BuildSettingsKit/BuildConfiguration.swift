/// The configuration the app was compiled with.
public enum BuildConfiguration: String, Sendable {
    /// Development build, usually run from Xcode.
    case debug

    /// Production build released in the app store.
    case release

    public static var current: BuildConfiguration {
        BuildSettings.current.configuration
    }

    /// Returns `true` if the build is intended only for internal use.
    public var isInternal: Bool {
        switch self {
        case .debug: true
        case .release: false
        }
    }
}
