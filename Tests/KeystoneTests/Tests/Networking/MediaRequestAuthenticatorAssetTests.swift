import AVFoundation
import Foundation
import Testing
@testable import WordPress

@Suite("MediaRequestAuthenticator Asset Rule")
struct MediaRequestAuthenticatorAssetTests {
    private let siteID = 246_482_522
    private let username = "demouser"
    private let token = "secret-token"

    // MARK: - Asset authentication rule

    @Test func privateAtomicSiteHostUsesReadAccessCookie() {
        let host = MediaHost.privateAtomicWPComSite(
            siteID: siteID,
            username: username,
            authToken: token,
            siteHost: "atomicarts0.com"
        )
        let url = URL(string: "https://atomicarts0.com/wp-content/uploads/video.mp4")!

        let auth = MediaRequestAuthenticator.assetAuthentication(for: url, host: host)

        #expect(auth == .atomicReadAccessCookie(siteID: siteID, username: username, authToken: token))
    }

    @Test func privateAtomicSiteHostMatchIsCaseInsensitive() {
        let host = MediaHost.privateAtomicWPComSite(
            siteID: siteID,
            username: username,
            authToken: token,
            siteHost: "atomicarts0.com"
        )
        let url = URL(string: "https://AtomicArts0.COM/wp-content/uploads/video.mp4")!

        let auth = MediaRequestAuthenticator.assetAuthentication(for: url, host: host)

        #expect(auth == .atomicReadAccessCookie(siteID: siteID, username: username, authToken: token))
    }

    @Test func privateAtomicWpcomStagingSiteHostUsesReadAccessCookie() {
        let host = MediaHost.privateAtomicWPComSite(
            siteID: siteID,
            username: username,
            authToken: token,
            siteHost: "example.wpcomstaging.com"
        )
        let url = URL(string: "https://example.wpcomstaging.com/wp-content/uploads/video.mp4")!

        let auth = MediaRequestAuthenticator.assetAuthentication(for: url, host: host)

        #expect(auth == .atomicReadAccessCookie(siteID: siteID, username: username, authToken: token))
    }

    @Test func privateAtomicWordPressComSiteHostPrefersCookieOverBearerAndKeepsBearerForOtherWPComHosts() {
        let host = MediaHost.privateAtomicWPComSite(
            siteID: siteID,
            username: username,
            authToken: token,
            siteHost: "example.wordpress.com"
        )
        let siteURL = URL(string: "https://example.wordpress.com/wp-content/uploads/video.mp4")!
        let videoPressURL = URL(string: "https://videos.files.wordpress.com/abcd1234/clip.mp4")!

        #expect(
            MediaRequestAuthenticator.assetAuthentication(for: siteURL, host: host)
                == .atomicReadAccessCookie(siteID: siteID, username: username, authToken: token)
        )
        #expect(
            MediaRequestAuthenticator.assetAuthentication(for: videoPressURL, host: host)
                == .bearerToken(token)
        )
    }

    @Test func privateAtomicForeignHostGetsPlainAsset() {
        let host = MediaHost.privateAtomicWPComSite(
            siteID: siteID,
            username: username,
            authToken: token,
            siteHost: "atomicarts0.com"
        )
        let url = URL(string: "https://cdn.other.example/video.mp4")!

        #expect(MediaRequestAuthenticator.assetAuthentication(for: url, host: host) == .plain)
    }

    @Test func privateAtomicHostPrefixLookalikeGetsPlainAsset() {
        let host = MediaHost.privateAtomicWPComSite(
            siteID: siteID,
            username: username,
            authToken: token,
            siteHost: "atomicarts0.com"
        )
        let url = URL(string: "https://atomicarts0.com.example.org/wp-content/uploads/video.mp4")!

        #expect(MediaRequestAuthenticator.assetAuthentication(for: url, host: host) == .plain)
    }

    @Test func privateAtomicWithoutSiteHostGetsPlainAssetForCustomDomain() {
        let host = MediaHost.privateAtomicWPComSite(
            siteID: siteID,
            username: username,
            authToken: token,
            siteHost: nil
        )
        let url = URL(string: "https://atomicarts0.com/wp-content/uploads/video.mp4")!

        #expect(MediaRequestAuthenticator.assetAuthentication(for: url, host: host) == .plain)
    }

    @Test func nonAtomicHostsKeepExistingAssetAuthenticationRules() {
        let wpcomURL = URL(string: "https://example.files.wordpress.com/video.mp4")!
        let externalURL = URL(string: "https://example.org/video.mp4")!

        #expect(
            MediaRequestAuthenticator.assetAuthentication(
                for: wpcomURL,
                host: .privateWPComSite(authToken: token)
            ) == .bearerToken(token)
        )
        #expect(
            MediaRequestAuthenticator.assetAuthentication(
                for: externalURL,
                host: .privateWPComSite(authToken: token)
            ) == .plain
        )
        #expect(MediaRequestAuthenticator.assetAuthentication(for: wpcomURL, host: .publicSite) == .plain)
        #expect(MediaRequestAuthenticator.assetAuthentication(for: wpcomURL, host: .publicWPComSite) == .plain)
        #expect(MediaRequestAuthenticator.assetAuthentication(for: wpcomURL, host: .privateSelfHostedSite) == .plain)
    }

    // MARK: - Authenticated asset with cookie store

    @Test func privateAtomicSiteHostUpgradesHTTPURLToHTTPS() async throws {
        let cookie = makeCookie(domain: "atomicarts0.com", expiresIn: 3600)
        let store = AtomicReadAccessCookieStore(fetchCookie: { _, _ in cookie })
        let authenticator = MediaRequestAuthenticator(atomicCookieStore: store)
        let host = MediaHost.privateAtomicWPComSite(
            siteID: siteID,
            username: username,
            authToken: token,
            siteHost: "atomicarts0.com"
        )
        let httpURL = URL(string: "http://atomicarts0.com/wp-content/uploads/video.mp4")!

        let asset = try await authenticator.authenticatedAsset(for: httpURL, host: host)

        #expect(asset.url == URL(string: "https://atomicarts0.com/wp-content/uploads/video.mp4")!)
    }

    @Test func privateAtomicAssetThrowsWhenCookieStoreThrows() async {
        struct CookieFetchFailed: Error {}
        let store = AtomicReadAccessCookieStore(fetchCookie: { _, _ in
            throw CookieFetchFailed()
        })
        let authenticator = MediaRequestAuthenticator(atomicCookieStore: store)
        let host = MediaHost.privateAtomicWPComSite(
            siteID: siteID,
            username: username,
            authToken: token,
            siteHost: "atomicarts0.com"
        )
        let url = URL(string: "https://atomicarts0.com/wp-content/uploads/video.mp4")!

        await #expect(throws: CookieFetchFailed.self) {
            _ = try await authenticator.authenticatedAsset(for: url, host: host)
        }
    }

    // MARK: - Helpers

    private func makeCookie(domain: String, expiresIn seconds: TimeInterval) -> HTTPCookie {
        HTTPCookie(properties: [
            .name: "wordpress_logged_in_test",
            .value: "cookie-value",
            .domain: domain,
            .path: "/",
            .expires: Date().addingTimeInterval(seconds)
        ])!
    }
}
