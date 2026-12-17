// A buffered `HTTPTransport` over URLSession. It returns the whole response
// body at once; a streaming transport (URLSession.bytes) and request
// cancellation belong to the app target.
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct URLSessionTransport: HTTPTransport {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = request.method
        urlRequest.timeoutInterval = request.timeout
        if !request.body.isEmpty {
            urlRequest.httpBody = request.body
        }
        for (name, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: name)
        }
        let prepared = urlRequest
        return try await withCheckedThrowingContinuation { continuation in
            let task = session.dataTask(with: prepared) { data, response, error in
                if let error {
                    let timedOut = (error as? URLError)?.code == .timedOut
                    continuation.resume(
                        throwing: timedOut ? TransportError.timeout : TransportError.connection
                    )
                    return
                }
                guard let http = response as? HTTPURLResponse else {
                    continuation.resume(throwing: TransportError.connection)
                    return
                }
                var headers: [String: String] = [:]
                for (name, value) in http.allHeaderFields {
                    headers[String(describing: name)] = String(describing: value)
                }
                continuation.resume(
                    returning: HTTPResponse(status: http.statusCode, headers: headers, body: data ?? Data())
                )
            }
            task.resume()
        }
    }
}
