//
//  WebSocket.swift
//
//
//  Created by Bryan Montz on 4/13/23.
//

import Combine
import Foundation

/// An enumeration of various types of socket events.
enum WebSocketEvent: CustomStringConvertible {
    /// Indicates that the socket has been successfully connected.
    case connected
    
    /// Indicates that a message has been received through the connection.
    case message(URLSessionWebSocketTask.Message)
    
    /// Indicates that the socket has been disconnected and includes the closure type and reason.
    case disconnected(URLSessionWebSocketTask.CloseCode, String?)
    
    /// Indicates that an error has occurred with the conection.
    case error(Error)
    
    var description: String {
        switch self {
        case .connected:
            return "Connected."
        case .message(let message):
            // Never include the message content: nostr events can carry multi-kilobyte
            // payloads (e.g. encrypted gift wraps), which would flood the logs.
            switch message {
            case .string(let string):
                return "Received string message (\(string.utf8.count) bytes)."
            case .data(let data):
                return "Received data message (\(data.count) bytes)."
            @unknown default:
                return "Received message."
            }
        case .disconnected(let closeCode, let reason):
            return "Disconnected. close code: \(closeCode), reason: \(String(describing: reason))"
        case .error(let error):
            return "Error: \(error)"
        }
    }
}

/// An object that manages the socket connection to a server.
final class WebSocket: NSObject, URLSessionWebSocketDelegate {
    
    /// The server's URL.
    let url: URL
    
    private let session: URLSession

    // The live task is read and replaced from the caller's thread, the session's delegate queue and
    // receive/send completion queues, so every access goes through `lock`. Never call into
    // URLSession or `subject` while holding it.
    private let lock = NSLock()
    private var liveTask: URLSessionWebSocketTask?
    
    /// A channel through which socket events are reported.
    let subject = PassthroughSubject<WebSocketEvent, Never>()
    
    /// Initializes a ``WebSocket`` with a provided server URL and optionally, a ``URLSession``.
    /// - Parameters:
    ///   - url: The URL of the server to connect to.
    ///   - session: The session in which to make the socket connection. If not provided, the standard one will be used.
    init(_ url: URL, session: URLSession = .shared) {
        self.url = url
        self.session = session
    }
    
    /// Establishes a connection with the server at the configured URL.
    ///
    /// Reuses the live task if there is one, otherwise creates a new one on the session.
    func connect() {
        let task = liveTaskOrNew()
        receive(on: task)
        task.resume()
    }
    
    /// Disconnects the socket from the server.
    ///
    /// Callbacks of the cancelled task are ignored from now on. No task is created here, so this is safe
    /// to call after the session was invalidated; the next ``connect()`` creates a new task.
    /// - Parameters:
    ///   - closeCode: The type of closure that is being requested.
    ///   - reason: The reason for the closure.
    func disconnect(closeCode: URLSessionWebSocketTask.CloseCode = .normalClosure, reason: Data? = nil) {
        close(detachTask(), closeCode: closeCode, reason: reason)
    }
    
    /// Sends a message through the socket to the server.
    ///
    /// Without a live task (before ``connect()`` or after ``disconnect(closeCode:reason:)``) the message is
    /// dropped: ``Relay`` only sends while connected, and a disconnected relay must not turn into an error.
    /// - Parameter message: The message to send to the server.
    func send(_ message: URLSessionWebSocketTask.Message) {
        guard let task = currentTask else { return }
        task.send(message) { [weak self] error in
            guard let error, let self, self.isLive(task) else { return }
            self.subject.send(.error(error))
        }
    }

    private func receive(on task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            // A task replaced by disconnect() fails with POSIX 57 ("Socket is not connected"),
            // which is expected. The same error on the live task means the system dropped the
            // socket (e.g. while the app was suspended) and must not leave the relay "connected".
            guard let self, self.isLive(task) else { return }
            switch result {
            case .success(let message):
                self.subject.send(.message(message))
                self.receive(on: task)
            case .failure(let error):
                self.subject.send(.error(error))
            }
        }
    }

    private func close(_ task: URLSessionWebSocketTask?, closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        task?.cancel(with: closeCode, reason: reason)

        let reasonString: String?
        if let reason {
            reasonString = String(data: reason, encoding: .utf8)
        } else {
            reasonString = nil
        }
        subject.send(.disconnected(closeCode, reasonString))
    }

    // MARK: - Live task (guarded by `lock`)

    private var currentTask: URLSessionWebSocketTask? {
        lock.lock()
        defer { lock.unlock() }
        return liveTask
    }

    private func isLive(_ task: URLSessionWebSocketTask) -> Bool {
        currentTask === task
    }

    private func liveTaskOrNew() -> URLSessionWebSocketTask {
        if let task = currentTask {
            return task
        }
        let newTask = session.webSocketTask(with: url)
        newTask.delegate = self

        lock.lock()
        let task = liveTask ?? newTask
        liveTask = task
        lock.unlock()

        if task !== newTask {
            newTask.cancel() // a concurrent connect() installed its task first
        }
        return task
    }

    /// Removes the live task (only if it is `expected`, when given) and returns it.
    private func detachTask(_ expected: URLSessionWebSocketTask? = nil) -> URLSessionWebSocketTask? {
        lock.lock()
        defer { lock.unlock() }
        guard let task = liveTask, expected == nil || expected === task else {
            return nil
        }
        liveTask = nil
        return task
    }

    // MARK: - URLSessionWebSocketDelegate

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol theProtocol: String?) {
        guard isLive(webSocketTask) else { return }
        subject.send(.connected)
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        guard let task = detachTask(webSocketTask) else { return } // already replaced by disconnect()
        close(task, closeCode: closeCode, reason: reason)
    }
}
