import Network
import XCTest
@testable import TooCheapFiCore

/// Makes real HTTP requests to a server on this machine
final class NetworkUtilitiesTests: XCTestCase {
    private var listener: NWListener?

    override func tearDown() {
        listener?.cancel()
        super.tearDown()
    }

    /// Starts a server that gives every request the same response
    /// - Returns: The server's base URL
    private func serve(_ response: String) throws -> String {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener

        let ready = expectation(description: "Server ready")
        listener.stateUpdateHandler = { state in
            if case .ready = state { ready.fulfill() }
        }
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { _, _, _, _ in
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
                    connection.cancel()
                })
            }
        }
        listener.start(queue: .global())
        wait(for: [ready], timeout: 5)
        return "http://127.0.0.1:\(try XCTUnwrap(listener.port).rawValue)"
    }

    private func redirect(to location: String) -> String {
        "HTTP/1.1 302 Found\r\nLocation: \(location)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
    }

    func testHTTPGet_ReturnsBody() throws {
        let server = try serve("HTTP/1.1 200 OK\r\nContent-Length: 5\r\nConnection: close\r\n\r\nhello")
        let result = NetworkUtilities.httpGet(server, timeout: 5)
        XCTAssertTrue(result.success)
        XCTAssertEqual(result.statusCode, 200)
        XCTAssertEqual(result.body, "hello")
        XCTAssertNil(result.redirectURL)
    }

    func testHTTPGet_ReportsRedirectInsteadOfFollowingIt() throws {
        let server = try serve(redirect(to: "https://login.example/start?id=1"))
        let result = NetworkUtilities.httpGet(server, timeout: 5)
        XCTAssertEqual(result.statusCode, 302)
        XCTAssertEqual(result.redirectURL, "https://login.example/start?id=1")
    }

    func testHTTPGet_ResolvesRelativeRedirect() throws {
        let server = try serve(redirect(to: "/login"))
        let result = NetworkUtilities.httpGet("\(server)/hotspot-detect.html", timeout: 5)
        XCTAssertEqual(result.redirectURL, "\(server)/login")
    }

    func testCaptivePortalIsDetectedOverHTTP() throws {
        let server = try serve(redirect(to: "https://login.example/"))
        let result = ConnectivityChecker(captivePortalURL: server).checkHTTP()
        XCTAssertTrue(result.captivePortalDetected)
        XCTAssertEqual(result.captivePortalURL, "https://login.example/")
    }
}
