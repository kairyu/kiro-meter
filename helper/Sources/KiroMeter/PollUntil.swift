import Foundation

/// Checks `condition` every `interval` until it holds or `timeout` passes, then calls
/// `done` once with whether it held. For "wait until macOS has caught up" steps (a window
/// back in place, an app in front, a permission granted), which used to be hand-written
/// timers with their own state. Runs in the common run-loop modes, so menus and tracking
/// don't pause it. Cancelling (or dropping the last reference) stops it without `done`.
@MainActor
final class PollUntil {
    private var timer: Timer?

    var isActive: Bool { timer != nil }

    @discardableResult
    init(
        every interval: TimeInterval, timeout: TimeInterval? = nil,
        until condition: @escaping @MainActor () -> Bool,
        then done: @escaping @MainActor (_ held: Bool) -> Void
    ) {
        let start = Date()
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.timer != nil else { return }
                let held = condition()
                guard held || timeout.map({ Date().timeIntervalSince(start) >= $0 }) == true else { return }
                self.cancel()
                done(held)
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
    }

    deinit { MainActor.assumeIsolated { timer?.invalidate() } }
}
