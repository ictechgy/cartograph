import SwiftSyntax

/// 상속 절에 적힌 타입 하나.
struct HTTPWrittenSupertype: Hashable, Sendable {
    /// 적힌 이름(`Provider`, `Network.Provider`).
    let name: String
    /// 그 이름을 찾기 시작하는 타입 사슬. 파일 최상위의 선언과 익스텐션은 비어 있다.
    let scope: String
    /// 상속 절이 있는 파일. 모르면 빈 문자열이다. 그 파일에서 볼 수 없는 타입은 이 이름이 가리키는 것이 아니다.
    let path: String
}

/// 타입이 상속하거나 준수하는 것 중 스캔한 소스에서 보이는 것.
struct HTTPSupertypes {
    /// 물은 타입을 가리키는 사슬들. 주 선언의 사슬이 먼저고 그 타입을 다른 경로로 확장한 익스텐션의 사슬이 뒤따른다.
    ///
    /// `class Network: Actual {}` 의 `extension Network.Provider` 가 적은 멤버는 `Network.Provider` 사슬에
    /// 기록된다. 그것은 `Actual.Provider` 가 직접 선언한 멤버지 물려받은 멤버가 아니다.
    var own: [String] = []
    /// 상위 타입일 수 있는 프로젝트의 타입 사슬들. 상위 타입을 다른 경로로 확장한 익스텐션의 사슬도 든다.
    ///
    /// 상속 절이 경로를 적었고(`Network.Provider`) 그 경로를 선언한 자리에서 풀었으면 그 타입 하나다. 그 밖에는
    /// 이름이 같은 것을 모두 담으므로 실제보다 많을 수 있다.
    var chains: [String] = []
    /// 상위 타입을 모두 봤는지. 소스 밖의 타입이 있으면 거기서 온 메서드를 모른다.
    var isComplete = true
    /// 상위 타입 하나가 프로젝트의 타입 사슬 여럿 가운데 어느 것인지 모르는지. 그렇다면 `chains` 의 일부는 상위
    /// 타입이 아니다.
    var hasAmbiguousName = false

    /// 그 타입의 멤버가 기록됐을 수 있는 사슬 모두. 직접 선언한 것이 먼저다.
    var memberChains: [String] { own + chains }
}

/// 익스텐션으로만 본 사슬이 확장하는 타입.
struct HTTPExtendedTypes {
    /// 익스텐션이 있는 파일에서 푼 주 선언의 사슬들. 파일마다 다른 타입이면 여럿이다.
    var declared: Set<String> = []
    /// 무엇을 확장하는지 풀지 못한 익스텐션이 있는지(`typealias Network = Actual` 의 `extension Network.Provider`).
    var hasUnknown = false
}

/// 상위 타입 조회 한 번이 쓰는 상태.
///
/// 상속 절의 경로(`Network.Provider`)를 풀려면 감싸는 타입들의 상위 타입이 필요하고, 그 타입들의 상속 절도 같다.
/// 끝난 결과를 다시 쓰지 않으면 중첩이 한 단계 깊어질 때마다 같은 타입을 두 배로 다시 계산한다.
final class HTTPSupertypeLookup {
    /// 조회가 거치는 단계. 서로를 부른다.
    fileprivate enum Step: Hashable {
        /// 타입의 상위 타입.
        case supertypes(String)
        /// 타입을 가리키는 사슬들.
        case spellings(String)
        /// 익스텐션에 적힌 사슬이 확장하는 타입.
        case extended(String)
    }

    /// 지금 풀고 있는 단계 → 들어온 순서. 다시 만나면 `A: B.X` 와 `B: A.Y` 처럼 서로를 알아야 풀리는 것이다.
    private var active: [Step: Int] = [:]
    /// 끝까지 푼 결과. 덜 푼 답에 기댄 결과는 넣지 않는다.
    fileprivate var supertypes: [String: HTTPSupertypes] = [:]
    fileprivate var spellings: [String: [String]] = [:]
    fileprivate var extended: [String: HTTPExtendedTypes] = [:]
    /// 지금 단계를 푸는 동안 다시 만난 단계 가운데 가장 먼저 들어온 것의 순서. 없으면 `Int.max` 다.
    private var reentered = Int.max
    /// 상위 타입을 실제로 계산한 횟수. 타입마다 한 번을 넘지 않아야 한다.
    fileprivate(set) var computations = 0

    /// 단계 하나를 푼다. 끝난 것은 다시 풀지 않고, 풀고 있는 것을 다시 만나면 `cyclic` 을 답으로 준다.
    ///
    /// 다시 만난 단계의 `cyclic` 은 덜 푼 답이다. 그 답에 기댄 것은 그 단계가 끝나기 전에 그 안에서 푼 단계들뿐이다.
    /// 다시 만난 단계 자신과 그 바깥의 단계는 끝난 답을 받으므로 기억해도 된다. 덜 푼 답이 어디서 나왔든 모든
    /// 단계를 버리면, 서로를 한 번 거치는 익스텐션 하나가 바깥의 중첩 깊이만큼 계산을 두 배씩 늘린다.
    fileprivate func resolve<Value>(
        _ step: Step, key: String, cached: ReferenceWritableKeyPath<HTTPSupertypeLookup, [String: Value]>,
        cyclic: Value, _ compute: () -> Value
    ) -> Value {
        if let value = self[keyPath: cached][key] { return value }
        if let entered = active[step] {
            reentered = min(reentered, entered)
            return cyclic
        }
        let depth = active.count
        active[step] = depth
        let outer = reentered
        reentered = .max
        let value = compute()
        active[step] = nil
        let isPartial = reentered < depth
        if !isPartial { self[keyPath: cached][key] = value }
        reentered = min(outer, isPartial ? reentered : .max)
        return value
    }
}

extension HTTPDeclarationSurface {
    /// 요청 경로를 받는 메서드도 이니셜라이저도 더하지 않는다고 아는 소스 밖의 타입.
    ///
    /// `NSObject` 나 `URLSessionDelegate` 까지 모르는 상위 타입으로 보면 흔한 클라이언트 타입의 기본값을 하나도 읽지
    /// 못한다. 프로젝트가 이 이름을 확장해 더한 선언은 `chains` 에 들어온다.
    private static let inertSupertypes: Set<String> = [
        "Actor", "AnyObject", "BitwiseCopyable", "CaseIterable", "Codable", "CodingKey", "Comparable", "Copyable",
        "CustomDebugStringConvertible", "CustomStringConvertible", "Decodable", "Encodable", "Equatable", "Error",
        "Escapable", "Hashable", "Identifiable", "LocalizedError", "NSObject", "NSObjectProtocol", "ObservableObject",
        "Observable", "RawRepresentable", "Sendable", "URLSession", "URLSessionDataDelegate", "URLSessionDelegate",
        "URLSessionDownloadDelegate", "URLSessionTaskDelegate", "URLSessionWebSocketDelegate",
        // Alamofire 와 Moya 가 엔드포인트 타입에 요구하는 프로토콜.
        "TargetType", "URLConvertible", "URLRequestConvertible",
        // 열거형의 원시 타입.
        "Character", "Double", "Int", "String", "UInt",
    ]

    /// 상속 절 하나를 기록한다. 합성(`Base & Client`)은 풀고, 이름으로 읽지 못하는 타입이 있으면 불완전하다고 남긴다.
    ///
    /// - Parameters:
    ///   - isExtension: 익스텐션의 상속 절인지. 익스텐션은 파일 최상위에 있어 이름을 모듈에서부터 찾는다.
    ///   - path: 상속 절이 있는 파일.
    mutating func addSupertypes(_ clause: InheritanceClauseSyntax?, to chain: [String], isExtension: Bool, path: String) {
        guard let clause else { return }
        let key = chain.joined(separator: ".")
        let scope = isExtension ? "" : chain.dropLast().joined(separator: ".")
        var pending = clause.inheritedTypes.map(\.type)
        while let type = pending.popLast() {
            if let composition = type.as(CompositionTypeSyntax.self) {
                pending += composition.elements.map(\.type)
            } else if let components = HTTPSyntax.typeComponents(type), !components.isEmpty {
                supertypeNames[key, default: []].insert(
                    HTTPWrittenSupertype(name: components.joined(separator: "."), scope: scope, path: path)
                )
            } else if !type.is(SuppressedTypeSyntax.self) {
                chainsWithUnreadableSupertypes.insert(key)
            }
        }
    }

    /// 타입의 주 선언을 소스에서 봤거나, 못 봤어도 경로를 받는 멤버가 없다고 아는지.
    func isKnownType(_ chain: String) -> Bool {
        isConcreteType(chain) || protocolChains.contains(chain)
            || chain.split(separator: ".").last.map { Self.inertSupertypes.contains(String($0)) } == true
    }

    /// 타입 사슬의 상위 타입을 끝까지 따라간 것.
    ///
    /// - Parameters:
    ///   - path: 그 타입을 쓰는 파일. `private class Network` 를 파일마다 따로 선언했으면 그 파일의 선언이 적은
    ///     상속 절만 따라간다. 모르면 모든 선언의 상속 절을 합친다.
    ///   - lookup: 이 조회가 이어 쓰는 상태. 끝난 사슬은 다시 계산하지 않고, 찾는 중인 사슬을 다시 만나면 풀지
    ///     못한다고 한다.
    func supertypes(
        of chain: String, from path: String? = nil, in lookup: HTTPSupertypeLookup = HTTPSupertypeLookup()
    ) -> HTTPSupertypes {
        // 익스텐션에 적힌 사슬을 물어도 그 타입의 주 선언에서 시작한다. 상속 절은 사슬마다 따로 기록된다.
        let own = spellings(of: chain, in: lookup)
        // 파일마다 다른 타입인 사슬만 보는 파일에 따라 답이 다르다.
        let viewer = path.flatMap { path in path.isEmpty || !own.contains(where: isDeclaredPerFile) ? nil : path }
        let key = viewer.map { own[0] + "\0" + $0 } ?? own[0]
        var result = lookup.resolve(
            .supertypes(key), key: key, cached: \.supertypes, cyclic: HTTPSupertypes(isComplete: false)
        ) { inherited(by: own, from: viewer, in: lookup) }
        result.own = own
        return result
    }

    /// 타입 하나를 가리키는 사슬들의 상속 절을 모두 따라간 것. 그 사슬들은 결과에 없다.
    ///
    /// 상속 절이 적은 타입의 상속 절은 그 절이 있는 파일에서 본 것으로 따라간다. `A.swift` 의 `class Screen:
    /// Network` 는 `A.swift` 의 `private class Network` 를 물려받는다.
    private func inherited(by own: [String], from path: String?, in lookup: HTTPSupertypeLookup) -> HTTPSupertypes {
        var result = HTTPSupertypes()
        lookup.computations += 1
        /// 파일마다 다른 타입인 사슬은 본 파일마다 따로 따라간다.
        func visit(_ chain: String, from path: String?) -> String {
            path.map { isDeclaredPerFile(chain) ? chain + "\0" + $0 : chain } ?? chain
        }
        var visited = Set(own.map { visit($0, from: path) })
        var supertypes: Set<String> = []
        var pending = own.map { (chain: $0, path: path) }
        while let (next, path) = pending.popLast() {
            if chainsWithUnreadableSupertypes.contains(next) { result.isComplete = false }
            for written in supertypeNames[next, default: []] where isClause(written, of: next, seenFrom: path) {
                guard let name = written.name.split(separator: ".").last.map(String.init) else { continue }
                let named = typeChainsByLastName[name, default: []]
                let declared: Set<String>
                switch chains(writtenAs: written, in: lookup) {
                case let .exact(chains): declared = chains
                case .named:
                    declared = named
                    if named.count > 1 { result.hasAmbiguousName = true }
                case .unproven:
                    // 경로를 증명하지 못하면 이름이 같은 타입을 모두 남긴다. 끝이 같은 하나로 좁히지 않는다.
                    declared = named
                    result.hasAmbiguousName = true
                    result.isComplete = false
                }
                let isKnown = declared.contains { isConcreteType($0) || protocolChains.contains($0) }
                if typeAliasNames.contains(name) || (!isKnown && !Self.inertSupertypes.contains(name)) {
                    result.isComplete = false
                }
                for inherited in declared where visited.insert(visit(inherited, from: written.path)).inserted {
                    if !own.contains(inherited) { supertypes.insert(inherited) }
                    pending.append((inherited, written.path))
                }
            }
        }
        result.chains = supertypes.sorted()
        return result
    }

    /// 주 선언을 파일마다 따로 했고 그 가운데 그 파일에서만 보이는 것이 있는 사슬인지.
    ///
    /// `A.swift` 와 `main.swift` 가 저마다 `private class Network` 를 선언하면 `Network` 는 두 타입이다. 멤버와 상속
    /// 절은 사슬 하나에 함께 기록되므로 어느 선언의 것인지는 적힌 파일로 가른다.
    private func isDeclaredPerFile(_ chain: String) -> Bool {
        let declarations = typeAccess[chain, default: []]
        return Set(declarations.map(\.path)).count > 1 && declarations.contains { $0.access < .internalAccess }
    }

    /// 그 상속 절이 `path` 파일에서 보는 선언의 것인지. 가를 수 없으면 그렇다고 본다.
    ///
    /// 그 파일에 한정된 선언이 있으면 그 선언이 다른 파일의 선언을 가린다. 없으면 다른 파일에 한정된 선언은 보이지
    /// 않는다.
    private func isClause(_ written: HTTPWrittenSupertype, of chain: String, seenFrom path: String?) -> Bool {
        guard let path, !path.isEmpty, !written.path.isEmpty, isDeclaredPerFile(chain) else { return true }
        let declarations = typeAccess[chain, default: []]
        let scoped = Set(declarations.filter { $0.access < .internalAccess }.map(\.path))
        if scoped.contains(path) { return written.path == path }
        // 이 파일에서 보이는 선언이 하나도 없으면 어느 선언을 묻는지 모른다.
        guard declarations.contains(where: { $0.access >= .internalAccess }) else { return true }
        return !scoped.contains(written.path)
    }

    /// 상속 절에 적은 이름이 가리키는 타입들을 어떻게 골랐는지.
    private enum WrittenChains {
        /// 경로를 선언한 자리에서 풀었다. 그 타입과, 같은 타입을 다른 경로로 확장한 익스텐션의 사슬이다.
        case exact(Set<String>)
        /// 이름 하나거나 첫 이름이 소스의 타입이 아니다. 그 이름으로 끝나는 타입 모두다.
        case named
        /// 경로가 무엇을 가리키는지 증명하지 못했다.
        case unproven
    }

    /// 상속 절에 적은 이름이 가리키는 타입 사슬들.
    ///
    /// 경로(`Network.Provider`)는 첫 이름을 상속 절이 있는 자리와 파일에서 찾고 나머지를 그 타입과 상위 타입에서
    /// 찾는다. `class Network: Actual {}` 면 `Actual.Provider` 다. 끝이 같은 `Zeta.Network.Provider` 도, 그 파일에서
    /// 볼 수 없는 `Outer.Network.Provider` 도 아니다. 첫 이름이 소스의 타입이 아니면 모듈 이름이거나 소스 밖의
    /// 타입이라 이름으로 고른다. 별칭(`typealias Network = Actual`)을 거치거나 찾은 타입에 그 이름이 없거나 볼 수
    /// 있는지 모르면 증명하지 못한 것이다.
    private func chains(writtenAs written: HTTPWrittenSupertype, in lookup: HTTPSupertypeLookup) -> WrittenChains {
        let components = written.name.split(separator: ".").map(String.init)
        guard components.count > 1 else { return .named }
        let scope = written.scope.split(separator: ".").map(String.init)
        let root = lexicalType(named: components[0], from: scope, path: written.path, in: lookup)
        if case .undeclared = root { return .named }
        let found = nestedType(following: components.dropFirst(), in: root, from: written.scope, path: written.path, in: lookup)
        guard case let .declared(key) = found else { return .unproven }
        return .exact(Set(spellings(of: key, in: lookup)))
    }

    /// 타입 하나를 가리키는 사슬 모두. 주 선언의 사슬이 먼저고 그 타입을 다른 경로로 확장한 익스텐션의 사슬이 뒤따른다.
    ///
    /// 멤버와 상속 절은 적힌 사슬에 기록된다. `class Network: Actual {}` 의 `extension Network.Provider` 가 적은 것을
    /// `Actual.Provider` 에서 찾으려면, 또 그 반대로 찾으려면 두 사슬을 모두 봐야 한다. 익스텐션에 적힌 사슬을 물어도
    /// 답은 같다. 익스텐션이 무엇을 확장하는지는 그 익스텐션이 있는 파일이 정하므로 묻는 자리와 무관하다.
    func spellings(of chain: String, in lookup: HTTPSupertypeLookup = HTTPSupertypeLookup()) -> [String] {
        lookup.resolve(.spellings(chain), key: chain, cached: \.spellings, cyclic: [chain]) {
            var primary = chain
            let extended = extendedTypes(by: chain, in: lookup).declared
            // 파일마다 다른 타입을 확장한 사슬은 어느 하나의 것이 아니다.
            if extended.count == 1, let key = extended.first { primary = key }
            guard let name = primary.split(separator: ".").last.map(String.init) else { return [chain] }
            let extensions = typeChainsByLastName[name, default: []].filter {
                $0 != primary && extendedTypes(by: $0, in: lookup).declared.contains(primary)
            }
            return [primary] + extensions.sorted()
        }
    }

    /// 그 타입을 확장하는지 풀지 못한 익스텐션의 사슬들. 이름의 끝이 같은 것이다.
    ///
    /// `typealias Network = Actual` 의 `extension Network.Provider` 는 `Actual.Provider` 를 확장하지만 별칭을
    /// 따라가지 않아 잇지 못한다. 그 익스텐션의 멤버가 그 타입에 없다고 말할 수는 없다.
    func unresolvedExtensions(of chain: String, in lookup: HTTPSupertypeLookup = HTTPSupertypeLookup()) -> [String] {
        guard let name = chain.split(separator: ".").last.map(String.init) else { return [] }
        return typeChainsByLastName[name, default: []].filter { extendedTypes(by: $0, in: lookup).hasUnknown }.sorted()
    }

    /// 익스텐션으로만 본 사슬이 확장하는 타입들. 주 선언이 그 사슬에 있거나 소스에서 찾지 못하면 비어 있다.
    ///
    /// 익스텐션이 있는 파일마다 그 파일에서 보이는 이름으로 푼다. `private class Network: Actual {}` 와 같은 파일의
    /// `extension Network.Provider` 는 `Actual.Provider` 를 확장한다. 그 익스텐션의 멤버를 다른 파일에서 쓸 수
    /// 있는지는 멤버의 접근 수준이 따로 말한다.
    private func extendedTypes(by chain: String, in lookup: HTTPSupertypeLookup) -> HTTPExtendedTypes {
        guard typeAccess[chain, default: []].isEmpty, let paths = extensionPaths[chain] else { return HTTPExtendedTypes() }
        return lookup.resolve(.extended(chain), key: chain, cached: \.extended, cyclic: HTTPExtendedTypes()) {
            let components = chain.split(separator: ".").map(String.init)
            return paths.reduce(into: HTTPExtendedTypes()) { result, path in
                switch qualifiedOwner(components, from: [], path: path, in: lookup) {
                case let .declared(key): if key != chain { result.declared.insert(key) }
                case .unknown: result.hasUnknown = true
                case .undeclared: break
                }
            }
        }
    }

    // MARK: 접근 수준

    /// 그 접근 수준으로 `owner` 에 선언한 멤버를 `viewer` 타입의 코드가 쓸 수 있는지. 파일을 몰라 답할 수 없으면 nil.
    ///
    /// `private` 은 선언한 타입과 그 익스텐션, 거기 중첩한 타입에서, 같은 파일일 때만 보인다고 본다. 같은 타입인지는
    /// 적힌 사슬이 아니라 주 선언으로 가린다. `extension Network.Provider` 의 `private` 멤버는 같은 파일의
    /// `extension Actual.Provider` 에서 보인다. 하위 클래스는 같은 파일에 있어도 보지 못한다. `fileprivate` 과 파일
    /// 최상위의 `private` 은 같은 파일이면 보인다.
    func isVisible(
        _ access: HTTPCallableTraits.Access, declaredIn owner: String, path declarationPath: String,
        from viewer: String, path viewerPath: String, in lookup: HTTPSupertypeLookup = HTTPSupertypeLookup()
    ) -> Bool? {
        if access >= .internalAccess { return true }
        if access == .privateAccess, !owner.isEmpty, !isEnclosed(viewer, by: owner, in: lookup) { return false }
        guard !declarationPath.isEmpty, !viewerPath.isEmpty else { return nil }
        return declarationPath == viewerPath
    }

    /// `viewer` 자리가 `owner` 타입의 선언이나 익스텐션 안인지. 감싸는 타입 가운데 `owner` 와 같은 타입이 있으면 그렇다.
    private func isEnclosed(_ viewer: String, by owner: String, in lookup: HTTPSupertypeLookup) -> Bool {
        if viewer == owner || viewer.hasPrefix(owner + ".") { return true }
        let components = viewer.split(separator: ".")
        guard !components.isEmpty else { return false }
        let primary = spellings(of: owner, in: lookup)[0]
        return (1...components.count).contains { depth in
            spellings(of: components.prefix(depth).joined(separator: "."), in: lookup)[0] == primary
        }
    }

    // MARK: 한정자

    /// 한정자(`Env`, `Outer.Env`)가 쓴 자리에서 가리키는 타입.
    enum QualifiedOwner {
        /// 소스에 선언된 타입 사슬.
        case declared(String)
        /// 별칭을 거쳐 무엇인지 모른다.
        case unknown
        /// 소스에 없는 타입이거나 모듈 이름이다.
        case undeclared
    }

    /// 한정자의 첫 이름을 안쪽 타입부터 모듈까지 찾고, 나머지 이름은 찾은 타입에서 차례로 찾는다. 타입 안에서 쓴
    /// 맨 앞의 `Self` 는 그 타입이다.
    ///
    /// - Parameters:
    ///   - path: 한정자를 쓴 파일.
    ///   - lookup: 이 조회가 이어 쓰는 상위 타입 조회 상태.
    func qualifiedOwner(
        _ qualifier: [String], from chain: [String], path: String, in lookup: HTTPSupertypeLookup = HTTPSupertypeLookup()
    ) -> QualifiedOwner {
        guard let root = qualifier.first else { return .undeclared }
        let viewer = chain.joined(separator: ".")
        // 맨 앞의 `Self` 는 지금 타입이다. `Self.Env` 의 `Env` 는 그 타입에서 찾는다.
        let first = root == "Self" && !chain.isEmpty
            ? .declared(viewer) : lexicalType(named: root, from: chain, path: path, in: lookup)
        return nestedType(following: qualifier.dropFirst(), in: first, from: viewer, path: path, in: lookup)
    }

    /// 이름 하나를 쓴 자리의 안쪽 타입부터 모듈까지 찾는다.
    private func lexicalType(
        named name: String, from chain: [String], path: String, in lookup: HTTPSupertypeLookup
    ) -> QualifiedOwner {
        let viewer = chain.joined(separator: ".")
        for depth in stride(from: chain.count, through: 0, by: -1) {
            let scope = chain.prefix(depth).joined(separator: ".")
            let found = nestedType(named: name, in: scope, from: viewer, path: path, in: lookup)
            if case .undeclared = found { continue }
            return found
        }
        return .undeclared
    }

    /// 찾은 타입에서 나머지 이름을 차례로 찾는다.
    private func nestedType(
        following names: some Sequence<String>, in owner: QualifiedOwner, from viewer: String, path: String,
        in lookup: HTTPSupertypeLookup
    ) -> QualifiedOwner {
        var found = owner
        for name in names {
            guard case let .declared(owner) = found else { break }
            found = nestedType(named: name, in: owner, from: viewer, path: path, in: lookup)
        }
        return found
    }

    /// 타입(빈 사슬이면 모듈)에 중첩했거나 그 상위 타입에 중첩한 그 이름의 타입.
    ///
    /// `final class Factory: Provider {}` 의 `Factory.Env` 는 `Provider.Env` 다. 쓰는 자리에서 볼 수 없는 선언은
    /// 건너뛴다. 다른 파일의 `struct Screen { private struct Env {} }` 는 `extension Screen` 의 `Env` 가 아니고,
    /// 그 이름은 바깥의 `Env` 를 가리킨다. 보이는지 모르면 무엇을 가리키는지도 모른다.
    ///
    /// 주 선언을 찾는다. 타입이 직접 중첩한 것이 먼저고, 다음이 상위 타입에 중첩한 것이다. 직접 중첩한 것은 그 타입을
    /// 다른 경로로 확장한 익스텐션 안의 선언도 든다. `extension Network.Provider { class Env {} }` 의 `Env` 는
    /// `Actual.Provider.Env` 로 적어도 `Network.Provider.Env` 에 기록돼 있다. 적힌 사슬에서 먼저 찾고 없을 때만 다른
    /// 사슬을 찾아본다. 다른 사슬을 알려면 이름이 같은 익스텐션을 모두 풀어야 하고, 그 익스텐션이 다시 이 타입의
    /// 중첩 타입을 물을 수 있다. 상위 타입에서 찾은 것은 하나로 정해질 때만 믿는다. 상위 타입이 어느 타입인지
    /// 모르거나 서로 다른 상위 타입이 그 이름을 중첩했으면 어느 것인지 모른다. 익스텐션으로만 본
    /// 이름(`extension Network.Provider {}`)은 주 선언을 가리지 않는다. 주 선언을 어디서도 찾지 못했을 때만 그 이름이
    /// 답이다. 소스 밖의 타입을 확장한 것이다.
    func nestedType(
        named name: String, in scope: String, from viewer: String, path: String,
        in lookup: HTTPSupertypeLookup = HTTPSupertypeLookup()
    ) -> QualifiedOwner {
        func key(in holder: String) -> String { holder.isEmpty ? name : holder + "." + name }
        /// 그 타입들 안에 주 선언이 있는 것. 없거나 볼 수 없으면 `.undeclared`, 여럿이면 `.unknown` 이다.
        func primary(in holders: [String]) -> QualifiedOwner {
            var found: Set<String> = []
            for holder in holders {
                let key = key(in: holder)
                if !typeAliases[key, default: []].isEmpty { return .unknown }
                let visibility = typeAccess[key, default: []].map {
                    isVisible($0.access, declaredIn: holder, path: $0.path, from: viewer, path: path, in: lookup)
                }
                if visibility.contains(true) {
                    found.insert(key)
                } else if visibility.contains(nil) {
                    return .unknown
                }
            }
            guard let first = found.first else { return .undeclared }
            return found.count == 1 ? .declared(first) : .unknown
        }
        let written = primary(in: [scope])
        guard case .undeclared = written else { return written }
        let own = scope.isEmpty ? [scope] : spellings(of: scope, in: lookup)
        let direct = primary(in: own.filter { $0 != scope })
        guard case .undeclared = direct else { return direct }
        let extensionOnly = ([scope] + own).map(key(in:)).first {
            typeChains.contains($0) && typeAccess[$0, default: []].isEmpty
        }
        let extended = extensionOnly.map(QualifiedOwner.declared) ?? .undeclared
        guard !scope.isEmpty else { return extended }
        let supertypes = supertypes(of: scope, from: path, in: lookup)
        switch primary(in: supertypes.chains) {
        case .undeclared: return extended
        case let .declared(found): return supertypes.hasAmbiguousName ? .unknown : .declared(found)
        case .unknown: return .unknown
        }
    }
}
