import WordPressAPI
import WordPressAPIInternal

extension WpApiError {
    /// A REST error carrying only the fields the comments code reads: the WP
    /// error code and the HTTP status.
    static func stub(code: WpErrorCode, statusCode: UInt32 = 400) -> WpApiError {
        .WpError(
            errorCode: code,
            errorMessage: "",
            statusCode: statusCode,
            response: "{}",
            requestUrl: "https://example.com",
            requestMethod: .get
        )
    }

    /// A transport failure without a WordPress error body.
    static func stub(statusCode: UInt32? = nil) -> WpApiError {
        .RequestExecutionFailed(
            statusCode: statusCode,
            redirects: nil,
            reason: .genericError(errorMessage: "Request failed"),
            requestUrl: "https://example.com",
            requestMethod: .get
        )
    }
}
