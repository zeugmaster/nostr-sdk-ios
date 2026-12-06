import Combine
import Foundation
import XCTest
@testable import NostrSDK

final class WebSocketTests: XCTestCase {
    private let url = URL(string: "wss://relay.invalid")!

    func testFailureOnLiveTaskIsReported() {
        let socket = WebSocket(url, session: URLSession(configuration: .ephemeral))
        let errored = expectation(description: "error reported")
        errored.assertForOverFulfill = false
        let subscription = socket.subject.sink { if case .error = $0 { errored.fulfill() } }
        socket.connect()
        wait(for: [errored], timeout: 10)
        subscription.cancel()
    }

    func testFailureOfTaskReplacedByDisconnectIsSilent() {
        let socket = WebSocket(url, session: URLSession(configuration: .ephemeral))
        let errored = expectation(description: "no error reported")
        errored.isInverted = true
        let subscription = socket.subject.sink { if case .error = $0 { errored.fulfill() } }
        socket.connect()
        socket.disconnect()
        wait(for: [errored], timeout: 3)
        subscription.cancel()
    }
}
