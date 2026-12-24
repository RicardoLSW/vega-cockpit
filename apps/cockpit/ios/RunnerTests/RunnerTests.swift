import Foundation
import Testing

struct RunnerTests {
  @Test func localNetworkPermissionWithoutTransportExceptions() {
    let info = Bundle.main.infoDictionary
    let purpose = info?["NSLocalNetworkUsageDescription"] as? String
    #expect(purpose?.contains("Windows") == true)
    #expect(info?["NSAppTransportSecurity"] == nil)
    #expect(info?["UIBackgroundModes"] == nil)
  }

  @Test func tabletCanResizeAndRotate() throws {
    // Bundle.infoDictionary resolves device-specific keys for the running idiom.
    let plist = Bundle.main.bundleURL.appendingPathComponent("Info.plist")
    let info = try PropertyListSerialization.propertyList(
      from: Data(contentsOf: plist), format: nil) as? [String: Any]
    let orientations = try #require(info?["UISupportedInterfaceOrientations~ipad"] as? [String])
    #expect(Set(orientations).count == 4)
    #expect(info?["UIRequiresFullScreen"] as? Bool != true)
  }
}
