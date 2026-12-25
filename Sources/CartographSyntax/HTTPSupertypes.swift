import SwiftSyntax

/// 상속 절에 적힌 타입 하나.
struct HTTPWrittenSupertype: Hashable, Sendable {
    /// 적힌 이름(`Provider`, `Network.Provider`).
    let name: String
    /// 그 이름을 찾기 시작하는 타입 사슬. 파일 최상위의 선언과 익스텐션은 비어 있다.
    let scope: String
    /// 상속 절이 있는 파일. 모르면 빈 문자열이다. 그 파일에서 볼 수 없는 타입은 이 이름이 가리키는 것이 아니다.
    let path: String
    /// 상속 절을 감싼 `#if` 마다 그 절이 든 가지(`HTTPSyntax.conditionalBranches`).
    let branches: [Int: Int]
}

/// 별칭 선언 하나와 그것을 볼 수 있는 범위.
struct HTTPTypeAliasSite: Hashable, Sendable {
    /// 별칭의 사슬(`Outer.Backend`).
    let chain: String
    let access: HTTPCallableTraits.Access
    /// 선언이 있는 파일. 모르면 빈 문자열이다.
    let path: String
    /// 가리키는 타입의 이름들. 이름으로 읽지 못한 타입(`[String]`, 함수 타입)이면 nil 이다.
    let target: [String]?
    /// 대상에 제네릭 인자를 적었으면(`Endpoint<Int>`) 그 표기. 없으면 빈 문자열이다. 그 별칭으로 적은 익스텐션은
    /// `where T == Int` 처럼 그 인자일 때만의 것이다.
    let specialization: String

    /// 제네릭 인자를 적은 별칭이면 그 별칭 선언을 가리키는 값. 없으면 빈 문자열이다.
    ///
    /// 인자의 표기는 별칭을 선언한 자리에서 푼다. `A.swift` 와 `main.swift` 가 저마다 `private struct Marker` 를 두면
    /// 두 파일의 `Endpoint<Marker>` 는 표기가 같아도 다른 타입이다. 같은 별칭 선언을 거친 것끼리만 같은 조건이다.
    var specializationSite: String {
        specialization.isEmpty ? "" : [specialization, chain, path].joined(separator: "\0")
    }
    /// `#if` 안에 있어 빌드에 따라 없을 수 있는지.
    let isConditional: Bool
    /// 별칭을 감싼 `#if` 마다 그 선언이 든 가지(`HTTPSyntax.conditionalBranches`).
    let branches: [Int: Int]
}

/// 익스텐션 하나의 자리. 그 파일과, 거기서 그것을 감싼 `#if` 마다 든 가지(`HTTPSyntax.conditionalBranches`)다.
struct HTTPExtensionSite: Hashable, Sendable {
    let path: String
    let branches: [Int: Int]

    /// `path` 파일에서 그 가지들에 든 선언이 이 익스텐션과 함께 컴파일될 수 있는지.
    ///
    /// 같은 파일에서 같은 `#if` 의 다른 가지에 든 선언만 아니다. 다른 파일의 빌드 조건은 견주지 않는다.
    func isCompiled(with branches: [Int: Int], at path: String) -> Bool {
        path != self.path || branches.allSatisfy { conditional, branch in
            self.branches[conditional].map { $0 == branch } ?? true
        }
    }

    /// 이 익스텐션이 컴파일되는 빌드에는 `path` 파일에서 그 가지들에 든 선언도 언제나 있는지.
    ///
    /// 선언을 감싼 가지가 모두 익스텐션도 감싼 것이어야 한다. 익스텐션 밖의 `#if MOCK` 안에 든 선언은 함께 컴파일될 수
    /// 있지만 언제나 있지는 않다. 다른 파일의 선언은 `#if` 밖에 있을 때만 언제나 있다고 본다.
    func guarantees(_ branches: [Int: Int], at path: String) -> Bool {
        branches.isEmpty || (path == self.path && branches.allSatisfy { self.branches[$0.key] == $0.value })
    }
}

/// 익스텐션 하나와 함께 컴파일될 수 있는 주 선언 하나에서 읽은 것.
struct HTTPCompiledPrimary {
    /// 주 선언이 있는 파일. 모르면 빈 문자열이다.
    let path: String
    /// 바로 이 선언에 적힌 접근 수준.
    let access: HTTPCallableTraits.Access
    /// 이 선언이 적은 제네릭 매개변수 이름. 감싸는 타입의 것은 들지 않는다.
    let genericParameters: Set<String>
    /// 익스텐션이 컴파일되는 빌드에 언제나 있는 선언인지.
    let isGuaranteed: Bool
}

/// 주 선언 하나. 사슬과, 그 사슬을 파일마다 따로 선언했으면 그 가운데 어느 파일의 선언인지다.
///
/// `A.swift` 와 `main.swift` 가 저마다 `private class Network` 를 선언하면 `Network.Provider.Env` 는 파일마다 다른
/// 타입이다. `main.swift` 에 적은 `Actual.Provider.Env` 가 `A.swift` 의 선언을 가리키면 그 타입의 멤버와 상위 타입도
/// `A.swift` 의 선언에서 찾는다. 이름을 쓴 파일의 `Network` 로 다시 풀면 다른 타입의 것을 읽는다.
struct HTTPDeclaredType: Hashable, Sendable {
    let chain: String
    /// 그 선언이 있는 파일. 선언을 찾지 못한 사슬이면 그것을 적은 파일이다. 주 선언을 파일마다 따로 한 사슬일 때만
    /// 있다. nil 이면 그 사슬의 선언 모두다.
    let path: String?

    /// 어느 파일의 선언인지 가리지 않는 사슬.
    init(_ chain: String) { self.init(chain: chain, path: nil) }

    fileprivate init(chain: String, path: String?) {
        self.chain = chain
        self.path = path
    }
}

extension HTTPDeclaredType: Comparable {
    static func < (lhs: Self, rhs: Self) -> Bool { (lhs.chain, lhs.path ?? "") < (rhs.chain, rhs.path ?? "") }
}

/// 타입 하나의 멤버가 기록된 사슬 하나와, 그 사슬에 기록된 것 가운데 그 타입의 것이 있는 파일.
///
/// 멤버·상속 절·중첩 타입은 적힌 사슬에 기록된다. 같은 표기도 파일마다 다른 타입을 가리킨다. `A.swift` 의
/// `private class Network: Actual {}` 와 `main.swift` 의 `private class Network: Other {}` 가 있으면 두 파일의
/// `extension Network.Provider` 는 `Actual.Provider` 와 `Other.Provider` 를 따로 확장한다. 사슬만 보고 모으면 한
/// 타입의 멤버가 다른 타입의 것이 된다. 어느 파일의 것인지는 `HTTPDeclarationSurface.holds(_:recordedAt:)` 가 가린다.
struct HTTPTypeSpelling: Hashable, Sendable {
    let chain: String
    /// 그 타입의 것이 기록된 파일들. nil 이면 `foreign` 을 뺀 모든 파일이다.
    fileprivate var files: Set<String>?
    /// 그 사슬이 다른 타입을 가리키는 파일들.
    fileprivate var foreign: Set<String> = []
    /// 그 사슬로 적은 익스텐션이 이 타입을 확장한다고 푼 파일들. `viewer` 가 보는 선언과 무관하게 이 타입의 것이다.
    fileprivate var extending: Set<String> = []
    /// 이 타입의 선언이 있는 파일. 주 선언을 파일마다 따로 한 사슬(`private class Network`)일 때만 있다. 그 파일이
    /// 보는 선언에 적은 것만 이 타입의 것이다.
    fileprivate var viewer: String?

    /// 그 사슬에 기록된 것이 모두 그 타입의 것이라고 본다.
    init(_ chain: String) { self.chain = chain }

    /// 파일을 가리지 않고 사슬 전체를 가리키는지.
    fileprivate var isWhole: Bool { files == nil && foreign.isEmpty && extending.isEmpty && viewer == nil }
}

extension HTTPTypeSpelling: Comparable {
    static func < (lhs: Self, rhs: Self) -> Bool { lhs.order.lexicographicallyPrecedes(rhs.order) }

    /// 같은 표면이면 언제나 같은 순서가 되도록 견주는 값.
    private var order: [String] {
        [chain, viewer ?? ""] + [files ?? [], foreign, extending].map { $0.sorted().joined(separator: "\0") }
    }
}

/// 사슬 하나와, 거기 기록된 것 가운데 물은 타입들의 것을 가르는 조건.
struct HTTPTypeRecords {
    let chain: String
    /// 그 파일에서 그 사슬에 기록한 것이 물은 타입들의 것인지.
    let holds: (String) -> Bool
}

/// 타입이 상속하거나 준수하는 것 중 스캔한 소스에서 보이는 것.
struct HTTPSupertypes {
    /// 물은 타입의 멤버가 기록된 사슬들. 주 선언의 사슬이 먼저고 그 타입을 다른 경로로 확장한 익스텐션의 사슬이
    /// 뒤따른다.
    ///
    /// `class Network: Actual {}` 의 `extension Network.Provider` 가 적은 멤버는 `Network.Provider` 사슬에
    /// 기록된다. 그것은 `Actual.Provider` 가 직접 선언한 멤버지 물려받은 멤버가 아니다.
    var own: [HTTPTypeSpelling] = []
    /// 상위 타입일 수 있는 프로젝트의 타입들. 상위 타입을 다른 경로로 확장한 익스텐션의 사슬도 든다.
    ///
    /// 상속 절에 적은 이름(`Env`)이나 경로(`Network.Provider`)를 선언한 자리에서 풀었으면 그 타입 하나다. 그 밖에는
    /// 이름이 같은 것을 모두 담으므로 실제보다 많을 수 있다.
    var chains: [HTTPTypeSpelling] = []
    /// 상위 타입을 모두 봤는지. 소스 밖의 타입이 있으면 거기서 온 메서드를 모른다.
    var isComplete = true
    /// 상위 타입 하나가 프로젝트의 타입 사슬 여럿 가운데 어느 것인지 모르는지. 그렇다면 `chains` 의 일부는 상위
    /// 타입이 아니다.
    var hasAmbiguousName = false

    /// 그 타입의 멤버가 기록됐을 수 있는 사슬 모두. 직접 선언한 것이 먼저다.
    var memberChains: [HTTPTypeSpelling] { own + chains }
}

/// 한정자(`Env`, `Outer.Env`)나 적힌 타입 사슬이 쓴 자리에서 가리키는 타입.
enum HTTPQualifiedOwner: Hashable {
    /// 소스에 선언된 타입.
    case declared(HTTPDeclaredType)
    /// 별칭을 거쳐 무엇인지 모른다.
    case unknown
    /// 소스에 없는 타입이거나 모듈 이름이다.
    case undeclared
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
        /// 파일 하나에 적힌 사슬이 가리키는 타입.
        case written(String)
    }

    /// 지금 풀고 있는 단계 → 들어온 순서. 다시 만나면 `A: B.X` 와 `B: A.Y` 처럼 서로를 알아야 풀리는 것이다.
    private var active: [Step: Int] = [:]
    /// 끝까지 푼 결과. 덜 푼 답에 기댄 결과는 넣지 않는다.
    fileprivate var supertypes: [String: HTTPSupertypes] = [:]
    fileprivate var spellings: [String: [HTTPTypeSpelling]] = [:]
    fileprivate var written: [String: HTTPQualifiedOwner] = [:]
    /// 지금 단계를 푸는 동안 다시 만난 단계 가운데 가장 먼저 들어온 것의 순서. 없으면 `Int.max` 다.
    private var reentered = Int.max
    /// 상위 타입을 실제로 계산한 횟수. 타입마다 한 번을 넘지 않아야 한다.
    fileprivate(set) var computations = 0
    /// 익스텐션이 확장한 타입의 제네릭 매개변수를 찾느라 주 선언을 본 횟수. 타입마다 한 번을 넘지 않아야 한다.
    fileprivate(set) var genericParameterVisits = 0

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
        let branches = HTTPSyntax.conditionalBranches(around: clause)
        var pending = clause.inheritedTypes.map(\.type)
        while let type = pending.popLast() {
            if let composition = type.as(CompositionTypeSyntax.self) {
                pending += composition.elements.map(\.type)
            } else if let components = HTTPSyntax.typeComponents(type), !components.isEmpty {
                supertypeNames[key, default: []].insert(
                    HTTPWrittenSupertype(
                        name: components.joined(separator: "."), scope: scope, path: path, branches: branches
                    )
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

    /// 타입의 상위 타입을 끝까지 따라간 것.
    ///
    /// - Parameters:
    ///   - type: 주 선언. `private class Network` 를 파일마다 따로 선언했으면 그 파일의 선언이 적은 것만 따라간다.
    ///     파일을 아는 사슬은 `declaredType(writtenAs:at:in:)` 으로 먼저 푼다.
    ///   - lookup: 이 조회가 이어 쓰는 상태. 끝난 사슬은 다시 계산하지 않고, 찾는 중인 사슬을 다시 만나면 풀지
    ///     못한다고 한다.
    func supertypes(
        of type: HTTPDeclaredType, in lookup: HTTPSupertypeLookup = HTTPSupertypeLookup()
    ) -> HTTPSupertypes {
        // 익스텐션에 적힌 사슬을 물어도 그 타입의 주 선언에서 시작한다. 상속 절은 사슬마다 따로 기록된다.
        let own = spellings(of: type, in: lookup)
        // 파일마다 다른 타입인 사슬만 어느 파일의 선언인지에 따라 답이 다르다.
        let key = own[0].viewer.map { own[0].chain + "\0" + $0 } ?? own[0].chain
        var result = lookup.resolve(
            .supertypes(key), key: key, cached: \.supertypes, cyclic: HTTPSupertypes(isComplete: false)
        ) { inherited(by: own, in: lookup) }
        result.own = own
        return result
    }

    /// 파일을 모르는 사슬의 상위 타입. 익스텐션에만 적힌 사슬이면 그것이 확장하는 타입이 하나일 때 그 타입의 것이고,
    /// 파일마다 따로 선언한 사슬이면 모든 선언의 것을 합친다.
    func supertypes(of chain: String, in lookup: HTTPSupertypeLookup = HTTPSupertypeLookup()) -> HTTPSupertypes {
        supertypes(of: HTTPDeclaredType(chain), in: lookup)
    }

    /// 타입 하나의 사슬들에 적힌 상속 절을 모두 따라간 것. 그 사슬들은 결과에 없다.
    ///
    /// 상속 절은 그 타입의 것만 따라간다. 같은 사슬이라도 다른 파일에서 다른 타입을 확장한 익스텐션의 준수 선언은
    /// 그 타입의 것이 아니다. 상속 절이 적은 타입의 상속 절은 그 타입의 선언이 있는 파일의 것을 따라간다. 경로를 풀어
    /// 찾은 타입(`Actual.Provider.Env`)은 찾은 선언의 파일이고, 이름으로 고른 타입은 그 절이 있는 파일에서 본 것이다.
    /// `A.swift` 의 `class Screen: Network` 는 `A.swift` 의 `private class Network` 를 물려받는다.
    private func inherited(by own: [HTTPTypeSpelling], in lookup: HTTPSupertypeLookup) -> HTTPSupertypes {
        var result = HTTPSupertypes()
        lookup.computations += 1
        var visited = Set(own)
        var supertypes: Set<HTTPTypeSpelling> = []
        var pending = own
        while let next = pending.popLast() {
            if chainsWithUnreadableSupertypes.contains(next.chain) { result.isComplete = false }
            for written in supertypeNames[next.chain, default: []] where holds(next, recordedAt: written.path) {
                guard let declared = self.supertypes(writtenAs: written, in: lookup) else { continue }
                if declared.hasAmbiguousName { result.hasAmbiguousName = true }
                if !declared.isComplete { result.isComplete = false }
                for inherited in declared.chains where visited.insert(inherited).inserted {
                    // 이름으로 고른 사슬이 물은 타입의 사슬이면 물려받은 것이 아니다.
                    let isOwn = own.contains { $0 == inherited || (inherited.isWhole && $0.chain == inherited.chain) }
                    if !isOwn { supertypes.insert(inherited) }
                    pending.append(inherited)
                }
            }
        }
        result.chains = supertypes.sorted()
        return result
    }

    /// 상속 절에 적힌 타입 하나가 가리킬 수 있는 사슬들과, 이름이 같은 것을 가리지 못했는지, 모두 아는 타입인지.
    /// 이름을 읽지 못하면 nil 이다.
    private func supertypes(
        writtenAs written: HTTPWrittenSupertype, in lookup: HTTPSupertypeLookup
    ) -> (chains: Set<HTTPTypeSpelling>, hasAmbiguousName: Bool, isComplete: Bool)? {
        guard let name = written.name.split(separator: ".").last.map(String.init) else { return nil }
        let named = Set(typeChainsByLastName[name, default: []].map { spelling(of: $0, seenFrom: written.path) })
        let declared: Set<HTTPTypeSpelling>
        var hasAmbiguousName = false
        var isComplete = true
        switch chains(writtenAs: written, in: lookup) {
        case let .exact(chains): declared = chains
        case .named:
            declared = named
            hasAmbiguousName = named.count > 1
        case .unproven:
            // 경로를 증명하지 못하면 이름이 같은 타입을 모두 남긴다. 끝이 같은 하나로 좁히지 않는다.
            declared = named
            hasAmbiguousName = true
            isComplete = false
        }
        let isKnown = declared.contains { isConcreteType($0.chain) || protocolChains.contains($0.chain) }
        if mayNameAlias(name, from: written.path) || (!isKnown && !Self.inertSupertypes.contains(name)) {
            isComplete = false
        }
        return (declared, hasAmbiguousName, isComplete)
    }

    // MARK: 사슬과 파일

    /// 그 사슬에 `path` 파일에서 기록한 것이 그 타입의 것인지.
    ///
    /// 그 파일의 익스텐션이 이 타입을 확장한다고 풀었으면 그렇다. 풀지 않은 파일은 그 파일에서 보이는 선언으로
    /// 가린다. `A.swift` 와 `main.swift` 가 저마다 `private class Network: Actual {}` 를 선언했으면 두 `Network` 는
    /// 다른 타입이지만, `main.swift` 의 `extension Network.Provider.Env` 는 `A.swift` 가 선언한
    /// `Actual.Provider.Env` 를 확장한다. 첫 이름이 파일마다 다르다고 그 익스텐션을 빼면 안 된다.
    func holds(_ spelling: HTTPTypeSpelling, recordedAt path: String) -> Bool {
        guard !spelling.foreign.contains(path), spelling.files?.contains(path) != false else { return false }
        return spelling.extending.contains(path)
            || isSameDeclaration(of: spelling.chain, recordedAt: path, seenFrom: spelling.viewer)
    }

    /// `path` 파일에 있는 그 사슬의 주 선언이 그 타입의 것인지. 가를 수 없으면 그렇다고 본다.
    func declares(_ type: HTTPDeclaredType, at path: String) -> Bool {
        isSameDeclaration(of: type.chain, recordedAt: path, seenFrom: type.path)
    }

    /// 사슬마다 한 번씩, 거기 기록된 것 가운데 그 타입들의 것을 가르는 조건. 순서는 처음 나온 대로다.
    ///
    /// 같은 사슬이 두 번 들면(이름으로 고른 것과 경로로 푼 것) 한 선언을 두 번 세지 않도록 합친다.
    func records(of spellings: [HTTPTypeSpelling]) -> [HTTPTypeRecords] {
        var order: [String] = []
        var grouped: [String: [HTTPTypeSpelling]] = [:]
        for spelling in spellings {
            if grouped[spelling.chain] == nil { order.append(spelling.chain) }
            grouped[spelling.chain, default: []].append(spelling)
        }
        return order.map { chain in
            let group = grouped[chain, default: []]
            return HTTPTypeRecords(chain: chain) { path in group.contains { holds($0, recordedAt: path) } }
        }
    }

    /// 주 선언을 파일마다 따로 했고 그 가운데 그 파일에서만 보이는 것이 있는 사슬인지. 감싸는 타입이 그래도 그렇다.
    ///
    /// `A.swift` 와 `main.swift` 가 저마다 `private class Network` 를 선언하면 `Network` 는 두 타입이고, 거기 중첩한
    /// `Network.Provider` 도 두 타입이다. 멤버와 상속 절은 사슬 하나에 함께 기록되므로 어느 선언의 것인지는 적힌
    /// 파일로 가른다.
    private func isDeclaredPerFile(_ chain: String) -> Bool {
        prefixes(of: chain).contains { scopedDeclarationPaths(of: $0) != nil }
    }

    /// 사슬과 그것을 감싸는 사슬들. 바깥이 먼저다.
    private func prefixes(of chain: String) -> [String] {
        let components = chain.split(separator: ".")
        return components.indices.map { components[...$0].joined(separator: ".") }
    }

    /// 주 선언을 파일마다 따로 한 사슬이면 그 파일에서만 보이는 선언이 있는 파일들. 아니면 nil 이다.
    private func scopedDeclarationPaths(of chain: String) -> Set<String>? {
        let declarations = typeAccess[chain, default: []]
        guard declarations.count > 1, Set(declarations.map(\.path)).count > 1 else { return nil }
        let scoped = Set(declarations.filter { $0.access < .internalAccess }.map(\.path))
        return scoped.isEmpty ? nil : scoped
    }

    /// `declarationPath` 파일에서 그 사슬에 적은 것이 `path` 파일에서 보는 선언의 것인지. 가를 수 없으면 그렇다고 본다.
    ///
    /// 보는 파일에 그 파일에 한정된 선언이 있으면 그 선언이 다른 파일의 선언을 가린다. 없으면 다른 파일에 한정된
    /// 선언은 보이지 않는다. 다른 파일의 `private class Network { class Provider {} }` 가 적은 `Network.Provider` 는
    /// 이 파일의 `Network` 에 중첩한 타입이 아니다.
    private func isSameDeclaration(of chain: String, recordedAt declarationPath: String, seenFrom path: String?) -> Bool {
        guard let path, !path.isEmpty, !declarationPath.isEmpty, path != declarationPath else { return true }
        for prefix in prefixes(of: chain) {
            guard let scoped = scopedDeclarationPaths(of: prefix) else { continue }
            if scoped.contains(path) { return false }
            // 이 파일에서 보이는 선언이 하나도 없으면 어느 선언을 묻는지 모른다.
            guard typeAccess[prefix, default: []].contains(where: { $0.access >= .internalAccess }) else { continue }
            if scoped.contains(declarationPath) { return false }
        }
        return true
    }

    /// `path` 파일에서 본 그 사슬의 주 선언. 파일마다 다른 타입인 사슬만 파일을 기억한다.
    func type(_ chain: String, seenFrom path: String?) -> HTTPDeclaredType {
        HTTPDeclaredType(chain: chain, path: path.flatMap { $0.isEmpty || !isDeclaredPerFile(chain) ? nil : $0 })
    }

    /// 두 주 선언이 같은 타입인지. 파일을 모르는 쪽은 사슬만 견준다.
    func isSame(_ type: HTTPDeclaredType, as other: HTTPDeclaredType) -> Bool {
        type.chain == other.chain
            && isSameDeclaration(of: type.chain, recordedAt: type.path ?? "", seenFrom: other.path)
    }

    /// `path` 파일에서 본 주 선언의 사슬.
    private func spelling(of chain: String, seenFrom path: String?) -> HTTPTypeSpelling {
        var result = HTTPTypeSpelling(chain)
        result.viewer = type(chain, seenFrom: path).path
        return result
    }

    /// 상속 절에 적은 이름이 가리키는 타입들을 어떻게 골랐는지.
    private enum WrittenChains {
        /// 이름이나 경로를 선언한 자리에서 풀었다. 그 타입과, 같은 타입을 다른 경로로 확장한 익스텐션의 사슬이다.
        case exact(Set<HTTPTypeSpelling>)
        /// 첫 이름이 소스의 타입이 아니거나, 이름 하나가 무엇인지 풀지 못했다. 그 이름으로 끝나는 타입 모두다.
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
    ///
    /// 이름 하나(`Env`)도 같은 자리에서 찾는다. `extension Actual.Provider { final class Endpoint: Env {} }` 의
    /// `Env` 는 `Actual.Provider` 에 중첩한 타입이고, 그 타입을 확장한 다른 파일의 익스텐션도 그 타입의 것이다.
    /// 이름만으로 모으면 그 익스텐션이 어느 선언을 확장하는지 잃는다.
    private func chains(writtenAs written: HTTPWrittenSupertype, in lookup: HTTPSupertypeLookup) -> WrittenChains {
        let components = written.name.split(separator: ".").map(String.init)
        guard let first = components.first else { return .named }
        let scope = written.scope.split(separator: ".").map(String.init)
        let root = lexicalType(named: first, from: scope, path: written.path, in: lookup)
        if case .undeclared = root { return .named }
        // 이름 하나도 적은 자리에서 먼저 푼다. 풀리면 그 선언 하나다. 별칭이거나 보이는지 몰라 풀지 못하면 그
        // 이름의 타입을 모두 남긴다.
        guard components.count > 1 else {
            guard case let .declared(key) = root else { return .named }
            return .exact(Set(spellings(of: key, in: lookup)))
        }
        let found = nestedType(following: components.dropFirst(), in: root, from: written.scope, path: written.path, in: lookup)
        guard case let .declared(key) = found else { return .unproven }
        return .exact(Set(spellings(of: key, in: lookup)))
    }

    /// 타입 하나의 멤버가 기록된 사슬 모두. 주 선언의 사슬이 먼저고 그 타입을 다른 경로로 확장한 익스텐션의 사슬이
    /// 뒤따른다.
    ///
    /// 멤버와 상속 절은 적힌 사슬에 기록된다. `class Network: Actual {}` 의 `extension Network.Provider` 가 적은 것을
    /// `Actual.Provider` 에서 찾으려면 두 사슬을 모두 봐야 한다. 익스텐션이 무엇을 확장하는지는 그 익스텐션이 있는
    /// 파일이 정하므로 사슬마다 그 타입을 확장한 파일만 든다. 다른 파일에서 같은 표기로 다른 타입을 확장한 것은
    /// 그 타입의 것이 아니다. 묻는 자리와는 무관하다. 주 선언의 사슬에서는 그 타입을 확장한다고 푼 익스텐션의 파일과
    /// 그 선언이 있는 파일이 보는 것만 든다.
    ///
    /// - Parameter type: 주 선언. 파일을 모르고 익스텐션에만 적힌 사슬이면 그것이 확장하는 타입이 하나일 때 그
    ///   타입이다.
    func spellings(
        of type: HTTPDeclaredType, in lookup: HTTPSupertypeLookup = HTTPSupertypeLookup()
    ) -> [HTTPTypeSpelling] {
        let chain = type.chain
        let key = type.path.map { chain + "\0" + $0 } ?? chain
        var own = HTTPTypeSpelling(chain)
        own.viewer = type.path
        return lookup.resolve(.spellings(key), key: key, cached: \.spellings, cyclic: [own]) {
            let primary = primaryType(of: type, in: lookup)
            if primary != type { return spellings(of: primary, in: lookup) }
            guard let name = chain.split(separator: ".").last.map(String.init) else { return [own] }
            /// 그 파일에 적은 사슬이 이 타입을 가리키는지. 풀지 못하면 nil 이다.
            func extends(_ written: String, at path: String) -> Bool? {
                guard case let .declared(found) = declaredType(writtenAs: written, at: path, in: lookup) else {
                    return nil
                }
                return isSame(found, as: type)
            }
            // 주 선언의 사슬도 다른 파일에서는 다른 타입의 익스텐션일 수 있다. 파일마다 따로 선언한 사슬이면 이 타입을
            // 확장한 파일도 따로 든다. 그 파일이 보는 첫 이름의 선언이 달라도 같은 타입의 익스텐션이다.
            for path in extensionPaths[chain, default: []] {
                switch extends(chain, at: path) {
                case false?: own.foreign.insert(path)
                case true? where type.path != nil: own.extending.insert(path)
                default: break
                }
            }
            var result = [own]
            for other in extensionChains(of: name) where other != chain {
                let files = extensionPaths[other, default: []].filter { extends(other, at: $0) == true }
                guard !files.isEmpty else { continue }
                var extended = HTTPTypeSpelling(other)
                extended.files = files
                result.append(extended)
            }
            return result
        }
    }

    /// 그 이름으로 끝나는 타입을 확장했을 수 있는 익스텐션의 사슬들. 끝이 같은 것과, 끝이 그 이름을 가리킬 수 있는
    /// 별칭인 것이다. 순서는 언제나 같다.
    ///
    /// `typealias Backend = Base` 의 `extension Backend` 는 `Base` 를 확장하지만 사슬의 끝이 다르다. 별칭의 별칭도
    /// 따라가고, 대상을 이름으로 읽지 못한 별칭은 어느 타입이든 가리킬 수 있다고 본다.
    private func extensionChains(of name: String) -> [String] {
        var chains = typeChainsByLastName[name, default: []]
        var names: Set<String> = [name]
        var pending = aliasNamesByTarget[name, default: []].union(aliasNamesByTarget["", default: []])
        while let alias = pending.popFirst() {
            guard names.insert(alias).inserted else { continue }
            chains.formUnion(typeChainsByLastName[alias, default: []].filter { extensionPaths[$0] != nil })
            pending.formUnion(aliasNamesByTarget[alias, default: []])
        }
        return chains.sorted()
    }

    /// 그 타입을 확장하는지 풀지 못한 익스텐션의 사슬들. 이름의 끝이 같거나 그 이름을 가리킬 수 있는 별칭인 것이다.
    ///
    /// `#if` 안의 `typealias Network = Actual` 로 적은 `extension Network.Provider` 는 `Actual.Provider` 를 확장할
    /// 수 있지만 잇지 못한다. 그 익스텐션의 멤버가 그 타입에 없다고 말할 수는 없다.
    func unresolvedExtensions(
        of chain: String, in lookup: HTTPSupertypeLookup = HTTPSupertypeLookup()
    ) -> [HTTPTypeSpelling] {
        guard let name = chain.split(separator: ".").last.map(String.init) else { return [] }
        return extensionChains(of: name).compactMap { other in
            let files = extensionPaths[other, default: []].filter {
                declaredType(writtenAs: other, at: $0, in: lookup) == .unknown
            }
            guard !files.isEmpty else { return nil }
            var unresolved = HTTPTypeSpelling(other)
            unresolved.files = files
            return unresolved
        }
    }

    /// `path` 파일에 적힌 타입 사슬이 가리키는 주 선언. 선언 본문이나 익스텐션 머리에 적은 사슬이다.
    ///
    /// 그 파일에 그 사슬의 주 선언이 있으면 그 선언이다. 없으면 익스텐션에 적은 이름이라 그 파일에서 보이는 이름으로
    /// 푼다. `private class Network: Actual {}` 와 같은 파일의 `extension Network.Provider` 는 `Actual.Provider` 를
    /// 확장한다. 다른 파일이 `private class Network { class Provider {} }` 로 같은 표기의 주 선언을 가졌어도 그렇다.
    /// 소스에서 찾지 못한 사슬은 소스 밖의 타입이라 그 사슬이 곧 타입이다. 별칭이 낀 사슬은 그 별칭이 가리키는
    /// 타입으로 잇는다. `typealias Backend = Base` 의 `extension Backend` 는 `Base` 를 확장한다. 별칭이 하나로
    /// 정해지지 않거나 그 대상을 풀지 못하면 `.unknown` 이다.
    func declaredType(
        writtenAs chain: String, at path: String, in lookup: HTTPSupertypeLookup = HTTPSupertypeLookup()
    ) -> QualifiedOwner {
        let written = type(chain, seenFrom: path)
        if chain.isEmpty || typeAccess[chain, default: []].contains(where: { $0.path == path }) {
            return .declared(written)
        }
        // 감싸는 이름까지 모두 어느 파일에서나 보이는 주 선언이면 어디에 적어도 그 타입이다. 익스텐션이 많은 타입을
        // 파일마다 다시 풀지 않는다.
        if prefixes(of: chain).allSatisfy(isDeclaredForEveryFile) { return .declared(written) }
        let key = chain + "\0" + path
        return lookup.resolve(.written(key), key: key, cached: \.written, cyclic: .declared(written)) {
            let names = chain.split(separator: ".").map(String.init)
            switch qualifiedOwner(names, from: [], path: path, in: lookup) {
            case .undeclared: return .declared(written)
            case .unknown: return aliasedType(names, at: path, in: lookup)
            case let .declared(found): return .declared(found)
            }
        }
    }

    /// `site` 의 `extension <chain>` 안에서 그 이름이 확장한 타입의 제네릭 매개변수일 수 있는지.
    ///
    /// 제네릭 매개변수는 주 선언에만 적혀 익스텐션의 구문에는 없다. `struct Endpoint<Other: Namespace>` 의
    /// `extension Endpoint` 가 적은 `Other.Endpoint` 는 모듈의 `Other` 가 아니다. 익스텐션이 확장하는 주 선언과 그것을
    /// 감싸는 타입의 선언만 본다. 다른 파일이 같은 표기로 선언한 `private struct Endpoint<Other>` 는 이 익스텐션의
    /// 타입이 아니다. 별칭을 거쳐 무엇을 확장하는지 풀지 못하면 소스의 어느 타입이든 적은 이름을 모두 든다.
    ///
    /// - Parameter lookup: 이 물음 하나가 쓰는 상태. 다른 이름이나 다른 익스텐션의 물음과 함께 쓰지 않는다.
    func extendedTypeMayDeclareGenericParameter(
        _ name: String, extensionOf chain: String, at site: HTTPExtensionSite,
        in lookup: HTTPSupertypeLookup = HTTPSupertypeLookup()
    ) -> Bool {
        guard case let .declared(type) = declaredType(writtenAs: chain, at: site.path, in: lookup) else {
            return placeholderTypeNames.contains(name)
        }
        var search = GenericParameterSearch(name: name, site: site, lookup: lookup)
        if mayDeclareGenericParameter(in: type, &search) { return true }
        // 어느 타입도 적지 않은 이름이면 적힌 경로를 다시 따라가도 답이 같다.
        guard placeholderTypeNames.contains(name) else { return false }
        guard let written = extendedTypes(writtenAs: chain, at: site, in: lookup) else { return true }
        return written.sorted().contains { mayDeclareGenericParameter(in: $0, &search) }
    }

    /// `site` 의 익스텐션 머리에 적힌 사슬이 그 익스텐션이 컴파일되는 빌드에서 가리킬 수 있는 타입들. 증명하지 못하면
    /// nil 이다.
    ///
    /// `declaredType(writtenAs:at:in:)` 은 타입 하나를 고른다. 그 파일에 사슬 전체의 주 선언이 있으면 그것이고, 없으면
    /// 이름마다 보이는 선언 하나다. 익스텐션의 머리에서는 그것으로 모자란다. `class Box: Parent { private struct
    /// Inner { struct Leaf {} } }` 의 `extension Box.Inner.Leaf` 는 `Inner` 가 보이지 않아 `Parent.Inner.Leaf` 를
    /// 확장하고, `Inner` 가 `#if MOCK` 안에 있으면 빌드에 따라 둘 다다. `class Box: Base {}` 의 `Box.Inner` 는
    /// `Base.Inner` 로 풀리지만 풀지 못한 `extension Alias { struct Inner {} }` 가 `Box` 에 직접 중첩한 것일 수 있다.
    /// 그래서 첫 이름부터 차례로 내려가며, 이름마다 그 자리의 타입 후보 모두에서 다음 이름을 다시 찾는다.
    ///
    /// 소스에 주 선언이 없는 타입에 중첩한 이름은 소스 밖의 타입이라 따라가지 않는다.
    private func extendedTypes(
        writtenAs chain: String, at site: HTTPExtensionSite, in lookup: HTTPSupertypeLookup,
        following followed: Set<HTTPTypeAliasSite> = []
    ) -> Set<HTTPDeclaredType>? {
        let names = chain.split(separator: ".").map(String.init)
        guard let first = names.first,
              var owners = extendedTypes(named: first, at: site, in: lookup, following: followed) else { return nil }
        for name in names.dropFirst() {
            var nested: Set<HTTPDeclaredType> = []
            for owner in owners.sorted() where isConcreteType(owner.chain) {
                let named = self.type(owner.chain + "." + name, seenFrom: owner.path)
                guard let found = compiledTypes(named: named, enclosedBy: owner, at: site, in: lookup) else {
                    return nil
                }
                nested.formUnion(found)
            }
            owners = nested
        }
        return owners
    }

    /// 익스텐션 하나에서 이름 하나를 찾는 물음이 쓰는 상태.
    private struct GenericParameterSearch {
        let name: String
        let site: HTTPExtensionSite
        let lookup: HTTPSupertypeLookup
        /// 답을 낸 타입. 여러 파일이 같은 중첩 선언을 조건부로 두면 감싸는 타입을 파일마다 다시 만난다. 다시 풀면
        /// 한 단계마다 파일 수만큼 곱해진다.
        var known: [HTTPDeclaredType: Bool] = [:]
        /// 풀고 있는 타입. 다시 만나면 되돌아오는 사슬이다.
        var active: Set<HTTPDeclaredType> = []
    }

    /// 그 타입이나 그것을 감싸는 타입의 주 선언이 그 이름의 제네릭 매개변수를 적었을 수 있는지.
    ///
    /// 타입마다 한 번만 푼다. 풀고 있는 타입으로 되돌아오면 증명하지 못한 것이라 소스의 어느 타입이든 적은 이름을
    /// 모두 든다. 답은 닿는 타입들의 답을 모두 합친 것이라 먼저 낸 답을 다시 써도 같다.
    private func mayDeclareGenericParameter(in type: HTTPDeclaredType, _ search: inout GenericParameterSearch) -> Bool {
        if let known = search.known[type] { return known }
        guard search.active.insert(type).inserted else { return placeholderTypeNames.contains(search.name) }
        search.lookup.genericParameterVisits += 1
        let isDeclared = declaresGenericParameter(type, &search)
        search.active.remove(type)
        search.known[type] = isDeclared
        return isDeclared
    }

    /// 감싸는 타입은 중첩 타입의 주 선언이 있는 파일에 적힌 이름으로 다시 푼다. `typealias Alias<U> = Box<U>` 의
    /// `extension Alias { struct Inner {} }` 가 선언한 `Alias.Inner` 를 감싸는 것은 `Box<Other>` 다. 적힌 사슬
    /// `Alias` 에는 주 선언이 없어 그대로 찾으면 `Other` 를 놓친다. 감싸는 이름을 풀지 못하면 증명하지 못한 것이라
    /// 소스의 어느 타입이든 적은 이름을 모두 든다.
    ///
    /// 주 선언이 모두 익스텐션과 다른 가지에 있으면 그 이름은 이 가지에서 다른 타입이다. 그 선언의 제네릭 매개변수만
    /// 빼고 제네릭 없는 타입으로 읽지 않는다. 이 가지의 별칭이나 상위 타입에서 그 타입을 다시 찾고, 하나로 정하지
    /// 못하면 증명하지 못한 것이다.
    ///
    /// 중첩 타입의 주 선언은 익스텐션의 머리에서 볼 수 있는 것만 그 이름이 가리킨다. `class Box: Parent { private
    /// struct Inner<T> {} }` 의 `extension Box.Inner` 는 `Parent.Inner` 를 확장한다. 보이는 선언이 있어도 익스텐션이
    /// 컴파일되는 빌드에 언제나 있는 것이 아니면(`#if MOCK extension Box { struct Inner<T> {} } #endif`) 그것이 없는
    /// 빌드에서 그 이름이 가리키는 타입도 함께 본다.
    private func declaresGenericParameter(_ type: HTTPDeclaredType, _ search: inout GenericParameterSearch) -> Bool {
        let (site, lookup) = (search.site, search.lookup)
        let enclosing = type.chain.lastIndex(of: ".").map { String(type.chain[..<$0]) }
        /// 익스텐션의 머리는 파일 최상위에 적힌다. 다른 타입에 중첩한 선언만 가린다.
        func isVisible(_ declaration: HTTPCompiledPrimary) -> Bool? {
            guard let enclosing else { return true }
            return self.isVisible(
                declaration.access, declaredIn: enclosing, path: declaration.path, from: "", path: site.path, in: lookup
            )
        }
        let compiled = compiledPrimaries(of: type, with: site)
        let primaries = compiled.filter { isVisible($0) != false }
        if primaries.contains(where: { $0.genericParameters.contains(search.name) }) { return true }
        if primaries.isEmpty, !compiled.isEmpty || isDeclaredOnlyInOtherBranches(type, than: site) {
            guard let owners = compiledOwners(of: type, at: site, in: lookup) else {
                return placeholderTypeNames.contains(search.name)
            }
            return owners.sorted().contains { mayDeclareGenericParameter(in: $0, &search) }
        }
        guard let enclosing else { return false }
        if !primaries.isEmpty, !primaries.contains(where: { $0.isGuaranteed && isVisible($0) == true }) {
            guard let owners = compiledOwners(of: type, at: site, in: lookup) else {
                return placeholderTypeNames.contains(search.name)
            }
            let others = owners.subtracting([type]).sorted()
            if others.contains(where: { mayDeclareGenericParameter(in: $0, &search) }) { return true }
        }
        let paths = Set(primaries.map(\.path))
        // 주 선언을 보지 못한 사슬은 감싸는 이름이 어느 파일에 적혔는지 몰라 적힌 사슬 그대로 본다.
        guard !paths.isEmpty else {
            return mayDeclareGenericParameter(in: self.type(enclosing, seenFrom: type.path), &search)
        }
        // 파일마다 푼 것이 같은 타입이면 한 번만 본다.
        var outers: Set<HTTPDeclaredType> = []
        var isProven = true
        for path in paths {
            if case let .declared(outer) = declaredType(writtenAs: enclosing, at: path, in: lookup) {
                outers.insert(outer)
            } else {
                isProven = false
            }
        }
        if !isProven, placeholderTypeNames.contains(search.name) { return true }
        return outers.sorted().contains { mayDeclareGenericParameter(in: $0, &search) }
    }

    /// 그 타입의 이름이 `site` 의 익스텐션에서 가리킬 수 있는 타입들. 증명하지 못하면 nil 이다.
    ///
    /// 그 이름으로 적힌 주 선언이 익스텐션이 컴파일되는 빌드에 언제나 있고 보이는 것이 아닐 때 묻는다. 모두 다른
    /// 가지에 있거나, 익스텐션의 머리에서 보이지 않거나, 익스텐션 밖의 `#if` 안에 있을 때다. 함께 컴파일될 수 있고
    /// 보이는 그 선언도 답에 든다.
    ///
    /// 그 가지에서 보이는 별칭이 하나면 그 대상이다(`#else typealias Box = Base`). 익스텐션의 머리에서 볼 수 없는
    /// 별칭(`class Box { private typealias Inner = Standin }`)은 없는 것으로 본다. 익스텐션이 컴파일되는 빌드에
    /// 언제나 있는 별칭이 아니거나(`#if MOCK extension Box { typealias Inner = Standin } #endif`) 보이는지 모르면
    /// 별칭이 없는 빌드의 타입도 함께 든다. 별칭이 없으면 감싸는 타입에 중첩한 같은 이름의 타입이다. 감싸는 타입에
    /// 직접 선언한 것이 먼저고(다른 표기로 확장한 `typealias Alias = Box` 의 `extension Alias { struct Inner {} }` 도
    /// 그렇다), 다음이 가까운 상위 타입부터 물려받은 것이다(`#else class Box: Base {}` 의 `Box.Inner` 는
    /// `Base.Inner`). 언제나 있는 선언을 찾으면 그보다 먼 상위 타입은 보지 않는다. 감싸는 타입도 다른 가지의 것이면
    /// 먼저 같은 방법으로 찾는다. 상위 타입을 다 알지 못하거나 거기서 찾지 못하면 그 이름은 소스 밖의 타입일 수 있다.
    private func compiledOwners(
        of type: HTTPDeclaredType, at site: HTTPExtensionSite, in lookup: HTTPSupertypeLookup
    ) -> Set<HTTPDeclaredType>? {
        guard let owners = compiledTypes(named: type, at: site, in: lookup), !owners.isEmpty else { return nil }
        return owners
    }

    /// `site` 의 익스텐션 머리에 적힌 첫 이름이 그 익스텐션이 컴파일되는 빌드에서 가리킬 수 있는 타입들. 증명하지
    /// 못하면 nil 이다.
    ///
    /// 그 파일에 그 이름의 주 선언이 있으면 `declaredType(writtenAs:at:in:)` 은 그것을 고른다. 그 선언이 익스텐션이
    /// 컴파일되는 빌드에 언제나 있는 것이 아니면, 그것이 없는 빌드에서는 같은 이름의 별칭이 가리키는 타입이다.
    /// `#if MOCK struct Alias<T> {} #else typealias Alias<U> = Parent<U> #endif` 밖의 `extension Alias` 는 MOCK 이
    /// 아닌 빌드에서 `Parent` 를 확장한다. 함께 컴파일될 수 있고 익스텐션의 머리에서 보이는 별칭의 대상을 모두 든다.
    /// 그 이름이 프로토콜이어도 같다(`#if MOCK protocol Alias {} #else typealias Alias<U> = Parent<U> #endif`).
    /// 프로토콜은 주 선언으로 세지 않아 언제나 있는지 모르므로 별칭을 늘 찾아본다.
    ///
    /// 별칭의 대상도 적힌 경로다. 별칭과 익스텐션이 함께 컴파일되는 가지에서 첫 이름부터 같은 방법으로 내려간다.
    /// `#if MOCK extension Parent { struct Link {} } #else typealias Alias = Parent.Link #endif` 의 별칭은 그
    /// `Link` 가 아니라 `Parent` 가 물려받은 `Root.Link` 를 가리킨다.
    ///
    /// - Parameter followed: 여기까지 따라온 별칭 선언들. 다시 만나면 되돌아오는 별칭이라 증명하지 못한 것이다.
    private func extendedTypes(
        named name: String, at site: HTTPExtensionSite, in lookup: HTTPSupertypeLookup,
        following followed: Set<HTTPTypeAliasSite>
    ) -> Set<HTTPDeclaredType>? {
        guard case let .declared(first) = declaredType(writtenAs: name, at: site.path, in: lookup) else { return nil }
        var owners: Set<HTTPDeclaredType> = [first]
        if isDeclaredOnlyInOtherBranches(first, than: site) {
            // 이 가지에서 그 이름이 가리키는 타입이 먼저 든 후보다. 별칭이면 대상의 경로도 아래에서 다시 따라간다.
            guard let compiled = compiledOwners(of: first, at: site, in: lookup) else { return nil }
            owners = compiled
        } else if compiledPrimaries(of: first, with: site).contains(where: \.isGuaranteed) {
            // 주 선언이 언제나 있는 이름에 별칭을 또 선언하면 컴파일되지 않는다.
            return owners
        }
        for alias in aliases(writtenAs: name) where site.isCompiled(with: alias.branches, at: alias.path) {
            let isVisible = isVisible(
                alias.access, declaredIn: "", path: alias.path, from: "", path: site.path, in: lookup
            )
            guard isVisible != false else { continue }
            guard let target = alias.target, !followed.contains(alias) else { return nil }
            switch qualifiedOwner(target, from: [], path: alias.path, in: lookup) {
            case let .declared(found): owners.insert(found)
            case .undeclared: owners.insert(self.type(target.joined(separator: "."), seenFrom: alias.path))
            case .unknown: return nil
            }
            // 대상의 경로는 별칭과 익스텐션이 함께 있는 가지에서 다시 따라간다.
            let declared = HTTPExtensionSite(
                path: alias.path,
                branches: alias.path == site.path ? site.branches.merging(alias.branches) { $1 } : alias.branches
            )
            let written = extendedTypes(
                writtenAs: target.joined(separator: "."), at: declared, in: lookup, following: followed.union([alias])
            )
            guard let written else { return nil }
            owners.formUnion(written)
        }
        return owners
    }

    /// `compiledOwners(of:at:in:)` 의 답. 소스의 어디에도 그 이름이 없으면 비어 있다.
    ///
    /// - Parameter owner: 감싸는 타입을 이미 풀었으면 그 타입. 익스텐션의 머리에 적힌 경로를 따라 내려올 때다. 그때는
    ///   그 타입에 언제나 있고 보이는 선언이 있으면 그것으로 정한다. nil 이면 적힌 사슬을 `site` 의 파일에서 푼다.
    private func compiledTypes(
        named type: HTTPDeclaredType, enclosedBy owner: HTTPDeclaredType? = nil, at site: HTTPExtensionSite,
        in lookup: HTTPSupertypeLookup
    ) -> Set<HTTPDeclaredType>? {
        var owners: Set<HTTPDeclaredType> = []
        // 익스텐션의 머리는 파일 최상위에 적힌다. 거기서 볼 수 없는 별칭(`class Box { private typealias Inner = … }`)은
        // 그 이름이 가리키는 것이 아니고, 보이는지 모르는 별칭은 후보로만 둔다.
        var isAliasVisible = true
        let aliases = aliases(writtenAs: type.chain).filter { alias in
            guard site.isCompiled(with: alias.branches, at: alias.path) else { return false }
            let holder = alias.chain.split(separator: ".").dropLast().joined(separator: ".")
            let isVisible = isVisible(
                alias.access, declaredIn: holder, path: alias.path, from: "", path: site.path, in: lookup
            )
            if isVisible == nil { isAliasVisible = false }
            return isVisible != false
        }
        if !aliases.isEmpty {
            guard aliases.count == 1, let alias = aliases.first, let target = alias.target else { return nil }
            let scope = alias.chain.split(separator: ".").dropLast().map(String.init)
            switch qualifiedOwner(target, from: scope, path: alias.path, in: lookup) {
            case let .declared(found): owners.insert(found)
            case .undeclared: owners.insert(self.type(target.joined(separator: "."), seenFrom: alias.path))
            case .unknown: return nil
            }
            if isAliasVisible, site.guarantees(alias.branches, at: alias.path) { return owners }
        }
        guard let separator = type.chain.lastIndex(of: ".") else { return nil }
        let name = String(type.chain[type.chain.index(after: separator)...])
        let written: HTTPDeclaredType
        if let owner {
            written = owner
        } else {
            let enclosing = declaredType(writtenAs: String(type.chain[..<separator]), at: site.path, in: lookup)
            guard case let .declared(found) = enclosing else { return nil }
            guard !isDeclaredOnlyInOtherBranches(found, than: site) else {
                // 감싸는 이름이 가리키는 타입을 찾았으면 거기서 그 이름을 찾는다.
                guard let outers = compiledOwners(of: found, at: site, in: lookup) else { return nil }
                for outer in outers {
                    let nested = nestedType(named: name, in: outer, from: "", path: site.path, in: lookup)
                    guard case let .declared(found) = nested else { return nil }
                    owners.insert(found)
                }
                return owners
            }
            written = found
        }
        // 감싸는 타입에 직접 중첩한 것부터 본다. 적힌 사슬의 것과 다른 표기의 익스텐션이 선언한 것이다.
        // 타입 하나의 사슬들을 한 묶음으로 본다. 가리는 것은 그 타입의 상위 타입뿐이라 묶음마다 따로 올라간다.
        var pending = [spellings(of: written, in: lookup)]
        var visited = Set(pending[0])
        while let holders = pending.popLast() {
            let nested = nestedOwners(
                named: name, in: holders, of: type, at: site, trustingGuaranteed: owner != nil, in: lookup
            )
            guard let nested else { return nil }
            owners.formUnion(nested.owners)
            // 언제나 있고 보이는 선언이 이 타입에 있으면 그것이 이 타입의 상위 타입에 있는 같은 이름을 가린다. 다른
            // 빌드에서 물려받는 다른 상위 타입(`#if MOCK class Box: Near {} #else class Box: Mid {} #endif`)은 그대로 본다.
            if nested.isGuaranteed { continue }
            for holder in holders {
                if chainsWithUnreadableSupertypes.contains(holder.chain) { return nil }
                for inherited in supertypeNames[holder.chain, default: []] {
                    // 익스텐션과 다른 가지에 적은 상속 절은 이 빌드의 상위 타입이 아니다.
                    guard holds(holder, recordedAt: inherited.path),
                          site.isCompiled(with: inherited.branches, at: inherited.path),
                          let declared = self.supertypes(writtenAs: inherited, in: lookup) else { continue }
                    guard declared.isComplete else { return nil }
                    let chains = declared.chains.filter { visited.insert($0).inserted }.sorted()
                    // 이름으로만 고른 사슬들은 서로 다른 타입일 수 있어 하나가 다른 것의 상위 타입을 가리지 않는다.
                    pending += declared.hasAmbiguousName ? chains.map { [$0] } : [chains]
                }
            }
        }
        return owners
    }

    /// 그 사슬의 타입을 확장할 수 있지만 `site` 의 익스텐션이 컴파일되는 빌드에서 무엇을 확장하는지 정하지 못한
    /// 익스텐션의 사슬들.
    ///
    /// 풀지 못한 것(`unresolvedExtensions(of:in:)`)에 더해, 푼 타입의 주 선언이 모두 다른 가지에 있는 것도 든다.
    /// `#if DEBUG struct Alias {} #else typealias Alias<U> = Box<U> … #endif` 의 `#else` 에서 `extension Alias` 는
    /// 그 `struct` 를 확장하지 않는다. 다른 가지인지는 `site` 뿐 아니라 그 익스텐션 자신의 자리로도 본다.
    /// `#if MOCK struct Alias {} #else typealias Alias<U> = Box<U>; extension Alias { … } #endif` 밖의
    /// `extension Box.Inner` 는 그 `struct` 와 함께 컴파일될 수 있지만 `extension Alias` 는 그렇지 않다.
    /// `extension Alias` 가 그 `#if` 밖에 있으면 MOCK 에서만 그 `struct` 를 확장하고, 다른 빌드에서는 같은 이름의
    /// 별칭이 가리키는 타입을 확장한다. 그 `struct` 가 익스텐션이 컴파일되는 빌드에 언제나 있을 때만 그것으로 정한다.
    private func unresolvedExtensions(
        of chain: String, compiledWith site: HTTPExtensionSite, in lookup: HTTPSupertypeLookup
    ) -> [String] {
        guard let name = chain.split(separator: ".").last.map(String.init) else { return [] }
        return extensionChains(of: name).filter { other in
            extensionSites[other, default: []].contains { written in
                switch declaredType(writtenAs: other, at: written.path, in: lookup) {
                case .unknown: return true
                case let .declared(found):
                    if isDeclaredOnlyInOtherBranches(found, than: site) { return true }
                    guard site.isCompiled(with: written.branches, at: written.path) else { return false }
                    if isDeclaredOnlyInOtherBranches(found, than: written) { return true }
                    // 그 이름의 주 선언이 익스텐션이 컴파일되는 빌드에 언제나 있지는 않으면, 그것이 없는 빌드에서는
                    // 같은 이름의 별칭이 가리키는 타입을 확장한다.
                    return found.chain == other
                        && !compiledPrimaries(of: found, with: written).contains(where: \.isGuaranteed)
                        && aliases(writtenAs: other).contains {
                            written.isCompiled(with: $0.branches, at: $0.path)
                                && site.isCompiled(with: $0.branches, at: $0.path)
                        }
                case .undeclared: return false
                }
            }
        }
    }

    /// 그 사슬들에 직접 중첩한 그 이름의 타입 가운데 `site` 의 익스텐션과 함께 컴파일될 수 있는 것과, 그 가운데
    /// 익스텐션이 컴파일되는 빌드에 언제나 있는 선언이 있는지. 무엇인지 증명하지 못하면 nil 이다.
    ///
    /// 그 이름의 별칭이 있거나, 그 사슬의 타입을 확장하는지 풀지 못한 익스텐션이 그 이름을 선언했으면 증명하지 못한
    /// 것이다. `#else` 안의 `typealias Alias<U> = Box<U>` 는 따라가지 않으므로 `extension Alias { struct Inner {} }` 가
    /// `Box` 에 중첩한 `Inner` 를 상위 타입의 `Inner` 로 읽으면 안 된다.
    ///
    /// 익스텐션의 머리에서 볼 수 없는 선언은 그 이름이 가리키는 것이 아니다. `class Base: Parent { private struct
    /// Inner {} }` 의 `Inner` 는 `extension Box.Inner` 에서 보이지 않아 `Parent.Inner` 를 가리지 않는다. 보이는지
    /// 모르는 선언은 후보로 남기되 그것으로 상위 타입을 가렸다고 하지 않는다.
    ///
    /// - Parameters:
    ///   - type: 찾고 있는 타입. 그 사슬의 별칭은 이미 따라갔다.
    ///   - trustingGuaranteed: 언제나 있고 보이는 선언을 찾았으면 별칭과 풀지 못한 익스텐션을 보지 않을지. 그런 선언이
    ///     있는 타입에 같은 이름을 또 선언하면 컴파일되지 않는다. 익스텐션의 머리에 적힌 경로를 따라 내려올 때만 쓴다.
    private func nestedOwners(
        named name: String, in holders: [HTTPTypeSpelling], of type: HTTPDeclaredType, at site: HTTPExtensionSite,
        trustingGuaranteed: Bool, in lookup: HTTPSupertypeLookup
    ) -> (owners: Set<HTTPDeclaredType>, isGuaranteed: Bool)? {
        /// 그 사슬에 중첩한 그 이름을 익스텐션과 함께 컴파일될 수 있는 선언이 적었는지.
        func isDeclared(in chain: String) -> Bool {
            let key = chain + "." + name
            return !compiledPrimaries(of: key, with: site).isEmpty || aliases(writtenAs: key).contains {
                site.isCompiled(with: $0.branches, at: $0.path)
            }
        }
        var owners: Set<HTTPDeclaredType> = []
        var isGuaranteed = false
        let records = records(of: holders)
        for holder in records {
            let key = holder.chain + "." + name
            for declaration in compiledPrimaries(of: key, with: site) where holder.holds(declaration.path) {
                // 익스텐션의 머리는 파일 최상위에 적힌다. 가지를 통과한 바로 그 선언의 접근 수준으로 본다.
                let isVisible = isVisible(
                    declaration.access, declaredIn: holder.chain, path: declaration.path, from: "", path: site.path,
                    in: lookup
                )
                if isVisible == false { continue }
                owners.insert(self.type(key, seenFrom: declaration.path))
                if declaration.isGuaranteed, isVisible == true { isGuaranteed = true }
            }
        }
        if isGuaranteed, trustingGuaranteed { return (owners, true) }
        for holder in records {
            let key = holder.chain + "." + name
            let isAliased = key != type.chain && aliases(writtenAs: key).contains {
                holder.holds($0.path) && site.isCompiled(with: $0.branches, at: $0.path)
            }
            let unresolved = unresolvedExtensions(of: holder.chain, compiledWith: site, in: lookup)
            if isAliased || unresolved.contains(where: isDeclared(in:)) { return nil }
        }
        return (owners, isGuaranteed)
    }

    /// 주 선언이 있고 모두 어느 파일에서나 보이며 같은 이름의 별칭이 없는 사슬인지.
    private func isDeclaredForEveryFile(_ chain: String) -> Bool {
        let declarations = typeAccess[chain, default: []]
        return !declarations.isEmpty && declarations.allSatisfy { $0.access >= .internalAccess }
            && aliases(writtenAs: chain).isEmpty
    }

    // MARK: 별칭

    /// 그 사슬로 선언한 별칭들.
    private func aliases(writtenAs chain: String) -> [HTTPTypeAliasSite] {
        guard let name = chain.split(separator: ".").last.map(String.init) else { return [] }
        return aliasSites[name, default: []].filter { $0.chain == chain }
    }

    /// 그 이름이 `path` 파일에서 보이는 별칭일 수 있는지. 다른 파일의 `private typealias Base = Int` 는 이 파일의
    /// `Base` 가 아니다.
    private func mayNameAlias(_ name: String, from path: String) -> Bool {
        aliasSites[name, default: []].contains {
            $0.access >= .internalAccess || $0.path.isEmpty || path.isEmpty || $0.path == path
        }
    }

    /// 파일 최상위에 적은 사슬(익스텐션의 머리)을 별칭을 따라가며 푼다. 풀지 못하면 `.unknown` 이다.
    ///
    /// 한정자와 상속 절의 이름은 별칭을 따라가지 않는다. 익스텐션은 무엇을 확장하는지 알아야 거기 적은 멤버와
    /// 이니셜라이저가 누구의 것인지 안다. 모르면 그 익스텐션은 이름이 닿는 모든 타입의 것일 수 있다.
    private func aliasedType(_ names: [String], at path: String, in lookup: HTTPSupertypeLookup) -> QualifiedOwner {
        followingAliases(names, at: path, in: lookup).owner
    }

    /// `path` 파일의 익스텐션 머리에 적은 사슬이 거친 별칭 가운데 제네릭 인자를 적은 것들. 거치지 않았으면 비어
    /// 있다. 값마다 별칭 선언 하나를 가리킨다(`HTTPTypeAliasSite.specializationSite`).
    ///
    /// `typealias Backend = Endpoint<Int>` 의 `extension Backend` 는 `Endpoint` 를 확장하지만 `T == Int` 일 때만의
    /// 것이다. 사슬이 가리키는 타입만 남기면 그 조건을 잃어, `Endpoint<String>` 의 호출이 부를 수 없는 이니셜라이저가
    /// 조건 없는 것과 같은 자리에 선다.
    func specialization(
        writtenAs chain: String, at path: String, in lookup: HTTPSupertypeLookup = HTTPSupertypeLookup()
    ) -> [String] {
        let names = chain.split(separator: ".").map(String.init)
        // 별칭의 이름이 하나도 없는 사슬은 풀어 보지 않는다.
        guard names.contains(where: { aliasSites[$0] != nil }),
              case .unknown = qualifiedOwner(names, from: [], path: path, in: lookup) else { return [] }
        return followingAliases(names, at: path, in: lookup).specialization
    }

    private func followingAliases(
        _ names: [String], at path: String, in lookup: HTTPSupertypeLookup
    ) -> (owner: QualifiedOwner, specialization: [String]) {
        var owner = HTTPDeclaredType("")
        var specialization: [String] = []
        for name in names {
            var found = nestedType(named: name, in: owner, from: "", path: path, in: lookup)
            if case .unknown = found {
                let target = aliasTarget(named: name, in: owner, from: path, in: lookup)
                found = target.owner
                if !target.specialization.isEmpty { specialization.append(target.specialization) }
            }
            guard case let .declared(next) = found else { return (.unknown, specialization) }
            owner = next
        }
        return (.declared(owner), specialization)
    }

    /// 타입(빈 사슬이면 모듈)이 직접 선언한 그 이름의 별칭이 가리키는 타입. 하나로 정해지지 않으면 `.unknown` 이다.
    ///
    /// `path` 파일의 최상위에서 보이는 별칭이 하나뿐이고 `#if` 밖에 있으며 같은 이름의 타입 선언이 없을 때만
    /// 따라간다. 대상은 별칭을 선언한 자리에서 푼다. 대상이 다시 별칭이면 풀지 못한다. 소스에 없는 대상은 소스
    /// 밖의 타입이라 적힌 이름이 곧 타입이다.
    private func aliasTarget(
        named name: String, in scope: HTTPDeclaredType, from path: String, in lookup: HTTPSupertypeLookup
    ) -> (owner: QualifiedOwner, specialization: String) {
        let holders = scope.chain.isEmpty
            ? [HTTPTypeRecords(chain: "") { _ in true }] : records(of: spellings(of: scope, in: lookup))
        var visible: [HTTPTypeAliasSite] = []
        for holder in holders {
            let key = holder.chain.isEmpty ? name : holder.chain + "." + name
            func isVisible(_ access: HTTPCallableTraits.Access, at declarationPath: String) -> Bool? {
                self.isVisible(
                    access, declaredIn: holder.chain, path: declarationPath, from: "", path: path, in: lookup
                )
            }
            let hidesAlias = typeAccess[key, default: []].contains {
                holder.holds($0.path) && isVisible($0.access, at: $0.path) != false
            }
            if hidesAlias { return (.unknown, "") }
            for alias in aliases(writtenAs: key) where holder.holds(alias.path) {
                switch isVisible(alias.access, at: alias.path) {
                case true?: visible.append(alias)
                case false?: continue
                case nil: return (.unknown, "")
                }
            }
        }
        guard visible.count == 1, let alias = visible.first, !alias.isConditional, let target = alias.target else {
            return (.unknown, "")
        }
        let scope = alias.chain.split(separator: ".").dropLast().map(String.init)
        switch qualifiedOwner(target, from: scope, path: alias.path, in: lookup) {
        case .undeclared:
            return (.declared(type(target.joined(separator: "."), seenFrom: alias.path)), alias.specializationSite)
        case let found: return (found, alias.specializationSite)
        }
    }

    // MARK: 타입의 접근 수준

    /// 그 타입을 `viewer` 자리에서 이름으로 쓸 수 있는지. 감싸는 타입까지 모두 보여야 한다. 모르면 nil 이다.
    ///
    /// 다른 파일의 `private struct Endpoint` 는 이 파일의 `Endpoint(…)` 가 만드는 타입이 아니다. 그 타입이 적은
    /// 이니셜라이저에 접근 수준이 없어도 부를 수 없다. 주 선언을 소스에서 보지 못한 사슬은 볼 수 있다고 본다.
    ///
    /// - Parameters:
    ///   - viewer: 쓰는 자리를 감싸는 사슬. `path` 파일에 적힌 것이다.
    func isVisible(
        _ type: HTTPDeclaredType, from viewer: String, path: String,
        in lookup: HTTPSupertypeLookup = HTTPSupertypeLookup()
    ) -> Bool? {
        var isKnown = true
        var enclosing = ""
        for prefix in prefixes(of: type.chain) {
            defer { enclosing = prefix }
            let declarations = typeAccess[prefix, default: []].filter {
                isSameDeclaration(of: prefix, recordedAt: $0.path, seenFrom: type.path)
            }
            if declarations.isEmpty { continue }
            let visibility = Set(declarations.map {
                isVisible($0.access, declaredIn: enclosing, path: $0.path, from: viewer, path: path, in: lookup)
            })
            if visibility.contains(true) { continue }
            if visibility.contains(nil) { isKnown = false } else { return false }
        }
        return isKnown ? true : nil
    }

    /// `path` 파일에서 감싸는 타입으로 적힌 사슬이 가리키는 타입. 풀지 못하면 적힌 사슬 그대로다.
    func enclosingType(
        writtenAs chain: String, at path: String, in lookup: HTTPSupertypeLookup = HTTPSupertypeLookup()
    ) -> HTTPDeclaredType {
        if case let .declared(found) = declaredType(writtenAs: chain, at: path, in: lookup) { return found }
        return type(chain, seenFrom: path)
    }

    /// 파일을 모르는 사슬이 가리킬 수 있는 주 선언들. 주 선언이 있으면 그것이고, 익스텐션이 있는 파일마다 푼 것을
    /// 더한다. 파일마다 다른 타입이면 여럿이다. 풀지 못한 파일(`typealias Network = Actual` 의 `extension
    /// Network.Provider`)은 빠진다.
    func declaredTypes(
        writtenAs chain: String, in lookup: HTTPSupertypeLookup = HTTPSupertypeLookup()
    ) -> Set<HTTPDeclaredType> {
        var result: Set<HTTPDeclaredType> = typeAccess[chain, default: []].isEmpty ? [] : [HTTPDeclaredType(chain)]
        for path in extensionPaths[chain, default: []] {
            if case let .declared(found) = declaredType(writtenAs: chain, at: path, in: lookup) { result.insert(found) }
        }
        return result
    }

    /// 파일을 모르는 사슬의 주 선언. 익스텐션에만 적힌 사슬이 확장하는 다른 타입이 하나면 그 타입이다.
    ///
    /// 파일마다 다른 타입을 확장한 사슬은 어느 하나의 것이 아니라 그 사슬 그대로 둔다.
    private func primaryType(of type: HTTPDeclaredType, in lookup: HTTPSupertypeLookup) -> HTTPDeclaredType {
        guard type.path == nil, typeAccess[type.chain, default: []].isEmpty else { return type }
        let extended = Set(declaredTypes(writtenAs: type.chain, in: lookup).map(\.chain)).subtracting([type.chain])
        return extended.count == 1 ? extended.first.map { HTTPDeclaredType($0) } ?? type : type
    }

    // MARK: 접근 수준

    /// 그 접근 수준으로 `owner` 에 선언한 멤버를 `viewer` 타입의 코드가 쓸 수 있는지. 파일을 몰라 답할 수 없으면 nil.
    ///
    /// `private` 은 선언한 타입과 그 익스텐션, 거기 중첩한 타입에서, 같은 파일일 때만 보인다고 본다. 같은 타입인지는
    /// 적힌 사슬이 아니라 주 선언으로 가린다. `extension Network.Provider` 의 `private` 멤버는 같은 파일의
    /// `extension Actual.Provider` 에서 보인다. 하위 클래스는 같은 파일에 있어도 보지 못한다. `fileprivate` 과 파일
    /// 최상위의 `private` 은 같은 파일이면 보인다.
    ///
    /// - Parameters:
    ///   - owner: 선언이 기록된 사슬. `declarationPath` 파일에 적힌 것이다.
    ///   - viewer: 쓰는 자리를 감싸는 사슬. `viewerPath` 파일에 적힌 것이다.
    func isVisible(
        _ access: HTTPCallableTraits.Access, declaredIn owner: String, path declarationPath: String,
        from viewer: String, path viewerPath: String, in lookup: HTTPSupertypeLookup = HTTPSupertypeLookup()
    ) -> Bool? {
        if access >= .internalAccess { return true }
        let isKnown = !declarationPath.isEmpty && !viewerPath.isEmpty
        if isKnown, declarationPath != viewerPath { return false }
        if access == .privateAccess, !owner.isEmpty,
           !isEnclosed(viewer, at: viewerPath, by: owner, at: declarationPath, in: lookup) { return false }
        return isKnown ? true : nil
    }

    /// `viewer` 자리가 `owner` 타입의 선언이나 익스텐션 안인지. 감싸는 타입 가운데 `owner` 와 같은 타입이 있으면 그렇다.
    ///
    /// 두 사슬은 저마다 적힌 파일에서 가리키는 타입으로 견준다.
    private func isEnclosed(
        _ viewer: String, at viewerPath: String, by owner: String, at ownerPath: String, in lookup: HTTPSupertypeLookup
    ) -> Bool {
        if viewerPath == ownerPath, viewer == owner || viewer.hasPrefix(owner + ".") { return true }
        let primary = enclosingType(writtenAs: owner, at: ownerPath, in: lookup)
        return prefixes(of: viewer).contains { enclosingType(writtenAs: $0, at: viewerPath, in: lookup) == primary }
    }

    // MARK: 한정자

    typealias QualifiedOwner = HTTPQualifiedOwner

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
            ? .declared(enclosingType(writtenAs: viewer, at: path, in: lookup))
            : lexicalType(named: root, from: chain, path: path, in: lookup)
        return nestedType(following: qualifier.dropFirst(), in: first, from: viewer, path: path, in: lookup)
    }

    /// 이름 하나를 쓴 자리의 안쪽 타입부터 모듈까지 찾는다. 감싸는 사슬은 그 파일에서 가리키는 타입으로 푼다.
    private func lexicalType(
        named name: String, from chain: [String], path: String, in lookup: HTTPSupertypeLookup
    ) -> QualifiedOwner {
        let viewer = chain.joined(separator: ".")
        for depth in stride(from: chain.count, through: 0, by: -1) {
            let scope = enclosingType(writtenAs: chain.prefix(depth).joined(separator: "."), at: path, in: lookup)
            let found = nestedType(named: name, in: scope, from: viewer, path: path, in: lookup)
            if case .undeclared = found { continue }
            // 주 선언을 `#if` 안에 둔 타입은 빌드에 따라 없다. 그때 그 이름은 바깥의 같은 이름을 가리킨다.
            if case let .declared(type) = found, isConditionallyDeclared(type), (0 ..< depth).contains(where: { outer in
                let scope = enclosingType(writtenAs: chain.prefix(outer).joined(separator: "."), at: path, in: lookup)
                if case .undeclared = nestedType(named: name, in: scope, from: viewer, path: path, in: lookup) {
                    return false
                }
                return true
            }) { return .unknown }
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
    ///
    /// 사슬에 기록된 주 선언이 모두 그 타입에 중첩한 것은 아니다. 다른 파일의 `private class Network { class
    /// Provider {} }` 가 적은 `Network.Provider` 는 이 파일의 `private class Network: Actual {}` 에 중첩한 타입이
    /// 아니다. 그 선언이 있는 파일에서 그 사슬이 가리키는 타입과, 그 파일이 보는 바깥 선언이 같을 때만 센다.
    ///
    /// 찾은 타입은 그 선언이 있는 파일의 것이다. 바깥 타입이 어느 파일의 선언인지는 `scope` 가 정하고 이름을 쓴 파일이
    /// 정하지 않는다. `main.swift` 가 `private class Network {}` 를 따로 선언했어도 `A.swift` 의 `Network.Provider` 에
    /// 중첩한 `Env` 는 `A.swift` 의 것이다. 쓰는 파일은 그 선언을 볼 수 있는지만 가린다.
    ///
    /// - Parameters:
    ///   - scope: 주 선언. 적힌 사슬은 `enclosingType(writtenAs:at:in:)` 으로 먼저 푼다.
    ///   - viewer: 이름을 쓴 자리를 감싸는 사슬. `path` 파일에 적힌 것이다.
    func nestedType(
        named name: String, in scope: HTTPDeclaredType, from viewer: String, path: String,
        in lookup: HTTPSupertypeLookup = HTTPSupertypeLookup()
    ) -> QualifiedOwner {
        func key(in holder: String) -> String { holder.isEmpty ? name : holder + "." + name }
        /// 그 사슬들 안에 주 선언이 있는 것. 없거나 볼 수 없으면 `.undeclared`, 여럿이면 `.unknown` 이다.
        ///
        /// `holds` 는 그 파일에서 그 사슬에 적은 것이 찾는 타입의 것인지다. 모르면 nil 이다.
        func primary(in holders: [(chain: String, holds: (String) -> Bool?)]) -> QualifiedOwner {
            /// 찾은 사슬 → 볼 수 있는 선언이 있는 파일들.
            var found: [String: Set<String>] = [:]
            for holder in holders {
                let key = key(in: holder.chain)
                // 쓰는 자리에서 볼 수 있는 별칭만 그 이름을 가린다. 다른 파일의 `private typealias` 는 아니다.
                let isAliased = aliases(writtenAs: key).contains { alias in
                    holder.holds(alias.path) != false && isVisible(
                        alias.access, declaredIn: holder.chain, path: alias.path, from: viewer, path: path, in: lookup
                    ) != false
                }
                if isAliased { return .unknown }
                var visibility: Set<Bool?> = []
                for declaration in typeAccess[key, default: []] {
                    guard let isHeld = holder.holds(declaration.path) else {
                        visibility.insert(nil)
                        continue
                    }
                    guard isHeld else { continue }
                    let isVisible = isVisible(
                        declaration.access, declaredIn: holder.chain, path: declaration.path, from: viewer, path: path,
                        in: lookup
                    )
                    visibility.insert(isVisible)
                    if isVisible == true { found[key, default: []].insert(declaration.path) }
                }
                if !visibility.contains(true), visibility.contains(nil) { return .unknown }
            }
            guard let first = found.first else { return .undeclared }
            guard found.count == 1 else { return .unknown }
            // 선언이 여러 파일에 있으면 어느 것인지 가리지 않고 쓰는 파일에서 본 것으로 둔다.
            return .declared(type(first.key, seenFrom: first.value.count == 1 ? first.value.first : path))
        }
        func holders(_ spellings: [HTTPTypeSpelling]) -> [(chain: String, holds: (String) -> Bool?)] {
            records(of: spellings).map { record in (record.chain, { record.holds($0) }) }
        }
        // 적힌 사슬에서는 그 이름을 선언한 파일만 푼다. 그 사슬의 익스텐션을 모두 풀지 않는다.
        let written = primary(in: [(scope.chain, { declarationPath in
            guard !scope.chain.isEmpty else { return true }
            switch declaredType(writtenAs: scope.chain, at: declarationPath, in: lookup) {
            case let .declared(found): return isSame(found, as: scope)
            case .unknown:
                guard declares(scope, at: declarationPath) else { return false }
                // 풀지 못한 사슬도 같은 파일에서는 같은 타입이다.
                return declarationPath == path ? true : nil
            case .undeclared: return true
            }
        })])
        guard case .undeclared = written else { return written }
        let others = scope.chain.isEmpty ? [] : spellings(of: scope, in: lookup).filter { $0.chain != scope.chain }
        let direct = primary(in: holders(others))
        guard case .undeclared = direct else { return direct }
        let extensionOnly = ([scope.chain] + others.map(\.chain)).map(key(in:)).first {
            typeChains.contains($0) && typeAccess[$0, default: []].isEmpty
        }
        let extended = extensionOnly.map { QualifiedOwner.declared(type($0, seenFrom: scope.path)) } ?? .undeclared
        guard !scope.chain.isEmpty else { return extended }
        let supertypes = supertypes(of: scope, in: lookup)
        switch primary(in: holders(supertypes.chains)) {
        case .undeclared: return extended
        case let .declared(found): return supertypes.hasAmbiguousName ? .unknown : .declared(found)
        case .unknown: return .unknown
        }
    }
}
