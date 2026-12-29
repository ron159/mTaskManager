import ServiceManagement

@MainActor
protocol LoginItemService: AnyObject {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

extension SMAppService: LoginItemService {}

extension LoginItemService {
    func setLoginItemEnabled(_ enabled: Bool) throws -> SMAppService.Status {
        let current = status
        if enabled && (current == .notRegistered || current == .notFound) {
            // A signed app can report .notFound before its first registration.
            do { try register() }
            catch {
                guard status == .requiresApproval else { throw error }
                return .requiresApproval
            }
        } else if !enabled && (current == .enabled || current == .requiresApproval) {
            try unregister()
        }
        return status
    }

    // Run installation commands in the signed main app, without creating another status item.
    func runLoginItemCommand(_ arguments: [String]) -> Int32 {
        do {
            let result: SMAppService.Status
            switch arguments {
            case ["status"]: result = status
            case ["enable"]: result = try setLoginItemEnabled(true)
            case ["disable"]: result = try setLoginItemEnabled(false)
            default:
                print("Usage: mTaskManager --login-item status|enable|disable")
                return 2
            }
            switch result {
            case .enabled: print("enabled")
            case .notRegistered: print("notRegistered")
            case .requiresApproval: print("requiresApproval")
            case .notFound: print("notFound")
            @unknown default: print("unknown")
            }
            if arguments == ["enable"] && result != .enabled { return 1 }
            if arguments == ["disable"] && result != .notRegistered { return 1 }
            return 0
        } catch {
            print(error.localizedDescription)
            return 1
        }
    }
}
