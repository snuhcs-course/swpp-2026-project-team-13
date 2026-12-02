import Foundation

struct AIConsentState: Codable, Equatable {
    static let currentVersion = "exam-ai-sharing-v1"
    var version: String
    var accepted: Bool
    var acceptedAt: Date?
    var isCurrent: Bool { version == Self.currentVersion && accepted && acceptedAt != nil }
}
struct ActivityCounts: Codable, Equatable {
    var examCount: Int
    var practiceCount: Int
    var activeDays: Int
}
struct AccountActivityRecord: Codable, Identifiable, Equatable {
    var id: UUID
    var mode: String
    var title: String
    var questionId: UUID
    var status: String
    var completed: Bool
    var activityAt: Date
    var score: Int?
    var gradingStatus: String?
    var ratingDelta: Double?
    var difficultyScore: Double?
    var studyMode: StudyMode { mode == "practice" ? .practice : .exam }
}
struct AccountActivity: Codable, Equatable {
    var month: String
    var timezone: String
    var weekStart: String
    var weekEnd: String
    var weekly: ActivityCounts
    var monthly: ActivityCounts
    var rating: Double?
    var latestRatingDelta: Double?
    var count: Int
    var hasNext: Bool
    var page: Int
    var records: [AccountActivityRecord]
    var serverTime: Date
    func validate(month expected: String) throws {
        guard month == expected, timezone == "Asia/Seoul", page >= 1, count >= records.count,
              records.count <= 50, Set(records.map(\.id)).count == records.count,
              [weekly,monthly].allSatisfy({ $0.examCount >= 0 && $0.practiceCount >= 0 && $0.activeDays >= 0 }),
              rating.map({ $0.isFinite && $0 >= 0 }) ?? true,
              records.allSatisfy({ ["practice","exam"].contains($0.mode) && ($0.score.map { (0...100).contains($0) } ?? true) })
        else { throw SolfegeError.transport("연습 기록 정보를 확인하지 못했어요.") }
    }
}

enum ActivityCalendar {
    static var seoul: Calendar { var c=Calendar(identifier:.gregorian); c.timeZone=TimeZone(identifier:"Asia/Seoul")!; c.firstWeekday=2; return c }
    static func monthKey(_ date: Date) -> String {
        let c=seoul.dateComponents([.year,.month],from:date)
        return String(format:"%04d-%02d",c.year!,c.month!)
    }
}
