import CartographConfig
import CartographCore
import CartographIndexStore
import CryptoKit
import Foundation

/// 분석 세션을 새로 읽거나 다시 읽을 때 발생하는 오류.
public enum AnalysisSessionError: Error, Sendable, Equatable, LocalizedError {
    /// 인덱스·소스·설정이 읽는 도중 계속 바뀌어 일관된 문맥을 만들지 못했다.
    case inputChangedDuringRefresh(attempts: Int)
    /// 설정·인덱스 라이브러리 위치나 빌드 근거로 지정한 분석 입력이 비밀 자료로 보이는 파일을 가리킨다.
    /// 탐색으로 모은 소스와 인덱스 유닛은 이 오류 대신 내용 없이 파일 상태만 지문에 들어간다.
    case sensitiveInput
    /// 세션 문맥이 준비되지 않은 내부 상태다.
    case unavailable

    /// 재시도 오류를 사람이 읽을 수 있는 안내로 바꾼다.
    public var errorDescription: String? {
        switch self {
        case let .inputChangedDuringRefresh(attempts):
            return "Analysis inputs changed during refresh after \(attempts) attempts; retry when the build is idle."
        case .sensitiveInput:
            return "Analysis input points to a credential-like file; configure a non-secret path "
                + "before using a session."
        case .unavailable:
            return "Analysis session is unavailable because its prepared context was discarded."
        }
    }
}

/// 여러 에이전트 질의를 하나의 일관된 분석 문맥에서 처리하는 세션.
///
/// 인덱스와 구문 보강은 첫 문맥을 만들 때 한 번만 수행하고, `QuerySession`은
/// 첫 `query` 요청 때 늦게 만든다. 이 타입은 단일 소비자가 순차적으로 사용해야
/// 하며, 동시에 여러 작업에서 공유하지 않는다.
public final class AnalysisSession {
    /// 세션이 서비스를 다시 만들 때 사용할 공장 함수.
    public typealias ServiceFactory = () throws -> CartographService
    /// 읽기 전후의 입력 상태를 식별하는 함수.
    public typealias InputFingerprintProvider = () throws -> String

    /// 현재 분석 문맥의 상태와 규모.
    public struct Metadata: Sendable, Equatable, Codable {
        /// 성공적으로 준비된 문맥의 세대 번호.
        public let generation: Int
        /// 해당 세대가 읽은 입력 지문.
        public let fingerprint: String
        /// 심볼 그래프의 정점 수.
        public let nodeCount: Int
        /// 심볼 그래프에서 관찰된 소스 파일 수.
        public let fileCount: Int
        /// 이 문맥의 분석 한계.
        public let limitations: [String]

        /// 메타데이터를 만든다.
        public init(
            generation: Int,
            fingerprint: String,
            nodeCount: Int,
            fileCount: Int,
            limitations: [String]
        ) {
            self.generation = generation
            self.fingerprint = fingerprint
            self.nodeCount = nodeCount
            self.fileCount = fileCount
            self.limitations = limitations
        }
    }

    private static let maximumRefreshAttempts = 3

    private let serviceFactory: ServiceFactory
    private let inputFingerprintProvider: InputFingerprintProvider
    /// 입력 지문을 다시 읽기 전에 준비된 세대를 그대로 쓸 시간 창.
    /// `.zero` 이면 요청마다 지문을 다시 읽는다.
    private let freshnessCheckInterval: Duration
    /// 시각 소스. 창 의미론 검증이 실제 수면 없이 시간을 진행할 수 있게 주입한다.
    private let now: () -> ContinuousClock.Instant
    private var service: CartographService?
    private var context: AnalysisContext?
    private(set) var querySession: CartographService.QuerySession?
    private var preparedFingerprint: String?
    /// 마지막으로 입력 지문을 검증한 시각. 창이 `.zero` 일 때는 쓰지 않는다.
    private var lastFingerprintCheck: ContinuousClock.Instant?
    private var generation = 0

    /// 마지막으로 성공한 세대의 메타데이터. 새로고침에 실패하면 nil 이 된다.
    public private(set) var metadata: Metadata?
    /// 추가 모델 검증을 기본 인덱스 세대의 규모로 오해하지 않도록 분리한다.
    public struct RuntimeBuildEvidenceMetadata: Codable, Sendable, Equatable {
        public let status: String
        public let supplementalSources: Int
    }
    public private(set) var runtimeBuildEvidenceMetadata: RuntimeBuildEvidenceMetadata?

    /// 주입된 서비스 공장과 입력 지문으로 세션을 만든다.
    ///
    /// 초기화 시 문맥을 준비하므로 반환된 세션은 즉시 메타데이터를 제공한다.
    /// 질의 색인과 도달성 보고서는 첫 `query` 때까지 만들지 않는다.
    ///
    /// `freshnessCheckInterval`은 요청마다 입력 지문을 다시 읽기 전에 마지막 검증
    /// 세대를 믿는 시간이다. 지문 계산은 소스·인덱스 파일 전부를 다시 stat 하므로
    /// 프로젝트에 비례해 커지고, MCP 서버처럼 호출이 연속으로 오는 소비자는 짧은
    /// 창으로 그 비용을 한 번으로 묶을 수 있다. 창은 신선도 확인을 미루는 상한이며
    /// 기본값 `.zero`는 지금까지와 같은 요청마다 검증이다. 음수도 `.zero`와 같이
    /// 매 요청 검증한다. `now`는 창의 시각 소스로, 호출마다 새 ContinuousClock 을
    /// 만들어도 같은 단조 시간대를 읽는다.
    public init(
        serviceFactory: @escaping ServiceFactory,
        inputFingerprintProvider: @escaping InputFingerprintProvider,
        freshnessCheckInterval: Duration = .zero,
        now: @escaping () -> ContinuousClock.Instant = { ContinuousClock().now }
    ) throws {
        self.serviceFactory = serviceFactory
        self.inputFingerprintProvider = inputFingerprintProvider
        self.freshnessCheckInterval = freshnessCheckInterval
        self.now = now
        try refresh()
    }

    /// 고정된 서비스의 안전한 입력 지문을 사용하는 세션을 만든다.
    ///
    /// 설정을 다시 읽어야 한다면 serviceFactory 초기화를 사용한다.
    public convenience init(
        service: CartographService,
        freshnessCheckInterval: Duration = .zero
    ) throws {
        let cache = AnalysisInputFingerprintCache()
        try self.init(
            serviceFactory: { service },
            inputFingerprintProvider: { try service.sessionInputFingerprint(using: cache) },
            freshnessCheckInterval: freshnessCheckInterval
        )
    }

    /// 서비스를 새로 만들 수 있는 공장으로 세션을 만든다.
    ///
    /// 지문을 계산할 때도 공장에서 서비스를 하나 받아 현재 설정을 읽는다.
    /// 따라서 호출자가 설정 파일을 다시 읽는 공장을 주입하면 입력 변경 뒤
    /// 다음 요청에서 새 설정이 적용된다.
    public convenience init(
        serviceFactory: @escaping ServiceFactory,
        freshnessCheckInterval: Duration = .zero
    ) throws {
        let cache = AnalysisInputFingerprintCache()
        try self.init(
            serviceFactory: serviceFactory,
            inputFingerprintProvider: {
                let service = try serviceFactory()
                return try service.sessionInputFingerprint(using: cache)
            },
            freshnessCheckInterval: freshnessCheckInterval
        )
    }

    /// 현재 입력을 다시 읽어 새 문맥 세대를 만든다.
    ///
    /// 같은 지문이어도 명시적으로 호출하면 인덱스와 소스 보강을 다시 읽는다.
    /// 읽기 전후 지문이 다르면 최대 세 번 안정화를 시도하며, 끝내 안정되지
    /// 않으면 부분 결과를 캐시하지 않고 오류를 던진다.
    @discardableResult
    public func refresh() throws -> Metadata {
        invalidate()
        return try reload()
    }

    /// 현재 입력 세대의 메타데이터를 확인한다.
    ///
    /// 먼저 지문을 다시 읽어 입력이 바뀌었으면 새 문맥을 준비한다. 준비에
    /// 실패하면 이전 메타데이터를 반환하지 않고 오류를 던진다.
    public func status() throws -> Metadata {
        runtimeBuildEvidenceMetadata = nil
        try ensurePrepared()
        guard let metadata else { throw AnalysisSessionError.unavailable }
        return metadata
    }

    /// 여러 심볼을 하나의 준비된 문맥에서 질의한다.
    ///
    /// 요청 순서와 중복은 `SymbolQueryBatchDocument` 계약을 따라 보존한다.
    public func query(
        symbols: [String], depth: Int = 1, limit: Int = 50, evidenceBudget: QueryEvidenceBudget? = nil
    ) throws
        -> SymbolQueryBatchDocument {
        runtimeBuildEvidenceMetadata = nil
        try ensurePrepared()
        guard let service, let context else { throw AnalysisSessionError.unavailable }
        if querySession == nil {
            querySession = try service.makeQuerySession(in: context, subjects: symbols)
        } else if var querySession {
            service.ensureFoundQueryFacts(in: context, subjects: symbols, session: &querySession)
            self.querySession = querySession
        }
        guard let querySession else { throw AnalysisSessionError.unavailable }
        var remaining = evidenceBudget
        // 같은 이름의 notFound 추천은 이 요청 안에서만 한 번 계산한다. 세션에 두면 요청마다 쌓인다.
        var suggestions: [String: [GraphNode]] = [:]
        let results = try symbols.map { symbol in
            let document = try service.queryDocument(
                symbol: symbol, depth: depth, limit: limit, in: querySession, suggestions: &suggestions
            )
            guard var budget = remaining else { return document }
            let limited = budget.apply(to: document)
            remaining = budget
            return limited
        }
        return SymbolQueryBatchDocument(results: results)
    }

    /// 준비된 문맥에서 변경 영향 문서를 만든다.
    ///
    /// 기본 인덱스는 재사용한다. 명시한 Core Data 산출물은 별도 검증하여
    /// 생성 소스의 변경을 기본 세션 캐시로 가리지 않는다.
    public func impact(
        symbols: [String] = [],
        files: [String] = [],
        maxDepth: Int? = nil,
        limit: Int = 200,
        runtimeContracts: RuntimeContractsDocument? = nil,
        coreDataBuildEvidencePath: String? = nil
    ) throws -> ImpactDocument {
        try ensurePrepared()
        guard let service, let context else { throw AnalysisSessionError.unavailable }
        let runtimeContext = try runtimeContext(
            service: service, base: context, coreDataBuildEvidencePath: coreDataBuildEvidencePath
        )
        return try service.impactDocument(
            symbols: symbols,
            files: files,
            maxDepth: maxDepth,
            limit: limit,
            runtimeContracts: runtimeContracts,
            in: runtimeContext
        )
    }

    /// 세션의 현재 그래프와 프로젝트 안에 캡처한 과거 그래프를 따로 분석한다.
    public func compareImpact(
        beforePath: String, symbols: [String] = [], files: [String] = [],
        maxDepth: Int? = nil, limit: Int = 200, runtimeContracts: RuntimeContractsDocument? = nil,
        snapshotMaximumBytes: Int = AnalysisSnapshotDocument.maximumByteCount
    ) throws -> ImpactComparisonDocument {
        try AnalysisSnapshotDocument.validateMaximumBytes(snapshotMaximumBytes)
        try ensurePrepared()
        guard let service, let context else { throw AnalysisSessionError.unavailable }
        let path = try validatedBuildEvidencePath(beforePath, service: service, inputName: "historical snapshot")
        let outcome = try service.compareImpact(symbols: symbols, files: files, beforePath: path,
            maxDepth: maxDepth, limit: limit, format: "json", runtimeContracts: runtimeContracts,
            snapshotMaximumBytes: snapshotMaximumBytes, in: context)
        return try JSONDecoder().decode(ImpactComparisonDocument.self, from: Data(outcome.output.utf8))
    }

    /// 준비된 문맥에서 변경에 도달하는 테스트를 답한다.
    ///
    /// `impact` 와 같은 준비된 문맥을 쓴다. 에이전트가 편집 뒤 "어떤 테스트를 돌리나"를
    /// 물을 때마다 인덱스를 다시 읽지 않고, 두 답이 서로 다른 세대를 섞지도 않는다.
    public func affected(
        symbols: [String] = [], files: [String] = [], maxDepth: Int? = nil, limit: Int = 200
    ) throws -> AffectedDocument {
        runtimeBuildEvidenceMetadata = nil
        try ensurePrepared()
        guard let service, let context else { throw AnalysisSessionError.unavailable }
        return try service.affectedDocument(
            symbols: symbols, files: files, maxDepth: maxDepth, limit: limit, in: context
        )
    }

    /// 명시 Xcode 근거를 준비 세대와 결합하고 소비 후 지문을 다시 확인한다.
    public func affected(
        symbols: [String] = [], files: [String] = [], maxDepth: Int? = nil, limit: Int = 200,
        targetScopeEvidencePath: String?
    ) throws -> AffectedDocument {
        guard let requested = targetScopeEvidencePath else {
            return try affected(symbols: symbols, files: files, maxDepth: maxDepth, limit: limit)
        }
        runtimeBuildEvidenceMetadata = nil
        try ensurePrepared()
        guard let service, let context else { throw AnalysisSessionError.unavailable }
        let path = try validatedBuildEvidencePath(requested, service: service, inputName: "target scope evidence")
        do {
            // 캐시된 세션 지문(v3)과 공개 capture 지문(v2)은 인코딩 버전이 다르다.
            // 현재 v2를 과거 문맥에 붙이지 않도록 양쪽 관측을 준비된 v3 세대와 먼저/마지막에 묶는다.
            // 이 opt-in 경로는 일반 warm 질의의 재검증 창을 사용하지 않는다.
            guard try inputFingerprintProvider() == preparedFingerprint else {
                throw AnalysisSessionError.inputChangedDuringRefresh(attempts: 1)
            }
            let scopeFingerprint = try service.sessionInputFingerprint()
            let packageProof = try service.localPackageProof(path: path, fingerprint: scopeFingerprint)
            let document = try service.affectedDocument(symbols: symbols, files: files, maxDepth: maxDepth, limit: limit,
                in: context, targetScopeEvidencePath: path, preparedScopeFingerprint: scopeFingerprint)
            guard try inputFingerprintProvider() == preparedFingerprint else {
                throw AnalysisSessionError.inputChangedDuringRefresh(attempts: 1)
            }
            if let packageProof {
                try packageProof.verify(fileSystem: service.environment.fileSystem)
                guard document.targetScope?.evidenceStatus == "matched-capture" else {
                    throw XcodeLocalPackageIO.invalid("Version 2 fresh analysis did not validate its package scope.")
                }
            }
            return document
        } catch {
            invalidate()
            throw error
        }
    }

    /// 준비된 문맥에서 자동으로 발견한 런타임 경계와 미해결 항목을 반환한다.
    ///
    /// 같은 문맥의 구문·리소스 사실을 사용하므로 query나 impact 뒤에 호출해도
    /// 인덱스를 다시 읽거나 서로 다른 세대의 근거를 섞지 않는다.
    public func runtimeDiscovery(limit: Int = 200, coreDataBuildEvidencePath: String? = nil) throws
        -> RuntimeDiscoveryDocument {
        try ensurePrepared()
        guard let service, let context else { throw AnalysisSessionError.unavailable }
        let runtimeContext = try runtimeContext(
            service: service, base: context, coreDataBuildEvidencePath: coreDataBuildEvidencePath
        )
        return try service.runtimeDiscoveryDocument(limit: limit, in: runtimeContext)
    }

    /// 서버가 선택한 근거만 매번 재검증하며 query용 문맥과 캐시는 바꾸지 않는다.
    private func runtimeContext(
        service: CartographService, base: AnalysisContext, coreDataBuildEvidencePath: String?
    ) throws -> AnalysisContext {
        runtimeBuildEvidenceMetadata = nil
        guard let requested = coreDataBuildEvidencePath else { return base }
        let path = try validatedBuildEvidencePath(requested, service: service)
        let augmented = try service.coreDataRuntimeContext(evidencePath: path, in: base)
        do {
            guard try inputFingerprintProvider() == preparedFingerprint else {
                throw AnalysisSessionError.inputChangedDuringRefresh(attempts: 1)
            }
        } catch {
            // 관측 실패도 불일치와 같이 이전 세대의 신선도를 입증하지 못한다.
            // 요청 실패 뒤 MCP 준비 상태가 오래된 metadata를 ready로 노출하지 않게 한다.
            invalidate()
            throw error
        }
        runtimeBuildEvidenceMetadata = .init(status: "verifiedCurrent",
            supplementalSources: augmented.supplementalRuntimeSourcePaths.count)
        return augmented
    }

    private func validatedBuildEvidencePath(
        _ requested: String, service: CartographService, inputName: String = "Core Data build evidence"
    ) throws -> String {
        let root = URL(fileURLWithPath: service.projectPath).standardizedFileURL.path
        let raw = requested.hasPrefix("/") ? requested : (root as NSString).appendingPathComponent(requested)
        let absolute = URL(fileURLWithPath: raw).standardizedFileURL.path
        guard !AnalysisInputFingerprinter.isSensitive(absolute) else { throw AnalysisSessionError.sensitiveInput }
        let fileSystem = service.environment.fileSystem
        let canonicalRoot = fileSystem.canonicalPath(root)
        let canonical = fileSystem.canonicalPath(absolute)
        guard !AnalysisInputFingerprinter.isSensitive(canonical) else { throw AnalysisSessionError.sensitiveInput }
        let prefix = canonicalRoot == "/" ? "/" : canonicalRoot + "/"
        guard canonical != canonicalRoot, canonical.hasPrefix(prefix),
              URL(fileURLWithPath: canonical).pathExtension.lowercased() == "json" else {
            throw CartographError.invalidConfiguration(path: root,
                reason: "MCP \(inputName) must be a JSON file inside the configured project.")
        }
        return canonical
    }

    /// 준비된 문맥에서 CI의 네 가지 점검을 함께 실행한다.
    ///
    /// query·impact와 같은 세대의 문맥을 사용하므로 한 세션 안에서
    /// 서로 다른 인덱스를 섞어 판단하지 않는다.
    public func check() throws -> CheckDocument {
        runtimeBuildEvidenceMetadata = nil
        try ensurePrepared()
        guard let service, let context else { throw AnalysisSessionError.unavailable }
        return try service.checkDocument(in: context)
    }

    // MARK: - 문맥 수명

    private func ensurePrepared() throws {
        // 마지막 검증 직후의 연속 요청은 입력을 다시 읽지 않는다. 지문 계산은 입력
        // 수에 비례해 요청마다 수백 파일을 다시 stat 하므로, 창 안에서는 이 비용이
        // 질의 자체보다 커진다. 검증을 미루는 시간은 창으로 상한이 정해져 있다.
        if freshnessCheckInterval > .zero, service != nil, context != nil,
           let lastFingerprintCheck,
           lastFingerprintCheck.duration(to: now()) < freshnessCheckInterval {
            return
        }
        do {
            // 관측 시작 시각을 쓰면 관측 자체의 소요도 창에 포함돼 문서화된
            // 상한이 지켜진다. 일치가 확인된 경우에만 찍는다 — 불일치 분기는
            // reload 성공 시의 검증 시각에 맡기고, 실패는 폐기로 이어진다.
            let checkedAt = now()
            let observed = try inputFingerprintProvider()
            guard preparedFingerprint == observed, service != nil, context != nil else {
                _ = try reload(expectedFingerprint: observed)
                return
            }
            lastFingerprintCheck = checkedAt
        } catch {
            // 입력 상태를 읽는 것 자체가 실패하면 이전 문맥도 현재 상태를
            // 대표하지 못한다. 오래된 결과를 재사용할 수 없게 즉시 폐기한다.
            invalidate()
            throw error
        }
    }

    private func reload(expectedFingerprint: String? = nil) throws -> Metadata {
        invalidate()
        var expected = try expectedFingerprint ?? inputFingerprintProvider()

        for _ in 1...Self.maximumRefreshAttempts {
            let candidateService = try serviceFactory()
            // 세대 캐시를 붙인다. 이 세대의 메타데이터·영향·테스트·점검 요청이 한계와 점검 결과를 한 번만 만든다.
            let candidateContext = try candidateService.loadContext().bindingGenerationCache()
            // 관측 시작 시각을 찍는다 — 관측 자체의 소요도 창에 포함시켜
            // 유보가 정확히 창으로 상한을 갖게 한다.
            let checkedAt = now()
            let observed = try inputFingerprintProvider()
            guard observed == expected else {
                expected = observed
                continue
            }

            let candidateMetadata = metadata(
                for: candidateService,
                context: candidateContext,
                fingerprint: observed,
                generation: generation + 1
            )
            service = candidateService
            context = candidateContext
            querySession = nil
            preparedFingerprint = observed
            lastFingerprintCheck = checkedAt
            generation = candidateMetadata.generation
            metadata = candidateMetadata
            return candidateMetadata
        }

        invalidate()
        throw AnalysisSessionError.inputChangedDuringRefresh(attempts: Self.maximumRefreshAttempts)
    }

    private func invalidate() {
        runtimeBuildEvidenceMetadata = nil
        service = nil
        context = nil
        querySession = nil
        preparedFingerprint = nil
        lastFingerprintCheck = nil
        metadata = nil
    }

    private func metadata(
        for service: CartographService,
        context: AnalysisContext,
        fingerprint: String,
        generation: Int
    ) -> Metadata {
        let graph = context.buildGraph(level: .symbol).graph
        let files = Set(graph.sortedNodes.compactMap { $0.location?.path })
        return Metadata(
            generation: generation,
            fingerprint: fingerprint,
            nodeCount: graph.nodeCount,
            fileCount: files.count,
            limitations: service.analysisLimitations(context: context, symbolGraph: graph)
        )
    }
}

/// 캡처 판독기와 세션이 서비스 타입에 역의존하지 않고 같은 경로 경계를 공유한다.
func isSensitiveAnalysisEvidencePath(_ path: String) -> Bool {
    AnalysisInputFingerprinter.isSensitive(path)
}

extension CartographService {
    /// 현재 서비스가 읽을 수 있는 분석 입력의 내용 지문.
    ///
    /// 세션이 파일 수정 시각만 믿고 이전 문맥을 재사용하지 않도록, 알려진 소스·설정·
    /// 근거 파일과 인덱스 unit의 내용을 해시한다. 비밀 자료처럼 보이는 파일의 내용은 읽지 않는다.
    /// 설정으로 지정한 입력이면 거부하고, 탐색으로 모은 소스·인덱스 유닛이면 파일 상태만 싣는다.
    func sessionInputFingerprint() throws -> String {
        try AnalysisInputFingerprinter(
            configuration: configuration,
            environment: environment,
            reportScope: reportScope,
            projectPath: projectPath
        ).make()
    }

    fileprivate func sessionInputFingerprint(using cache: AnalysisInputFingerprintCache) throws -> String {
        var environment = environment
        environment.fileSystem = CachedListingFileSystem(base: environment.fileSystem, cache: cache)
        return try AnalysisInputFingerprinter(
            configuration: configuration,
            environment: environment,
            reportScope: reportScope,
            projectPath: projectPath
        ).make(cache: cache)
    }
}

/// 지문 탐색이 파일 하나를 어떻게 다루는지.
fileprivate enum WalkInclusion {
    /// 결과 목록에 넣는다. 같은 파일을 가리키는 두 이름 중 먼저 걸은 것만 남는다.
    case listed
    /// 결과 목록에 넣지 않고 범위 밖 후보로 따로 모은다.
    case outsideScope
    /// 지문과 무관하다.
    case skipped
}

/// include/exclude 밖의 소스 후보 하나.
fileprivate struct OutsideScopeCandidate: Equatable {
    /// 탐색이 본 철자.
    let path: String
    /// 항목 자체가 심볼릭 링크인지. 링크 재지정은 부모 디렉터리 지문에 드러나지 않아 지문마다 대상을 다시 푼다.
    let isSymbolicLink: Bool
}

/// 지문 탐색 하나의 결과.
fileprivate struct WalkedFiles {
    /// 결과 목록(정렬).
    let paths: [String]
    /// include/exclude 밖의 소스 후보(경로 정렬, 중복 없음). 결과 목록과 겹치지 않고, 걸은 길로 루트 아닌 저장소 경계
    /// 아래인 것은 뺐다.
    let outsideScope: [OutsideScopeCandidate]
    /// 루트 밖이라 따라가지 않은 디렉터리 링크.
    let externalLinks: [String]
    /// 탐색한 디렉터리의 `.git` 항목과 걷지 않은 디렉터리 항목 아래에 있는 `.git`(정렬).
    let repositoryBoundaries: [String]
}

/// 세션이 순서대로 재사용하는 변경 감지 상태.
///
/// 오늘의 호출 경로는 전부 직렬이지만(CLI·MCP 루프) `Sendable` 경계를 넘는
/// 타입이 암묵 계약에 기대면 나중에 들어온 병렬 호출이 조용한 데이터 레이스가
/// 된다. 상태는 전부 락 아래에 둔다.
fileprivate final class AnalysisInputFingerprintCache: @unchecked Sendable {
    fileprivate struct Key: Hashable {
        let label: String
        let path: String
        /// 수정 시각이 기여 바이트에 들어가는 입력인지. 같은 경로라도 시각 포함
        /// 여부가 다르면 다른 항목이므로 키의 일부다.
        let stampsModificationDate: Bool
    }

    fileprivate struct Entry {
        let stamp: FileFingerprintStamp?
        /// 이 입력이 지문에 기여하는 프레임된 바이트열. 스탬프가 그대로면 이전에
        /// 검증·부호화해 둔 결과이므로 그대로 재생해도 같은 지문이 나온다.
        let encoded: Data
    }

    private let lock = NSLock()
    private var entries: [Key: Entry] = [:]

    /// 소스 탐색의 파일 분류 메모. 분류는 경로와 필터만의 순수 함수이므로
    /// 지문 계산마다 되풀이할 필요가 없다 — 실측에서 요청당 수백 번의 글롭 대조가
    /// 지문 비용의 큰 부분이었다. 사라진 경로의 판정은 다시 조회되지 않아 무해하므로
    /// 항목 수는 세션 동안 본 경로 수로 한정된다 — 가지치기 대상이 아니다.
    private var inclusions: [String: WalkInclusion] = [:]
    private var inclusionFilter: PathFilter?

    /// 지문 한 번에 관측한 디렉터리. 가지치기 기준이며 다음 지문 시작 때 비운다.
    private var observedDirectories: Set<String> = []
    private var directories: [String: DirectoryRecord] = [:]

    /// 탐색 루트별 이전 결과와 그때 열거한 디렉터리의 지문.
    ///
    /// 디렉터리 지문(mtime·ctime·inode)은 항목 추가·삭제·이름 변경에 반응하므로,
    /// 열거했던 디렉터리 전부의 지문이 그대로면 탐색 결과 목록도 그대로다.
    /// 하나라도 다르거나 지문을 얻지 못하면 전체를 다시 걷는다.
    private var walks: [String: WalkRecord] = [:]

    fileprivate func entry(for key: Key) -> Entry? {
        lock.lock()
        defer { lock.unlock() }
        return entries[key]
    }

    fileprivate func store(encoded: Data, stamp: FileFingerprintStamp?, for key: Key) {
        lock.lock()
        defer { lock.unlock() }
        entries[key] = Entry(stamp: stamp, encoded: encoded)
    }

    /// 탐색 시작 전에 호출한다. 필터가 바뀌면 판정 메모가 다른 규칙의 결과이므로 비운다.
    fileprivate func prepareInclusion(filter: PathFilter) {
        lock.lock()
        defer { lock.unlock() }
        if inclusionFilter != filter {
            inclusionFilter = filter
            inclusions.removeAll()
        }
    }

    /// 저장된 분류를 돌려준다.
    fileprivate func inclusion(for path: String) -> WalkInclusion? {
        lock.lock()
        defer { lock.unlock() }
        return inclusions[path]
    }

    fileprivate func storeInclusion(_ included: WalkInclusion, for path: String) {
        lock.lock()
        defer { lock.unlock() }
        // 오래 사는 세션에서 삭제된 경로의 판정이 무한히 쌓이지 않게 상한을 둔다.
        // 메모는 비용 절약일 뿐이므로 넘치면 통째로 비워도 정답은 같다.
        if inclusions.count >= 65_536 { inclusions.removeAll() }
        inclusions[path] = included
    }

    /// 운영체제 지문이 그대로인 디렉터리의 이전 목록. 지문이 다르거나 없으면 nil.
    fileprivate func cachedEntries(at path: String, stamp: DirectoryListingStamp) -> [DirectoryEntry]? {
        lock.lock()
        defer { lock.unlock() }
        guard let record = directories[path], record.stamp == stamp else { return nil }
        return record.entries
    }

    /// 방금 walk가 관측한 목록만 읽는다. 실패한 열거를 여기서 재시도해 불완전한 walk를 캐시하지 않는다.
    fileprivate func observedEntries(at path: String) -> [DirectoryEntry]? {
        lock.lock()
        defer { lock.unlock() }
        return directories[path]?.entries
    }

    /// 열거 시도 전에 디렉터리 지문만 먼저 기록한다.
    ///
    /// 열거가 실패하는 디렉터리(읽기 권한 없음 등)도 지문을 남겨 두어야 탐색
    /// 캐시가 그 변화를 감시할 수 있다 — 권한 회복이나 교체는 지문을 바꾼다.
    /// 항목이 없는 기록은 `cachedEntries` 가 적중시키지 않으므로 매번 열거를
    /// 다시 시도한다.
    fileprivate func storeListingStamp(_ stamp: DirectoryListingStamp, at path: String) {
        lock.lock()
        defer { lock.unlock() }
        directories[path] = DirectoryRecord(stamp: stamp, entries: nil)
    }

    fileprivate func storeEntries(_ entries: [DirectoryEntry], stamp: DirectoryListingStamp, at path: String) {
        lock.lock()
        defer { lock.unlock() }
        directories[path] = DirectoryRecord(stamp: stamp, entries: entries)
    }

    fileprivate func observeDirectory(_ path: String) {
        lock.lock()
        defer { lock.unlock() }
        observedDirectories.insert(path)
    }

    /// 이전 탐색의 결과 목록과 그때 따라가지 않은 루트 밖 디렉터리 링크. 기억된 디렉터리
    /// 전부의 지문이 그대로이고, 버려진 링크 파일과 따라가지 않은 링크의 지문도 그대로이며,
    /// 목록에 든 링크(디렉터리 링크는 위 지문들이 맡는다)가 열거할 때의 종류로 그대로 풀리고, 걷지 않은 디렉터리 항목의
    /// 대상과 `.git` 유무가 그대로이며, 같은 필터로 만든 결과일 때만 돌려준다.
    fileprivate func walkedResult(
        root: String, filter: PathFilter?, fileSystem: any FileSystem
    ) -> WalkedFiles? {
        lock.lock()
        let record = walks[root]
        lock.unlock()
        guard let record, record.filter == filter else { return nil }
        // 지문 확인은 락 밖에서 한다 — 파일 시스템 호출이 락을 다시 타지 않게.
        for (directory, stamp) in record.dirStamps {
            guard fileSystem.directoryListingStamp(at: directory) == stamp else { return nil }
        }
        // 같은 파일을 가리켜 버려진 링크와 루트 밖이라 따라가지 않은 링크는 부모 디렉터리
        // 지문에 드러나지 않는다 — 다른 대상으로 재지정되면 결과 목록이 달라지므로 따로 검증한다.
        for (link, stamp) in record.linkStamps {
            guard fileSystem.fingerprintStamp(at: link) == stamp else { return nil }
        }
        // 링크 대상의 종류가 바뀌어도(끊어진 링크의 대상 생성, 파일이던 대상이 디렉터리로) 부모 디렉터리 지문은 그대로다.
        for probe in record.linkKinds where fileSystem.entryKind(at: probe.path) != probe.kind { return nil }
        // 걷지 않은 디렉터리 항목은 걸은 디렉터리 목록에 아래가 없다. 바깥 홉을 거친 재지정이나 끊어진 `.git` 링크의 대상
        // 생성처럼 어느 지문에도 드러나지 않는 변화가 있으므로 대상 지문과 `.git` 유무를 다시 본다.
        for probe in record.unwalkedEntries where !probe.isCurrent(in: fileSystem) { return nil }
        // 재사용한 디렉터리도 이번 지문에서 관측된 것으로 표시해 목록 레코드가
        // 가지치기되지 않게 한다.
        lock.lock()
        for (directory, _) in record.dirStamps {
            observedDirectories.insert(directory)
        }
        lock.unlock()
        return WalkedFiles(paths: record.result, outsideScope: record.outsideScope,
            externalLinks: record.externalLinks, repositoryBoundaries: record.repositoryBoundaries)
    }

    /// 탐색 결과를 루트와 필터에 묶어 둔다. 열거한 디렉터리 중 지문이 없거나
    /// 열거에 실패한 것이 있으면 검증할 수 없으므로 — 실패는 다음 지문에서 다시
    /// 시도돼야 하므로 — 저장하지 않는다. 버려진 링크 파일과 따라가지 않은 루트 밖
    /// 디렉터리 링크의 지문, 목록에 든 디렉터리 아닌 링크의 종류, 걷지 않은 디렉터리 항목의 대상 지문과 `.git` 유무도 함께 남긴다.
    fileprivate func storeWalk(
        root: String, filter: PathFilter?, directories walked: [String],
        discardedLinks: [String], externalLinks: [String], repositoryBoundaries: [String],
        repositoryBoundaryLinks: [String], result: [String], outsideScope: [OutsideScopeCandidate],
        linkKinds: [LinkKindProbe], unwalkedEntries: [UnwalkedEntryProbe],
        fileSystem: any FileSystem
    ) {
        guard let resolvedRoot = walked.first else { return }
        lock.lock()
        var records: [(String, DirectoryRecord)] = []
        for directory in walked {
            guard let record = directories[directory] else { lock.unlock(); return }
            records.append((directory, record))
        }
        lock.unlock()
        // 파일 시스템 호출은 락 밖에서 한다 — walkedResult 와 같은 이유다.
        var dirStamps: [(String, DirectoryListingStamp)] = []
        dirStamps.reserveCapacity(records.count + 1)
        for (directory, record) in records {
            guard record.entries != nil else { return }
            dirStamps.append((directory, record.stamp))
        }
        var linkStamps: [(String, FileFingerprintStamp)] = []
        for link in discardedLinks + externalLinks + repositoryBoundaryLinks {
            guard let stamp = fileSystem.fingerprintStamp(at: link) else { return }
            linkStamps.append((link, stamp))
        }
        // 루트가 링크면 열거는 풀린 철자로 남고 재지정은 그 철자들의 지문에 드러나지
        // 않는다. stat 은 링크를 따라가므로 부른 철자의 지문도 함께 기록한다.
        if resolvedRoot != root, let rootStamp = dirStamps.first?.1 {
            dirStamps.append((root, rootStamp))
        }
        lock.lock()
        walks[root] = WalkRecord(
            filter: filter, dirStamps: dirStamps, linkStamps: linkStamps, result: result,
            outsideScope: outsideScope, externalLinks: externalLinks, repositoryBoundaries: repositoryBoundaries,
            linkKinds: linkKinds, unwalkedEntries: unwalkedEntries
        )
        lock.unlock()
    }

    /// 지문을 얻지 못한 디렉터리(대상을 잃은 링크 등)의 이전 목록을 버린다.
    ///
    /// 남겨 두면 경계와 링크 기록이 그 목록을 다시 읽어 사라진 `.git` 을 계속 싣고, 탐색 결과가 그 낡은 지문으로 저장되어
    /// 다음 지문마다 다시 걷는다.
    fileprivate func forgetEntries(at path: String) {
        lock.lock()
        defer { lock.unlock() }
        directories[path] = nil
    }

    fileprivate func resetObservations() {
        lock.lock()
        defer { lock.unlock() }
        observedDirectories.removeAll()
    }

    fileprivate func prune(keeping keys: Set<Key>) {
        lock.lock()
        defer { lock.unlock() }
        // 가지치기는 메모리 위생일 뿐 판정에 영향이 없다. 보낼 항목이 없으면 건너뛴다.
        guard entries.count > keys.count || directories.count > observedDirectories.count
        else { return }
        entries = entries.filter { keys.contains($0.key) }
        directories = directories.filter { observedDirectories.contains($0.key) }
    }

    private struct DirectoryRecord {
        let stamp: DirectoryListingStamp
        /// nil 은 열거에 실패한 디렉터리 — 지문만 감시하고 매번 다시 열거를 시도한다.
        let entries: [DirectoryEntry]?
    }

    private struct WalkRecord {
        /// 결과를 만든 경로 필터. 필터가 바뀌면 같은 디렉터리들이라도 목록이
        /// 달라지므로 탐색 결과를 재사용할 수 없다.
        let filter: PathFilter?
        let dirStamps: [(String, DirectoryListingStamp)]
        /// 같은 파일을 가리켜 버려진 심볼릭 링크와 루트 밖이라 따라가지 않은 디렉터리
        /// 링크의 지문. 부모 디렉터리 지문에는 재지정이 드러나지 않으므로 따로 검증한다.
        let linkStamps: [(String, FileFingerprintStamp)]
        let result: [String]
        /// 결과 목록에 넣지 않은 범위 밖 소스 후보(정렬). 결과를 재사용할 때도 Git 목록과 다시 대조한다.
        ///
        /// 추적 여부는 탐색 없이 바뀌므로(`git add -f`, `git rm --cached`) Git 목록에 있는 후보도 남긴다. 그래서 크기는 범위 밖
        /// 후보 수에 비례하고, 지문마다 후보 하나당 집합 조회 하나를 한다. 걸은 길로 루트 아닌 저장소 경계 아래인 후보는 탐색 때 뺀다.
        let outsideScope: [OutsideScopeCandidate]
        /// 따라가지 않은 루트 밖 디렉터리 링크. 결과를 재사용할 때도 지문에 다시 싣는다.
        let externalLinks: [String]
        /// 중첩 .git 항목의 존재는 소스 내용이 같아도 분석 범위를 바꾼다.
        let repositoryBoundaries: [String]
        /// 목록에 든 디렉터리 아닌 링크와 열거할 때의 종류. 재사용 전에 지금도 같은 종류로 풀리는지 다시 본다.
        let linkKinds: [LinkKindProbe]
        /// 걷지 않은 디렉터리 항목의 대상 지문과 `.git` 유무. 재사용 전에 그대로인지 다시 본다.
        let unwalkedEntries: [UnwalkedEntryProbe]
    }
}

/// 디렉터리 항목이 가리키는 것의 종류. 탐색은 디렉터리만 걷고 일반 파일만 목록에 넣는다.
fileprivate enum EntryKind: Equatable {
    case directory
    case regularFile
    /// 끊어진 링크, FIFO·소켓·장치를 가리키는 링크. 탐색은 건너뛴다.
    case other
}

/// 목록에 든 디렉터리 아닌 심볼릭 링크 하나와 열거할 때의 종류.
fileprivate struct LinkKindProbe {
    /// 링크 경로(목록의 철자).
    let path: String
    /// 목록이 적은 종류. 탐색 결과는 이 종류로 만들어졌다.
    let kind: EntryKind
}

/// 탐색이 내려가기로 했지만 걷지 않은 디렉터리 항목 하나(이미 걸은 실제 디렉터리를 가리키는 항목, 루트 밖 디렉터리 링크).
fileprivate struct UnwalkedEntryProbe {
    /// 디렉터리 항목 경로.
    let entry: String
    /// 탐색 뒤 항목의 지문(링크를 따라간 stat). 바깥 홉을 거친 재지정은 항목의 부모 디렉터리 지문에 드러나지 않는다.
    let entryStamp: DirectoryListingStamp?
    /// `<디렉터리 항목>/.git`.
    let marker: String
    /// 소스 발견과 같은 판정(`repositoryMarkerExists`)으로 있었는지.
    let markerExists: Bool

    /// 대상 지문과 `.git` 유무가 기록한 그대로인지. stat 한 번과 파일 확인 한두 번이다.
    func isCurrent(in fileSystem: any FileSystem) -> Bool {
        fileSystem.directoryListingStamp(at: entry) == entryStamp
            && fileSystem.repositoryMarkerExists(at: marker) == markerExists
    }
}

fileprivate extension DirectoryEntry {
    /// 목록이 적은 종류. 심볼릭 링크는 열거할 때 따라간 대상의 종류다.
    var listedKind: EntryKind { isDirectory ? .directory : isRegularFile ? .regularFile : .other }
}

fileprivate extension FileSystem {
    /// 경로가 지금 가리키는 것의 종류. 링크는 따라간다. 지문을 얻지 못하면(끊어진 링크) `other` 다.
    ///
    /// stat 한 번이다(`directoryListingStamp` 는 링크를 따라간다). 파일 지문과 달리 realpath 를 부르지 않는다. 링크 항목의
    /// 종류를 정하는 `LocalFileSystem.directoryEntries` 도 stat 으로 정한다.
    func entryKind(at path: String) -> EntryKind {
        guard let stamp = directoryListingStamp(at: path) else { return .other }
        switch stamp.mode & 0o170000 {
        case 0o040000: return .directory
        case 0o100000: return .regularFile
        default: return .other
        }
    }

    /// 경로에 저장소 표시(`.git` 디렉터리·파일, 대상이 있는 링크 등 무엇이든)가 있는지.
    ///
    /// 소스 발견(`ProjectFileInventory`)이 디렉터리 항목마다 하는 `fileExists(path + "/.git") || directoryExists(path + "/.git")`
    /// 과 같은 판정이다. 걷지 않은 디렉터리 항목과 걸은 디렉터리의 `.git` 링크에만 쓴다. 걸은 디렉터리의 나머지 경계는 목록에서
    /// 이름이 정확히 `.git` 이고 디렉터리나 일반 파일인 항목으로 정하므로(`repositoryMarkers`), 대소문자를 가리지 않는 볼륨의
    /// `.GIT` 이나 FIFO·소켓 `.git` 은 발견과 다르게 본다.
    func repositoryMarkerExists(at path: String) -> Bool {
        fileExists(at: path) || directoryExists(at: path)
    }
}

/// 디렉터리 목록을 운영체제 지문으로 검증해 재열거를 건너뛰는 파일 시스템 래퍼.
///
/// 디렉터리의 지문(mtime·ctime·inode·mode)이 그대로이면 항목 구성이 바뀌지
/// 않은 것으로 본다. 파일 내용 변경은 파일별 지문이 따로 잡으므로 이 목록은 구조
/// 변화만 감시하면 된다. 지문을 제공하지 않는 구현은 매번 열거한다.
///
/// 예외는 심볼릭 링크 항목이다. 대상이 생기거나 사라지거나 종류가 바뀌어도 부모 디렉터리 지문은 그대로라, 캐시한
/// 목록의 링크가 지금 다른 종류로 풀리면 다시 열거한다(링크마다 stat 한 번, 링크가 없는 목록은 더하지 않는다). 지문을
/// 얻지 못한 디렉터리는 이전 목록을 버린다.
fileprivate struct CachedListingFileSystem: FileSystem {
    let base: any FileSystem
    let cache: AnalysisInputFingerprintCache

    func directoryEntries(at path: String) throws -> [DirectoryEntry] {
        cache.observeDirectory(path)
        guard let stamp = base.directoryListingStamp(at: path) else {
            cache.forgetEntries(at: path)
            return try base.directoryEntries(at: path)
        }
        if let cached = cache.cachedEntries(at: path, stamp: stamp),
           !cached.contains(where: { $0.isSymbolicLink && base.entryKind(at: $0.path) != $0.listedKind }) {
            return cached
        }
        // 열거에 실패해도 지문은 남겨 둔다 — 권한 회복처럼 열거 결과를 바꾸는
        // 변화가 다음 지문에서 탐지되어야 한다.
        cache.storeListingStamp(stamp, at: path)
        let entries = try base.directoryEntries(at: path)
        cache.storeEntries(entries, stamp: stamp, at: path)
        return entries
    }

    func realPath(at path: String) throws -> String { try base.realPath(at: path) }
    func fileExists(at path: String) -> Bool { base.fileExists(at: path) }
    func directoryExists(at path: String) -> Bool { base.directoryExists(at: path) }
    func readData(at path: String) throws -> Data { try base.readData(at: path) }
    func readData(at path: String, maximumBytes: Int) throws -> Data {
        try base.readData(at: path, maximumBytes: maximumBytes)
    }
    func write(_ data: Data, to path: String) throws { try base.write(data, to: path) }
    func removeItem(at path: String) throws { try base.removeItem(at: path) }
    func contentsOfDirectory(at path: String) throws -> [String] {
        try base.contentsOfDirectory(at: path)
    }
    func modificationDate(at path: String) -> Date? { base.modificationDate(at: path) }
    func fingerprintStamp(at path: String) -> FileFingerprintStamp? {
        base.fingerprintStamp(at: path)
    }
    func directoryListingStamp(at path: String) -> DirectoryListingStamp? {
        base.directoryListingStamp(at: path)
    }
    var currentDirectoryPath: String { base.currentDirectoryPath }
}

/// 입력 내용을 고정 크기 조각으로 차례로 넘기는 읽기.
///
/// 세션 지문은 탐색한 모든 입력의 내용을 해시한다. 탐색은 링크 대상이 정규 파일이면 포함하므로
/// 저장소 밖의 수백 MB 파일도 들어올 수 있고, `readData(at:)` 는 그것을 통째로 메모리에 올린다.
/// 해시에는 전체가 한꺼번에 필요 없으므로 조각으로 읽어 메모리를 조각 크기로 묶는다.
protocol ChunkedFileReading {
    /// 정규 파일을 `chunkSize` 바이트 이하 조각으로 순서대로 넘긴다. 정규 파일이 아니거나 읽지 못하면 던진다.
    func readChunks(at path: String, chunkSize: Int, _ consume: (Data) throws -> Void) throws
}

extension LocalFileSystem: ChunkedFileReading {
    /// 탐색 뒤 이름이 FIFO 로 바뀌어도 열기에서 멈추지 않게 O_NONBLOCK 으로 열고, 정규 파일만 읽는다.
    func readChunks(at path: String, chunkSize: Int, _ consume: (Data) throws -> Void) throws {
        let descriptor = open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK)
        guard descriptor >= 0 else { throw CocoaError(.fileReadNoPermission) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFREG else {
            throw CocoaError(.fileReadUnknown)
        }
        // `FileHandle` 이 돌려주는 조각은 autorelease 된다. 조각마다 풀을 비우지 않으면 루프가 끝날 때까지
        // 조각이 모두 남아 파일 크기만큼 메모리를 쓴다(512 MiB 파일에서 최대 RSS 520 MB, 풀을 두면 8 MB).
        while let chunk = try autoreleasepool(invoking: { try handle.read(upToCount: chunkSize) }), !chunk.isEmpty {
            try consume(chunk)
        }
    }
}

extension CachedListingFileSystem: ChunkedFileReading {
    /// 세션 지문은 이 래퍼로 읽으므로 기반의 조각 읽기를 그대로 넘긴다. 지원하지 않으면 한 조각으로 넘긴다.
    func readChunks(at path: String, chunkSize: Int, _ consume: (Data) throws -> Void) throws {
        guard let chunked = base as? any ChunkedFileReading else { return try consume(base.readData(at: path)) }
        try chunked.readChunks(at: path, chunkSize: chunkSize, consume)
    }
}

private struct AnalysisInputFingerprinter {
    let configuration: CartographConfiguration
    let environment: CartographEnvironment
    let reportScope: ReportScope?
    let projectPath: String

    func make(cache: AnalysisInputFingerprintCache? = nil) throws -> String {
        var accumulator = FingerprintAccumulator()
        accumulator.addText(cache == nil ? "cartograph-analysis-input-v2" : "cartograph-analysis-input-v3")
        var observedKeys: Set<AnalysisInputFingerprintCache.Key> = []
        cache?.resetObservations()
        let encodedConfiguration = try JSONEncoder.cartographDefault(prettyPrinted: false)
            .encode(configuration)
        accumulator.addData(label: "configuration", data: encodedConfiguration)
        if let scope = reportScope {
            accumulator.addText("report-scope")
            for path in scope.files.sorted() {
                accumulator.addText(path)
                if let ranges = scope.changedLines[path] {
                    accumulator.addText("changed-lines")
                    for range in ranges.sorted(by: {
                        ($0.lowerBound, $0.upperBound) < ($1.lowerBound, $1.upperBound)
                    }) {
                        accumulator.addText(String(range.lowerBound))
                        accumulator.addText(String(range.upperBound))
                    }
                } else {
                    accumulator.addText("whole-file")
                }
            }
        } else {
            accumulator.addText("report-scope:none")
        }

        try addConfigurationFiles(to: &accumulator, cache: cache, observedKeys: &observedKeys)
        try addSourceFiles(to: &accumulator, cache: cache, observedKeys: &observedKeys)
        try addOptionalConfigurationInputs(to: &accumulator, cache: cache, observedKeys: &observedKeys)
        try addIndexUnits(to: &accumulator, cache: cache, observedKeys: &observedKeys)
        try addToolchain(to: &accumulator, cache: cache, observedKeys: &observedKeys)
        if let cache { cache.prune(keeping: observedKeys) }
        return accumulator.finalize()
    }

    private func addConfigurationFiles(
        to accumulator: inout FingerprintAccumulator,
        cache: AnalysisInputFingerprintCache?,
        observedKeys: inout Set<AnalysisInputFingerprintCache.Key>
    ) throws {
        for name in [Cartograph.defaultConfigurationFileName, ".cartograph.yaml"] {
            let path = (projectPath as NSString).appendingPathComponent(name)
            try addFile(
                path, label: "configuration-file", cache: cache, observedKeys: &observedKeys, to: &accumulator
            )
        }
    }

    private func addSourceFiles(
        to accumulator: inout FingerprintAccumulator,
        cache: AnalysisInputFingerprintCache?,
        observedKeys: inout Set<AnalysisInputFingerprintCache.Key>
    ) throws {
        let gitPaths = addGitSourceSelection(to: &accumulator)
        cache?.prepareInclusion(filter: configuration.pathFilter)
        // 탐색 결과를 열거 디렉터리 전체의 지문으로 묶어 둔다 — 구조가 그대로면
        // 다음 지문에서 글롭 대조·디렉터리 열거 없이 경로 목록을 재사용한다.
        let walked = walk(
            root: projectPath, filter: configuration.pathFilter, cache: cache,
            classify: { path in
                if let cached = cache?.inclusion(for: path) { return cached }
                let inclusion = Self.sourceInclusion(path, filter: configuration.pathFilter)
                cache?.storeInclusion(inclusion, for: path)
                return inclusion
            },
            shouldDescend: BuildArtifactDirectories.shouldDescend(into:)
        )
        let paths = walked.paths
        accumulator.addText("source-count:\(paths.count)")
        Self.addExternalLinks(walked.externalLinks, to: &accumulator)
        for path in walked.repositoryBoundaries { accumulator.addText("source-repository-boundary:\(path)") }
        // 범위 밖 파일은 내용을 읽지 않으므로 경로만 싣는다. 이런 파일이 없으면 아무것도 싣지 않아 지문이 그대로다.
        for candidate in Self.gitExcluded(walked.outsideScope, gitPaths: gitPaths) {
            accumulator.addText("git-excluded-outside-scope:\(candidate.path)")
            if candidate.isSymbolicLink { accumulator.addText(linkTarget(of: candidate.path)) }
        }
        for path in paths {
            // 내용이 같아도 소스 시각은 인덱스 신선도 결과에 영향을 준다.
            try addFile(path, label: "source-file", includeModificationDate: true, isDiscoveredInput: true,
                cache: cache, observedKeys: &observedKeys, to: &accumulator)
        }
    }

    /// Git 선택 결과를 묶어 ignore/info-exclude/tracked 상태 변화가 낡은 문맥을 재사용하지 못하게 한다.
    /// 전체 소스 walk는 기존 캐시를 쓰고, Git의 유한한 경로 목록만 새로 읽는다.
    ///
    /// 선택한 경로 전체를 돌려준다. 범위 밖 후보 중 Git 이 고르지 않은 것을 가려낼 때 쓴다. 선택하지 못했으면 nil 이다.
    private func addGitSourceSelection(to accumulator: inout FingerprintAccumulator) -> Set<String>? {
        let fileSystem = (environment.fileSystem as? CachedListingFileSystem)?.base ?? environment.fileSystem
        let selection = GitSourceSelection.select(fileSystem: fileSystem, projectPath: projectPath)
        guard let inventory = selection.inventory else {
            accumulator.addText("git-source-selection:unavailable")
            return nil
        }
        accumulator.addText("git-source-selection:available")
        for path in inventory.paths.sorted() where Self.isSourceInput(path, filter: configuration.pathFilter) {
            accumulator.addText("git-source-path:\(path)")
        }
        return inventory.paths
    }

    /// 범위 밖 후보 중 Git 목록에 없는 것(무시된 파일). Git 선택을 못 했으면 빈 목록이다.
    ///
    /// 한계의 `source-discovery-exclusions` 는 include/exclude 와 무관하게 Git 이 무시한 후보를 전부 세고, 그중
    /// 범위 밖 무시 소스는 따로 센다(`ProjectFileInventory`). 범위 안 경로만 지문에 실으면 범위 밖 무시 파일의 생성·삭제나
    /// 추적 해제가 세대를 바꾸지 못해, 세션이 낡은 개수와 경로를 계속 싣는다. 루트 아닌 저장소 경계 아래로 걸은
    /// 후보는 탐색이 이미 뺐다(`recursiveFiles(separatesNestedRepositories:)`). 범위 밖이어도 Git 목록에 있는 파일은
    /// 한계에 들어가지 않으므로 싣지 않는다 — 실으면 분석과 무관한 편집이 세션을 다시 준비시킨다. Git 선택이 실패하면
    /// 인벤토리도 무시 파일을 가려내지 않으므로 실을 것이 없다. 목록 대조는 지문마다 한다 — `git add -f` 처럼 작업
    /// 트리를 건드리지 않는 변화는 탐색 캐시를 그대로 둔다.
    private static func gitExcluded(
        _ outsideScope: [OutsideScopeCandidate], gitPaths: Set<String>?
    ) -> [OutsideScopeCandidate] {
        guard let gitPaths else { return [] }
        return outsideScope.filter { !gitPaths.contains($0.path) }
    }

    /// 범위 밖 무시 링크가 지금 가리키는 실제 경로. 대상이 없거나 일반 파일이 아니면 `missing` 이다.
    ///
    /// 무시 링크가 Git 이 고른 소스를 가리키면 범위 밖 무시 소스로 세지 않는다(`IgnoredSourceReferences.untrackedSources`).
    /// 재지정(`ln -sfn`)이나 대상 삭제는 링크 경로도 부모 디렉터리 지문도 바꾸지 않으므로, 대상을 싣지 않으면 그 개수가
    /// 바뀌어도 세대가 그대로다. 대상의 추적 여부는 대상 경로 쪽 항목(범위 안 Git 목록, 범위 밖 무시 경로)이 맡는다.
    private func linkTarget(of path: String) -> String {
        guard let stamp = environment.fileSystem.fingerprintStamp(at: path), stamp.isRegularFile else {
            return "git-excluded-outside-scope-link:missing"
        }
        return "git-excluded-outside-scope-link:\(stamp.resolvedPath)"
    }

    /// 세션 입력에 들어가는 소스·리소스 경로 판정.
    private static func isSourceInput(_ path: String, filter: PathFilter) -> Bool {
        isSourceCandidate(path) && filter.allows(path)
    }

    /// 탐색이 파일 하나를 어떻게 다루는지.
    ///
    /// 범위 밖 후보는 결과 목록에 넣지 않는다. 넣으면 같은 파일을 가리키는 두 이름 중 먼저 걸은 것만 남기는 탐색
    /// 규칙 때문에, 범위 밖 링크(`Link.generated.swift -> main.swift`)가 범위 안 원본을 목록에서 밀어내 그 내용이
    /// 지문에서 빠진다. 그래서 따로 모으고, 범위 안 목록은 이전과 같게 둔다.
    private static func sourceInclusion(_ path: String, filter: PathFilter) -> WalkInclusion {
        guard isSourceCandidate(path) else { return .skipped }
        return filter.allows(path) ? .listed : .outsideScope
    }

    /// 범위와 무관하게 소스·헤더·런타임 리소스인지. `ProjectFileInventory` 가 Git 목록과 대조하는 후보와 같은 집합이다.
    ///
    /// 리소스 판정(URL 생성)은 항목당 비싸므로 이름으로 먼저 좁힌다.
    /// 소스 접미사는 대소문자 구분 그대로, 리소스는 이름 게이트 뒤에 원래의 정밀
    /// 판정을 부른다 — `xcdatamodel` 밖의 일반 `contents` 는 계속 빠져야 한다.
    private static func isSourceCandidate(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        let ext = (path as NSString).pathExtension
        if ext == "swift" || ext == "m" || ext == "mm" || ext == "h"
            || name == ".swift" || name == ".m" || name == ".mm" || name == ".h" {
            return true
        }
        let lowerName = name.lowercased()
        let resourceCandidate = ext.lowercased() == "xib"
            || ext.lowercased() == "storyboard"
            || lowerName == ".xib" || lowerName == ".storyboard"
            || lowerName == "contents" || name == ".xccurrentversion"
        return resourceCandidate && RuntimeResourcePath.isSupported(path)
    }

    /// 이전 탐색 결과를 재사용하거나 새로 걷고 저장한다. 따라가지 않은 루트 밖 디렉터리 링크도 돌려준다.
    ///
    /// 소스 루트와 인덱스 유닛 루트가 같은 규칙을 쓴다 — 버려진 링크와 따라가지 않은 링크까지 지문으로
    /// 감시해야 재지정이 디렉터리 지문에 드러나지 않아도 다음 지문이 다시 걷는다.
    private func walk(
        root: String, filter: PathFilter?, cache: AnalysisInputFingerprintCache?,
        classify: (String) -> WalkInclusion, shouldDescend: (String) -> Bool
    ) -> WalkedFiles {
        let fileSystem = environment.fileSystem
        if let cached = cache?.walkedResult(root: root, filter: filter, fileSystem: fileSystem) { return cached }
        var walked: [String] = []
        var discardedLinks: [String] = []
        var externalLinks: [String] = []
        var outsideScope: [String] = []
        var descended: Set<String> = []
        // 소스 루트는 소스 발견처럼 루트가 아닌 저장소 경계 아래를 가린다. 그 아래 범위 밖 후보는 발견이 세지 않는다.
        let paths = fileSystem.recursiveFiles(
            under: root, separatesNestedRepositories: filter != nil,
            isIncluded: { path, insideNestedRepository in
                switch classify(path) {
                case .listed: return true
                case .outsideScope:
                    if !insideNestedRepository { outsideScope.append(path) }
                    return false
                case .skipped: return false
                }
            },
            shouldDescend: { path in
                guard shouldDescend(path) else { return false }
                descended.insert(path)
                return true
            },
            onDirectory: { walked.append($0) }, onDiscardedLink: { discardedLinks.append($0) },
            onExternalDirectoryLink: { externalLinks.append($0) }
        )
        let markers = filter == nil ? (paths: [String](), links: [String]())
            : repositoryMarkers(in: walked, cache: cache)
        let unwalked = filter == nil ? [] : unwalkedEntries(descended: descended, walked: walked)
        let boundaries = Array(Set(markers.paths + unwalked.filter(\.markerExists).map(\.marker))).sorted()
        // 같은 실제 디렉터리를 두 길로 걸으면 같은 철자가 두 번 모인다.
        let candidates = outsideScopeCandidates(Array(Set(outsideScope)).sorted())
        cache?.storeWalk(
            root: root, filter: filter, directories: walked, discardedLinks: discardedLinks,
            externalLinks: externalLinks, repositoryBoundaries: boundaries,
            repositoryBoundaryLinks: markers.links, result: paths, outsideScope: candidates,
            linkKinds: linkKinds(in: walked, cache: cache), unwalkedEntries: unwalked, fileSystem: fileSystem
        )
        return WalkedFiles(paths: paths, outsideScope: candidates, externalLinks: externalLinks,
            repositoryBoundaries: boundaries)
    }

    /// 탐색이 내려가기로 했지만 걷지 않은 디렉터리 항목마다 대상 지문과 `.git` 경로·유무(경로 정렬).
    ///
    /// 소스 발견은 디렉터리 항목마다 `.git` 이 있는지 먼저 보고, 있으면 그 항목 경로를 저장소로 세고 내려가지 않는다
    /// (`ProjectFileInventory`). 지문 탐색은 걸은 디렉터리의 목록에서만 `.git` 을 찾으므로 걷지 않은 항목 — 이미 걸은 실제
    /// 디렉터리를 가리키는 항목(`App/LibLink -> ../Vendor/Lib`)과 루트 밖 디렉터리 링크 — 아래의 `.git` 은 보지 못했다. 그래서
    /// 그런 링크를 새로 만들거나 루트 밖 대상의 `.git` 이 사라져도 발견의 개수는 바뀌는데 세대는 그대로였다. 걷지 않은 항목은
    /// 그런 링크(와 링크가 먼저 걸은 원래 디렉터리)뿐이라 수가 적다. 중첩 저장소 안의 항목도 포함한다 — 발견은 그 안을 걷지
    /// 않으므로 필요 없는 새 세대를 만들 수 있지만, 걸은 디렉터리의 `.git` 도 이미 그렇게 싣는다. 대상 지문은 링크가 바깥
    /// 홉(`App/L -> /outside/hop`)을 거쳐 재지정되는 것을 잡는다.
    private func unwalkedEntries(descended: Set<String>, walked: [String]) -> [UnwalkedEntryProbe] {
        let fileSystem = environment.fileSystem
        return descended.subtracting(walked).sorted().map { entry in
            let marker = entry + "/.git"
            return UnwalkedEntryProbe(entry: entry, entryStamp: fileSystem.directoryListingStamp(at: entry),
                marker: marker, markerExists: fileSystem.repositoryMarkerExists(at: marker))
        }
    }

    /// 방금 걸은 디렉터리의 목록에 든 디렉터리 아닌 링크와 그 종류(경로 정렬). 세션 캐시가 없으면 빈 목록이다.
    ///
    /// 링크 대상의 종류가 바뀌어도 걸은 디렉터리의 지문은 그대로다. 그래서 대상이 탐색이 걷지 않는 곳(`.build`, 루트 밖, 다른
    /// 범위 밖 디렉터리)에서 생기거나 디렉터리로 바뀌면 소스 발견은 그 링크나 그 아래를 세는데 지문은 이전 탐색을 재사용했다 —
    /// 범위 밖 무시 링크와 범위 안 링크 모두 그랬다. 디렉터리 링크는 걸었으면 자기 목록 지문이, 걷지 않았으면 걷지 않은
    /// 항목 기록이나 루트 밖 링크 지문이 맡는다(이름으로 가지치기한 링크는 종류와 무관하게 걷지 않는다). 종류는 목록이 적은
    /// 그대로 남겨, 탐색과 기록 사이의 변화도 다음 지문이 본다.
    /// 캐시 없는 지문은 매번 새로 걸으므로 확인할 것이 없다.
    private func linkKinds(in directories: [String], cache: AnalysisInputFingerprintCache?) -> [LinkKindProbe] {
        guard let cache else { return [] }
        var kinds: [String: EntryKind] = [:]
        for directory in directories {
            for entry in cache.observedEntries(at: directory) ?? [] where entry.isSymbolicLink && !entry.isDirectory {
                kinds[entry.path] = entry.listedKind
            }
        }
        return kinds.keys.sorted().map { LinkKindProbe(path: $0, kind: kinds[$0] ?? .other) }
    }

    /// 범위 밖 후보마다 항목 자체가 심볼릭 링크인지 붙인다. 탐색을 새로 할 때만 부른다.
    ///
    /// 세션 캐시가 있으면 방금 탐색이 읽은 디렉터리 목록을 다시 쓴다(디렉터리마다 지문 확인 stat 하나). 캐시가 없으면
    /// 후보가 있는 디렉터리를 한 번씩 다시 읽는다. 목록에서 찾지 못한 항목은 링크로 다룬다 — 대상을 한 번 더 푸는
    /// 비용뿐이고, 링크를 놓치면 재지정을 못 본다.
    private func outsideScopeCandidates(_ paths: [String]) -> [OutsideScopeCandidate] {
        var linksByDirectory: [String: [String: Bool]] = [:]
        var candidates: [OutsideScopeCandidate] = []
        for path in paths {
            let directory = (path as NSString).deletingLastPathComponent
            if linksByDirectory[directory] == nil {
                let entries = (try? environment.fileSystem.directoryEntries(at: directory)) ?? []
                linksByDirectory[directory] = Dictionary(
                    entries.map { ($0.path, $0.isSymbolicLink) }, uniquingKeysWith: { $0 || $1 })
            }
            candidates.append(OutsideScopeCandidate(
                path: path, isSymbolicLink: linksByDirectory[directory]?[path] ?? true))
        }
        return candidates
    }

    /// 캐시된 디렉터리 항목에서 경계를 얻는다. warm 조회는 walk 결과와 경계 목록을 함께 재사용한다.
    ///
    /// 경계는 걸은 철자(`<디렉터리>/.git`)로 적는다. 소스 발견도 디렉터리 항목 경로로 세고, 캐시 없는 지문(아래 분기)도 그렇게
    /// 적는다. 링크로 걸은 디렉터리의 목록은 항목을 실제 경로로 적으므로(`LocalFileSystem.directoryEntries`) 항목 철자를 쓰면
    /// 원래 디렉터리보다 먼저 걸은 저장소 루트 링크(`Zlink -> Vendor/Lib`)가 `Vendor/Lib/.git` 으로 적혀 링크를 새로 만들어도
    /// 세대가 그대로였다.
    private func repositoryMarkers(
        in directories: [String], cache: AnalysisInputFingerprintCache?
    ) -> (paths: [String], links: [String]) {
        var paths: [String] = []
        var links: [String] = []
        for directory in directories {
            if let entries = cache?.observedEntries(at: directory) {
                let marker = directory + "/.git"
                for entry in entries where (entry.path as NSString).lastPathComponent == ".git" {
                    // 끊어진 .git 링크도 감시해야 대상 생성이 부모 stamp 없이 경계를 만들지 못한다.
                    if entry.isSymbolicLink {
                        links.append(entry.path)
                        if environment.fileSystem.repositoryMarkerExists(at: entry.path) { paths.append(marker) }
                    } else if entry.isRegularFile || entry.isDirectory { paths.append(marker) }
                }
            } else {
                let path = directory + "/.git"
                if environment.fileSystem.fileExists(at: path) || environment.fileSystem.directoryExists(at: path) {
                    paths.append(path)
                }
            }
        }
        // 같은 실제 디렉터리를 경계 안팎 두 길로 걸으면 같은 디렉터리가 두 번 나온다.
        return (Array(Set(paths)).sorted(), Array(Set(links)).sorted())
    }

    /// 따라가지 않은 루트 밖 디렉터리 링크를 지문에 싣는다. 링크가 없으면 아무것도 싣지 않아 지문이 그대로다.
    ///
    /// 링크가 이미 본 루트 안 디렉터리로 재지정되면 탐색한 파일 목록은 같아도 한계 목록은 달라진다. 세대가
    /// 그 변화를 따라가야 세션이 사라진 링크의 한계를 계속 싣지 않는다.
    private static func addExternalLinks(_ links: [String], to accumulator: inout FingerprintAccumulator) {
        for link in links.sorted() {
            accumulator.addText("external-directory-link:\(link)")
        }
    }

    private func addOptionalConfigurationInputs(
        to accumulator: inout FingerprintAccumulator,
        cache: AnalysisInputFingerprintCache?,
        observedKeys: inout Set<AnalysisInputFingerprintCache.Key>
    ) throws {
        let baseline = configuration.baselinePath ?? Cartograph.defaultBaselineFileName
        try addFile(
            resolvedPath(baseline), label: "baseline", cache: cache, observedKeys: &observedKeys, to: &accumulator
        )
        if let external = configuration.externalRetentionsPath {
            try addFile(
                resolvedPath(external), label: "external-retentions", cache: cache,
                observedKeys: &observedKeys, to: &accumulator
            )
        } else {
            accumulator.addText("external-retentions:none")
        }
    }

    private func addIndexUnits(
        to accumulator: inout FingerprintAccumulator,
        cache: AnalysisInputFingerprintCache?,
        observedKeys: inout Set<AnalysisInputFingerprintCache.Key>
    ) throws {
        let stores = indexStorePaths()
        guard !stores.isEmpty else {
            accumulator.addText("index-store:none")
            return
        }
        let fileSystem = environment.fileSystem
        for store in stores.sorted() {
            if let metadata = SwiftPMModuleCoverage.descriptionPath(storePath: store, projectPath: projectPath,
                                                                    fileSystem: fileSystem) {
                try addFile(metadata, label: "swiftpm-build-description", includeModificationDate: true,
                    isDiscoveredInput: true, maximumBytes: SwiftPMModuleCoverage.maximumBytes,
                    cache: cache, observedKeys: &observedKeys, to: &accumulator)
            }
            for suffix in ["/v5/units", "/units"] {
                let root = store + suffix
                accumulator.addText("index-unit-root:\(root):\(fileSystem.directoryExists(at: root))")
                if let modified = fileSystem.modificationDate(at: root) {
                    accumulator.addText("index-unit-root-modified:\(modified.timeIntervalSinceReferenceDate)")
                } else {
                    accumulator.addText("index-unit-root-modified:unknown")
                }
                let walked = walk(
                    root: root, filter: nil, cache: cache, classify: { _ in .listed }, shouldDescend: { _ in true }
                )
                accumulator.addText("index-unit-count:\(walked.paths.count)")
                Self.addExternalLinks(walked.externalLinks, to: &accumulator)
                for path in walked.paths {
                    // 유닛 이름은 컴파일러가 출력 오브젝트 이름으로 짓는다. 파일별 컴파일에서
                    // `Config/.env.swift` 의 유닛은 `.env.o-<hash>` 가 되므로 탐색 입력처럼 다룬다.
                    try addFile(
                        path, label: "index-unit", includeModificationDate: true, isDiscoveredInput: true,
                        cache: cache, observedKeys: &observedKeys, to: &accumulator
                    )
                }
            }
        }
    }

    private func addToolchain(
        to accumulator: inout FingerprintAccumulator,
        cache: AnalysisInputFingerprintCache?,
        observedKeys: inout Set<AnalysisInputFingerprintCache.Key>
    ) throws {
        guard environment.indexProviderOverride == nil else {
            accumulator.addText("index-library:injected-provider")
            return
        }
        let locator = IndexStoreLocator(fileSystem: environment.fileSystem)
        guard let library = try? locator.locateLibrary(
            explicitPath: nil,
            developerDirectory: environment.developerDirectory
        ) else {
            accumulator.addText("index-library:unavailable")
            return
        }
        try addFile(library, label: "index-library", includeModificationDate: true,
            cache: cache, observedKeys: &observedKeys, to: &accumulator)
    }

    private func indexStorePaths() -> [String] {
        if let explicit = configuration.indexStorePath { return [explicit] }
        guard environment.indexProviderOverride == nil else { return [] }
        let locator = IndexStoreLocator(fileSystem: environment.fileSystem)
        return (try? locator.locate(
            explicitPath: nil,
            projectPath: projectPath,
            derivedDataPath: configuration.derivedDataPath ?? environment.derivedDataPath
        )).map { [$0] } ?? []
    }

    private func resolvedPath(_ path: String) -> String {
        guard !path.hasPrefix("/") else { return path }
        return (projectPath as NSString).appendingPathComponent(path)
    }

    /// 입력 하나의 기여를 싣는다.
    ///
    /// `isDiscoveredInput` 은 탐색으로 모은 소스·리소스와 인덱스 유닛이다. 설정으로 지정한 입력이 비밀 자료처럼
    /// 보이면 조용히 빠지지 않게 거부하지만, 탐색 입력은 파일 이름 하나로 세션 전체가 막히지 않게 내용만 읽지
    /// 않는다. 유닛 이름은 사용자가 고를 수 없으므로 "비밀이 아닌 경로를 설정하라"는 안내를 따를 수 없다.
    private func addFile(
        _ path: String,
        label: String,
        includeModificationDate: Bool = false,
        isDiscoveredInput: Bool = false,
        maximumBytes: Int? = nil,
        cache: AnalysisInputFingerprintCache?,
        observedKeys: inout Set<AnalysisInputFingerprintCache.Key>,
        to accumulator: inout FingerprintAccumulator
    ) throws {
        let cacheKey = AnalysisInputFingerprintCache.Key(
            label: maximumBytes.map { label + ":bounded-\($0)" } ?? label,
            path: path, stampsModificationDate: includeModificationDate
        )
        observedKeys.insert(cacheKey)
        let fileSystem = environment.fileSystem
        // 파일마다 한 번의 stat 으로 실제 경로·수정 시각·캐시 비교 상태를 모두 얻는다.
        // 요청마다 수백 입력을 다시 검증하는 세션 지문에서 항목당 syscall 수가 지배적이다.
        let stamp = fileSystem.fingerprintStamp(at: path)
        // 스탬프가 그대로면 경로·해결 철자·내용·시각이 전부 같다. 저장 시 이미 민감
        // 이름 판정과 부호화를 마쳤으므로 히트 경로는 결과 바이트만 재생한다.
        if let cache, let stamp, let entry = cache.entry(for: cacheKey), entry.stamp == stamp {
            accumulator.appendEncoded(entry.encoded)
            return
        }
        var contribution = FingerprintContribution()
        contribution.addText("\(label):\(path)")
        let resolvedPath = stamp?.resolvedPath ?? (try? fileSystem.realPath(at: path)) ?? path
        let isSensitive = Self.isSensitive(path) || Self.isSensitive(resolvedPath)
        guard !isSensitive || isDiscoveredInput else { throw AnalysisSessionError.sensitiveInput }
        let missing = stamp.map { !$0.isRegularFile } ?? !fileSystem.fileExists(at: path)
        // 디렉터리·끊어진 링크·FIFO 같은 비정규 입력은 읽지 않는다. stamp 를 주지
        // 않는 구현은 예전처럼 존재 여부로만 판정한다.
        guard !missing else {
            contribution.addText("missing")
            accumulator.appendEncoded(contribution.data)
            cache?.store(encoded: contribution.data, stamp: nil, for: cacheKey)
            return
        }
        if includeModificationDate {
            // 내용이 같아도 소스 시각은 인덱스 신선도 결과에 영향을 주므로 별도로 싣는다.
            let modified = stamp.map {
                Date(timeIntervalSince1970:
                    Double($0.modificationSeconds) + Double($0.modificationNanoseconds) / 1e9)
            } ?? fileSystem.modificationDate(at: path)
            contribution.addText(
                modified.map { "modified:\($0.timeIntervalSinceReferenceDate)" } ?? "modified:unknown"
            )
        }
        if isSensitive {
            Self.addSensitiveStamp(stamp, to: &contribution)
            accumulator.appendEncoded(contribution.data)
            cache?.store(encoded: contribution.data, stamp: stamp, for: cacheKey)
            return
        }
        if let maximumBytes, let stamp, stamp.size > UInt64(maximumBytes) {
            // parser가 읽지 않는 대형 metadata를 세션 준비가 전부 읽어서도 안 된다.
            contribution.addText("oversize-skipped:\(maximumBytes):\(stamp.device):\(stamp.inode):\(stamp.size)"
                + ":\(stamp.changeSeconds).\(stamp.changeNanoseconds):\(stamp.mode)")
            accumulator.appendEncoded(contribution.data)
            cache?.store(encoded: contribution.data, stamp: stamp, for: cacheKey)
            return
        }
        guard let digest = try? contentDigest(at: path, maximumBytes: maximumBytes) else {
            contribution.addText("unreadable")
            accumulator.appendEncoded(contribution.data)
            cache?.store(encoded: contribution.data, stamp: stamp, for: cacheKey)
            return
        }
        // 캐시가 없는 경로도 원문 대신 digest 를 싣는다. 원문을 실으려면 파일 전체를 메모리에 올려야 한다.
        contribution.addData(label: "content-digest", data: digest)
        accumulator.appendEncoded(contribution.data)
        cache?.store(encoded: contribution.data, stamp: stamp, for: cacheKey)
    }

    /// 입력 내용의 SHA-256. 조각 읽기를 지원하는 파일 시스템은 1 MiB 씩 해시해 메모리를 조각 크기로 묶는다.
    private func contentDigest(at path: String, maximumBytes: Int? = nil) throws -> Data {
        let fileSystem = environment.fileSystem
        if let maximumBytes {
            // stamp를 못 얻거나 읽기 사이 파일이 커져도 상한+1보다 더 읽지 않는다.
            return Data(SHA256.hash(data: try fileSystem.readData(at: path, maximumBytes: maximumBytes)))
        }
        guard let chunked = fileSystem as? any ChunkedFileReading else {
            return Data(SHA256.hash(data: try fileSystem.readData(at: path)))
        }
        var hasher = SHA256()
        try chunked.readChunks(at: path, chunkSize: 1_048_576) { hasher.update(data: $0) }
        return Data(hasher.finalize())
    }

    /// 내용을 읽지 않은 비밀 이름 탐색 입력의 기여.
    ///
    /// 내용을 쓰면 ctime 이 늘 바뀌므로 stat 상태만으로도 편집이 지문에 드러난다. 링크 재지정은
    /// 장치·inode 로 드러난다. 스탬프를 주지 않는 파일 시스템에서는 앞에 실은 수정 시각만 남는다.
    private static func addSensitiveStamp(
        _ stamp: FileFingerprintStamp?, to contribution: inout FingerprintContribution
    ) {
        contribution.addText("sensitive-skipped")
        guard let stamp else {
            contribution.addText("stamp:unknown")
            return
        }
        contribution.addText(
            "stamp:\(stamp.device):\(stamp.inode):\(stamp.size)"
                + ":\(stamp.modificationSeconds).\(stamp.modificationNanoseconds)"
                + ":\(stamp.changeSeconds).\(stamp.changeNanoseconds)"
        )
    }

    fileprivate static func isSensitive(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        let knownCredentialNames: Set<String> = [
            ".env", "auth.json", "auth.plist",
            "credentials.json", "credentials.plist", "secrets.json", "secrets.plist",
            "secrets.yml", "secrets.yaml",
        ]
        return knownCredentialNames.contains(name)
            || name.hasPrefix(".env.")
            || [".pem", ".key", ".p12", ".p8", ".mobileprovision"].contains {
                name.hasSuffix($0)
            }
    }
}

private struct FingerprintAccumulator {
    private var hasher = SHA256()

    mutating func addText(_ value: String) {
        addBytes(Data(value.utf8))
    }

    mutating func addData(label: String, data: Data) {
        addText(label)
        addBytes(data)
    }

    /// 이미 길이-접두사로 프레임된 기여 바이트를 그대로 해시에 넣는다.
    ///
    /// 캐시된 입력의 재생에 쓴다 — 프레임 형식은 `FingerprintContribution` 이 만든다.
    mutating func appendEncoded(_ data: Data) {
        hasher.update(data: data)
    }

    private mutating func addBytes(_ data: Data) {
        var length = UInt64(data.count).bigEndian
        let prefix = withUnsafeBytes(of: &length) { Data($0) }
        hasher.update(data: prefix)
        hasher.update(data: data)
    }

    mutating func finalize() -> String {
        hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// 지문 입력 하나가 기여하는 바이트열을 `FingerprintAccumulator` 와 같은
/// 길이-접두사 프레이밍으로 만든다.
///
/// 스탬프가 그대로인 입력은 요청마다 민감 이름 판정·문자열 부호화·내용 읽기를
/// 되풀이할 필요가 없다. 저장 시 한 번 만든 이 열을 히트 때 그대로 재생한다.
private struct FingerprintContribution {
    private(set) var data = Data()

    mutating func addText(_ value: String) {
        addBytes(Data(value.utf8))
    }

    mutating func addData(label: String, data: Data) {
        addText(label)
        addBytes(data)
    }

    private mutating func addBytes(_ bytes: Data) {
        var length = UInt64(bytes.count).bigEndian
        withUnsafeBytes(of: &length) { data.append(contentsOf: $0) }
        data.append(bytes)
    }
}
