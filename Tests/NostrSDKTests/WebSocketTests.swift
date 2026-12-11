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

    func testConcurrentConnectDisconnectSendIsThreadSafe() {
        let socket = WebSocket(url, session: URLSession(configuration: .ephemeral))
        // The failing tasks also report back on CFNetwork queues while this runs.
        DispatchQueue.concurrentPerform(iterations: 20_000) { iteration in
            switch iteration % 3 {
            case 0: socket.connect()
            case 1: socket.send(.string("[\"CLOSE\",\"sub\"]"))
            default: socket.disconnect(closeCode: .goingAway)
            }
        }
        socket.disconnect()
    }
}
