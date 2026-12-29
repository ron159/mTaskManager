import AppKit
import ServiceManagement
import Testing
@testable import mTaskManager

@MainActor
private final class TestLoginItem: LoginItemService {
    var status: SMAppService.Status = .notRegistered
    var registrationStatus: SMAppService.Status = .enabled
    var failureStatus: SMAppService.Status?

    func register() throws {
        if let failureStatus {
            status = failureStatus
            throw CocoaError(.fileWriteNoPermission)
        }
        status = registrationStatus
    }

    func unregister() throws {
        if failureStatus != nil { throw CocoaError(.fileWriteNoPermission) }
        status = .notRegistered
    }
}

@MainActor
struct LoginItemTests {
    private let service = TestLoginItem()
    private let model = ActivityModel()

    private func toggle(_ panel: ActivityPanelController, title: String = "登录时启动") throws {
        let menu = panel.makeOptionsMenu()
        let item = try #require(menu.item(withTitle: title))
        #expect(item.isEnabled)
        menu.performActionForItem(at: menu.index(of: item))
    }

    @Test func canRegisterFromNotFoundAndDisableAgain() throws {
        service.status = .notFound
        let panel = ActivityPanelController(model: model, loginItem: service) {}
        #expect(panel.makeOptionsMenu().item(withTitle: "登录时启动")?.state == .off)
        try toggle(panel)
        #expect(service.status == .enabled)
        #expect(panel.makeOptionsMenu().item(withTitle: "登录时启动")?.state == .on)
        try toggle(panel)
        #expect(service.status == .notRegistered)
        #expect(model.notice == "已关闭登录时启动")
    }

    @Test func approvalIsDistinctAndCanBeCancelled() throws {
        service.registrationStatus = .requiresApproval
        let panel = ActivityPanelController(model: model, loginItem: service) {}
        try toggle(panel)
        let menu = panel.makeOptionsMenu()
        #expect(menu.item(withTitle: "登录时启动（待批准）")?.state == .mixed)
        #expect(menu.item(withTitle: "打开登录项设置…")?.action != nil)
        #expect(model.notice?.contains("允许") == true)
        try toggle(panel, title: "登录时启动（待批准）")
        #expect(service.status == .notRegistered)
        // Changes made in System Settings must be reflected when reopening the menu.
        service.status = .enabled
        #expect(panel.makeOptionsMenu().item(withTitle: "登录时启动")?.state == .on)
    }

    @Test func errorsPreserveStateAndAllowRetry() throws {
        let panel = ActivityPanelController(model: model, loginItem: service) {}
        service.failureStatus = .notRegistered
        try toggle(panel)
        #expect(model.notice?.hasPrefix("无法开启") == true)
        #expect(panel.makeOptionsMenu().item(withTitle: "登录时启动")?.state == .off)
        service.failureStatus = nil
        try toggle(panel)
        #expect(model.notice == "已开启登录时启动")
        service.failureStatus = .enabled
        try toggle(panel)
        #expect(model.notice?.hasPrefix("无法关闭") == true)
        #expect(panel.makeOptionsMenu().item(withTitle: "登录时启动")?.state == .on)
    }

    @Test func registrationDeniedBySystemOffersSettings() throws {
        let panel = ActivityPanelController(model: model, loginItem: service) {}
        service.failureStatus = .requiresApproval
        try toggle(panel)
        #expect(model.notice?.contains("允许") == true)
        #expect(panel.makeOptionsMenu().item(withTitle: "打开登录项设置…") != nil)
        #expect(service.runLoginItemCommand(["enable"]) != 0)
    }

    @Test func commandsAreExplicitAndIdempotent() {
        #expect(service.runLoginItemCommand(["status"]) == 0)
        #expect(service.runLoginItemCommand(["enable", "extra"]) == 2)
        #expect(service.status == .notRegistered)
        #expect(service.runLoginItemCommand(["enable"]) == 0)
        #expect(service.status == .enabled)
        service.failureStatus = .notRegistered
        #expect(service.runLoginItemCommand(["enable"]) == 0)
        #expect(service.status == .enabled)
        service.failureStatus = nil
        #expect(service.runLoginItemCommand(["disable"]) == 0)
        #expect(service.status == .notRegistered)
    }
}
