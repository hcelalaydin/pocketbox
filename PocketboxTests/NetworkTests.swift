import XCTest
@testable import Pocketbox

final class NetworkTests: XCTestCase {
    func testDiscoveryDurationClampsFiniteValues() {
        XCTAssertEqual(DeviceDiscovery.scanDuration(-1e30), .seconds(1))
        XCTAssertEqual(DeviceDiscovery.scanDuration(0), .seconds(1))
        XCTAssertEqual(DeviceDiscovery.scanDuration(2.5), .seconds(2.5))
        XCTAssertEqual(DeviceDiscovery.scanDuration(1e30), .seconds(30))
    }

    func testDiscoveryDurationDefaultsForNonFiniteValues() {
        for seconds in [Double.nan, .infinity, -.infinity] {
            XCTAssertEqual(DeviceDiscovery.scanDuration(seconds), .seconds(4))
        }
    }

    func testBrowserURLPrefersPort80Then443() {
        XCTAssertEqual(browserURL(ports: [8080, 443, 80])?.absoluteString, "http://192.168.1.2")
        XCTAssertEqual(browserURL(ports: [8080, 443])?.absoluteString, "https://192.168.1.2")
    }

    func testBrowserURLUsesHTTPFor8080OrUnknownPorts() {
        XCTAssertEqual(browserURL(ports: [22, 8080])?.absoluteString, "http://192.168.1.2:8080")
        XCTAssertEqual(browserURL(ports: [])?.absoluteString, "http://192.168.1.2")
    }

    func testBrowserURLOmitsKnownNonWebPorts() {
        XCTAssertNil(browserURL(ports: [22, 445]))
    }

    private func browserURL(ports: [Int]) -> URL? {
        LANScanner.Host(address: "192.168.1.2", name: nil, foundBy: "ping", openPorts: ports, latencyMS: nil).browserURL
    }
}
