import Foundation

struct ServiceInformation: Decodable {
    let version: Int
    let policiesReady: Bool
    let operatorName: String
    let supportEmail: String
    let effectiveDate: String
    let privacyUrl: URL
    let termsUrl: URL
    static func load() throws -> Self { try Bundled.decode("service-information") }
}
