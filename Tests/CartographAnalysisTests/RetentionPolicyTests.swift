import CartographAnalysis
import CartographCore
import CartographTestSupport
import Testing

@Suite("보존 규칙")
struct RetentionPolicyTests {
    private func reasons(
        _ snapshot: IndexSnapshot,
        options: RetentionOptions = .default
    ) -> [NodeID: RetentionReason] {
        let graph = GraphBuilder(options: .init(level: .symbol)).build(from: snapshot)
        return RetentionPolicy(options: options).retainedNodes(in: graph, snapshot: snapshot)
    }

    @Test("진입점은 항상 보존된다")
    func entryPointIsAlwaysRetained() {
        var builder = SnapshotBuilder()
        builder.symbol("App", kind: .structType, attributes: [.entryPoint])
        #expect(reasons(builder.build())["App"] == .entryPoint)
    }

    @Test("컴파일 시점 매크로 사용은 적용 타입이나 같은 이름의 다른 선언을 살리지 않는다")
    func compilerMacroReferenceIsDistinct() {
        var builder = SnapshotBuilder()
        builder.symbol("AddHello", kind: .macro, attributes: [.compileTimeReference])
        builder.symbol("UnusedMacro", kind: .macro)
        builder.symbol("DeadOwner", kind: .structType)
        builder.symbol("NotMacro", kind: .function, attributes: [.compileTimeReference])
        let retained = reasons(builder.build())
        #expect(retained["AddHello"] == .compileTimeReference)
        #expect(retained["UnusedMacro"] == nil)
        #expect(retained["DeadOwner"] == nil)
        #expect(retained["NotMacro"] == nil)
        #expect(!RetentionReason.compileTimeReference.retainsContainingType)
    }

    @Test("소스를 못 읽은 선언은 불완전한 보존 정보로 미사용 판정을 내리지 않는다")
    func unreadableSourceIsConservativelyRetained() {
        var builder = SnapshotBuilder()
        builder.symbol("Unreadable", kind: .structType, attributes: [.sourceUnavailable, .unitTest])
        builder.symbol("Ordinary", kind: .structType)
        let retained = reasons(builder.build())
        #expect(retained["Unreadable"] == .sourceUnavailable)
        #expect(retained["Ordinary"] == nil)
    }

    @Test("@main 타입의 static main() 도 함께 보존된다")
    func entryPointMethodIsRetained() {
        // 런타임이 부르는 메서드라 코드 어디에도 참조가 없다.
        var builder = SnapshotBuilder()
        builder.symbol("App", kind: .structType, attributes: [.entryPoint])
        builder.symbol("App.main", name: "main()", kind: .method, parent: "App")
        builder.symbol("App.other", name: "other()", kind: .method, parent: "App")
        let retained = reasons(builder.build())
        #expect(retained["App.main"] == .entryPoint)
        #expect(retained["App.other"] == nil)
    }

    @Test("테스트 선언은 기본으로 보존되고 끌 수 있다")
    func testDeclarationsAreRetainedByDefault() {
        var builder = SnapshotBuilder()
        builder.symbol("SpecCase", kind: .classType, attributes: [.unitTest])
        builder.symbol("suite", kind: .structType, attributes: [.testSuite])
        builder.symbol("check", kind: .function, attributes: [.testFunction])
        let snapshot = builder.build()

        let retained = reasons(snapshot)
        #expect(retained["SpecCase"] == .xcTest)
        #expect(retained["suite"] == .swiftTesting)
        #expect(retained["check"] == .swiftTesting)

        var disabled = RetentionOptions.default
        disabled.retainTests = false
        #expect(reasons(snapshot, options: disabled).isEmpty)
    }

    @Test("public 보존은 기본으로 꺼져 있다")
    func publicRetentionIsOptIn() {
        var builder = SnapshotBuilder()
        builder.symbol("API", kind: .structType, accessibility: .publicLevel)
        builder.symbol("Internal", kind: .structType, accessibility: .internalLevel)
        let snapshot = builder.build()

        #expect(reasons(snapshot).isEmpty)

        var enabled = RetentionOptions.default
        enabled.retainPublic = true
        let retained = reasons(snapshot, options: enabled)
        #expect(retained["API"] == .publicAPI)
        #expect(retained["Internal"] == nil)
    }

    @Test("Objective-C 노출은 기본으로 보존된다")
    func objectiveCAccessibleIsRetainedByDefault() {
        // Periphery 는 기본값이 꺼짐이라 혼합 언어 프로젝트에서 거짓 양성이 잦았다.
        // UIKit 앱은 셀렉터와 KVO 사용이 흔하므로 기본값을 켬으로 둔다.
        var builder = SnapshotBuilder()
        builder.symbol("Annotated", kind: .method, attributes: [.objc])
        builder.symbol("c:objc(cs)Legacy", name: "Legacy", kind: .classType)
        let snapshot = builder.build()

        let retained = reasons(snapshot)
        #expect(retained["Annotated"] == .objectiveCAccessible)
        #expect(retained["c:objc(cs)Legacy"] == .objectiveCAccessible)

        var disabled = RetentionOptions.default
        disabled.retainObjectiveCAccessible = false
        #expect(reasons(snapshot, options: disabled).isEmpty)
    }

    @Test("Interface Builder 연결 후보를 보존한다")
    func interfaceBuilderMembersAreRetained() {
        var builder = SnapshotBuilder()
        builder.symbol("outlet", kind: .property, attributes: [.interfaceBuilderOutlet])
        builder.symbol("action", kind: .method, attributes: [.interfaceBuilderAction])
        builder.symbol("inspect", kind: .property, attributes: [.interfaceBuilderInspectable])
        let snapshot = builder.build()
        let retained = reasons(snapshot)
        #expect(retained.count == 3)
        #expect(retained.values.allSatisfy { $0 == .interfaceBuilder })
    }

    @Test("원시값 열거형의 케이스는 보존하고 일반 열거형은 보고한다")
    func rawRepresentableEnumCasesAreRetained() {
        var builder = SnapshotBuilder()
        builder.symbol("Status", kind: .enumType, attributes: [.rawRepresentable])
        builder.symbol("Status.active", name: "active", kind: .enumCase, parent: "Status")
        builder.symbol("Plain", kind: .enumType)
        builder.symbol("Plain.one", name: "one", kind: .enumCase, parent: "Plain")
        let snapshot = builder.build()

        let retained = reasons(snapshot)
        #expect(retained["Status.active"] == .rawRepresentableEnumCase)
        #expect(retained["Plain.one"] == nil)

        var disabled = RetentionOptions.default
        disabled.retainRawRepresentableEnumCases = false
        #expect(reasons(snapshot, options: disabled)["Status.active"] == nil)
    }

    @Test("CodingKey 케이스는 항상 보존된다")
    func codingKeyCasesAreRetained() {
        var builder = SnapshotBuilder()
        builder.symbol("CodingKeys", kind: .enumType, attributes: [.codingKey, .rawRepresentable])
        builder.symbol("CodingKeys.name", name: "name", kind: .enumCase, parent: "CodingKeys")
        #expect(reasons(builder.build())["CodingKeys.name"] == .codingKey)
    }

    @Test("main.swift 의 최상위 선언은 진입점으로 본다")
    func topLevelDeclarationsInMainSwiftAreEntryPoints() {
        // Swift 는 main.swift 에서만 최상위 코드를 허용하고 그것이 진입점이다.
        // 표식이 붙지 않으므로 그냥 두면 실행 파일 전체가 미사용이 된다.
        var builder = SnapshotBuilder()
        builder.symbol("service", name: "service", kind: .variable, path: "/p/main.swift", line: 6)
        builder.symbol("Helper", kind: .structType, path: "/p/main.swift", line: 2)
        builder.symbol("Helper.member", name: "member", kind: .method, path: "/p/main.swift", parent: "Helper")
        builder.symbol("Elsewhere", kind: .structType, path: "/p/Other.swift")

        let retained = reasons(builder.build())
        #expect(retained["service"] == .entryPoint)
        #expect(retained["Helper"] == .entryPoint)
        // 그 파일 안의 타입 멤버까지 살려 두면 분석이 멎는다.
        #expect(retained["Helper.member"] == nil)
        #expect(retained["Elsewhere"] == nil)
    }

    @Test("CaseIterable 열거형의 케이스를 보존한다")
    func caseIterableCasesAreRetained() {
        // 케이스를 소스에서 한 번도 이름으로 부르지 않고 `allCases` 로만 쓰는 것은 흔하다.
        // 합성된 `allCases` 의 몸통은 소스 범위가 없어 인덱스에 참조를 남기지 않는다.
        var builder = SnapshotBuilder()
        builder.symbol("Mode", kind: .enumType, attributes: [.caseIterable])
        builder.symbol("Mode.slow", name: "slow", kind: .enumCase, parent: "Mode")
        builder.symbol("Plain", kind: .enumType)
        builder.symbol("Plain.one", name: "one", kind: .enumCase, parent: "Plain")

        let retained = reasons(builder.build())
        #expect(retained["Mode.slow"] == .caseIterableEnumCase)
        #expect(retained["Plain.one"] == nil)
    }

    @Test("익스텐션에 선언한 준수도 타입 본체에 적용된다")
    func conformanceDeclaredInAnExtensionReachesTheType() {
        // `extension Money: Codable {}` 는 흔한 스타일이다. 표식이 익스텐션에만
        // 붙어 있으면 Codable 타입의 저장 프로퍼티가 통째로 미사용이 된다.
        var builder = SnapshotBuilder()
        builder.symbol("Money", kind: .structType)
        builder.symbol("Money.amount", name: "amount", kind: .property, parent: "Money")
        builder.symbol("Money.ext", name: "Money", kind: .extensionDeclaration, attributes: [.codable])
        builder.reference(from: "Money.ext", to: "Money", kind: .extends)

        #expect(reasons(builder.build())["Money.amount"] == .codableProperty)
    }

    @Test("익스텐션의 원시값 준수도 열거형 케이스에 적용된다")
    func rawRepresentableDeclaredInAnExtensionReachesTheCases() {
        var builder = SnapshotBuilder()
        builder.symbol("Status", kind: .enumType)
        builder.symbol("Status.active", name: "active", kind: .enumCase, parent: "Status")
        builder.symbol("Status.ext", name: "Status", kind: .extensionDeclaration, attributes: [.rawRepresentable])
        builder.reference(from: "Status.ext", to: "Status", kind: .extends)

        #expect(reasons(builder.build())["Status.active"] == .rawRepresentableEnumCase)
    }

    @Test("프로퍼티 래퍼와 결과 빌더의 규약 멤버를 보존한다")
    func propertyWrapperAndResultBuilderMembers() {
        var builder = SnapshotBuilder()
        builder.symbol("Wrapper", kind: .structType, attributes: [.propertyWrapper])
        builder.symbol("Wrapper.wrappedValue", name: "wrappedValue", kind: .property, parent: "Wrapper")
        builder.symbol("Wrapper.projectedValue", name: "projectedValue", kind: .property, parent: "Wrapper")
        builder.symbol("Wrapper.helper", name: "helper", kind: .method, parent: "Wrapper")
        builder.symbol("Builder", kind: .enumType, attributes: [.resultBuilder])
        builder.symbol("Builder.buildBlock", name: "buildBlock(_:)", kind: .method, parent: "Builder")

        let retained = reasons(builder.build())
        #expect(retained["Wrapper.wrappedValue"] == .propertyWrapperRequirement)
        #expect(retained["Wrapper.projectedValue"] == .propertyWrapperRequirement)
        #expect(retained["Wrapper.helper"] == nil)
        #expect(retained["Builder.buildBlock"] == .resultBuilderRequirement)
    }

    @Test("Codable 타입의 저장 프로퍼티를 보존한다")
    func codablePropertiesAreRetained() {
        var builder = SnapshotBuilder()
        builder.symbol("User", kind: .structType, attributes: [.codable])
        builder.symbol("User.name", name: "name", kind: .property, parent: "User")
        builder.symbol("User.compute", name: "compute", kind: .method, parent: "User")
        let snapshot = builder.build()

        #expect(reasons(snapshot)["User.name"] == .codableProperty)
        #expect(reasons(snapshot)["User.compute"] == nil)

        var disabled = RetentionOptions.default
        disabled.retainCodableProperties = false
        #expect(reasons(snapshot, options: disabled)["User.name"] == nil)
    }

    @Test("프로젝트 프로토콜을 거쳐 물려받은 Codable 도 저장 프로퍼티를 보존한다")
    func codableInheritedThroughProjectProtocol() {
        // `protocol APIRequest: Encodable {}` 뒤의 `struct Login: APIRequest` 는 상속 절에 Encodable 이 없어도
        // 합성 encode(to:) 가 password 를 읽는다. 지우면 전송 페이로드가 바뀐다.
        var builder = SnapshotBuilder()
        builder.symbol("APIRequest", kind: .protocolType)
        builder.symbol("APIRequest.path", name: "path", kind: .property, parent: "APIRequest")
        builder.symbol("SignedRequest", kind: .protocolType)
        builder.symbol("Login", kind: .structType)
        builder.symbol("Login.password", name: "password", kind: .property, parent: "Login")
        builder.reference(from: "APIRequest", to: "s:SE", kind: .conformance)
        builder.reference(from: "SignedRequest", to: "APIRequest", kind: .conformance)
        builder.reference(from: "Login", to: "SignedRequest", kind: .conformance)

        let retained = reasons(builder.build())
        #expect(retained["Login.password"] == .codableProperty)
        // 프로토콜 요구사항은 합성 코딩이 읽는 저장 프로퍼티가 아니다.
        #expect(retained["APIRequest.path"] != .codableProperty)
    }

    @Test("인덱스가 익스텐션에 기록한 준수는 상속 절 글자 없이도 저장 프로퍼티를 보존한다")
    func indexRecordedConformanceOnExtension() {
        // `typealias Model = Codable & Hashable` 이나 `Swift.Codable` 은 글자 비교로는 보이지 않는다.
        // 컴파일러는 별칭을 실제 프로토콜 준수로 풀어 기록한다(Codable 자체가 별칭이다).
        var builder = SnapshotBuilder()
        builder.symbol("Item", kind: .structType)
        builder.symbol("Item.title", name: "title", kind: .property, parent: "Item")
        builder.symbol("Item.ext", name: "Item", kind: .extensionDeclaration)
        builder.reference(from: "Item.ext", to: "Item", kind: .extends)
        builder.reference(from: "Item.ext", to: "s:Se", kind: .conformance)

        #expect(reasons(builder.build())["Item.title"] == .codableProperty)
    }

    @Test("상위 클래스의 Codable 준수는 하위 클래스 프로퍼티로 옮기지 않는다")
    func superclassCodableDoesNotReachSubclassProperties() {
        // 합성 코딩은 하위 클래스가 더한 프로퍼티를 읽지 않는다. 상속은 conformance 가 아니라 inheritance 다.
        var builder = SnapshotBuilder()
        builder.symbol("Base", kind: .classType)
        builder.symbol("Child", kind: .classType)
        builder.symbol("Child.extra", name: "extra", kind: .property, parent: "Child")
        builder.reference(from: "Base", to: "s:SE", kind: .conformance)
        builder.reference(from: "Child", to: "Base", kind: .inheritance)

        #expect(reasons(builder.build())["Child.extra"] == nil)
    }

    @Test("프로젝트 프로토콜을 거친 Hashable 도 값 타입의 저장 프로퍼티를 보존한다")
    func hashableInheritedThroughProjectProtocol() {
        var builder = SnapshotBuilder()
        builder.symbol("Model", kind: .protocolType)
        builder.symbol("User", kind: .structType)
        builder.symbol("User.id", name: "id", kind: .property, parent: "User")
        builder.reference(from: "Model", to: "s:SH", kind: .conformance)
        builder.reference(from: "User", to: "Model", kind: .conformance)

        #expect(reasons(builder.build())["User.id"] == .hashableProperty)
    }

    @Test("인덱스가 Comparable 준수만 기록해도 합성 == 가 읽는 저장 프로퍼티를 보존한다")
    func comparableConformanceCountsAsEquatable() {
        // Comparable 은 Equatable 을 상속한다. 상속 절에 Comparable 만 쓰면 인덱스도 s:SL 만 남길 수 있다.
        var builder = SnapshotBuilder()
        builder.symbol("Rank", kind: .structType)
        builder.symbol("Rank.value", name: "value", kind: .property, parent: "Rank")
        builder.reference(from: "Rank", to: "s:SL", kind: .conformance)

        #expect(reasons(builder.build())["Rank.value"] == .equatableProperty)
    }

    @Test("원시값 없는 Codable 열거형의 케이스를 보존하고 Codable 설정으로 끌 수 있다")
    func codableEnumCasesAreRetained() {
        // 합성 디코딩은 케이스 이름으로 값을 만든다. 소스에서 한 번도 만들지 않는 케이스도 응답으로 들어온다.
        var builder = SnapshotBuilder()
        builder.symbol("Event", kind: .enumType, attributes: [.codable])
        builder.symbol("Event.opened", name: "opened", kind: .enumCase, parent: "Event")
        builder.symbol("Plain", kind: .enumType)
        builder.symbol("Plain.one", name: "one", kind: .enumCase, parent: "Plain")
        let snapshot = builder.build()

        #expect(reasons(snapshot)["Event.opened"] == .codableEnumCase)
        #expect(reasons(snapshot)["Plain.one"] == nil)

        var disabled = RetentionOptions.default
        disabled.retainCodableProperties = false
        #expect(reasons(snapshot, options: disabled)["Event.opened"] == nil)
    }

    @Test("Git 이 무시한 컴파일 소스가 쓰는 선언은 그 근거로 보존한다")
    func declarationsUsedByIgnoredCompiledSourcesAreRetained() {
        var builder = SnapshotBuilder()
        builder.symbol("helper", kind: .function, attributes: [.referencedFromIgnoredSource])
        builder.symbol("unused", kind: .function)
        let retained = reasons(builder.build())
        #expect(retained["helper"] == .ignoredSourceReference)
        #expect(retained["unused"] == nil)
    }

    @Test("무시된 소스의 참조는 이미 근거가 있는 선언의 근거를 바꾸지 않는다")
    func ignoredSourceReferenceNeverReplacesAnExistingReason() {
        // 마지막 폴백이어야 한다. 앞서 판정하면 publicAPI 가 바뀌어 redundant-public 이, 진입점·테스트 루트가
        // 생산 루트로 바뀌어 다른 분석이 새 경고를 낸다. 근거가 없던 선언만 살려야 "새 판정은 없다"가 사실이 된다.
        var builder = SnapshotBuilder()
        builder.symbol("App", kind: .structType, attributes: [.entryPoint, .referencedFromIgnoredSource])
        builder.symbol("Generated", kind: .structType, attributes: [.implicit, .referencedFromIgnoredSource])
        builder.symbol("API", kind: .structType, accessibility: .publicLevel,
            attributes: [.referencedFromIgnoredSource])
        builder.symbol("Tests", kind: .classType, attributes: [.unitTest, .referencedFromIgnoredSource])
        var options = RetentionOptions.default
        options.retainPublic = true
        let retained = reasons(builder.build(), options: options)
        #expect(retained["App"] == .entryPoint)
        #expect(retained["Generated"] == .compilerSynthesized)
        #expect(retained["API"] == .publicAPI)
        #expect(retained["Tests"] == .xcTest)
    }

    @Test("Equatable 타입의 저장 프로퍼티를 보존하고 끌 수 있다")
    func equatablePropertiesAreRetained() {
        var builder = SnapshotBuilder()
        builder.symbol("Money", kind: .structType, attributes: [.equatable])
        builder.symbol("Money.cents", name: "cents", kind: .property, parent: "Money")
        builder.symbol("Money.compute", name: "compute", kind: .method, parent: "Money")
        let snapshot = builder.build()

        #expect(reasons(snapshot)["Money.cents"] == .equatableProperty)
        #expect(reasons(snapshot)["Money.compute"] == nil)

        var disabled = RetentionOptions.default
        disabled.retainEquatableProperties = false
        #expect(reasons(snapshot, options: disabled)["Money.cents"] == nil)
    }

    @Test("Hashable 타입의 저장 프로퍼티는 hashable 근거로 보존된다")
    func hashablePropertiesAreRetained() {
        var builder = SnapshotBuilder()
        builder.symbol("Key", kind: .structType, attributes: [.hashable])
        builder.symbol("Key.id", name: "id", kind: .property, parent: "Key")
        let snapshot = builder.build()

        #expect(reasons(snapshot)["Key.id"] == .hashableProperty)

        // Hashable 은 Equatable 을 상속하므로 Equatable 옵션만으로도 보존된다.
        var onlyEquatable = RetentionOptions.default
        onlyEquatable.retainHashableProperties = false
        #expect(reasons(snapshot, options: onlyEquatable)["Key.id"] == .equatableProperty)

        var bothOff = onlyEquatable
        bothOff.retainEquatableProperties = false
        #expect(reasons(snapshot, options: bothOff)["Key.id"] == nil)
    }

    @Test("클래스의 Equatable 준수는 저장 프로퍼티 보존 근거가 아니다")
    func classEquatableConformanceDoesNotRetainProperties() {
        // 클래스에서는 ==/hash(into:) 가 합성되지 않아 직접 구현이 프로퍼티를
        // 읽고 그 읽기가 인덱스에 남는다. Periphery 도 클래스를 제외한다.
        var builder = SnapshotBuilder()
        builder.symbol("C", kind: .classType, attributes: [.equatable, .hashable])
        builder.symbol("C.value", name: "value", kind: .property, parent: "C")
        #expect(reasons(builder.build())["C.value"] == nil)
    }

    @Test("익스텐션에 선언한 Equatable 준수도 저장 프로퍼티에 적용된다")
    func equatableDeclaredInAnExtensionRetainsProperties() {
        var builder = SnapshotBuilder()
        builder.symbol("Money", kind: .structType)
        builder.symbol("Money.cents", name: "cents", kind: .property, parent: "Money")
        builder.symbol("Money.ext", name: "Money", kind: .extensionDeclaration, attributes: [.equatable])
        builder.reference(from: "Money.ext", to: "Money", kind: .extends)

        #expect(reasons(builder.build())["Money.cents"] == .equatableProperty)
    }

    @Test("외부 선언을 오버라이드·준수하는 멤버는 보존하되 타입 자신은 보존하지 않는다")
    func externalRelationsRetainWitnessesButNotTypes() {
        // 그래프는 양쪽 끝이 모두 있는 간선만 남기므로, 외부로 향하는 관계는
        // 원본 스냅샷에서 읽어야 한다. 이 규칙이 없으면 viewDidLoad 가
        // 전부 미사용으로 보고된다.
        //
        // 다만 타입 자신에게 적용하면 "이 타입이 한 번이라도 만들어지는가" 를 묻지 않고
        // 살리게 된다. 아무도 그리지 않는 View 와 아무도 만들지 않는 Equatable 구조체가
        // 그래서 한 번도 보고되지 않았다. 실제 앱에서 그런 타입이 일곱 개 있었다.
        var builder = SnapshotBuilder()
        builder.symbol("viewDidLoad", kind: .method, attributes: [.overrideDeclaration])
        builder.symbol("Model", kind: .structType)
        builder.symbol("Model.encode", kind: .method, parent: "Model", attributes: [.overrideDeclaration])
        builder.reference(from: "viewDidLoad", to: "c:objc(cs)UIViewController(im)viewDidLoad", kind: .overrides)
        builder.reference(from: "Model.encode", to: "s:SE6encodeyyF", kind: .overrides)
        builder.reference(from: "Model", to: "s:SE", kind: .conformance)

        let retained = reasons(builder.build())
        #expect(retained["viewDidLoad"] == .externalOverride)
        #expect(retained["Model.encode"] == .externalOverride)
        #expect(retained["Model"] == nil)
    }

    @Test("익스텐션에 쓴 준수도 그 타입을 보존하지 않는다")
    func externalConformanceOnAnExtensionDoesNotRetainTheType() {
        // `extension X: View` 로 쓰면 준수가 익스텐션 노드에 붙는다. 그 노드를 보존하면
        // `extends` 간선이 타입을 되살려, 같은 코드의 두 표기가 반대 답을 낸다.
        var builder = SnapshotBuilder()
        builder.symbol("Card", kind: .structType)
        builder.symbol("Card.ext", kind: .extensionDeclaration)
        builder.reference(from: "Card.ext", to: "Card", kind: .extends)
        builder.reference(from: "Card.ext", to: "s:SwiftUI4ViewP", kind: .conformance)

        let retained = reasons(builder.build())
        #expect(retained["Card.ext"] == nil)
        #expect(retained["Card"] == nil)
    }

    @Test("내부 선언을 오버라이드하는 것만으로는 보존되지 않는다")
    func internalOverridesAreNotRetained() {
        var builder = SnapshotBuilder()
        builder.symbol("Base.run", name: "run", kind: .method)
        builder.symbol("Derived.run", name: "run", kind: .method, attributes: [.overrideDeclaration])
        builder.reference(from: "Derived.run", to: "Base.run", kind: .overrides)
        #expect(reasons(builder.build()).isEmpty)
    }

    @Test("동적 디스패치 관련 선언을 보존한다")
    func dynamicDeclarationsAreRetained() {
        var builder = SnapshotBuilder()
        builder.symbol("subscriptDynamic", kind: .subscriptDeclaration, attributes: [.dynamicMemberLookup])
        builder.symbol("replaced", kind: .function, attributes: [.dynamicReplacement])
        builder.symbol("dyn", kind: .method, attributes: [.dynamicDispatch])
        let retained = reasons(builder.build())
        #expect(retained.count == 3)
        #expect(retained.values.allSatisfy { $0 == .dynamicDispatch })
    }

    @Test("래퍼를 가진 인스턴스를 받는 정적 첨자를 규약 멤버로 보존한다")
    func enclosingInstanceSubscriptsAreWrapperRequirements() {
        // 클래스 프로퍼티에 붙은 래퍼는 컴파일러가 이 첨자로 읽고 쓰는데, 그 호출은 인덱스에 남지 않는다.
        var builder = SnapshotBuilder()
        builder.symbol("Wrapper", kind: .structType, attributes: [.propertyWrapper])
        builder.symbol("Wrapper.ext", name: "Wrapper", kind: .extensionDeclaration)
        builder.reference(from: "Wrapper.ext", to: "Wrapper", kind: .extends)
        builder.symbol("value", name: "subscript(_enclosingInstance:wrapped:storage:)",
            kind: .subscriptDeclaration, parent: "Wrapper")
        builder.symbol("projection", name: "subscript(_enclosingInstance:projected:storage:)",
            kind: .subscriptDeclaration, parent: "Wrapper.ext")
        // 소스가 직접 부르는 첨자와, 래퍼가 아닌 타입의 같은 이름은 규약이 아니다.
        builder.symbol("ordinary", name: "subscript(index:)", kind: .subscriptDeclaration, parent: "Wrapper")
        builder.symbol("Plain", kind: .structType)
        builder.symbol("plain", name: "subscript(_enclosingInstance:wrapped:storage:)",
            kind: .subscriptDeclaration, parent: "Plain")

        let retained = reasons(builder.build())
        #expect(retained["value"] == .propertyWrapperRequirement)
        #expect(retained["projection"] == .propertyWrapperRequirement)
        #expect(retained["ordinary"] == nil)
        #expect(retained["plain"] == nil)
    }

    @Test("@dynamicCallable 타입의 dynamicallyCall 을 보존한다")
    func dynamicallyCallIsRetainedOnDynamicCallableTypes() {
        // `callable(1)` 자리에는 값의 참조만 남고 메서드 호출은 남지 않는다.
        var builder = SnapshotBuilder()
        builder.symbol("Callable", kind: .structType, attributes: [.dynamicCallable])
        builder.symbol("arguments", name: "dynamicallyCall(withArguments:)", kind: .method, parent: "Callable")
        builder.symbol("Callable.ext", name: "Callable", kind: .extensionDeclaration)
        builder.reference(from: "Callable.ext", to: "Callable", kind: .extends)
        builder.symbol("keywords", name: "dynamicallyCall(withKeywordArguments:)", kind: .method,
            parent: "Callable.ext")
        builder.symbol("helper", name: "helper()", kind: .method, parent: "Callable")
        builder.symbol("Plain", kind: .structType)
        builder.symbol("plain", name: "dynamicallyCall(withArguments:)", kind: .method, parent: "Plain")

        let retained = reasons(builder.build())
        #expect(retained["arguments"] == .dynamicCallableRequirement)
        #expect(retained["keywords"] == .dynamicCallableRequirement)
        #expect(retained["helper"] == nil)
        #expect(retained["plain"] == nil)
        // 타입 자체는 그 표식만으로 살아나지 않는다.
        #expect(retained["Callable"] == nil)
    }

    @Test("별칭이나 프로젝트 프로토콜로 준수를 적은 키 열거형도 CodingKey 로 본다")
    func codingKeyConformanceIsFoundThroughTheIndex() {
        // 상속 절에는 `CodingKey` 라는 글자가 없다. 원시값 케이스로만 보면 소유 타입이 도달해야 살아나는데,
        // 합성 코딩은 `CodingKeys` 를 부르는 참조를 남기지 않아 살아 있는 Codable 타입의 키가 보고된다.
        var builder = SnapshotBuilder()
        builder.symbol("AliasKeys", kind: .enumType, attributes: [.rawRepresentable])
        builder.symbol("alias", kind: .enumCase, parent: "AliasKeys")
        builder.reference(from: "AliasKeys", to: "s:s9CodingKeyP", kind: .conformance)
        builder.symbol("ProjectKey", kind: .protocolType)
        builder.reference(from: "ProjectKey", to: "s:s9CodingKeyP", kind: .conformance)
        builder.symbol("ProjectKeys", kind: .enumType, attributes: [.rawRepresentable])
        builder.symbol("project", kind: .enumCase, parent: "ProjectKeys")
        builder.reference(from: "ProjectKeys", to: "ProjectKey", kind: .conformance)

        let retained = reasons(builder.build())
        #expect(retained["alias"] == .codingKey)
        #expect(retained["project"] == .codingKey)
    }

    @Test("무시 주석이 가장 우선한다")
    func ignoreCommentWinsOverEverything() {
        var builder = SnapshotBuilder()
        builder.symbol("Thing", kind: .structType, attributes: [.ignoreComment, .entryPoint])
        #expect(reasons(builder.build())["Thing"] == .ignoreComment)
    }

    @Test("설정의 이름/파일 보존 목록이 적용된다")
    func userConfiguredRetention() {
        var builder = SnapshotBuilder()
        builder.symbol("Container", kind: .classType, path: "/p/DI/Container.swift")
        builder.symbol("Other", kind: .structType, path: "/p/App/Other.swift")

        var byName = RetentionOptions.default
        byName.retainedNames = ["Contain*"]
        #expect(reasons(builder.build(), options: byName)["Container"] == .userConfigured)

        var byFile = RetentionOptions.default
        byFile.retainedFiles = ["**/DI/**"]
        let retained = reasons(builder.build(), options: byFile)
        #expect(retained["Container"] == .userConfigured)
        #expect(retained["Other"] == nil)
    }

    @Test("이름 보존은 실패 가능 이니셜라이저의 물음표 너머까지 맞는다")
    func retainedNamesMatchFailableInitializers() {
        // 인덱스는 `init?(rawValue:)` 로 온다. baseName 이 물음표를 남기면
        // `retained_names: ["init"]` 이 실패 가능 이니셜라이저를 놓치고,
        // 사용자가 살리려 쓴 규칙이 미사용 보고를 만든다.
        var builder = SnapshotBuilder()
        builder.symbol("init?(rawValue:)", name: "init?(rawValue:)", kind: .initializer)
        builder.symbol("init(from:)", name: "init(from:)", kind: .initializer)

        var options = RetentionOptions.default
        options.retainedNames = ["init"]
        let retained = reasons(builder.build(), options: options)
        #expect(retained["init?(rawValue:)"] == .userConfigured)
        #expect(retained["init(from:)"] == .userConfigured)
    }

    @Test("SwiftUI 프리뷰는 기본으로 보존되고 끌 수 있다")
    func previewRetention() {
        var builder = SnapshotBuilder()
        builder.symbol("HomePreview", kind: .structType, attributes: [.preview])
        let snapshot = builder.build()
        #expect(reasons(snapshot)["HomePreview"] == .preview)

        var disabled = RetentionOptions.default
        disabled.retainPreviews = false
        #expect(reasons(snapshot, options: disabled)["HomePreview"] == nil)
    }

    @Test("모든 보존 근거는 설명 문장을 가진다")
    func allReasonsHaveExplanations() {
        for reason in RetentionReason.allCases {
            #expect(!reason.explanation.isEmpty)
        }
    }
}

@Suite("보존 규칙의 경로 매칭")
struct RetentionPathMatchingTests {
    @Test("파일 보존 글롭은 프로젝트 상대 경로로도 맞는다")
    func retainedFilesMatchRelativePaths() {
        // 인덱스는 절대 경로를 주지만 설정에는 상대 경로를 쓴다.
        // 한쪽만 지원하면 같은 패턴이 설정 위치에 따라 다르게 동작한다.
        var builder = SnapshotBuilder()
        builder.symbol("Helper", kind: .structType, path: "/p/Sources/TestSupport/Helper.swift")
        let snapshot = builder.build()
        let graph = GraphBuilder(options: .init(level: .symbol)).build(from: snapshot)

        var options = RetentionOptions.default
        options.retainedFiles = ["Sources/TestSupport/**"]

        let withoutBase = RetentionPolicy(options: options).retainedNodes(in: graph, snapshot: snapshot)
        #expect(withoutBase["Helper"] == nil)

        let withBase = RetentionPolicy(options: options, basePath: "/p")
            .retainedNodes(in: graph, snapshot: snapshot)
        #expect(withBase["Helper"] == .userConfigured)
    }

    @Test("파일 보존 글롭이 프로젝트 루트의 조상 디렉터리에 걸리지 않는다")
    func retainedFilesDoNotMatchAncestorDirectories() {
        // 제외 글롭과 같은 실패다. 조상 디렉터리 이름 하나에 걸리면 프로젝트 전체가
        // 보존되어 `dead` 가 아무것도 보고하지 않고, 그 침묵이 초록불로 읽힌다.
        // 실제로 `retained_files: ["**/repro/**"]` 한 줄로 3건이 0건이 되는 것을 확인했다.
        var builder = SnapshotBuilder()
        builder.symbol("Helper", kind: .structType, path: "/work/repro/proj/Sources/Helper.swift")
        let snapshot = builder.build()
        let graph = GraphBuilder(options: .init(level: .symbol)).build(from: snapshot)

        var options = RetentionOptions.default
        options.retainedFiles = ["**/repro/**"]
        let retained = RetentionPolicy(options: options, basePath: "/work/repro/proj")
            .retainedNodes(in: graph, snapshot: snapshot)
        #expect(retained["Helper"] == nil)

        // 프로젝트 *안*의 경로는 그대로 보존된다.
        options.retainedFiles = ["Sources/**"]
        let inside = RetentionPolicy(options: options, basePath: "/work/repro/proj")
            .retainedNodes(in: graph, snapshot: snapshot)
        #expect(inside["Helper"] == .userConfigured)
    }
}

@Suite("런타임이 관리하는 저장소")
struct RuntimeManagedRetentionTests {
    private func reasons(_ snapshot: IndexSnapshot) -> [NodeID: RetentionReason] {
        let graph = GraphBuilder(options: .init(level: .symbol)).build(from: snapshot)
        return RetentionPolicy().retainedNodes(in: graph, snapshot: snapshot)
    }

    @Test("@NSManaged 프로퍼티를 보존한다")
    func nsManagedPropertyIsRetained() {
        // 값을 읽고 쓰는 주체가 컴파일된 코드가 아니라 Core Data 런타임이라
        // 인덱스에 참조가 남지 않는다.
        var builder = SnapshotBuilder()
        builder.symbol("Person", kind: .classType)
        builder.symbol(
            "Person.name", name: "name", kind: .property,
            parent: "Person", attributes: [.runtimeManaged]
        )
        #expect(reasons(builder.build())["Person.name"] == .runtimeManaged)
    }

    @Test("@Observable / @Model 타입의 저장 프로퍼티를 보존한다")
    func observableStoredPropertiesAreRetained() {
        var builder = SnapshotBuilder()
        builder.symbol("Store", kind: .classType, attributes: [.runtimeManaged])
        builder.symbol("Store.items", name: "items", kind: .property, parent: "Store")
        builder.symbol("Store.reload", name: "reload()", kind: .method, parent: "Store")

        let retained = reasons(builder.build())
        #expect(retained["Store.items"] == .runtimeManaged)
        // 메서드는 여전히 참조가 있어야 살아남는다.
        #expect(retained["Store.reload"] == nil)
    }

    @Test("프로퍼티 래퍼의 init(wrappedValue:)를 보존한다")
    func propertyWrapperInitializerIsRetained() {
        // 래퍼를 붙이는 자리에서 컴파일러가 부르는 초기화는 인덱스에 호출로 남지 않는다.
        var builder = SnapshotBuilder()
        builder.symbol("Clamped", kind: .structType, attributes: [.propertyWrapper])
        builder.symbol(
            "Clamped.init", name: "init(wrappedValue:)", kind: .initializer, parent: "Clamped"
        )
        #expect(reasons(builder.build())["Clamped.init"] == .propertyWrapperRequirement)
    }
}
