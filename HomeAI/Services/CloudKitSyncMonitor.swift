import Foundation
import SwiftUI
import CloudKit
import Combine

@MainActor
public final class CloudKitSyncMonitor: ObservableObject {
    public static let shared = CloudKitSyncMonitor()
    
    @Published public var containerID: String = "iCloud.es.zombielawng.nom.HomeAIApp"
    @Published public var isUsingCloudKit: Bool = false
    @Published public var lastInitializationError: String? = nil
    @Published public var accountStatusDescription: String = "Checking iCloud status..."
    @Published public var isAccountAvailable: Bool = false
    @Published public var isCheckingStatus: Bool = false
    
    private init() {}
    
    public func setInitializationResult(isCloudKit: Bool, error: String?) {
        self.isUsingCloudKit = isCloudKit
        self.lastInitializationError = error
        if isCloudKit {
            Task {
                await self.checkAccountStatus()
            }
        } else {
            self.accountStatusDescription = "Using Local Store (CloudKit disabled or failed to initialize)"
            self.isAccountAvailable = false
        }
    }
    
    public func checkAccountStatus() async {
        isCheckingStatus = true
        defer { isCheckingStatus = false }
        
        guard isUsingCloudKit else {
            accountStatusDescription = "Using Local Store (CloudKit disabled or failed to initialize)"
            isAccountAvailable = false
            return
        }
        
        let container = CKContainer(identifier: containerID)
        do {
            let status = try await container.accountStatus()
            switch status {
            case .available:
                accountStatusDescription = "iCloud Account Active & Available"
                isAccountAvailable = true
            case .noAccount:
                accountStatusDescription = "No iCloud Account Signed In (Check Settings -> Apple Account)"
                isAccountAvailable = false
            case .restricted:
                accountStatusDescription = "iCloud Access Restricted (ScreenTime / MDM)"
                isAccountAvailable = false
            case .couldNotDetermine:
                accountStatusDescription = "Could Not Determine iCloud Account Status"
                isAccountAvailable = false
            case .temporarilyUnavailable:
                accountStatusDescription = "iCloud Service Temporarily Unavailable"
                isAccountAvailable = false
            @unknown default:
                accountStatusDescription = "Unknown iCloud Status"
                isAccountAvailable = false
            }
        } catch {
            accountStatusDescription = "Error checking iCloud: \(error.localizedDescription)"
            isAccountAvailable = false
        }
    }
}
