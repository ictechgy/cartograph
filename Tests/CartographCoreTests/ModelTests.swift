import CartographCore
import Foundation
import Testing

@Suite("도메인 모델")
struct ModelTests {
    @Test("NodeID 는 문자열로 직렬화된다")
    func nodeIDCodable() throws {
        let id = NodeID("s:3App3FooV")
        let data = try JSONEncoder().encode(["id": id])
        let decoded = try JSONDecoder().decode([String: NodeID].self, from: data)
        #expect(decoded["id"] == id)
        #expect(id.description == "s:3App3FooV")
    }

    @Test("GraphLevel 은 거친 순서대로 정렬된다")
    func graphLevelOrdering() {
        #expect(GraphLevel.module < .file)
        #expect(GraphLevel.file < .type)
        #expect(GraphLevel.type < .symbol)
        #expect(GraphLevel.allCases.count == 4)
    }

    @Test("SymbolKind 는 타입/추상/멤버를 구분한다")
    func symbolKindClassification() {
        #expect(SymbolKind.classType.isTypeDeclaration)
        #expect(SymbolKind.protocolType.isTypeDeclaration)
        #expect(!SymbolKind.method.isTypeDeclaration)
        #expect(SymbolKind.protocolType.isAbstract)
        #expect(SymbolKind.associatedType.isAbstract)
        #expect(!SymbolKind.structType.isAbstract)
        #expect(SymbolKind.property.isMember)
        #expect(!SymbolKind.function.isMember)
    }

    @Test("Accessibility 는 노출이 넓을수록 작다")
    func accessibilityOrdering() {
        #expect(Accessibility.openLevel < .publicLevel)
        #expect(Accessibility.publicLevel < .internalLevel)
        #expect(Accessibility.internalLevel < .privateLevel)
        #expect(Accessibility.openLevel.isExposedOutsideModule)
        #expect(Accessibility.publicLevel.isExposedOutsideModule)
        #expect(!Accessibility.packageLevel.isExposedOutsideModule)
    }

    @Test("Accessibility 는 제어자 문자열에서 만들어진다")
    func accessibilityFromModifier() {
        #expect(Accessibility(modifierName: "fileprivate") == .fileprivateLevel)
        #expect(Accessibility(modifierName: "package") == .packageLevel)
        #expect(Accessibility(modifierName: "nonsense") == nil)
    }

    @Test("SourceLocation 은 상대 경로로 바꿀 수 있다")
    func sourceLocationRelative() {
        let location = SourceLocation(path: "/project/Sources/A.swift", line: 12, column: 3)
        #expect(location.relative(to: "/project").path == "Sources/A.swift")
        #expect(location.relative(to: "/project/").path == "Sources/A.swift")
        #expect(location.relative(to: "/other").path == "/project/Sources/A.swift")
        #expect(location.description == "/project/Sources/A.swift:12:3")
    }

    @Test("EdgeKind 는 사용 의미와 순환 참여 여부를 구분한다")
    func edgeKindSemantics() {
        #expect(EdgeKind.call.impliesUsage)
        #expect(!EdgeKind.member.impliesUsage)
        #expect(EdgeKind.inheritance.participatesInCycles)
        #expect(!EdgeKind.member.participatesInCycles)
        #expect(!EdgeKind.retention.participatesInCycles)
        // 보존 합성 간선은 도달성만 잇고 설계상의 의존은 아니다. 나머지는 사용과 의존이 같다.
        #expect(EdgeKind.retention.impliesUsage)
        #expect(!EdgeKind.retention.isSourceDependency)
        #expect(EdgeKind.allCases.filter(\.isSourceDependency)
            == EdgeKind.allCases.filter { $0.impliesUsage && $0 != .retention })
        #expect(!EdgeKind.member.isSourceDependency)
    }

    @Test("GraphNode 는 모듈 접두사를 붙인 이름을 만든다")
    func qualifiedName() {
        let node = GraphNode(id: "u", name: "Foo", kind: .structType, module: "App")
        #expect(node.qualifiedName == "App.Foo")
        let moduleNode = GraphNode(id: "App", name: "App", kind: .module, module: "App")
        #expect(moduleNode.qualifiedName == "App")
    }

    @Test("GraphNode 의 속성은 정렬되어 직렬화된다")
    func graphNodeAttributesAreSorted() throws {
        let node = GraphNode(
            id: "u",
            name: "Foo",
            kind: .classType,
            attributes: [.objc, .entryPoint, .implicit]
        )
        let data = try JSONEncoder().encode(node)
        let json = String(decoding: data, as: UTF8.self)
        let decoded = try JSONDecoder().decode(GraphNode.self, from: data)
        #expect(decoded == node)
        // entryPoint < implicit < objc (rawValue 사전순)
        #expect(json.contains("\"entryPoint\",\"implicit\",\"objc\""))
    }
}

@Suite("심볼 이름 정규화")
struct SymbolNameTests {
    @Test("인자 목록을 뗀 이름을 제공한다")
    func baseNameStripsArgumentList() {
        // 인덱스는 함수 이름을 main(), describe(_:) 처럼 인자 라벨까지 붙여 준다.
        // 이름으로 규칙을 거는 쪽에서는 그 꼬리가 늘 걸림돌이 된다.
        #expect(GraphNode(id: "a", name: "main()", kind: .method).baseName == "main")
        #expect(GraphNode(id: "a", name: "describe(_:)", kind: .method).baseName == "describe")
        #expect(GraphNode(id: "a", name: "buildBlock(_:)", kind: .method).baseName == "buildBlock")
        #expect(GraphNode(id: "a", name: "wrappedValue", kind: .property).baseName == "wrappedValue")
    }
    @Test("상대 경로 변환은 /private 표기 차이를 흡수한다")
    func relativePathHandlesPrivatePrefix() {
        // 인덱스 스토어는 /private/tmp 로, 설정은 /tmp 로 같은 곳을 가리킨다.
        // 접두사를 그대로 비교하면 필터는 통과한 파일이 리포트에는 절대 경로로 찍힌다.
        let indexed = SourceLocation(path: "/private/tmp/proj/Sources/A.swift", line: 3, column: 1)
        #expect(indexed.relative(to: "/tmp/proj").path == "Sources/A.swift")

        let configured = SourceLocation(path: "/tmp/proj/Sources/A.swift", line: 3, column: 1)
        #expect(configured.relative(to: "/private/tmp/proj").path == "Sources/A.swift")

        // 관계없는 경로는 그대로 둔다.
        #expect(indexed.relative(to: "/elsewhere").path == "/private/tmp/proj/Sources/A.swift")
    }

}

@Suite("보존 근거의 전파 여부")
struct RetentionReasonPropagationTests {
    @Test("합성·매크로 참조·외부 증인·합성 비교와 해시 프로퍼티·동적으로 만드는 케이스와 호출은 컨테이너로 전파하지 않는다")
    func reasonsThatDoNotKeepTheirContainer() {
        // 새 근거를 더하는 사람이 반드시 이 판단을 내리게 하려고 목록을 통째로 고정한다.
        // 기본값(전파함)으로 조용히 떨어지면, 아무도 쓰지 않는 타입이 자기 합성 멤버
        // 때문에 다시 영원히 살아남는다.
        let doNotPropagate = Set(RetentionReason.allCases.filter { !$0.retainsContainingType })
        #expect(doNotPropagate == [.compilerSynthesized, .compileTimeReference, .externalConformance,
                                  .externalOverride, .equatableProperty, .hashableProperty, .codableEnumCase,
                                  .rawRepresentableEnumCase, .caseIterableEnumCase, .dynamicCallableRequirement])
    }
}

@Suite("보존 근거 문장")
struct RetentionReasonSentenceTests {
    /// `--explain` 이 쓰는 문장 틀. 근거 문구는 이 뒤에 그대로 이어 붙는다.
    private func sentence(for reason: RetentionReason) -> String {
        "X is retained because it is \(reason.explanation)."
    }

    @Test("모든 근거가 'it is' 뒤에 붙는 형태다")
    func everyExplanationReadsAsAComplement() {
        // 동사로 시작하는 문구를 넣으면 "it is satisfies a protocol" 이 되어 나간다.
        // 실제로 세 근거가 그 상태로 출하됐고 사용자에게 보였다. 3인칭 단수 현재형은
        // 대부분 s 로 끝나므로, 첫 낱말이 그 꼴이면 명사인지 사람이 확인하게 만든다.
        //
        // 허용 목록은 **실제로 걸린 낱말이 생겼을 때만** 늘린다. 미리 채워 두면 걸리지도
        // 않는 낱말이 목록에 남아 "이 휴리스틱이 실제 사례로 다듬어졌다" 는 인상을 준다.
        let nounsEndingInS: Set<String> = []
        for reason in RetentionReason.allCases {
            let first = reason.explanation.split(separator: " ").first.map(String.init) ?? ""
            let looksLikeAVerb = first.hasSuffix("s") && !first.hasSuffix("ss")
                && !nounsEndingInS.contains(first)
            #expect(
                !looksLikeAVerb,
                "\(reason.rawValue) 의 문구가 동사로 시작한다: \(sentence(for: reason))"
            )
        }
    }

    /// 모든 근거 문장을 통째로 고정한다.
    ///
    /// 접미사 휴리스틱은 새 근거를 위한 감지선이고, 이 표는 이미 있는 문구가 조용히
    /// 바뀌지 않게 하는 장치다. 문구를 고치려면 여기도 고쳐야 하므로 한 번은 읽게 된다.
    @Test("모든 근거 문장이 그대로다")
    func everySentenceIsPinned() {
        let expected: [RetentionReason: String] = [
            .entryPoint: "declared as an application entry point (@main)",
            .xcTest: "an XCTest case or test method",
            .swiftTesting: "a swift-testing @Test or @Suite declaration",
            .publicAPI: "public API and retain_public is enabled",
            .objectiveCAccessible: "reachable from the Objective-C runtime",
            .interfaceBuilder: "connectable from Interface Builder",
            .compilerSynthesized: "synthesized by the compiler",
            .compileTimeReference: "a macro referenced by the compiler, independently of runtime reachability",
            .rawRepresentableEnumCase: "a case of a raw-representable enum, constructible via init(rawValue:)",
            .caseIterableEnumCase: "a case of a CaseIterable enum, enumerated by allCases",
            .codingKey: "a CodingKey case used by synthesized Codable conformance",
            .codableProperty: "a stored property of a Codable type, read by synthesized coding",
            .codableEnumCase: "a case of a Codable enum, created by name by synthesized decoding",
            .equatableProperty: "a stored property of an Equatable type, read by the synthesized ==",
            .hashableProperty:
                "a stored property of a Hashable type, read by the synthesized hash(into:)",
            .runtimeManaged: "stored and read by a runtime (Core Data, SwiftData or Observation)",
            .propertyWrapperRequirement: "required by the @propertyWrapper contract",
            .resultBuilderRequirement: "required by the @resultBuilder contract",
            .dynamicCallableRequirement: "required by the @dynamicCallable contract",
            .externalOverride: "an override of a declaration outside the analyzed code",
            .externalConformance: "required by a protocol declared outside the analyzed code",
            .dynamicDispatch: "reachable through dynamic dispatch",
            .preview: "a SwiftUI preview",
            .userConfigured: "matched by a retain rule in the configuration",
            .ignoreComment: "marked with a // cartograph:ignore comment",
            .sourceUnavailable:
                "kept conservatively because its source could not be read; restore access and rebuild",
            .externalBridge: "called from another platform across a bridge, per the external retentions file",
            .ignoredSourceReference:
                "referenced from a Git-ignored source file the compiler indexed, such as generated code",
        ]
        #expect(expected.count == RetentionReason.allCases.count, "새 근거가 표에 없다")
        for reason in RetentionReason.allCases {
            #expect(reason.explanation == expected[reason], "\(reason.rawValue) 의 문구가 바뀌었다")
        }
    }

    @Test("모든 근거에 문구가 있고 문장부호로 끝나지 않는다")
    func everyExplanationIsPresentAndUnpunctuated() {
        for reason in RetentionReason.allCases {
            let explanation = reason.explanation
            #expect(!explanation.isEmpty, "\(reason.rawValue) 에 문구가 없다")
            // 틀이 마침표를 붙인다. 문구가 또 붙이면 두 개가 된다.
            #expect(!explanation.hasSuffix("."), "\(reason.rawValue) 의 문구가 마침표로 끝난다")
            #expect(
                explanation.first?.isUppercase != true,
                "\(reason.rawValue) 의 문구가 대문자로 시작한다: \(sentence(for: reason))"
            )
        }
    }
}
