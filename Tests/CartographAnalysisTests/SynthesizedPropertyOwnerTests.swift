import CartographAnalysis
import CartographCore
import CartographTestSupport
import Testing

@Suite("합성 프로퍼티 보존의 소유 타입 조건")
struct SynthesizedPropertyOwnerTests {
    private func analyze(_ snapshot: IndexSnapshot) -> UnusedCodeReport {
        let graph = GraphBuilder(options: .init(level: .symbol)).build(from: snapshot)
        return ReachabilityAnalyzer(policy: RetentionPolicy()).analyze(graph: graph, snapshot: snapshot)
    }

    private func nested(_ attribute: SymbolAttribute, live: Bool, inExtension: Bool = false) -> IndexSnapshot {
        var builder = SnapshotBuilder()
        builder.symbol("App", kind: .structType, attributes: [.entryPoint])
        builder.symbol("Outer", kind: .classType)
        builder.symbol("State", kind: .structType, parent: "Outer", attributes: inExtension ? [] : [attribute])
        builder.symbol("value", kind: .property, parent: "State")
        if inExtension {
            builder.symbol("Ext", kind: .extensionDeclaration, attributes: [attribute])
            builder.reference(from: "Ext", to: "State", kind: .extends)
        }
        if live {
            // 실제 Nested.Type 사용은 타입 이름의 두 구성요소에 compiler 참조를 남긴다.
            builder.reference(from: "App", to: "Outer", kind: .reference)
            builder.reference(from: "App", to: "State", kind: .reference)
        }
        return builder.build()
    }

    @Test("죽은 중첩 Equatable·Hashable 프로퍼티는 바깥 타입을 보존하지 않는다")
    func deadNestedOwnersStayUnreachable() {
        for attribute in [SymbolAttribute.equatable, .hashable] {
            for inExtension in [false, true] {
                let report = analyze(nested(attribute, live: false, inExtension: inExtension))
                #expect(report.unused.map(\.name) == ["Outer"])
                #expect(report.retentions["value"] == nil)
                #expect(report.inheritedRetentions["Outer"] == nil)
            }
        }
    }

    @Test("실제로 도달한 소유 타입의 합성 프로퍼티와 중첩 타입은 보존한다")
    func liveNestedOwnersPreserveSynthesizedProperties() {
        for attribute in [SymbolAttribute.equatable, .hashable] {
            for inExtension in [false, true] {
                let report = analyze(nested(attribute, live: true, inExtension: inExtension))
                #expect(report.unused.isEmpty)
                #expect(report.retentions["value"] == (attribute == .hashable ? .hashableProperty : .equatableProperty))
            }
        }
    }

    @Test("일반 중첩 타입도 같은 죽은 바깥 타입 한 건으로 보고한다")
    func plainNestedOwnerIsNegativeControl() {
        var builder = SnapshotBuilder()
        builder.symbol("Outer", kind: .classType)
        builder.symbol("State", kind: .structType, parent: "Outer")
        builder.symbol("value", kind: .property, parent: "State")
        #expect(analyze(builder.build()).unused.map(\.name) == ["Outer"])
    }

    @Test("쓰이지 않는 Codable 열거형은 자기 케이스 때문에 살아남지 않는다")
    func unusedCodableEnumIsReportedWhileALiveOneKeepsItsCases() {
        // 케이스 보존은 합성 디코딩을 근거로 한다. 그 열거형을 아무도 디코딩하지 않으면 근거가 없다.
        for live in [false, true] {
            var builder = SnapshotBuilder()
            builder.symbol("App", kind: .structType, attributes: [.entryPoint])
            builder.symbol("Event", kind: .enumType, attributes: [.codable])
            builder.symbol("Event.opened", name: "opened", kind: .enumCase, parent: "Event")
            if live { builder.reference(from: "App", to: "Event", kind: .reference) }
            let report = analyze(builder.build())
            if live {
                #expect(report.unused.isEmpty)
                #expect(report.retentions["Event.opened"] == .codableEnumCase)
            } else {
                #expect(report.unused.map(\.name) == ["Event"])
                #expect(report.retentions["Event.opened"] == nil)
            }
        }
    }

    @Test("쓰이지 않는 원시값·CaseIterable 열거형은 자기 케이스 때문에 살아남지 않는다",
        arguments: [(SymbolAttribute.rawRepresentable, RetentionReason.rawRepresentableEnumCase),
                    (.caseIterable, .caseIterableEnumCase)])
    func enumCasesNeedAReachableEnum(attribute: SymbolAttribute, reason: RetentionReason) {
        // `init(rawValue:)` 와 `allCases` 는 그 열거형을 이름으로 부르는 코드가 있어야 케이스를 만든다.
        for live in [false, true] {
            var builder = SnapshotBuilder()
            builder.symbol("App", kind: .structType, attributes: [.entryPoint])
            builder.symbol("Outer", kind: .structType)
            builder.symbol("Status", kind: .enumType, parent: "Outer", attributes: [attribute])
            builder.symbol("active", kind: .enumCase, parent: "Status")
            if live {
                builder.reference(from: "App", to: "Outer", kind: .reference)
                builder.reference(from: "App", to: "Status", kind: .reference)
            }
            let report = analyze(builder.build())
            #expect(report.unused.map(\.name) == (live ? [] : ["Outer"]))
            #expect(report.retentions["active"] == (live ? reason : nil))
        }
    }

    @Test("이름으로 부른 케이스 하나가 원시값 열거형과 나머지 케이스를 함께 살린다")
    func referencedCaseKeepsTheWholeRawValueEnum() {
        // `take(.on)` 의 `take` 를 선언한 파일을 분석에서 뺐다면 열거형 이름을 부르는 참조가 남지 않는다.
        var builder = SnapshotBuilder()
        builder.symbol("App", kind: .structType, attributes: [.entryPoint])
        builder.symbol("Status", kind: .enumType, attributes: [.rawRepresentable])
        builder.symbol("on", kind: .enumCase, parent: "Status")
        builder.symbol("off", kind: .enumCase, parent: "Status")
        builder.reference(from: "App", to: "on", kind: .reference)
        #expect(analyze(builder.build()).unused.isEmpty)
    }

    /// 무시된 생성 소스가 쓰는 선언은 간선 없이 표식으로만 들어온다.
    private func markedEnum(_ attribute: SymbolAttribute, usedByIgnoredSource: Bool) -> IndexSnapshot {
        var builder = SnapshotBuilder()
        builder.symbol("App", kind: .structType, attributes: [.entryPoint])
        builder.symbol("Mode", kind: .enumType, attributes: [attribute])
        builder.symbol("fast", kind: .enumCase, parent: "Mode",
            attributes: usedByIgnoredSource ? [.referencedFromIgnoredSource] : [])
        builder.symbol("slow", kind: .enumCase, parent: "Mode")
        return builder.build()
    }

    @Test("무시된 소스가 케이스 하나를 이름으로 부르면 간선이 없어도 열거형과 나머지 케이스를 살린다",
        arguments: [(SymbolAttribute.rawRepresentable, RetentionReason.rawRepresentableEnumCase),
                    (.caseIterable, .caseIterableEnumCase), (.codable, .codableEnumCase)])
    func caseUsedOnlyByIgnoredSourceKeepsItsEnum(attribute: SymbolAttribute, reason: RetentionReason) {
        // `extension Mode { static var selected: Self { .fast } }` 를 .gitignore 한 파일이 선언한다. 열거형을 지우면
        // 함께 컴파일되는 그 파일이 깨진다. 익스텐션은 사용으로 세지 않으므로 표식은 케이스에만 있다.
        let report = analyze(markedEnum(attribute, usedByIgnoredSource: true))
        #expect(report.unused.isEmpty)
        #expect(report.retentions["fast"] == .ignoredSourceReference)
        #expect(report.retentions["slow"] == reason)
        #expect(report.inheritedRetentions["Mode"]?.reason == .ignoredSourceReference)
        #expect(report.inheritedRetentions["Mode"]?.member == "fast")

        // 표식이 없으면 같은 열거형을 보고한다. 위 결과가 케이스 근거에서 온 것이 아니다.
        let control = analyze(markedEnum(attribute, usedByIgnoredSource: false))
        #expect(control.unused.map(\.name) == ["Mode"])
    }

    @Test("무시된 소스가 직접 읽는 합성 프로퍼티와 외부 증인도 소유 타입을 살린다")
    func conditionalMembersUsedByIgnoredSourceKeepTheirOwner() {
        for attribute in [SymbolAttribute.equatable, .hashable] {
            var builder = SnapshotBuilder()
            builder.symbol("App", kind: .structType, attributes: [.entryPoint])
            builder.symbol("State", kind: .structType, attributes: [attribute])
            builder.symbol("value", kind: .property, parent: "State", attributes: [.referencedFromIgnoredSource])
            let report = analyze(builder.build())
            #expect(report.unused.isEmpty)
            #expect(report.retentions["value"] == .ignoredSourceReference)
        }
        var builder = SnapshotBuilder()
        builder.symbol("App", kind: .structType, attributes: [.entryPoint])
        builder.symbol("Screen", kind: .structType)
        builder.symbol("body", kind: .property, parent: "Screen", attributes: [.referencedFromIgnoredSource])
        builder.reference(from: "body", to: "external.body", kind: .overrides)
        let report = analyze(builder.build())
        #expect(report.unused.isEmpty)
        #expect(report.retentions["body"] == .ignoredSourceReference)
    }

    /// `@dynamicCallable` 타입 하나와, 규약 메서드·이름만 같은 멤버들.
    private func dynamicCallable(live: Bool, inExtension: Bool = false) -> IndexSnapshot {
        var builder = SnapshotBuilder()
        builder.symbol("App", kind: .structType, attributes: [.entryPoint])
        builder.symbol("Callable", kind: .structType, attributes: [.dynamicCallable])
        if inExtension {
            builder.symbol("Ext", kind: .extensionDeclaration)
            builder.reference(from: "Ext", to: "Callable", kind: .extends)
        }
        let parent = inExtension ? "Ext" : "Callable"
        builder.symbol("s:4Main8CallableV15dynamicallyCall13withArgumentsSiSaySiG_tF",
            name: "dynamicallyCall(withArguments:)", kind: .method, parent: parent)
        builder.symbol("s:4Main8CallableV15dynamicallyCall20withKeywordArgumentsSiSaySiG_tF",
            name: "dynamicallyCall(withKeywordArguments:)", kind: .method, parent: parent)
        builder.symbol("s:4Main8CallableV15dynamicallyCall13withArgumentsSiSaySiG_tFZ",
            name: "dynamicallyCall(withArguments:)", kind: .method, parent: parent)
        builder.symbol("s:4Main8CallableV15dynamicallyCallyySSF",
            name: "dynamicallyCall(_:)", kind: .method, parent: parent)
        builder.symbol("s:4Main8CallableV15dynamicallyCallSSvp",
            name: "dynamicallyCall", kind: .property, parent: parent)
        builder.symbol("helper", name: "helper()", kind: .function)
        builder.reference(from: "s:4Main8CallableV15dynamicallyCall13withArgumentsSiSaySiG_tF", to: "helper",
            kind: .call)
        if live { builder.reference(from: "App", to: "Callable", kind: .reference) }
        return builder.build()
    }

    @Test("쓰이는 @dynamicCallable 타입은 규약 메서드만 살고 이름이 같은 다른 멤버는 보고한다",
        arguments: [false, true])
    func liveDynamicCallableKeepsOnlyTheContractMethods(inExtension: Bool) {
        let report = analyze(dynamicCallable(live: true, inExtension: inExtension))
        #expect(Set(report.unused.compactMap(\.usr)) == [
            "s:4Main8CallableV15dynamicallyCall13withArgumentsSiSaySiG_tFZ",
            "s:4Main8CallableV15dynamicallyCallyySSF",
            "s:4Main8CallableV15dynamicallyCallSSvp",
        ])
        #expect(report.retentions["s:4Main8CallableV15dynamicallyCall13withArgumentsSiSaySiG_tF"]
            == .dynamicCallableRequirement)
        #expect(report.retentions["s:4Main8CallableV15dynamicallyCall20withKeywordArgumentsSiSaySiG_tF"]
            == .dynamicCallableRequirement)
    }

    @Test("쓰이지 않는 @dynamicCallable 타입은 자기 규약 메서드 때문에 살아남지 않는다", arguments: [false, true])
    func unusedDynamicCallableIsReported(inExtension: Bool) {
        // 값을 만드는 코드가 없으면 그 값을 부르는 자리도 없다. 메서드가 부르는 도우미도 함께 죽는다.
        let report = analyze(dynamicCallable(live: false, inExtension: inExtension))
        #expect(report.unused.map(\.name) == ["Callable", "helper()"])
        #expect(report.retentions.keys.allSatisfy { $0 == "App" })
        #expect(report.inheritedRetentions["Callable"] == nil)
    }

    private static let positional = "dynamicallyCall(withArguments:)"
    private static let keyword = "dynamicallyCall(withKeywordArguments:)"

    @Test("상위 클래스에서 물려받은 @dynamicCallable 도 하위 클래스가 더한 규약 메서드를 지킨다",
        arguments: [false, true])
    func inheritedDynamicCallableKeepsMethodsAddedBySubclasses(live: Bool) {
        // 하위 클래스가 다른 레이블로 더한 메서드에는 오버라이드 관계도 호출 간선도 없다. 상속 관계뿐이다.
        var builder = SnapshotBuilder()
        builder.symbol("App", kind: .structType, attributes: [.entryPoint])
        builder.symbol("Command", kind: .classType, attributes: [.dynamicCallable])
        builder.symbol("Command.call", name: Self.positional, kind: .method, parent: "Command")
        builder.symbol("Middle", kind: .classType)
        builder.reference(from: "Middle", to: "Command", kind: .inheritance)
        builder.symbol("Named", kind: .classType, parent: "Command")
        builder.reference(from: "Named", to: "Middle", kind: .inheritance)
        builder.symbol("Named.call", name: Self.keyword, kind: .method, parent: "Named")
        builder.symbol("Named.unused", name: "unused()", kind: .method, parent: "Named")
        builder.symbol("Named.same", name: "dynamicallyCall(_:)", kind: .method, parent: "Named")
        // 부를 수 있는 타입 안에 있을 뿐 상속하지 않는다. 표식이 포함 관계로 번지면 침묵한다.
        builder.symbol("Nested", kind: .classType, parent: "Command")
        builder.symbol("Nested.call", name: Self.keyword, kind: .method, parent: "Nested")
        builder.reference(from: "App", to: "Command", kind: .reference)
        builder.reference(from: "App", to: "Nested", kind: .reference)
        if live { builder.reference(from: "App", to: "Named", kind: .reference) }

        let report = analyze(builder.build())
        let named = live ? ["Named.same", "Named.unused"] : ["Middle", "Named"]
        #expect(Set(report.unused.compactMap(\.usr)) == Set(named + ["Nested.call"]))
        #expect(report.retentions["Named.call"] == (live ? .dynamicCallableRequirement : nil))
        #expect(report.inheritedRetentions["Named"] == nil)
    }

    @Test("준수하는 프로토콜에 적힌 @dynamicCallable 도 요구사항에 없는 규약 메서드를 지킨다")
    func protocolDynamicCallableKeepsMethodsAddedByConformers() {
        var builder = SnapshotBuilder()
        builder.symbol("App", kind: .structType, attributes: [.entryPoint])
        builder.symbol("Callable", kind: .protocolType, attributes: [.dynamicCallable])
        builder.symbol("Refined", kind: .protocolType)
        builder.reference(from: "Refined", to: "Callable", kind: .conformance)
        for type in ["Direct", "ThroughExtension", "Unrelated"] {
            builder.symbol(type, kind: .structType)
            builder.symbol("\(type).call", name: Self.keyword, kind: .method, parent: type)
            builder.reference(from: "App", to: type, kind: .reference)
        }
        builder.reference(from: "Direct", to: "Callable", kind: .conformance)
        builder.symbol("Ext", name: "ThroughExtension", kind: .extensionDeclaration)
        builder.reference(from: "Ext", to: "ThroughExtension", kind: .extends)
        builder.reference(from: "Ext", to: "Refined", kind: .conformance)
        builder.reference(from: "App", to: "Refined", kind: .reference)

        let report = analyze(builder.build())
        #expect(report.unused.compactMap(\.usr) == ["Unrelated.call"])
        #expect(report.retentions["Direct.call"] == .dynamicCallableRequirement)
        #expect(report.retentions["ThroughExtension.call"] == .dynamicCallableRequirement)
    }

    /// `protocol Lending {}` 의 익스텐션이 규약 메서드를 주고, `@dynamicCallable struct Sum` 이 그것을 준수한다.
    ///
    /// 프로토콜을 이름으로 가리키는 코드는 없다. 값을 부르는 `sum(2, 3)` 은 인덱스에 `Sum` 의 참조만 남긴다.
    private enum Conformance { case inExtension, onType, throughRefinement }

    private func lending(_ conformance: Conformance, usesSum: Bool) -> IndexSnapshot {
        var builder = SnapshotBuilder()
        builder.symbol("App", kind: .structType, attributes: [.entryPoint])
        builder.symbol("Lending", kind: .protocolType)
        builder.symbol("LendingExt", name: "Lending", kind: .extensionDeclaration)
        builder.reference(from: "LendingExt", to: "Lending", kind: .extends)
        builder.symbol("Lending.call", name: Self.positional, kind: .method, parent: "LendingExt")
        // 규약 메서드가 부르는 선언. 메서드가 살아야만 닿는다.
        builder.symbol("total", kind: .function)
        builder.reference(from: "Lending.call", to: "total", kind: .call)
        // 준수하는 타입이 없는 프로토콜과 익스텐션에만 적은 다른 준수는 이 경로와 무관하다.
        builder.symbol("Marker", kind: .protocolType)
        builder.symbol("MarkerExt", name: "Sum", kind: .extensionDeclaration)
        builder.reference(from: "MarkerExt", to: "Sum", kind: .extends)
        builder.reference(from: "MarkerExt", to: "Marker", kind: .conformance)
        builder.symbol("Sum", kind: .structType, attributes: [.dynamicCallable])
        switch conformance {
        case .onType:
            builder.reference(from: "Sum", to: "Lending", kind: .conformance)
        case .inExtension, .throughRefinement:
            builder.symbol("SumExt", name: "Sum", kind: .extensionDeclaration)
            builder.reference(from: "SumExt", to: "Sum", kind: .extends)
            if conformance == .throughRefinement {
                builder.symbol("Refined", kind: .protocolType)
                builder.reference(from: "Refined", to: "Lending", kind: .conformance)
            }
            builder.reference(from: "SumExt", to: conformance == .throughRefinement ? "Refined" : "Lending", kind: .conformance)
        }
        if usesSum { builder.reference(from: "App", to: "Sum", kind: .reference) }
        return builder.build()
    }

    @Test("익스텐션에 적은 준수로 얻은 규약 메서드도 타입이 살면 프로토콜과 함께 지킨다")
    func conformanceInAnExtensionKeepsTheDefaultDynamicCall() {
        let snapshot = lending(.inExtension, usesSum: true)
        let graph = GraphBuilder(options: .init(level: .symbol)).build(from: snapshot)
        let report = ReachabilityAnalyzer(policy: RetentionPolicy()).analyze(graph: graph, snapshot: snapshot)
        // 증인을 주지 않는 `Marker` 준수는 지금처럼 보고한다.
        #expect(report.unused.compactMap(\.usr) == ["Marker"])
        #expect(report.retentions["Lending.call"] == .dynamicCallableRequirement)
        // 프로토콜은 타입을 확장한 실제 준수 익스텐션을 거쳐 닿는다.
        #expect(report.explain("Lending", in: graph) == .reachable(path: ["App", "Sum", "SumExt", "Lending"]))
        #expect(report.explain("total", in: graph) == .reachable(path: ["App", "Sum", "SumExt", "Lending", "Lending.call", "total"]))

        let refined = lending(.throughRefinement, usesSum: true)
        let refinedGraph = GraphBuilder(options: .init(level: .symbol)).build(from: refined)
        let refinedReport = ReachabilityAnalyzer(policy: RetentionPolicy()).analyze(graph: refinedGraph, snapshot: refined)
        #expect(refinedReport.unused.compactMap(\.usr) == ["Marker"])
        #expect(refinedReport.retentions["Lending.call"] == .dynamicCallableRequirement)
        #expect(refinedReport.explain("Lending", in: refinedGraph)
            == .reachable(path: ["App", "Sum", "SumExt", "Refined", "Lending"]))
    }

    @Test("타입에 직접 적은 준수는 지금처럼 프로토콜과 규약 메서드를 지킨다")
    func conformanceOnTheTypeKeepsTheDefaultDynamicCall() {
        let snapshot = lending(.onType, usesSum: true)
        let graph = GraphBuilder(options: .init(level: .symbol)).build(from: snapshot)
        let report = ReachabilityAnalyzer(policy: RetentionPolicy()).analyze(graph: graph, snapshot: snapshot)
        #expect(report.unused.compactMap(\.usr) == ["Marker"])
        #expect(report.retentions["Lending.call"] == .dynamicCallableRequirement)
        #expect(report.explain("Lending", in: graph) == .reachable(path: ["App", "Sum", "Lending"]))
    }

    @Test("아무도 쓰지 않는 타입의 준수는 프로토콜도 규약 메서드도 살리지 않는다",
        arguments: [Conformance.inExtension, .onType, .throughRefinement])
    private func unusedConformersKeepNothing(conformance: Conformance) {
        let report = analyze(lending(conformance, usesSum: false))
        let refined = conformance == .throughRefinement ? ["Refined"] : []
        #expect(Set(report.unused.compactMap(\.usr)) == Set(["Lending", "Marker", "Sum", "total"] + refined))
        #expect(report.retentions["Lending.call"] == nil)
        #expect(report.inheritedRetentions["Lending"] == nil)
    }

    /// `Lending` 의 익스텐션이 규약 메서드를 주고 그 메서드가 `total` 을 부른다.
    private func lendingProtocol(attributes: Set<SymbolAttribute> = []) -> SnapshotBuilder {
        var builder = SnapshotBuilder()
        builder.symbol("App", kind: .structType, attributes: [.entryPoint])
        builder.symbol("Lending", kind: .protocolType, attributes: attributes)
        builder.symbol("LendingExt", name: "Lending", kind: .extensionDeclaration)
        builder.reference(from: "LendingExt", to: "Lending", kind: .extends)
        builder.symbol("Lending.call", name: Self.positional, kind: .method, parent: "LendingExt")
        builder.symbol("total", kind: .function)
        builder.reference(from: "Lending.call", to: "total", kind: .call)
        return builder
    }

    /// 타입을 확장하며 프로토콜들을 준수하는 익스텐션 하나.
    private func conform(_ type: String, to protocols: [String], in name: String, _ builder: inout SnapshotBuilder) {
        builder.symbol(name, name: type, kind: .extensionDeclaration)
        builder.reference(from: name, to: type, kind: .extends)
        for conformed in protocols { builder.reference(from: name, to: conformed, kind: .conformance) }
    }

    @Test("증인을 주는 준수와 한 익스텐션에 적은 무관한 준수는 살리지 않는다", arguments: [false, true], [false, true])
    func unrelatedConformanceInTheSameExtensionStaysUnused(sharesExtension: Bool, referencesLending: Bool) {
        // `extension Sum: Lending, Marker {}` 와, 둘로 나눈 `extension Sum: Lending {}`·`extension Sum: Marker {}`.
        var builder = lendingProtocol()
        builder.symbol("Marker", kind: .protocolType)
        builder.symbol("Sum", kind: .structType, attributes: [.dynamicCallable])
        conform("Sum", to: sharesExtension ? ["Lending", "Marker"] : ["Lending"], in: "SumExt", &builder)
        if !sharesExtension { conform("Sum", to: ["Marker"], in: "MarkerExt", &builder) }
        builder.reference(from: "App", to: "Sum", kind: .reference)
        // `print(Lending.self)` 처럼 프로토콜을 직접 가리키는 코드가 있어도 `Marker` 의 답은 같다.
        if referencesLending { builder.reference(from: "App", to: "Lending", kind: .reference) }
        let snapshot = builder.build()
        let graph = GraphBuilder(options: .init(level: .symbol)).build(from: snapshot)
        let report = ReachabilityAnalyzer(policy: RetentionPolicy()).analyze(graph: graph, snapshot: snapshot)

        #expect(report.unused.compactMap(\.usr) == ["Marker"])
        #expect(report.explain("Marker", in: graph) == .unreachable)
        #expect(report.retentions["Lending.call"] == .dynamicCallableRequirement)
        #expect(report.explain("total", in: graph) != .unreachable)
        // 준수를 적은 익스텐션은 프로토콜을 누가 가리키든 타입과 함께 산다.
        #expect(report.explain("SumExt", in: graph) == .reachable(path: ["App", "Sum", "SumExt"]))
        if !referencesLending {
            #expect(report.explain("Lending", in: graph) == .reachable(path: ["App", "Sum", "SumExt", "Lending"]))
        }
    }

    @Test("준수 하나만 따라간 익스텐션에 다른 근거로 닿으면 나머지 준수도 따라간다")
    func extensionReachedOnItsOwnIsExpanded() {
        var builder = lendingProtocol()
        builder.symbol("Marker", kind: .protocolType)
        builder.symbol("Sum", kind: .structType, attributes: [.dynamicCallable])
        conform("Sum", to: ["Lending", "Marker"], in: "SumExt", &builder)
        builder.reference(from: "App", to: "Sum", kind: .reference)
        // 규약 메서드가 살아난 뒤에야 닿는 참조다. 익스텐션은 그 전에 `Lending` 준수만 따라간 상태다.
        builder.reference(from: "total", to: "SumExt", kind: .reference)
        let snapshot = builder.build()
        let graph = GraphBuilder(options: .init(level: .symbol)).build(from: snapshot)
        let report = ReachabilityAnalyzer(policy: RetentionPolicy()).analyze(graph: graph, snapshot: snapshot)

        #expect(report.unused.isEmpty)
        // 먼저 적은 경로를 지킨다. 뒤에 닿은 쪽으로 덮어쓰면 `Lending` 의 경로가 익스텐션을 거쳐 제자리로 돈다.
        #expect(report.explain("Marker", in: graph) == .reachable(path: ["App", "Sum", "SumExt", "Marker"]))
        #expect(report.explain("Lending", in: graph) == .reachable(path: ["App", "Sum", "SumExt", "Lending"]))
    }

    @Test("값을 부를 수 없는 준수자만 살아 있으면 프로토콜도 규약 메서드도 살리지 않는다")
    func plainConformersDoNotKeepTheDefaultDynamicCall() {
        // `@dynamicCallable struct Idle` 과 평범한 `struct Active` 가 저마다 익스텐션에서 `Lending` 을 준수한다.
        func report(uses types: [String], lending attributes: Set<SymbolAttribute> = []) -> UnusedCodeReport {
            var builder = lendingProtocol(attributes: attributes)
            builder.symbol("Idle", kind: .structType, attributes: [.dynamicCallable])
            builder.symbol("Active", kind: .structType)
            conform("Idle", to: ["Lending"], in: "IdleExt", &builder)
            conform("Active", to: ["Lending"], in: "ActiveExt", &builder)
            for type in types { builder.reference(from: "App", to: type, kind: .reference) }
            return analyze(builder.build())
        }
        // 컴파일러가 `dynamicallyCall` 을 찾는 것은 `Idle` 의 값을 부를 때뿐이다. 아무도 `Idle` 을 만들지 않는다.
        let plain = report(uses: ["Active"])
        #expect(Set(plain.unused.compactMap(\.usr)) == ["Idle", "Lending", "total"])
        #expect(plain.retentions["Lending.call"] == nil)

        let callable = report(uses: ["Idle"])
        #expect(callable.unused.compactMap(\.usr) == ["Active"])
        #expect(callable.retentions["Lending.call"] == .dynamicCallableRequirement)

        // 프로토콜에 속성을 적었으면 준수자 모두가 부를 수 있는 타입이다.
        let inherited = report(uses: ["Active"], lending: [.dynamicCallable])
        #expect(inherited.unused.compactMap(\.usr) == ["Idle"])
        #expect(inherited.retentions["Lending.call"] == .dynamicCallableRequirement)
    }

    @Test("상위 클래스가 익스텐션에서 준수한 프로토콜의 규약 메서드도 값을 부를 수 있는 하위 클래스가 살면 지킨다")
    func callableSubclassKeepsTheDefaultDynamicCallOfItsSuperclass() {
        // `class Base {}`, `extension Base: Lending {}`, `@dynamicCallable final class Sum: Base {}`.
        // `ancestors` 는 `Sum` 에서 `Base` 까지의 상위 클래스들이다.
        func analyzed(uses types: [String], ancestors: [String] = ["Base"]) -> (UnusedCodeReport, CodeGraph) {
            var builder = lendingProtocol()
            builder.symbol("Sum", kind: .classType, attributes: [.dynamicCallable])
            for (subclass, superclass) in zip(["Sum"] + ancestors, ancestors) {
                builder.symbol(superclass, kind: .classType)
                builder.reference(from: subclass, to: superclass, kind: .inheritance)
            }
            conform("Base", to: ["Lending"], in: "BaseExt", &builder)
            for type in types { builder.reference(from: "App", to: type, kind: .reference) }
            let snapshot = builder.build()
            let graph = GraphBuilder(options: .init(level: .symbol)).build(from: snapshot)
            return (ReachabilityAnalyzer(policy: RetentionPolicy()).analyze(graph: graph, snapshot: snapshot), graph)
        }
        let (report, graph) = analyzed(uses: ["Sum"])
        #expect(report.unused.isEmpty)
        #expect(report.retentions["Lending.call"] == .dynamicCallableRequirement)
        // 값을 부르는 `Sum` 에서 준수를 적은 상위 클래스의 익스텐션을 거친다.
        #expect(report.explain("Lending", in: graph) == .reachable(path: ["App", "Sum", "Base", "BaseExt", "Lending"]))
        #expect(report.explain("total", in: graph)
            == .reachable(path: ["App", "Sum", "Base", "BaseExt", "Lending", "Lending.call", "total"]))

        // 상위 클래스가 `Sum` 보다 늦게 살아나도 같은 경로다.
        let (distant, distantGraph) = analyzed(uses: ["Sum"], ancestors: ["Middle", "Upper", "Base"])
        #expect(distant.unused.isEmpty)
        #expect(distant.explain("Lending", in: distantGraph)
            == .reachable(path: ["App", "Sum", "Middle", "Upper", "Base", "BaseExt", "Lending"]))

        // `Base()` 만 만들면 컴파일러가 `dynamicallyCall` 을 찾을 값이 없다.
        let (plain, _) = analyzed(uses: ["Base"])
        #expect(Set(plain.unused.compactMap(\.usr)) == ["Sum", "Lending", "total"])
        #expect(plain.retentions["Lending.call"] == nil)

        // 둘 다 쓰면 `Base` 가 먼저 살아 있어도 `Sum` 이 살아날 때 따라간다.
        let (both, bothGraph) = analyzed(uses: ["Base", "Sum"])
        #expect(both.unused.isEmpty)
        #expect(both.explain("Lending", in: bothGraph) == .reachable(path: ["App", "Base", "BaseExt", "Lending"]))
    }

    @Test("@dynamicCallable 타입이 물려받은 규약 메서드는 속성 없는 조상에 있어도 지킨다")
    func dynamicCallableKeepsMethodsInheritedFromPlainAncestors() {
        var builder = SnapshotBuilder()
        builder.symbol("App", kind: .structType, attributes: [.entryPoint])
        builder.symbol("Base", kind: .classType)
        builder.symbol("Base.call", name: Self.positional, kind: .method, parent: "Base")
        builder.symbol("Default", kind: .protocolType)
        builder.symbol("Ext", name: "Default", kind: .extensionDeclaration)
        builder.reference(from: "Ext", to: "Default", kind: .extends)
        builder.symbol("Default.call", name: Self.positional, kind: .method, parent: "Ext")
        builder.symbol("Callable", kind: .classType, attributes: [.dynamicCallable])
        builder.reference(from: "Callable", to: "Base", kind: .inheritance)
        builder.reference(from: "Callable", to: "Default", kind: .conformance)
        // 같은 조상의 다른 자손은 부를 수 없다. 거기 더한 메서드는 소스가 직접 불러야 한다.
        builder.symbol("Sibling", kind: .classType)
        builder.reference(from: "Sibling", to: "Base", kind: .inheritance)
        builder.symbol("Sibling.call", name: Self.keyword, kind: .method, parent: "Sibling")
        builder.reference(from: "App", to: "Callable", kind: .reference)
        builder.reference(from: "App", to: "Sibling", kind: .reference)

        let report = analyze(builder.build())
        #expect(report.unused.compactMap(\.usr) == ["Sibling.call"])
        #expect(report.retentions["Base.call"] == .dynamicCallableRequirement)
        #expect(report.retentions["Default.call"] == .dynamicCallableRequirement)
    }

    @Test("상속 간선을 걸러도 물려받은 @dynamicCallable 을 알아본다")
    func inheritedDynamicCallableIgnoresEdgeFilters() {
        var builder = SnapshotBuilder()
        builder.symbol("Command", kind: .classType, attributes: [.dynamicCallable])
        builder.symbol("Named", kind: .classType)
        builder.reference(from: "Named", to: "Command", kind: .inheritance)
        builder.symbol("Named.call", name: Self.keyword, kind: .method, parent: "Named")
        let snapshot = builder.build()
        let graph = GraphBuilder(options: .init(level: .symbol, edgeKinds: [.call, .reference, .member]))
            .build(from: snapshot)
        #expect(RetentionPolicy().retainedNodes(in: graph, snapshot: snapshot)["Named.call"]
            == .dynamicCallableRequirement)
        #expect(RetentionPolicy().reviewReasons(in: graph, snapshot: snapshot)["Named.call"]
            == [.dynamicCallableRequirement])
    }

    @Test("CodingKeys 는 소유 타입을 부르는 참조가 없어도 보고하지 않는다")
    func codingKeysStayUnconditional() {
        // 합성 코딩은 `CodingKeys` 를 참조로 남기지 않는다. 케이스를 조건부로 바꾸면 그 소유자인 열거형이
        // 살아 있는 Codable 타입 안에서 죽은 선언으로 보고된다.
        #expect(!RetentionReason.codingKey.needsReachableOwner)
        #expect(RetentionReason.codingKey.retainsContainingType)
        var builder = SnapshotBuilder()
        builder.symbol("App", kind: .structType, attributes: [.entryPoint])
        builder.symbol("User", kind: .structType, attributes: [.codable])
        builder.symbol("CodingKeys", kind: .enumType, parent: "User", attributes: [.codingKey, .rawRepresentable])
        builder.symbol("name", kind: .enumCase, parent: "CodingKeys")
        builder.reference(from: "App", to: "User", kind: .reference)
        #expect(analyze(builder.build()).unused.isEmpty)
    }

    @Test("명시적 보존과 Codable의 기존 조상 전파는 바꾸지 않는다")
    func unrelatedRetentionReasonsRemainUnchanged() {
        for reason in [RetentionReason.interfaceBuilder, .userConfigured, .codableProperty] {
            #expect(!reason.needsReachableOwner)
            #expect(reason.retainsContainingType)
        }
        var builder = SnapshotBuilder()
        builder.symbol("Outer", kind: .classType)
        builder.symbol("State", kind: .structType, parent: "Outer", attributes: [.equatable])
        builder.symbol("value", kind: .property, parent: "State", attributes: [.interfaceBuilderOutlet])
        #expect(analyze(builder.build()).unused.isEmpty)
    }
}
