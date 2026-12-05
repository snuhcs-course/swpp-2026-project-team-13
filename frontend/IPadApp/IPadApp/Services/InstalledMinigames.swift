import Foundation

enum InstalledMinigames {
    private struct Entry: Decodable { let file: String; let sha256: String; let sizeBytes: Int }
    private struct Index: Decodable { let version: Int; let assets: [String:Entry] }
    private static var indexName: String { Bundle.main.url(forResource:"installed-minigames-v2",withExtension:"json") != nil ? "installed-minigames-v2" : "installed-minigames-v1" }
    static var available: Bool { Bundle.main.url(forResource:indexName,withExtension:"json") != nil }
    static func data(_ logicalName:String) throws -> Data {
        let index: Index = try Bundled.decode(indexName)
        guard index.version == 1, let entry=index.assets[logicalName], entry.file == (entry.file as NSString).lastPathComponent,
              entry.file != ".", entry.file != "..", (1...8_388_608).contains(entry.sizeBytes),
              let url=Bundle.main.url(forResource:entry.file,withExtension:nil) else {
            throw SolfegeError.invalidScore("앱에 포함된 미니게임 자료를 확인해 주세요.")
        }
        let bytes=try Data(contentsOf:url)
        guard bytes.count == entry.sizeBytes, bytes.sha256 == entry.sha256 else {
            throw SolfegeError.invalidScore("미니게임 파일이 손상됐어요. 최신 앱으로 다시 설치해 주세요.")
        }
        return bytes
    }
}
