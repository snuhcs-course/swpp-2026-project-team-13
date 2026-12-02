import Foundation

// Telemetry hooks that stay free of any analytics SDK, so SolfegeCore builds and tests without one.
// The app installs the sinks in Services/Telemetry.swift; tests and the package leave them nil.

@MainActor enum HTTPInstrumentation {
    /// Called as each HTTP attempt starts. The returned closure receives the status code
    /// (nil when no response arrived) and the number of response bytes read.
    static var begin: ((URLRequest) -> (_ statusCode: Int?, _ responseBytes: Int) -> Void)?

    /// The request URL as it may be reported: no query, fragment or credentials, and every
    /// identifier path segment (UUID or long hex digest) replaced with ":id".
    nonisolated static func metricURL(_ url: URL) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme == "https" || components.scheme == "http", components.host != nil else { return nil }
        components.query = nil; components.fragment = nil; components.user = nil; components.password = nil
        components.percentEncodedPath = components.percentEncodedPath
            .split(separator: "/", omittingEmptySubsequences: false)
            .map { isIdentifier($0) ? ":id" : String($0) }
            .joined(separator: "/")
        return components.url
    }

    nonisolated private static func isIdentifier(_ segment: Substring) -> Bool {
        if UUID(uuidString: String(segment)) != nil { return true }
        // Content hashes (sha256) and similar opaque keys.
        return segment.count >= 16 && segment.allSatisfy(\.isHexDigit)
    }
}

/// Main-thread responsiveness bookkeeping for the app-hang (ANR) watchdog. Times are seconds
/// from a monotonic clock. A background timer asks `ping(at:)` whether to post a block to the
/// main queue; that block calls `answered(_:at:)`, which returns the hang to report.
struct HangTracker {
    let threshold: TimeInterval
    private var generation = 0
    private var outstanding: (sent: TimeInterval, generation: Int)?
    private var active = false

    init(threshold: TimeInterval) { self.threshold = threshold }

    /// The token to send to the main thread, or nil while inactive or while a ping is still waiting.
    mutating func ping(at now: TimeInterval) -> Int? {
        guard active, outstanding == nil else { return nil }
        outstanding = (now, generation)
        return generation
    }

    /// The time the main thread was unresponsive, when it reached the threshold.
    mutating func answered(_ token: Int, at now: TimeInterval) -> TimeInterval? {
        guard let ping = outstanding, ping.generation == token else { return nil }
        outstanding = nil
        let duration = now - ping.sent
        return active && duration >= threshold ? duration : nil
    }

    /// Hangs count only while the app is in the foreground. Changing state drops the waiting
    /// ping, so time spent suspended in the background is never reported as a hang.
    mutating func setActive(_ value: Bool) {
        active = value; generation += 1; outstanding = nil
    }
}
