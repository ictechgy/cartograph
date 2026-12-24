import SwiftSyntax

/// 상속 절에 적힌 타입 하나.
struct HTTPWrittenSupertype: Hashable, Sendable {
    /// 적힌 이름(`Provider`, `Network.Provider`).
    let path: String
    /// 그 이름을 찾기 시작하는 타입 사슬. 파일 최상위의 선언과 익스텐션은 비어 있다.
    let scope: String
}

/// 타입이 상속하거나 준수하는 것 중 스캔한 소스에서 보이는 것.
struct HTTPSupertypes {
    /// 상위 타입일 수 있는 프로젝트의 타입 사슬들. 상속 절이 경로를 적었고(`Network.Provider`) 그 경로를 선언한
    /// 자리에서 풀었으면 그 타입 하나다. 그 밖에는 이름이 같은 것을 모두 담으므로 실제보다 많을 수 있다.
    var chains: [String] = []
    /// 상위 타입을 모두 봤는지. 소스 밖의 타입이 있으면 거기서 온 메서드를 모른다.
    var isComplete = true
    /// 상위 타입 하나가 프로젝트의 타입 사슬 여럿 가운데 어느 것인지 모르는지. 그렇다면 `chains` 의 일부는 상위
    /// 타입이 아니다.
    var hasAmbiguousName = false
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
    /// - Parameter isExtension: 익스텐션의 상속 절인지. 익스텐션은 파일 최상위에 있어 이름을 모듈에서부터 찾는다.
    mutating func addSupertypes(_ clause: InheritanceClauseSyntax?, to chain: [String], isExtension: Bool) {
        guard let clause else { return }
        let key = chain.joined(separator: ".")
        let scope = isExtension ? "" : chain.dropLast().joined(separator: ".")
        var pending = clause.inheritedTypes.map(\.type)
        while let type = pending.popLast() {
            if let composition = type.as(CompositionTypeSyntax.self) {
                pending += composition.elements.map(\.type)
            } else if let components = HTTPSyntax.typeComponents(type), !components.isEmpty {
                supertypeNames[key, default: []].insert(
                    HTTPWrittenSupertype(path: components.joined(separator: "."), scope: scope)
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
    func supertypes(of chain: String) -> HTTPSupertypes { supertypes(of: chain, resolving: []) }

    /// - Parameter resolving: 상속 절의 경로를 풀려고 상위 타입을 찾고 있는 사슬들. `A: B.X` 와 `B: A.Y` 처럼 서로의
    ///   상위 타입을 알아야 풀리는 경로는 풀지 못한다고 한다.
    func supertypes(of chain: String, resolving: Set<String>) -> HTTPSupertypes {
        var result = HTTPSupertypes()
        guard !resolving.contains(chain) else {
            result.isComplete = false
            return result
        }
        let resolving = resolving.union([chain])
        var visited: Set<String> = [chain]
        var pending = [chain]
        while let next = pending.popLast() {
            if chainsWithUnreadableSupertypes.contains(next) { result.isComplete = false }
            for written in supertypeNames[next, default: []] {
                let components = written.path.split(separator: ".").map(String.init)
                guard let name = components.last else { continue }
                let proven = chains(writtenAs: components, in: written.scope, resolving: resolving)
                // 경로를 증명하지 못하면 이름이 같은 타입을 모두 남긴다. 끝이 같은 하나로 좁히지 않는다.
                let declared = proven ?? typeChainsByLastName[name, default: []]
                let isKnown = declared.contains { isConcreteType($0) || protocolChains.contains($0) }
                if proven == nil || typeAliasNames.contains(name) || (!isKnown && !Self.inertSupertypes.contains(name)) {
                    result.isComplete = false
                }
                if proven == nil || declared.count > 1 { result.hasAmbiguousName = true }
                for inherited in declared where visited.insert(inherited).inserted {
                    result.chains.append(inherited)
                    pending.append(inherited)
                }
            }
        }
        result.chains.sort()
        return result
    }

    /// 상속 절에 적은 이름이 가리키는 타입 사슬들. 경로가 무엇을 가리키는지 증명하지 못하면 nil 이다.
    ///
    /// 이름 하나(`Provider`)는 그 이름으로 끝나는 타입 모두다. 경로(`Network.Provider`)는 첫 이름을 선언한 자리에서
    /// 찾고 나머지를 그 타입과 상위 타입에서 찾는다. `class Network: Actual {}` 면 `Actual.Provider` 다. 끝이 같은
    /// `Zeta.Network.Provider` 가 아니다. 첫 이름이 소스의 타입이 아니면 모듈 이름이거나 소스 밖의 타입이라 이름으로
    /// 고른다. 별칭(`typealias Network = Actual`)을 거치거나 찾은 타입에 그 이름이 없으면 증명하지 못한 것이다.
    private func chains(writtenAs components: [String], in scope: String, resolving: Set<String>) -> Set<String>? {
        let named = typeChainsByLastName[components[components.count - 1], default: []]
        guard components.count > 1 else { return named }
        let scope = scope.split(separator: ".").map(String.init)
        if case .undeclared = qualifiedOwner([components[0]], from: scope, path: nil, resolving: resolving) { return named }
        guard case let .declared(key) = qualifiedOwner(components, from: scope, path: nil, resolving: resolving) else {
            return nil
        }
        return [key]
    }
}
