import CoreGraphics
import os

/// Tracks only pending Accessibility work. Replacing a request or disabling snapping
/// invalidates outstanding callbacks even while the window's app is slow to answer.
final class WindowRequests {
    private let latest = OSAllocatedUnfairLock(initialState: [CGWindowID: ObjectIdentifier]())
    private let retired: (CGWindowID) -> Void

    init(retired: @escaping (CGWindowID) -> Void = { _ in }) { self.retired = retired }
    func begin(_ window: CGWindowID) -> Request { Request(window, owner: self) }
    func contains(_ window: CGWindowID) -> Bool { latest.withLock { $0[window] != nil } }
    func cancelAll() { latest.withLock { $0.removeAll() } }

    final class Request {
        let id: CGWindowID
        private let owner: WindowRequests

        fileprivate init(_ id: CGWindowID, owner: WindowRequests) {
            self.id = id
            self.owner = owner
            owner.latest.withLock { $0[id] = ObjectIdentifier(self) }
        }

        var current: Bool { owner.latest.withLock { $0[id] == ObjectIdentifier(self) } }

        deinit {
            let wasLatest = owner.latest.withLock { entries in
                guard entries[id] == ObjectIdentifier(self) else { return false }
                entries[id] = nil
                return true
            }
            if wasLatest { owner.retired(id) }
        }
    }
}
