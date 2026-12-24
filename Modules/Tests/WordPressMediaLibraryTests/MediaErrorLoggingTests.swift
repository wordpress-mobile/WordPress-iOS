import Foundation
import Testing
import WordPressAPIInternal
@testable import WordPressMediaLibrary

struct MediaErrorLoggingTests {
    @Test func sanitizedSummaryOmitsResponseBodyItemTextAndURLQuery() {
        let secretBody =
            #"{"title":{"raw":"Secret Title"},"caption":{"raw":"Secret Caption"},"description":{"raw":"Secret Description"},"metadata_token":"SECRET_TOKEN_VALUE"}"#

        let parseSummary = MediaErrorLogging.sanitizedSummary(
            WpApiError.ResponseParsingError(
                reason: "invalid field near Secret Title",
                response: secretBody,
                requestUrl: "https://example.com/wp-json/wp/v2/media/19?context=edit",
                requestMethod: .get
            )
        )
        #expect(parseSummary == "ResponseParsingError")
        #expect(!parseSummary.contains("Secret Title"))
        #expect(!parseSummary.contains("Secret Caption"))
        #expect(!parseSummary.contains("Secret Description"))
        #expect(!parseSummary.contains("SECRET_TOKEN_VALUE"))

        let wpErrorSummary = MediaErrorLogging.sanitizedSummary(
            WpApiError.WpError(
                errorCode: .ForbiddenContext,
                errorMessage: "Sorry, you are not allowed to edit this post.",
                statusCode: 403,
                response: secretBody,
                requestUrl: "https://example.com/wp-json/wp/v2/media/19?context=edit",
                requestMethod: .get
            )
        )
        #expect(wpErrorSummary == "WpError(errorCode: ForbiddenContext, statusCode: 403)")
        #expect(!wpErrorSummary.contains("Secret"))

        let unknownSummary = MediaErrorLogging.sanitizedSummary(
            WpApiError.UnknownError(
                statusCode: 502,
                response: secretBody,
                requestUrl: "https://example.com/wp-json/wp/v2/media/19?context=edit",
                requestMethod: .get
            )
        )
        #expect(unknownSummary == "UnknownError(statusCode: 502)")
        #expect(!unknownSummary.contains("Secret"))

        let requestSummary = MediaErrorLogging.sanitizedSummary(
            WpApiError.RequestExecutionFailed(
                statusCode: nil,
                redirects: nil,
                reason: .genericError(errorMessage: "Secret Title"),
                requestUrl: "https://example.com/wp-json/wp/v2/media/19?context=edit",
                requestMethod: .get
            )
        )
        #expect(requestSummary == "RequestExecutionFailed(reason: genericError)")
        #expect(!requestSummary.contains("Secret"))

        let timedOutWithStatus = MediaErrorLogging.sanitizedSummary(
            WpApiError.RequestExecutionFailed(
                statusCode: 503,
                redirects: nil,
                reason: .httpTimeoutError,
                requestUrl: "https://example.com/wp-json/wp/v2/media/19?context=edit",
                requestMethod: .get
            )
        )
        #expect(timedOutWithStatus == "RequestExecutionFailed(statusCode: 503, reason: httpTimeoutError)")

        let urlError = NSError(
            domain: NSURLErrorDomain,
            code: NSURLErrorNotConnectedToInternet,
            userInfo: [
                NSURLErrorFailingURLStringErrorKey:
                    "https://videos.files.wordpress.com/abcd1234/clip.jpg?metadata_token=SECRET_TOKEN_VALUE"
            ]
        )
        let urlSummary = MediaErrorLogging.sanitizedSummary(urlError)
        #expect(!urlSummary.contains("SECRET_TOKEN_VALUE"))
        #expect(!urlSummary.contains("metadata_token"))
    }
}
