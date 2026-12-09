import Foundation
import GutenbergKit
import Support

extension GutenbergKit.EditorViewControllerDelegate {
    func editor(
        _ viewController: GutenbergKit.EditorViewController,
        didLogNetworkRequest request: GutenbergKit.RecordedNetworkRequest
    ) {
        guard ExtensiveLogging.enabled, let url = URL(string: request.url) else {
            return
        }

        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = request.method
        urlRequest.allHTTPHeaderFields = request.requestHeaders
        urlRequest.httpBody = request.requestBody?.data(using: .utf8)

        let httpResponse = HTTPURLResponse(
            url: url,
            statusCode: request.status,
            httpVersion: nil,
            headerFields: request.responseHeaders
        )

        PulseNetworkLogger.shared
            .storeRequest(
                urlRequest,
                response: httpResponse,
                error: nil,
                data: request.responseBody?.data(using: .utf8)
            )
    }
}
