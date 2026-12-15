import XCTest
@testable import WordPressKit

class AtomicAuthenticationServiceRemoteTests: RemoteTestCase, RESTTestable {

    // MARK: - Data

    let testSiteID = 2020

    // MARK: - Endpoints

    let getAuthCookieEndpoint = "sites/2020/atomic-auth-proxy/read-access-cookies"

    // MARK: - Mock Response Filenames

    let getAuthCookieSuccessMockFilename = "atomic-get-auth-cookie-success.json"

    func testGetAuthCookie() {
        let remote = AtomicAuthenticationServiceRemote(wordPressComRestApi: getRestApi())
        let expectation = self.expectation(description: "We should get the requested auth cookie.")

        stubRemoteResponse(
            getAuthCookieEndpoint,
            filename: getAuthCookieSuccessMockFilename,
            contentType: .ApplicationJSON
        )

        remote.getAuthCookie(
            siteID: testSiteID,
            success: { cookie in
                XCTAssertEqual(cookie.name, "name")
                XCTAssertEqual(cookie.value, "value")
                XCTAssertEqual(cookie.domain, "someblog.wordpress.com")
                XCTAssertEqual(cookie.path, "/")
                XCTAssertEqual(cookie.expiresDate, Date(timeIntervalSince1970: TimeInterval(1583364400)))

                expectation.fulfill()
            },
            failure: { error in
                XCTFail("❗️ Test failure: \(error)")
            }
        )

        waitForExpectations(timeout: timeout, handler: nil)
    }

    func testGetAuthCookieFailsWhenCookiesListIsEmpty() {
        let remote = AtomicAuthenticationServiceRemote(wordPressComRestApi: getRestApi())
        let expectation = self.expectation(description: "Empty cookies list should fail with a decoding error.")
        let emptyResponse = Data(#"{"url":"https://someblog.wordpress.com","cookies":[]}"#.utf8)

        stubRemoteResponse(getAuthCookieEndpoint, data: emptyResponse, contentType: .ApplicationJSON)

        remote.getAuthCookie(
            siteID: testSiteID,
            success: { _ in
                XCTFail("Empty cookies list should not succeed.")
            },
            failure: { error in
                if case AtomicAuthenticationServiceRemote.ResponseError.decodingFailure = error {
                    expectation.fulfill()
                } else {
                    XCTFail("Expected decodingFailure, got \(error)")
                }
            }
        )

        waitForExpectations(timeout: timeout, handler: nil)
    }

    func testErrorLogMessageOmitsCookieValuesAndResponseBodies() {
        let secretValue = "super-secret-cookie-value-123"
        let secretBody = "secret-response-body-456"

        let notDictionaryMessage = AtomicAuthenticationServiceRemote.errorLogMessage(
            for: .responseIsNotADictionary(response: secretBody)
        )
        XCTAssertTrue(notDictionaryMessage.contains("not a dictionary"))
        XCTAssertFalse(notDictionaryMessage.contains(secretBody))

        let decodingMessage = AtomicAuthenticationServiceRemote.errorLogMessage(
            for: .decodingFailure(response: [
                "cookies": [["name": "wp-atomic-read", "value": secretValue]] as AnyObject,
                "raw": secretBody as AnyObject
            ])
        )
        XCTAssertTrue(decodingMessage.contains("decoding failure"))
        XCTAssertFalse(decodingMessage.contains(secretValue))
        XCTAssertFalse(decodingMessage.contains(secretBody))

        let instantiateMessage = AtomicAuthenticationServiceRemote.errorLogMessage(
            for: .couldNotInstantiateCookie(
                name: "wp-atomic-read",
                value: secretValue,
                domain: "example.com",
                path: "/",
                expires: Date(timeIntervalSince1970: 1_700_000_000)
            )
        )
        XCTAssertTrue(instantiateMessage.contains("wp-atomic-read"))
        XCTAssertTrue(instantiateMessage.contains("Could not instantiate"))
        XCTAssertFalse(instantiateMessage.contains(secretValue))
    }
}
