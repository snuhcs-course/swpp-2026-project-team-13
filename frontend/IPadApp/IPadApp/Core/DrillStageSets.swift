import Foundation

struct DrillStageQuestion: Codable, Identifiable, Equatable {
    let id: String
    var catalogId: String?
    let bpm: Double
    let questionId: String
    let sourceSha256: String
    let collection: String
    let firstMeasure: Int
    var bars: Int?
    var notes: [Int]?
    var keyFifths: Int? = nil
}
struct DrillStageSet: Codable, Identifiable, Equatable {
    let number: Int
    let game: DrillGame
    let questions: [DrillStageQuestion]
    var id: Int { number }
}
struct DrillStageCourse: Codable {
    let version: String
    let stages: [DrillStageSet]
    func validate() throws {
        guard ["drill-stage-sets-1","drill-stage-sets-2","drill-stage-sets-3","drill-stage-sets-4"].contains(version), Set(stages.map(\.number)).count == stages.count else { throw invalid }
        for set in stages {
            guard let stage = DrillStairs.stage(set.number), stage.game == set.game,
                  set.questions.count == (set.game == .memoryRun ? 4 : set.game == .rhythmPuzzle ? 5 : 6),
                  Set(set.questions.map(\.id)).count == set.questions.count else { throw invalid }
            for q in set.questions {
                guard !q.id.isEmpty, q.sourceSha256.count == 64, (40...240).contains(q.bpm), q.firstMeasure>=1 else { throw invalid }
                if version != "drill-stage-sets-1", set.game == .memoryRun {
                    guard let fifths=q.keyFifths, let cap=DrillMemoryPolicy.maximumFifths(stair:set.number), abs(fifths)<=cap else { throw invalid }
                }
                if set.game == .echoDragon {
                    guard let notes=q.notes, notes.count==2, notes.allSatisfy({ (21...108).contains($0) }) else { throw invalid }
                } else {
                    guard q.catalogId != nil, q.bars == 2 else { throw invalid }
                }
            }
        }
    }
    private var invalid: SolfegeError { .invalidScore("스테이지 문제 구성을 확인해 주세요.") }
}
enum DrillMemoryPolicy {
    static func maximumFifths(stair: Int) -> Int? {
        guard let index=DrillStairs.stages.filter({ $0.game == .memoryRun }).firstIndex(where:{ $0.number == stair }) else { return nil }
        return [0,0,1,1,2,2,3,3,7,7][index]
    }
}
struct DrillRoundResult: Codable, Equatable {
    let accuracy: Int
    let revealed: Bool
    let elapsedMs: Int
    var correct: Bool { accuracy == 100 && !revealed }
}
/// Whether "정답 보기" asks first. A stage and a Daily Training item each ask once;
/// free play answers at once, as it always has.
enum RevealConfirmation {
    static let stageMessage = "정답을 보면 이번 스테이지를 클리어할 수 없어요."
    static let dailyMessage = "정답을 보면 이 문제는 바로 끝나고 다시 풀 수 없어요."
    /// `stageAcknowledged` is nil outside a stage.
    static func needed(stageAcknowledged: Bool?, daily: Bool, dailyAcknowledged: Bool) -> Bool {
        if let stageAcknowledged { return !stageAcknowledged }
        return daily && !dailyAcknowledged
    }
}
struct DrillSetAttempt: Codable {
    let stage: Int
    let courseVersion: String
    let questionIds: [String]
    var results: [DrillRoundResult?]
    var index = 0
    var complete: Bool { !results.isEmpty && results.allSatisfy { $0 != nil } }
    var mastered: Bool { complete && results.allSatisfy { $0?.correct == true } }
    init(set: DrillStageSet, version: String) {
        stage=set.number; courseVersion=version; questionIds=set.questions.map(\.id)
        results=Array(repeating:nil,count:set.questions.count)
    }
    func matches(set: DrillStageSet, version: String) -> Bool {
        stage==set.number && courseVersion==version && questionIds==set.questions.map(\.id) &&
        results.count==questionIds.count && results.indices.contains(index)
    }
}

// Daily Training draws its minigame sets from everything the Minigames stairs do not use:
// no Memory run melody (source) and no Rhythm puzzle question that appears in any stage.
struct DailyMinigamePool: Equatable {
    static let unavailable = "오늘의 트레이닝 문제를 준비하지 못했어요."
    var stageMemorySources: Set<String>
    var stageRhythmQuestions: Set<UUID>
    init(course: DrillStageCourse, memory: MemoryCatalog?) {
        let questions = { (game: DrillGame) in course.stages.filter { $0.game == game }.flatMap(\.questions) }
        let sources = Dictionary(memory?.excerpts.map { ($0.id, $0.sourceId) } ?? [], uniquingKeysWith: { a, _ in a })
        // Excerpt ids read "<source>:v1:<first bar>:<bars>", so an excerpt missing from a sample catalog still names its melody.
        stageMemorySources = Set(questions(.memoryRun).compactMap(\.catalogId).map { sources[$0] ?? String($0.split(separator: ":").first ?? "") })
        stageRhythmQuestions = Set(questions(.rhythmPuzzle).compactMap { UUID(uuidString: $0.questionId) })
    }
}
