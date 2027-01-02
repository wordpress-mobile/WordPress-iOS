import Foundation
import Testing
import WordPressAPIInternal
@testable import WordPressCore

struct WordPressErrorLoggingTests {
    @Test func responseParsingErrorDropsResponseBody() {
        let secret = "secret-response-body-token-123"
        let error = WpApiError.ResponseParsingError(
            reason: "unexpected token",
            response: secret,
            requestUrl: "https://example.com/wp-json/wp/v2/media?token=\(secret)",
            requestMethod: .get
        )

        let summary = WordPressErrorLogging.sanitizedSummary(error)

        #expect(summary == "ResponseParsingError")
        #expect(!summary.contains(secret))
    }

    @Test func wpErrorIncludesCodeAndStatusWithoutBody() {
        let secret = "secret-error-message"
        let error = WpApiError.WpError(
            errorCode: .ForbiddenContext,
            errorMessage: secret,
            statusCode: 403,
            response: secret,
            requestUrl: "https://example.com/wp-json/wp/v2/media?token=\(secret)",
            requestMethod: .get
        )

        let summary = WordPressErrorLogging.sanitizedSummary(error)

        #expect(summary.contains("403"))
        #expect(!summary.contains(secret))
    }

    @Test func requestExecutionFailedIncludesReasonAndOptionalStatus() {
        let secret = "secret-connection-detail"
        let withStatus = WpApiError.RequestExecutionFailed(
            statusCode: 504,
            redirects: nil,
            reason: .httpTimeoutError,
            requestUrl: "https://example.com/?token=\(secret)",
            requestMethod: .get
        )
        let withoutStatus = WpApiError.RequestExecutionFailed(
            statusCode: nil,
            redirects: nil,
            reason: .deviceIsOfflineError(errorMessage: secret),
            requestUrl: "https://example.com/?token=\(secret)",
            requestMethod: .get
        )

        let withStatusSummary = WordPressErrorLogging.sanitizedSummary(withStatus)
        let withoutStatusSummary = WordPressErrorLogging.sanitizedSummary(withoutStatus)

        #expect(withStatusSummary == "RequestExecutionFailed(statusCode: 504, reason: httpTimeoutError)")
        #expect(withoutStatusSummary == "RequestExecutionFailed(reason: deviceIsOfflineError)")
        #expect(!withStatusSummary.contains(secret))
        #expect(!withoutStatusSummary.contains(secret))
    }

    @Test func genericErrorDropsLocalizedDescription() {
        let secret = "sensitive-password-or-cookie"
        let error = NSError(
            domain: "TestGateDomain",
            code: 42,
            userInfo: [NSLocalizedDescriptionKey: secret]
        )

        let summary = WordPressErrorLogging.sanitizedSummary(error)

        #expect(summary == "NSError(domain: TestGateDomain, code: 42)")
        #expect(!summary.contains(secret))
    }
}
