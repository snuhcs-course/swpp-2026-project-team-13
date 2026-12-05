import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(OSLog)
import OSLog
#endif

enum NetworkDiagnostics {
    static func containsCertificateError(_ error: Error) -> Bool {
        let certificateCodes: Set<Int> = [-1201,-1202,-1203,-1204,-1205,-1206]
        var next: NSError? = error as NSError
        var visited = Set<ObjectIdentifier>()
        while let current = next, visited.insert(ObjectIdentifier(current)).inserted {
            if current.domain == NSURLErrorDomain && certificateCodes.contains(current.code) { return true }
            // Security.framework certificate failures sometimes arrive as an
            // OSStatus wrapped inside secureConnectionFailed.
            let certificateStatus: Set<Int> = [-9807,-9808,-9812,-9813,-9814,-9815,-9825,-9826,-9827,-9828,-9829,-9831]
            if current.domain == NSOSStatusErrorDomain && certificateStatus.contains(current.code) { return true }
            next = current.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }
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
        if containsCertificateError(error) {
            return "서버의 보안 인증서를 확인하지 못했어요. 기기의 날짜·시간을 확인해 주세요. 작성한 답안은 보관돼요."
        }
        return "서버 연결이 잠시 끊겼어요. 다시 제출해 주세요. 작성한 답안은 보관돼요."
    }
}
