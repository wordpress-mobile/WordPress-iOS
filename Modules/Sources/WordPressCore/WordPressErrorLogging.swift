import Foundation
import WordPressAPIInternal

/// Formats a WordPress API or system error for logging without including
/// response bodies, item text, tokens, cookies, or URL query strings
/// (`WpApiError.ResponseParsingError` carries the raw response body).
public enum WordPressErrorLogging {
    public nonisolated static func sanitizedSummary(_ error: Error) -> String {
        if let apiError = error as? WpApiError {
            switch apiError {
            case .InvalidHttpStatusCode(let statusCode, _, _):
                return "InvalidHttpStatusCode(statusCode: \(statusCode))"
            case .RequestExecutionFailed(let statusCode, _, let reason, _, _):
                let reasonName = requestExecutionErrorReasonName(reason)
                if let statusCode {
                    return "RequestExecutionFailed(statusCode: \(statusCode), reason: \(reasonName))"
                }
                return "RequestExecutionFailed(reason: \(reasonName))"
            case .MediaFileNotFound:
                return "MediaFileNotFound"
            case .MediaFileUnreadable:
                return "MediaFileUnreadable"
            case .ResponseParsingError:
                return "ResponseParsingError"
            case .SiteUrlParsingError:
                return "SiteUrlParsingError"
            case .UnknownError(let statusCode, _, _, _):
                return "UnknownError(statusCode: \(statusCode))"
            case .WpError(let errorCode, _, let statusCode, _, _, _):
                return "WpError(errorCode: \(errorCode), statusCode: \(statusCode))"
            }
        }
        let nsError = error as NSError
        return "\(type(of: error))(domain: \(nsError.domain), code: \(nsError.code))"
    }

    private nonisolated static func requestExecutionErrorReasonName(
        _ reason: RequestExecutionErrorReason
    ) -> String {
        switch reason {
        case .invalidSslError: return "invalidSslError"
        case .nonExistentSiteError: return "nonExistentSiteError"
        case .httpAuthenticationRequiredError: return "httpAuthenticationRequiredError"
        case .httpAuthenticationRejectedError: return "httpAuthenticationRejectedError"
        case .httpForbiddenError: return "httpForbiddenError"
        case .httpTimeoutError: return "httpTimeoutError"
        case .misconfiguredHttpAuthenticationError: return "misconfiguredHttpAuthenticationError"
        case .misconfiguredRateLimitError: return "misconfiguredRateLimitError"
        case .deviceIsOfflineError: return "deviceIsOfflineError"
        case .cancellationError: return "cancellationError"
        case .connectionError: return "connectionError"
        case .httpError: return "httpError"
        case .genericError: return "genericError"
        case .cloudflareError: return "cloudflareError"
        }
    }
}
