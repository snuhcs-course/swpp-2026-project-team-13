import Foundation

struct QuestionFilter: Equatable {
    enum KeySelection: Equatable {
        case all
        case maximumAccidentals(Int)
        case individual(Set<KeySignature>)

        var label: String {
            switch self {
            case .all: return "전체"
            case .maximumAccidentals(0): return "조표 없음"
            case .maximumAccidentals(let count): return "조표 \(count)개까지"
            case .individual(let keys): return keys.count == 1 ? keys.first!.label : "\(keys.count)개 조성"
            }
        }
        func includes(_ key: KeySignature) -> Bool {
            switch self {
            case .all: return true
            case .maximumAccidentals(let count):
                // An unspecified key is not the same thing as C major / A minor.
                return ["major", "minor"].contains(key.mode) && abs(key.fifths) <= count
            case .individual(let keys): return keys.contains(key)
            }
        }
    }
    enum SortOrder: String, CaseIterable, Identifiable {
        case ascending, descending, questionNumber
        var id: String { rawValue }
        var label: String {
            switch self {
            case .ascending: return "난이도 낮은순"
            case .descending: return "난이도 높은순"
            case .questionNumber: return "문제번호순"
            }
        }
    }
    struct KeyGroup: Identifiable {
        let fifths: Int
        let keys: [KeySignature]
        var id: Int { fifths }
        var label: String { fifths == 0 ? "조표 없음" : "\(fifths > 0 ? "♯" : "♭") \(abs(fifths))개" }
    }

    var keySelection: KeySelection = .all
    var meter: TimeSignature?
    var showCompleted = false
    var sortOrder: SortOrder = .ascending
    // Compatibility for the previous single-key picker and its callers.
    var key: KeySignature? {
        get { if case .individual(let keys) = keySelection, keys.count == 1 { return keys.first }; return nil }
        set { keySelection = newValue.map { .individual([$0]) } ?? .all }
    }
    init(key: KeySignature? = nil, meter: TimeSignature? = nil, sortOrder: SortOrder = .ascending) {
        keySelection = key.map { .individual([$0]) } ?? .all
        self.meter = meter
        self.sortOrder = sortOrder
    }
    /// General Practice opens easiest first; the classical collection opens in question-number order.
    static var practiceDefault: QuestionFilter { QuestionFilter(sortOrder: .ascending) }
    static var classicalDefault: QuestionFilter { QuestionFilter(sortOrder: .questionNumber) }
    /// "필터 초기화" clears the narrowing filters but keeps the list's own sort order.
    mutating func resetNarrowing() { keySelection = .all; meter = nil }
    /// Question-number order: named/imported exercises first, then the numbered bank by its number.
    static func numberOrder(_ lhs: QuestionSummary, _ rhs: QuestionSummary) -> ComparisonResult {
        let aBank = lhs.collection == "practice_bank", bBank = rhs.collection == "practice_bank"
        if aBank != bBank { return aBank ? .orderedDescending : .orderedAscending }
        return lhs.title.compare(rhs.title, options: [.numeric, .caseInsensitive])
    }
    var isActive: Bool { keySelection != .all || meter != nil }

    func apply(to questions: [QuestionSummary], completedQuestionIDs: Set<UUID> = []) -> [QuestionSummary] {
        questions.enumerated().filter { _, q in
            keySelection.includes(q.keySignature) && (meter == nil || q.timeSignature == meter) &&
                (showCompleted || (q.practiceCompleted != true && !completedQuestionIDs.contains(q.id)))
        }.sorted { lhs, rhs in
            if sortOrder == .questionNumber {
                // Imported/original named exercises come before the numbered bank.
                // collection is supplied by the server; a title is not proof of AI origin.
                // Titles contain the published question number. Numeric comparison
                // keeps 2 before 10, including older titles without zero padding.
                let order = Self.numberOrder(lhs.element, rhs.element)
                return order == .orderedSame ? lhs.offset < rhs.offset : order == .orderedAscending
            }
            let a = lhs.element.difficultyScore.flatMap { $0.isFinite ? $0 : nil }
            let b = rhs.element.difficultyScore.flatMap { $0.isFinite ? $0 : nil }
            // Unknown scores stay last in both directions; ties keep catalog order.
            if let a, let b, a != b { return sortOrder == .ascending ? a < b : a > b }
            if a == nil, b != nil { return false }
            if a != nil, b == nil { return true }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }
    // Options come from the questions on hand, so a choice never promises a key or meter the level lacks.
    static func keyOptions(in questions: [QuestionSummary]) -> [KeySignature] {
        let modes = ["major","minor","unspecified"]
        return Set(questions.map(\.keySignature)).sorted {
            let a = modes.firstIndex(of:$0.mode) ?? modes.count, b = modes.firstIndex(of:$1.mode) ?? modes.count
            return a == b ? $0.fifths < $1.fifths : a < b
        }
    }
    static func meterOptions(in questions: [QuestionSummary]) -> [TimeSignature] {
        // A fixed menu order, independent of this level's question counts.
        let common = [(4,4),(3,4),(6,8),(2,4),(2,2),(3,8),(9,8),(12,8)]
            .map { TimeSignature(numerator:$0.0,denominator:$0.1) }
        let priority = Dictionary(uniqueKeysWithValues:common.enumerated().map { ($0.element,$0.offset) })
        return Set(questions.map(\.timeSignature)).sorted {
            let a = priority[$0] ?? common.count, b = priority[$1] ?? common.count
            if a != b { return a < b }
            return $0.denominator == $1.denominator ? $0.numerator < $1.numerator : $0.denominator < $1.denominator
        }
    }
    static func keyGroups(in questions: [QuestionSummary]) -> [KeyGroup] {
        let keys: [KeySignature] = keyOptions(in: questions)
        let distinct: Set<Int> = Set(keys.map { $0.fifths })
        let ordered: [Int] = distinct.sorted { (lhs: Int, rhs: Int) -> Bool in
            if abs(lhs) == abs(rhs) { return lhs > rhs }
            return abs(lhs) < abs(rhs)
        }
        var groups: [KeyGroup] = []
        for fifths in ordered {
            let matching: [KeySignature] = keys.filter { $0.fifths == fifths }
            groups.append(KeyGroup(fifths: fifths, keys: matching))
        }
        return groups
    }
}
