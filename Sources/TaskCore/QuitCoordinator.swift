import AppKit

public enum QuitStatus: Sendable, Equatable {
    case sent, terminated, stillRunning, failed, blocked, relaunched
}

@MainActor
public final class QuitCoordinator {
    private static let protectedBundles: Set<String> = [
        "com.apple.finder", "com.apple.dock", "com.apple.systemuiserver",
        "com.apple.controlcenter", "com.apple.loginwindow", "com.apple.windowserver"
    ]

    private var pending = Set<pid_t>()
    private let timeout: Duration
    private let interval: Duration

    public convenience init() {
        self.init(timeout: .seconds(5), interval: .milliseconds(200))
    }

    init(timeout: Duration, interval: Duration) {
        self.timeout = timeout
        self.interval = interval
    }

    public func canQuit(_ app: NSRunningApplication, startTime: UInt64?) -> Bool {
        allows(app, startTime: startTime)
    }

    public func requestQuit(
        _ app: NSRunningApplication, startTime: UInt64?,
        update: @escaping @MainActor (QuitStatus) -> Void
    ) {
        request(app, startTime: startTime, update: update)
    }

    private func allows(_ app: any QuitTarget, startTime: UInt64?) -> Bool {
        let pid = app.processIdentifier
        guard pid > 1, pid != getpid(), !pending.contains(pid),
              app.activationPolicy == .regular, !app.isTerminated,
              let id = app.bundleIdentifier, !id.isEmpty,
              !Self.protectedBundles.contains(id.lowercased()),
              let startTime, startTime != 0 else { return false }
        return app.verifiedStartTime == startTime
    }

    func request(
        _ app: any QuitTarget, startTime: UInt64?,
        update: @escaping @MainActor (QuitStatus) -> Void
    ) {
        guard !app.isTerminated else { return update(.terminated) }
        let hasNewInstance = app.trackNewInstances()
        guard allows(app, startTime: startTime) else { return update(.blocked) }

        let pid = app.processIdentifier
        pending.insert(pid)
        let sent = app.terminate()
        if sent { update(.sent) }

        // NSRunningApplication refreshes on the next main run loop turn, even on failure.
        let deadline = ContinuousClock.now + timeout
        Task {
            repeat {
                try? await Task.sleep(for: interval)
                if app.isTerminated {
                    // A relaunch can arrive just after the original exits.
                    try? await Task.sleep(for: interval)
                    pending.remove(pid)
                    return update(hasNewInstance() ? .relaunched : .terminated)
                }
            } while sent && ContinuousClock.now < deadline
            pending.remove(pid)
            update(sent ? .stillRunning : .failed)
        }
    }
}

@MainActor
protocol QuitTarget: AnyObject {
    var processIdentifier: pid_t { get }
    var activationPolicy: NSApplication.ActivationPolicy { get }
    var bundleIdentifier: String? { get }
    var isTerminated: Bool { get }
    var verifiedStartTime: UInt64? { get }
    func trackNewInstances() -> @MainActor () -> Bool
    func terminate() -> Bool
}

extension NSRunningApplication: QuitTarget {
    var verifiedStartTime: UInt64? {
        let pid = processIdentifier
        guard let current = NSRunningApplication(processIdentifier: pid),
              current.isEqual(self), !current.isTerminated else { return nil }
        // The sampler also checks both real and effective UID and rejects system tasks.
        return processStartTime(pid)
    }

    func trackNewInstances() -> @MainActor () -> Bool {
        guard let bundleIdentifier, let bundleURL else { return { false } }
        let previous = Self.runningApplications(withBundleIdentifier: bundleIdentifier)
        return {
            Self.runningApplications(withBundleIdentifier: bundleIdentifier).contains {
                !$0.isTerminated && $0.bundleURL == bundleURL && !previous.contains($0)
            }
        }
    }
}
