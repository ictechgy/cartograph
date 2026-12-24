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
