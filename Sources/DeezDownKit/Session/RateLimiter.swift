import Foundation

/// At most `limit` grants in any `window`: the grant `limit` places back, kept in a ring, has
/// to have left the window before another is made.
actor RateLimiter {
    private let window: Duration
    private var grants: [ContinuousClock.Instant]
    private var oldest = 0

    init(limit: Int, window: Duration) {
        self.window = window
        grants = Array(repeating: .now - window, count: limit)
    }

    func acquire() async throws {
        while true {
            let now = ContinuousClock.now
            let age = now - grants[oldest]
            if age >= window {
                grants[oldest] = now
                oldest = (oldest + 1) % grants.count
                return
            }
            try await Task.sleep(for: window - age)
        }
    }
}
