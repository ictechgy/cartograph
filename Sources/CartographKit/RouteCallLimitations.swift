import CartographCore
import CartographSyntax
import Foundation

/// `routes` 문서의 `limitations` 문구를 만든다.
///
/// 호출 측 접두사는 계약의 닫힌 목록에서만 고른다 — 모르는 접두사는 소비자가 공백으로 읽지 않아, 알린 것이
/// 아무 효과도 없게 된다. 판정을 바꾸지 않아야 하는 정보성 문구만 일부러 목록 밖 접두사를 쓴다.
struct RouteCallLimitations {
    /// USR 을 붙일 인덱스의 상태.
    enum IndexState {
        case missing
        /// 스토어는 있지만 이 프로젝트의 선언이 하나도 없다. 다른 빌드의 스토어를 골랐을 때 그렇다.
        case empty
        case loaded

        init(_ snapshot: IndexSnapshot?) {
            guard let snapshot else {
                self = .missing
                return
            }
            self = snapshot.symbols.contains { !$0.isExternal } ? .loaded : .empty
        }
    }

    let facts: [RouteCallFact]
    let counts: RouteCallScanCounts
    let callsByWrapper: [Int: Int]
    let scanner: HTTPRouteCallScanner
    /// 스캐너의 래퍼마다 선언 파일 `wrappers` 배열의 위치. 다른 언어의 선언을 걸러 스캐너의 위치와 다를 수 있다.
    let wrapperPositions: [Int]
    let unreadable: Int
    let index: IndexState
    /// 사실마다 USR 을 붙인 결과.
    let identities: [RouteSymbolMatch.Outcome]
    let projectPath: String

    func messages() -> [String] {
        coverageMessages() + suffixMessages() + libraryMessages() + wrapperMessages() + identityMessages()
    }

    private func coverageMessages() -> [String] {
        var result: [String] = []
        if unreadable > 0 {
            result.append("route-call-coverage: \(unreadable) Swift source(s) could not be read; their HTTP calls are absent")
        }
        if counts.unreadableSinks > 0 {
            result.append("route-call-coverage: \(counts.unreadableSinks) direct request sink(s) build a URL that could not "
                + "be read statically, so they were not emitted" + sites(counts.unreadableSinkSites))
        }
        if counts.unmodelledRouters > 0 {
            result.append("route-call-coverage: \(counts.unmodelledRouters) router type(s) (Moya TargetType or Alamofire "
                + "URLRequestConvertible) have no readable path member or request builder, so their cases were not emitted")
        }
        let unmodelled = counts.unmodelledClientImports
        if !unmodelled.isEmpty {
            result.append("route-call-coverage: \(unmodelled.values.reduce(0, +)) import(s) of HTTP client libraries that "
                + "routes does not model (\(unmodelled.keys.sorted().joined(separator: ", "))); requests made through them are absent")
        }
        if counts.unprovenReceiverCalls > 0 {
            result.append("route-call-coverage: \(counts.unprovenReceiverCalls) call(s) match a declared wrapper function's "
                + "name and labels but their receiver type could not be proven, so they were not emitted"
                + sites(counts.unprovenReceiverSites))
        }
        return result
    }

    private func suffixMessages() -> [String] {
        var result: [String] = []
        if counts.wrapperSuffixUnresolved > 0 {
            result.append("http-wrapper-unresolved: \(counts.wrapperSuffixUnresolved) call(s) had unresolved configured "
                + "suffix segments" + details(counts.wrapperSuffixUnresolvedSites))
        }
        if !counts.undeclaredSuffixSites.isEmpty {
            result.append("http-wrapper-unresolved: \(counts.undeclaredSuffixSites.count) call(s) omit a pathSuffix argument "
                + "that no scanned signature of the wrapper has, so their paths were not finalized; check its label in the "
                + "wrapper declaration" + details(counts.undeclaredSuffixSites))
        }
        if !counts.undeclaredPathArgumentSites.isEmpty {
            result.append("http-wrapper-unresolved: \(counts.undeclaredPathArgumentSites.count) call(s) pass path segment "
                + "arguments that the wrapper declaration does not mention, so their paths were not finalized; declare them "
                + "with pathSuffix" + details(counts.undeclaredPathArgumentSites))
        }
        if !counts.mutatedWrapperSites.isEmpty {
            result.append("http-wrapper-unresolved: \(counts.mutatedWrapperSites.count) constructed wrapper value(s) have a "
                + "path property changed after construction, so their paths were not finalized"
                + details(counts.mutatedWrapperSites, names: "properties"))
        }
        if !counts.unmodelledArgumentSites.isEmpty {
            result.append("http-wrapper-arguments-unmodelled: \(counts.unmodelledArgumentSites.count) call(s) pass String or "
                + "[String] arguments that the wrapper declaration does not mention; the emitted paths assume these "
                + "arguments add no path segment" + details(counts.unmodelledArgumentSites))
        }
        return result
    }

    private func libraryMessages() -> [String] {
        var result: [String] = []
        if counts.urlRewriters > 0 {
            result.append("url-rewrite-interceptors: \(counts.urlRewriters) custom Moya endpoint mapping(s) or Alamofire "
                + "request adapter(s) rewrite request URLs, so the emitted paths may differ from the paths sent")
        }
        if counts.generatedClientImports > 0 {
            result.append("generated-client-unscanned: \(counts.generatedClientImports) Swift source(s) import an OpenAPI "
                + "generated-client runtime; requests made through generated clients are not emitted")
        }
        let ambiguous = facts.count { $0.limitation == HTTPRouteComposer.ambiguousBaseJoin }
        if ambiguous > 0 {
            result.append("ambiguous-base-join: \(ambiguous) route call(s) append a relative path to a base URL that could "
                + "not be resolved statically")
        }
        return result
    }

    private func wrapperMessages() -> [String] {
        var result: [String] = []
        if counts.undeclaredWrapperSinks > 0 {
            result.append("http-wrapper-undeclared: \(counts.undeclaredWrapperSinks) request sink(s) pass a function "
                + "parameter through as the path; declare the enclosing function in http-wrappers to resolve its callers"
                + sites(counts.undeclaredWrapperSites))
        }
        let unresolved = scanner.wrappers.enumerated().filter { index, wrapper in
            !scanner.surface.declares(wrapper) || (callsByWrapper[index] ?? 0) == 0
        }.map { wrapperName($0.element, at: $0.offset) }
        if !unresolved.isEmpty {
            result.append("http-wrapper-unresolved: \(unresolved.count) declared wrapper(s) matched no declaration or no "
                + "call in the scanned sources: \(unresolved.joined(separator: ", "))")
        }
        if !counts.unmatchedConstructorSites.isEmpty {
            result.append("http-wrapper-unresolved: \(counts.unmatchedConstructorSites.count) constructor call(s) of a "
                + "declared owner match no declared path argument, so they were not emitted"
                + details(counts.unmatchedConstructorSites))
        }
        return result
    }

    /// 오버로드마다 선언을 나누면 이름이 모두 `Endpoint.init` 이다. 겹칠 때만 선언 파일의 위치를 붙인다.
    private func wrapperName(_ wrapper: HTTPWrapperDeclaration, at offset: Int) -> String {
        let isRepeated = scanner.wrappers.count { $0.displayName == wrapper.displayName } > 1
        return wrapper.displayName + (isRepeated ? " (wrappers[\(wrapperPositions[offset])])" : "")
    }

    private func identityMessages() -> [String] {
        var result: [String] = []
        let missing = facts.count { $0.symbol?.usr == nil }
        if missing > 0 {
            result.append("missing-route-usrs: \(missing) route-call fact(s) lack indexed identities" + missingReason)
        }
        let modules = identities.compactMap { outcome -> [String]? in
            guard case let .multipleModules(names) = outcome else { return nil }
            return names
        }
        if !modules.isEmpty {
            result.append("route-usrs-multi-module: \(modules.count) route-call fact(s) are inside declarations that several "
                + "modules compile from the same source, so each carries only the first of their USRs"
                + DiagnosticPathList.suffix("modules", modules.flatMap(\.self)))
        }
        return result
    }

    private var missingReason: String {
        switch index {
        case .missing:
            return "; no index store was found, so only qualified names are available"
        case .empty:
            return "; the index store has no declarations of this project, so only qualified names are available; "
                + "build the project or select its store with --index-store"
        case .loaded:
            let reasons = [(RouteSymbolMatch.Outcome.ambiguous, "matched several indexed declarations"),
                           (.notIndexed, "matched no indexed declaration"),
                           (.relabelled, "matched a declaration indexed with other argument labels (rebuild the project)")]
            return reasons.map { outcome, text in
                let count = identities.count { $0 == outcome }
                return count == 0 ? "" : "; \(count) \(text)"
            }.joined()
        }
    }

    // MARK: 자리 목록

    /// 문제가 된 이름들과 자리 목록.
    private func details(_ sites: [RouteCallSite], names: String = "arguments") -> String {
        DiagnosticPathList.suffix(names, sites.flatMap(\.names)) + self.sites(sites)
    }

    /// `; sites: ["Sources/App/Client.swift:42 Client.send(path:)", …]`. 경로·줄 순이다.
    ///
    /// 프로젝트 상대 경로와 선언 이름만 싣는다. 값 흐름 재스캔은 같은 파일을 실제 경로로 적으므로 기준 경로의
    /// 여러 표기를 모두 대조한다. 프로젝트 밖으로 풀리는 자리는 경로 없이 선언 이름만 남긴다.
    private func sites(_ sites: [RouteCallSite]) -> String {
        var resolver = AnalysisLimitationCollector.PathResolver(canonicalize: { $0 }, projectPath: projectPath)
        var seen: Set<String> = []
        let texts = sites.map { site in
            (path: site.location.path.isEmpty ? "" : resolver.relativeDiagnosticPath(site.location.path) ?? "", site: site)
        }.sorted { lhs, rhs in
            if lhs.path != rhs.path { return lhs.path < rhs.path }
            if lhs.site.location.line != rhs.site.location.line { return lhs.site.location.line < rhs.site.location.line }
            return (lhs.site.declaration ?? "") < (rhs.site.declaration ?? "")
        }.compactMap { path, site -> String? in
            let place = path.isEmpty ? nil : "\(path):\(site.location.line)"
            let text = [place, site.declaration].compactMap(\.self).joined(separator: " ")
            return text.isEmpty || !seen.insert(text).inserted ? nil : text
        }
        return DiagnosticPathList.suffix("sites", ordered: texts)
    }
}
