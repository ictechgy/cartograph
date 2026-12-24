import CartographCore
import Foundation

/// 한계 문구 꼬리에 붙이는 목록의 공통 형식. 정렬·중복 제거한 JSON 배열이고 길이에 상한이 있다.
///
/// 한계는 모든 응답에 실린다. 상한이 없으면 큰 저장소에서 한계가 본문보다 커지고, 줄바꿈 같은 제어 문자를
/// 그대로 실으면 파일 이름 하나가 텍스트 출력의 행을 바꾼다. 줄인 개수는 숨기지 않는다.
enum DiagnosticPathList {
    /// 목록 하나에 싣는 항목 수.
    static let maximumItems = 64
    /// 목록 하나의 JSON 배열 바이트 수.
    static let maximumBytes = 8_192

    /// `; <name>: [...]`. 항목이 없으면 빈 문자열이고, 잘렸으면 `; omitted-<name>: N` 이 뒤따른다.
    static func suffix(_ name: String, _ items: [String]) -> String {
        let unique = Set(items).sorted()
        guard !unique.isEmpty else { return "" }
        return suffix(name, ordered: unique)
    }

    /// 이미 정렬하고 중복을 없앤 항목으로 같은 꼬리를 만든다. 사전순이 아닌 순서(줄 번호 등)를 지킬 때 쓴다.
    static func suffix(_ name: String, ordered items: [String]) -> String {
        guard !items.isEmpty else { return "" }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var displayed: [String] = []
        var bytes = 2 // JSON 배열의 대괄호.
        for item in items {
            guard displayed.count < maximumItems,
                  let data = try? encoder.encode(item),
                  let encoded = String(data: data, encoding: .utf8) else { break }
            let safe = escapedControls(encoded)
            let added = safe.utf8.count + (displayed.isEmpty ? 0 : 1)
            guard bytes + added <= maximumBytes else { break }
            displayed.append(safe)
            bytes += added
        }
        let omitted = items.count - displayed.count
        return "; \(name): [" + displayed.joined(separator: ",") + "]"
            + (omitted == 0 ? "" : "; omitted-\(name): \(omitted)")
    }

    /// JSON 이 이스케이프하지 않는 제어 문자(C1, DEL)까지 `\\uXXXX` 로 적는다.
    static func escapedControls(_ encoded: String) -> String {
        encoded.unicodeScalars.map { scalar in
            CharacterSet.controlCharacters.contains(scalar)
                ? String(scalar).utf16.map { String(format: "\\u%04X", $0) }.joined() : String(scalar)
        }.joined()
    }
}
