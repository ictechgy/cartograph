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
    /// 상위 타입일 수 있는 프로젝트의 타입 사슬들. 상속 절이 경로를 적었고(`Network.Provider`) 그 경로를 선언한
    /// 자리에서 풀었으면 그 타입과, 같은 타입을 다른 경로로 확장한 익스텐션의 사슬이다. 그 밖에는 이름이 같은 것을
    /// 모두 담으므로 실제보다 많을 수 있다.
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
    /// 지금 상위 타입을 찾고 있는 사슬들. 다시 만나면 `A: B.X` 와 `B: A.Y` 처럼 서로를 알아야 풀리는 경로다.
    fileprivate var resolving: Set<String> = []
    /// 끝까지 찾은 사슬의 결과. 순환에 걸려 덜 찾은 결과는 넣지 않는다.
    fileprivate var finished: [String: HTTPSupertypes] = [:]
    /// 순환에 걸린 횟수.
    fileprivate var cycles = 0
    /// 상위 타입을 실제로 계산한 횟수. 타입마다 한 번을 넘지 않아야 한다.
    fileprivate(set) var computations = 0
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
        if let finished = lookup.finished[chain] { return finished }
        var result = HTTPSupertypes()
        guard lookup.resolving.insert(chain).inserted else {
            lookup.cycles += 1
            result.isComplete = false
            return result
        }
        defer { lookup.resolving.remove(chain) }
        let cycles = lookup.cycles
        lookup.computations += 1
        var visited: Set<String> = [chain]
        var pending = [chain]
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
        result.chains.sort()
        // 순환에 걸린 조회는 덜 찾은 것이다. 다른 자리에서 다시 찾으면 답이 다를 수 있다.
        if lookup.cycles == cycles { lookup.finished[chain] = result }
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
        return .exact(extensionChains(of: key, path: written.path, in: lookup).union([key]))
    }

    /// 같은 타입을 다른 경로로 확장한 익스텐션의 사슬들.
    ///
    /// `class Network: Actual {}` 의 `extension Network.Provider {}` 는 `Actual.Provider` 를 확장한다. 거기 적은
    /// 멤버는 `Network.Provider` 사슬에 기록되므로 주 선언과 함께 봐야 한다.
    private func extensionChains(of key: String, path: String, in lookup: HTTPSupertypeLookup) -> Set<String> {
        guard let name = key.split(separator: ".").last.map(String.init) else { return [] }
        return typeChainsByLastName[name, default: []].filter { chain in
            guard chain != key, typeAccess[chain, default: []].isEmpty else { return false }
            let components = chain.split(separator: ".").map(String.init)
            if case .declared(key) = qualifiedOwner(components, from: [], path: path, in: lookup) { return true }
            return false
        }
    }

    /// 타입 하나를 가리키는 사슬 모두. 주 선언의 사슬이 먼저고 그 타입을 다른 경로로 확장한 익스텐션의 사슬이 뒤따른다.
    ///
    /// 멤버는 적힌 사슬에 기록된다. `extension Network.Provider` 의 멤버를 `Actual.Provider` 에서 찾으려면, 또 그
    /// 반대로 찾으려면 두 사슬을 모두 봐야 한다.
    ///
    /// - Parameter path: 그 타입을 쓰는 파일.
    func spellings(of chain: String, path: String) -> [String] {
        let lookup = HTTPSupertypeLookup()
        var primary = chain
        if typeAccess[chain, default: []].isEmpty {
            let components = chain.split(separator: ".").map(String.init)
            if case let .declared(key) = qualifiedOwner(components, from: [], path: path, in: lookup) { primary = key }
        }
        return [primary] + extensionChains(of: primary, path: path, in: lookup).sorted()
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
    /// 주 선언을 찾는다. 타입이 직접 중첩한 것이 먼저고, 다음이 상위 타입에 중첩한 것이다. 상위 타입에서 찾은 것은
    /// 하나로 정해질 때만 믿는다. 상위 타입이 어느 타입인지 모르거나 서로 다른 상위 타입이 그 이름을 중첩했으면
    /// 어느 것인지 모른다. 익스텐션으로만 본 이름(`extension Network.Provider {}`)은 주 선언을 가리지 않는다. 주 선언을
    /// 어디서도 찾지 못했을 때만 그 이름이 답이다. 소스 밖의 타입을 확장한 것이다.
    private func nestedType(
        named name: String, in scope: String, from viewer: String, path: String, in lookup: HTTPSupertypeLookup
    ) -> QualifiedOwner {
        /// 그 타입 안에 주 선언이 있는 것. 없거나 볼 수 없으면 `.undeclared` 다.
        func primary(in holder: String) -> QualifiedOwner {
            let key = holder.isEmpty ? name : holder + "." + name
            if !typeAliases[key, default: []].isEmpty { return .unknown }
            let visibility = typeAccess[key, default: []].map {
                Self.isVisible($0.access, declaredIn: holder, path: $0.path, from: viewer, path: path)
            }
            if visibility.contains(true) { return .declared(key) }
            return visibility.contains(nil) ? .unknown : .undeclared
        }
        let direct = primary(in: scope)
        guard case .undeclared = direct else { return direct }
        let key = scope.isEmpty ? name : scope + "." + name
        let isExtended = typeChains.contains(key) && typeAccess[key, default: []].isEmpty
        let extended: QualifiedOwner = isExtended ? .declared(key) : .undeclared
        guard !scope.isEmpty else { return extended }
        let supertypes = supertypes(of: scope, in: lookup)
        var inherited: Set<String> = []
        for holder in supertypes.chains {
            switch primary(in: holder) {
            case let .declared(key): inherited.insert(key)
            case .unknown: return .unknown
            case .undeclared: continue
            }
        }
        guard let found = inherited.first else { return extended }
        return inherited.count == 1 && !supertypes.hasAmbiguousName ? .declared(found) : .unknown
    }
}
