import Foundation
import XCTest
@testable import NostrSDK

final class RelaySessionTests: XCTestCase {
    private final class RecordingSession: URLSession, @unchecked Sendable {
        var urls: [URL] = []
        var lastTask: URLSessionWebSocketTask?
        // relay.invalid never resolves, so resumed tasks fail without contacting a relay.
        private let backing = URLSession(configuration: .ephemeral)
        override func webSocketTask(with url: URL) -> URLSessionWebSocketTask {
            urls.append(url)
            let task = backing.webSocketTask(with: url)
            lastTask = task
            return task
        }
    }

    private let url = URL(string: "wss://relay.invalid")!

    func testDisconnectCreatesNoTaskAndConnectUsesCallerSession() throws {
        let session = RecordingSession()
        let relay = try Relay(url: url, session: session)
        relay.socket.disconnect()
        XCTAssertTrue(session.urls.isEmpty)
        relay.socket.connect()
        relay.socket.disconnect()
        relay.socket.connect()
        XCTAssertEqual(session.urls, [url, url])
        relay.socket.disconnect()
    }

    func testDisconnectNeverCreatesTask() throws {
        let session = RecordingSession()
        let socket = WebSocket(url, session: session)
        socket.disconnect()
        socket.send(.string("[]"))
        XCTAssertTrue(session.urls.isEmpty)
        socket.connect()
        let task = try XCTUnwrap(session.lastTask)
        // A close by the server takes the same teardown path as disconnect().
        socket.urlSession(session, webSocketTask: task, didCloseWith: .goingAway, reason: nil)
        socket.disconnect()
        socket.send(.string("[]"))
        XCTAssertEqual(session.urls.count, 1)
    }
}
