import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(OSLog)
import OSLog
#endif

enum NetworkDiagnostics {
    // Never log tokens, query strings, attempt IDs, handwriting or request bodies.
    static func record(_ error: Error, request: URLRequest, trial: Int) {
        guard let error=error as? URLError else { return }
        #if canImport(OSLog)
        let phase = request.url?.path.contains("/answers/") == true ? "answer-upload" :
                    request.url?.path.contains("/submit/") == true ? "answer-submit" : "api-request"
        let underlying=(error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError
        let code=error.code.rawValue, detail=underlying?.code ?? 0
        let host=request.url?.host ?? "unknown"
        Logger(subsystem:"org.snuhcs.team13.ipadapp",category:"connection")
            .error("phase=\(phase,privacy:.public) host=\(host,privacy:.public) url_code=\(code) underlying_code=\(detail) trial=\(trial)")
        #endif
    }
    static func userMessage(_ error: Error) -> String? {
        guard let error=error as? URLError,
              [.secureConnectionFailed,.serverCertificateHasBadDate,.serverCertificateUntrusted,
               .serverCertificateHasUnknownRoot,.serverCertificateNotYetValid,.clientCertificateRejected,
               .clientCertificateRequired].contains(error.code) else { return nil }
        return "서버와 보안 연결을 맺지 못했어요. 네트워크와 기기의 날짜·시간을 확인한 뒤 다시 시도해 주세요. 작성한 답안은 보관돼요."
    }
}
