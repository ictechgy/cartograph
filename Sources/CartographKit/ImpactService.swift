import CartographAnalysis
import CartographCore
import Foundation

extension CartographService {
    /// 인덱스 문맥을 재사용하면서 수정 대상의 전이 소비자를 찾는다. 보고 범위와 베이스라인은 영향을 숨기지 않는다.
    public func impactDocument(
        symbols: [String] = [], files: [String] = [], maxDepth: Int? = nil, limit: Int = 200,
        runtimeContracts: RuntimeContractsDocument? = nil, recordedLimitations: [String]? = nil,
        selectionLimitations: [String] = [], in existingContext: AnalysisContext? = nil
    ) throws -> ImpactDocument {
        try makeImpactDocument(symbols: symbols, files: files, maxDepth: maxDepth, limit: limit,
            runtimeContracts: runtimeContracts, recordedLimitations: recordedLimitations,
            selectionLimitations: selectionLimitations, runtimeTrace: nil, in: existingContext).document
    }

    /// 실행 근거는 공개 파일 검증 경로에서 같은 문맥에 묶은 값만 넘긴다.
    ///
    /// 스냅샷 비교는 선택이 각 그래프에서 실제로 어떤 정점으로 풀렸는지도 필요로 한다.
    /// 범위를 다시 계산하면 두 번째 `ImpactSelection` 이 첫 번째와 어긋날 수 있으므로,
    /// 분석에 쓴 것을 그대로 돌려준다.
    func makeImpactDocument(
        symbols: [String] = [],
        files: [String] = [],
        maxDepth: Int? = nil,
        limit: Int = 200,
        runtimeContracts: RuntimeContractsDocument? = nil,
        recordedLimitations: [String]? = nil,
        recordedRevision: String? = nil,
        recordedFingerprint: String? = nil,
        selectionLimitations: [String] = [],
        runtimeTrace: RuntimeTraceReport? = nil,
        in existingContext: AnalysisContext? = nil,
        receiverFallback: ImpactReceiverPrecision? = nil
    ) throws -> (document: ImpactDocument, scope: Set<NodeID>) {
        guard (1...10_000).contains(limit), maxDepth.map({ (1...128).contains($0) }) ?? true else {
            throw CartographError.invalidConfiguration(
                path: projectPath, reason: "Impact limits require 1...10000 results and an optional depth of 1...128."
            )
        }
        let context = try existingContext ?? loadContext()
        let graph = context.buildGraph(level: .symbol).graph
        let automatic = context.runtimeDiscovery()
        let lifecycle = context.impactLifecycle()
        let automaticDependencies = Self.automaticImpactDependencies(automatic) + lifecycle.dependencies
        let observedDependencies = runtimeTrace?.evidenceCurrent == true
            ? (runtimeTrace?.connections ?? []).map { connection in
                ImpactDependency(source: connection.source, target: connection.target,
                    contract: "trace:\(connection.source.rawValue):\(connection.target.rawValue):\(connection.kind.rawValue)",
                    origin: .observed, kind: connection.kind)
            } : []
        let runtime = try ImpactRuntimeInputs(contracts: runtimeContracts, graph: graph, projectPath: projectPath)
        let artifactTargets = ImpactSelection.artifactTargets(in: automatic,
            resourcePaths: context.runtimeFiles?.map(\.path) ?? [])
        let selection = ImpactSelection(symbols: symbols, files: files, projectPath: projectPath,
            graph: graph, extraIssues: runtime.issues, artifactTargets: artifactTargets,
            makeQueryIndex: { _ in context.impactQueryIndex() },
            makeRawFileIndex: { _ in context.impactRawNodesByFile() })
        let receiver = impactReceiverEvidence(context: context, historical: recordedLimitations != nil || receiverFallback != nil,
            changing: selection.nodes, graph: graph)
        let analyzed = ImpactAnalyzer().analyze(changing: selection.nodes, in: graph, maxDepth: maxDepth,
            additionalDependencies: runtime.dependencies + automaticDependencies + observedDependencies,
            receiverEvidence: receiver.evidence)
        let report = ImpactReport(changed: analyzed.changed, affected: analyzed.affected,
            truncatedByDepth: analyzed.truncatedByDepth, receiverPrecision: receiverFallback ?? analyzed.receiverPrecision)
        let reasons = context.impactReviewReasons()
        let summaries = try ImpactSummaries(report: report, selection: selection, graph: graph,
            reasons: reasons, context: context, limit: limit, runtime: runtime, projectPath: projectPath,
            confirmedTestRoots: context.impactTestIdentity().confirmed)
        let output = ImpactOutput(report: report, selection: selection, summaries: summaries, limit: limit)
        var limitations = (recordedLimitations ?? analysisLimitations(context: context, symbolGraph: graph))
            + selectionLimitations + receiver.limitations + Self.receiverLimitations(report)
        let reviewed = Set(report.changed + report.affected.map(\.node))
        limitations += context.impactTestIdentity().limitations(for: report)
        let relevantAutomatic = automatic.map { value in
            RuntimeDiscoveryReport(findings: value.findings.filter { finding in
                finding.source.map { reviewed.contains($0) } == true
                    || !reviewed.isDisjoint(with: finding.targets + finding.candidates)
                    || selection.containsFile(finding.boundary.location.path)
            }, limitations: value.limitations)
        }
        let automaticDocument = relevantAutomatic.map {
            RuntimeDiscoveryDocument(report: $0, files: context.runtimeFiles, graph: graph, limitations: [], limit: limit)
        }
        let observedDocument = runtimeTrace.map { RuntimeTraceReportDocument(report: $0, graph: graph, limit: limit) }
        limitations += Self.automaticRuntimeLimitations(automatic)
        limitations += runtimeTrace?.limitations ?? []
        var truncatedSections = output.truncatedSections
        if report.receiverPrecision?.limited(to: limit).truncated == true { truncatedSections.append("receiverPrecision") }
        if automaticDocument?.truncated == true { truncatedSections.append("automaticRuntime") }
        if observedDocument?.truncated == true { truncatedSections.append("observedRuntime") }
        if report.affected.contains(where: { $0.runtimeEvidence.count > limit }) {
            truncatedSections.append("runtimeEvidence")
        }
        if !selection.issues.isEmpty {
            limitations.append("unresolved-impact-inputs: \(selection.issues.count) input(s) could not be resolved; "
                + "deleted, renamed, excluded or unbuilt declarations require the pre-change index or explicit review")
        }
        if let precision = report.receiverPrecision, precision.excludedTransitions > 0,
           let failure = impactReceiverFinalFailure(receiver.files) {
            return try makeImpactDocument(symbols: symbols, files: files, maxDepth: maxDepth, limit: limit,
                runtimeContracts: runtimeContracts, recordedLimitations: recordedLimitations,
                recordedRevision: recordedRevision, recordedFingerprint: recordedFingerprint,
                selectionLimitations: selectionLimitations + receiver.limitations + [failure],
                runtimeTrace: runtimeTrace, in: context,
                receiverFallback: precision.fallingBack(reason: "receiver-source-final-verification"))
        }
        return (
            ImpactDocument(
                status: selection.status,
                requestedSymbols: Array(symbols.prefix(limit)),
                requestedFiles: Array(selection.files.prefix(limit)),
                selected: selection.selected.sorted().prefix(limit).compactMap { graph.node($0) }.map(Self.describe),
                changeScope: output.changeScope.compactMap { graph.node($0) }.map(Self.describe),
                affected: report.affected.prefix(limit).compactMap { Self.describeImpact($0, in: graph, limit: limit) },
                summary: summaries.summary,
                tests: Array(summaries.tests.prefix(limit)),
                entryPoints: Array(summaries.entryPoints.prefix(limit)),
                runtimeReview: Array(summaries.runtimeReview.prefix(limit)),
                runtimeDependencies: Array(summaries.runtimeDependencies.prefix(limit)),
                selectionIssues: output.issues,
                limitations: limitations,
                truncated: .init(depth: report.truncatedByDepth, sections: truncatedSections),
                automaticRuntime: automaticDocument, observedRuntime: observedDocument,
                input: .init(historical: recordedLimitations != nil, revision: recordedRevision,
                    fingerprint: recordedFingerprint, limitations: limitations, files: !files.isEmpty,
                    maxDepth: maxDepth, limit: limit), receiverPrecision: report.receiverPrecision?.limited(to: limit)
            ),
            selection.nodes
        )
    }

    /// 명령과 세션 모두 같은 문서를 사용한다. 미확인 입력은 부분 결과를 출력한 뒤 사용 오류로 알린다.
    public func impact(
        symbols: [String] = [], files: [String] = [], maxDepth: Int? = nil,
        limit: Int = 200, format: String = "text", fileSelectionIsDerived: Bool = false,
        runtimeContractsPath: String? = nil, selectionLimitations: [String] = [],
        runtimeTracePath: String? = nil, runtimeExecutablePath: String? = nil,
        coreDataBuildEvidencePath: String? = nil
    ) throws -> CommandOutcome {
        guard format == "text" || format == "json" else {
            throw CartographError.invalidConfiguration(path: projectPath, reason: "Impact format must be text or json.")
        }
        let runtime = try runtimeContractsPath.map {
            try RuntimeEvidenceStore(fileSystem: environment.fileSystem).contracts(at: $0)
        }
        guard (runtimeTracePath == nil) == (runtimeExecutablePath == nil) else {
            throw CartographError.invalidConfiguration(path: projectPath,
                reason: "Runtime trace impact requires both the trace and executable paths.")
        }
        guard runtimeTracePath == nil || coreDataBuildEvidencePath == nil else {
            throw CartographError.invalidConfiguration(
                path: projectPath,
                reason: "Runtime trace and Core Data build evidence cannot be combined."
            )
        }
        let context: AnalysisContext
        if let coreDataBuildEvidencePath {
            context = try coreDataRuntimeContext(evidencePath: coreDataBuildEvidencePath)
        } else {
            context = try runtimeTracePath == nil ? loadContext() : loadRuntimeEvidenceContext()
        }
        let trace = try runtimeTracePath.map {
            try runtimeTraceReport(tracePath: $0, executablePath: runtimeExecutablePath!, in: context)
        }
        let document = try makeImpactDocument(symbols: symbols, files: files, maxDepth: maxDepth,
            limit: limit, runtimeContracts: runtime, selectionLimitations: selectionLimitations,
            runtimeTrace: trace, in: context).document
        let incomplete = !document.selectionIssues.isEmpty
        let unresolvedEvidence = document.selectionIssues.contains { $0.kind == "runtimeContract" }
        let explanation = "Some impact inputs could not be resolved. Review selectionIssues and rebuild "
            + "the relevant targets, or inspect the pre-change index for deleted or renamed declarations."
        return CommandOutcome(
            output: format == "json" ? try Self.encodeSortedJSON(document) : document.renderText(),
            subjectNotFound: incomplete && !fileSelectionIsDerived && !unresolvedEvidence,
            notFoundMessage: explanation,
            incompleteAnalysis: trace?.evidenceCurrent == false ? "Runtime trace evidence is incomplete or stale."
                : (incomplete && (fileSelectionIsDerived || unresolvedEvidence) ? explanation : nil)
        )
    }

    private static func describeImpact(
        _ visit: ImpactVisit, in graph: CodeGraph, limit: Int
    ) -> ImpactDocument.Affected? {
        guard let node = graph.node(visit.node) else { return nil }
        let contracts = Array(visit.runtimeContracts.prefix(limit))
        let omitted = visit.runtimeContracts.count - contracts.count
        return .init(
            symbol: describe(node), depth: visit.depth, via: visit.via.rawValue,
            relationship: visit.relationship.rawValue, edges: visit.edges.map(\.rawValue),
            dispatchContract: visit.dispatchContract.flatMap { graph.node($0) }.map(describe),
            runtimeContracts: contracts.isEmpty ? nil : contracts,
            runtimeContractsCount: omitted > 0 ? visit.runtimeContracts.count : nil,
            runtimeContractsOmitted: omitted > 0 ? omitted : nil,
            runtimeEvidence: visit.runtimeEvidence.isEmpty ? nil : Array(visit.runtimeEvidence.prefix(limit)),
            runtimeEvidenceOmitted: visit.runtimeEvidence.count > limit ? visit.runtimeEvidence.count - limit : nil
        )
    }
}

/// 생산자의 호출자 생략 수에 표시하지 못한 호출 수를 더하다 Int 범위를 넘었을 때의 오류.
///
/// 넘친 수를 Int.max 로 포화해 적으면 정확한 수처럼 읽힌다. `impact` 와 `dead --explain` 은 같은 근거
/// 파일에 같은 답을 하도록 이 하나의 오류로 거부한다. `CartographService` 의 정적 함수로 두면
/// `ImpactSummaries` 가 서비스를 거꾸로 불러 타입 순환이 생기므로 따로 둔다.
enum CallerOmissionOverflow {
    /// 영향 경로가 써 온 위치(`projectPath`)와 문장 그대로다. 두 명령의 오류 출력이 바이트까지 같다.
    static func error(projectPath: String) -> CartographError {
        .invalidConfiguration(
            path: projectPath, reason: "Runtime evidence caller omission count exceeds the supported range."
        )
    }
}

/// 파일은 입력 시드만 고른다. 그 파일 밖의 소비자는 전체 심볼 그래프에서 계속 따라간다.
struct ImpactSelection {
    let requestedSymbolCount: Int
    let selected: Set<NodeID>
    let nodes: Set<NodeID>
    let files: [String]
    let containsFile: (String) -> Bool
    let issues: [ImpactDocument.SelectionIssue]
    let status: String

    static func artifactTargets(
        in report: RuntimeDiscoveryReport?, resourcePaths: [String]
    ) -> [String: Set<NodeID>] {
        let connections = (report?.connections ?? []).filter { $0.source == nil }
        var targets = Dictionary(grouping: connections,
            by: { ReportScope.normalized($0.location.path) }).mapValues { Set($0.map(\.target)) }
        let inputs = Set(resourcePaths.map(ReportScope.normalized))
        for connection in connections where connection.kind == .coreDataEntityClass {
            let container = RuntimeResourcePath.coreDataModelContainer(connection.location.path)
            let marker = ReportScope.normalized(container + "/.xccurrentversion")
            if inputs.contains(marker), RuntimeResourcePath.isCoreDataVersionSelection(marker) {
                targets[marker, default: []].insert(connection.target)
            }
        }
        return targets
    }

    init(symbols: [String], files: [String], projectPath: String, graph: CodeGraph,
         extraIssues: [ImpactDocument.SelectionIssue] = [], artifactTargets: [String: Set<NodeID>] = [:],
         makeQueryIndex: (CodeGraph) -> GraphQueryIndex = { GraphQueryIndex(graph: $0) },
         makeRawFileIndex: (CodeGraph) -> [String: [NodeID]] = { ImpactSelection.rawNodesByFile(in: $0) }) {
        var nodes: Set<NodeID> = []
        var issues = extraIssues
        // 파일·리소스 입력은 이름을 풀지 않는다. 전체 이름 색인은 실제 심볼 요청에만 만든다.
        if !symbols.isEmpty {
            let lookup = makeQueryIndex(graph)
            // 같은 이름을 여러 번 넘겨도 notFound 추천은 한 번만 계산한다.
            var suggestions: [String: [GraphNode]] = [:]
            for subject in symbols {
                switch lookup.resolve(subject) {
                case let .found(node): nodes.insert(node.id)
                case let .ambiguous(candidates):
                    if let type = Self.sharedExtendedType(candidates, graph: graph) {
                        nodes.insert(type.id)
                    } else {
                        issues.append(.init(requested: subject, kind: "symbol", status: "ambiguous",
                            candidates: SymbolQueryDocument.presenting(candidates, in: graph)))
                    }
                case .notFound:
                    let candidates = SymbolQueryDocument.presenting(
                        lookup.similarCandidates(to: subject, memo: &suggestions), in: graph
                    )
                    issues.append(.init(requested: subject, kind: "symbol", status: "notFound",
                        candidates: candidates.isEmpty ? nil : candidates))
                }
            }
        }
        // 삭제 파일도 현재 루트의 논리/물리 표기를 같은 식별자로 맞춘다. 잎 파일의 존재에 기대지 않는다.
        let physicalRoot = files.isEmpty ? projectPath
            : ((try? LocalFileSystem().realPath(at: projectPath)) ?? projectPath)
        let rootAliases = files.isEmpty ? []
            : Set([projectPath, ReportScope.normalized(projectPath)]).sorted { $0.count > $1.count }
        func normalizedSelectionPath(_ path: String) -> String {
            let normalized = ReportScope.normalized(path)
            for root in rootAliases {
                if normalized == root { return physicalRoot }
                let prefix = root == "/" ? "/" : root + "/"
                if normalized.hasPrefix(prefix) {
                    let suffix = String(normalized.dropFirst(prefix.count))
                    return (physicalRoot == "/" ? "/" : physicalRoot + "/") + suffix
                }
            }
            return normalized
        }
        let normalizedFiles = Set(files.map { file in
            normalizedSelectionPath(file.hasPrefix("/") ? file : (projectPath as NSString).appendingPathComponent(file))
        })
        let nodesByFile = normalizedFiles.isEmpty ? [:]
            : Self.nodesBySelectedFile(makeRawFileIndex(graph), selecting: normalizedFiles,
                normalizePath: normalizedSelectionPath)
        let normalizedArtifacts = files.isEmpty ? [:]
            : Dictionary(artifactTargets.map { (normalizedSelectionPath($0.key), $0.value) },
                uniquingKeysWith: { $0.union($1) })
        for file in normalizedFiles.sorted() {
            let matches = (nodesByFile[file] ?? []) + Array(normalizedArtifacts[file] ?? [])
            guard !matches.isEmpty else {
                issues.append(.init(requested: file, kind: "file", status: "unindexed", candidates: nil))
                continue
            }
            nodes.formUnion(matches)
        }
        self.selected = nodes
        requestedSymbolCount = symbols.count
        self.nodes = ImpactSelectionExpansion.expandingContainers(nodes, graph: graph)
        self.files = normalizedFiles.sorted()
        containsFile = { normalizedFiles.contains(normalizedSelectionPath($0)) }
        self.issues = issues
        status = !issues.isEmpty ? "incomplete" : (symbols.isEmpty && files.isEmpty ? "noChanges" : "found")
    }

    /// 이름 조회와 별개로 준비하여 파일 전용 요청의 전체 정점 분류를 재사용한다.
    static func rawNodesByFile(in graph: CodeGraph) -> [String: [NodeID]] {
        var rawPaths: [String: [NodeID]] = [:]
        for node in graph.sortedNodes {
            if let path = node.location?.path { rawPaths[path, default: []].append(node.id) }
        }
        return rawPaths
    }

    /// 링크 대상은 요청마다 다시 해석하되, 선택하지 않은 파일의 정점 배열은 복사하지 않는다.
    static func nodesBySelectedFile(
        _ rawPaths: [String: [NodeID]], selecting files: Set<String>,
        normalizePath: (String) -> String = ReportScope.normalized
    ) -> [String: [NodeID]] {
        var selected: [String: [NodeID]] = [:]
        for (path, ids) in rawPaths {
            let normalized = normalizePath(path)
            guard files.contains(normalized) else { continue }
            selected[normalized, default: []] += ids
        }
        return selected
    }

    /// 타입과 그 타입의 익스텐션만 동명이면 의미상 같은 타입 선택이다. 다른 선언이 섞이면 추측하지 않는다.
    static func sharedExtendedType(_ candidates: [GraphNode], graph: CodeGraph) -> GraphNode? {
        let types = candidates.filter { $0.kind.isTypeDeclaration }
        guard types.count == 1, let type = types.first else { return nil }
        let others = candidates.filter { $0.id != type.id }
        guard others.allSatisfy({ node in
            node.kind == .extensionDeclaration
                && Set(graph.outgoingEdges(from: node.id).filter { $0.kind == .extends }.map(\.target)) == [type.id]
        }) else { return nil }
        return type
    }

}

/// 집계는 표시 한도 적용 전에 만든다. 출력에서 생략된 테스트가 없다고 오해하게 해서는 안 된다.
private struct ImpactSummaries {
    let summary: ImpactDocument.Summary
    let tests: [SymbolQuery.Subject]
    let entryPoints: [SymbolQuery.Subject]
    let runtimeReview: [ImpactDocument.RuntimeReview]
    let runtimeDependencies: [ImpactDocument.RuntimeDependency]
    let runtimeEvidenceTruncated: Bool
    let runtimeContractsTruncated: Bool

    init(report: ImpactReport, selection: ImpactSelection, graph: CodeGraph,
         reasons: [NodeID: Set<RetentionReason>], context: AnalysisContext, limit: Int,
         runtime: ImpactRuntimeInputs, projectPath: String, confirmedTestRoots: Set<NodeID>) throws {
        let affected = report.affected.compactMap { graph.node($0.node) }
        let reviewed = (report.changed + report.affected.map(\.node)).compactMap { graph.node($0) }
        let reviewedIDs = Set(reviewed.map(\.id))
        runtimeDependencies = runtime.documents.filter {
            $0.source?.usr.map { reviewedIDs.contains(NodeID($0)) } == true
                || $0.target?.usr.map { reviewedIDs.contains(NodeID($0)) } == true
        }
        tests = reviewed.filter {
            confirmedTestRoots.contains($0.id)
        }
            .map(SymbolQuery.Subject.init(node:))
        entryPoints = reviewed.filter { reasons[$0.id]?.contains(.entryPoint) == true }.map(SymbolQuery.Subject.init(node:))
        var evidenceTruncated = false
        var contractsTruncated = false
        runtimeReview = try reviewed.compactMap { node in
            let contracts = runtime.contractsByNode[node.id] ?? []
            let external = context.externalRetentionIndex.matchingRetentions(
                for: node, names: [ExternalRetentionIndex.syntaxQualifiedName(of: node, in: graph)]
            ).compactMap(\.evidence)
            evidenceTruncated = evidenceTruncated || external.count > limit
                || external.contains { ($0.callersOmitted ?? 0) > 0 }
                || external.contains { ($0.callers?.count ?? 0) > limit }
            contractsTruncated = contractsTruncated || contracts.count > limit
            return try Self.runtimeReview(node, reasons: reasons[node.id] ?? [], external: external,
                contracts: contracts, limit: limit, projectPath: projectPath)
        }
        runtimeEvidenceTruncated = evidenceTruncated
        runtimeContractsTruncated = contractsTruncated
        let files = Set(affected.compactMap { $0.location?.path }).sorted()
        let modules = Set(affected.compactMap(\.module)).sorted()
        summary = .init(
            requestedSymbols: selection.requestedSymbolCount,
            requestedFiles: selection.files.count,
            selectedSymbols: selection.selected.count,
            changeScopeSymbols: report.changed.count,
            affectedSymbols: report.affected.count,
            fileCount: files.count, files: Array(files.prefix(limit)),
            moduleCount: modules.count, modules: Array(modules.prefix(limit)),
            testSymbols: tests.count, entryPoints: entryPoints.count, runtimeReviewSymbols: runtimeReview.count,
            runtimeDependencies: runtimeDependencies.count,
            unresolvedInputs: selection.issues.count
        )
    }

    private static let runtimeReasons: Set<RetentionReason> = [
        .objectiveCAccessible, .interfaceBuilder, .dynamicDispatch, .externalConformance, .externalOverride,
        .rawRepresentableEnumCase, .caseIterableEnumCase, .codingKey, .codableProperty, .codableEnumCase,
        .runtimeManaged,
        .propertyWrapperRequirement, .resultBuilderRequirement, .dynamicCallableRequirement,
        .externalBridge, .preview,
        // 호출자가 Git 이 무시한 컴파일 소스(생성 코드)에 있어 그래프의 영향 경로에 나타나지 않는다.
        .ignoredSourceReference,
    ]

    private static func runtimeReview(
        _ node: GraphNode, reasons facts: Set<RetentionReason>, external: [ExternalRetention.Evidence],
        contracts: [String], limit: Int, projectPath: String
    ) throws -> ImpactDocument.RuntimeReview? {
        let reasons = facts.intersection(runtimeReasons)
        guard !reasons.isEmpty || !contracts.isEmpty else { return nil }
        let shownEvidence = try external.prefix(limit).map {
            try Self.cappedEvidence($0, limit: limit, projectPath: projectPath)
        }
        let evidenceOmitted = external.count - shownEvidence.count
        let shownContracts = Array(contracts.prefix(limit))
        let contractsOmitted = contracts.count - shownContracts.count
        return .init(
            symbol: SymbolQuery.Subject(node: node),
            reasons: reasons.sorted { $0.rawValue < $1.rawValue },
            externalEvidence: shownEvidence.compactMap { $0 },
            externalEvidenceCount: evidenceOmitted > 0 ? external.count : nil,
            externalEvidenceOmitted: evidenceOmitted > 0 ? evidenceOmitted : nil,
            runtimeContracts: shownContracts,
            runtimeContractsCount: contractsOmitted > 0 ? contracts.count : nil,
            runtimeContractsOmitted: contractsOmitted > 0 ? contractsOmitted : nil
        )
    }

    private static func cappedEvidence(
        _ evidence: ExternalRetention.Evidence, limit: Int, projectPath: String
    ) throws -> ExternalRetention.Evidence {
        let producerOmitted = evidence.callersOmitted ?? 0
        guard producerOmitted >= 0 else {
            throw CartographError.invalidConfiguration(
                path: projectPath,
                reason: "Runtime evidence caller omission count must not be negative."
            )
        }
        guard let callers = evidence.callers, callers.count > limit else { return evidence }
        let (omitted, overflow) = producerOmitted.addingReportingOverflow(callers.count - limit)
        guard !overflow else { throw CallerOmissionOverflow.error(projectPath: projectPath) }
        return .init(
            channel: evidence.channel,
            method: evidence.method,
            caller: evidence.caller,
            callers: Array(callers.prefix(limit)),
            callersOmitted: omitted > 0 ? omitted : nil
        )
    }
}

/// 각 목록에 같은 상한을 적용하고 어느 목록이 잘렸는지 따로 기록한다.
private struct ImpactOutput {
    let changeScope: [NodeID]
    let issues: [ImpactDocument.SelectionIssue]
    let truncatedSections: [String]

    init(report: ImpactReport, selection: ImpactSelection, summaries: ImpactSummaries, limit: Int) {
        // 표시한 소비자의 시드가 다른 시드들에 밀려 생략되면 via 사슬이 끊긴다.
        let scope = Set(report.changed)
        let needed = Set(report.affected.prefix(limit).map(\.via)).intersection(scope)
        changeScope = Array((needed.sorted() + report.changed.filter { !needed.contains($0) }).prefix(limit))
        var remainingCandidates = limit
        var candidatesTruncated = false
        issues = selection.issues.prefix(limit).map { issue in
            let candidates = issue.candidates.map { Array($0.prefix(remainingCandidates)) }
            let omitted = (issue.candidates?.count ?? 0) - (candidates?.count ?? 0)
            remainingCandidates -= candidates?.count ?? 0
            candidatesTruncated = candidatesTruncated || omitted > 0
            return .init(requested: issue.requested, kind: issue.kind, status: issue.status,
                candidates: candidates, candidatesOmitted: omitted > 0 ? omitted : nil)
        }
        let counts = [
            "requestedSymbols": selection.requestedSymbolCount, "requestedFiles": selection.files.count,
            "selected": selection.selected.count, "changeScope": report.changed.count,
            "affected": report.affected.count, "tests": summaries.tests.count,
            "entryPoints": summaries.entryPoints.count, "runtimeReview": summaries.runtimeReview.count,
            "selectionIssues": selection.issues.count, "files": summaries.summary.fileCount,
            "modules": summaries.summary.moduleCount,
            "runtimeDependencies": summaries.runtimeDependencies.count,
        ]
        let affectedContractsTruncated = report.affected.contains { $0.runtimeContracts.count > limit }
        truncatedSections = counts.filter { $0.value > limit }.map(\.key)
            + (candidatesTruncated ? ["candidates"] : [])
            + (summaries.runtimeEvidenceTruncated ? ["runtimeEvidence"] : [])
            + (summaries.runtimeContractsTruncated || affectedContractsTruncated ? ["runtimeContracts"] : [])
    }
}

/// 런타임 계약의 양 끝이 확인된 연결만 보조 관계로 넘긴다. 결합 실패는 결과와 함께 남긴다.
struct ImpactRuntimeInputs {
    let dependencies: [ImpactDependency]
    let documents: [ImpactDocument.RuntimeDependency]
    let contractsByNode: [NodeID: [String]]
    let issues: [ImpactDocument.SelectionIssue]

    init(contracts: RuntimeContractsDocument?, graph: CodeGraph, projectPath: String) throws {
        guard let contracts else {
            dependencies = []; documents = []; contractsByNode = [:]; issues = []
            return
        }
        try RuntimeEvidenceStore.validateContracts(contracts, path: projectPath)
        let report = RuntimeContractValidator().validate(contracts: contracts.contracts, in: graph)
        let byID = Dictionary(contracts.contracts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var dependencies: [ImpactDependency] = []
        var documents: [ImpactDocument.RuntimeDependency] = []
        var contractsByNode: [NodeID: Set<String>] = [:]
        var issues: [ImpactDocument.SelectionIssue] = []
        for result in report.results {
            guard let contract = byID[result.contractID] else { continue }
            if result.status == .declared {
                if let source = result.source, let target = result.target {
                    dependencies.append(.init(source: source.id, target: target.id, contract: contract.id))
                }
                for node in [result.source, result.target].compactMap({ $0 }) {
                    contractsByNode[node.id, default: []].insert(contract.id)
                }
            } else {
                let candidates = SymbolQueryDocument.presenting(result.sourceCandidates + result.targetCandidates, in: graph)
                issues.append(.init(requested: contract.id, kind: "runtimeContract", status: result.status.rawValue,
                    candidates: candidates.isEmpty ? nil : candidates))
            }
            documents.append(.init(contract: contract.id, source: result.source.map(SymbolQuery.Subject.init(node:)),
                target: result.target.map(SymbolQuery.Subject.init(node:)), mechanism: contract.mechanism,
                status: result.status.rawValue, requiredScenarios: contract.requiredScenarios.sorted()))
        }
        self.dependencies = dependencies
        self.documents = documents
        self.contractsByNode = contractsByNode.mapValues { $0.sorted() }
        self.issues = issues
    }
}
