import CartographCore
import SwiftSyntax

/// URL 식을 펼친 조각 하나와, 값이면 그 원문 식. 매개변수 통과 판정에 식이 필요하다.
struct HTTPScannedPart {
    let part: HTTPURLPart
    let expression: ExprSyntax?
    /// 소스에 없는데 결합 규칙이 끼워 넣은 조각(`appendingPathComponent` 의 `/`)인지.
    var isSynthetic = false

    static func literal(_ text: String) -> HTTPScannedPart { .init(part: .literal(text), expression: nil) }
    static func value(_ expression: ExprSyntax) -> HTTPScannedPart { .init(part: .value, expression: expression) }
    static func pathValue(_ expression: ExprSyntax?) -> HTTPScannedPart { .init(part: .pathValue, expression: expression) }
    static let queryTail = HTTPScannedPart(part: .queryTail, expression: nil)
    static let joiningSlash = HTTPScannedPart(part: .literal("/"), expression: nil, isSynthetic: true)

    /// 경로를 읽었다고 할 근거가 되는 소스 리터럴인지. 결합 규칙이 끼워 넣은 `/` 는 근거가 아니다.
    var isMeaningfulLiteral: Bool {
        guard case .literal = part else { return false }
        return !isSynthetic
    }
}

/// 호출 대상의 모양. `f(`, `a.b.f(`, `.f(` 를 가른다.
private enum HTTPCallee {
    case plain(String)
    case member(base: ExprSyntax, name: String)
    case implicit(String)

    init?(_ expression: ExprSyntax) {
        var value = expression
        if let specialized = value.as(GenericSpecializationExprSyntax.self) { value = specialized.expression }
        if let reference = value.as(DeclReferenceExprSyntax.self) {
            self = .plain(SyntaxIdentifiers.unescaped(reference.baseName.text))
        } else if let member = value.as(MemberAccessExprSyntax.self) {
            let name = SyntaxIdentifiers.unescaped(member.declName.baseName.text)
            self = member.base.map { .member(base: $0, name: name) } ?? .implicit(name)
        } else {
            return nil
        }
    }

    var name: String {
        switch self {
        case let .plain(name), let .member(_, name), let .implicit(name): name
        }
    }
}

/// 래퍼 선언과 호출의 대조 결과.
private enum HTTPWrapperMatch {
    case match
    /// 구성된 경로 매개변수가 기본값이라 호출에서 생략됐다. 명시 경로 래퍼보다 뒤에서 고른다.
    case defaultPath
    /// 함수의 이름과 레이블은 맞지만 구성된 경로 인자가 호출에 없다. 다른 오버로드를 가리키는 선언일 수 있어 맨 뒤에 고른다.
    case missingPath
    /// 이름·레이블은 맞지만 수신자 타입을 증명하지 못했다. 사실로 내지 않고 센다.
    case unproven
    /// 소유 타입의 생성자인 것은 맞지만 구성된 경로 인자가 없다. 사실로 내지 못하므로 센다.
    case unmatchedOwner
    case none
}

/// 경로가 함수 매개변수를 그대로 흘려보내는지. 선언된 생성자 래퍼 타입의 매개변수면 이미 덮인 경로다.
enum HTTPPassThrough {
    case none
    case covered
    case undeclared
}

/// 만든 `URLRequest` 가 놓인 자리. 동사와 URL 이 그 뒤에 바뀔 수 있는지를 정한다.
private enum HTTPRequestPlacement {
    /// 변수에 묶였다. 저장 속성도 든다.
    case bound(HTTPBoundRequest)
    /// 함수의 인자로 바로 넘겼거나 버렸다. 생성할 때의 값 그대로다.
    case unchanged
    /// 반환한다. 호출자가 바꿀 수 있다.
    case returned
    /// 배열에 담거나 메서드를 이어 불렀다. 무엇이 되는지 모른다.
    case other
}

/// `x.load(URLRequest(…))` 의 수신자.
private enum HTTPLoadReceiver {
    /// 웹 뷰다. 페이지 탐색은 API 경로 호출이 아니다.
    case webView
    /// 웹 뷰가 아닌 타입임을 증명했다. 프로젝트의 HTTP 호출이다.
    case client
    case unknown
}

/// route-call 을 실제로 뽑아내는 방문자.
final class HTTPRouteCallCollector: SyntaxVisitor {
    var calls: [ScannedRouteCall] = []
    var counts = RouteCallScanCounts()
    private(set) var callsByWrapper: [Int: Int] = [:]
    /// 라우터 타입 멤버(`path`·`method`·`baseURL`)의 분기 표. 문서 단위로 합쳐 case 별 사실이 된다.
    var routerTables: [HTTPTargetMemberTable] = []
    /// Alamofire 라우터 `asURLRequest()` 에서 읽은 요청 조립 방식.
    var routerRecipes: [HTTPRouterRecipe] = []
    /// 프로젝트 프로토콜을 훑어 준수 이름을 계산한 횟수. 함수마다 계산하면 스캔이 파일 수의 제곱으로 늘어
    /// 테스트가 어댑터 후보에서만 계산하는지 센다.
    var conformanceQueries = 0
    /// 호출의 레이블을 래퍼의 시그니처 후보와 대조한 횟수. 후보를 모으려면 프로젝트의 모든 타입 이름을 훑으므로, 래퍼와
    /// 무관한 호출마다 하면 스캔이 호출 수와 타입 수의 곱으로 는다. 테스트가 이름이 다른 호출에서 0 인지 센다.
    private(set) var signatureQueries = 0
    private(set) var functionNames = HTTPFunctionNameScope()
    /// 타입 이름 → 웹 뷰인지. `load` 마다 상속을 다시 따라가면 스캔이 호출 수와 타입 수의 곱으로 는다.
    private var knownWebViews: [String: Bool] = [:]
    /// 웹 뷰인지 상속을 따라가 본 타입의 수. 테스트가 같은 타입을 한 번만 보는지 센다.
    private(set) var webViewQueries = 0
    /// 익스텐션 → 이름 → 그 이름이 확장한 타입의 제네릭 매개변수일 수 있는지. 같은 타입의 익스텐션도 감싼 `#if`
    /// 가지에 따라 답이 달라 익스텐션마다 적는다.
    private var extendedGenericParameters: [SyntaxIdentifier: [String: Bool]] = [:]

    let wrappers: [HTTPWrapperDeclaration]
    let surface: HTTPDeclarationSurface
    let converter: SourceLocationConverter
    let bindings: BindingCollector
    let locals: HTTPLocalCollector
    let path: String
    /// 표면이 이 파일의 선언에 적어 둔 경로. 다른 표기로 다시 훑을 때는 `path` 와 다르다.
    let surfacePath: String
    let isTestSource: Bool
    /// 선언된 생성자 래퍼의 타입 이름. 이 타입의 매개변수에서 온 경로는 래퍼 호출이 이미 사실로 냈다.
    let constructorOwners: Set<String>

    /// 감싸는 선언의 스택. 사실을 어느 USR 에 귀속시킬지 정한다.
    private var declarations: [EnclosingDeclaration] = []
    /// 감싸는 타입 이름의 스택. `symbol.qualifiedName` 과 소유 타입 대조에 쓴다.
    private var typeNames: [String] = []
    /// 이름으로 가리킬 수 없는 타입(`extension [String]`)을 확장한 깊이. 그 안의 자리는 파일과 줄만 적는다.
    private var unidentifiedTypeDepth = 0

    init(
        wrappers: [HTTPWrapperDeclaration], converter: SourceLocationConverter, bindings: BindingCollector,
        locals: HTTPLocalCollector, surface: HTTPDeclarationSurface, path: String, surfacePath: String,
        isTestSource: Bool
    ) {
        self.wrappers = wrappers
        self.surface = surface
        self.converter = converter
        self.bindings = bindings
        self.locals = locals
        self.path = path
        self.surfacePath = surfacePath
        self.isTestSource = isTestSource
        constructorOwners = Set(wrappers.filter { $0.kind == .constructor }.compactMap(\.ownerComponents.last))
        super.init(viewMode: .sourceAccurate)
    }

    /// 지금 타입 문맥의 구성 요소. 익스텐션 이름 `A.B` 는 두 요소로 펼친다.
    var chain: [String] { typeNames.flatMap { $0.split(separator: ".").map(String.init) } }

    // MARK: 선언 문맥

    private func pushType(_ token: TokenSyntax, node: some SyntaxProtocol) -> SyntaxVisitorContinueKind {
        pushType(SyntaxIdentifiers.unescaped(token.text), token: token, node: node)
    }

    private func pushType(_ name: String, token: TokenSyntax?, node: some SyntaxProtocol) -> SyntaxVisitorContinueKind {
        pushDeclaration(name: name, indexName: name, token: token, node: node)
        typeNames.append(name)
        return .visitChildren
    }

    private func popType() {
        typeNames.removeLast()
        declarations.removeLast()
    }

    /// - Parameter token: 인덱스가 정의 위치로 적는 이름 토큰. 속성·수식어 때문에 선언의 첫 줄과 다를 수 있다.
    private func pushDeclaration(name: String, indexName: String, token: TokenSyntax?, node: some SyntaxProtocol) {
        let start = node.startLocation(converter: converter)
        let end = node.endLocation(converter: converter)
        declarations.append(EnclosingDeclaration(
            name: name, indexName: indexName, qualifiedName: (typeNames + [name]).joined(separator: "."),
            line: start.line,
            start: CartographCore.SourceLocation(path: path, line: start.line, column: start.column),
            end: CartographCore.SourceLocation(path: path, line: end.line, column: end.column),
            nameLocation: token.map { location(of: $0) }
        ))
    }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind { pushType(node.name, node: node) }
    override func visitPost(_: ClassDeclSyntax) { popType() }
    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind { pushType(node.name, node: node) }
    override func visitPost(_: StructDeclSyntax) { popType() }
    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind { pushType(node.name, node: node) }
    override func visitPost(_: EnumDeclSyntax) { popType() }
    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind { pushType(node.name, node: node) }
    override func visitPost(_: ActorDeclSyntax) { popType() }
    override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind {
        let name = HTTPSyntax.extendedTypeName(node.extendedType)
        if !name.isIdentified { unidentifiedTypeDepth += 1 }
        return pushType(name.text, token: HTTPSyntax.extendedTypeToken(node.extendedType), node: node)
    }
    override func visitPost(_ node: ExtensionDeclSyntax) {
        if !HTTPSyntax.extendedTypeName(node.extendedType).isIdentified { unidentifiedTypeDepth -= 1 }
        popType()
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        let base = SyntaxIdentifiers.unescaped(node.name.text)
        recordRouterRequestBuilder(node, name: base)
        recordURLRewritingAdapter(node, name: base)
        pushDeclaration(name: base, indexName: RuntimeSyntaxNames.indexName(base, parameters: node.signature.parameterClause.parameters),
                        token: node.name, node: node)
        return .visitChildren
    }
    override func visitPost(_: FunctionDeclSyntax) { declarations.removeLast() }

    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        pushDeclaration(name: "init", indexName: RuntimeSyntaxNames.indexName("init", parameters: node.signature.parameterClause.parameters),
                        token: node.initKeyword, node: node)
        return .visitChildren
    }
    override func visitPost(_: InitializerDeclSyntax) { declarations.removeLast() }

    /// 계산 프로퍼티나 `lazy var` 초기식 안의 호출은 그 프로퍼티에 귀속시킨다. 지역 변수는 정점이 없다.
    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        guard let token = Self.memberVariableName(node) else { return .visitChildren }
        let name = SyntaxIdentifiers.unescaped(token.text)
        recordRouterMember(node, name: name)
        pushDeclaration(name: name, indexName: name, token: token, node: node)
        return .visitChildren
    }
    override func visitPost(_ node: VariableDeclSyntax) {
        if Self.memberVariableName(node) != nil { declarations.removeLast() }
    }

    private static func memberVariableName(_ node: VariableDeclSyntax) -> TokenSyntax? {
        guard let name = node.bindings.first?.pattern.as(IdentifierPatternSyntax.self)?.identifier,
              !DeclarationCollector.isInsideBody(node) else { return nil }
        return name
    }

    // MARK: 호출

    override func visit(_ node: ImportDeclSyntax) -> SyntaxVisitorContinueKind {
        recordImport(node)
        return .skipChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        if let choice = matchWrapper(node) {
            emitWrapperCall(node, choice: choice)
        } else if HTTPSyntax.isFoundationInitializer(node, type: "URLRequest"),
                  let url = node.arguments.first(where: { $0.label?.text == "url" }) {
            let receiver = loadReceiver(of: node)
            guard receiver != .webView else { return .visitChildren }
            // Alamofire 의 `URLRequest(url:method:headers:)` 는 `URLConvertible`(문자열 포함)을 받는다.
            let acceptsString = node.arguments.contains { $0.label?.text == "method" }
            emitDirectRequest(node, urlExpression: url.expression, method: requestMethod(of: node), countsOpaque: true,
                              acceptsString: acceptsString, isProvenRequest: receiver != .unknown)
        } else if let url = sessionURLArgument(of: node) {
            emitDirectRequest(node, urlExpression: url, method: "GET", countsOpaque: true)
        } else if let request = alamofireRequest(node) {
            emitAlamofireRequest(node, request)
        }
        countURLRewritingEndpoint(node)
        return .visitChildren
    }

    // MARK: 선언된 래퍼

    /// 호출이 어느 래퍼 선언과 맞는지. 이름·레이블만 맞고 수신자를 증명하지 못한 호출은 센다.
    private func matchWrapper(_ node: FunctionCallExprSyntax) -> HTTPWrapperChoice? {
        guard !wrappers.isEmpty, let callee = HTTPCallee(node.calledExpression) else { return nil }
        let labels = HTTPSyntax.labels(node.arguments)
        var isUnproven = false
        var isUnmatchedOwner = false
        var explicit: [HTTPWrapperCandidate] = []
        var omitted: [HTTPWrapperCandidate] = []
        var missing: HTTPWrapperCandidate?
        for (index, declaration) in wrappers.enumerated() {
            let match = declaration.kind == .constructor
                ? constructorMatch(declaration, callee: callee, node: node)
                : functionMatch(declaration, callee: callee, node: node)
            switch match {
            case .match: explicit.append(HTTPWrapperCandidate(index: index, declaration: declaration, labels: labels))
            case .defaultPath: omitted.append(HTTPWrapperCandidate(index: index, declaration: declaration, labels: labels))
            case .missingPath:
                missing = missing ?? HTTPWrapperCandidate(index: index, declaration: declaration, labels: labels)
            case .unproven: isUnproven = true
            case .unmatchedOwner: isUnmatchedOwner = true
            case .none: continue
            }
        }
        if let choice = chooseWrapper(explicit, node: node) { return choice }
        if let candidate = Self.mostSpecific(omitted) ?? missing { return HTTPWrapperChoice(candidate) }
        if isUnproven { counts.unprovenReceiverSites.append(site(of: node)) }
        // 래퍼 본문 안의 위임(`self.init(…)`)은 호출 지점이 아니다.
        if isUnmatchedOwner, !isInsideDeclaredWrapper(node) {
            let names = labels.enumerated().map { $0.element ?? "argument \($0.offset)" }
            counts.unmatchedConstructorSites.append(site(of: node, names: names))
        }
        return nil
    }

    /// `Owner(`·`Owner.init(`·`Module.Owner(` 과, 소유 타입 안의 `Self(`·`self.init(`·`.init(`.
    ///
    /// 암시적 `.init(` 은 문맥 타입이 무엇인지 구문만으로는 모른다. 소유 타입 안에서 경로 레이블을
    /// 단 호출일 때만 받는다 — `.init(name:value:)` 같은 다른 타입의 생성을 래퍼로 읽지 않기 위해서다.
    private func constructorMatch(_ declaration: HTTPWrapperDeclaration, callee: HTTPCallee, node: FunctionCallExprSyntax) -> HTTPWrapperMatch {
        guard declaration.name == "init" else { return .none }
        let isOwner: Bool
        switch callee {
        case let .plain(name):
            isOwner = name == "Self" ? declaration.ownerMatches(chain) : declaration.ownerMatches([name])
        case let .member(base, name):
            if HTTPSyntax.isSelfReference(base) {
                isOwner = name == "init" && declaration.ownerMatches(chain)
            } else if let dotted = HTTPSyntax.dottedName(base) {
                isOwner = declaration.ownerMatches(name == "init" ? dotted : dotted + [name])
            } else {
                isOwner = false
            }
        case let .implicit(name):
            let label = declaration.pathArg.label
            isOwner = name == "init" && declaration.ownerMatches(chain)
                && label != nil && node.arguments.contains {
                    $0.label.map { SyntaxIdentifiers.unescaped($0.text) } == label
                }
        }
        guard isOwner else { return .none }
        let labels = HTTPSyntax.labels(node.arguments)
        if HTTPWrapperBinding.argumentIndex(for: declaration.pathArg, labels: labels) != nil {
            return acceptsLabels(labels, of: declaration, isReceiverKnown: true)
                ? .match : unmatched(declaration, callee: callee, node: node)
        }
        return surface.acceptsOmittedPath(of: declaration, labels: labels)
            ? .defaultPath : unmatched(declaration, callee: callee, node: node)
    }

    /// 소유 타입은 맞고 경로 인자가 맞지 않는 생성자 호출. 문맥 타입을 모르는 암시적 `.init(` 은 세지 않는다.
    private func unmatched(
        _ declaration: HTTPWrapperDeclaration, callee: HTTPCallee, node: FunctionCallExprSyntax
    ) -> HTTPWrapperMatch {
        if case .implicit = callee { return .none }
        return surface.cannotConstruct(
            declaration, labels: HTTPSyntax.labels(node.arguments), trailingClosures: HTTPSyntax.trailingClosureCount(node)
        ) ? .none : .unmatchedOwner
    }

    /// `name(` 은 매개변수나 지역 선언이 가리지 않은 소유 타입 안(또는 모듈 함수), `self.name(`·`Owner.name(` 은 증명된 소유자,
    /// 그 밖의 수신자는 타입 표기나 생성자 바인딩으로 타입을 증명했을 때만 맞는다.
    private func functionMatch(_ declaration: HTTPWrapperDeclaration, callee: HTTPCallee, node: FunctionCallExprSyntax) -> HTTPWrapperMatch {
        let receiver = functionReceiverMatch(declaration, callee: callee, node: node)
        guard receiver != .none else { return .none }
        let labels = HTTPSyntax.labels(node.arguments)
        guard acceptsLabels(labels, of: declaration, isReceiverKnown: receiver == .match) else { return .none }
        if receiver == .unproven { return isLikelyWrapperCall(node, declaration) ? .unproven : .none }
        return HTTPWrapperBinding.argumentIndex(for: declaration.pathArg, labels: labels) == nil ? .missingPath : .match
    }

    private func acceptsLabels(_ labels: [String?], of declaration: HTTPWrapperDeclaration, isReceiverKnown: Bool) -> Bool {
        signatureQueries += 1
        return surface.acceptsLabels(labels, of: declaration, isReceiverKnown: isReceiverKnown)
    }

    /// 이름과 수신자만 본 결과. 수신자의 타입을 모르면 `.unproven` 이다.
    private func functionReceiverMatch(
        _ declaration: HTTPWrapperDeclaration, callee: HTTPCallee, node: FunctionCallExprSyntax
    ) -> HTTPWrapperMatch {
        guard callee.name == declaration.name else { return .none }
        switch callee {
        case .plain:
            let isModuleFunction = surface.chains(matching: declaration).isEmpty
            let isOwned = isModuleFunction ? !declaresMethod(named: declaration.name) : declaration.ownerMatches(chain)
            guard isOwned else { return .none }
            return functionNames.hides(declaration.name, at: node) { namesOwner($0, of: declaration) == true } ? .none : .match
        case let .member(base, _):
            if let isOwner = HTTPSyntax.dottedName(base).flatMap({ namesOwner($0, of: declaration) }) { return isOwner ? .match : .none }
            return receiverType(of: base).map({ declaration.ownerMatches([$0]) }) == true ? .match : .unproven
        case .implicit:
            return .none
        }
    }

    /// `self`·`Self`·타입 이름으로 적은 수신자가 래퍼의 소유 타입인지. 값의 이름이면 nil 이다.
    private func namesOwner(_ receiver: [String], of declaration: HTTPWrapperDeclaration) -> Bool? {
        if receiver == ["self"] || receiver == ["Self"] { return declaration.ownerMatches(chain) }
        return receiver.first?.first?.isUppercase == true ? declaration.ownerMatches(receiver) : nil
    }

    /// 수신자를 증명하지 못한 호출을 세어도 되는지. 시그니처를 알면 레이블 일치가, 모르면 경로
    /// 레이블이 근거다. 근거 없이 세면 `subject.send(value)` 같은 동명 호출이 경보를 만든다.
    private func isLikelyWrapperCall(_ node: FunctionCallExprSyntax, _ declaration: HTTPWrapperDeclaration) -> Bool {
        if surface.hasSignatures(of: declaration) { return true }
        guard let label = declaration.pathArg.label else { return false }
        return node.arguments.contains { $0.label?.text == label }
    }

    /// 지금 타입이 같은 이름의 메서드를 선언했는지. 그렇다면 한정 없는 호출은 모듈 함수가 아니다.
    private func declaresMethod(named name: String) -> Bool {
        !chain.isEmpty && surface.functions[chain.joined(separator: ".") + "\0" + name] != nil
    }

    /// 수신자 식(`client`·`self.client`)의 타입 이름. 그 자리에서 보이는 선언이 증명할 때만 안다.
    ///
    /// Swift 의 이름 조회 순서를 따른다: 가장 가까운 지역 선언(지역 변수·매개변수·클로저 인자·조건 바인딩),
    /// 감싸는 타입의 프로퍼티(안쪽 타입부터), 모듈 값. 앞 단계가 이름을 묶었으면 그 타입을 모르더라도 뒤 단계로
    /// 넘어가지 않는다. `self.client` 는 프로퍼티만 가리키므로 모듈 값으로 읽지 않는다.
    /// 파일의 다른 함수가 같은 이름에 붙인 타입 표기를 빌려 오면, `client: APIClient` 가 한 번 나온 파일의
    /// `let client = LocalBus()` 나 `{ client in client.send(…) }` 가 모두 래퍼 호출이 된다.
    func receiverType(of base: ExprSyntax) -> String? {
        let name: String
        var isBareName = false
        if let reference = base.as(DeclReferenceExprSyntax.self) {
            name = SyntaxIdentifiers.unescaped(reference.baseName.text)
            switch functionNames.localType(of: name, at: reference) {
            case let .local(type, call):
                // `let client = Factory.APIClient()` 의 이름도 소스에 선언된 함수면 타입이 아니다.
                if let call, surface.callsFunction(call, from: chain, path: surfacePath) { return nil }
                return type?.last
            case .member: break
            case .notLocal: isBareName = true
            }
        } else if let member = base.as(MemberAccessExprSyntax.self), let owner = member.base, HTTPSyntax.isSelfReference(owner) {
            name = SyntaxIdentifiers.unescaped(member.declName.baseName.text)
        } else {
            return nil
        }
        // 프로퍼티가 다른 파일(주 선언)에 있고 호출은 익스텐션에 있는 흔한 모양도 표면이 안다. 이 파일의 모듈 값을
        // 먼저 보면 `let client = APIClient()` 가 다른 파일에 `client: LocalBus` 를 둔 타입의 호출까지 증명한다.
        let member = surface.memberReceiver(
            named: name, in: HTTPSyntax.surfaceTypes(of: base), ofSelf: !isBareName, from: surfacePath
        )
        if case let .declared(type) = member { return type }
        return isBareName ? surface.typeName(of: locals.globalReceivers(named: name), declaredIn: [], path: surfacePath) : nil
    }

    /// 선언된 래퍼 호출 하나를 사실로 낸다.
    private func emitWrapperCall(_ node: FunctionCallExprSyntax, choice: HTTPWrapperChoice) {
        // 래퍼 자신의 본문(편의 이니셜라이저의 위임 등)은 호출 지점이 아니다.
        guard !isInsideDeclaredWrapper(node) else { return }
        let declaration = choice.declaration
        let context = HTTPSyntax.context(of: node)
        let arguments = node.arguments.map { (label: $0.label.map { SyntaxIdentifiers.unescaped($0.text) }, expression: $0.expression) }
        let method = HTTPWrapperBinding.method(for: declaration, arguments: arguments.map {
            HTTPWrapperCallArgument(label: $0.label, value: argumentValue($0.expression, context: context))
        })
        guard let pathIndex = HTTPWrapperBinding.argumentIndex(for: declaration.pathArg, labels: arguments.map(\.label)) else {
            if !declaration.pathSuffix.isEmpty { counts.wrapperSuffixUnresolvedSites.append(site(of: node)) }
            emit(.init(template: nil, pathAnchor: declaration.pathAnchor), method: method, source: nil,
                 service: declaration.service, node: node)
            callsByWrapper[choice.index, default: 0] += 1
            return
        }
        let paths = wrapperPaths(arguments[pathIndex].expression, node: node) { [self] expression in
            implicitEnumPathParts(
                expression, declaration: declaration, labels: arguments.map(\.label), call: node
            ) ?? parts(of: expression, context: context)
        }
        guard !paths.isEmpty else { return }
        emitWrapperPaths(paths, method: method, choice: choice, node: node, arguments: arguments, context: context)
        callsByWrapper[choice.index, default: 0] += 1
    }

    /// 읽은 경로마다 suffix 를 붙여 사실로 낸다. 후보가 여럿이어도 빈틈은 호출당 한 번만 센다.
    private func emitWrapperPaths(
        _ paths: [HTTPWrapperPath], method: String?, choice: HTTPWrapperChoice, node: FunctionCallExprSyntax,
        arguments: HTTPWrapperArguments, context: BindingCollector.Context
    ) {
        let declaration = choice.declaration
        let suffix = readWrapperSuffix(
            choice, arguments: arguments, trailingClosures: HTTPSyntax.trailingClosureCount(node), context: context
        )
        let unproven = HTTPRouteResolution(template: nil, pathAnchor: declaration.pathAnchor)
        let resolved = paths.map { path in
            let base = HTTPRouteURLResolver.resolve(path.parts.map(\.part), join: .wrapper(declaration.pathAnchor)) ?? unproven
            return (base: base, composed: HTTPWrapperSuffixComposer.append(suffix.expansion, to: base), source: path.source)
        }
        if !suffix.undeclared.isEmpty {
            counts.undeclaredSuffixSites.append(site(of: node, names: suffix.undeclared))
        } else if suffix.expansion == .dynamic
            || (!declaration.pathSuffix.isEmpty && resolved.contains(where: \.composed.isDynamic)) {
            counts.wrapperSuffixUnresolvedSites.append(site(of: node, names: suffix.unresolved))
        }
        let gaps = wrapperPathGaps(declaration, node: node, arguments: arguments)
        if resolved.contains(where: { !$0.composed.isDynamic }) { countPathGaps(gaps, node: node) }
        var emitted: Set<RouteCallFact> = []
        for path in resolved {
            let resolution = if !gaps.blocksPath {
                path.composed
            } else if gaps.keepsPrefix {
                HTTPWrapperSuffixComposer.withholding(path.base)
            } else {
                unproven
            }
            let fact = fact(resolution, method: method, source: path.source, service: declaration.service, node: node)
            guard emitted.insert(fact).inserted else { continue }
            calls.append(ScannedRouteCall(fact: fact, declaration: declarations.last))
        }
    }

    private func implicitEnumPathParts(
        _ expression: ExprSyntax, declaration: HTTPWrapperDeclaration, labels: [String?], call: FunctionCallExprSyntax
    ) -> [HTTPScannedPart]? {
        let value = BindingCollector.unparenthesized(expression)
        guard let member = value.as(MemberAccessExprSyntax.self), member.base == nil else { return nil }
        guard HTTPSyntax.trailingClosureCount(call) == 0 else { return [.value(value)] }
        let types = surface.pathTypes(
            of: declaration, labels: labels, callee: constructedTypeNames(call), from: chain, path: surfacePath
        )
        guard let type = types.first else { return [.value(value)] }
        guard let raw = surface.rawValue(ofCase: SyntaxIdentifiers.unescaped(member.declName.baseName.text), inTypeNamed: type),
              !isLexicalTypeShadow(named: type.first ?? "", at: value) else { return [.value(value)] }
        return [.literal(raw)]
    }

    /// 생성자 호출이 만드는 타입을 적은 이름들. `Self(`·`self.init(` 은 감싸는 타입이라 `Self` 다. 호출한 자리에서
    /// 그 이름이 무엇을 가리키는지 증명하지 못하면 nil 이다.
    ///
    /// 함수 안의 `typealias Endpoint = Other.Endpoint` 나 `struct Endpoint`, `let Endpoint = Other.Endpoint.self`,
    /// 매개변수 `Endpoint: Other.Endpoint.Type` 은 선언 표면에 없다. 첫 이름이 그런 지역 선언에 가렸으면 모듈의
    /// `Endpoint` 로 읽지 않는다. `.init(…)` 은 문맥이 타입을 정한다. 감싸는 타입 안에 적었어도 결과 타입이
    /// `Other.Endpoint` 인 함수가 돌려주면 그 타입을 만든다.
    func constructedTypeNames(_ call: FunctionCallExprSyntax) -> [String]? {
        let names: [String]?
        // 이름을 타입 표기로 적은 자리. 식에 적었으면 nil 이다.
        var annotation: TypeSyntax?
        switch HTTPCallee(call.calledExpression) {
        case let .plain(name): names = [name]
        case let .member(base, name):
            if HTTPSyntax.isSelfReference(base) {
                names = name == "init" ? ["Self"] : nil
            } else {
                names = HTTPSyntax.dottedName(base).map { name == "init" ? $0 : $0 + [name] }
            }
        case .implicit:
            annotation = Self.contextualType(of: call)
            names = annotation.flatMap(HTTPSyntax.typeComponents)
        case nil: names = nil
        }
        guard let names, let root = names.first else { return nil }
        guard !["self", "Self"].contains(root) else { return names }
        // 타입 표기의 이름은 타입만 찾는다. 본문의 `func Other() {}` 나 지역 값은 결과 타입 `Other.Endpoint` 를 가리지
        // 않으므로 표기를 적은 자리에서 별칭·지역 타입·제네릭 매개변수만 본다.
        if let annotation { return isLexicalTypeShadow(named: root, at: annotation) ? nil : names }
        // 값이 가렸는지는 호출한 자리에서 보이는 선언으로 가린다. 끝난 블록(`do { let Endpoint = … }`)이나 호출보다
        // 뒤에 선언한 지역 값은 이 호출의 이름이 아니다. 감싸는 타입의 멤버와 모듈 값은 자리와 무관하게 가린다.
        let members = BindingCollector.Context(scopes: [], enclosingTypes: HTTPSyntax.context(of: call).enclosingTypes)
        guard !functionNames.declaresLocally(root, at: call), !bindings.hasBinding(named: root, in: members),
              !isLexicalTypeShadow(named: root, at: call) else { return nil }
        return names
    }

    /// `.init(…)` 이 만드는 타입을 적은 표기. 함수가 결과로 바로 돌려주거나 타입을 적은 변수의 초기식일 때만 안다.
    /// 인자나 클로저의 결과로 쓴 것은 구문만으로 문맥 타입을 모른다.
    ///
    /// 문맥이 이름만 적은 타입일 때만 읽는다. `Other.Endpoint?` 와 `Other.Endpoint!` 의 `.init(…)` 은 `Optional` 의
    /// 이니셜라이저일 수 있어(`extension Optional where Wrapped == Other.Endpoint { init(path:) }`) 벗겨 읽지 않는다.
    /// 한정자에 옵셔널이 낀 `Other?.Endpoint` 도 `Optional` 의 익스텐션이 선언한 타입이라 읽지 않는다.
    private static func contextualType(of call: FunctionCallExprSyntax) -> TypeSyntax? {
        guard let parent = call.parent else { return nil }
        var type: TypeSyntax?
        if let binding = parent.as(InitializerClauseSyntax.self)?.parent?.as(PatternBindingSyntax.self) {
            type = binding.typeAnnotation?.type
        } else if parent.is(ReturnStmtSyntax.self) {
            // `return` 은 가장 가까운 함수나 클로저에서 나간다. 함수일 때만 결과 타입을 적어 둔다.
            var current = parent.parent
            while let syntax = current, type == nil {
                if let function = syntax.as(FunctionDeclSyntax.self) {
                    type = function.signature.returnClause?.type
                    break
                }
                if syntax.is(ClosureExprSyntax.self) || syntax.is(AccessorDeclSyntax.self)
                    || syntax.is(VariableDeclSyntax.self) || syntax.is(SubscriptDeclSyntax.self)
                    || syntax.is(InitializerDeclSyntax.self) || syntax.is(DeinitializerDeclSyntax.self) { break }
                current = syntax.parent
            }
        } else if let list = parent.as(CodeBlockItemSyntax.self)?.parent?.as(CodeBlockItemListSyntax.self),
                  list.count == 1,
                  let function = list.parent?.as(CodeBlockSyntax.self)?.parent?.as(FunctionDeclSyntax.self) {
            // 식 하나뿐인 본문은 그 식을 돌려준다.
            type = function.signature.returnClause?.type
        }
        var qualifier = type
        while let member = qualifier?.as(MemberTypeSyntax.self) { qualifier = member.baseType }
        return qualifier?.is(IdentifierTypeSyntax.self) == true ? type : nil
    }

    /// 호출 인자마다 리터럴의 종류. 리터럴이 아니면 nil 이다.
    static func literalArguments(_ call: FunctionCallExprSyntax) -> [HTTPLiteralArgument?] {
        call.arguments.map { argument in
            let value = BindingCollector.unparenthesized(argument.expression)
            if value.is(StringLiteralExprSyntax.self) { return .string }
            if value.is(IntegerLiteralExprSyntax.self) { return .integer }
            if value.is(FloatLiteralExprSyntax.self) { return .float }
            if value.is(BooleanLiteralExprSyntax.self) { return .boolean }
            return nil
        }
    }

    /// 인자 값의 모양. 동사 판정에 필요한 만큼만 가른다.
    private func argumentValue(_ expression: ExprSyntax, context: BindingCollector.Context) -> HTTPWrapperCallArgument.Value {
        let value = BindingCollector.unparenthesized(expression)
        if let member = value.as(MemberAccessExprSyntax.self) {
            // `.get` 과 `HTTPMethod.get` 은 case 다. `self.method` 같은 값 접근은 case 가 아니다.
            let base = member.base.flatMap(HTTPSyntax.dottedName)
            if member.base == nil || base?.first?.first?.isUppercase == true {
                return .enumCase(SyntaxIdentifiers.unescaped(member.declName.baseName.text))
            }
        }
        let resolved = bindings.resolveString(value, in: context)
        return resolved.isDynamic ? .opaque : .literal(resolved.text)
    }

    /// 호출이 선언된 래퍼 자신의 본문 안에 있는지.
    func isInsideDeclaredWrapper(_ node: some SyntaxProtocol) -> Bool {
        var current = node.parent
        while let syntax = current, HTTPSyntax.typeName(of: syntax) == nil {
            if let function = syntax.as(FunctionDeclSyntax.self) {
                let name = SyntaxIdentifiers.unescaped(function.name.text)
                if wrappers.contains(where: { $0.kind == .function && $0.name == name && ownsFunction($0) }) { return true }
            } else if syntax.is(InitializerDeclSyntax.self),
                      wrappers.contains(where: { $0.kind == .constructor && $0.ownerMatches(chain) }) {
                return true
            }
            current = syntax.parent
        }
        return false
    }

    /// 지금 타입 문맥이 함수 래퍼의 소유자인지. 모듈 함수 선언이면 최상위만 소유자다.
    private func ownsFunction(_ declaration: HTTPWrapperDeclaration) -> Bool {
        surface.chains(matching: declaration).isEmpty ? chain.isEmpty : declaration.ownerMatches(chain)
    }

    // MARK: 직접 요청

    /// `URLRequest(url:)` 또는 URL 을 받는 세션 호출 하나를 사실로 낸다.
    ///
    /// 선언된 함수 래퍼 본문 안의 싱크는 래퍼 구현이라 건너뛴다. URL 을 읽지 못하면 매개변수를
    /// 흘려보내는지 보고, 아니면 읽지 못한 싱크로 센다. 만든 뒤 `request.url` 을 바꾸면 처음 URL 은 보낸 경로가 아니다.
    /// - Parameter isProvenRequest: HTTP 로 보내는 요청인지. 모르면 사실로 내지 않고 읽지 못한 싱크로 센다.
    func emitDirectRequest(
        _ node: FunctionCallExprSyntax, urlExpression: ExprSyntax, method: String?, countsOpaque: Bool,
        acceptsString: Bool = false, isProvenRequest: Bool = true
    ) {
        guard !isInsideDeclaredWrapper(node), !isInsideRouterRequestBuilder(node) else { return }
        let context = HTTPSyntax.context(of: node)
        let read = urlParts(urlExpression, context: context, depth: 0)
            ?? (acceptsString ? stringURLParts(urlExpression, context: context).map { ($0, HTTPPathJoin.absoluteURL) } : nil)
        guard let url = read else {
            if countsOpaque { recordOpaque(urlExpression, node: node) }
            return
        }
        guard !rewritesRequestURL(node) else {
            counts.unreadableSinkSites.append(site(of: node))
            return
        }
        guard isProvenRequest else {
            if recordPassThrough(url.parts, node: node) == .none { counts.unreadableSinkSites.append(site(of: node)) }
            return
        }
        emitReadURL(node, url: url, method: method, source: urlExpression)
    }

    /// 펼친 요청 URL 하나를 사실로 낸다. 매개변수 통과면 세고, 리터럴이 하나도 없으면 읽지 못한 싱크다.
    func emitReadURL(_ node: FunctionCallExprSyntax, url: (parts: [HTTPScannedPart], join: HTTPPathJoin), method: String?, source: ExprSyntax) {
        guard recordPassThrough(url.parts, node: node) == .none else { return }
        guard url.parts.contains(where: \.isMeaningfulLiteral),
              let resolution = HTTPRouteURLResolver.resolve(url.parts.map(\.part), join: url.join) else {
            counts.unreadableSinkSites.append(site(of: node))
            return
        }
        emit(resolution, method: method, source: source, service: nil, node: node)
    }

    /// 변수에 묶은 요청의 `url` 을 같은 본문에서 보내기 전에 바꾸는지.
    private func rewritesRequestURL(_ node: FunctionCallExprSyntax) -> Bool {
        guard case let .bound(request) = placement(of: node), let body = Self.enclosingBody(of: node) else { return false }
        return functionNames.rewritesURL(of: request, in: body)
    }

    /// 요청 생성식이 놓인 자리. `try`·괄호·강제 해제·삼항 가지를 지나 실제로 묶이는 곳을 본다.
    private func placement(of node: FunctionCallExprSyntax) -> HTTPRequestPlacement {
        let value = HTTPWrapperMutationCollector.boundValue(ExprSyntax(node))
        guard let parent = value.parent else { return .other }
        if let clause = parent.as(InitializerClauseSyntax.self) {
            return Self.boundRequest(value, by: clause).map(HTTPRequestPlacement.bound) ?? .other
        }
        if let assignment = parent.as(InfixOperatorExprSyntax.self), assignment.operator.is(AssignmentExprSyntax.self),
           assignment.rightOperand.id == value.id {
            if assignment.leftOperand.is(DiscardAssignmentExprSyntax.self) { return .unchanged }
            return Self.assignedRequest(value, to: assignment.leftOperand).map(HTTPRequestPlacement.bound) ?? .other
        }
        if let argument = parent.as(LabeledExprSyntax.self) {
            return argument.parent?.parent?.is(FunctionCallExprSyntax.self) == true ? .unchanged : .other
        }
        if Self.isReturned(value) { return .returned }
        return parent.is(CodeBlockItemSyntax.self) ? .unchanged : .other
    }

    /// `let request = …`·`if let request = …` 가 묶은 이름과 그 이름이 보이는 블록.
    private static func boundRequest(_ value: ExprSyntax, by clause: InitializerClauseSyntax) -> HTTPBoundRequest? {
        let pattern: PatternSyntax?
        let scope: Syntax?
        if let binding = clause.parent?.as(PatternBindingSyntax.self) {
            pattern = binding.pattern
            scope = binding.parent?.parent?.parent?.parent
        } else if let condition = clause.parent?.as(OptionalBindingConditionSyntax.self) {
            pattern = condition.pattern
            let statement = condition.parent?.parent?.parent
            scope = (statement?.as(IfExprSyntax.self)?.body.statements ?? statement?.as(WhileStmtSyntax.self)?.body.statements)
                .map(Syntax.init) ?? statement?.parent?.parent
        } else {
            return nil
        }
        guard let name = pattern?.as(IdentifierPatternSyntax.self)?.identifier.text else { return nil }
        return HTTPBoundRequest(
            name: SyntaxIdentifiers.unescaped(name), value: value, assigned: nil, isSelfMember: false, scope: scope
        )
    }

    /// `request = …`·`self.request = …` 가 값을 넣은 이름.
    private static func assignedRequest(_ value: ExprSyntax, to target: ExprSyntax) -> HTTPBoundRequest? {
        let target = HTTPSyntax.unwrapped(target)
        if let member = target.as(MemberAccessExprSyntax.self), member.base.map(HTTPSyntax.isSelfReference) == true {
            let name = SyntaxIdentifiers.unescaped(member.declName.baseName.text)
            return HTTPBoundRequest(name: name, value: value, assigned: member.declName, isSelfMember: true, scope: nil)
        }
        guard let reference = target.as(DeclReferenceExprSyntax.self) else { return nil }
        let name = SyntaxIdentifiers.unescaped(reference.baseName.text)
        return HTTPBoundRequest(name: name, value: value, assigned: reference, isSelfMember: false, scope: nil)
    }

    /// 요청을 `load` 에 넘기는 수신자. 넘기지 않으면 nil 이다.
    ///
    /// 지역 변수에 묶어 `load` 에만 넘기는 요청도 같다. 여러 수신자에 넘기고 답이 다르면 모른다.
    /// 웹 뷰의 페이지 탐색을 사실로 내면 서버 선언이 없는 거짓 호출이 되고, 읽지 못한 싱크로 세면 모든 미호출 진단이
    /// 근거 없이 `-unverified` 로 내려간다. 수신자를 모르면 어느 쪽인지 말할 수 없으므로 읽지 못한 싱크다.
    private func loadReceiver(of node: FunctionCallExprSyntax) -> HTTPLoadReceiver? {
        switch placement(of: node) {
        case .unchanged:
            return Self.loadCall(passing: HTTPWrapperMutationCollector.boundValue(ExprSyntax(node))).map(receiver(ofLoad:))
        case let .bound(request):
            guard let body = Self.enclosingBody(of: node), functionNames.isLocal(request) else { return nil }
            var receivers: Set<HTTPLoadReceiver> = []
            for use in functionNames.uses(of: request, in: body) {
                guard let load = Self.loadCall(passing: ExprSyntax(use)) else { return nil }
                receivers.insert(receiver(ofLoad: load))
            }
            return receivers.count > 1 ? .unknown : receivers.first
        case .returned, .other:
            return nil
        }
    }

    /// 식을 첫 인자로 받는 `load(…)` 호출.
    private static func loadCall(passing value: ExprSyntax) -> FunctionCallExprSyntax? {
        guard let argument = value.parent?.as(LabeledExprSyntax.self), argument.label == nil,
              let call = argument.parent?.parent?.as(FunctionCallExprSyntax.self),
              call.arguments.first?.id == argument.id,
              let callee = HTTPCallee(call.calledExpression), callee.name == "load" else { return nil }
        return call
    }

    private func receiver(ofLoad call: FunctionCallExprSyntax) -> HTTPLoadReceiver {
        guard let base = call.calledExpression.as(MemberAccessExprSyntax.self)?.base.map(HTTPSyntax.unwrapped),
              !HTTPSyntax.isSelfReference(base) else {
            return chain.last.map(isWebView) == true ? .webView : .client
        }
        let type = loadReceiverType(of: base, depth: 0)
        if type.map(isWebView) == true { return .webView }
        // `coordinator.helpWebView.load(…)` 처럼 타입을 몰라도 마지막 이름이 웹 뷰라고 말한다.
        let named = base.as(FunctionCallExprSyntax.self)?.calledExpression ?? base
        let lastName = named.as(MemberAccessExprSyntax.self)?.declName.baseName.text
        if Self.namesWebView(HTTPSyntax.dottedName(named)?.last ?? lastName) { return .webView }
        return type == nil ? .unknown : .client
    }

    /// 수신자의 타입 이름. `Loader()` 와 `screen.browser` 처럼 다른 값의 프로퍼티도 선언이 말하면 읽는다.
    private func loadReceiverType(of base: ExprSyntax, depth: Int) -> String? {
        if let type = receiverType(of: base) { return type }
        if let call = base.as(FunctionCallExprSyntax.self) {
            var name = HTTPSyntax.dottedName(call.calledExpression) ?? []
            if name.last == "init" { name.removeLast() }
            guard let last = name.last, last.first?.isUppercase == true,
                  HTTPSyntax.constructorCall(call).map({ surface.callsFunction($0, from: chain, path: surfacePath) }) != true
            else { return nil }
            return last
        }
        guard depth < 8, let member = base.as(MemberAccessExprSyntax.self), let owner = member.base.map(HTTPSyntax.unwrapped),
              !HTTPSyntax.isSelfReference(owner) else { return nil }
        let dotted = HTTPSyntax.dottedName(owner)
        // `APIClient.shared` 의 소유자는 타입 이름 자체다.
        let isTypeName = dotted?.last?.first?.isUppercase == true
        guard let type = isTypeName ? dotted?.last : loadReceiverType(of: owner, depth: depth + 1),
              let chains = surface.typeChainsByLastName[type], chains.count == 1, let chain = chains.first else { return nil }
        let name = SyntaxIdentifiers.unescaped(member.declName.baseName.text)
        guard case let .declared(declared) = surface.memberReceiver(named: name, in: [chain], ofSelf: true, from: surfacePath)
        else { return nil }
        return declared
    }

    /// 타입 이름이 웹 뷰이거나, 프로젝트의 타입을 거쳐 `WKWebView` 를 상속하는지.
    private func isWebView(_ type: String) -> Bool {
        if let known = knownWebViews[type] { return known }
        webViewQueries += 1
        var seen: Set<String> = []
        var queue = [type]
        var found = Self.namesWebView(type)
        while !found, let name = queue.popLast() {
            guard seen.insert(name).inserted else { continue }
            found = name == "WKWebView"
            for chain in surface.typeChainsByLastName[name] ?? [] { queue += surface.inheritedNames[chain] ?? [] }
        }
        knownWebViews[type] = found
        return found
    }

    /// 이름이 웹 뷰를 뜻하는지(`webView`, `WKWebView`, `helpWebView`). `webViewModel` 은 웹 뷰가 아니다.
    private static func namesWebView(_ name: String?) -> Bool {
        guard let name = name?.lowercased() else { return false }
        return name == "web" || name.hasSuffix("webview")
    }

    /// `session.data(from:)`·`dataTask(with:)` 처럼 URL 로 GET 하는 호출의 URL 인자.
    ///
    /// URL 을 읽을 수 있거나, 읽지 못했어도 URL 을 보내는 호출임이 분명할 때만이다. 수신자가 `URLSession` 이면
    /// `from:` 은 URL 만 받는다. `with:`·`for:` 는 요청도 받으므로 인자가 URL 이라고 적혀 있어야 한다. 그 밖의 호출은
    /// 인자가 URL 인지조차 모르므로 세지 않는다.
    private func sessionURLArgument(of node: FunctionCallExprSyntax) -> ExprSyntax? {
        guard let member = node.calledExpression.as(MemberAccessExprSyntax.self), member.base != nil,
              let argument = node.arguments.first else { return nil }
        let label = argument.label?.text
        let name = member.declName.baseName.text
        // `dataTaskPublisher(for:)` 는 URL·URLRequest 겹지정이다. 인자가 URL 식일 때만 아래에서 받는다.
        let isGet = (["data", "download", "bytes"].contains(name) && label == "from")
            || (["dataTask", "downloadTask"].contains(name) && label == "with")
            || (name == "dataTaskPublisher" && label == "for")
        guard isGet else { return nil }
        if urlParts(argument.expression, context: HTTPSyntax.context(of: node), depth: 0) != nil {
            return argument.expression
        }
        let reference = HTTPSyntax.unwrapped(argument.expression).as(DeclReferenceExprSyntax.self)
        if let reference, isRewrittenURL(reference) { return argument.expression }
        guard let base = member.base, isURLSession(base) else { return nil }
        return label == "from" || reference.flatMap(localTypeName) == "URL" ? argument.expression : nil
    }

    /// 식이 URL 임은 분명하지만 값을 읽지 못한 지역 이름인지. 이런 인자를 보내는 호출은 읽지 못한 싱크다.
    func isUnreadableLocalURL(_ expression: ExprSyntax) -> Bool {
        guard let reference = HTTPSyntax.unwrapped(expression).as(DeclReferenceExprSyntax.self) else { return false }
        return isRewrittenURL(reference) || localTypeName(reference) == "URL"
    }

    /// 초기식이 URL 인데 그 뒤에 바뀐 이름인지. 수신자를 몰라도 URL 이다.
    private func isRewrittenURL(_ reference: DeclReferenceExprSyntax) -> Bool {
        var reference = reference
        var isRewritten = false
        for _ in 0..<16 {
            if case .mutated = localURL(reference) { isRewritten = true }
            guard case let .initialized(value, _) = localValue(reference) else { return false }
            if HTTPSyntax.isURLConstruction(value) { return isRewritten }
            guard let next = HTTPSyntax.unwrapped(value).as(DeclReferenceExprSyntax.self) else { return false }
            reference = next
        }
        return false
    }

    /// 수신자가 Foundation `URLSession` 임이 분명한지.
    private func isURLSession(_ base: ExprSyntax) -> Bool {
        guard !surface.declaresTypeNamed("URLSession") else { return false }
        let base = HTTPSyntax.unwrapped(base)
        if let call = base.as(FunctionCallExprSyntax.self) {
            return HTTPSyntax.isFoundationInitializer(call, type: "URLSession")
        }
        let name = HTTPSyntax.dottedName(base)
        return name == ["URLSession", "shared"] || name == ["Foundation", "URLSession", "shared"]
            || receiverType(of: base) == "URLSession"
    }

    private func localTypeName(_ reference: DeclReferenceExprSyntax) -> String? {
        guard case let .local(type, _) = functionNames.localType(
            of: SyntaxIdentifiers.unescaped(reference.baseName.text), at: reference
        ) else { return nil }
        return type?.last
    }

    /// 이름을 쓴 자리에서 가장 가까운 지역 선언의 초기식. 그 사이의 변경은 보지 않는다.
    func localValue(_ reference: DeclReferenceExprSyntax) -> HTTPLocalValue {
        let name = SyntaxIdentifiers.unescaped(reference.baseName.text)
        return functionNames.localValue(of: name, at: reference, checksWrites: false)
    }

    /// 이름을 쓴 자리에서 그 지역 변수에 든 URL 의 초기식. 쓰기 전에 바뀌었을 수 있으면 `.mutated` 다.
    func localURL(_ reference: DeclReferenceExprSyntax) -> HTTPLocalValue {
        let name = SyntaxIdentifiers.unescaped(reference.baseName.text)
        return functionNames.localValue(of: name, at: reference, checksWrites: true)
    }

    /// URL 식을 조각과 결합 방식으로 펼친다. 읽을 수 없는 식이면 nil.
    func urlParts(_ expression: ExprSyntax, context: BindingCollector.Context, depth: Int) -> (parts: [HTTPScannedPart], join: HTTPPathJoin)? {
        guard depth < 16 else { return nil }
        let value = HTTPSyntax.unwrapped(expression)
        if let call = value.as(FunctionCallExprSyntax.self) {
            if HTTPSyntax.isFoundationInitializer(call, type: "URL"),
               let string = call.arguments.first, string.label?.text == "string" {
                let path = parts(of: string.expression, context: context)
                guard let relative = call.arguments.dropFirst().first, relative.label?.text == "relativeTo" else {
                    return (path, .absoluteURL)
                }
                return relativeURLParts(path, base: relative.expression, context: context, depth: depth)
            }
            if let converted = convertedURLParts(call, context: context, depth: depth) { return converted }
            guard let appended = HTTPSyntax.appendedComponent(of: call) else { return nil }
            return appendedURLParts(call, appended: appended, context: context, depth: depth)
        }
        if let components = componentsURLParts(value, context: context, depth: depth) { return components }
        if let reference = value.as(DeclReferenceExprSyntax.self) {
            switch localURL(reference) {
            case let .initialized(bound, _):
                return urlParts(bound, context: HTTPSyntax.context(of: bound), depth: depth + 1)
            case .unknown, .mutated: return nil
            // 끝난 블록의 동명 지역 상수를 읽지 않게 멤버와 모듈 값만 찾는다.
            case .notLocal:
                return memberURLParts(
                    value, context: .init(scopes: [], enclosingTypes: context.enclosingTypes), depth: depth
                )
            }
        }
        return memberURLParts(value, context: context, depth: depth)
    }

    /// 요청의 동사. `URLRequest` 기본값은 GET 이지만, 바깥으로 나가 다른 곳에서 바뀔 수 있으면 모른다.
    ///
    /// `var` 하나에 바로 묶였으면 같은 본문의 `name.httpMethod = …` 대입을 모두 본다. 한 가지 계약 동사면
    /// 그 동사, 대입이 없고 이름이 반환·inout 으로 나가지 않으면 GET 이다. 동사를 틀리게 내면
    /// 거짓 `route-method-mismatch` 가 되므로 확신이 없으면 `methodDynamic` 쪽을 고른다. 조건문 안의 대입처럼
    /// 보낼 때까지 반드시 실행한다고 할 수 없으면 생성할 때의 동사도 후보다. 나중에 대입한 변수(`q = URLRequest(…)`)는
    /// 어느 요청의 동사를 바꾸는지 순서를 따져야 하므로, 동사를 바꾸는 자리가 하나도 없을 때만 확정한다.
    private func requestMethod(of node: FunctionCallExprSyntax) -> String? {
        let context = HTTPSyntax.context(of: node)
        // Alamofire `URLRequest(url:method:headers:)` 는 생성 때 동사를 정한다. 없으면 URLRequest 기본값 GET.
        let explicit = node.arguments.first { $0.label?.text == "method" }?.expression
        let initial = explicit.map { libraryVerb($0, context: context) } ?? "GET"
        let request: HTTPBoundRequest
        switch placement(of: node) {
        case .unchanged: return initial
        // 동사를 적은 요청을 만들어 돌려주는 함수는 그 동사로 보내라는 뜻이다.
        case .returned: return explicit == nil ? nil : initial
        case .other: return nil
        case let .bound(bound): request = bound
        }
        guard let body = Self.enclosingBody(of: node), functionNames.isLocal(request) else { return nil }
        // `let` 에 묶은 요청의 동사는 생성할 때 적은 것이다.
        if explicit != nil, functionNames.isConstant(request) { return initial }
        let assignments = HTTPMethodAssignmentCollector(name: request.name) { [self] in isAlamofireSession($0) }
        assignments.walk(body)
        guard !assignments.escapes, request.assigned == nil || assignments.values.isEmpty else { return nil }
        var verbs = assignments.values.map { assignment -> String? in
            assignment.isLibraryMethod ? libraryVerb(assignment.value, context: context)
                : stringVerb(assignment.value, context: context)
        }
        if !assignments.alwaysReplaceInitialVerb(declaredIn: request.scope) {
            verbs.append(initial)
        }
        guard let first = verbs.first else { return initial }
        return verbs.allSatisfy { $0 == first } ? first : nil
    }

    /// `httpMethod` 에 대입한 문자열 식의 동사. `HTTPMethod.post.rawValue` 처럼 라이브러리 멤버의 원시값도 읽는다.
    func stringVerb(_ expression: ExprSyntax, context: BindingCollector.Context) -> String? {
        let value = HTTPSyntax.unwrapped(expression)
        if let member = value.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "rawValue",
           let base = member.base, let verb = libraryVerbMember(base) {
            return verb
        }
        let resolved = bindings.resolveString(value, in: context)
        return resolved.isDynamic ? nil : HTTPLibraryMethod.verb(forRawValue: resolved.text)
    }

    /// 반환되는 식인지. 반환된 요청은 호출자가 동사를 바꿀 수 있다.
    private static func isReturned(_ node: some SyntaxProtocol) -> Bool {
        if node.parent?.is(ReturnStmtSyntax.self) == true { return true }
        // 본문이 식 하나뿐인 함수·클로저·계산 프로퍼티의 암시적 반환.
        guard let item = node.parent?.as(CodeBlockItemSyntax.self),
              let list = item.parent?.as(CodeBlockItemListSyntax.self) else { return false }
        return list.count == 1 && !(list.parent?.is(SourceFileSyntax.self) ?? false)
    }

    /// 노드를 감싸는 함수·이니셜라이저·접근자·클로저의 본문.
    private static func enclosingBody(of node: some SyntaxProtocol) -> Syntax? {
        var current = node.parent
        while let syntax = current {
            if let function = syntax.as(FunctionDeclSyntax.self) { return function.body.map(Syntax.init) }
            if let initializer = syntax.as(InitializerDeclSyntax.self) { return initializer.body.map(Syntax.init) }
            if syntax.is(ClosureExprSyntax.self) || syntax.is(AccessorDeclSyntax.self) || syntax.is(AccessorBlockSyntax.self) {
                return syntax
            }
            if HTTPSyntax.typeName(of: syntax) != nil { return nil }
            current = syntax.parent
        }
        return nil
    }

    // MARK: 경로 조각

    /// 식을 조각으로 펼친다. 같은 파일 상수·값 흐름 상수는 리터럴로, 증명된 query 꼬리는 따로 둔다.
    func parts(of expression: ExprSyntax, context: BindingCollector.Context, depth: Int = 0) -> [HTTPScannedPart] {
        let value = BindingCollector.unparenthesized(expression)
        guard depth < 32 else { return [.value(value)] }
        if let literal = value.as(StringLiteralExprSyntax.self) {
            return literal.segments.flatMap { segmentParts($0, literal: literal, context: context, depth: depth) }
        }
        if let infix = value.as(InfixOperatorExprSyntax.self),
           infix.operator.as(BinaryOperatorExprSyntax.self)?.operator.text == "+" {
            return parts(of: infix.leftOperand, context: context, depth: depth + 1)
                + parts(of: infix.rightOperand, context: context, depth: depth + 1)
        }
        return expanded(value, context: context, depth: depth)
    }

    private func segmentParts(
        _ segment: StringLiteralSegmentListSyntax.Element, literal: StringLiteralExprSyntax,
        context: BindingCollector.Context, depth: Int
    ) -> [HTTPScannedPart] {
        switch segment {
        case let .stringSegment(text):
            let single = StringLiteralExprSyntax(
                openingPounds: literal.openingPounds, openingQuote: literal.openingQuote,
                segments: [.stringSegment(text)], closingQuote: literal.closingQuote, closingPounds: literal.closingPounds
            )
            // 구문 트리는 보간 앞뒤에 빈 문자열 조각을 둔다. 빈 리터럴은 경계 판정을 흐리므로 뺀다.
            guard let decoded = single.representedLiteralValue else { return [.value(ExprSyntax(literal))] }
            return decoded.isEmpty ? [] : [.literal(decoded)]
        case let .expressionSegment(interpolation):
            guard interpolation.expressions.count == 1, let only = interpolation.expressions.first, only.label == nil else {
                return [.value(ExprSyntax(literal))]
            }
            return expanded(only.expression, context: context, depth: depth + 1)
        }
    }

    /// 이름 하나를 풀어 본다. 값 흐름 상수 → query 꼬리 → 같은 파일 상수 → 모름 순이다.
    private func expanded(_ expression: ExprSyntax, context: BindingCollector.Context, depth: Int) -> [HTTPScannedPart] {
        let value = BindingCollector.unparenthesized(expression)
        if let text = bindings.resolvedValue(of: value) { return [.literal(text)] }
        // 지역 타입 이름은 기존 상수 바인딩의 전역 멤버 치환도 막아야 한다.
        if let root = HTTPSyntax.dottedName(value)?.first,
           isLexicalTypeShadow(named: root, at: value) { return [.value(value)] }
        if let raw = enumRawValue(value, context: context) { return [.literal(raw)] }
        if let member = value.as(MemberAccessExprSyntax.self),
           let base = member.base.flatMap(HTTPSyntax.dottedName),
           staticLookupIsUnbound(base, expression: value, context: context),
           let resolved = surface.staticStringValue(
               ofMember: SyntaxIdentifiers.unescaped(member.declName.baseName.text), inTypeNamed: base
           ) {
            return [.literal(resolved)]
        }
        if isQueryTailLocal(value, context: context) { return [.queryTail] }
        if let member = value.as(MemberAccessExprSyntax.self),
           let type = member.base.flatMap(HTTPSyntax.dottedName), let root = type.first,
           !["self", "Self"].contains(root), !bindings.hasBinding(named: root, in: context),
           !surface.allowsLegacyStaticExpansion(
               ofMember: SyntaxIdentifiers.unescaped(member.declName.baseName.text), inTypeNamed: type
           ) { return [.value(value)] }
        if let bound = bindings.constantExpression(for: value, in: context) {
            return parts(of: bound.expression, context: bound.context, depth: depth + 1)
        }
        return [.value(value)]
    }

    /// `Path.users.rawValue` 의 문자열 원시값. 프로젝트 어느 파일의 enum 이든 표면에서 찾는다.
    private func enumRawValue(_ expression: ExprSyntax, context: BindingCollector.Context) -> String? {
        guard let member = expression.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "rawValue",
              let caseAccess = member.base?.as(MemberAccessExprSyntax.self), let typeExpression = caseAccess.base,
              let type = HTTPSyntax.dottedName(typeExpression),
              staticLookupIsUnbound(type, expression: expression, context: context) else { return nil }
        return surface.rawValue(ofCase: SyntaxIdentifiers.unescaped(caseAccess.declName.baseName.text), inTypeNamed: type)
    }

    /// 타입처럼 보이는 정적 라우트 이름이 현재 문맥의 값으로 가려졌으면 프로젝트 표면을 조회하지 않는다.
    private func staticLookupIsUnbound(
        _ type: [String], expression: ExprSyntax, context: BindingCollector.Context
    ) -> Bool {
        guard let root = type.first, !["self", "Self"].contains(root) else { return true }
        guard !bindings.hasBinding(named: root, in: context) else { return false }
        return !isLexicalTypeShadow(named: root, at: expression)
    }

    /// 값 바인딩과 별개로 현재 문맥의 타입 이름이 전역 타입을 가리는지 확인한다.
    ///
    /// - Parameter node: 이름을 적은 자리. 식이거나, `.init(…)` 의 타입을 정한 타입 표기다.
    private func isLexicalTypeShadow(named name: String, at node: some SyntaxProtocol) -> Bool {
        if HTTPSyntax.surfaceTypes(of: node).contains(where: { surface.associatedTypeNames(in: $0).contains(name) }) {
            return true
        }
        var current = node.parent
        while let syntax = current {
            // 백틱으로 적은 제네릭 매개변수(``func make<`Endpoint`: Maker>``)도 같은 이름이다.
            let generics = syntax.asProtocol(WithGenericParametersSyntax.self)?.genericParameterClause
            if generics?.parameters.contains(where: { SyntaxIdentifiers.unescaped($0.name.text) == name }) == true {
                return true
            }
            // 익스텐션에는 확장한 타입의 제네릭 매개변수가 적혀 있지 않다. 주 선언에서 찾는다.
            if let declaration = syntax.as(ExtensionDeclSyntax.self),
               extendedTypeMayDeclareGenericParameter(name, in: declaration) { return true }
            if let list = syntax.as(CodeBlockItemListSyntax.self), list.parent?.is(SourceFileSyntax.self) != true,
               containsLocalTypeShadow(list, named: name) {
                return true
            }
            current = syntax.parent
        }
        return false
    }

    /// 익스텐션 안에서 그 이름이 확장한 타입의 제네릭 매개변수일 수 있는지. 같은 익스텐션의 호출마다 묻지 않게 적어 둔다.
    private func extendedTypeMayDeclareGenericParameter(_ name: String, in declaration: ExtensionDeclSyntax) -> Bool {
        let extended = HTTPSyntax.extendedTypeName(declaration.extendedType)
        guard extended.isIdentified else { return false }
        if let known = extendedGenericParameters[declaration.id]?[name] { return known }
        let site = HTTPExtensionSite(path: surfacePath, branches: HTTPSyntax.conditionalBranches(around: declaration))
        let isDeclared = surface.extendedTypeMayDeclareGenericParameter(name, extensionOf: extended.text, at: site)
        extendedGenericParameters[declaration.id, default: [:]][name] = isDeclared
        return isDeclared
    }

    /// 조건부 선언도 같은 지역 스코프를 가릴 수 있다. 함수·중첩 타입의 내부로는 들어가지 않는다.
    private func containsLocalTypeShadow(
        _ list: CodeBlockItemListSyntax, named name: String, depth: Int = 0
    ) -> Bool {
        guard depth < 64 else { return true }
        for item in list {
            let declaration = item.item
            // 백틱으로 적은 이름(``typealias `Endpoint` ``)도 같은 이름이다.
            let declared = declaration.as(TypeAliasDeclSyntax.self)?.name ?? declaration.as(ClassDeclSyntax.self)?.name
                ?? declaration.as(StructDeclSyntax.self)?.name ?? declaration.as(EnumDeclSyntax.self)?.name
                ?? declaration.as(ActorDeclSyntax.self)?.name
            if declared.map({ SyntaxIdentifiers.unescaped($0.text) }) == name { return true }
            if let conditional = declaration.as(IfConfigDeclSyntax.self) {
                for clause in conditional.clauses {
                    if let items = clause.elements?.as(CodeBlockItemListSyntax.self),
                       containsLocalTypeShadow(items, named: name, depth: depth + 1) { return true }
                }
            }
        }
        return false
    }

    /// `compose.suffix`: 같은 함수의 불변 지역 변수이고, 초기식의 비어 있지 않은 값이 모두 `?` 로
    /// 시작하며 나머지 가지는 빈 문자열인지.
    private func isQueryTailLocal(_ expression: ExprSyntax, context: BindingCollector.Context) -> Bool {
        guard expression.is(DeclReferenceExprSyntax.self),
              let bound = bindings.constantExpression(for: expression, in: context),
              let scope = bound.context.scopes.last, context.scopes.contains(scope) else { return false }
        return queryTailShape(bound.expression, context: bound.context, depth: 0) != nil
    }

    /// 초기식의 모양. `.query` 는 `?` 로 시작하는 값, `.empty` 는 빈 문자열이다. 증명하지 못하면 nil.
    private func queryTailShape(_ expression: ExprSyntax, context: BindingCollector.Context, depth: Int) -> QueryTailShape? {
        guard depth < 16 else { return nil }
        let value = BindingCollector.unparenthesized(expression)
        if let literal = value.as(StringLiteralExprSyntax.self) { return Self.literalShape(literal) }
        if let ternary = value.as(TernaryExprSyntax.self) {
            guard let then = queryTailShape(ternary.thenExpression, context: context, depth: depth + 1),
                  let other = queryTailShape(ternary.elseExpression, context: context, depth: depth + 1) else { return nil }
            return then == .query || other == .query ? .query : .empty
        }
        if let infix = value.as(InfixOperatorExprSyntax.self), let operation = infix.operator.as(BinaryOperatorExprSyntax.self) {
            let left = queryTailShape(infix.leftOperand, context: context, depth: depth + 1)
            switch operation.operator.text {
            case "+": return left == .empty ? queryTailShape(infix.rightOperand, context: context, depth: depth + 1) : left
            case "??":
                guard let right = queryTailShape(infix.rightOperand, context: context, depth: depth + 1),
                      let optional = left ?? mappedShape(infix.leftOperand, depth: depth) else { return nil }
                return optional == .query || right == .query ? .query : .empty
            default: return nil
            }
        }
        guard let bound = bindings.constantExpression(for: value, in: context) else { return nil }
        return queryTailShape(bound.expression, context: bound.context, depth: depth + 1)
    }

    /// `x.map { "?" + $0 }` 처럼 옵셔널을 query 문자열로 바꾸는 식의 모양.
    private func mappedShape(_ expression: ExprSyntax, depth: Int) -> QueryTailShape? {
        guard let call = HTTPSyntax.unwrapped(expression).as(FunctionCallExprSyntax.self),
              let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              ["map", "flatMap"].contains(member.declName.baseName.text),
              let closure = call.trailingClosure, closure.statements.count == 1,
              let body = closure.statements.first?.item.as(ExprSyntax.self) else { return nil }
        return queryTailShape(body, context: HTTPSyntax.context(of: body), depth: depth + 1)
    }

    private static func literalShape(_ literal: StringLiteralExprSyntax) -> QueryTailShape? {
        guard let first = literal.segments.first else { return .empty }
        guard case let .stringSegment(text) = first else { return nil }
        if text.content.text.hasPrefix("?") { return .query }
        return literal.representedLiteralValue == "" ? .empty : nil
    }

    // MARK: 매개변수 통과

    /// 경로가 감싸는 함수의 매개변수 그 자체인지 보고, 통과면 센다.
    ///
    /// 매개변수 뒤에 경로 리터럴이 붙으면(`"\(base)/items"`) 그 매개변수는 base 식이고 경로는
    /// 읽힌다. 뒤가 없거나 query·fragment 뿐일 때만 경로 전체가 매개변수에서 온다.
    func recordPassThrough(_ parts: [HTTPScannedPart], node: FunctionCallExprSyntax) -> HTTPPassThrough {
        let outcome = passThrough(parts, node: node)
        if outcome == .undeclared { counts.undeclaredWrapperSites.append(site(of: node)) }
        return outcome
    }

    /// 조각들이 매개변수를 그대로 흘려보내는지. 세지는 않는다.
    func passThrough(_ parts: [HTTPScannedPart], node: FunctionCallExprSyntax) -> HTTPPassThrough {
        guard let first = parts.first, first.part.isValue, let expression = first.expression else { return .none }
        let nextLiteral = parts.dropFirst().lazy.compactMap { part -> String? in
            if case let .literal(text) = part.part { return text }
            return nil
        }.first
        if let nextLiteral, !nextLiteral.hasPrefix("?"), !nextLiteral.hasPrefix("#") { return .none }
        return passThrough(expression, node: node)
    }

    /// 읽지 못한 URL 식. 매개변수 통과가 아니면 읽지 못한 싱크로 센다.
    ///
    /// 선언된 생성자 래퍼 타입을 매개변수로 받는 함수(엔드포인트 기술자로 요청을 만드는 실행기)의
    /// 싱크는 세지 않는다. 그 요청의 경로는 기술자를 만든 호출 지점이 이미 사실로 냈다.
    func recordOpaque(_ expression: ExprSyntax, node: FunctionCallExprSyntax) {
        switch passThrough(expression, node: node) {
        case .none where takesDeclaredDescriptor(node): break
        case .none: counts.unreadableSinkSites.append(site(of: node))
        case .undeclared: counts.undeclaredWrapperSites.append(site(of: node))
        case .covered: break
        }
    }

    private func takesDeclaredDescriptor(_ node: FunctionCallExprSyntax) -> Bool {
        HTTPSyntax.enclosingParameters(of: node).values.contains { type in
            type.flatMap(HTTPSyntax.typeBaseName).map(constructorOwners.contains) == true
        }
    }

    private func passThrough(_ expression: ExprSyntax, node: FunctionCallExprSyntax) -> HTTPPassThrough {
        guard let root = HTTPSyntax.rootIdentifier(expression),
              let type = HTTPSyntax.enclosingParameters(of: node)[root] else { return .none }
        let base = type.flatMap(HTTPSyntax.typeBaseName)
        return base.map(constructorOwners.contains) == true ? .covered : .undeclared
    }

    // MARK: 내보내기

    /// 한계로 셀 자리. 이름은 래퍼로 선언할 때 필요한 소유 타입과 레이블까지 적는다.
    func site(of node: some SyntaxProtocol, names: [String] = []) -> RouteCallSite {
        RouteCallSite(
            location: location(of: node), declaration: unidentifiedTypeDepth > 0 ? nil : declarations.last?.labelledName,
            names: names
        )
    }

    func location(of node: some SyntaxProtocol) -> CartographCore.SourceLocation {
        let start = converter.location(for: node.positionAfterSkippingLeadingTrivia)
        return CartographCore.SourceLocation(path: path, line: start.line, column: start.column)
    }

    func emit(_ resolution: HTTPRouteResolution, method: String?, source: ExprSyntax?, service: String?, node: FunctionCallExprSyntax) {
        calls.append(ScannedRouteCall(
            fact: fact(resolution, method: method, source: source, service: service, node: node), declaration: declarations.last
        ))
    }

    private func fact(
        _ resolution: HTTPRouteResolution, method: String?, source: ExprSyntax?, service: String?, node: FunctionCallExprSyntax
    ) -> RouteCallFact {
        RouteCallFact(
            resolution: resolution, method: method,
            dynamicText: resolution.isDynamic ? source.flatMap(HTTPSyntax.sanitizedText) : nil,
            service: service, isTestSource: isTestSource, location: location(of: node)
        )
    }
}

/// query 꼬리 초기식의 모양.
private enum QueryTailShape {
    case query
    case empty
}

/// 한 본문 안의 `name.httpMethod = …` 대입과, 요청 값이 다른 곳으로 나가는지를 모은다.
///
/// `URLRequest` 는 값 타입이라 다른 이름에 복사하거나(`var copy = request`) 함수에 넘기면 그쪽에서 동사가
/// 바뀐 사본이 전송될 수 있다. 이름이 멤버 접근(`request.x`)의 수신자나 알려진 세션 전송 호출의 인자가
/// 아닌 자리에 나오면 나간 것으로 보고 동사를 확정하지 않는다. 틀린 동사는 거짓 method 불일치 error 다.
final class HTTPMethodAssignmentCollector: SyntaxVisitor {
    /// 요청을 받아 그대로 전송하는 URLSession 호출. 이름과 첫 인자 레이블.
    private static let sendingCalls: Set<String> = [
        "data\0for", "upload\0for", "download\0for", "bytes\0for", "dataTaskPublisher\0for",
        "dataTask\0with", "uploadTask\0with", "downloadTask\0with",
    ]

    /// 동사 대입 하나. `method` 는 Alamofire 의 `URLRequest.method`(`HTTPMethod`) 대입이다.
    struct Assignment {
        let value: ExprSyntax
        let isLibraryMethod: Bool
        /// 대입이 곧 문장이면 그 문장.
        let statement: CodeBlockItemSyntax?
    }

    private let name: String
    /// 수신자가 Alamofire `Session` 인지. `session.request(request)` 도 요청을 그대로 전송한다.
    private let isAlamofireSession: (ExprSyntax) -> Bool
    private(set) var values: [Assignment] = []
    /// 요청을 전송 호출에 바로 넘기는 자리.
    private var sends: [DeclReferenceExprSyntax] = []
    private(set) var escapes = false

    init(name: String, isAlamofireSession: @escaping (ExprSyntax) -> Bool = { _ in false }) {
        self.name = name
        self.isAlamofireSession = isAlamofireSession
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: InfixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        guard node.operator.is(AssignmentExprSyntax.self),
              let member = node.leftOperand.as(MemberAccessExprSyntax.self),
              ["httpMethod", "method"].contains(member.declName.baseName.text),
              member.base.map(isName) == true
        else { return .visitChildren }
        values.append(Assignment(
            value: node.rightOperand, isLibraryMethod: member.declName.baseName.text == "method",
            statement: node.parent?.as(CodeBlockItemSyntax.self)
        ))
        return .visitChildren
    }

    /// 요청을 보낼 때마다 생성할 때의 동사가 이미 덮였는지. 보내는 자리마다 그 앞에서 반드시 지나온 대입이 있어야 한다.
    /// 보내는 자리를 모르면 요청을 선언한 블록에 바로 적은 대입이 있어야 한다.
    func alwaysReplaceInitialVerb(declaredIn list: Syntax?) -> Bool {
        guard !sends.isEmpty else { return values.contains { $0.statement?.parent?.id == list?.id && list != nil } }
        return sends.allSatisfy { send in
            values.contains { $0.statement.map { Self.precedes($0, send) } == true }
        }
    }

    /// 문장이 `node` 를 품은 같은 블록의 문장보다 앞에 있는지.
    private static func precedes(_ statement: CodeBlockItemSyntax, _ node: some SyntaxProtocol) -> Bool {
        var current = node.parent
        while let syntax = current {
            if syntax.is(CodeBlockItemSyntax.self), syntax.parent?.id == statement.parent?.id {
                return statement.position < syntax.position
            }
            current = syntax.parent
        }
        return false
    }

    override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
        guard isName(ExprSyntax(node)), !isMemberReceiver(node),
              !isOverwrittenOrDiscarded(node) else { return .visitChildren }
        if isSentDirectly(node) { sends.append(node) } else { escapes = true }
        return .visitChildren
    }

    /// `name.x` 의 수신자인지. 속성 읽기·쓰기는 같은 값을 다룬다.
    private func isMemberReceiver(_ node: DeclReferenceExprSyntax) -> Bool {
        node.parent?.as(MemberAccessExprSyntax.self)?.base?.id == ExprSyntax(node).id
    }

    /// `name = …` 로 값을 덮어쓰거나 `_ = name` 으로 버리는 자리인지. 둘 다 요청 값을 내보내지 않는다.
    private func isOverwrittenOrDiscarded(_ node: DeclReferenceExprSyntax) -> Bool {
        guard let assignment = node.parent?.as(InfixOperatorExprSyntax.self),
              assignment.operator.is(AssignmentExprSyntax.self) else { return false }
        if assignment.leftOperand.id == ExprSyntax(node).id { return true }
        return assignment.leftOperand.is(DiscardAssignmentExprSyntax.self)
    }

    /// `session.data(for: name)` 처럼 전송 호출의 첫 인자로 바로 넘어가는지.
    private func isSentDirectly(_ node: DeclReferenceExprSyntax) -> Bool {
        guard let argument = node.parent?.as(LabeledExprSyntax.self),
              let call = argument.parent?.parent?.as(FunctionCallExprSyntax.self),
              call.arguments.first?.id == argument.id,
              let member = call.calledExpression.as(MemberAccessExprSyntax.self) else { return false }
        let key = member.declName.baseName.text + "\0" + (argument.label?.text ?? "")
        if Self.sendingCalls.contains(key) { return true }
        // Alamofire 5.12.2 의 `request(_:)`·`download(_:)`·`streamRequest(_:)` 는 `URLRequestConvertible` 을 받아
        // `asURLRequest()`(URLRequest 는 자기 자신)로 그대로 보낸다.
        return ["request\0", "download\0", "streamRequest\0"].contains(key) && member.base.map(isAlamofireSession) == true
    }

    private func isName(_ expression: ExprSyntax) -> Bool {
        expression.as(DeclReferenceExprSyntax.self).map { SyntaxIdentifiers.unescaped($0.baseName.text) } == name
    }
}
