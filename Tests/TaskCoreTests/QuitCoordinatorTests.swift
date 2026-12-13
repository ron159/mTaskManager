import AppKit
import Testing
@testable import TaskCore

@MainActor
private final class FakeApplication: QuitTarget {
    var processIdentifier: pid_t = getpid() + 1
    var activationPolicy = NSApplication.ActivationPolicy.regular
    var bundleIdentifier: String? = "example.document"
    var verifiedStartTime: UInt64? = 42
    var isTerminated = false
    var didRelaunch = false
    var acceptsQuit = true
    var exitsOnRequest = false
    var requests = 0

    func trackNewInstances() -> @MainActor () -> Bool {
        { self.didRelaunch }
    }

    func terminate() -> Bool {
        requests += 1
        isTerminated = exitsOnRequest
        return acceptsQuit
    }
}

@MainActor
@Suite
struct QuitCoordinatorTests {
    private let coordinator = QuitCoordinator(timeout: .zero, interval: .zero)

    private func statuses(
        _ app: FakeApplication, start: UInt64? = 42
    ) async -> [QuitStatus] {
        await withCheckedContinuation { continuation in
            var result = [QuitStatus]()
            coordinator.request(app, startTime: start) { status in
                result.append(status)
                if status != .sent { continuation.resume(returning: result) }
            }
        }
    }

    @Test func protectedTargetsNeverReceiveRequests() async {
        let app = FakeApplication()
        let originalPID = app.processIdentifier
        for pid in [-1, 0, 1, getpid()] {
            app.processIdentifier = pid
            #expect(await statuses(app) == [.blocked])
        }
        app.processIdentifier = originalPID
        for policy in [NSApplication.ActivationPolicy.accessory, .prohibited] {
            app.activationPolicy = policy
            #expect(await statuses(app) == [.blocked])
        }
        app.activationPolicy = .regular
        for id in [nil, "", "com.apple.finder", "com.apple.Dock", "com.apple.loginwindow"] {
            app.bundleIdentifier = id
            #expect(await statuses(app) == [.blocked])
        }
        #expect(app.requests == 0)
    }

    @Test func rejectsUnknownOrChangedIdentity() async {
        let app = FakeApplication()
        #expect(await statuses(app, start: nil) == [.blocked])
        #expect(await statuses(app, start: 41) == [.blocked])
        app.verifiedStartTime = nil
        #expect(await statuses(app) == [.blocked])
        app.isTerminated = true
        #expect(await statuses(app) == [.terminated])
        #expect(app.requests == 0)
    }

    @Test func deliveryDoesNotProveExitAndUserCanRetry() async {
        let app = FakeApplication()
        #expect(await statuses(app) == [.sent, .stillRunning])
        #expect(app.requests == 1)
        app.exitsOnRequest = true
        #expect(await statuses(app) == [.sent, .terminated])
        #expect(app.requests == 2)
    }

    @Test func ignoresDuplicateAndNeverSendsToReplacement() async {
        let app = FakeApplication()
        var duplicate: QuitStatus?
        let final = await withCheckedContinuation { continuation in
            coordinator.request(app, startTime: 42) { status in
                if status == .sent {
                    coordinator.request(app, startTime: 42) { duplicate = $0 }
                    app.isTerminated = true
                    app.didRelaunch = true
                } else {
                    continuation.resume(returning: status)
                }
            }
        }
        #expect(duplicate == .blocked)
        #expect(final == .relaunched)
        #expect(app.requests == 1)
    }

    @Test func distinguishesFailureFromConcurrentExit() async {
        let app = FakeApplication()
        app.acceptsQuit = false
        #expect(await statuses(app) == [.failed])
        app.exitsOnRequest = true
        #expect(await statuses(app) == [.terminated])
    }
}
