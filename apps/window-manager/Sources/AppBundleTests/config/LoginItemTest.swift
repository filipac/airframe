@testable import AppBundle
import ServiceManagement
import Testing

struct LoginItemTest {
    @Test func onlyAnExplicitAirframePreferenceCanChangeRegistration() {
        for status: SMAppService.Status in [.enabled, .notRegistered, .requiresApproval, .notFound] {
            #expect(LoginItemChange.plan(enabled: nil, status: status) == .none)
        }
    }

    @Test func respectsApprovalAndDoesNotReregisterOnEveryReload() {
        #expect(LoginItemChange.plan(enabled: true, status: .notRegistered) == .register)
        #expect(LoginItemChange.plan(enabled: true, status: .notFound) == .register)
        #expect(LoginItemChange.plan(enabled: true, status: .enabled) == .none)
        #expect(LoginItemChange.plan(enabled: true, status: .requiresApproval) == .none)
        #expect(LoginItemChange.plan(enabled: false, status: .enabled) == .unregister)
        #expect(LoginItemChange.plan(enabled: false, status: .requiresApproval) == .unregister)
        #expect(LoginItemChange.plan(enabled: false, status: .notRegistered) == .none)
        #expect(LoginItemChange.plan(enabled: false, status: .notFound) == .none)
    }
}
