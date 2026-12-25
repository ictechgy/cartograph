import CartographCore
import SwiftOperators
import SwiftParser
import SwiftSyntax

/// 스캐너가 찾은 route-call 과 그것을 감싸는 선언. USR 결합은 인덱스를 아는 위층이 한다.
public struct ScannedRouteCall: Hashable, Sendable {
    public let fact: RouteCallFact
    /// 호출을 감싸는 가장 안쪽 선언. 파일 최상위면 nil.
    public let declaration: EnclosingDeclaration?

    public init(fact: RouteCallFact, declaration: EnclosingDeclaration?) {
        self.fact = fact
        self.declaration = declaration
    }
}

/// 파일 하나를 훑은 결과.
public struct RouteCallScanResult: Hashable, Sendable {
    public let calls: [ScannedRouteCall]
    public let counts: RouteCallScanCounts
    /// 선언별 발견 호출 수. 키는 스캐너에 넘긴 래퍼 목록의 위치다. 0건 래퍼를 한계로 알리는 데 쓴다.
    public let callsByWrapper: [Int: Int]
    /// 라우터 타입 멤버의 분기 표. 멤버가 여러 파일에 흩어질 수 있어 문서 단위로 합쳐
    /// `HTTPRouteCallScanner.routerRouteCalls` 에 넘긴다.
    public let routerTables: [HTTPTargetMemberTable]
    /// Alamofire 라우터의 요청 조립 방식.
    public let routerRecipes: [HTTPRouterRecipe]
}

/// 프로젝트가 선언한 타입과 함수의 구문 표면. 래퍼 선언이 실제 심볼과 맞는지 확인하고,
/// 호출의 인자 레이블이 선언된 시그니처와 맞는지 볼 때 쓴다.
public struct HTTPDeclarationSurface: Hashable, Sendable {
    private enum PrimaryTypeKind: Hashable, Sendable {
        case actor
        case classType
        case enumType
        case structType
    }

    private struct InheritedType: Hashable, Sendable {
        let components: [String]?
    }

    /// 주 선언 하나에서 읽은 것. 같은 사슬을 파일마다 따로 선언했으면 그 파일의 선언만 골라 본다.
    private struct PrimaryDeclaration: Hashable, Sendable {
        let kind: PrimaryTypeKind
        /// 주 선언이 있는 파일. 모르면 빈 문자열이다.
        let path: String
        /// 이 선언에 적힌 접근 수준. 같은 파일의 다른 `#if` 가지가 같은 사슬을 다른 수준으로 선언할 수 있어
        /// 파일과 사슬만으로 `typeAccess` 에서 다시 찾지 않는다.
        let access: HTTPCallableTraits.Access
        /// 주 선언이 `#if` 안에 있어 빌드에 따라 없을 수 있는지.
        let isConditional: Bool
        /// 주 선언이 적은 제네릭 매개변수 이름. 익스텐션에는 적히지 않아 그 타입의 익스텐션에서 이것으로 찾는다.
        let genericParameters: Set<String>
        /// 주 선언을 감싼 `#if` 마다 그 선언이 든 가지. `HTTPSyntax.conditionalBranches` 가 적는 시작 위치다.
        let branches: [Int: Int]
        /// 본문에 언제나 컴파일되는 initializer가 있는지. `#if` 안의 것은 빌드에 따라 없다.
        let declaresInitializer: Bool
        /// class 주 선언에 적힌 전체 상속 타입 사슬. 첫 타입이 superclass인지 확인한다. class 가 아니면 nil 이다.
        let inheritance: [InheritedType]?
        /// 구조체의 저장 속성으로 읽은 멤버와이즈 이니셜라이저.
        let memberwise: HTTPMemberwiseInitializer?
    }

    private enum KnownInheritedType {
        case classType(HTTPDeclaredType)
        case protocolType
        case other
        case unknown
    }

    /// 선언하거나 확장한 타입 사슬(`A.B`).
    public private(set) var typeChains: Set<String> = []
    /// 타입 사슬 → 실제로 본 class·struct·enum·actor 주 선언들. extension-only 소유자에는 없다.
    private var primaryDeclarations: [String: Set<PrimaryDeclaration>] = [:]
    /// 타입 사슬 → 소유 타입과 바깥 타입이 선언한 제네릭 매개변수 이름.
    private var genericParametersByType: [String: Set<String>] = [:]
    /// 타입 사슬의 마지막 구성 요소들. "프로젝트가 이 이름의 타입을 선언했는가"를 사슬 전체를 훑지 않고 답한다.
    private(set) var typeLastNames: Set<String> = []
    /// 마지막 구성 요소 → 그 이름으로 끝나는 타입 사슬. URL 식의 `Type.member` 를 찾을 때 사슬 전체를 훑지 않는다.
    private(set) var typeChainsByLastName: [String: Set<String>] = [:]
    /// `타입 사슬\0함수 이름` → 오버로드별 외부 레이블(레이블 없음은 nil). 최상위 함수는 빈 사슬이다.
    public private(set) var functions: [String: [[String?]]] = [:]
    /// 타입 사슬 → 명시적 이니셜라이저의 외부 레이블들.
    public private(set) var initializers: [String: [[String?]]] = [:]
    var initializerSignatures: [String: [HTTPCallableSignature]] = [:]
    /// `functions` 와 같은 키 → 오버로드별 타입과 기본값.
    var functionSignatures: [String: [HTTPCallableSignature]] = [:]
    /// 타입 사슬 → 상속 절에 적힌 이름의 마지막 구성 요소(주 선언과 익스텐션을 합친 것).
    public private(set) var inheritedNames: [String: Set<String>] = [:]
    /// 프로토콜로 선언된 타입 사슬.
    public private(set) var protocolChains: Set<String> = []
    /// 프로토콜 사슬 → 그 선언이 있는 파일들. 다른 파일의 `private protocol Base {}` 는 이 파일의 `private class
    /// Base` 를 프로토콜로 만들지 않는다.
    private var protocolPaths: [String: Set<String>] = [:]
    /// enum 사슬 → case 선언들(선언 순서).
    public private(set) var enumCases: [String: [HTTPEnumCaseDeclaration]] = [:]
    /// 타입 사슬 → 주 선언 위치. 여러 곳이면 위치가 가장 앞선 것.
    public private(set) var typeSites: [String: HTTPTypeDeclarationSite] = [:]
    /// 타입 사슬 → 주 선언이 시작하는 모든 위치. 여러 타깃이 같은 이름의 타입을 따로 선언하면 둘 이상이다.
    private var typeStarts: [String: Set<CartographCore.SourceLocation>] = [:]
    /// `타입 사슬.프로퍼티` → 타입 표기의 마지막 구성 요소들. 다른 파일의 익스텐션에서 `session.request` 의
    /// 수신자 타입을 증명하는 데 쓴다.
    public private(set) var memberTypes: [String: Set<String>] = [:]
    /// `타입 사슬.프로퍼티` → 경로 조각을 담을 수 있는 타입인지. 생성 뒤 바꾸는 속성을 가르는 데 쓴다.
    private var memberKinds: [String: Set<HTTPParameterKind>] = [:]
    /// `타입 사슬.프로퍼티` → 선언마다 하나씩, 그 선언이 말하는 값의 타입.
    ///
    /// 키가 있으면 그 타입이 이름을 선언한 것이고, 값이 타입을 말하는 하나일 때만 타입을 안다. `memberTypes` 는
    /// 타입 표기만 모아서, 표기 없는 선언(`let client = makeBus()`)이 있는지와 그 선언의 생성자를 말하지 못한다.
    private var memberReceivers: [String: Set<HTTPDeclaredReceiver>] = [:]
    var staticStringMembers: [String: [HTTPStaticStringMember]] = [:]
    var typeAliases: [String: [HTTPTypeAliasDeclaration]] = [:]
    /// 별칭 이름들. 상속 절의 이름이 별칭이면 무엇을 상속하는지 이름으로 알 수 없다.
    var typeAliasNames: Set<String> = []
    /// 별칭의 마지막 이름 → 그 이름의 별칭 선언들. 대상을 읽지 못한 별칭도 든다.
    var aliasSites: [String: Set<HTTPTypeAliasSite>] = [:]
    /// 대상의 마지막 이름 → 그 타입을 가리키는 별칭의 이름들. 대상을 읽지 못한 별칭은 빈 이름 아래에 둔다.
    var aliasNamesByTarget: [String: Set<String>] = [:]
    /// 타입의 제네릭 매개변수와 연관 타입의 이름들. 표준 타입과 이름이 같으면 표기만으로 무슨 타입인지 모른다.
    private(set) var placeholderTypeNames: Set<String> = []
    /// 타입 사슬 → 상속 절에 적힌 타입들(`Provider`, `Network.Provider`). `inheritedNames` 는 원문이라 `@unchecked Sendable` 과 합성이 남는다.
    var supertypeNames: [String: Set<HTTPWrittenSupertype>] = [:]
    /// 상속 절에 이름으로 읽지 못한 타입이 있는 사슬.
    var chainsWithUnreadableSupertypes: Set<String> = []
    var associatedTypes: [String: [HTTPAssociatedTypeDeclaration]] = [:]
    var typeConditionality: [String: [Bool]] = [:]
    /// 타입 사슬 → 주 선언마다 적힌 접근 수준과 파일. 익스텐션으로만 본 타입은 없다.
    var typeAccess: [String: Set<HTTPTypeAccess>] = [:]
    /// 익스텐션에 적힌 타입 사슬 → 그 익스텐션이 있는 파일들. 익스텐션이 확장하는 타입은 그 파일에서 보이는 이름으로
    /// 정해진다. `private class Network: Actual {}` 의 `extension Network.Provider` 는 다른 파일에서도
    /// `Actual.Provider` 의 익스텐션이다.
    var extensionPaths: [String: Set<String>] = [:]
    /// 익스텐션에 적힌 타입 사슬 → 그 익스텐션마다의 자리. `#if MOCK struct Alias {} #else typealias Alias = Box …
    /// extension Alias {} #endif` 의 익스텐션은 그 `struct` 와 함께 컴파일되지 않는다. 파일만으로는 가릴 수 없다.
    var extensionSites: [String: Set<HTTPExtensionSite>] = [:]
    /// `declarations(source:path:)` 로 표면을 만든 파일 경로. 스캔은 여기 있는 파일의 선언을 다시 합치지 않는다.
    /// 경로 없이 만든 표면은 위치로 파일을 가를 수 없어 기록하지 않는다.
    var sourcePaths: Set<String> = []

    public init() {}

    /// 여러 파일의 표면을 합친다. 순서와 무관하게 같은 값이 되도록 집합과 목록만 더한다.
    public mutating func merge(_ other: HTTPDeclarationSurface) {
        sourcePaths.formUnion(other.sourcePaths)
        typeChains.formUnion(other.typeChains)
        primaryDeclarations.merge(other.primaryDeclarations) { $0.union($1) }
        genericParametersByType.merge(other.genericParametersByType) { $0.union($1) }
        typeLastNames.formUnion(other.typeLastNames)
        typeChainsByLastName.merge(other.typeChainsByLastName) { $0.union($1) }
        functions.merge(other.functions) { $0 + $1 }
        initializers.merge(other.initializers) { $0 + $1 }
        initializerSignatures.merge(other.initializerSignatures) { $0 + $1 }
        functionSignatures.merge(other.functionSignatures) { $0 + $1 }
        inheritedNames.merge(other.inheritedNames) { $0.union($1) }
        supertypeNames.merge(other.supertypeNames) { $0.union($1) }
        chainsWithUnreadableSupertypes.formUnion(other.chainsWithUnreadableSupertypes)
        typeAliasNames.formUnion(other.typeAliasNames)
        aliasSites.merge(other.aliasSites) { $0.union($1) }
        aliasNamesByTarget.merge(other.aliasNamesByTarget) { $0.union($1) }
        placeholderTypeNames.formUnion(other.placeholderTypeNames)
        protocolChains.formUnion(other.protocolChains)
        protocolPaths.merge(other.protocolPaths) { $0.union($1) }
        // 같은 파일을 두 번 합치면(스캔이 이 파일의 표면을 다시 더한다) case 가 겹친다. 위치로 중복을 없앤다.
        // 경로 없이 만든 표면(임베더 기본값)은 위치만으로 파일을 가를 수 없어 중복으로 보지 않는다.
        enumCases.merge(other.enumCases) { first, second in
            first + second.filter { candidate in candidate.start.path.isEmpty || !first.contains { $0.start == candidate.start } }
        }
        typeSites.merge(other.typeSites) { $0.start <= $1.start ? $0 : $1 }
        typeAccess.merge(other.typeAccess) { $0.union($1) }
        extensionPaths.merge(other.extensionPaths) { $0.union($1) }
        extensionSites.merge(other.extensionSites) { $0.union($1) }
        typeStarts.merge(other.typeStarts) { $0.union($1) }
        memberTypes.merge(other.memberTypes) { $0.union($1) }
        memberKinds.merge(other.memberKinds) { $0.union($1) }
        memberReceivers.merge(other.memberReceivers) { $0.union($1) }
        for (key, declarations) in other.staticStringMembers {
            for declaration in declarations where !staticStringMembers[key, default: []].contains(declaration) {
                staticStringMembers[key, default: []].append(declaration)
            }
        }
        for (key, declarations) in other.typeAliases {
            for declaration in declarations where !typeAliases[key, default: []].contains(declaration) {
                typeAliases[key, default: []].append(declaration)
            }
        }
        for (key, declarations) in other.associatedTypes {
            for declaration in declarations where !associatedTypes[key, default: []].contains(declaration) {
                associatedTypes[key, default: []].append(declaration)
            }
        }
        for (key, states) in other.typeConditionality {
            for state in states where !typeConditionality[key, default: []].contains(state) {
                typeConditionality[key, default: []].append(state)
            }
        }
    }

    mutating func addMemberType(_ key: String, type: String) {
        memberTypes[key, default: []].insert(type)
    }

    mutating func addMemberKind(_ key: String, _ kind: HTTPParameterKind) {
        memberKinds[key, default: []].insert(kind)
    }

    mutating func addMemberReceiver(_ key: String, _ receiver: HTTPDeclaredReceiver) {
        memberReceivers[key, default: []].insert(receiver)
    }

    /// 타입 문맥 안에서 프로퍼티 이름이 가리키는 선언과 그 타입. 안쪽 타입부터 찾는다.
    ///
    /// 타입마다 직접 선언한 이름, 물려받은 이름 순으로 보고 이름을 선언한 가장 안쪽 타입에서 멈춘다. 그 선언이
    /// 타입을 말하지 않거나(`let client = makeBus()`) 선언마다 다르면 모른다고 하고, 바깥 타입의 같은 이름으로
    /// 넘어가지 않는다. 안쪽 선언이 바깥 것을 가리기 때문이다. `final class Screen: Base` 가 `Base` 에서 물려받은
    /// `client` 도 바깥 `Outer` 의 `client` 를 가린다. 호출과 다른 파일에 있는 주 선언도 표면에 있으므로 여기서 본다.
    ///
    /// 물려받은 이름은 상위 타입을 모두 봤고 그 이름이 가리키는 타입이 하나일 때만 믿는다. `typealias Base =
    /// LocalBase` 나 소스 밖의 상위 클래스가 있으면, 이름이 같은 다른 `Base` 나 함께 준수한 프로토콜의 프로퍼티가
    /// 실제로 물려받은 것을 가린다고 말할 수 없다. 그때는 후보를 보지 않고 모른다고 한다.
    ///
    /// 쓰는 자리에서 볼 수 없는 선언은 이름을 가리지 않는다. 상위 클래스의 `private` 프로퍼티와 다른 파일의
    /// `fileprivate` 프로퍼티는 없는 것으로 보고 다음 스코프로 넘어간다.
    ///
    /// - Parameters:
    ///   - ofSelf: `self.client` 처럼 지금 인스턴스의 멤버만 가리키는지. 그렇다면 가장 안쪽 타입과 그 상위 타입만
    ///     본다. 바깥 타입의 프로퍼티는 다른 인스턴스의 것이다.
    ///   - path: 이름을 쓴 파일.
    func memberReceiver(
        named name: String, in enclosingTypes: [String], ofSelf: Bool, from path: String
    ) -> HTTPMemberReceiver {
        let types = enclosingTypes.flatMap { $0.split(separator: ".").map(String.init) }
        let viewer = types.joined(separator: ".")
        let lookup = HTTPSupertypeLookup()
        /// 그 사슬에 그 타입이 선언한 이름 가운데 쓰는 자리에서 보이는 것들. 보이는지 모르는 선언이 있으면 nil 이다.
        func visible(in owner: HTTPTypeRecords) -> Set<HTTPDeclaredReceiver>? {
            var result: Set<HTTPDeclaredReceiver> = []
            for receiver in memberReceivers[owner.chain + "." + name, default: []] where owner.holds(receiver.path) {
                let isVisible = isVisible(
                    receiver.access, declaredIn: owner.chain, path: receiver.path, from: viewer, path: path, in: lookup
                )
                guard let isVisible else { return nil }
                if isVisible { result.insert(receiver) }
            }
            return result
        }
        /// 그 사슬들이 선언한 이름이 말하는 타입들. 선언이 없는 사슬은 빠진다. 보이는지 모르는 선언이 있으면 nil 이다.
        func declared(in owners: [HTTPTypeSpelling]) -> Set<String?>? {
            var result: Set<String?> = []
            for owner in records(of: owners) {
                guard let receivers = visible(in: owner) else { return nil }
                if receivers.isEmpty { continue }
                result.insert(typeName(of: receivers, declaredIn: owner.chain.split(separator: ".").map(String.init)))
            }
            return result
        }
        for depth in stride(from: types.count, through: 1, by: -1) {
            // 감싸는 사슬은 이 파일에서 가리키는 타입으로 푼다. 같은 표기의 익스텐션이 다른 파일에서는 다른 타입을
            // 확장한다.
            let owner = enclosingType(writtenAs: types.prefix(depth).joined(separator: "."), at: path, in: lookup)
            // 직접 선언한 이름이다. 같은 타입을 다른 경로로 확장한 익스텐션(`extension Network.Provider`)이 적은 것도
            // 물려받은 것이 아니라 그 타입의 것이라, 상위 타입이나 프로토콜의 같은 이름보다 먼저다.
            guard let direct = declared(in: spellings(of: owner, in: lookup)) else { return .declared(nil) }
            if !direct.isEmpty { return .declared(direct.count == 1 ? direct.first ?? nil : nil) }
            let supertypes = supertypes(of: owner, in: lookup)
            guard supertypes.isComplete, let inherited = declared(in: supertypes.chains) else { return .declared(nil) }
            if !inherited.isEmpty {
                // 같은 이름의 타입이 여럿이면 어느 쪽을 물려받았는지 모른다.
                return .declared(inherited.count == 1 && !supertypes.hasAmbiguousName ? inherited.first ?? nil : nil)
            }
            if ofSelf { break }
        }
        return .undeclared
    }

    /// 같은 이름의 선언들이 한목소리로 말하는 타입 이름. 선언이 여럿이거나 타입을 말하지 않으면 nil 이다.
    ///
    /// 초기식의 호출에서 읽은 이름은 그 호출이 소스에 선언된 함수를 부르는 것이 아닐 때만 타입이다.
    ///
    /// - Parameters:
    ///   - chain: 선언을 감싸는 타입 사슬. 파일 최상위면 비어 있다.
    ///   - path: 선언이 있는 파일. 선언이 제 파일을 알면 생략한다.
    func typeName(of receivers: Set<HTTPDeclaredReceiver>, declaredIn chain: [String], path: String? = nil) -> String? {
        guard receivers.count == 1, let receiver = receivers.first, let type = receiver.type else { return nil }
        if let call = receiver.call, callsFunction(call, from: chain, path: path ?? receiver.path) { return nil }
        return type
    }

    /// 대문자로 시작하는 이름의 호출이 소스에 선언된 함수를 부르는 것인지.
    ///
    /// `struct Factory { static func APIClient() -> LocalBus }` 가 있으면 `Factory.APIClient()` 는 `APIClient` 를
    /// 만들지 않는다. 한정자는 부르는 자리에서 보이는 타입으로 푼다. 이름의 끝만 견주면 `Other.Env` 의 함수가
    /// `Env.APIClient()` 를 가린다. 그 타입과 상위 타입이 선언한 함수 가운데 이 호출의 레이블과 인자 수로 부를 수
    /// 있고 부르는 자리에서 보이는 것이 있어야 함수 호출이다. 한정 없는 `APIClient()` 는 감싸는 타입들의 메서드나
    /// 모듈 함수일 수 있다. 한정자가 별칭이라 무엇을 가리키는지 모르면 함수일 수 있다고 본다.
    ///
    /// - Parameters:
    ///   - chain: 호출을 감싸는 타입 사슬. 파일 최상위나 모듈 함수 안이면 비어 있다.
    ///   - path: 호출이 있는 파일.
    func callsFunction(_ call: HTTPConstructorCall, from chain: [String], path: String) -> Bool {
        guard let name = call.callee.last else { return false }
        let qualifier = Array(call.callee.dropLast())
        let lookup = HTTPSupertypeLookup()
        let owners: [HTTPDeclaredType]
        if qualifier.isEmpty {
            owners = (0...chain.count).map {
                enclosingType(writtenAs: chain.prefix($0).joined(separator: "."), at: path, in: lookup)
            }
        } else {
            switch qualifiedOwner(qualifier, from: chain, path: path, in: lookup) {
            case let .declared(owner): owners = [owner]
            case .unknown: return true
            case .undeclared: return false
            }
        }
        let viewer = chain.joined(separator: ".")
        /// 그 사슬이 선언한 것 가운데 이 호출로 부를 수 있고 부르는 자리에서 보이는 것이 있는지.
        func accepts(_ candidates: [HTTPCallableCandidate], declaredIn declaring: String) -> Bool {
            self.accepts(
                candidates, declaredIn: declaring, labels: call.labels, trailingClosures: call.trailingClosures,
                from: viewer, path: path, in: lookup
            )
        }
        return owners.contains { owner in
            // 같은 타입을 다른 경로로 확장한 익스텐션(`extension Network.Provider`)이 선언하거나 거기서 채택한
            // 프로토콜이 준 함수도 그 타입의 것이다. 무엇을 확장하는지 풀지 못한 익스텐션의 함수도 그럴 수 있다.
            // 같은 표기로 다른 타입을 확장한 다른 파일의 익스텐션이 적은 함수는 아니다.
            // 한정자가 가리킨 타입의 멤버는 그 선언이 있는 파일의 것이다. 부르는 파일이 그 바깥 이름을 따로
            // 선언했어도 그 선언의 멤버로 바꿔 읽지 않는다.
            let declaring = owner.chain.isEmpty ? [HTTPTypeRecords(chain: "") { _ in true }] : records(
                of: supertypes(of: owner, in: lookup).memberChains + unresolvedExtensions(of: owner.chain, in: lookup)
            )
            let functions = declaring.flatMap { record in
                functionCandidates(named: name, in: record).filter { accepts([$0], declaredIn: record.chain) }
            }
            guard !functions.isEmpty else { return false }
            // 프로토콜이 준 함수뿐이면 그 타입에 중첩한 같은 이름의 타입이 먼저다. `Provider.APIClient()` 는
            // `struct APIClient` 를 만들고, `extension Service { static func APIClient() }` 를 부르지 않는다. 타입이나
            // 상위 클래스가 직접 선언한 함수와 겹치면 어느 쪽인지 가리지 않는다. 그 타입을 이 호출로 만들 수 있는지
            // 모를 때도 가리지 않는다.
            // 프로토콜인지는 함수마다 그것을 적은 익스텐션이 확장하는 타입으로 가린다. `typealias Serving = Service`
            // 의 `extension Serving` 이 준 함수도 프로토콜이 준 것이다.
            // 주 선언을 `#if` 안에 둔 타입은 빌드에 따라 없다. 그때는 프로토콜이 준 함수를 부른다.
            guard !owner.chain.isEmpty, functions.allSatisfy({ isProtocol($0.declaredOwner) }),
                  case let .declared(type) = nestedType(named: name, in: owner, from: viewer, path: path, in: lookup),
                  isConcreteType(type.chain), !isConditionallyDeclared(type) else { return true }
            let constructs = constructs(
                type, labels: call.labels, trailingClosures: call.trailingClosures, from: viewer, path: path, in: lookup
            )
            return constructs != true
        }
    }

    /// 래퍼 소유 타입이 선언한 속성의 종류. 선언을 못 찾았거나 소유 타입마다 다르면 모른다.
    func memberKind(named name: String, of declaration: HTTPWrapperDeclaration) -> HTTPParameterKind {
        let kinds = chains(matching: declaration).reduce(into: Set<HTTPParameterKind>()) { result, owner in
            result.formUnion(memberKinds[owner + "." + name, default: []])
        }
        return kinds.count == 1 ? kinds.first ?? .unknown : .unknown
    }

    /// - Parameter path: 선언이 있는 파일. 모르면 빈 문자열이다.
    mutating func addInheritance(_ chain: String, names: [String], isProtocol: Bool, path: String) {
        inheritedNames[chain, default: []].formUnion(names)
        guard isProtocol else { return }
        protocolChains.insert(chain)
        protocolPaths[chain, default: []].insert(path)
    }

    /// 그 타입이 프로토콜인지. 사슬을 파일마다 따로 선언했으면 그 타입의 선언이 있는 파일의 것만 본다.
    func isProtocol(_ type: HTTPDeclaredType) -> Bool {
        protocolPaths[type.chain, default: []].contains { declares(type, at: $0) }
    }

    /// 별칭 선언 하나를 기록한다. 대상을 읽지 못했어도 그 이름이 별칭이라는 것은 남긴다.
    mutating func addAliasSite(_ site: HTTPTypeAliasSite) {
        guard let name = site.chain.split(separator: ".").last.map(String.init) else { return }
        aliasSites[name, default: []].insert(site)
        aliasNamesByTarget[site.target?.last ?? "", default: []].insert(name)
    }

    mutating func addCase(_ chain: String, _ declaration: HTTPEnumCaseDeclaration) {
        enumCases[chain, default: []].append(declaration)
    }

    mutating func addTypeSite(_ chain: String, _ site: HTTPTypeDeclarationSite) {
        typeStarts[chain, default: []].insert(site.start)
        if let existing = typeSites[chain], existing.start <= site.start { return }
        typeSites[chain] = site
    }

    mutating func addType(_ chain: [String], isConditional: Bool, isExtension: Bool = false) {
        let key = chain.joined(separator: ".")
        typeChains.insert(key)
        if let last = chain.last {
            typeLastNames.insert(last)
            typeChainsByLastName[last, default: []].insert(key)
        }
        if !isExtension || typeConditionality[key, default: []].isEmpty {
            typeConditionality[key, default: []].append(isConditional)
        }
    }

    /// - Parameter site: 주 선언이 있는 파일과, 그 선언이 `#if` 안에 있는지.
    fileprivate mutating func addPrimaryClass(_ chain: [String], _ node: ClassDeclSyntax, at site: PrimarySite) {
        let inheritance = node.inheritanceClause?.inheritedTypes.map {
            InheritedType(components: HTTPSyntax.typeComponents($0.type))
        }
        addPrimaryType(chain, kind: .classType, members: node.memberBlock, at: site, inheritance: inheritance ?? [])
    }

    fileprivate mutating func addPrimaryStruct(_ chain: [String], _ node: StructDeclSyntax, at site: PrimarySite) {
        let memberwise = HTTPMemberwiseInitializer(node.memberBlock, path: site.path)
        addPrimaryType(chain, kind: .structType, members: node.memberBlock, at: site, memberwise: memberwise)
    }

    fileprivate mutating func addPrimaryEnum(_ chain: [String], _ node: EnumDeclSyntax, at site: PrimarySite) {
        addPrimaryType(chain, kind: .enumType, members: node.memberBlock, at: site)
    }

    fileprivate mutating func addPrimaryActor(_ chain: [String], _ node: ActorDeclSyntax, at site: PrimarySite) {
        addPrimaryType(chain, kind: .actor, members: node.memberBlock, at: site)
    }

    fileprivate typealias PrimarySite = (
        path: String, access: HTTPCallableTraits.Access, isConditional: Bool, genericParameters: Set<String>,
        branches: [Int: Int]
    )

    private mutating func addPrimaryType(
        _ chain: [String], kind: PrimaryTypeKind, members: MemberBlockSyntax, at site: PrimarySite,
        inheritance: [InheritedType]? = nil, memberwise: HTTPMemberwiseInitializer? = nil
    ) {
        primaryDeclarations[chain.joined(separator: "."), default: []].insert(PrimaryDeclaration(
            kind: kind, path: site.path, access: site.access, isConditional: site.isConditional,
            genericParameters: site.genericParameters, branches: site.branches,
            declaresInitializer: members.members.contains { $0.decl.is(InitializerDeclSyntax.self) },
            inheritance: inheritance, memberwise: memberwise
        ))
    }

    /// 그 타입의 주 선언들. 사슬을 파일마다 따로 선언했으면 그 타입의 선언이 있는 파일의 것만이다.
    ///
    /// `A.swift` 와 `main.swift` 가 같은 표기로 서로 다른 `Network.Provider.APIClient` 를 선언했으면 한 타입의 종류와
    /// 저장 속성, 상속 절을 다른 타입의 것과 섞지 않는다.
    private func primaryDeclarations(of type: HTTPDeclaredType) -> Set<PrimaryDeclaration> {
        primaryDeclarations[type.chain, default: []].filter { declares(type, at: $0.path) }
    }

    /// 소스에서 주 선언을 본 class·struct·enum·actor 인지.
    func isConcreteType(_ chain: String) -> Bool { primaryDeclarations[chain] != nil }

    /// 그 타입의 주 선언이 `#if` 안에 있어 빌드에 따라 없을 수 있는지.
    ///
    /// 주 선언만 본다. `#if DEBUG` 안의 `extension Provider.APIClient {}` 나 다른 파일이 같은 표기로 선언한 다른
    /// 타입은 이 타입이 있는지와 무관하다.
    func isConditionallyDeclared(_ type: HTTPDeclaredType) -> Bool {
        primaryDeclarations(of: type).contains(where: \.isConditional)
    }

    /// 그 타입의 주 선언 가운데 `site` 의 익스텐션과 함께 컴파일될 수 있는 것.
    ///
    /// 같은 파일에서 같은 `#if` 의 다른 가지에 든 주 선언만 뺀다. `#if DEBUG struct Box<Paths> {} #else struct Box {}
    /// extension Box { … } #endif` 의 익스텐션은 `Box<Paths>` 와 함께 컴파일되지 않는다. 다른 파일의 빌드 조건은
    /// 견주지 않는다.
    private func primaryDeclarations(
        of type: HTTPDeclaredType, compiledWith site: HTTPExtensionSite
    ) -> Set<PrimaryDeclaration> {
        primaryDeclarations(of: type).filter { site.isCompiled(with: $0.branches, at: $0.path) }
    }

    /// 그 사슬의 주 선언 가운데 `site` 의 익스텐션과 함께 컴파일될 수 있는 것들.
    func compiledPrimaries(of chain: String, with site: HTTPExtensionSite) -> [HTTPCompiledPrimary] {
        compiled(primaryDeclarations[chain, default: []], with: site)
    }

    /// 그 타입의 주 선언 가운데 `site` 의 익스텐션과 함께 컴파일될 수 있는 것들.
    func compiledPrimaries(of type: HTTPDeclaredType, with site: HTTPExtensionSite) -> [HTTPCompiledPrimary] {
        compiled(primaryDeclarations(of: type), with: site)
    }

    private func compiled(
        _ declarations: Set<PrimaryDeclaration>, with site: HTTPExtensionSite
    ) -> [HTTPCompiledPrimary] {
        declarations.filter { site.isCompiled(with: $0.branches, at: $0.path) }.map {
            HTTPCompiledPrimary(
                path: $0.path, access: $0.access, genericParameters: $0.genericParameters,
                isGuaranteed: site.guarantees($0.branches, at: $0.path)
            )
        }
    }

    /// 그 타입의 주 선언이 있지만 모두 `site` 의 익스텐션과 함께 컴파일되지 않는 가지의 것인지.
    ///
    /// `#if DEBUG struct Box<Paths> {} #else typealias Box = Base … extension Box { … } #endif` 의 익스텐션에서
    /// `Box` 는 그 `struct` 가 아니다. 그 선언의 제네릭 매개변수만 빼고 `Box` 를 제네릭 없는 타입으로 읽으면 안 된다.
    func isDeclaredOnlyInOtherBranches(_ type: HTTPDeclaredType, than site: HTTPExtensionSite) -> Bool {
        !primaryDeclarations(of: type).isEmpty && primaryDeclarations(of: type, compiledWith: site).isEmpty
    }

    /// 같은 타입이 여러 번 선언됐는지. 그렇다면 여기 모인 멤버가 한 타입에 함께 있다고 볼 수 없다. 파일마다 따로
    /// 선언한 사슬은 그 타입의 선언이 있는 파일에서만 센다.
    func isDeclaredRepeatedly(_ type: HTTPDeclaredType) -> Bool {
        typeStarts[type.chain, default: []].count(where: { declares(type, at: $0.path) }) > 1
    }

    /// 컴파일러가 만든 멤버와이즈 이니셜라이저를 쓸 수 있는 타입인지. 그 매개변수는 여기서 읽지 않는다.
    func hasMemberwiseInitializer(_ type: HTTPDeclaredType) -> Bool {
        let declarations = primaryDeclarations(of: type)
        return declarations.contains { $0.kind == .structType } && declarations.contains { !$0.declaresInitializer }
    }

    /// 그 사슬로 주 선언을 한 타입들. 파일마다 따로 선언한 사슬이면 파일마다 하나다.
    func primaryTypes(_ chain: String) -> Set<HTTPDeclaredType> {
        Set(primaryDeclarations[chain, default: []].map { type(chain, seenFrom: $0.path) })
    }

    /// 주 선언의 본문이 어느 빌드에서나 이니셜라이저를 선언하는지.
    func alwaysDeclaresInitializer(_ chain: String) -> Bool {
        primaryDeclarations[chain]?.allSatisfy(\.declaresInitializer) == true
    }

    /// 주 선언이 적지 않아도 컴파일러에게서 받는 이니셜라이저.
    ///
    /// 본문에 적은 이니셜라이저만 그것을 없앤다. 익스텐션에 적은 `init` 은 구조체의 멤버와이즈도, 클래스가 물려받는
    /// 것도 그대로 둔다. 그 타입의 주 선언이 여럿이거나 상위 클래스를 소스에서 찾지 못하면 모른다. 다른 파일이 같은
    /// 표기로 선언한 다른 타입은 세지 않는다.
    func implicitInitializer(of type: HTTPDeclaredType) -> HTTPImplicitInitializer {
        let declarations = primaryDeclarations(of: type)
        guard declarations.count == 1, let declaration = declarations.first, !isDeclaredRepeatedly(type) else {
            return .unknown
        }
        let declaresInitializer = declaration.declaresInitializer
        switch declaration.kind {
        case .enumType:
            // 원시값이 있는 열거형의 `init(rawValue:)` 은 여기서 읽지 않는다.
            return declaresInitializer ? .none : .unknown
        case .actor:
            return declaresInitializer ? .none : .noArgument
        case .structType:
            if declaresInitializer { return .none }
            return declaration.memberwise.map(HTTPImplicitInitializer.memberwise) ?? .unknown
        case .classType:
            guard let inherited = declaration.inheritance?.first else {
                return declaresInitializer ? .none : .noArgument
            }
            guard let components = inherited.components else { return .unknown }
            switch knownInheritedType(components, relativeTo: type) {
            case .protocolType: return declaresInitializer ? .none : .noArgument
            // 본문이 편의 이니셜라이저만 적었으면 지정 이니셜라이저를 그대로 물려받는다. 어느 쪽인지는 읽지 않는다.
            case let .classType(superclass): return declaresInitializer ? .unknown : .inherited(from: superclass)
            case .other, .unknown: return .unknown
            }
        }
    }

    mutating func addGenericParameters(_ names: Set<String>, to chain: [String]) {
        genericParametersByType[chain.joined(separator: "."), default: []].formUnion(names)
        placeholderTypeNames.formUnion(names)
    }

    mutating func addAssociatedType(_ chain: String, name: String, isConditional: Bool) {
        associatedTypes[chain, default: []].append(.init(name: name, isConditional: isConditional))
        placeholderTypeNames.insert(name)
    }

    mutating func addFunction(chain: [String], name: String, signature: HTTPCallableSignature) {
        let key = chain.joined(separator: ".") + "\0" + name
        functions[key, default: []].append(signature.labels)
        functionSignatures[key, default: []].append(signature)
    }

    mutating func addInitializer(chain: [String], signature: HTTPCallableSignature) {
        let owner = chain.joined(separator: ".")
        initializers[owner, default: []].append(signature.labels)
        initializerSignatures[owner, default: []].append(signature)
    }

    /// 실행 가능한 오버로드의 경로 타입을 유일하게 찾는다. 모호하면 해석하지 않는다.
    ///
    /// 소유 타입이 직접 적은 이니셜라이저 가운데 호출하는 자리에서 부를 수 있는 것만 후보다. 바깥에서 부른
    /// `private convenience init(_ value: Old)` 는 후보가 아니고, 그때 Swift 는 물려받은 것이나 프로토콜
    /// 익스텐션의 `init(_ value: Live)` 를 고른다. 부를 수 있는 것이 직접 적은 것 가운데 없으면 타입을 정하지
    /// 않는다. 직접 적은 것이 있으면 프로토콜 익스텐션이 준 것보다 먼저다. 그 밖의 후보(다른 표기나 별칭으로 적은
    /// 익스텐션, 무엇을 확장하는지 풀지 못한 익스텐션)가 이 레이블을 받으면 어느 쪽인지 가리지 않는다.
    ///
    /// 부를 수 있는지는 이니셜라이저를 적은 타입부터 본다. 다른 파일의 `private struct Endpoint` 가 적은
    /// `init(_ value: Extra)` 는 접근 수준을 적지 않았어도 이 파일의 `Endpoint(.users)` 가 부르는 것이 아니다.
    /// `#if` 안에 있거나 `@available` 같은 속성이 붙었거나 `async` 이거나 제네릭 조건이 걸린 것은 이 호출이 쓸 수
    /// 있는지 모른다. 그런 것만 직접 적었으면 프로토콜 익스텐션이 준 것보다 먼저라고 하지 않는다. 읽지 못한 상위
    /// 타입이 있을 때도 그렇다. 거기서 프로토콜 익스텐션이 준 것이 있을 수 있다.
    ///
    /// 선언의 이름과 맞는 사슬이 여럿이면(`Endpoint`, `Other.Endpoint`) 호출이 적은 이름을 호출한 자리에서 풀어 그
    /// 타입이 적은 것만 본다. 어느 타입인지 풀지 못하면 타입을 정하지 않는다.
    ///
    /// - Parameters:
    ///   - callee: 호출이 적은 타입의 이름들(`Other.Endpoint`). 감싸는 타입을 만드는 호출은 `Self` 다. 읽지 못했거나
    ///     호출한 자리의 지역 선언이 그 이름을 가렸으면 nil 이다.
    ///   - chain: 호출을 감싸는 타입 사슬. `path` 파일에 적힌 것이다.
    ///   - path: 호출이 있는 파일.
    func pathTypes(
        of declaration: HTTPWrapperDeclaration, labels: [String?], callee: [String]?, from chain: [String],
        path: String
    ) -> [[String]] {
        guard declaration.kind == .constructor else { return [] }
        guard let actualIndex = HTTPWrapperBinding.argumentIndex(for: declaration.pathArg, labels: labels) else {
            return []
        }
        let owners = chains(matching: declaration)
        guard !owners.isEmpty, owners.allSatisfy({
            initializerSetIsComplete(owner: $0, suppliedLabels: labels)
        }) else { return [] }
        let lookup = HTTPSupertypeLookup()
        let viewer = chain.joined(separator: ".")
        guard let callee, case let .declared(called) = qualifiedOwner(callee, from: chain, path: path, in: lookup)
        else { return [] }
        func isCallable(_ viable: HTTPViableSignature) -> Bool? {
            self.isCallable(viable, from: viewer, path: path, in: lookup)
        }
        var own: [HTTPViableSignature] = []
        for viable in ownViableSignatures(of: declaration, labels: labels)
        where isSame(viable.candidate.declaredOwner, as: called) {
            guard let isCallable = isCallable(viable) else { return [] }
            if isCallable { own.append(viable) }
        }
        let all = candidates(of: declaration)
        let others = all.viable(labels, trailingClosures: 0).filter {
            !owners.contains($0.candidate.owner) && isCallable($0) != false
        }
        // 프로토콜인지는 후보마다 그것을 적은 익스텐션이 확장하는 타입으로 가린다. 별칭으로 적은
        // `extension Serving` 도 프로토콜 익스텐션이다.
        let mayCompete = !others.isEmpty || !supertypes(of: called, in: lookup).isComplete
        guard !all.mayBeUnresolved(labels, trailingClosures: 0),
              others.allSatisfy({ isProtocol($0.candidate.declaredOwner) }),
              !mayCompete || own.contains(where: { !$0.isRestricted }) else { return [] }
        let candidates = own.map { viable -> [String]? in
            guard actualIndex < viable.mapping.count else { return nil }
            let parameterIndex = viable.mapping[actualIndex]
            guard parameterIndex < viable.signature.types.count,
                  let type = viable.signature.types[parameterIndex] else { return nil }
            let owner = viable.candidate.owner
            return resolveParameterType(
                type, owner: owner,
                shadowedBy: viable.signature.shadowedTypeNames.union(genericParametersByType[owner, default: []]),
                depth: 0, visitedAliases: []
            )
        }
        guard !candidates.isEmpty, candidates.allSatisfy({ $0 != nil }) else { return [] }
        let resolved = candidates.compactMap { $0 }
        let unique = Set(resolved.map { $0.joined(separator: ".") })
        return unique.count == 1 ? [resolved[0]] : []
    }

    /// 호출하는 자리에서 그 시그니처를 부를 수 있는지. 모르면 nil 이다. 시그니처를 적은 타입과 그것을 감싸는 타입이
    /// 그 자리에서 보이는지부터 본다.
    ///
    /// - Parameters:
    ///   - viewer: 호출을 감싸는 타입 사슬. `path` 파일에 적힌 것이다.
    func isCallable(
        _ viable: HTTPViableSignature, from viewer: String, path: String,
        in lookup: HTTPSupertypeLookup = HTTPSupertypeLookup()
    ) -> Bool? {
        let traits = viable.signature.traits
        let isOwnerVisible = isVisible(viable.candidate.declaredOwner, from: viewer, path: path, in: lookup)
        let isVisible = isVisible(
            traits.access, declaredIn: viable.candidate.owner, path: traits.path, from: viewer, path: path, in: lookup
        )
        if isOwnerVisible == false || isVisible == false { return false }
        return isOwnerVisible == nil ? nil : isVisible
    }

    /// 표면 밖에서 같은 레이블의 initializer가 추가될 수 있으면 enum 문맥 타입을 확정하지 않는다.
    func initializerSetIsComplete(owner: String, suppliedLabels: [String?]) -> Bool {
        let type = HTTPDeclaredType(owner)
        let kinds = Set(primaryDeclarations(of: type).map(\.kind))
        guard kinds.count == 1, let kind = kinds.first else { return false }
        switch kind {
        case .actor, .enumType:
            return true
        case .structType:
            return !hasMemberwiseInitializer(type)
        case .classType:
            switch superclass(of: type) {
            case .none:
                return true
            case let .classType(superclass):
                return !classHierarchyMaySupplyInitializer(
                    superclass, suppliedLabels: suppliedLabels, visiting: [type], depth: 0
                )
            case .unknown:
                return false
            }
        }
    }

    /// 그 클래스나 그 위의 클래스가 이 레이블로 부를 수 있는 이니셜라이저를 적었을 수 있는지.
    ///
    /// 클래스마다 그 타입의 사슬을 모두 본다. `class Network: Actual {}` 의 `extension Network.Base` 가 적은
    /// `convenience init(_:)` 은 `Actual.Base` 의 것이라 `Actual.Base` 사슬에는 없다. 무엇을 확장하는지 풀지 못한
    /// 익스텐션의 이니셜라이저도 그 클래스의 것일 수 있다.
    private func classHierarchyMaySupplyInitializer(
        _ owner: HTTPDeclaredType, suppliedLabels: [String?], visiting: Set<HTTPDeclaredType>, depth: Int
    ) -> Bool {
        guard depth < 64, !visiting.contains(owner) else { return true }
        let lookup = HTTPSupertypeLookup()
        let declaring = records(
            of: spellings(of: owner, in: lookup) + unresolvedExtensions(of: owner.chain, in: lookup)
        )
        let isSupplied = declaring.contains { record in
            initializerSignatures[record.chain, default: []].contains {
                record.holds($0.traits.path) && $0.mapping(suppliedLabels) != nil
            }
        }
        if isSupplied { return true }
        guard Set(primaryDeclarations(of: owner).map(\.kind)) == [.classType] else { return true }
        switch superclass(of: owner) {
        case .none:
            return false
        case let .classType(superclass):
            return classHierarchyMaySupplyInitializer(
                superclass, suppliedLabels: suppliedLabels, visiting: visiting.union([owner]), depth: depth + 1
            )
        case .unknown:
            return true
        }
    }

    /// 클래스의 상위 클래스. 주 선언들의 상속 절이 한목소리일 때만 안다.
    private enum Superclass {
        /// 상위 클래스가 없다. 상속 절이 없거나 첫 타입이 프로토콜이다.
        case none
        case classType(HTTPDeclaredType)
        case unknown
    }

    private func superclass(of type: HTTPDeclaredType) -> Superclass {
        let clauses = Set(primaryDeclarations(of: type).map(\.inheritance))
        guard clauses.count == 1, let clause = clauses.first, let clause else { return .unknown }
        guard let inherited = clause.first else { return .none }
        guard let components = inherited.components else { return .unknown }
        switch knownInheritedType(components, relativeTo: type) {
        case .protocolType: return .none
        case let .classType(superclass): return .classType(superclass)
        case .other, .unknown: return .unknown
        }
    }

    /// 상속 절 위치의 이름 찾기로 프로젝트 내부 protocol과 class만 증명한다.
    ///
    /// 이름은 한정자와 같은 길로 푼다. 첫 이름을 그 클래스를 감싸는 타입부터 모듈까지 찾고 나머지를 찾은 타입과 그
    /// 상위 타입에서 찾는다. `class Network: Actual {}` 가 있으면 `class APIClient: Network.Base` 의 상위 클래스는
    /// `Actual.Base` 다. 사슬을 이어 붙인 `Network.Base` 는 선언된 적이 없다. 주 선언이 여러 파일에 있으면 어느
    /// 파일에서 풀어도 같은 타입이어야 한다.
    private func knownInheritedType(_ type: [String], relativeTo owner: HTTPDeclaredType) -> KnownInheritedType {
        let scope = owner.chain.split(separator: ".").dropLast().map(String.init)
        let lookup = HTTPSupertypeLookup()
        let found = Set(typeAccess[owner.chain, default: []].filter { declares(owner, at: $0.path) }.map {
            qualifiedOwner(type, from: scope, path: $0.path, in: lookup)
        })
        guard found.count == 1, case let .declared(inherited) = found.first else { return .unknown }
        let isProtocol = isProtocol(inherited)
        let kinds = Set(primaryDeclarations(of: inherited).map(\.kind))
        guard !isProtocol || kinds.isEmpty else { return .unknown }
        if isProtocol { return .protocolType }
        guard kinds.count == 1, let kind = kinds.first else { return .unknown }
        return kind == .classType ? .classType(inherited) : .other
    }

    /// 호출이 경로 매개변수를 기본값으로 생략한 실행 가능한 이니셜라이저와 맞는지.
    func acceptsOmittedPath(of declaration: HTTPWrapperDeclaration, labels: [String?]) -> Bool {
        guard declaration.kind == .constructor else { return false }
        return ownViableSignatures(of: declaration, labels: labels).contains { candidate in
            guard let parameterIndex = HTTPWrapperBinding.argumentIndex(
                for: declaration.pathArg, labels: candidate.signature.labels
            ) else { return false }
            return candidate.signature.canOmit(at: parameterIndex) && !candidate.mapping.contains(parameterIndex)
        }
    }

    /// 선언 위치의 타입 이름 찾기 규칙으로 매개변수 타입을 구체 선언까지 푼다.
    private func resolveParameterType(
        _ type: [String], owner: String, shadowedBy names: Set<String>, depth: Int,
        visitedAliases: Set<String>
    ) -> [String]? {
        guard depth < 64, let root = type.first, !names.contains(root) else { return nil }
        let ownerComponents = owner.split(separator: ".").map(String.init)
        for scopeDepth in stride(from: ownerComponents.count, through: 0, by: -1) {
            let candidate = Array(ownerComponents.prefix(scopeDepth)) + type
            let key = candidate.joined(separator: ".")
            let aliases = typeAliases[key, default: []]
            let isDirect = typeChains.contains(key)
            guard isDirect || !aliases.isEmpty else { continue }
            guard !(isDirect && !aliases.isEmpty) else { return nil }
            if isDirect { return candidate }
            guard aliases.count == 1, let alias = aliases.first, !alias.isConditional,
                  !visitedAliases.contains(key) else { return nil }
            return resolveParameterType(
                alias.target, owner: candidate.dropLast().joined(separator: "."), shadowedBy: names,
                depth: depth + 1, visitedAliases: visitedAliases.union([key])
            )
        }
        return nil
    }

    /// 소유 타입과 맞는 선언된 타입 사슬들.
    func chains(matching declaration: HTTPWrapperDeclaration) -> [String] {
        typeChains.filter { declaration.ownerMatches($0.split(separator: ".").map(String.init)) }.sorted()
    }

    /// 선언이 가리키는 심볼이 이 표면에 있는지. 상속한 메서드도 있는 것이다. 없으면 `http-wrapper-unresolved:` 근거다.
    public func declares(_ declaration: HTTPWrapperDeclaration) -> Bool {
        switch declaration.kind {
        case .constructor: declaration.name == "init" && !chains(matching: declaration).isEmpty
        case .function: hasSignatures(of: declaration)
        }
    }
}

/// Swift 소스에서 클라이언트 HTTP 호출(`route-call`)을 찾는다.
///
/// 두 가지를 읽는다. (a) 사용자가 선언한 래퍼(`http-wrappers` v1)의 호출, (b) 동사와 경로를
/// 정적으로 증명할 수 있는 `URLRequest`·`URLSession` 직접 요청. 경로 문자열은 브리지 스캐너와 같은
/// 바인딩 수집기(`BindingCollector`)로 같은 파일 상수를 풀고, 조각(리터럴·보간)으로 펼친 뒤
/// 공통 해석 규칙(`HTTPRouteURLResolver`)에 맡긴다. 규칙 자체는 구문을 모르는 `CartographCore` 에 있다.
public struct HTTPRouteCallScanner: Sendable {
    /// 이 도구가 읽는 Swift 래퍼 선언. 다른 언어의 선언은 위층이 걸러 넘긴다.
    public let wrappers: [HTTPWrapperDeclaration]
    /// 프로젝트 전체의 선언 표면. 래퍼 소유 타입과 시그니처를 확인한다.
    public let surface: HTTPDeclarationSurface

    public init(wrappers: [HTTPWrapperDeclaration], surface: HTTPDeclarationSurface = HTTPDeclarationSurface()) {
        self.wrappers = wrappers
        self.surface = surface
    }

    /// 파일 하나의 선언 표면. 모든 파일을 먼저 훑어 합친 뒤 `scan` 에 넘긴다.
    ///
    /// - Parameter path: enum case·라우터 타입의 위치를 적을 경로. 라우터 사실의 심볼을 이 위치로 찾는다.
    public static func declarations(source: String, path: String = "") -> HTTPDeclarationSurface {
        let parsed = Parser.parse(source: source)
        let tree = OperatorTable.standardOperators.foldAll(parsed) { _ in }
            .as(SourceFileSyntax.self) ?? parsed
        let collector = HTTPSurfaceCollector(recorder: HTTPRouterSurfaceRecorder(
            converter: SourceLocationConverter(fileName: path, tree: tree), path: path
        ))
        collector.walk(tree)
        var surface = collector.surface
        if !path.isEmpty { surface.sourcePaths.insert(path) }
        return surface
    }

    /// 파일 하나에서 route-call 을 찾는다.
    ///
    /// - Parameters:
    ///   - resolvedValues: 값 흐름 분석이 증명한 식 위치 → 문자열. 파일 밖 상수를 푼다.
    ///   - declaredPath: `declarations(source:path:)` 로 이 소스의 표면을 합칠 때 쓴 경로. 값 흐름 재스캔처럼
    ///     `path` 를 다른 표기(실제 경로)로 줄 때 넘긴다. 없으면 `path` 로 찾는다.
    public func scan(
        source: String, path: String, isTestSource: Bool = false,
        resolvedValues: [CartographCore.SourceLocation: String] = [:], declaredPath: String? = nil
    ) -> RouteCallScanResult {
        let collector = collect(
            source: source, path: path, isTestSource: isTestSource, resolvedValues: resolvedValues,
            declaredPath: declaredPath
        )
        return RouteCallScanResult(
            calls: collector.calls, counts: collector.counts, callsByWrapper: collector.callsByWrapper,
            routerTables: collector.routerTables, routerRecipes: collector.routerRecipes
        )
    }

    /// 파일 하나를 훑은 방문자. `scan` 의 본체이고, 테스트는 이것으로 스캔 비용(쓴 표면·준수 조회 수)을 센다.
    func collect(
        source: String, path: String, isTestSource: Bool = false,
        resolvedValues: [CartographCore.SourceLocation: String] = [:], declaredPath: String? = nil
    ) -> HTTPRouteCallCollector {
        let parsed = Parser.parse(source: source)
        // `a = b` 와 `a + b` 를 읽으려면 연산자를 접어야 한다. 접지 못한 식은 그 식만 못 읽는다.
        let tree = OperatorTable.standardOperators.foldAll(parsed) { _ in }.as(SourceFileSyntax.self) ?? parsed
        let converter = SourceLocationConverter(fileName: path, tree: tree)
        let bindings = BindingCollector(converter: converter, resolvedValues: resolvedValues)
        bindings.walk(tree)
        let locals = HTTPLocalCollector()
        locals.walk(tree)
        // 표면이 이 파일의 선언에 적어 둔 경로. 접근 수준은 이 경로로 같은 파일인지 가린다.
        let surfacePath = declaredPath.flatMap { surface.sourcePaths.contains($0) ? $0 : nil } ?? path
        let collector = HTTPRouteCallCollector(
            wrappers: wrappers, converter: converter, bindings: bindings, locals: locals,
            surface: scanningSurface(tree, converter: converter, path: path, declaredPath: declaredPath),
            path: path, surfacePath: surfacePath, isTestSource: isTestSource
        )
        collector.walk(tree)
        return collector
    }

    /// 이 파일을 훑을 때 쓸 선언 표면.
    ///
    /// 위층(`routes`)은 모든 파일의 표면을 먼저 합쳐 넘기므로, 그렇게 합친 파일은 프로젝트 표면을 그대로 쓴다.
    /// 다시 합치면 사전 10여 개를 복사해 파일마다 프로젝트 표면 크기만큼 들고, 전체가 파일 수의 제곱으로 는다.
    /// 표면에 없는 파일(단독 파일을 넘긴 테스트·임베더)은 이 파일의 선언을 더한다. 이미 합친 파일을 다시 합쳐도
    /// 시그니처 목록이 겹칠 뿐이라 판정은 같다. 단, 다른 경로 표기로 합치면 위치가 든 선언(enum case·정적 멤버·
    /// typealias)이 두 벌이 되어 유일성 검사가 같은 파일 경로를 거부한다. 재스캔은 그래서 합칠 때의 경로를 넘긴다.
    private func scanningSurface(
        _ tree: SourceFileSyntax, converter: SourceLocationConverter, path: String, declaredPath: String?
    ) -> HTTPDeclarationSurface {
        guard !surface.sourcePaths.contains(declaredPath ?? path) else { return surface }
        let local = HTTPSurfaceCollector(recorder: HTTPRouterSurfaceRecorder(converter: converter, path: path))
        local.walk(tree)
        var merged = surface
        merged.merge(local.surface)
        return merged
    }
}

// MARK: - 선언 표면

/// 타입·함수·이니셜라이저 선언과 외부 레이블을 모은다. 본문 안의 지역 선언은 심볼이 아니라 뺀다.
private final class HTTPSurfaceCollector: SyntaxVisitor {
    private(set) var surface = HTTPDeclarationSurface()
    private var typeNames: [String] = []
    private var genericTypeNames: [Set<String>] = []
    private var typeIsExtension: [Bool] = []
    /// 원시 타입이 `String` 인 enum 선언의 깊이별 표시. case 의 암시적 원시값을 정한다.
    private var stringBacked: [Bool] = []
    private var conditionalDepth = 0
    private let recorder: HTTPRouterSurfaceRecorder

    init(recorder: HTTPRouterSurfaceRecorder) {
        self.recorder = recorder
        super.init(viewMode: .sourceAccurate)
    }

    private var chain: [String] { typeNames.flatMap { $0.split(separator: ".").map(String.init) } }

    /// 방금 쌓은 주 선언의 자리. 제네릭 매개변수는 그 선언이 적은 것이다.
    private func primarySite(of node: some SyntaxProtocol) -> HTTPDeclarationSurface.PrimarySite {
        let modifiers = node.asProtocol(WithModifiersSyntax.self)?.modifiers ?? []
        return (
            recorder.path, .readable(modifiers, of: node), conditionalDepth > 0, genericTypeNames.last ?? [],
            HTTPSyntax.conditionalBranches(around: node)
        )
    }

    private func push(
        _ name: String, _ node: some DeclSyntaxProtocol, inheritance: InheritanceClauseSyntax?,
        genericParameters: GenericParameterClauseSyntax? = nil, isProtocol: Bool = false,
        isExtension: Bool = false, isStringBacked: Bool = false
    ) -> SyntaxVisitorContinueKind {
        typeNames.append(SyntaxIdentifiers.unescaped(name))
        genericTypeNames.append(Set(genericParameters?.parameters.map {
            SyntaxIdentifiers.unescaped($0.name.text)
        } ?? []))
        typeIsExtension.append(isExtension)
        stringBacked.append(isStringBacked)
        surface.addType(chain, isConditional: conditionalDepth > 0, isExtension: isExtension)
        surface.addGenericParameters(
            genericTypeNames.reduce(into: Set<String>()) { $0.formUnion($1) }, to: chain
        )
        surface.addSupertypes(inheritance, to: chain, isExtension: isExtension, path: recorder.path)
        if isExtension {
            surface.extensionPaths[chain.joined(separator: "."), default: []].insert(recorder.path)
            surface.extensionSites[chain.joined(separator: "."), default: []].insert(
                HTTPExtensionSite(path: recorder.path, branches: HTTPSyntax.conditionalBranches(around: node))
            )
        } else {
            let modifiers = node.asProtocol(WithModifiersSyntax.self)?.modifiers ?? []
            surface.typeAccess[chain.joined(separator: "."), default: []].insert(
                HTTPTypeAccess(access: .readable(modifiers, of: node), path: recorder.path)
            )
        }
        recorder.recordType(node, chain: chain, inheritance: inheritance, isProtocol: isProtocol,
                            isExtension: isExtension, into: &surface)
        return .visitChildren
    }

    private func pop() {
        typeNames.removeLast()
        genericTypeNames.removeLast()
        typeIsExtension.removeLast()
        stringBacked.removeLast()
    }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        let result = push(
            node.name.text, node, inheritance: node.inheritanceClause,
            genericParameters: node.genericParameterClause
        )
        surface.addPrimaryClass(chain, node, at: primarySite(of: node))
        return result
    }
    override func visitPost(_: ClassDeclSyntax) { pop() }
    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        let result = push(
            node.name.text, node, inheritance: node.inheritanceClause,
            genericParameters: node.genericParameterClause
        )
        surface.addPrimaryStruct(chain, node, at: primarySite(of: node))
        return result
    }
    override func visitPost(_: StructDeclSyntax) { pop() }
    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
        let result = push(
            node.name.text, node, inheritance: node.inheritanceClause,
            genericParameters: node.genericParameterClause,
            isStringBacked: HTTPRouterSurfaceRecorder.isStringBacked(node.inheritanceClause)
        )
        surface.addPrimaryEnum(chain, node, at: primarySite(of: node))
        return result
    }
    override func visitPost(_: EnumDeclSyntax) { pop() }
    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
        let result = push(
            node.name.text, node, inheritance: node.inheritanceClause,
            genericParameters: node.genericParameterClause
        )
        surface.addPrimaryActor(chain, node, at: primarySite(of: node))
        return result
    }
    override func visitPost(_: ActorDeclSyntax) { pop() }
    override func visit(_ node: ProtocolDeclSyntax) -> SyntaxVisitorContinueKind {
        push(node.name.text, node, inheritance: node.inheritanceClause, isProtocol: true)
    }
    override func visitPost(_: ProtocolDeclSyntax) { pop() }
    override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind {
        push(HTTPSyntax.extendedTypeName(node.extendedType).text, node, inheritance: node.inheritanceClause, isExtension: true)
    }
    override func visitPost(_: ExtensionDeclSyntax) { pop() }

    override func visit(_: IfConfigDeclSyntax) -> SyntaxVisitorContinueKind {
        conditionalDepth += 1
        return .visitChildren
    }

    override func visitPost(_: IfConfigDeclSyntax) { conditionalDepth -= 1 }

    override func visit(_ node: EnumCaseDeclSyntax) -> SyntaxVisitorContinueKind {
        if !typeNames.isEmpty {
            recorder.recordCases(
                node, chain: chain, isStringBacked: stringBacked.last ?? false,
                isConditional: conditionalDepth > 0, into: &surface
            )
        }
        return .skipChildren
    }

    override func visit(_ node: AssociatedTypeDeclSyntax) -> SyntaxVisitorContinueKind {
        let chain = typeNames.joined(separator: ".")
        if surface.protocolChains.contains(chain) {
            surface.addAssociatedType(
                chain, name: SyntaxIdentifiers.unescaped(node.name.text), isConditional: conditionalDepth > 0
            )
        }
        return .skipChildren
    }

    override func visit(_ node: PatternBindingSyntax) -> SyntaxVisitorContinueKind {
        if !typeNames.isEmpty, !DeclarationCollector.isInsideBody(node),
           let name = node.pattern.as(IdentifierPatternSyntax.self)?.identifier.text {
            let key = (chain + [SyntaxIdentifiers.unescaped(name)]).joined(separator: ".")
            if let type = node.typeAnnotation.flatMap({ HTTPSyntax.typeBaseName($0.type) }) {
                surface.addMemberType(key, type: type)
            }
            surface.addMemberKind(key, node.typeAnnotation.map { HTTPParameterKind($0.type) }
                ?? node.initializer.map { HTTPParameterKind(literal: $0.value) } ?? .unknown)
            surface.addMemberReceiver(key, HTTPDeclaredReceiver(node, path: recorder.path))
        }
        if !typeNames.isEmpty, !DeclarationCollector.isInsideBody(node),
           let name = node.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
           let declaration = node.parent?.parent?.as(VariableDeclSyntax.self) {
            let isStatic = declaration.modifiers.contains { modifier in
                ["static", "class"].contains(modifier.name.text)
            }
            guard isStatic else { return .skipChildren }
            let isLet = declaration.bindingSpecifier.tokenKind == .keyword(.let)
            let expression = node.initializer.map { HTTPRouterSurfaceRecorder.stringExpression($0.value) }
                ?? .unknown
            let isStringTyped: Bool
            if let annotation = node.typeAnnotation?.type.trimmedDescription {
                isStringTyped = annotation == "String" || annotation == "Swift.String"
            } else {
                isStringTyped = expression != .unknown || node.initializer?.value.is(StringLiteralExprSyntax.self) == true
            }
            let location = recorderLocation(of: node)
            surface.addStaticStringMember(.init(
                owner: chain.joined(separator: "."), name: SyntaxIdentifiers.unescaped(name),
                expression: expression, isSafe: isLet && node.initializer != nil && isStringTyped,
                location: location, isConditional: conditionalDepth > 0
            ))
        }
        return .skipChildren
    }

    override func visit(_ node: TypeAliasDeclSyntax) -> SyntaxVisitorContinueKind {
        guard !DeclarationCollector.isInsideBody(node) else { return .skipChildren }
        let name = SyntaxIdentifiers.unescaped(node.name.text)
        surface.typeAliasNames.insert(name)
        surface.addAliasSite(HTTPTypeAliasSite(
            chain: (chain + [name]).joined(separator: "."), access: .readable(node.modifiers, of: node),
            path: recorder.path, target: Self.namedType(node.initializer.value),
            specialization: Self.specialization(node.initializer.value), isConditional: conditionalDepth > 0,
            branches: HTTPSyntax.conditionalBranches(around: node)
        ))
        guard let target = HTTPRouterSurfaceRecorder.typeComponents(node.initializer.value) else { return .skipChildren }
        let location = recorderLocation(of: node)
        surface.addTypeAlias(
            chain, name: name, target: target, location: location,
            isConditional: conditionalDepth > 0
        )
        return .skipChildren
    }

    /// 이름을 점으로 이은 타입 표기의 이름들. 제네릭 인자는 뺀다. 옵셔널·배열·함수 타입처럼 이름 하나로 말할 수
    /// 없는 타입이면 nil 이다.
    private static func namedType(_ type: TypeSyntax) -> [String]? {
        if let identifier = type.as(IdentifierTypeSyntax.self) {
            return [SyntaxIdentifiers.unescaped(identifier.name.text)]
        }
        guard let member = type.as(MemberTypeSyntax.self), let base = namedType(member.baseType) else { return nil }
        return base + [SyntaxIdentifiers.unescaped(member.name.text)]
    }

    /// 이름을 점으로 이은 타입 표기가 제네릭 인자를 적었으면 그 표기 전체. 적지 않았으면 빈 문자열이다.
    private static func specialization(_ type: TypeSyntax) -> String {
        var current: TypeSyntax? = type
        while let syntax = current {
            if let identifier = syntax.as(IdentifierTypeSyntax.self) {
                return identifier.genericArgumentClause == nil ? "" : HTTPCallableTraits.text(type)
            }
            guard let member = syntax.as(MemberTypeSyntax.self) else { return "" }
            if member.genericArgumentClause != nil { return HTTPCallableTraits.text(type) }
            current = member.baseType
        }
        return ""
    }

    private func recorderLocation(of node: some SyntaxProtocol) -> CartographCore.SourceLocation {
        guard let converter = recorder.converter else {
            return CartographCore.SourceLocation(path: recorder.path, line: 1, column: 1)
        }
        let location = converter.location(for: node.positionAfterSkippingLeadingTrivia)
        return CartographCore.SourceLocation(path: recorder.path, line: location.line, column: location.column)
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        if !DeclarationCollector.isInsideBody(node) {
            surface.addFunction(
                chain: chain, name: SyntaxIdentifiers.unescaped(node.name.text),
                signature: signature(
                    node.signature.parameterClause.parameters, generics: node.genericParameterClause,
                    traits: HTTPCallableTraits(node, path: recorder.path)
                )
            )
        }
        return .skipChildren
    }

    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        if !typeNames.isEmpty {
            surface.addInitializer(
                chain: chain,
                signature: signature(
                    node.signature.parameterClause.parameters, generics: node.genericParameterClause,
                    traits: HTTPCallableTraits(node, path: recorder.path), body: node.body
                )
            )
        }
        return .skipChildren
    }

    private func signature(
        _ parameters: FunctionParameterListSyntax, generics: GenericParameterClauseSyntax?, traits: HTTPCallableTraits,
        body: CodeBlockSyntax? = nil
    ) -> HTTPCallableSignature {
        HTTPCallableSignature(
            parameters, traits: traits,
            shadowedTypeNames: genericTypeNames.reduce(into: Set<String>()) { $0.formUnion($1) }
                .union(generics?.parameters.map { SyntaxIdentifiers.unescaped($0.name.text) } ?? []),
            isInExtension: typeIsExtension.last ?? false, body: body
        )
    }
}

// MARK: - 지역 URL 바인딩과 타입 표기

/// 함수 안의 `let url = URL(…)`·`guard let url = URL(…)` 과, 모듈 값에 붙은 타입 표기를 모은다.
///
/// 브리지의 바인딩 수집기는 대문자 호출을 인스턴스로만 기록하고 `guard let` 은 그림자로
/// 처리한다. 요청 URL 은 바로 그 두 모양으로 흔히 만들어지므로 따로 모은다.
final class HTTPLocalCollector: SyntaxVisitor {
    /// `스코프 키#이름` → 초기식. 같은 키에 두 번 묶이면 nil 로 지워 모른다고 한다.
    private(set) var urlBindings: [String: ExprSyntax?] = [:]
    /// 파일 최상위에 선언한 값의 이름 → 선언마다 하나씩, 그 선언이 말하는 타입(표기, 없으면 생성자). 둘 이상이거나
    /// 타입을 말하지 않으면 증명하지 못한다.
    ///
    /// 함수의 매개변수와 지역 변수, 타입의 프로퍼티는 담지 않는다. 그 이름들은 선언한 스코프 안에서만 보이므로
    /// 쓰는 자리에서 따로 찾는다(`HTTPRouteCallCollector.receiverType`).
    private var globalTypes: [String: Set<HTTPDeclaredReceiver>] = [:]
    /// `스코프 키#이름` → `URLComponents(…)` 초기식과 그 선언. 같은 키에 두 번 묶이면 nil.
    private var componentsBindings: [String: (value: ExprSyntax, node: Syntax)?] = [:]
    /// `타입 사슬.이름` → 멤버 URL 상수의 식(`static let base = URL(string: …)`, 단일 식 계산 프로퍼티).
    private var memberURLs: [String: ExprSyntax?] = [:]

    init() { super.init(viewMode: .sourceAccurate) }

    override func visit(_ node: PatternBindingSyntax) -> SyntaxVisitorContinueKind {
        guard let name = node.pattern.as(IdentifierPatternSyntax.self)?.identifier.text else { return .visitChildren }
        if Self.isFileScope(node) {
            globalTypes[SyntaxIdentifiers.unescaped(name), default: []].insert(HTTPDeclaredReceiver(node))
        }
        if DeclarationCollector.isInsideBody(node) {
            if let value = node.initializer?.value {
                bindURL(name, value, at: node)
                bindComponents(name, value, at: node)
            }
        } else {
            bindMemberURL(name, node)
        }
        return .visitChildren
    }

    /// `var components = URLComponents(…)` 을 기록한다. 사용 지점이 같은 블록의 대입을 다시 읽는다.
    private func bindComponents(_ name: String, _ value: ExprSyntax, at node: some SyntaxProtocol) {
        guard HTTPSyntax.isComponentsConstruction(value) else { return }
        let key = HTTPSyntax.localKey(SyntaxIdentifiers.unescaped(name), scope: HTTPSyntax.innermostScope(of: node))
        componentsBindings[key] = componentsBindings[key] == nil ? .some((value, Syntax(node))) : .some(nil)
    }

    /// 타입 멤버의 URL 상수. 불변 `let` 의 초기식이거나, 본문이 식 하나뿐인 읽기 전용 계산 프로퍼티다.
    ///
    /// `var` 저장 프로퍼티는 어디서든 바뀔 수 있어 상수가 아니다.
    private func bindMemberURL(_ name: String, _ node: PatternBindingSyntax) {
        let declaration = node.parent?.parent?.as(VariableDeclSyntax.self)
        let value: ExprSyntax?
        if let initializer = node.initializer?.value, declaration?.bindingSpecifier.tokenKind == .keyword(.let) {
            value = initializer
        } else if let getter = node.accessorBlock.flatMap(HTTPSyntax.singleGetterExpression) {
            value = getter
        } else {
            value = nil
        }
        guard let value, HTTPSyntax.isURLConstruction(value) else { return }
        let key = (HTTPSyntax.context(of: node).enclosingTypes + [SyntaxIdentifiers.unescaped(name)]).joined(separator: ".")
        memberURLs[key] = memberURLs[key] == nil ? .some(value) : .some(nil)
    }

    /// 사용 지점 문맥에서 이름이 가리키는 `URLComponents` 초기식과 선언.
    func componentsBinding(named name: String, scopes: [Int]) -> (value: ExprSyntax, node: Syntax)? {
        for scope in scopes.reversed() {
            if let found = componentsBindings[HTTPSyntax.localKey(name, scope: scope)] { return found }
        }
        return nil
    }

    /// `baseURL`·`self.baseURL`·`Self.baseURL`·`API.baseURL` 이 가리키는 멤버 URL 상수의 식.
    func memberURLExpression(_ expression: ExprSyntax, enclosingTypes: [String]) -> ExprSyntax? {
        let types = enclosingTypes.flatMap { $0.split(separator: ".").map(String.init) }
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            let name = SyntaxIdentifiers.unescaped(reference.baseName.text)
            for depth in stride(from: types.count, through: 1, by: -1) {
                if let found = memberURLs[(types.prefix(depth) + [name]).joined(separator: ".")] { return found }
            }
            return nil
        }
        guard let member = expression.as(MemberAccessExprSyntax.self), let base = member.base,
              let owner = HTTPSyntax.dottedName(base) else { return nil }
        let name = SyntaxIdentifiers.unescaped(member.declName.baseName.text)
        if owner == ["self"] || owner == ["Self"] {
            return memberURLs[(types + [name]).joined(separator: ".")] ?? nil
        }
        let suffix = "." + (owner + [name]).joined(separator: ".")
        let matches = memberURLs.filter { ("." + $0.key).hasSuffix(suffix) }
        return matches.count == 1 ? matches.first?.value ?? nil : nil
    }

    override func visit(_ node: OptionalBindingConditionSyntax) -> SyntaxVisitorContinueKind {
        guard let name = node.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
              let value = node.initializer?.value else { return .visitChildren }
        bindURL(name, value, at: node)
        bindComponents(name, value, at: node)
        return .visitChildren
    }

    /// 함수·클로저·접근자 본문과 타입 선언 밖, 파일 최상위의 선언인지.
    ///
    /// 바인딩 문맥은 프로토콜을 타입으로 쌓지 않는다. 프로토콜의 요구사항(`var client: APIClient { get }`)은 모듈 값이
    /// 아니므로 따로 거른다.
    private static func isFileScope(_ node: some SyntaxProtocol) -> Bool {
        guard !DeclarationCollector.isInsideBody(node), HTTPSyntax.context(of: node).enclosingTypes.isEmpty else { return false }
        var current = node.parent
        while let syntax = current {
            if syntax.is(ProtocolDeclSyntax.self) { return false }
            current = syntax.parent
        }
        return true
    }

    /// 이 파일의 최상위에 선언한 모듈 값이 말하는 타입들. 그 이름의 모듈 값이 없으면 비어 있다.
    func globalReceivers(named name: String) -> Set<HTTPDeclaredReceiver> { globalTypes[name, default: []] }

    private func bindURL(_ name: String, _ value: ExprSyntax, at node: some SyntaxProtocol) {
        guard HTTPSyntax.isURLConstruction(value) else { return }
        let key = HTTPSyntax.localKey(SyntaxIdentifiers.unescaped(name), scope: HTTPSyntax.innermostScope(of: node))
        urlBindings[key] = urlBindings[key] == nil ? .some(value) : .some(nil)
    }

    /// 사용 지점 문맥에서 이름이 가리키는 URL 초기식. 안쪽 스코프부터 찾는다.
    func urlExpression(named name: String, scopes: [Int]) -> ExprSyntax? {
        for scope in scopes.reversed() {
            if let found = urlBindings[HTTPSyntax.localKey(name, scope: scope)] { return found }
        }
        return nil
    }
}

// MARK: - 구문 보조

/// 수집기들이 함께 쓰는 구문 판정. 상태가 없다.
enum HTTPSyntax {
    /// 요청 URL 을 만드는 식인지(`URL(string:)`, `…appendingPathComponent(…)`, `x.asURL()`, 그 강제 해제).
    static func isURLConstruction(_ expression: ExprSyntax) -> Bool {
        let value = unwrapped(expression)
        guard let call = value.as(FunctionCallExprSyntax.self) else { return false }
        if isFoundationInitializer(call, type: "URL") {
            return call.arguments.first?.label?.text == "string"
        }
        if let member = call.calledExpression.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "asURL",
           call.arguments.isEmpty, member.base != nil {
            return true
        }
        return appendedComponent(of: call) != nil
    }

    /// `URLComponents(…)` 생성식인지.
    static func isComponentsConstruction(_ expression: ExprSyntax) -> Bool {
        unwrapped(expression).as(FunctionCallExprSyntax.self).map { isFoundationInitializer($0, type: "URLComponents") } ?? false
    }

    /// `Type(`·`Type.init(`·`Foundation.Type(`·`Foundation.Type.init(` 처럼 Foundation 타입을 만드는 호출인지.
    ///
    /// 다른 모듈로 한정한 같은 이름(`Other.URLRequest`)은 Foundation 타입이 아니므로 받지 않는다.
    static func isFoundationInitializer(_ call: FunctionCallExprSyntax, type: String) -> Bool {
        guard var name = dottedName(call.calledExpression) else { return false }
        if name.last == "init" { name.removeLast() }
        return name == [type] || name == ["Foundation", type]
    }

    /// `base.appendingPathComponent(x)`·`base.appending(path:)`·`base.appending(component:)` 의 (base, x).
    static func appendedComponent(of call: FunctionCallExprSyntax) -> (base: ExprSyntax, component: ExprSyntax)? {
        guard let member = call.calledExpression.as(MemberAccessExprSyntax.self), let base = member.base,
              let argument = call.arguments.first else { return nil }
        let name = member.declName.baseName.text
        let label = argument.label?.text
        let isAppend = (name == "appendingPathComponent" && label == nil)
            || (name == "appending" && (label == "path" || label == "component"))
        return isAppend ? (base, argument.expression) : nil
    }

    /// 괄호·강제 해제·옵셔널 체이닝·`try`·`await` 를 벗긴다.
    static func unwrapped(_ expression: ExprSyntax) -> ExprSyntax {
        var value = BindingCollector.unparenthesized(expression)
        while true {
            if let forced = value.as(ForceUnwrapExprSyntax.self) {
                value = BindingCollector.unparenthesized(forced.expression)
            } else if let optional = value.as(OptionalChainingExprSyntax.self) {
                value = BindingCollector.unparenthesized(optional.expression)
            } else if let attempt = value.as(TryExprSyntax.self) {
                value = BindingCollector.unparenthesized(attempt.expression)
            } else if let awaited = value.as(AwaitExprSyntax.self) {
                value = BindingCollector.unparenthesized(awaited.expression)
            } else {
                return value
            }
        }
    }

    /// `unwrapped` 가 벗기는 것에 더해 캐스팅(`as`·`as?`·`as!`)도 벗긴다.
    static func uncast(_ expression: ExprSyntax) -> ExprSyntax {
        var value = unwrapped(expression)
        while let cast = value.as(AsExprSyntax.self) { value = unwrapped(cast.expression) }
        return value
    }

    /// 읽기 전용 계산 프로퍼티의 본문이 식 하나(또는 `return` 하나)뿐이면 그 식.
    static func singleGetterExpression(_ block: AccessorBlockSyntax) -> ExprSyntax? {
        let statements: CodeBlockItemListSyntax
        switch block.accessors {
        case let .getter(items): statements = items
        case let .accessors(list):
            guard list.count == 1, let getter = list.first, getter.accessorSpecifier.tokenKind == .keyword(.get),
                  let body = getter.body else { return nil }
            statements = body.statements
        }
        guard statements.count == 1, let item = statements.first?.item else { return nil }
        if let expression = item.as(ExprSyntax.self) { return expression }
        return item.as(ReturnStmtSyntax.self)?.expression
    }

    /// 외부 레이블 목록. `_` 는 nil 이다.
    static func labels(_ parameters: FunctionParameterListSyntax) -> [String?] {
        parameters.map { $0.firstName.text == "_" ? nil : SyntaxIdentifiers.unescaped($0.firstName.text) }
    }

    /// 호출 인자의 레이블 목록. 레이블이 없으면 nil 이다.
    static func labels(_ arguments: LabeledExprListSyntax) -> [String?] {
        arguments.map { $0.label.map { SyntaxIdentifiers.unescaped($0.text) } }
    }

    static func trailingClosureCount(_ call: FunctionCallExprSyntax) -> Int {
        (call.trailingClosure == nil ? 0 : 1) + call.additionalTrailingClosures.count
    }

    /// 타입 표기의 마지막 구성 요소. 옵셔널·`some`·`any`·속성은 벗긴다.
    static func typeBaseName(_ type: TypeSyntax) -> String? {
        if let identifier = type.as(IdentifierTypeSyntax.self) { return SyntaxIdentifiers.unescaped(identifier.name.text) }
        if let member = type.as(MemberTypeSyntax.self) { return SyntaxIdentifiers.unescaped(member.name.text) }
        if let optional = type.as(OptionalTypeSyntax.self) { return typeBaseName(optional.wrappedType) }
        if let forced = type.as(ImplicitlyUnwrappedOptionalTypeSyntax.self) { return typeBaseName(forced.wrappedType) }
        if let some = type.as(SomeOrAnyTypeSyntax.self) { return typeBaseName(some.constraint) }
        if let attributed = type.as(AttributedTypeSyntax.self) { return typeBaseName(attributed.baseType) }
        return nil
    }

    /// 호출이 부른 이름과 인자의 모양. `APIClient.init()` 은 함수 호출일 수 없어 nil 이다.
    static func constructorCall(_ call: FunctionCallExprSyntax) -> HTTPConstructorCall? {
        guard let name = dottedName(call.calledExpression), name.last != "init" else { return nil }
        return HTTPConstructorCall(callee: name, labels: labels(call.arguments), trailingClosures: trailingClosureCount(call))
    }

    /// 타입 표기를 보존한 구성 요소(`Outer.Inner` → `["Outer", "Inner"]`).
    static func typeComponents(_ type: TypeSyntax) -> [String]? {
        if let identifier = type.as(IdentifierTypeSyntax.self) { return [SyntaxIdentifiers.unescaped(identifier.name.text)] }
        if let member = type.as(MemberTypeSyntax.self), let base = typeComponents(member.baseType) {
            return base + [SyntaxIdentifiers.unescaped(member.name.text)]
        }
        if let optional = type.as(OptionalTypeSyntax.self) { return typeComponents(optional.wrappedType) }
        if let forced = type.as(ImplicitlyUnwrappedOptionalTypeSyntax.self) { return typeComponents(forced.wrappedType) }
        if let some = type.as(SomeOrAnyTypeSyntax.self) { return typeComponents(some.constraint) }
        if let attributed = type.as(AttributedTypeSyntax.self) { return typeComponents(attributed.baseType) }
        return nil
    }

    /// 익스텐션이 확장한 타입의 이름. 출력에 실리므로 원문이 아니라 토큰으로 조립해, 안쪽에 낀 주석이 섞이지 않게 한다.
    ///
    /// 식별자를 점으로 이은 이름(제네릭 인자는 뺀다)이면 `isIdentified` 다. `extension [String]` 같은 표기는 어느
    /// 선언인지 이름으로 말할 수 없으므로 토큰만 붙여 문맥을 구분하는 데 쓴다.
    static func extendedTypeName(_ type: TypeSyntax) -> (text: String, isIdentified: Bool) {
        if let components = nominalComponents(type) { return (components.joined(separator: "."), true) }
        let tokens = type.tokens(viewMode: .sourceAccurate).map { token -> String in
            if case .stringSegment = token.tokenKind { return "" }
            return token.text
        }
        return (tokens.joined(), false)
    }

    /// 점으로 이은 이름의 구성 요소. 고쳐 읽은 소스에서 이름 토큰이 빠졌으면 이름이 아니다.
    private static func nominalComponents(_ type: TypeSyntax) -> [String]? {
        guard let name = extendedTypeToken(type)?.text, !name.isEmpty else { return nil }
        guard let member = type.as(MemberTypeSyntax.self) else { return [SyntaxIdentifiers.unescaped(name)] }
        return nominalComponents(member.baseType).map { $0 + [SyntaxIdentifiers.unescaped(name)] }
    }

    /// 확장한 타입에서 인덱스가 익스텐션의 위치로 적는 이름 토큰.
    static func extendedTypeToken(_ type: TypeSyntax) -> TokenSyntax? {
        type.as(MemberTypeSyntax.self)?.name ?? type.as(IdentifierTypeSyntax.self)?.name
    }

    /// 점으로 이은 타입 식의 구성 요소(`A.B` → `["A", "B"]`). 타입 식이 아니면 nil.
    static func dottedName(_ expression: ExprSyntax) -> [String]? {
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            return [SyntaxIdentifiers.unescaped(reference.baseName.text)]
        }
        if let specialized = expression.as(GenericSpecializationExprSyntax.self) { return dottedName(specialized.expression) }
        guard let member = expression.as(MemberAccessExprSyntax.self), let base = member.base,
              let prefix = dottedName(base) else { return nil }
        return prefix + [SyntaxIdentifiers.unescaped(member.declName.baseName.text)]
    }

    /// 대입의 왼쪽에 적은 대상들. `(_, (send, id)) = …` 처럼 겹친 튜플도 푼다.
    static func assignmentTargets(of expression: ExprSyntax) -> [ExprSyntax] {
        guard let tuple = expression.as(TupleExprSyntax.self) else { return [expression] }
        return tuple.elements.flatMap { assignmentTargets(of: $0.expression) }
    }

    static func isSelfReference(_ expression: ExprSyntax) -> Bool {
        let text = expression.as(DeclReferenceExprSyntax.self)?.baseName.text
        return text == "self" || text == "Self"
    }

    static func localKey(_ name: String, scope: Int?) -> String { "\(scope ?? -1)#\(name)" }

    /// 바인딩 수집기와 같은 규칙의 스코프 노드인지. 두 수집기가 같은 키를 써야 문맥이 맞는다.
    static func isScope(_ node: Syntax) -> Bool {
        node.is(FunctionDeclSyntax.self) || node.is(InitializerDeclSyntax.self) || node.is(ClosureExprSyntax.self)
            || node.is(SubscriptDeclSyntax.self) || node.is(AccessorBlockSyntax.self) || node.is(AccessorDeclSyntax.self)
    }

    /// 노드를 감싼 `#if` 마다 그 노드가 든 가지. 둘 다 파일 안의 시작 위치로 적어, 같은 소스를 다시 읽은 트리의
    /// 것과도 견줄 수 있다.
    static func conditionalBranches(around node: some SyntaxProtocol) -> [Int: Int] {
        var branches: [Int: Int] = [:]
        var current = node.parent
        while let syntax = current {
            if syntax.is(IfConfigClauseSyntax.self), let conditional = syntax.parent?.parent {
                branches[conditional.position.utf8Offset] = syntax.position.utf8Offset
            }
            current = syntax.parent
        }
        return branches
    }

    /// 노드를 감싸는 가장 안쪽 스코프의 키.
    static func innermostScope(of node: some SyntaxProtocol) -> Int? {
        var current = node.parent
        while let syntax = current {
            if isScope(syntax) { return BindingCollector.scopeKey(syntax) }
            current = syntax.parent
        }
        return nil
    }

    /// 노드의 바인딩 문맥. 바인딩 수집기가 걸으며 쌓는 스코프·타입 스택을 부모 사슬로 복원한다.
    static func context(of node: some SyntaxProtocol) -> BindingCollector.Context {
        var scopes: [Int] = []
        var types: [String] = []
        var current = node.parent
        while let syntax = current {
            if isScope(syntax) { scopes.append(BindingCollector.scopeKey(syntax)) }
            if let name = typeName(of: syntax) { types.append(name) }
            current = syntax.parent
        }
        return BindingCollector.Context(scopes: scopes.reversed(), enclosingTypes: types.reversed())
    }

    /// 바인딩 수집기가 타입 문맥으로 쌓는 선언의 이름. 프로토콜은 쌓지 않는다.
    ///
    /// 바인딩의 키라 익스텐션은 원문 그대로다. 출력과 선언 표면에는 `extendedTypeName` 을 쓴다.
    static func typeName(of syntax: Syntax) -> String? {
        let raw: String? = if let node = syntax.as(ClassDeclSyntax.self) { node.name.text }
            else if let node = syntax.as(StructDeclSyntax.self) { node.name.text }
            else if let node = syntax.as(EnumDeclSyntax.self) { node.name.text }
            else if let node = syntax.as(ActorDeclSyntax.self) { node.name.text }
            else if let node = syntax.as(ExtensionDeclSyntax.self) { node.extendedType.trimmedDescription }
            else { nil }
        return raw.map(SyntaxIdentifiers.unescaped)
    }

    /// 노드를 감싸는 타입들의 선언 표면 쪽 이름. 바깥부터다.
    static func surfaceTypes(of node: some SyntaxProtocol) -> [String] {
        var types: [String] = []
        var current = node.parent
        while let syntax = current {
            if let name = syntax.as(ExtensionDeclSyntax.self).map({ extendedTypeName($0.extendedType).text }) ?? typeName(of: syntax) {
                types.append(name)
            }
            current = syntax.parent
        }
        return types.reversed()
    }

    /// 노드를 감싸는 함수·이니셜라이저·클로저의 매개변수 이름 → 타입 표기.
    static func enclosingParameters(of node: some SyntaxProtocol) -> [String: TypeSyntax?] {
        var result: [String: TypeSyntax?] = [:]
        var current = node.parent
        while let syntax = current, typeName(of: syntax) == nil {
            var parameters: [(String, TypeSyntax?)] = []
            if let function = syntax.as(FunctionDeclSyntax.self) {
                parameters = function.signature.parameterClause.parameters.map { (($0.secondName ?? $0.firstName).text, $0.type) }
            } else if let initializer = syntax.as(InitializerDeclSyntax.self) {
                parameters = initializer.signature.parameterClause.parameters.map { (($0.secondName ?? $0.firstName).text, $0.type) }
            } else if let closure = syntax.as(ClosureExprSyntax.self) {
                parameters = closureParameterNames(closure).map { ($0, nil) }
            }
            for (name, type) in parameters where result[SyntaxIdentifiers.unescaped(name)] == nil {
                result[SyntaxIdentifiers.unescaped(name)] = .some(type)
            }
            current = syntax.parent
        }
        return result
    }

    private static func closureParameterNames(_ closure: ClosureExprSyntax) -> [String] {
        switch closure.signature?.parameterClause {
        case let .simpleInput(shorthand)?: shorthand.map(\.name.text)
        case let .parameterClause(clause)?: clause.parameters.map { ($0.secondName ?? $0.firstName).text }
        case nil: []
        }
    }

    /// 식의 뿌리 식별자. 멤버 접근·호출·해제를 벗기고, 문자열이면 첫 보간, 연결이면 왼쪽을 본다.
    static func rootIdentifier(_ expression: ExprSyntax) -> String? {
        let value = unwrapped(expression)
        if let reference = value.as(DeclReferenceExprSyntax.self) { return SyntaxIdentifiers.unescaped(reference.baseName.text) }
        if let member = value.as(MemberAccessExprSyntax.self) { return member.base.flatMap(rootIdentifier) }
        if let call = value.as(FunctionCallExprSyntax.self) { return rootIdentifier(call.calledExpression) }
        if let infix = value.as(InfixOperatorExprSyntax.self) { return rootIdentifier(infix.leftOperand) }
        if let literal = value.as(StringLiteralExprSyntax.self),
           let segment = literal.segments.first?.as(ExpressionSegmentSyntax.self),
           let inner = segment.expressions.first?.expression {
            return rootIdentifier(inner)
        }
        return nil
    }

    /// dynamic 원문. 문자열 조각을 하나의 흐름으로 가리고, 공백을 한 칸으로 접은 뒤 길이 상한으로 자른다.
    static func sanitizedText(_ expression: some SyntaxProtocol) -> String? {
        var pieces: [HTTPSourceTextSanitizer.Piece] = []
        for token in expression.tokens(viewMode: .sourceAccurate) {
            if !pieces.isEmpty, !token.leadingTrivia.isEmpty { pieces.append(.code(" ")) }
            if case let .stringSegment(raw) = token.tokenKind {
                pieces.append(.literal(raw))
            } else {
                pieces.append(.code(token.text))
            }
            if !token.trailingTrivia.isEmpty { pieces.append(.code(" ")) }
        }
        let text = HTTPSourceTextSanitizer.sanitize(pieces)
        // 소비자는 제어 문자가 든 원문을 입력 오류로 거부한다. 공백류는 한 칸으로 접는다.
        let collapsed = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
            .filter { character in !character.unicodeScalars.contains { $0.value < 0x20 || (0x7F...0x9F).contains($0.value) } }
        var bounded = ""
        for character in collapsed {
            guard bounded.utf16.count + character.utf16.count <= HTTPRouteTemplate.maxLength else { break }
            bounded.append(character)
        }
        return bounded.isEmpty ? nil : bounded
    }
}
