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
    /// 그 타입의 멤버가 기록됐을 수 있는 프로젝트의 타입 사슬들. 물은 사슬은 빠진다.
    ///
    /// 상위 타입의 사슬과, 그 타입과 상위 타입을 다른 경로로 확장한 익스텐션의 사슬이다. `class Network: Actual {}`
    /// 의 `extension Network.Provider` 가 적은 멤버와 준수는 `Network.Provider` 사슬에 기록되므로
    /// `Actual.Provider` 를 물으면 그 사슬도 든다. 상속 절이 경로를 적었고(`Network.Provider`) 그 경로를 선언한
    /// 자리에서 풀었으면 그 타입 하나다. 그 밖에는 이름이 같은 것을 모두 담으므로 실제보다 많을 수 있다.
    var chains: [String] = []
    /// 상위 타입을 모두 봤는지. 소스 밖의 타입이 있으면 거기서 온 메서드를 모른다.
    var isComplete = true
    /// 상위 타입 하나가 프로젝트의 타입 사슬 여럿 가운데 어느 것인지 모르는지. 그렇다면 `chains` 의 일부는 상위
    /// 타입이 아니다.
    var hasAmbiguousName = false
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

    /// 지금 풀고 있는 단계들. 다시 만나면 `A: B.X` 와 `B: A.Y` 처럼 서로를 알아야 풀리는 것이다.
    private var active: Set<Step> = []
    /// 끝까지 푼 결과. 순환에 걸려 덜 푼 결과는 넣지 않는다.
    fileprivate var supertypes: [String: HTTPSupertypes] = [:]
    fileprivate var spellings: [String: [String]] = [:]
    fileprivate var extended: [String: Set<String>] = [:]
    /// 순환에 걸린 횟수.
    private var cycles = 0
    /// 상위 타입을 실제로 계산한 횟수. 타입마다 한 번을 넘지 않아야 한다.
    fileprivate(set) var computations = 0

    /// 단계 하나를 푼다. 끝난 것은 다시 풀지 않고, 풀고 있는 것을 다시 만나면 `cyclic` 을 답으로 준다.
    fileprivate func resolve<Value>(
        _ step: Step, key: String, cached: ReferenceWritableKeyPath<HTTPSupertypeLookup, [String: Value]>,
        cyclic: Value, _ compute: () -> Value
    ) -> Value {
        if let value = self[keyPath: cached][key] { return value }
        guard active.insert(step).inserted else {
            cycles += 1
            return cyclic
        }
        defer { active.remove(step) }
        let before = cycles
        let value = compute()
        // 순환에 걸린 조회는 덜 푼 것이다. 다른 자리에서 다시 풀면 답이 다를 수 있다.
        if cycles == before { self[keyPath: cached][key] = value }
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
    func supertypes(of chain: String) -> HTTPSupertypes { supertypes(of: chain, in: HTTPSupertypeLookup()) }

    /// - Parameter lookup: 이 조회가 이어 쓰는 상태. 끝난 사슬은 다시 계산하지 않고, 찾는 중인 사슬을 다시 만나면
    ///   풀지 못한다고 한다.
    func supertypes(of chain: String, in lookup: HTTPSupertypeLookup) -> HTTPSupertypes {
        // 익스텐션에 적힌 사슬을 물어도 그 타입의 주 선언에서 시작한다. 상속 절은 사슬마다 따로 기록된다.
        let own = spellings(of: chain, in: lookup)
        var result = lookup.resolve(
            .supertypes(own[0]), key: own[0], cached: \.supertypes, cyclic: HTTPSupertypes(isComplete: false)
        ) { inherited(by: own, in: lookup) }
        result.chains = (own.filter { $0 != chain } + result.chains).sorted()
        return result
    }

    /// 타입 하나를 가리키는 사슬들의 상속 절을 모두 따라간 것. 그 사슬들은 결과에 없다.
    private func inherited(by own: [String], in lookup: HTTPSupertypeLookup) -> HTTPSupertypes {
        var result = HTTPSupertypes()
        lookup.computations += 1
        var visited = Set(own)
        var pending = own
        while let next = pending.popLast() {
            if chainsWithUnreadableSupertypes.contains(next) { result.isComplete = false }
            for written in supertypeNames[next, default: []] {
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
                for inherited in declared where visited.insert(inherited).inserted {
                    result.chains.append(inherited)
                    pending.append(inherited)
                }
            }
        }
        return result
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
            let extended = extendedTypes(by: chain, in: lookup)
            // 파일마다 다른 타입을 확장한 사슬은 어느 하나의 것이 아니다.
            if extended.count == 1, let key = extended.first { primary = key }
            guard let name = primary.split(separator: ".").last.map(String.init) else { return [chain] }
            let extensions = typeChainsByLastName[name, default: []].filter {
                $0 != primary && extendedTypes(by: $0, in: lookup).contains(primary)
            }
            return [primary] + extensions.sorted()
        }
    }

    /// 익스텐션으로만 본 사슬이 확장하는 타입들. 주 선언이 그 사슬에 있거나 소스에서 찾지 못하면 비어 있다.
    ///
    /// 익스텐션이 있는 파일마다 그 파일에서 보이는 이름으로 푼다. `private class Network: Actual {}` 와 같은 파일의
    /// `extension Network.Provider` 는 `Actual.Provider` 를 확장한다. 그 익스텐션의 멤버를 다른 파일에서 쓸 수
    /// 있는지는 멤버의 접근 수준이 따로 말한다.
    private func extendedTypes(by chain: String, in lookup: HTTPSupertypeLookup) -> Set<String> {
        guard typeAccess[chain, default: []].isEmpty, let paths = extensionPaths[chain] else { return [] }
        return lookup.resolve(.extended(chain), key: chain, cached: \.extended, cyclic: []) {
            let components = chain.split(separator: ".").map(String.init)
            return paths.reduce(into: Set<String>()) { result, path in
                guard case let .declared(key) = qualifiedOwner(components, from: [], path: path, in: lookup) else { return }
                if key != chain { result.insert(key) }
            }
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

    /// 한정자의 첫 이름을 안쪽 타입부터 모듈까지 찾고, 나머지 이름은 찾은 타입에서 차례로 찾는다.
    ///
    /// - Parameters:
    ///   - path: 한정자를 쓴 파일.
    ///   - lookup: 이 조회가 이어 쓰는 상위 타입 조회 상태.
    func qualifiedOwner(
        _ qualifier: [String], from chain: [String], path: String, in lookup: HTTPSupertypeLookup = HTTPSupertypeLookup()
    ) -> QualifiedOwner {
        guard let root = qualifier.first else { return .undeclared }
        let first = lexicalType(named: root, from: chain, path: path, in: lookup)
        let viewer = chain.joined(separator: ".")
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
    /// `Actual.Provider.Env` 로 적어도 `Network.Provider.Env` 에 기록돼 있다. 상위 타입에서 찾은 것은 하나로 정해질
    /// 때만 믿는다. 상위 타입이 어느 타입인지 모르거나 서로 다른 상위 타입이 그 이름을 중첩했으면 어느 것인지
    /// 모른다. 익스텐션으로만 본 이름(`extension Network.Provider {}`)은 주 선언을 가리지 않는다. 주 선언을
    /// 어디서도 찾지 못했을 때만 그 이름이 답이다. 소스 밖의 타입을 확장한 것이다.
    private func nestedType(
        named name: String, in scope: String, from viewer: String, path: String, in lookup: HTTPSupertypeLookup
    ) -> QualifiedOwner {
        func key(in holder: String) -> String { holder.isEmpty ? name : holder + "." + name }
        /// 그 타입들 안에 주 선언이 있는 것. 없거나 볼 수 없으면 `.undeclared`, 여럿이면 `.unknown` 이다.
        func primary(in holders: [String]) -> QualifiedOwner {
            var found: Set<String> = []
            for holder in holders {
                let key = key(in: holder)
                if !typeAliases[key, default: []].isEmpty { return .unknown }
                let visibility = typeAccess[key, default: []].map {
                    Self.isVisible($0.access, declaredIn: holder, path: $0.path, from: viewer, path: path)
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
        let own = scope.isEmpty ? [scope] : spellings(of: scope, in: lookup)
        let direct = primary(in: own)
        guard case .undeclared = direct else { return direct }
        let extensionOnly = ([scope] + own).map(key(in:)).first {
            typeChains.contains($0) && typeAccess[$0, default: []].isEmpty
        }
        let extended = extensionOnly.map(QualifiedOwner.declared) ?? .undeclared
        guard !scope.isEmpty else { return extended }
        let supertypes = supertypes(of: scope, in: lookup)
        switch primary(in: supertypes.chains.filter { !own.contains($0) }) {
        case .undeclared: return extended
        case let .declared(found): return supertypes.hasAmbiguousName ? .unknown : .declared(found)
        case .unknown: return .unknown
        }
    }
}
