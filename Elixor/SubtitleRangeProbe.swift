import Foundation

/// Performs a bounded HTTP byte-range capability check against the active stream URL.
/// The delegate cancels as soon as response headers arrive, so a server that ignores
/// Range cannot accidentally make Elixor download the movie during this probe.
final class SubtitleRangeProbe: NSObject, URLSessionDataDelegate {
    private let url: URL
    private var completion: ((String) -> Void)?
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var httpResponse: HTTPURLResponse?
    private var didFinish = false

    init(url: URL, completion: @escaping (String) -> Void) {
        self.url = url
        self.completion = completion
        super.init()
    }

    func start() {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.timeoutInterval = 12

        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 15

        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        self.session = session
        let task = session.dataTask(with: request)
        self.task = task
        task.resume()
    }

    func cancel() {
        guard !didFinish else { return }
        didFinish = true
        completion = nil
        task?.cancel()
        session?.invalidateAndCancel()
        task = nil
        session = nil
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        var redirected = request
        redirected.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        redirected.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        completionHandler(redirected)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        httpResponse = response as? HTTPURLResponse
        // Stop before reading the body. A 200 response means the server ignored
        // Range; we deliberately do not let that turn into a full-file download.
        completionHandler(.cancel)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard !didFinish else { return }
        didFinish = true

        let line: String
        if let response = httpResponse {
            let status = response.statusCode
            let contentRange = response.value(forHTTPHeaderField: "Content-Range") ?? "missing"
            let acceptRanges = response.value(forHTTPHeaderField: "Accept-Ranges") ?? "unspecified"
            let contentLength = response.value(forHTTPHeaderField: "Content-Length") ?? "unknown"
            let host = response.url?.host ?? "unknown-host"

            if status == 206 {
                line = "SUBTITLE SOURCE RANGE RESULT: supported (HTTP 206); content_range=\(contentRange); accept_ranges=\(acceptRanges); response_length=\(contentLength); host=\(host)."
            } else if status == 200 {
                line = "SUBTITLE SOURCE RANGE RESULT: server ignored the byte-range request (HTTP 200); body cancelled before download; accept_ranges=\(acceptRanges); host=\(host)."
            } else {
                line = "SUBTITLE SOURCE RANGE RESULT: HTTP \(status); content_range=\(contentRange); accept_ranges=\(acceptRanges); host=\(host)."
            }
        } else {
            let description = error?.localizedDescription ?? "No HTTP response received."
            line = "SUBTITLE SOURCE RANGE RESULT: unavailable; \(description)"
        }

        completion?(line)
        completion = nil
        self.session?.finishTasksAndInvalidate()
        self.task = nil
        self.session = nil
    }
}
