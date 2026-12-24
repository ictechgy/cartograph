import CartographCore
import Foundation
import IndexStoreDB

/// IndexStoreDB 로 실제 인덱스를 읽어 스냅샷을 만든다.
///
/// 도구에서 유일하게 외부 상태(디스크의 인덱스 스토어)에 의존하는 지점이다.
/// 변환 규칙은 `IndexStoreMapping` 에 순수 함수로 빼 두었기 때문에,
/// 여기 남은 책임은 "열고, 파일을 훑고, 모으는 것" 뿐이다.
public struct IndexStoreProvider: IndexProviding {
    /// 인덱스 스토어를 읽는 구현을 선택한다.
    public enum ReaderMode: Sendable, Equatable {
        /// IndexStoreDB 판독기 캐시를 사용하는 기존 구현이다.
        case databaseBacked
        /// 원본 IndexStore 유닛과 레코드를 직접 읽는다.
        case raw
    }

    public struct Configuration: Sendable, Equatable {
        /// 컴파일러가 인덱스를 기록한 디렉터리.
        public var storePath: String
        /// IndexStoreDB 가 만들 LMDB 캐시 위치. `readerMode == .databaseBacked`일 때만 사용한다.
        public var databasePath: String
        /// libIndexStore 동적 라이브러리 경로.
        public var libraryPath: String
        /// 소스 파일을 찾기 시작할 디렉터리들.
        public var sourceRoots: [String]
        /// 선언 목록을 파일로 미리 좁혀도 삭제·헤더 의존 경로를 추적할 원래 범위. nil이면 sourceRoots를 쓴다.
        public var dependencyRoots: [String]?
        public var pathFilter: PathFilter
        /// SDK 등 외부 심볼도 정점 후보로 수집할지 여부.
        public var includeExternalSymbols: Bool
        /// Clang 구현과 범위 안의 프로젝트 헤더 레코드를 그래프·브리지 식별자에 포함한다.
        public var includeObjectiveCSources: Bool
        /// 값 흐름과 명시적 그래프 투영에서 재귀 호출의 실제 USR을 잃지 않도록 자기 참조를 보존한다.
        public var includeSelfReferences: Bool
        /// 원본 인덱스를 직접 읽을지, 기존 IndexStoreDB 캐시를 사용할지 선택한다.
        public var readerMode: ReaderMode

        public init(
            storePath: String,
            databasePath: String,
            libraryPath: String,
            sourceRoots: [String],
            pathFilter: PathFilter = .passthrough,
            includeExternalSymbols: Bool = false,
            includeObjectiveCSources: Bool = false,
            includeSelfReferences: Bool = false,
            readerMode: ReaderMode = .databaseBacked,
            dependencyRoots: [String]? = nil
        ) {
            self.storePath = storePath
            self.databasePath = databasePath
            self.libraryPath = libraryPath
            self.sourceRoots = sourceRoots
            self.dependencyRoots = dependencyRoots
            self.pathFilter = pathFilter
            self.includeExternalSymbols = includeExternalSymbols
            self.includeObjectiveCSources = includeObjectiveCSources
            self.includeSelfReferences = includeSelfReferences
            self.readerMode = readerMode
        }
    }

    private let configuration: Configuration
    private let fileSystem: any FileSystem

    public init(configuration: Configuration, fileSystem: any FileSystem = LocalFileSystem()) {
        self.configuration = configuration
        self.fileSystem = fileSystem
    }

    /// 동기 호출자를 위한 읽기. macOS 14의 async task에서는 `loadSnapshotAsync()`를 사용한다.
    public func loadSnapshot() throws -> IndexSnapshot {
        if configuration.readerMode == .raw {
            return try readRawSnapshot()
        }
        // 실제 디스크 DB에만 프로세스 간 잠금을 쓴다. 주입된 파일 시스템은
        // 호스트 파일 시스템을 건드리지 않아야 한다.
        let lease: ReaderDatabaseLease?
        do {
            lease = fileSystem is LocalFileSystem
                ? try ReaderDatabaseLease(parent: (configuration.databasePath as NSString).deletingLastPathComponent)
                : nil
        } catch {
            throw CartographError.indexStoreUnreadable(path: configuration.storePath,
                underlying: "Could not lock the reader cache: \(error). Check cache directory permissions.")
        }
        return try withExtendedLifetime(lease) { try readSnapshot() }
    }

    /// 지원하는 모든 OS에서 cooperative executor를 막지 않고 같은 스냅샷을 읽는다.
    ///
    /// 디스크 읽기와 DB lease는 dispatch 작업이 소유한다. 취소는 읽기가 반환한 뒤 전달되며,
    /// 진행 중인 C 인덱스 읽기를 강제 중단하거나 부분 스냅샷을 반환하지 않는다.
    public func loadSnapshotAsync() async throws -> IndexSnapshot {
        try Task.checkCancellation()
        let snapshot: IndexSnapshot = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try self.loadSnapshot() })
            }
        }
        try Task.checkCancellation()
        return snapshot
    }

    private func readRawSnapshot() throws -> IndexSnapshot {
        let paths = sourceFilePaths()
        let result: RawReadResult
        do {
            result = try RawIndexStoreReader(
                storePath: configuration.storePath,
                libraryPath: configuration.libraryPath,
                fileSystem: fileSystem
            ).read(in: Set(paths), trackedSourcePath: trackedSourcePathPredicate(),
                includeProjectHeaderRecords: configuration.includeObjectiveCSources)
        } catch let error as CartographError {
            throw error
        } catch {
            throw CartographError.indexStoreUnreadable(
                path: configuration.storePath,
                underlying: "Could not read all compiler contexts from the index store: \(error)"
            )
        }
        var snapshot = Self.snapshot(from: result.occurrences,
                                     includeExternalSymbols: configuration.includeExternalSymbols,
                                     includeSelfReferences: configuration.includeSelfReferences)
        snapshot.indexedFileDates = result.indexedFileDates
        snapshot.oldestIndexedFileDates = result.oldestIndexedFileDates
        snapshot.admittedHeaderPaths = result.admittedHeaderPaths
        snapshot.sourceRecordAdmissions = result.sourceRecordAdmissions
        return snapshot
    }

    private func readSnapshot() throws -> IndexSnapshot {
        let database = try openDatabase()
        let paths = sourceFilePaths()
        let result: RawReadResult
        do {
            result = try RawIndexStoreReader(
                storePath: configuration.storePath,
                libraryPath: configuration.libraryPath,
                fileSystem: fileSystem
            ).read(in: Set(paths), trackedSourcePath: trackedSourcePathPredicate(),
                includeProjectHeaderRecords: configuration.includeObjectiveCSources)
        } catch {
            throw CartographError.indexStoreUnreadable(
                path: configuration.storePath,
                underlying: "Could not read all compiler contexts from the index store: \(error)"
            )
        }
        var snapshot = Self.snapshot(
            from: result.occurrences,
            includeExternalSymbols: configuration.includeExternalSymbols,
            includeSelfReferences: configuration.includeSelfReferences
        )
        snapshot.indexedFileDates = Dictionary(paths.compactMap { path in
            database.dateOfLatestUnitFor(filePath: path).map {
                ((try? fileSystem.realPath(at: path)) ?? fileSystem.canonicalPath(path), $0)
            }
        }, uniquingKeysWith: max).merging(result.indexedFileDates, uniquingKeysWith: max)
        snapshot.oldestIndexedFileDates = result.oldestIndexedFileDates
        snapshot.admittedHeaderPaths = result.admittedHeaderPaths
        snapshot.sourceRecordAdmissions = result.sourceRecordAdmissions
        return snapshot
    }

    /// 선언 탐색과 별개로 인덱스에 남은 범위 안의 의존 경로를 추적한다. 외부·빌드 산출물은 노출하지 않는다.
    func trackedSourcePathPredicate() -> (String) -> Bool {
        let suffixes = configuration.includeObjectiveCSources ? [".swift", ".m", ".mm", ".h"] : [".swift"]
        let roots = (configuration.dependencyRoots ?? configuration.sourceRoots).map {
            RawIndexStoreReader.sourceLocationPath(fileSystem.canonicalPath($0), fileSystem: fileSystem)
        }
        return { path in
            let canonical = RawIndexStoreReader.sourceLocationPath(
                fileSystem.canonicalPath(path), fileSystem: fileSystem)
            guard suffixes.contains(where: canonical.hasSuffix), configuration.pathFilter.allows(canonical) else {
                return false
            }
            return roots.contains { normalized in
                if canonical == normalized { return true }
                let prefix = normalized.hasSuffix("/") ? normalized : normalized + "/"
                guard canonical.hasPrefix(prefix) else { return false }
                let relative = String(canonical.dropFirst(prefix.count))
                return relative.split(separator: "/").dropLast().allSatisfy {
                    BuildArtifactDirectories.shouldDescend(into: String($0))
                }
            }
        }
    }

    /// 분석 대상 Swift 소스 파일 목록.
    ///
    /// 빌드 산출물과 체크아웃된 의존성 디렉터리에는 아예 들어가지 않는다.
    /// 큰 저장소에서는 이 가지치기만으로 탐색 시간이 몇 배 차이가 난다.
    func sourceFilePaths() -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for root in configuration.sourceRoots {
            let files = fileSystem.recursiveFiles(
                under: root,
                isIncluded: { path in
                    let extensions = configuration.includeObjectiveCSources ? [".swift", ".m", ".mm"] : [".swift"]
                    return extensions.contains(where: path.hasSuffix) && configuration.pathFilter.allows(path)
                },
                shouldDescend: BuildArtifactDirectories.shouldDescend(into:)
            )
            for file in files where seen.insert(file).inserted {
                result.append(file)
            }
        }
        return result.sorted()
    }

    /// 발생 목록을 스냅샷으로 접는다.
    ///
    /// 같은 USR 의 선언이 여러 번 나타나면(부분 선언, 여러 타깃에서의 재컴파일)
    /// 먼저 만난 것을 대표로 삼고 정렬로 결정성을 지킨다.
    static func snapshot(
        from occurrences: [SymbolOccurrence],
        includeExternalSymbols: Bool,
        includeSelfReferences: Bool = false
    ) -> IndexSnapshot {
        var symbolsByUSR: [String: IndexedSymbol] = [:]
        var definedUSRs: Set<String> = []
        var parametersByUSR: [String: IndexedParameter] = [:]
        var references: [IndexedReference] = []
        // 미사용 import 질의의 재료 — 파일이 참조한 선언의 모듈 귀속.
        // `c:`/`e:` USR처럼 모듈을 담지 않는 대상은 선언 사전이 완성된 뒤에 푼다.
        var moduleUsages = FileModuleUsageCollector()
        // 관계 없이 기록된 참조와, 그것을 붙일 후보가 되는 정의 위치들.
        // 대상 종류는 발생이 직접 답게 싣는다 — 사전에 없는 그래프 밖 대상도 구분해야 한다.
        var unattributed: [UnattributedReference] = []
        var definitionSites: [String: [DefinitionSite]] = [:]
        var conformanceAliases: [SymbolOccurrence] = []
        var implicitBaseOwners: [OccurrenceSite: Set<String>] = [:]
        let referencedMacros = Set(occurrences.filter {
            $0.symbol.kind == .macro && $0.roles.contains(.reference)
        }.map { $0.symbol.usr })
        // Swift USR의 첫 모듈은 확장 대상의 모듈일 수 있다. 선언 발생을 먼저 모아
        // Int/외부 타입에 추가한 멤버의 실제 선언 모듈도 사용 근거로 남긴다.
        var declarationModules: [String: Set<String>] = [:]
        for occurrence in occurrences
        where occurrence.roles.contains(.definition) || occurrence.roles.contains(.declaration) {
            if !occurrence.location.moduleName.isEmpty {
                declarationModules[occurrence.symbol.usr, default: []].insert(occurrence.location.moduleName)
            }
        }

        for occurrence in occurrences {
            if var symbol = IndexStoreMapping.indexedSymbol(from: occurrence) {
                if referencedMacros.contains(symbol.usr) { symbol.attributes.insert(.compileTimeReference) }
                let isDefinition = occurrence.roles.contains(.definition)
                if let existing = symbolsByUSR[symbol.usr] {
                    // 정의의 위치를 우선한다. 선언만 있는 발생의 줄 번호로는
                    // 구문 정보를 붙일 때 엉뚱한 자리를 짚는다.
                    let base = isDefinition && !definedUSRs.contains(symbol.usr) ? symbol : existing
                    symbolsByUSR[symbol.usr] = IndexedSymbol(
                        usr: base.usr,
                        name: base.name,
                        kind: base.kind,
                        module: base.module,
                        location: base.location,
                        // 같은 심볼이라도 부모 정보가 붙은 발생이 더 쓸모 있다.
                        parentUSR: existing.parentUSR ?? symbol.parentUSR,
                        isExternal: base.isExternal,
                        accessibility: base.accessibility,
                        attributes: existing.attributes.union(symbol.attributes),
                        compilerUnitTest: existing.compilerUnitTest == true || symbol.compilerUnitTest == true
                            ? true : (existing.compilerUnitTest ?? symbol.compilerUnitTest)
                    )
                } else {
                    symbolsByUSR[symbol.usr] = symbol
                }
                if isDefinition { definedUSRs.insert(symbol.usr) }
            }
            if let parameter = IndexStoreMapping.indexedParameter(from: occurrence),
               parametersByUSR[parameter.usr] == nil {
                parametersByUSR[parameter.usr] = parameter
            }
            let occurrenceReferences = IndexStoreMapping.references(from: occurrence, includeSelfReferences: includeSelfReferences)
            references.append(contentsOf: occurrenceReferences)

            let location = IndexStoreMapping.sourceLocation(occurrence.location)
            if occurrence.roles.contains(.reference), occurrence.roles.contains(.implicit) {
                for relation in occurrence.relations where relation.roles.contains(.baseOf) {
                    implicitBaseOwners[OccurrenceSite(occurrence), default: []].insert(relation.symbol.usr)
                }
            }
            if occurrence.roles.contains(.definition) {
                definitionSites[location.path, default: []].append((
                    usr: occurrence.symbol.usr,
                    location: location,
                    module: occurrence.location.moduleName
                ))
            } else if occurrenceReferences.isEmpty, !IndexStoreMapping.hasOwningDeclaration(occurrence),
                      occurrence.roles.contains(.reference), !occurrence.roles.contains(.implicit) {
                // 소유자가 자기 자신이라 버린 참조는 소유자를 모르는 참조가 아니다.
                // 암시적 발생은 매크로가 펼친 코드다. 위치가 사용자가 쓴 자리가 아니라
                // 속성 줄이라, 위치로 소유자를 찾으면 앞 선언에 붙는다.
                unattributed.append((
                    usr: occurrence.symbol.usr,
                    location: location,
                    targetKind: IndexStoreMapping.symbolKind(
                        occurrence.symbol.kind, subKind: occurrence.symbol.subKind),
                    module: occurrence.location.moduleName
                ))
                if occurrence.symbol.kind == .typealias, occurrence.symbol.subKind == .none {
                    conformanceAliases.append(occurrence)
                }
            }

            // 최상위 문장이 실제로 참조를 만들었을 때만 가상 심볼을 세운다. 가상 USR 은 접두사로 시작하므로
            // 그런 참조가 있을 때만 경로를 이어 붙여 조회한다. 발생마다 문자열을 만들던 비용을 없앤다.
            if occurrenceReferences.contains(where: {
                $0.sourceUSR.hasPrefix(IndexStoreMapping.topLevelCodeUSRPrefix)
            }) {
                let topLevelUSR = IndexStoreMapping.topLevelCodeUSR(forFile: occurrence.location.path)
                if symbolsByUSR[topLevelUSR] == nil,
                   occurrenceReferences.contains(where: { $0.sourceUSR == topLevelUSR }) {
                    symbolsByUSR[topLevelUSR] = IndexStoreMapping.topLevelCodeSymbol(
                        path: occurrence.location.path,
                        module: occurrence.location.moduleName
                    )
                }
            }

            moduleUsages.add(occurrence, declarationModules: declarationModules)
        }
        let collectedUsages = moduleUsages.finish()
        var fileModuleUsages = collectedUsages.usages

        var externalOnlyUSRs: Set<String> = []
        if includeExternalSymbols {
            for occurrence in occurrences {
                guard symbolsByUSR[occurrence.symbol.usr] == nil,
                      let external = IndexStoreMapping.externalSymbol(from: occurrence)
                else { continue }
                symbolsByUSR[external.usr] = external
                externalOnlyUSRs.insert(external.usr)
            }
        }

        // 선언 사전이 완성된 뒤에 미뤄 둔 USR을 푼다. 프로젝트가 인덱스한
        // clang 선언은 여기서 모듈이 드러나고, 끝내 못 찾은 것은 "어느
        // 모듈인지 모르는 참조가 있다"는 표식으로 남긴다 — 그 파일에서는
        // 어떤 import도 미사용으로 보고할 수 없다.
        for (path, usrs) in collectedUsages.deferredUSRs {
            for usr in usrs {
                // 참조 발생만으로 심은 외부 심볼의 module 은 참조한 파일의
                // 모듈이다 — 정의 모듈이 아니므로 귀속 근거로 쓰면 미귀속
                // 표식이 사라지고 그 파일에서 import 억제가 풀린다. 시스템
                // 헤더의 선언 발생이 만든 심볼의 module 은 정의 모듈이라
                // 그대로 귀속 근거가 된다.
                if let symbol = symbolsByUSR[usr], !externalOnlyUSRs.contains(usr),
                   !symbol.module.isEmpty {
                    fileModuleUsages[path]?.referencedModules.insert(symbol.module)
                } else {
                    fileModuleUsages[path]?.hasUnattributedReferences = true
                }
            }
        }

        references += enclosingReferences(
            for: unattributed, definitionSites: definitionSites, symbols: symbolsByUSR
        )
        references += conformanceAliasReferences(
            conformanceAliases, implicitBaseOwners: implicitBaseOwners, symbols: symbolsByUSR
        )

        // 접근자와 프로퍼티 래퍼 곁가지를 모두 원래 선언으로 되돌린다.
        // 곁가지 표는 접근 방향 합산에도 쓴다 — `$x` 의 읽기는 래핑된 `x` 의 읽기다.
        let facets = IndexStoreMapping.propertyWrapperFacets(in: Array(symbolsByUSR.values))
        let owners = IndexStoreMapping.accessorOwners(in: occurrences)
            .merging(facets) { first, _ in first }
        let resolved = IndexStoreMapping.resolvingSynthesizedSymbols(references, owners: owners,
                                                                    includeSelfReferences: includeSelfReferences)

        // 프로퍼티별 읽기·쓰기 근거. 저장소 곁가지(`_x`)는 합치지 않는다 — 합성
        // 이니셜라이저와 접근자가 그것을 늘 건드리므로 접으면 신호가 아니라
        // 소음이 된다. 이것은 곁가지를 간선으로 접을 때의 선택과 같다.
        var propertyAccesses: [String: PropertyAccessFacts] = [:]
        for occurrence in occurrences {
            guard let access = IndexStoreMapping.propertyAccess(of: occurrence) else { continue }
            let usr = facets[occurrence.symbol.usr] ?? occurrence.symbol.usr
            propertyAccesses[usr, default: PropertyAccessFacts()].merge(access)
        }

        // 심볼은 정렬한다. 사전으로 접을 때 같은 USR 이 겹치면 앞의 것이 이기므로
        // 순서가 결과에 남는다. 참조는 정렬하지 않는다 — `CodeGraph.init` 이 간선을
        // 서명으로 접고 다시 정렬하기 때문에 여기서의 순서는 출력에 닿지 않는다.
        // 참조 수는 심볼 수의 열 배 규모라 이 정렬만 없애도 명령마다 눈에 띄게 준다.
        // 파라미터의 사용 여부(isReferenced)는 여기서 정하지 않는다. 인덱스가 지역
        // 심볼의 참조 발생을 기록하지 않아 발생 단위로 세면 쓰이는 파라미터가 전부
        // 미사용으로 보고된다 — `SnapshotEnricher` 가 본문 구문 근거로 채운다.
        let parameters = parametersByUSR.values
            .sorted { ($0.location.path, $0.location.line, $0.location.column) < ($1.location.path, $1.location.line, $1.location.column) }

        return IndexSnapshot(
            symbols: symbolsByUSR.values.sorted { $0.usr < $1.usr },
            references: resolved,
            parameters: parameters,
            propertyAccesses: propertyAccesses,
            fileModuleUsages: fileModuleUsages
        )
    }

    /// 파일별 모듈 사용 근거를 모은다.
    ///
    /// 참조 발생의 대상과 선언의 관계 대상(상속·준수·오버라이드 등)이 모두 "파일이 그 모듈을 썼다"는 증거다.
    /// 선언 발생 자체는 사용이 아니므로 심볼 USR 은 참조 역할일 때만 센다. 발생은 레코드(파일·컴파일 모듈)
    /// 단위로 이어서 오므로 같은 경로가 이어지는 동안은 지역 집합에 쌓고 경로가 바뀔 때 한 번에 합친다.
    /// 발생마다 경로 키를 네댓 번 해시하던 비용이 큰 인덱스에서 스냅샷 변환 시간의 절반을 넘었다. 결과는
    /// 경로별 집합의 합으로 정해지므로 쌓는 순서와 무관하다.
    private struct FileModuleUsageCollector {
        private var usages: [String: FileModuleUsage] = [:]
        private var owningModules: [String: Set<String>] = [:]
        private var deferredUSRs: [String: Set<String>] = [:]
        private var run = PathRun(path: "")

        /// 같은 경로가 이어지는 동안 쌓는 근거.
        private struct PathRun {
            let path: String
            var owningModules: Set<String> = []
            var referencedModules: Set<String> = []
            var deferredUSRs: Set<String> = []
            /// 사전 항목을 만들 근거(컴파일 모듈 또는 모듈이 박힌 참조)를 봤는지.
            var hasEntry = false
        }

        mutating func add(_ occurrence: SymbolOccurrence, declarationModules: [String: Set<String>]) {
            if occurrence.location.path != run.path {
                flush()
                run = PathRun(path: occurrence.location.path)
            }
            if !occurrence.location.moduleName.isEmpty {
                run.owningModules.insert(occurrence.location.moduleName)
                run.hasEntry = true
            }
            if occurrence.roles.contains(.reference) {
                note(occurrence.symbol.usr, declarationModules: declarationModules)
            }
            for relation in occurrence.relations { note(relation.symbol.usr, declarationModules: declarationModules) }
        }

        /// 모은 근거와 선언 사전이 완성된 뒤 풀 USR 을 돌려준다.
        ///
        /// 공유 파일의 import 는 특정 타깃 하나의 소유 모듈로 단정하지 않는다. 컴파일 모듈이 둘 이상이면
        /// 소유 모듈을 비우고 미귀속으로 표시한다.
        mutating func finish() -> (usages: [String: FileModuleUsage], deferredUSRs: [String: Set<String>]) {
            flush()
            for (path, modules) in owningModules {
                usages[path]?.owningModule = modules.count == 1 ? modules.first : nil
                if modules.count > 1 { usages[path]?.hasUnattributedReferences = true }
            }
            return (usages, deferredUSRs)
        }

        /// USR 하나의 모듈 귀속 단서를 지금 경로의 근거에 쌓는다.
        private mutating func note(_ usr: String, declarationModules: [String: Set<String>]) {
            // import 문 자체의 모듈 표식은 사용이 아니다.
            if !usr.hasPrefix("c:@M@"), let modules = declarationModules[usr] {
                run.referencedModules.formUnion(modules)
                run.hasEntry = true
            }
            if declarationModules[usr] == nil, IndexStoreMapping.mayContainExtensionContext(usr) {
                // 프로젝트 밖 확장 선언은 stdlib/원래 타입 모듈에 귀속하면 필요한 import를 잃는다.
                run.deferredUSRs.insert(usr)
            }
            switch IndexStoreMapping.moduleEvidence(ofUSR: usr) {
            case .module(let module):
                run.referencedModules.insert(module)
                run.hasEntry = true
            case .implicit:
                break
            case .deferred:
                run.deferredUSRs.insert(usr)
            }
        }

        private mutating func flush() {
            if run.hasEntry {
                usages[run.path, default: FileModuleUsage()].referencedModules.formUnion(run.referencedModules)
            }
            if !run.owningModules.isEmpty { owningModules[run.path, default: []].formUnion(run.owningModules) }
            if !run.deferredUSRs.isEmpty { deferredUSRs[run.path, default: []].formUnion(run.deferredUSRs) }
        }
    }

    private func openDatabase() throws -> IndexStoreDB {
        let library: IndexStoreLibrary
        do {
            library = try IndexStoreLibrary(dylibPath: configuration.libraryPath)
        } catch {
            throw CartographError.indexStoreLibraryNotFound(searchedPaths: [configuration.libraryPath])
        }

        do {
            // 일회성 CLI 에 맞는 조합이다. IndexDatastoreImpl::init 을 보면
            // listenToUnitEvents 가 거짓이고 wait 가 참일 때 초기 스캔을 동기로 한 번
            // 수행하고 끝난다. 참으로 두면 FSEvents 리스너와 백그라운드 워커가 뜨고,
            // 빌드가 동시에 스토어를 쓰면 파일마다 다른 시점의 데이터를 읽게 된다.
            //
            // readonly 는 거짓이어야 한다. 참이면 같은 함수가 유닛을 넣기 전에
            // 곧바로 반환해 빈 인덱스가 된다. 여기서 쓰는 데이터베이스는 우리가
            // 만드는 캐시이므로 쓰기가 필요하다.
            let databasePath = prepareReaderDatabase()
            let database = try IndexStoreDB(
                storePath: configuration.storePath,
                databasePath: databasePath,
                library: library,
                waitUntilDoneInitializing: true,
                readonly: false,
                listenToUnitEvents: false
            )
            // 디렉터리 mtime은 DB 재사용을 반영하지 않는다. 성공한 열기를
            // 별도 표시해 오래됐어도 자주 쓰는 DB가 정리 후보가 되지 않게 한다.
            try? fileSystem.write(text: "", to: databasePath + "/.cartograph-last-used")
            return database
        } catch {
            throw CartographError.indexStoreUnreadable(
                path: configuration.storePath,
                underlying: "\(error)"
            )
        }
    }

    /// 인덱서가 담고 있는 관계를 남기지 않는 선언 자리들.
    ///
    /// 열거형 케이스의 연관 값 타입, 타입 별칭의 우변, `associatedtype` 증인이 그렇다.
    /// 다른 자리에서는 인덱서가 `containedBy` 를 붙여 주므로, 관계 없는 참조가 나타났다면
    /// 그것은 매크로가 펼친 코드일 가능성이 높다. 넓게 잡으면 그 코드가 앞 선언에 붙어
    /// 없는 의존성을 만들고, 순환 검사에서 거짓 발견이 된다. 실제로 `@Observable` 이
    /// 그 모양으로 두 건을 만들었다.
    static let omitsContainment: Set<SymbolKind> = [.enumCase, .typeAlias, .associatedType]

    /// 같은 물리적 위치라도 공유 소스를 서로 다른 모듈로 빌드한 발생은 섞지 않는다.
    private struct OccurrenceSite: Hashable {
        let location: SourceLocation
        let module: String

        init(_ occurrence: SymbolOccurrence) {
            location = IndexStoreMapping.sourceLocation(occurrence.location)
            module = occurrence.location.moduleName
        }
    }

    /// 공유 소스의 발생을 컴파일 문맥별로 나누기 위한 키.
    private struct DefinitionScope: Hashable {
        let path: String
        let module: String
    }

    typealias DefinitionSite = (usr: String, location: SourceLocation, module: String)
    typealias UnattributedReference = (
        usr: String, location: SourceLocation, targetKind: SymbolKind, module: String
    )

    /// 명시적 별칭 ref와 같은 자리의 암시적 baseOf가 준수 선언의 소유자를 증명한다.
    ///
    /// Kingfisher의 NSViewRepresentable 별칭에서 관찰했다. 가까운 타입을 고르지 않고
    /// 컴파일러가 같은 파일·모듈·줄·열에 준 소유자가 하나일 때만 간선을 보충한다.
    private static func conformanceAliasReferences(
        _ aliases: [SymbolOccurrence],
        implicitBaseOwners: [OccurrenceSite: Set<String>],
        symbols: [String: IndexedSymbol]
    ) -> [IndexedReference] {
        let ownerKinds: Set<SymbolKind> = [.classType, .structType, .enumType, .protocolType, .extensionDeclaration]
        return aliases.compactMap { occurrence in
            guard let owners = implicitBaseOwners[OccurrenceSite(occurrence)], owners.count == 1,
                  let owner = owners.first, owner != occurrence.symbol.usr,
                  let declaration = symbols[owner], ownerKinds.contains(declaration.kind)
            else { return nil }
            return IndexedReference(sourceUSR: owner, targetUSR: occurrence.symbol.usr, kind: .reference,
                location: IndexStoreMapping.sourceLocation(occurrence.location),
                targetKind: IndexStoreMapping.symbolKind(
                    occurrence.symbol.kind, subKind: occurrence.symbol.subKind),
                origin: .inferred)
        }
    }

    /// 관계 없이 기록된 참조를 감싸는 선언에 붙인다.
    ///
    /// 인덱서는 열거형 케이스의 연관 값 타입, 타입 별칭의 우변, `associatedtype` 증인이
    /// 가리키는 타입을 `ref` 로 남기면서 **어떤 관계도 달지 않는다.** 관계가 있을 때만
    /// 간선을 만들면 이런 타입은 아무도 쓰지 않는 것처럼 보이고, 실제로는 지우면 컴파일이
    /// 깨진다. 오늘은 합성 이니셜라이저 보존이 우연히 그것들을 살리고 있다.
    ///
    /// 같은 파일과 컴파일 모듈에서 그 참조보다 앞에 있는 가장 가까운 정의에 붙인다.
    /// 인덱스는 선언의 범위를 주지 않으므로 시작 위치만으로 판단한다. 컴파일 모듈이
    /// 비어 있으면 공유 소스의 어느 정의인지 증명할 수 없어 추론하지 않는다.
    static func enclosingReferences(
        for unattributed: [UnattributedReference],
        definitionSites: [String: [DefinitionSite]],
        symbols: [String: IndexedSymbol]
    ) -> [IndexedReference] {
        var sorted: [DefinitionScope: [DefinitionSite]] = [:]
        for (path, sites) in definitionSites {
            for site in sites {
                sorted[DefinitionScope(path: path, module: site.module), default: []].append(site)
            }
        }
        for scope in Array(sorted.keys) {
            sorted[scope]?.sort { $0.location < $1.location }
        }
        return unattributed.compactMap { entry in
            guard !entry.module.isEmpty,
                  let owner = enclosingDefinition(
                    of: entry.location,
                    in: sorted[DefinitionScope(path: entry.location.path, module: entry.module)] ?? []),
                  owner != entry.usr,
                  let kind = symbols[owner]?.kind, Self.omitsContainment.contains(kind)
            else { return nil }
            return IndexedReference(
                sourceUSR: owner, targetUSR: entry.usr, kind: .reference,
                location: entry.location, targetKind: entry.targetKind,
                origin: .inferred
            )
        }
    }

    /// 위치보다 **엄격히** 앞에 있는 가장 가까운 정의. 위치로 정렬된 목록을 이분 탐색한다.
    ///
    /// 같은 위치의 정의는 건너뛴다. 이름 없는 파라미터는 자기 타입과 같은 자리에 기록되어,
    /// `case broke(PayloadOnly)` 에서 그 파라미터가 소유자로 뽑힌다. 파라미터는 그래프의
    /// 정점이 아니라 간선이 통째로 사라진다.
    ///
    /// 파일 하나에 정의가 수천 개인 프로젝트가 있어 선형 탐색을 쓰지 않는다.
    private static func enclosingDefinition(
        of location: SourceLocation,
        in sites: [DefinitionSite]
    ) -> String? {
        var low = 0
        var high = sites.count
        while low < high {
            let middle = (low + high) / 2
            if sites[middle].location < location { low = middle + 1 } else { high = middle }
        }
        return low > 0 ? sites[low - 1].usr : nil
    }

    /// 판독기 DB를 열기 전에 경로를 정하고 형제를 정리한다.
    ///
    /// 판독기 DB 는 사라진 유닛을 잊지 않는다 — 유닛 파일이 지워져도 항목이
    /// 남아, `symbolOccurrences(inFilePath:)` 가 유령 유닛으로 해석해 그 파일의
    /// 발생을 통째로 비운다. 유닛 목록의 지문을 경로에 섞으면 유닛이 바뀔
    /// 때마다 새 DB 로 갈아타 유령이 로드될 수 없고, 지문이 같으면 같은 DB 를
    /// 재사용한다.
    ///
    /// 지문을 만들 수 있으면 지문 경로를 쓰고 다른 형제를 지운다. 지문을 못
    /// 만들면 `-unverified` 경로를 쓰는데, 이 경로는 실행 간에 재사용되므로
    /// 지워진 유닛을 담은 낡은 DB 가 유령 유닛 버그를 그대로 재현할 수 있다 —
    /// 열기 전에 항상 지워 새 DB 만 만든다. 같은 이유로 지문이 없을 때는
    /// 형제를 건드리지 않는다 — 일시적인 목록 실패 하나가 검증된 캐시 전체를
    /// 지우는 것은 유령보다 나쁘다.
    func prepareReaderDatabase() -> String {
        let signature = unitsSignature()
        guard !signature.isEmpty else {
            let path = configuration.databasePath + "-unverified"
            do {
                try fileSystem.removeItem(at: path)
                return path
            } catch {
                // 없는 경로는 지울 것도 없으니 그대로 쓴다. 그 밖의 실패는
                // 낡은 DB 를 그대로 여는 셈이니 재사용하지 않고 한 번만 쓰는
                // 경로로 돌린다 — `unverified-` 접미는 정리 대상 형태라
                // 다음 정리가 거둔다.
                let nsError = error as NSError
                let isAbsent =
                    (nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileNoSuchFileError)
                    || (nsError.domain == NSPOSIXErrorDomain && nsError.code == ENOENT)
                return isAbsent ? path : path + "-" + UUID().uuidString
            }
        }
        let path = configuration.databasePath + "-" + signature
        pruneStaleReaderDatabases(keeping: path)
        return path
    }

    /// 지문이 바뀔 때마다 생기는 형제 판독기 DB 디렉터리를 정리한다.
    ///
    /// 현재 경로만 남기고, 버전 없는 예전 경로와 다른 지문의 형제는 전부
    /// 지운다 — 버전 없는 경로에는 유령 유닛 버그를 일으킨 낡은 DB 가
    /// 남아 있을 수 있다. 지우는 대상은 우리가 만든 이름 형태(`baseName`,
    /// `baseName-16진 지문`, `baseName-unverified`)뿐이다 — `databasePath`
    /// 를 호출자가 정할 수 있어, 접두사만 맞으면 지우는 방식은 `db-backup`
    /// 같은 무관한 항목까지 지울 수 있다. 정리는 정확도와 무관한 부수
    /// 작업이라 지우지 못한 항목은 다음 실행의 정리에 맡긴다.
    func pruneStaleReaderDatabases(keeping currentPath: String) {
        let base = (configuration.databasePath as NSString).standardizingPath
        let baseName = (base as NSString).lastPathComponent
        let parent = (base as NSString).deletingLastPathComponent
        let current = (currentPath as NSString).standardizingPath
        guard let entries = try? fileSystem.contentsOfDirectory(at: parent)
        else { return }
        for entry in entries {
            let name = (entry as NSString).lastPathComponent
            guard name == baseName || isReaderDatabaseSuffix(name, baseName: baseName),
                  (entry as NSString).standardizingPath != current
            else { continue }
            // 같은 스토어를 동시에 여는 프로세스가 서로의 열린 DB 를 지우는
            // 것을 유예로 줄인다 — 막 만든 형제를 지우는 것이 가장 위험하다.
            // 유예를 넘긴 낡은 형제는 여전히 지워 캐시 누적은 막는다.
            if let modified = fileSystem.modificationDate(at: entry),
               Date().timeIntervalSince(modified) < Self.pruneGraceInterval { continue }
            try? fileSystem.removeItem(at: entry)
        }
    }

    /// 형제 DB 를 지우기 전에 기다리는 유예(초). 열린 지 얼마 안 된 DB 를
    /// 지우는 경쟁만 피하면 되므로 짧게 둔다.
    private static let pruneGraceInterval: TimeInterval = 300

    /// `baseName-` 뒤가 우리가 붙인 접미 형태인지 — `unverified`,
    /// `unverified-…`(삭제 실패 폴백), 고정폭 16자 FNV-1a 지문.
    ///
    /// 길이나 문자 집합을 넓게 보면 `db-2024` 같은 호출자 소유 항목까지
    /// 지우게 되므로 지문은 `unitsSignature()` 가 만드는 형태 그대로만
    /// 인정한다.
    private func isReaderDatabaseSuffix(_ name: String, baseName: String) -> Bool {
        guard name.hasPrefix(baseName + "-") else { return false }
        let suffix = name.dropFirst(baseName.count + 1)
        if suffix == "unverified" || suffix.hasPrefix("unverified-") { return true }
        // 지문은 `unitsSignature()` 가 만드는 고정폭 16자 소문자 ASCII
        // 16진이다 — `db-2024`·`db-dead` 처럼 짧은 16진 접미는 호출자
        // 소유일 수 있어 지우지 않는다.
        return suffix.count == 16
            && suffix.utf8.allSatisfy {
                ($0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9"))
                    || ($0 >= UInt8(ascii: "a") && $0 <= UInt8(ascii: "f"))
            }
    }

    /// `<스토어>/v5/units`(없으면 `units`)의 유닛 파일 이름 지문.
    ///
    /// 유닛 이름은 컴파일 호출의 해시라, 출력물이 교체되거나 파일이 추가·삭제될
    /// 때만 바뀐다 — 본문만 바뀐 재컴파일에서는 그대로라 캐시가 계속 유효하다.
    /// 목록을 읽지 못하면 빈 문자열을 돌려 경로를 바꾸지 않는다.
    func unitsSignature() -> String {
        let candidates = ["v5/units", "units"].map {
            (configuration.storePath as NSString).appendingPathComponent($0)
        }
        guard let unitsDir = candidates.first(where: { fileSystem.directoryExists(at: $0) }),
              let names = try? fileSystem.contentsOfDirectory(at: unitsDir)
        else { return "" }
        // 앞자리 0을 떼는 radix 문자열 대신 고정폭으로 둔다 — 형제 정리가
        // "16자 16진" 하나의 형태만 지우게 하려면 지문 자체가 항상 그
        // 형태여야 한다.
        let raw = Self.stableHash(names.sorted().joined(separator: "\n"))
        return String(repeating: "0", count: max(0, 16 - raw.count)) + raw
    }

    /// 인덱스 스토어마다 안정적으로 대응되는 캐시 디렉터리 경로.
    ///
    /// 매번 새로 만들면 대규모 프로젝트에서 초기화 비용이 크고, 한곳에 고정하면
    /// 스토어가 바뀔 때 낡은 캐시와 섞인다. 경로 해시를 이름에 넣어 둘 다 피한다.
    ///
    /// 해시에는 libIndexStore 의 경로와 갱신 시각도 넣는다. 인덱스 포맷은 하위 호환만
    /// 보장되어, 툴체인이 바뀐 뒤 예전 캐시를 그대로 열면 조용히 잘못된 결과가 나온다.
    /// 툴체인이 제자리에서 업데이트되는 경우(같은 경로, 새 버전)까지 잡으려면
    /// 경로만으로는 부족하다.
    ///
    /// 라이브러리 정보에 기본값을 두지 않는다. Xcode 의 DerivedData 경로는 툴체인이
    /// 바뀌어도 그대로라, 빠뜨리면 이 함수가 막으려던 바로 그 상황이 조용히 벌어진다.
    /// 갱신 시각은 읽지 못할 수 있어 옵셔널로 둔다.
    public static func defaultDatabasePath(
        forStore storePath: String,
        libraryPath: String,
        libraryModificationDate: Date?
    ) -> String {
        // TMPDIR 를 먼저 본다. NSTemporaryDirectory() 는 환경 변수를 무시하므로,
        // 사용자 임시 디렉터리가 가려진 환경에서는 판독기 DB 가 열리지 않는다.
        let directory = (TemporaryBase.directory() as NSString)
            .appendingPathComponent("cartograph-index-db")
        let identity = [
            storePath,
            libraryPath,
            libraryModificationDate.map { String($0.timeIntervalSince1970) } ?? "",
        ].joined(separator: "\u{0}")
        return (directory as NSString).appendingPathComponent(stableHash(identity))
    }

    /// 경로용 안정 해시(FNV-1a 64비트).
    ///
    /// Swift 의 Hasher 는 실행마다 시드가 달라 파일 이름으로 쓸 수 없다.
    static func stableHash(_ value: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in value.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}
