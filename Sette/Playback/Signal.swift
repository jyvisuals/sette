import Foundation
import Network

/// Whether there’s a connection, and whether it’s one to fill up on.
final class Signal: @unchecked Sendable {
    static let shared = Signal()
    private let monitor = NWPathMonitor()
    private let lock = NSLock()
    private var now = (connected: true, free: false)
    private var listener: (@Sendable () -> Void)?

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let on = path.status == .satisfied
            let heard = self.lock.withLock {
                self.now = (on, on && !path.isExpensive && !path.isConstrained)
                return self.listener
            }
            heard?()
        }
        monitor.start(queue: .global(qos: .utility))
    }

    /// Hear about every change, starting with how it is now.
    func listen(_ listener: @escaping @Sendable () -> Void) {
        lock.withLock { self.listener = listener }
        listener()
    }

    var connected: Bool { lock.withLock { now.connected } }
    /// Wi-Fi, and nobody asked to go easy on it.
    var free: Bool { lock.withLock { now.free } }

    /// A dropped or missing connection, however deep it’s buried in the error.
    static func lost(_ error: Error?) -> Bool {
        var next = error as NSError?
        while let error = next {
            if error.domain == NSURLErrorDomain {
                let codes: [URLError.Code] = [
                    .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost,
                    .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff, .callIsActive,
                ]
                return codes.contains { $0.rawValue == error.code }
            }
            next = error.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }
}
