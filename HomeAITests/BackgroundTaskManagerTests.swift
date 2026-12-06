import XCTest
import UIKit
@testable import HomeAI

private final class MockBackgroundTaskProvider: BackgroundTaskProvider, @unchecked Sendable {
    private let lock = NSLock()
    private var nextID: Int = 100
    private(set) var activeIdentifiers: Set<UIBackgroundTaskIdentifier> = []
    private(set) var registeredHandlers: [UIBackgroundTaskIdentifier: () -> Void] = [:]
    private(set) var beginCallCount: Int = 0
    private(set) var endCallCount: Int = 0
    var shouldFail: Bool = false
    
    func beginBackgroundTask(withName name: String?, expirationHandler handler: (() -> Void)?) -> UIBackgroundTaskIdentifier {
        lock.lock()
        defer { lock.unlock() }
        beginCallCount += 1
        
        if shouldFail {
            return .invalid
        }
        
        let id = UIBackgroundTaskIdentifier(rawValue: nextID)
        nextID += 1
        activeIdentifiers.insert(id)
        if let handler = handler {
            registeredHandlers[id] = handler
        }
        return id
    }
    
    func endBackgroundTask(_ identifier: UIBackgroundTaskIdentifier) {
        lock.lock()
        defer { lock.unlock() }
        endCallCount += 1
        activeIdentifiers.remove(identifier)
        registeredHandlers.removeValue(forKey: identifier)
    }
    
    func triggerExpiration(for identifier: UIBackgroundTaskIdentifier) {
        let handler: (() -> Void)?
        lock.lock()
        handler = registeredHandlers[identifier]
        lock.unlock()
        handler?()
    }
    
    func triggerAllExpirations() {
        let handlers: [() -> Void]
        lock.lock()
        handlers = Array(registeredHandlers.values)
        lock.unlock()
        for handler in handlers {
            handler()
        }
    }
}

final class BackgroundTaskManagerTests: XCTestCase {
    
    func testBeginBackgroundTaskAcquiresIdentifier() {
        let mock = MockBackgroundTaskProvider()
        let manager = BackgroundTaskManager(taskName: "TestTask", provider: mock)
        
        XCTAssertFalse(manager.isRunning)
        
        manager.begin()
        
        XCTAssertTrue(manager.isRunning)
        XCTAssertEqual(mock.beginCallCount, 1)
        XCTAssertEqual(mock.activeIdentifiers.count, 1)
    }
    
    func testBeginBackgroundTaskIsIdempotent() {
        let mock = MockBackgroundTaskProvider()
        let manager = BackgroundTaskManager(taskName: "TestTask", provider: mock)
        
        manager.begin()
        manager.begin()
        manager.begin()
        
        XCTAssertTrue(manager.isRunning)
        XCTAssertEqual(mock.beginCallCount, 1, "begin() should not acquire multiple background task IDs if one is already active")
        XCTAssertEqual(mock.activeIdentifiers.count, 1)
    }
    
    func testEndBackgroundTaskReleasesIdentifier() {
        let mock = MockBackgroundTaskProvider()
        let manager = BackgroundTaskManager(taskName: "TestTask", provider: mock)
        
        manager.begin()
        XCTAssertTrue(manager.isRunning)
        
        manager.end()
        XCTAssertFalse(manager.isRunning)
        XCTAssertEqual(mock.endCallCount, 1)
        XCTAssertEqual(mock.activeIdentifiers.count, 0)
        
        // Calling end again is a safe no-op
        manager.end()
        XCTAssertEqual(mock.endCallCount, 1)
    }
    
    func testRenewIfActiveStartsTaskIfInvalid() {
        let mock = MockBackgroundTaskProvider()
        let manager = BackgroundTaskManager(taskName: "TestTask", provider: mock)
        
        XCTAssertFalse(manager.isRunning)
        manager.renewIfActive()
        
        XCTAssertTrue(manager.isRunning)
        XCTAssertEqual(mock.beginCallCount, 1)
        
        // Second call while active does not recreate
        manager.renewIfActive()
        XCTAssertEqual(mock.beginCallCount, 1)
    }
    
    func testExpirationHandlerTriggersCallbackAndEndsTask() {
        let mock = MockBackgroundTaskProvider()
        let manager = BackgroundTaskManager(taskName: "TestTask", provider: mock)
        var expirationCalled = false
        
        manager.begin {
            expirationCalled = true
        }
        
        XCTAssertTrue(manager.isRunning)
        guard let taskID = mock.activeIdentifiers.first else {
            XCTFail("Expected an active task identifier")
            return
        }
        
        mock.triggerExpiration(for: taskID)
        
        XCTAssertTrue(expirationCalled, "Expiration callback must be executed when background task time expires")
        XCTAssertFalse(manager.isRunning, "Manager must mark task as not running once expired")
        XCTAssertEqual(mock.endCallCount, 1, "Provider endBackgroundTask must be invoked on expiration")
    }
    
    func testProviderFailureGracefullyHandled() {
        let mock = MockBackgroundTaskProvider()
        mock.shouldFail = true
        let manager = BackgroundTaskManager(taskName: "TestTask", provider: mock)
        
        manager.begin()
        XCTAssertFalse(manager.isRunning)
        XCTAssertEqual(mock.beginCallCount, 1)
        XCTAssertEqual(mock.activeIdentifiers.count, 0)
    }
    
    func testThreadSafetyUnderConcurrentCalls() {
        let mock = MockBackgroundTaskProvider()
        let manager = BackgroundTaskManager(taskName: "ConcurrentTask", provider: mock)
        
        DispatchQueue.concurrentPerform(iterations: 100) { iteration in
            if iteration % 2 == 0 {
                manager.begin()
            } else {
                manager.end()
            }
        }
        
        manager.end()
        XCTAssertFalse(manager.isRunning)
    }
}
