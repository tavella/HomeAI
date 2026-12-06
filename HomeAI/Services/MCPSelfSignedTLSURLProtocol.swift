import Foundation
import os

/// A `URLProtocol` subclass that enables per-endpoint self-signed TLS trust for
/// `MCP.HTTPClientTransport` connections without disabling TLS verification globally.
public final class MCPSelfSignedTLSURLProtocol: URLProtocol, URLSessionDataDelegate, @unchecked Sendable {
    private static let handledKey = "com.homeai.mcp.tlsHandled"
    private static let trustedEndpoints = OSAllocatedUnfairLock<Set<String>>(initialState: [])
    
    private let stateLock = NSLock()
    private var innerSession: URLSession?
    private var innerTask: URLSessionDataTask?
    
    // MARK: - Trusted Endpoint Registry
    
    private static func endpointKey(host: String, port: Int) -> String {
        "\(host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()):\(port)"
    }
    
    private static func effectivePort(for url: URL) -> Int {
        if let port = url.port {
            return port
        }
        return url.scheme?.lowercased() == "https" ? 443 : 80
    }
    
    public static func registerTrustedEndpoint(_ url: URL) {
        guard let host = url.host, !host.isEmpty else { return }
        let key = endpointKey(host: host, port: effectivePort(for: url))
        trustedEndpoints.withLock { _ = $0.insert(key) }
    }
    
    public static func unregisterTrustedEndpoint(_ url: URL) {
        guard let host = url.host, !host.isEmpty else { return }
        let key = endpointKey(host: host, port: effectivePort(for: url))
        trustedEndpoints.withLock { _ = $0.remove(key) }
    }
    
    public static func isTrusted(url: URL?) -> Bool {
        guard let url = url, let host = url.host, !host.isEmpty else { return false }
        return isTrusted(host: host, port: effectivePort(for: url))
    }
    
    public static func isTrusted(host: String, port: Int) -> Bool {
        let resolvedPort = port > 0 ? port : 443
        let key = endpointKey(host: host, port: resolvedPort)
        return trustedEndpoints.withLock { $0.contains(key) }
    }
    
    // MARK: - URLProtocol Overrides
    
    override public class func canInit(with request: URLRequest) -> Bool {
        guard URLProtocol.property(forKey: handledKey, in: request) == nil else {
            return false
        }
        guard let url = request.url, url.scheme?.lowercased() == "https" else {
            return false
        }
        return isTrusted(url: url)
    }
    
    override public class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }
    
    override public func startLoading() {
        guard let mutableRequest = (request as NSURLRequest).mutableCopy() as? NSMutableURLRequest else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        
        URLProtocol.setProperty(true, forKey: Self.handledKey, in: mutableRequest)
        
        // Preserve POST/PUT request body when URLSession converts httpBody to httpBodyStream
        if mutableRequest.httpBody == nil, let bodyStream = request.httpBodyStream {
            mutableRequest.httpBody = Self.readAllBytes(from: bodyStream)
        }
        
        let innerConfig = URLSessionConfiguration.ephemeral
        innerConfig.connectionProxyDictionary = [:]
        innerConfig.timeoutIntervalForRequest = request.timeoutInterval > 0 ? request.timeoutInterval : 60
        innerConfig.timeoutIntervalForResource = 600
        
        let session = URLSession(configuration: innerConfig, delegate: self, delegateQueue: nil)
        let task = session.dataTask(with: mutableRequest as URLRequest)
        
        stateLock.lock()
        self.innerSession = session
        self.innerTask = task
        stateLock.unlock()
        
        task.resume()
    }
    
    override public func stopLoading() {
        stateLock.lock()
        let task = innerTask
        let session = innerSession
        innerTask = nil
        innerSession = nil
        stateLock.unlock()
        
        task?.cancel()
        session?.invalidateAndCancel()
    }
    
    private static func readAllBytes(from stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        let bufferSize = 4096
        var buffer = [UInt8](repeating: 0, count: bufferSize)
        while stream.hasBytesAvailable {
            let bytesRead = stream.read(&buffer, maxLength: bufferSize)
            if bytesRead > 0 {
                data.append(buffer, count: bytesRead)
            } else {
                break
            }
        }
        return data
    }
    
    // MARK: - URLSessionDataDelegate
    
    public func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let protectionSpace = challenge.protectionSpace
        if protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           Self.isTrusted(host: protectionSpace.host, port: protectionSpace.port),
           let serverTrust = protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: serverTrust))
            return
        }
        completionHandler(.performDefaultHandling, nil)
    }
    
    public func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        completionHandler(.allow)
    }
    
    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        client?.urlProtocol(self, didLoad: data)
    }
    
    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error {
            client?.urlProtocol(self, didFailWithError: error)
        } else {
            client?.urlProtocolDidFinishLoading(self)
        }
        
        stateLock.lock()
        let sessionToFinish = innerSession
        innerSession = nil
        innerTask = nil
        stateLock.unlock()
        
        sessionToFinish?.finishTasksAndInvalidate()
    }
}
