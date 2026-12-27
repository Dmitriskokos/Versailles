import AppKit
import Testing
@testable import VersaillesMac

struct MacLoginItemTests {
    @Test func onlyLoginEventsSuppressTheInitialWindow() {
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEOpenApplication),
                                           targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
                                           transactionID: AETransactionID(kAnyTransactionID))
        #expect(!MacLoginItem.launchedAtLogin(nil))
        #expect(!MacLoginItem.launchedAtLogin(event))
        event.setParam(NSAppleEventDescriptor(enumCode: OSType(keyAELaunchedAsLogInItem)), forKeyword: AEKeyword(keyAEPropData))
        #expect(MacLoginItem.launchedAtLogin(event))
    }
}
