import Foundation
import os
import Testing
import UIKit
import WordPressAPI
import WordPressAPIInternal

@testable import WordPress

@Suite("Application passwords unavailable alert")
struct ApplicationPasswordsUnavailableAlertTests {
    private static let wordPressOrgURL = URL(
        string:
            "https://developer.wordpress.org/advanced-administration/security/application-passwords/#availability-and-disabling"
    )!

    private static let testPluginPages: [String: URL] = [
        "wordfence/v1": URL(string: "https://example.com/wordfence-page")!
    ]

    // MARK: - Errors from a stubbed site

    @Test("API root listing wordfence/v1 returns Wordfence message and table page")
    func wordfenceDiscoveryFailure() async throws {
        let error = try await discoverFailure(
            siteURL: "https://wordfence.example",
            host: "wordfence.example",
            apiRootURL: "https://wordfence.example",
            namespaces: ["wp/v2", "wordfence/v1"]
        )

        let alert = try #require(
            ApplicationPasswordsUnavailableAlert.content(for: error, pluginInstructionsPages: Self.testPluginPages)
        )
        #expect(alert.title == "Application Passwords Not Available")
        #expect(
            alert.message
                == "The Wordfence plugin may have turned off application passwords on this site. A site administrator can allow them in the plugin's settings."
        )
        #expect(alert.learnMoreURL == URL(string: "https://example.com/wordfence-page")!)
    }

    @Test("API root listing hostinger-tools-plugin/v1 returns Hostinger Tools message and wordpress-rs support page")
    func hostingerToolsDiscoveryFailure() async throws {
        let error = try await discoverFailure(
            siteURL: "https://hostinger-tools.example",
            host: "hostinger-tools.example",
            apiRootURL: "https://hostinger-tools.example",
            namespaces: ["wp/v2", "hostinger-tools-plugin/v1"]
        )

        let alert = try #require(
            ApplicationPasswordsUnavailableAlert.content(for: error, pluginInstructionsPages: Self.testPluginPages)
        )
        #expect(alert.title == "Application Passwords Not Available")
        #expect(
            alert.message
                == "The Hostinger Tools plugin may have turned off application passwords on this site. A site administrator can allow them in the plugin's settings."
        )
        #expect(alert.learnMoreURL == URL(string: "https://wordpress.org/support/plugin/hostinger/")!)
    }

    @Test("API root listing wordfence/v1 and fluent-auth returns multiple plugins message and WordPress.org page")
    func multipleBlockingPluginsDiscoveryFailure() async throws {
        let error = try await discoverFailure(
            siteURL: "https://multiple-plugins.example",
            host: "multiple-plugins.example",
            apiRootURL: "https://multiple-plugins.example",
            namespaces: ["wp/v2", "wordfence/v1", "fluent-auth"]
        )

        let alert = try #require(
            ApplicationPasswordsUnavailableAlert.content(for: error, pluginInstructionsPages: Self.testPluginPages)
        )
        #expect(alert.title == "Application Passwords Not Available")
        #expect(
            alert.message
                == "A security plugin may have turned off application passwords on this site. A site administrator can allow them in the plugin's settings."
        )
        #expect(alert.learnMoreURL == Self.wordPressOrgURL)
    }

    @Test("API root with http URL on non-development host returns http-only message and WordPress.org page")
    func httpOnlyDiscoveryFailure() async throws {
        let error = try await discoverFailure(
            siteURL: "http://http-only.example",
            host: "http-only.example",
            apiRootURL: "http://http-only.example",
            namespaces: ["wp/v2"]
        )

        let alert = try #require(
            ApplicationPasswordsUnavailableAlert.content(for: error, pluginInstructionsPages: Self.testPluginPages)
        )
        #expect(alert.title == "Application Passwords Not Available")
        #expect(
            alert.message
                == "WordPress turns off application passwords on a site that does not use HTTPS. A site administrator can add an SSL certificate and change the site address to https."
        )
        #expect(alert.learnMoreURL == Self.wordPressOrgURL)
    }

    @Test(
        "API root with https URL and no known blocking plugin returns no stated reason message and WordPress.org page"
    )
    func noStatedReasonDiscoveryFailure() async throws {
        let error = try await discoverFailure(
            siteURL: "https://no-reason.example",
            host: "no-reason.example",
            apiRootURL: "https://no-reason.example",
            namespaces: ["wp/v2"]
        )

        let alert = try #require(
            ApplicationPasswordsUnavailableAlert.content(for: error, pluginInstructionsPages: Self.testPluginPages)
        )
        #expect(alert.title == "Application Passwords Not Available")
        #expect(
            alert.message
                == "This site reports that application passwords are not available. They need WordPress 5.6 or later, and a plugin or the hosting provider can turn them off."
        )
        #expect(alert.learnMoreURL == Self.wordPressOrgURL)
    }

    @Test("API root with http URL on .test host returns nil for local development reason")
    func localDevelopmentSiteDiscoveryFailure() async throws {
        let error = try await discoverFailure(
            siteURL: "http://local-dev.test",
            host: "local-dev.test",
            apiRootURL: "http://local-dev.test",
            namespaces: ["wp/v2"]
        )

        guard case let .authentication(underlying) = error,
            let failure = underlying as? AutoDiscoveryAttemptFailure,
            case .FetchAndParseApiRoot(_, _, .applicationPasswordsNotSupported(_, .siteIsLocalDevelopmentEnvironment)) =
                failure
        else {
            Issue.record("Expected local development environment discovery failure")
            return
        }

        let alert = ApplicationPasswordsUnavailableAlert.content(
            for: error,
            pluginInstructionsPages: Self.testPluginPages
        )
        #expect(alert == nil)
    }

    @Test("API root answering 401 rest_disabled returns nil")
    func restDisabledDiscoveryFailure() async throws {
        let host = "rest-disabled.example"
        let error = try await discoverFailure(siteURL: "https://\(host)", host: host) { request in
            let scheme = request.url?.scheme ?? "https"
            if request.url?.path == "/wp-json/" || request.url?.path == "/wp-json" {
                return .init(
                    statusCode: 401,
                    headers: ["Content-Type": "application/json"],
                    body: Data(
                        #"{"code":"rest_disabled","message":"REST API is disabled.","data":{"status":401}}"#.utf8
                    )
                )
            }
            return .init(
                statusCode: 200,
                headers: [
                    "Content-Type": "text/html",
                    "Link": "<\(scheme)://\(host)/wp-json/>; rel=\"https://api.w.org/\""
                ],
                body: Data("<html>homepage</html>".utf8)
            )
        }

        guard case let .authentication(underlying) = error,
            let failure = underlying as? AutoDiscoveryAttemptFailure,
            case let .FetchAndParseApiRoot(_, _, .wpError(_, _, statusCode)) = failure
        else {
            Issue.record("Expected wpError discovery failure")
            return
        }
        #expect(statusCode == 401)

        let alert = ApplicationPasswordsUnavailableAlert.content(
            for: error,
            pluginInstructionsPages: Self.testPluginPages
        )
        #expect(alert == nil)
    }

    @Test("Non-WordPress homepage and 404 /wp-json returns nil")
    func nonWordPressSiteDiscoveryFailure() async throws {
        let host = "not-wordpress.example"
        let error = try await discoverFailure(siteURL: "https://\(host)", host: host) { request in
            if request.url?.path == "/wp-json" || request.url?.path == "/wp-json/" {
                return .init(
                    statusCode: 404,
                    headers: ["Content-Type": "text/html"],
                    body: Data("<html>Not found</html>".utf8)
                )
            }
            return .init(
                statusCode: 200,
                headers: ["Content-Type": "text/html"],
                body: Data("<html><body>Plain site</body></html>".utf8)
            )
        }

        guard case let .authentication(underlying) = error,
            let failure = underlying as? AutoDiscoveryAttemptFailure,
            case .FindApiRoot(_, .probablyNotAWordPressSite) = failure
        else {
            Issue.record("Expected probablyNotAWordPressSite discovery failure")
            return
        }

        let alert = ApplicationPasswordsUnavailableAlert.content(
            for: error,
            pluginInstructionsPages: Self.testPluginPages
        )
        #expect(alert == nil)
    }

    // MARK: - Errors built by hand

    @Test("Blocked by plugin not in table uses valid support URL")
    func singlePluginUsesSupportURL() throws {
        let plugin = KnownAuthenticationBlockingPlugin(
            name: "Example Security",
            namespace: "example-security/v1",
            supportUrl: "https://example.com/help"
        )
        let error = try makeNotSupportedError(reason: .applicationPasswordBlockedByPlugin(plugin: plugin))

        let alert = try #require(
            ApplicationPasswordsUnavailableAlert.content(for: error, pluginInstructionsPages: Self.testPluginPages)
        )
        #expect(alert.title == "Application Passwords Not Available")
        #expect(
            alert.message
                == "The Example Security plugin may have turned off application passwords on this site. A site administrator can allow them in the plugin's settings."
        )
        #expect(alert.learnMoreURL == URL(string: "https://example.com/help")!)
    }

    @Test("Support URL scheme check ignores letter case")
    func singlePluginSupportURLSchemeIsCaseInsensitive() throws {
        let plugin = KnownAuthenticationBlockingPlugin(
            name: "Example Security",
            namespace: "example-security/v1",
            supportUrl: "HTTPS://Example.com/help"
        )
        let error = try makeNotSupportedError(reason: .applicationPasswordBlockedByPlugin(plugin: plugin))

        let alert = try #require(
            ApplicationPasswordsUnavailableAlert.content(for: error, pluginInstructionsPages: Self.testPluginPages)
        )
        #expect(alert.learnMoreURL == URL(string: "HTTPS://Example.com/help")!)
    }

    @Test(
        "Unusable support URLs fall back to WordPress.org page",
        arguments: ["", "mailto:help@example.com", "https://", "http:"]
    )
    func unusableSupportURLFallsBackToWordPressOrg(supportURL: String) throws {
        let plugin = KnownAuthenticationBlockingPlugin(
            name: "Example Security",
            namespace: "example-security/v1",
            supportUrl: supportURL
        )
        let error = try makeNotSupportedError(reason: .applicationPasswordBlockedByPlugin(plugin: plugin))

        let alert = try #require(
            ApplicationPasswordsUnavailableAlert.content(for: error, pluginInstructionsPages: Self.testPluginPages)
        )
        #expect(alert.learnMoreURL == Self.wordPressOrgURL)
    }

    @Test("Plugin pages table is looked up by namespace")
    func pluginPagesTableLookupUsesNamespace() throws {
        let plugin = KnownAuthenticationBlockingPlugin(
            name: "Other Security",
            namespace: "wordfence/v1",
            supportUrl: "https://example.com/other-support"
        )
        let error = try makeNotSupportedError(reason: .applicationPasswordBlockedByPlugin(plugin: plugin))

        let alert = try #require(
            ApplicationPasswordsUnavailableAlert.content(for: error, pluginInstructionsPages: Self.testPluginPages)
        )
        #expect(
            alert.message
                == "The Other Security plugin may have turned off application passwords on this site. A site administrator can allow them in the plugin's settings."
        )
        #expect(alert.learnMoreURL == URL(string: "https://example.com/wordfence-page")!)
    }

    @Test("Empty plugin pages table falls back to plugin support URL")
    func emptyPluginPagesTableUsesSupportURL() throws {
        let plugin = KnownAuthenticationBlockingPlugin(
            name: "Other Security",
            namespace: "wordfence/v1",
            supportUrl: "https://example.com/other-support"
        )
        let error = try makeNotSupportedError(reason: .applicationPasswordBlockedByPlugin(plugin: plugin))

        let alert = try #require(
            ApplicationPasswordsUnavailableAlert.content(for: error, pluginInstructionsPages: [:])
        )
        #expect(alert.learnMoreURL == URL(string: "https://example.com/other-support")!)
    }

    @Test("App plugin pages table maps wordfence/v1 to Wordfence instructions page")
    func defaultPluginPagesTableHasWordfencePage() throws {
        let expectedURL = URL(
            string:
                "https://www.wordfence.com/help/firewall/brute-force/#disable-wordpress-application-passwords"
        )!
        #expect(ApplicationPasswordsUnavailableAlert.defaultPluginInstructionsPages["wordfence/v1"] == expectedURL)

        let plugin = KnownAuthenticationBlockingPlugin(
            name: "Wordfence",
            namespace: "wordfence/v1",
            supportUrl: "https://www.wordfence.com/support/"
        )
        let error = try makeNotSupportedError(reason: .applicationPasswordBlockedByPlugin(plugin: plugin))
        let alert = try #require(ApplicationPasswordsUnavailableAlert.content(for: error))
        #expect(alert.learnMoreURL == expectedURL)
    }

    @Test("Sign-in code's own not-supported failure with nil reason returns no stated reason message")
    func signInOwnNotSupportedFailure() throws {
        let error = try makeNotSupportedError(reason: nil)

        let alert = try #require(
            ApplicationPasswordsUnavailableAlert.content(for: error, pluginInstructionsPages: Self.testPluginPages)
        )
        #expect(alert.title == "Application Passwords Not Available")
        #expect(
            alert.message
                == "This site reports that application passwords are not available. They need WordPress 5.6 or later, and a plugin or the hosting provider can turn them off."
        )
        #expect(alert.learnMoreURL == Self.wordPressOrgURL)
    }

    @Test("Other sign-in errors return nil")
    func otherSignInErrorsReturnNil() {
        let blockedHeaderError = VerifyIssuedApplicationPasswordError.AuthorizationHeaderBlocked(
            hostname: "example.com",
            error: .SiteUrlParsingError(reason: "test")
        )
        let otherErrors: [SelfHostedSiteAuthenticator.SignInError] = [
            .cancelled,
            .authorizationHeaderBlocked(blockedHeaderError),
            .mismatchedUser(expectedUsername: "alice"),
            .ageRestricted
        ]

        for error in otherErrors {
            #expect(
                ApplicationPasswordsUnavailableAlert.content(for: error, pluginInstructionsPages: Self.testPluginPages)
                    == nil
            )
        }
    }

    @Test("Authentication error wrapping non-discovery failure returns nil")
    func nonDiscoveryAuthenticationErrorReturnsNil() {
        let error = SelfHostedSiteAuthenticator.SignInError.authentication(URLError(.notConnectedToInternet))

        #expect(
            ApplicationPasswordsUnavailableAlert.content(for: error, pluginInstructionsPages: Self.testPluginPages)
                == nil
        )
    }

    // MARK: - Helpers

    private func makeNotSupportedError(
        reason: ApplicationPasswordsNotSupportedReason?
    ) throws -> SelfHostedSiteAuthenticator.SignInError {
        let siteURL = try ParsedUrl.parse(input: "https://example.com")
        let apiRootURL = try ParsedUrl.parse(input: "https://example.com/wp-json/")
        let failure = AutoDiscoveryAttemptFailure.FetchAndParseApiRoot(
            parsedSiteUrl: siteURL,
            apiRootUrl: apiRootURL,
            fetchAndParseApiRootFailure: .applicationPasswordsNotSupported(
                apiDetails: WpApiDetails(noHandle: .init()),
                reason: reason
            )
        )
        return .authentication(failure)
    }

    private func discoverFailure(
        siteURL: String,
        host: String,
        apiRootURL: String,
        namespaces: [String]
    ) async throws -> SelfHostedSiteAuthenticator.SignInError {
        let namespacesJSON = try String(
            decoding: JSONEncoder().encode(namespaces),
            as: UTF8.self
        )
        let apiRootJSON = """
            {
              "name": "Test Site",
              "description": "",
              "url": "\(apiRootURL)",
              "home": "\(apiRootURL)",
              "gmt_offset": "0",
              "timezone_string": "",
              "namespaces": \(namespacesJSON),
              "authentication": {},
              "routes": {},
              "_links": {}
            }
            """
        return try await discoverFailure(siteURL: siteURL, host: host) { request in
            let scheme = request.url?.scheme ?? "https"
            if request.url?.path == "/wp-json/" || request.url?.path == "/wp-json" {
                return .init(
                    statusCode: 200,
                    headers: ["Content-Type": "application/json"],
                    body: Data(apiRootJSON.utf8)
                )
            }
            return .init(
                statusCode: 200,
                headers: [
                    "Content-Type": "text/html",
                    "Link": "<\(scheme)://\(host)/wp-json/>; rel=\"https://api.w.org/\""
                ],
                body: Data("<html>homepage</html>".utf8)
            )
        }
    }

    private func discoverFailure(
        siteURL: String,
        host: String,
        handler: @escaping @Sendable (URLRequest) -> StubDiscoveryURLProtocol.StubResponse
    ) async throws -> SelfHostedSiteAuthenticator.SignInError {
        StubDiscoveryURLProtocol.register(host: host, handler: handler)
        defer { StubDiscoveryURLProtocol.unregister(host: host) }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubDiscoveryURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let client = WordPressLoginClient(urlSession: session)

        do {
            _ = try await client.details(ofSite: siteURL)
        } catch {
            return .authentication(error)
        }

        Issue.record("Expected discovery to fail for \(siteURL)")
        throw UnexpectedDiscoverySuccessError()
    }
}

@Suite("Application password migration alert presentation")
@MainActor
struct ApplicationPasswordMigrationStateTests {
    @Test("Off-screen prompt cannot present an alert")
    func offScreenCannotPresent() {
        let state = ApplicationPasswordMigrationState()
        state.isOnScreen = false
        #expect(!state.canPresentAlert)
    }

    @Test("On-screen prompt with no modal covering its hierarchy can present an alert")
    func unobstructedHierarchyCanPresent() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let host = UIViewController()
        let navigation = UINavigationController(rootViewController: host)
        window.rootViewController = navigation
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        let state = ApplicationPasswordMigrationState()
        state.isOnScreen = true
        state.hostingViewController = host

        #expect(state.canPresentAlert)
    }

    @Test("On-screen prompt covered by a sheet presented on an ancestor cannot present an alert")
    func sheetOnAncestorBlocksAlertPresentation() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let container = UIViewController()
        let detail = UIViewController()
        let detailNav = UINavigationController(rootViewController: detail)
        container.addChild(detailNav)
        container.view.addSubview(detailNav.view)
        detailNav.didMove(toParent: container)
        window.rootViewController = container
        window.isHidden = false
        window.layoutIfNeeded()
        defer {
            container.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
        }

        let sheet = UIViewController()
        sheet.modalPresentationStyle = .formSheet
        container.present(sheet, animated: false)

        try #require(detail.parent === detailNav)
        try #require(detailNav.parent === container)
        try #require(container.presentedViewController === sheet)

        let state = ApplicationPasswordMigrationState()
        state.isOnScreen = true
        state.hostingViewController = detail

        #expect(!state.canPresentAlert)
    }

    @Test("Prompt inside a modally presented container can present an alert when nothing covers it")
    func modallyPresentedPromptCanPresent() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        let presenter = UIViewController()
        window.rootViewController = presenter
        window.isHidden = false
        window.layoutIfNeeded()
        defer {
            presenter.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
        }

        let promptHost = UIViewController()
        let modalNav = UINavigationController(rootViewController: promptHost)
        modalNav.modalPresentationStyle = .fullScreen
        presenter.present(modalNav, animated: false)

        try #require(presenter.presentedViewController === modalNav)
        try #require(promptHost.parent === modalNav)

        let state = ApplicationPasswordMigrationState()
        state.isOnScreen = true
        state.hostingViewController = promptHost

        #expect(state.canPresentAlert)
    }
}

private struct UnexpectedDiscoverySuccessError: Error {}

private final class StubDiscoveryURLProtocol: URLProtocol, @unchecked Sendable {
    struct StubResponse: Sendable {
        let statusCode: Int
        let headers: [String: String]
        let body: Data
    }

    private static let handlers = OSAllocatedUnfairLock<[String: @Sendable (URLRequest) -> StubResponse]>(
        initialState: [:]
    )

    static func register(host: String, handler: @escaping @Sendable (URLRequest) -> StubResponse) {
        handlers.withLock { $0[host.lowercased()] = handler }
    }

    static func unregister(host: String) {
        _ = handlers.withLock { $0.removeValue(forKey: host.lowercased()) }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url,
            let host = url.host?.lowercased(),
            let handler = Self.handlers.withLock({ $0[host] })
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }

        let stub = handler(request)
        guard
            let response = HTTPURLResponse(
                url: url,
                statusCode: stub.statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: stub.headers
            )
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }

        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: stub.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
