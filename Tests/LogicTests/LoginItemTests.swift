import ServiceManagement
import Testing
@testable import Logic

@Test func loginItemCanBeSwitchedOffWhileMacOSAwaitsApproval() {
    #expect(LoginItem.requested(.requiresApproval))
    #expect(LoginItem.requested(.enabled))
    #expect(!LoginItem.requested(.notRegistered))
    #expect(!LoginItem.requested(.notFound))
}
