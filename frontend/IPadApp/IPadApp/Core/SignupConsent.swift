import Foundation

/// One versioned service consent the server publishes (`GET auth/consent-requirements/`).
/// AI answer sharing is a separate permission (`me/ai-consent/`) and never appears here.
struct ConsentRequirement: Codable, Equatable, Identifiable {
    var kind: String
    var version: String
    var title: String
    var required: Bool
    var documentUrl: URL?
    var description: String?
    var id: String { kind }
    static let telemetryKind = "telemetry"
}

struct ConsentRequirements: Codable, Equatable {
    var items: [ConsentRequirement]
    /// Terms and privacy are required, telemetry is optional, and every item names a version.
    func validate() throws {
        let kinds = items.map(\.kind)
        guard Set(kinds).count == kinds.count, !items.isEmpty,
              items.allSatisfy({ !$0.version.isEmpty && !$0.title.isEmpty && ($0.documentUrl == nil || $0.documentUrl?.scheme == "https") }),
              ["terms","privacy"].allSatisfy({ kind in items.contains { $0.kind == kind && $0.required } }),
              items.first(where: { $0.kind == ConsentRequirement.telemetryKind })?.required != true else {
            throw SolfegeError.transport("동의 항목을 확인하지 못했어요. 잠시 후 다시 시도해 주세요.")
        }
    }
}

/// The account's current choices (`GET/PUT me/consents/`).
struct AccountConsents: Codable, Equatable {
    struct Item: Codable, Equatable {
        var kind: String; var version: String; var title: String; var required: Bool
        var documentUrl: URL?; var description: String?
        var accepted: Bool; var updatedAt: Date?
        var requirement: ConsentRequirement {
            ConsentRequirement(kind: kind, version: version, title: title, required: required, documentUrl: documentUrl, description: description)
        }
    }
    var items: [Item]
    var needsRequiredConsent: Bool
    var telemetryEnabled: Bool
    var telemetry: Item? { items.first { $0.kind == ConsentRequirement.telemetryKind } }
}

/// `{"version": ..., "accepted": ...}` for one kind, exactly as signup and `PUT me/consents/` take it.
struct ConsentChoice: Codable, Equatable {
    var version: String
    var accepted: Bool
}

/// The signup checklist: the age confirmation (sent as `age_over_14`) plus the server's items.
/// Nothing starts checked, and an optional item never blocks signup.
struct SignupConsentState: Equatable {
    static let ageKind = "age"
    private(set) var requirements: [ConsentRequirement]
    private(set) var accepted: Set<String> = []

    init(requirements: [ConsentRequirement] = []) { self.requirements = requirements }

    /// Age first, then the server's order.
    var rows: [ConsentRequirement] {
        [ConsentRequirement(kind: Self.ageKind, version: "", title: "만 14세 이상입니다", required: true, documentUrl: nil, description: nil)] + requirements
    }
    var loaded: Bool { !requirements.isEmpty }
    func isAccepted(_ kind: String) -> Bool { accepted.contains(kind) }
    mutating func toggle(_ kind: String) {
        if accepted.contains(kind) { accepted.remove(kind) } else { accepted.insert(kind) }
    }
    var allAccepted: Bool { loaded && rows.allSatisfy { accepted.contains($0.kind) } }
    /// "전체 동의" checks every item, optional ones included; unchecking clears them all.
    mutating func setAll(_ value: Bool) { accepted = value ? Set(rows.map(\.kind)) : [] }
    var missingRequired: [ConsentRequirement] { rows.filter { $0.required && !accepted.contains($0.kind) } }
    var requiredAccepted: Bool { loaded && missingRequired.isEmpty }
    var ageConfirmed: Bool { accepted.contains(Self.ageKind) }
    /// Every published item with its version, declined optional ones as `false`.
    var choices: [String: ConsentChoice] {
        Dictionary(uniqueKeysWithValues: requirements.map { ($0.kind, ConsentChoice(version: $0.version, accepted: accepted.contains($0.kind))) })
    }
    /// New versions from the server clear the checks; the person reads them again.
    mutating func replace(_ items: [ConsentRequirement]) {
        if items != requirements { requirements = items; accepted = accepted.intersection([Self.ageKind]) }
    }
}
