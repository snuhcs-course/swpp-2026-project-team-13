import Darwin
import Foundation
import UIKit
import FirebaseAnalytics
import FirebaseCore
import FirebaseCrashlytics
import FirebasePerformance

/// Firebase telemetry (docs/TELEMETRY.md, docs/TELEMETRY-DESIGN.md):
/// - Crash Report: Crashlytics, once the account allows it.
/// - ANR: `HangDetector` reports a main thread unresponsive for 2 s or more as `app_hang`.
/// - Feature Usage: `screen_view` per screen and the events in `Event`.
/// - Response Time: a Performance network metric per HTTP attempt and custom traces.
/// Nothing is sent without GoogleService-Info.plist in the bundle, never under tests, and
/// never unless the signed-in account accepted analytics (`me/consents/`). Reports carry no
/// account names, answers, handwriting or free text: parameters are fixed labels and small numbers.
@MainActor enum Telemetry {
    private(set) static var enabled = false
    private static var screen = "launch"
    private static var traces: [String: Trace] = [:]
    /// debug, alpha, beta or release, from the SORI_BUILD_CHANNEL build setting.
    static var buildChannel: String {
        let value = Bundle.main.object(forInfoDictionaryKey: "SoriBuildChannel") as? String ?? ""
        return ["debug", "alpha", "beta", "release"].contains(value) ? value : "debug"
    }

    static func start() {
        guard !enabled, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
              Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist") != nil else { return }
        FirebaseApp.configure()
        enabled = true
        apply(enabled: false)
        HTTPInstrumentation.begin = { request in networkMetric(for: request) }
        HangDetector.shared.start { duration in Telemetry.hang(duration) }
    }

    // MARK: Consent

    /// The signed-in account's `telemetry_enabled` (`me/consents/`). Off when undecided,
    /// declined, offline, signed out or switching accounts; nothing is queued for later.
    /// Also gates the server-side analytics data: `client_stats` and Memory run/Echo Dragon plays.
    private(set) static var allowed = false
    private static var usage: Bool { enabled && allowed }
    private static var diagnostics: Bool { enabled && allowed }

    /// Info.plist starts Analytics, Crashlytics and Performance off, so nothing is sent before
    /// a choice. Turning it off stops collection from this call on and drops unsent crash reports.
    static func apply(enabled value: Bool) {
        allowed = value
        guard enabled else { return }
        Analytics.setAnalyticsCollectionEnabled(value)
        Performance.sharedInstance().isDataCollectionEnabled = value
        if !value { traces = [:] }   // dropped unstopped, so nothing is sent
        Crashlytics.crashlytics().setCrashlyticsCollectionEnabled(value)
        if !value { Crashlytics.crashlytics().deleteUnsentReports(); return }
        Analytics.setUserProperty(buildChannel, forName: "build_channel")
        Crashlytics.crashlytics().setCustomValue(buildChannel, forKey: "build_channel")
    }

    // MARK: Feature usage

    enum Event: String {
        case practiceStart = "practice_start", examStart = "exam_start", answerSubmit = "answer_submit"
        case minigameStart = "minigame_start", minigameEnd = "minigame_end", drillStageClear = "drill_stage_clear"
        case examExit = "exam_exit", resultView = "result_view", examOffer = "exam_offer", levelTestStage = "level_test_stage"
        case dailyItemComplete = "daily_item_complete", dailySetComplete = "daily_set_complete"
        case submitFailed = "submit_failed", errorShown = "error_shown"
    }

    static func screen(_ name: String) {
        screen = name
        if usage { Analytics.logEvent(AnalyticsEventScreenView, parameters: [AnalyticsParameterScreenName: name, AnalyticsParameterScreenClass: "AppModel"]) }
        if diagnostics { Crashlytics.crashlytics().setCustomValue(name, forKey: "screen") }
    }

    /// Logs one event. Values are fixed labels (String) or small integers, never user input.
    static func log(_ event: Event, _ parameters: [String: Any] = [:]) {
        guard usage else { return }
        Analytics.logEvent(event.rawValue, parameters: parameters.merging(["screen": screen]) { value, _ in value })
    }

    /// Segments for Analytics reports; nil clears the property.
    static func setPracticeLevel(_ level: Int?) {
        guard usage else { return }
        Analytics.setUserProperty(level.map(String.init), forName: "practice_level")
    }
    static func setRating(_ rating: Double?) {
        guard usage else { return }
        Analytics.setUserProperty(rating.flatMap(TelemetryLabel.ratingBucket), forName: "rating_bucket")
    }

    static func login(signup: Bool) {
        guard usage else { return }
        Analytics.logEvent(signup ? AnalyticsEventSignUp : AnalyticsEventLogin, parameters: [AnalyticsParameterMethod: "password"])
    }

    // MARK: Response time

    private static func networkMetric(for request: URLRequest) -> (Int?, Int) -> Void {
        guard usage, let url = request.url.flatMap(HTTPInstrumentation.metricURL),
              let metric = HTTPMetric(url: url, httpMethod: httpMethod(request.httpMethod)) else { return { _, _ in } }
        metric.requestPayloadSize = request.httpBody?.count ?? 0
        metric.start()
        return { statusCode, responseBytes in
            // A missing status code leaves the metric as a network failure.
            if let statusCode { metric.responseCode = statusCode }
            metric.responsePayloadSize = responseBytes
            metric.stop()
        }
    }

    private static func httpMethod(_ name: String?) -> HTTPMethod {
        switch name?.uppercased() {
        case "POST": return .post
        case "PUT": return .put
        case "PATCH": return .patch
        case "DELETE": return .delete
        case "HEAD": return .head
        default: return .get
        }
    }

    /// Starts a named custom trace; a running trace with the same key is replaced.
    static func beginTrace(_ name: String, key: String? = nil) {
        guard usage else { return }
        let key = key ?? name
        traces.removeValue(forKey: key)?.stop()
        traces[key] = Performance.startTrace(name: name)
    }

    static func endTrace(_ key: String, outcome: String? = nil) {
        guard let trace = traces.removeValue(forKey: key) else { return }
        if let outcome { trace.setValue(outcome, forAttribute: "outcome") }
        trace.stop()
    }

    // MARK: ANR

    private static func hang(_ duration: TimeInterval) {
        let ms = Int((duration * 1000).rounded())
        let severity = ms >= 5000 ? "severe" : "hang"
        if usage { Analytics.logEvent("app_hang", parameters: ["duration_ms": ms, "severity": severity, "screen": screen]) }
        guard diagnostics else { return }
        // Grouped in Crashlytics by domain and code; the custom keys say where it happened.
        let error = NSError(domain: "AppHang", code: ms >= 5000 ? 5000 : 2000, userInfo: [
            NSLocalizedDescriptionKey: "Main thread unresponsive for \(ms) ms on \(screen)"])
        Crashlytics.crashlytics().record(error: error, userInfo: ["duration_ms": ms, "screen": screen])
    }

    #if DEBUG
    /// Settings test controls; only in Debug builds.
    static func simulateHang(seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }
    static func simulateCrash() -> Never { fatalError("Telemetry test crash") }
    #endif
}

/// Watches the main thread from a background timer (see `HangTracker`). Hangs are not reported
/// while a debugger is attached, because breakpoints stop the main thread on purpose.
final class HangDetector: @unchecked Sendable {
    static let shared = HangDetector()
    static let threshold: TimeInterval = 2
    private let lock = NSLock()
    private var tracker = HangTracker(threshold: HangDetector.threshold)
    private var timer: DispatchSourceTimer?
    private var report: (@MainActor (TimeInterval) -> Void)?
    private var observers: [NSObjectProtocol] = []

    @MainActor func start(report: @escaping @MainActor (TimeInterval) -> Void) {
        guard timer == nil else { return }
        self.report = report
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.setActive(true) },
            center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.setActive(false) },
        ]
        // Starts inactive; the first didBecomeActive after launch turns watching on.
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "solfege.hang-detector", qos: .utility))
        timer.schedule(deadline: .now() + 0.5, repeating: 0.5, leeway: .milliseconds(50))
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        self.timer = timer
    }

    private func setActive(_ value: Bool) { lock.withLock { tracker.setActive(value) } }

    private func tick() {
        guard let token = lock.withLock({ tracker.ping(at: ProcessInfo.processInfo.systemUptime) }) else { return }
        DispatchQueue.main.async { [self] in
            let now = ProcessInfo.processInfo.systemUptime
            guard let duration = lock.withLock({ tracker.answered(token, at: now) }), !Self.debuggerAttached() else { return }
            MainActor.assumeIsolated { report?(duration) }
        }
    }

    private static func debuggerAttached() -> Bool {
        var info = kinfo_proc(); var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        return sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0 && (info.kp_proc.p_flag & P_TRACED) != 0
    }
}
