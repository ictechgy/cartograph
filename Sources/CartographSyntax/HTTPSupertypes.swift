import SwiftSyntax

/// 타입이 상속하거나 준수하는 것 중 스캔한 소스에서 보이는 것.
struct HTTPSupertypes {
    /// 상위 타입 이름으로 끝나는 프로젝트의 타입 사슬들. 상속 절이 경로를 적었으면(`Network.Provider`) 그 경로로
    /// 끝나는 것만이다. 이름만으로 고르므로 실제보다 많을 수 있다.
    var chains: [String] = []
    /// 상위 타입을 모두 봤는지. 소스 밖의 타입이 있으면 거기서 온 메서드를 모른다.
    var isComplete = true
    /// 상위 타입 이름 하나가 프로젝트의 타입 사슬 여럿을 가리키는지. 그렇다면 `chains` 의 일부는 상위 타입이 아니다.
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
    mutating func addSupertypes(_ clause: InheritanceClauseSyntax?, to chain: [String]) {
        guard let clause else { return }
        let key = chain.joined(separator: ".")
        var pending = clause.inheritedTypes.map(\.type)
        while let type = pending.popLast() {
            if let composition = type.as(CompositionTypeSyntax.self) {
                pending += composition.elements.map(\.type)
            } else if let components = HTTPSyntax.typeComponents(type), !components.isEmpty {
                supertypeNames[key, default: []].insert(components.joined(separator: "."))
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
    func supertypes(of chain: String) -> HTTPSupertypes {
        var result = HTTPSupertypes()
        var visited: Set<String> = [chain]
        var pending = [chain]
        while let next = pending.popLast() {
            if chainsWithUnreadableSupertypes.contains(next) { result.isComplete = false }
            for written in supertypeNames[next, default: []] {
                let name = written.split(separator: ".").last.map(String.init) ?? written
                var declared = typeChainsByLastName[name, default: []]
                // 상속 절이 경로를 적었으면(`Network.Provider`) 그 경로로 끝나는 타입만 후보다. `Alpha.Provider` 는
                // 아니다. 맞는 타입이 없으면(모듈 이름을 붙인 경로) 이름으로 고른다.
                if written != name {
                    let qualified = declared.filter { $0 == written || $0.hasSuffix("." + written) }
                    if !qualified.isEmpty { declared = qualified }
                }
                let isKnown = declared.contains { isConcreteType($0) || protocolChains.contains($0) }
                if typeAliasNames.contains(name) || (!isKnown && !Self.inertSupertypes.contains(name)) {
                    result.isComplete = false
                }
                if declared.count > 1 { result.hasAmbiguousName = true }
                for inherited in declared where visited.insert(inherited).inserted {
                    result.chains.append(inherited)
                    pending.append(inherited)
                }
            }
        }
        result.chains.sort()
        return result
    }
}
