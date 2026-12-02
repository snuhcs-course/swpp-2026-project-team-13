import Foundation

enum DeploymentConfiguration {
    static let productionAPI = "https://team13.swpp-2026-a.snu.ac.kr/api/v1/"
    static var developmentToolsEnabled: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("--sori-development-tools") ||
            (Bundle.main.object(forInfoDictionaryKey:"DevelopmentToolsEnabled") as? String)?.uppercased() == "YES"
        #else
        return false
        #endif
    }
    static func initialConnection(savedServer: String?, savedDemo: Bool?, development: Bool,
                                  configured: String = productionAPI) -> (server: String, demo: Bool) {
        guard development else { return (productionAPI, false) }
        let base = configured.isEmpty ? productionAPI : configured
        let normalized = base.hasSuffix("/api/v1/") ? base : base.trimmingCharacters(in:CharacterSet(charactersIn:"/"))+"/api/v1/"
        // Development installs may choose a LAN server, but never silently restore
        // the old fake-account demo. Tests can still select their fixture explicitly.
        return (savedServer ?? normalized, false)
    }
}
