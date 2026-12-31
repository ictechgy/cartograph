import CartographCore
import Foundation

/// 순회 문서를 심볼당 한 줄로 줄인다.
///
/// 코딩 에이전트는 문서 전체보다 "어디를 열어 볼지"가 먼저 필요하다. 사실은 `LanguageTraversalDocument` 에서만
/// 가져오고 새 판정을 더하지 않는다. 줄인 것(생략한 줄, 잘린 순회, 한계)은 개수로 남겨 전부로 읽히지 않게 한다.
struct AgentTraversalRenderer {
    static let defaultLineLimit = 20
    static let previewLength = 72

    let lineLimit: Int
    /// 전체 목록을 다시 받을 때 쓸 `--format` 값. 같은 인자를 받는 형식이어야 안내가 사용 오류로 끝나지 않는다.
    let detailFormat: String
    /// 상대 경로와 줄 번호로 소스 한 줄을 읽는다. 읽을 수 없으면 nil 이고 미리보기만 빠진다.
    let sourceLine: (SourceLocation) -> String?

    func render(_ document: LanguageTraversalDocument) -> String {
        var lines = [header(document)]
        lines += document.reached.prefix(lineLimit).map(row)
        let omitted = document.reached.count - lineLimit
        if omitted > 0 {
            lines.append("  ... +\(omitted) more (re-run with --format \(detailFormat) for full list)")
        }
        let missing = document.roots.filter { $0.symbol == nil }.map(\.id)
        if !missing.isEmpty { lines.append("not-found: " + abbreviated(missing, limit: 5)) }
        if !document.limitations.isEmpty {
            lines.append("unknown: \(document.limitations.count) repo-wide limitation(s) (see --format \(detailFormat))")
        }
        return lines.map { PrintableText.printable($0) }.joined(separator: "\n") + "\n"
    }

    private func header(_ document: LanguageTraversalDocument) -> String {
        let label = document.direction == "dependents" ? "IMPACT" : "REACH"
        let roots = document.roots.map { root in
            guard let symbol = root.symbol else { return "\(root.id) (not-found)" }
            return symbol.qualifiedName + (symbol.location.map { " (\($0.path):\($0.line))" } ?? "")
        }
        let depth = document.reached.map(\.depth).max() ?? 0
        let truncation = document.truncationReasons.map { " | truncated:" + $0.joined(separator: ",") } ?? ""
        return "[\(label)] \(abbreviated(roots, limit: 2)) | reached:\(document.reached.count) | depth:\(depth)"
            + truncation
    }

    private func row(_ reached: LanguageTraversalDocument.Reached) -> String {
        let symbol = reached.symbol
        let site = symbol.location.map { "\($0.path):\($0.line)" } ?? symbol.usr
        let preview = symbol.location.flatMap(sourceLine).map(Self.preview) ?? ""
        return "  d\(reached.depth) \(site) \(symbol.qualifiedName) [\(reached.evidence)]"
            + (preview.isEmpty ? "" : " | \(preview)")
    }

    private func abbreviated(_ values: [String], limit: Int) -> String {
        values.prefix(limit).joined(separator: ", ") + (values.count > limit ? " +\(values.count - limit)" : "")
    }

    /// 탭은 출력 단계에서 지워져 단어가 붙으므로 먼저 공백으로 바꾼다.
    private static func preview(_ line: String) -> String {
        let text = PrintableText.printable(line.replacingOccurrences(of: "\t", with: " "))
        return String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(previewLength))
    }
}

extension CartographService {
    /// `impact --format agent` 명령. `language-traversal` 과 같은 순회를 심볼당 한 줄로 낸다.
    ///
    /// - Parameters:
    ///   - lineLimit: 보여 줄 도달 심볼 줄 수. 순회는 자르지 않으므로 `reached:` 는 전체 개수다.
    ///   - detailFormat: 생략한 내용을 다시 받을 `--format` 값.
    public func agentTraversal(
        symbols: [String], direction: String = "dependents", maxDepth: Int? = nil,
        lineLimit: Int = Self.agentTraversalLineLimit, detailFormat: String = "json"
    ) throws -> CommandOutcome {
        let document = try languageTraversalDocument(
            symbols: symbols, direction: try traversalDirection(direction), maxDepth: maxDepth)
        let renderer = AgentTraversalRenderer(
            lineLimit: lineLimit, detailFormat: detailFormat, sourceLine: sourceLineReader(project: document.project))
        return Self.traversalOutcome(document, output: renderer.render(document))
    }

    /// `--format agent` 가 기본으로 보여 주는 줄 수.
    public static let agentTraversalLineLimit = AgentTraversalRenderer.defaultLineLimit

    /// 미리보기는 편의이므로 읽지 못한 파일은 조용히 빠진다. 사라진 소스 자체는 `limitations` 가 센다.
    private func sourceLineReader(project: String) -> (SourceLocation) -> String? {
        let fileSystem = environment.fileSystem
        return { location in
            guard let data = try? fileSystem.readData(at: project + "/" + location.path) else { return nil }
            let lines = data.split(separator: UInt8(ascii: "\n"), maxSplits: location.line,
                omittingEmptySubsequences: false)
            guard lines.indices.contains(location.line - 1) else { return nil }
            return String(decoding: lines[location.line - 1], as: UTF8.self)
        }
    }
}
