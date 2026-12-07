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

    func testHostResolverReaderIsLinked() {
        XCTAssertNotNil(NSClassFromString("PBHostResolver") as? any HostResolverReading.Type)
    }

    func testProbePollWaitRoundsUpAndCapsAtCancellationInterval() {
        XCTAssertEqual(LANScanner.pollTimeoutMS(now: 10, deadline: 9), 0)
        XCTAssertEqual(LANScanner.pollTimeoutMS(now: 10, deadline: 10), 0)
        XCTAssertEqual(LANScanner.pollTimeoutMS(now: 10, deadline: 11), 1)
        XCTAssertEqual(LANScanner.pollTimeoutMS(now: 10, deadline: 1_000_011), 2)
        XCTAssertEqual(LANScanner.pollTimeoutMS(now: 10, deadline: .max), 100)
    }

    func testPreviewRetryPrefersFailedURLOverPreviouslyLoadedPage() throws {
        let previous = try XCTUnwrap(URL(string: "http://localhost:5173/settings"))
        let failed = try XCTUnwrap(URL(string: "http://localhost:8000/dashboard"))
        let failure = NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotConnectToHost,
                              userInfo: [NSURLErrorFailingURLErrorKey: failed])

        XCTAssertEqual(PreviewPage.retryTarget(for: failure, currentURL: previous, requestedURL: nil), failed)
    }

    func testPreviewRetryFallsBackToCurrentPageThenInitialURL() throws {
        let initial = try XCTUnwrap(URL(string: "http://localhost:5173/"))
        let current = try XCTUnwrap(URL(string: "http://localhost:5173/settings"))
        let failure = NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotConnectToHost)

        XCTAssertEqual(PreviewPage.retryTarget(for: failure, currentURL: current, requestedURL: initial), current)
        XCTAssertEqual(PreviewPage.retryTarget(for: failure, currentURL: nil, requestedURL: initial), initial)
    }

    func testPortRefreshAllowsNextTimerTickAfterSlowScan() {
        var gate = PortMonitor.RefreshGate()
        let start = ContinuousClock.now

        XCTAssertTrue(gate.begin(at: start))
        XCTAssertFalse(gate.begin(at: start.advanced(by: .seconds(1))))
        gate.finish()
        XCTAssertTrue(gate.begin(at: start.advanced(by: .seconds(2))))
    }

    func testPortRefreshWaitsForCandidateConfirmationInterval() {
        var gate = PortMonitor.RefreshGate()
        let start = ContinuousClock.now

        XCTAssertTrue(gate.begin(at: start))
        gate.finish()
        XCTAssertFalse(gate.begin(at: start.advanced(by: .milliseconds(1499))))
        XCTAssertTrue(gate.begin(at: start.advanced(by: .milliseconds(1500))))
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
