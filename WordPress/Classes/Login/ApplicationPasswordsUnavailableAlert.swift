import Foundation
import WordPressAPI
import WordPressAPIInternal

/// User-facing alert content for a self-hosted sign-in failure where the site
/// reports that application passwords are turned off.
struct ApplicationPasswordsUnavailableAlert: Equatable, Sendable {
    let title: String
    let message: String
    let learnMoreURL: URL

    static let learnMoreButtonTitle = Strings.learnMore

    static let wordPressOrgInstructionsURL = URL(
        string:
            "https://developer.wordpress.org/advanced-administration/security/application-passwords/#availability-and-disabling"
    )!

    static let defaultPluginInstructionsPages: [String: URL] = [
        "wordfence/v1": URL(
            string: "https://www.wordfence.com/help/firewall/brute-force/#disable-wordpress-application-passwords"
        )!
    ]

    /// Maps a self-hosted sign-in error to alert content when the failure is one
    /// of the three "application passwords off" causes, or `nil` when the caller
    /// should keep its existing error handling.
    static func content(
        for error: SelfHostedSiteAuthenticator.SignInError,
        pluginInstructionsPages: [String: URL] = defaultPluginInstructionsPages
    ) -> ApplicationPasswordsUnavailableAlert? {
        guard let cause = cause(for: error) else {
            return nil
        }
        return content(for: cause, pluginInstructionsPages: pluginInstructionsPages)
    }
}

private extension ApplicationPasswordsUnavailableAlert {
    enum Cause {
        case blockingPlugin(KnownAuthenticationBlockingPlugin)
        case multipleBlockingPlugins
        case httpOnlySite
        case noStatedReason
    }

    static func cause(for error: SelfHostedSiteAuthenticator.SignInError) -> Cause? {
        guard case let .authentication(underlyingError) = error,
            let discoveryFailure = underlyingError as? AutoDiscoveryAttemptFailure,
            case let .FetchAndParseApiRoot(_, _, .applicationPasswordsNotSupported(_, reason)) = discoveryFailure
        else {
            return nil
        }

        guard let reason else {
            return .noStatedReason
        }

        // Exhaustive on purpose so a new wordpress-rs reason fails to compile until decided.
        switch reason {
        case .applicationPasswordBlockedByPlugin(let plugin):
            return .blockingPlugin(plugin)
        case .applicationPasswordBlockedByMultiplePlugins:
            return .multipleBlockingPlugins
        case .applicationPasswordsDisabledForHttpSite:
            return .httpOnlySite
        case .siteIsLocalDevelopmentEnvironment:
            return nil
        }
    }

    static func content(
        for cause: Cause,
        pluginInstructionsPages: [String: URL]
    ) -> ApplicationPasswordsUnavailableAlert {
        let message: String
        var learnMoreURL = wordPressOrgInstructionsURL
        switch cause {
        case .blockingPlugin(let plugin):
            message = String.localizedStringWithFormat(Strings.singlePluginMessage, plugin.name)
            learnMoreURL = instructionsURL(for: plugin, pluginInstructionsPages: pluginInstructionsPages)
        case .multipleBlockingPlugins:
            message = Strings.multiplePluginsMessage
        case .httpOnlySite:
            message = Strings.httpOnlyMessage
        case .noStatedReason:
            message = Strings.noStatedReasonMessage
        }
        return ApplicationPasswordsUnavailableAlert(title: Strings.title, message: message, learnMoreURL: learnMoreURL)
    }

    static func instructionsURL(
        for plugin: KnownAuthenticationBlockingPlugin,
        pluginInstructionsPages: [String: URL]
    ) -> URL {
        pluginInstructionsPages[plugin.namespace]
            ?? usableWebURL(from: plugin.supportUrl)
            ?? wordPressOrgInstructionsURL
    }

    static func usableWebURL(from string: String) -> URL? {
        guard let url = URL(string: string),
            let scheme = url.scheme?.lowercased(),
            scheme == "http" || scheme == "https",
            let host = url.host(percentEncoded: false),
            !host.isEmpty
        else {
            return nil
        }
        return url
    }

    enum Strings {
        static let title = NSLocalizedString(
            "applicationPasswords.unavailable.alert.title",
            value: "Application Passwords Not Available",
            comment:
                "Title of an alert shown after a failed attempt to connect a self-hosted site when application passwords (a WordPress feature) are unavailable."
        )

        static let singlePluginMessage = NSLocalizedString(
            "applicationPasswords.unavailable.alert.message.singlePlugin",
            value:
                "The %1$@ plugin may have turned off application passwords on this site. A site administrator can allow them in the plugin's settings.",
            comment:
                "Message in an alert shown after a failed attempt to connect a self-hosted site when a plugin may have turned off application passwords (a WordPress feature). %1$@ is the plugin's name."
        )

        static let multiplePluginsMessage = NSLocalizedString(
            "applicationPasswords.unavailable.alert.message.multiplePlugins",
            value:
                "A security plugin may have turned off application passwords on this site. A site administrator can allow them in the plugin's settings.",
            comment:
                "Message in an alert shown after a failed attempt to connect a self-hosted site when multiple security plugins may have turned off application passwords (a WordPress feature)."
        )

        static let httpOnlyMessage = NSLocalizedString(
            "applicationPasswords.unavailable.alert.message.httpOnly",
            value:
                "WordPress turns off application passwords on a site that does not use HTTPS. A site administrator can add an SSL certificate and change the site address to https.",
            comment:
                "Message in an alert shown after a failed attempt to connect a self-hosted site that does not use HTTPS, where application passwords (a WordPress feature) are turned off."
        )

        static let noStatedReasonMessage = NSLocalizedString(
            "applicationPasswords.unavailable.alert.message.noStatedReason",
            value:
                "This site reports that application passwords are not available. They need WordPress 5.6 or later, and a plugin or the hosting provider can turn them off.",
            comment:
                "Message in an alert shown after a failed attempt to connect a self-hosted site that reports application passwords (a WordPress feature) are unavailable with no stated reason."
        )

        static let learnMore = NSLocalizedString(
            "applicationPasswords.unavailable.alert.learnMore",
            value: "Learn More",
            comment:
                "Button in an alert shown after a failed attempt to connect a self-hosted site when application passwords (a WordPress feature) are unavailable. Opens an instructions web page in Safari."
        )
    }
}
