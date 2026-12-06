import Foundation
import UIKit

/// Protocol abstracting background task registration from UIApplication for testability.
public protocol BackgroundTaskProvider: Sendable {
    func beginBackgroundTask(withName name: String?, expirationHandler handler: (() -> Void)?) -> UIBackgroundTaskIdentifier
    func endBackgroundTask(_ identifier: UIBackgroundTaskIdentifier)
}

/// Default provider delegating to UIApplication.shared.
public final class UIKitBackgroundTaskProvider: BackgroundTaskProvider {
    public init() {}
    
    public func beginBackgroundTask(withName name: String?, expirationHandler handler: (() -> Void)?) -> UIBackgroundTaskIdentifier {
        UIApplication.shared.beginBackgroundTask(withName: name, expirationHandler: handler)
    }
    
    public func endBackgroundTask(_ identifier: UIBackgroundTaskIdentifier) {
        UIApplication.shared.endBackgroundTask(identifier)
    }
}

/// Thread-safe manager for coordinating iOS background execution assertions during long-running operations.
public final class BackgroundTaskManager: @unchecked Sendable {
    private let provider: BackgroundTaskProvider
    private let lock = NSLock()
    private var taskID: UIBackgroundTaskIdentifier = .invalid
    public let taskName: String
    private var expirationHandler: (() -> Void)?
    
    public var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return taskID != .invalid
    }
    
    public init(taskName: String = "HomeAI.StreamInference", provider: BackgroundTaskProvider = UIKitBackgroundTaskProvider()) {
        self.taskName = taskName
        self.provider = provider
    }
    
    /// Begins a background task assertion if not already running.
    /// If an assertion is already active, this ensures the expirationHandler is updated.
    public func begin(onExpiration: (() -> Void)? = nil) {
        lock.lock()
        defer { lock.unlock() }
        
        if let onExpiration = onExpiration {
            self.expirationHandler = onExpiration
        }
        
        if taskID == .invalid {
            AppLogger.chat.info("Requesting iOS background execution assertion for: \(self.taskName)")
            let newID = provider.beginBackgroundTask(withName: self.taskName) { [weak self] in
                AppLogger.chat.warning("iOS background task time expiring for: \(self?.taskName ?? "HomeAI")")
                self?.handleExpiration()
            }
            if newID == .invalid {
                AppLogger.chat.error("Failed to acquire iOS background execution task for: \(self.taskName)")
            } else {
                taskID = newID
                AppLogger.chat.info("Acquired iOS background execution task (ID: \(newID.rawValue))")
            }
        }
    }
    
    /// Ensures that an active background task assertion is maintained when the app enters the background.
    public func renewIfActive(onExpiration: (() -> Void)? = nil) {
        lock.lock()
        defer { lock.unlock() }
        
        if let onExpiration = onExpiration {
            self.expirationHandler = onExpiration
        }
        
        if taskID == .invalid {
            let newID = provider.beginBackgroundTask(withName: self.taskName) { [weak self] in
                AppLogger.chat.warning("iOS background task time expiring for: \(self?.taskName ?? "HomeAI")")
                self?.handleExpiration()
            }
            if newID != .invalid {
                taskID = newID
                AppLogger.chat.info("Renewed background execution task assertion (ID: \(newID.rawValue))")
            }
        }
    }
    
    public func handleExpiration() {
        let handler: (() -> Void)?
        lock.lock()
        handler = self.expirationHandler
        self.expirationHandler = nil
        let idToEnd = taskID
        taskID = .invalid
        lock.unlock()
        
        handler?()
        
        if idToEnd != .invalid {
            provider.endBackgroundTask(idToEnd)
        }
    }
    
    /// Ends the active background task assertion.
    public func end() {
        lock.lock()
        defer { lock.unlock() }
        
        if taskID != .invalid {
            let idToEnd = taskID
            taskID = .invalid
            expirationHandler = nil
            AppLogger.chat.info("Releasing iOS background execution task assertion (ID: \(idToEnd.rawValue))")
            provider.endBackgroundTask(idToEnd)
        }
    }
}
