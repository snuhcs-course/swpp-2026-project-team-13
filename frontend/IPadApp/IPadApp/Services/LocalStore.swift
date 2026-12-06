import Foundation
import PencilKit
import Security

struct SessionRecord: Codable, Identifiable {
    var id: UUID { attempt.id }
    var attempt: Attempt
    var cursor = PlaybackCursor()
    var frozen = false
    var clientAnswerId: UUID?
    var uploadKey: UUID?
    var submitKey: UUID?
    var uploaded: Answer?
    var gradingRetryKey: UUID?
    var grading: Grading?
    var selfAssessment: PracticeAssessment? = nil
    var practiceEdits: [MeasureError]? = nil
    var practiceBaseRevision: Int? = nil
    var selfAssessmentSave: PendingSelfAssessment? = nil
    var hasDrawing = false
    var parserVersion = MusicXMLParser.version
    var creationKey: UUID? = nil
    /// nil for records saved before this field existed: those results count as already seen.
    /// A new rated Exam sets false at submission and true once its completed result is shown.
    var resultViewed: Bool? = nil

    // Sent with the submission; optional so records saved by older builds still load.
    var clientStats: ClientStats? = nil
    var canResumePractice: Bool {
        // The current Practice until its self-assessment is complete. Only an app
        // that was closed while practicing restores it; an explicit exit discards it.
        attempt.studyMode == .practice && (["ready", "in_progress"].contains(attempt.status) ||
            (attempt.status == "submitted" && selfAssessment?.isCompleted != true))
    }
    var awaitsResultView: Bool {
        attempt.studyMode == .exam && attempt.status == "submitted" && grading?.status == "completed" && resultViewed == false
    }
    /// Writing, grading, a failed grade and an unseen completed result are all one unfinished Exam.
    var blocksNewExam: Bool {
        attempt.studyMode == .exam && attempt.examRatingSnapshot != nil &&
            (attempt.status != "submitted" || grading?.status != "completed" || awaitsResultView)
    }
}
struct PendingCreation: Codable {
    var question: Question; var key: UUID
    var mode: StudyMode? = nil
    var levelTestStage: Int? = nil
    var studyMode: StudyMode { mode ?? .exam }
}

private struct PracticeResumeSlot: Codable {
    var attemptId: UUID?
}

final class LocalStore {
    let root: URL
    init(scope: String) throws {
        let app = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        // The folder keeps the app's old name: renaming it would lose saved handwriting and attempts.
        root = app.appendingPathComponent("SORI", isDirectory: true).appendingPathComponent(Data(scope.utf8).sha256, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        var r = root; try r.setResourceValues(values)
    }
    func removeAll() throws { try FileManager.default.removeItem(at: root) }
    func folder(_ id: UUID) throws -> URL {
        let folder = root.appendingPathComponent(id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
    func save(_ record: SessionRecord) throws { try ContractJSON.encoder().encode(record).write(to: folder(record.id).appendingPathComponent("session.json"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
    func load(_ id: UUID) throws -> SessionRecord { try ContractJSON.decoder().decode(SessionRecord.self, from: Data(contentsOf: folder(id).appendingPathComponent("session.json"))) }
    func all() throws -> [SessionRecord] {
        let urls = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        return try urls.filter { UUID(uuidString: $0.lastPathComponent) != nil }.map { try load(UUID(uuidString: $0.lastPathComponent)!) }.sorted { $0.attempt.createdAt > $1.attempt.createdAt }
    }
    func pending() throws -> PendingCreation? {
        let file = root.appendingPathComponent("pending-create.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return try ContractJSON.decoder().decode(PendingCreation.self, from: Data(contentsOf: file))
    }
    func savePending(_ value: PendingCreation?) throws {
        let file = root.appendingPathComponent("pending-create.json")
        if let value { try ContractJSON.encoder().encode(value).write(to: file, options: .atomic) }
        else if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
    }
    func examOffer() throws -> ExamOffer? {
        let file = root.appendingPathComponent("exam-offer.json")
        guard FileManager.default.fileExists(atPath:file.path) else { return nil }
        let offer = try ContractJSON.decoder().decode(ExamOffer.self,from:Data(contentsOf:file))
        try offer.validate(); return offer.activeAttemptId == nil ? offer : nil
    }
    func saveExamOffer(_ offer: ExamOffer?) throws {
        let file = root.appendingPathComponent("exam-offer.json")
        if let offer { try ContractJSON.encoder().encode(offer).write(to:file,options:.atomic) }
        else if FileManager.default.fileExists(atPath:file.path) { try FileManager.default.removeItem(at:file) }
    }
    func practiceResume(records: [SessionRecord]) throws -> UUID? {
        let file = root.appendingPathComponent("practice-resume.json")
        if FileManager.default.fileExists(atPath: file.path) {
            let slot = try ContractJSON.decoder().decode(PracticeResumeSlot.self, from: Data(contentsOf: file))
            guard let id = slot.attemptId else { return nil }
            if records.contains(where: { $0.id == id && $0.canResumePractice }) { return id }
            try savePracticeResume(nil)
            return nil
        }
        // Migrate only the latest Practice. An older unfinished attempt must never
        // reappear after the latest Practice has been completed.
        let latest = records.filter { $0.attempt.studyMode == .practice }.max { $0.attempt.createdAt < $1.attempt.createdAt }
        let id = latest.flatMap { $0.canResumePractice ? $0.id : nil }
        try savePracticeResume(id)
        return id
    }
    func savePracticeResume(_ id: UUID?) throws {
        // Persist an empty slot too: deleting it would run legacy migration again.
        try ContractJSON.encoder().encode(PracticeResumeSlot(attemptId: id)).write(
            to: root.appendingPathComponent("practice-resume.json"),
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    /// Removes an explicitly abandoned Practice: its drawing, exports and session journal.
    func remove(_ id: UUID) throws {
        let folder = root.appendingPathComponent(id.uuidString, isDirectory: true)
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
    }
    /// Abandoned Practice IDs stay hidden from server history until the server records the abandonment.
    func discardedPractice() -> Set<UUID> {
        let file = root.appendingPathComponent("discarded-practice.json")
        guard let data = try? Data(contentsOf: file), let ids = try? ContractJSON.decoder().decode([UUID].self, from: data) else { return [] }
        return Set(ids)
    }
    func addDiscardedPractice(_ id: UUID) throws {
        var ids = discardedPractice(); ids.insert(id)
        // Bounded: only recent abandonments can still appear in a month's history.
        let kept = Array(ids).suffix(500)
        try ContractJSON.encoder().encode(Array(kept)).write(to: root.appendingPathComponent("discarded-practice.json"), options: .atomic)
    }
    /// Explicit Practice exits the server has not confirmed yet (`DELETE attempts/{id}/`).
    func pendingDiscards() -> [UUID] {
        let file = root.appendingPathComponent("pending-discards.json")
        guard let data = try? Data(contentsOf: file), let ids = try? ContractJSON.decoder().decode([UUID].self, from: data) else { return [] }
        return ids
    }
    func addPendingDiscard(_ id: UUID) throws {
        var ids = pendingDiscards(); guard !ids.contains(id) else { return }
        ids.append(id)
        try ContractJSON.encoder().encode(Array(ids.suffix(200))).write(to: root.appendingPathComponent("pending-discards.json"), options: .atomic)
    }
    func removePendingDiscard(_ id: UUID) throws {
        let ids = pendingDiscards().filter { $0 != id }
        try ContractJSON.encoder().encode(ids).write(to: root.appendingPathComponent("pending-discards.json"), options: .atomic)
    }
    func write(_ data: Data, name: String, id: UUID) throws { try data.write(to: folder(id).appendingPathComponent(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
    func read(_ name: String, id: UUID) throws -> Data { try Data(contentsOf: folder(id).appendingPathComponent(name)) }
    func exists(_ name: String, id: UUID) -> Bool { FileManager.default.fileExists(atPath: root.appendingPathComponent(id.uuidString).appendingPathComponent(name).path) }
    func releaseReproducibleAssets(_ id: UUID) throws {
        // Never include drawing.pkdrawing, submission/submitted PNGs or journals.
        for name in ["template.png","main.mxl","scale.mxl","correct-score.png"] {
            let url = root.appendingPathComponent(id.uuidString).appendingPathComponent(name)
            if FileManager.default.fileExists(atPath:url.path) { try FileManager.default.removeItem(at:url) }
        }
    }
}

enum TokenVault {
    static let service = "org.snuhcs.team13.sori.development-token"
    static func account(_ server: String) throws -> String {
        guard let url = URL(string: server), let origin = Origin(url) else { throw SolfegeError.configuration("API 주소를 확인해 주세요.") }
        return origin.key
    }
    static func read(server: String) throws -> String {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: try account(server), kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return "" }
        guard status == errSecSuccess, let data = result as? Data, let value = String(data: data, encoding: .utf8) else { throw SolfegeError.storage("Keychain에서 토큰을 읽을 수 없습니다.") }; return value
    }
    static func save(_ value: String, server: String) throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: try account(server)]
        let attributes: [String: Any] = [kSecValueData as String: Data(value.utf8), kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let result = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if result == errSecItemNotFound {
            guard SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil) == errSecSuccess else { throw SolfegeError.storage("Keychain에 토큰을 저장하지 못했습니다.") }
        } else if result != errSecSuccess { throw SolfegeError.storage("Keychain의 토큰을 갱신하지 못했습니다. (\(result))") }
    }
    static func delete(server: String) throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: try account(server)]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw SolfegeError.storage("Keychain의 토큰을 삭제하지 못했습니다.") }
    }
    // Builds before password login kept a plaintext token copy here.
    static func removeLegacyPlaintextCopies() {
        guard let app = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false) else { return }
        try? FileManager.default.removeItem(at: app.appendingPathComponent("SORI/ConnectionCredentials", isDirectory: true))
    }
}

enum Bundled {
    static func data(_ name: String, ext: String) throws -> Data {
        // Raw PNG extension prevents Xcode pngcrush from changing contract-pinned bytes.
        let raw = ext == "png" ? Bundle.main.url(forResource: name, withExtension: "pngdata") : nil
        guard let url = raw ?? Bundle.main.url(forResource: name, withExtension: ext) else { throw SolfegeError.storage("번들 리소스가 없습니다: \(name).\(ext)") }; return try Data(contentsOf: url)
    }
    static func decode<T: Decodable>(_ name: String) throws -> T { try ContractJSON.decoder().decode(T.self, from: data(name, ext: "json")) }
}
