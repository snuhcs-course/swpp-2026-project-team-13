import Foundation

/// How the result screen was used, reported as result_view when the user leaves it.
struct ResultVisit {
    var mode: StudyMode
    var opened = Date()
    var feedbackOpened = false
    var annotationOpened = false
    var replayCount = 0
}

// Event points and the attempt's behaviour summary (docs/TELEMETRY-DESIGN.md 4.1–4.2).
extension AppModel {
    func screenChanged(from old: Screen) {
        updateWritingTime()
        if old == .exam, let record = session, record.attempt.status != "submitted" {
            Telemetry.log(.examExit, ["mode": record.attempt.studyMode.rawValue, "progress_index": record.cursor.progressIndex,
                                      "level": record.attempt.question.practiceLevelNumber ?? 0])
        }
        if old == .result, let visit = resultVisit {
            Telemetry.log(.resultView, ["mode": visit.mode.rawValue, "feedback_opened": visit.feedbackOpened ? 1 : 0,
                                        "annotation_opened": visit.annotationOpened ? 1 : 0, "replay_count": visit.replayCount,
                                        "duration_s": TelemetryLabel.seconds(from: visit.opened)])
            resultVisit = nil
        }
        if screen == .result, let mode = session?.attempt.studyMode { resultVisit = ResultVisit(mode: mode) }
        if screen == .examSelection, examOffer != nil, old != .examSelection { Telemetry.log(.examOffer, ["action": "shown"]) }
        if old == .examSelection, ![.question, .exam, .result, .levelTest, .recommendingExam].contains(screen) {
            Telemetry.log(.examOffer, ["action": "declined"])
        }
        // Plays left from an earlier launch or a lost connection go out when the user is home again.
        if screen == .main, let connection = rhythmConnection { MinigameUploads.shared.flush(connection) }
    }

    func noteResultFeedbackOpened() { resultVisit?.feedbackOpened = true }
    func noteResultAnnotationOpened() { resultVisit?.annotationOpened = true }
    func noteResultReplay() { resultVisit?.replayCount += 1 }

    func pausePlayback() { countForAttempt { $0.pauseCount += 1 }; player.pause() }
    func skipWritingWait() { countForAttempt { $0.skipWaitCount += 1 }; player.skipWritingWait() }
    func advancePlayback() { countForAttempt { $0.skipWaitCount += 1 }; player.advancePlayback() }

    /// Adds the time the answer sheet was open for writing: the exam screen in front, the
    /// attempt started and unlocked, and no tutorial over it. Call whenever one of those changes.
    func updateWritingTime(stopping: Bool = false) {
        let active = !stopping && screen == .exam && foreground && !writingTutorialOpen && !isLocked
        let id = writingAttemptId
        let elapsed = writingStopwatch.update(active: active, now: ProcessInfo.processInfo.systemUptime)
        writingAttemptId = active ? session?.id : nil
        if elapsed > 0, let id { countForAttempt(id) { $0.writingActiveMs += elapsed } }
    }

    /// Changes the summary of the attempt in progress; nothing once it is submitted.
    func countForAttempt(_ id: UUID? = nil, _ change: (inout ClientStats) -> Void) {
        guard var record = session, id == nil || record.id == id, record.attempt.status == "in_progress", !record.frozen else { return }
        var stats = record.clientStats ?? ClientStats()
        change(&stats); record.clientStats = stats
        try? persistRecord(record)
    }
}
