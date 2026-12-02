import Foundation

struct SupportMessageDraft: Encodable, Equatable {
    var title: String
    var body: String
    func validated() throws -> Self {
        let value = Self(title:title.trimmingCharacters(in:.whitespacesAndNewlines),
                         body:body.trimmingCharacters(in:.whitespacesAndNewlines))
        guard (1...120).contains(value.title.unicodeScalars.count),
              (1...4000).contains(value.body.unicodeScalars.count),
              !value.title.contains(where: { $0 == "\n" || $0 == "\r" || $0 == "\0" }),
              !value.body.contains("\0") else {
            throw SolfegeError.configuration("제목은 120자, 내용은 4,000자 이내로 입력해 주세요.")
        }
        return value
    }
}

struct SupportMessageReceipt: Decodable, Equatable {
    var id: UUID
    var createdAt: Date
}
