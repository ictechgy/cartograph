import SwiftUI

/// 투영값으로만 읽는 상태.
///
/// 직접 만든 프로퍼티 래퍼로는 재현되지 않는다. 컴파일러가 `$name` 을 별도 심볼로
/// 내보내는 것은 SwiftUI 의 `@State` 같은 경우뿐이라, 그 구조를 확인하려면
/// 진짜 SwiftUI 가 필요하다. 실측 빌드 비용은 7초라 감수할 만하다.
public struct Child: View {
    @Binding var text: String
    public var body: some View { TextField("x", text: $text) }
}

public struct BindingHost: View {
    /// `$` 로만 읽는다. 인덱스에는 `$projectedOnly` 로만 참조가 남는다.
    @State private var projectedOnly: String = ""
    /// 값으로 읽는다.
    @State private var readDirectly: String = ""
    /// 아무도 쓰지 않는다.
    @State private var genuinelyUnusedState: String = ""

    public init() {}

    public var body: some View {
        VStack {
            Child(text: $projectedOnly)
            Text(readDirectly)
        }
    }
}

// MARK: - 컴파일러가 대신 부르는 멤버

/// 클래스 프로퍼티에 붙이는 래퍼. 컴파일러는 `wrappedValue` 가 아니라 정적 첨자로 읽고 쓴다.
///
/// 그 첨자 호출은 인덱스에 남지 않아 미사용으로 보고됐다. 지우면 `EnclosingModel` 이 컴파일되지 않는다.
@propertyWrapper
struct EnclosingTracked<Value> {
    private var stored: Value

    init(wrappedValue: Value) { stored = wrappedValue }

    @available(*, unavailable, message: "class properties only")
    var wrappedValue: Value {
        get { fatalError() }
        set { fatalError("\(newValue)") }
    }

    static subscript<Owner: AnyObject>(
        _enclosingInstance owner: Owner,
        wrapped _: ReferenceWritableKeyPath<Owner, Value>,
        storage storage: ReferenceWritableKeyPath<Owner, EnclosingTracked<Value>>
    ) -> Value {
        get { calledOnlyFromEnclosingSubscript(); return owner[keyPath: storage].stored }
        set { owner[keyPath: storage].stored = newValue }
    }

    /// 규약이 아닌 첨자. 아무도 부르지 않으므로 보고되어야 한다.
    static subscript(unusedIndex index: Int) -> Int { index }
}

/// 위 첨자 안에서만 부른다.
func calledOnlyFromEnclosingSubscript() {}

final class EnclosingModel {
    @EnclosingTracked var count = 0
}

/// `callable(1, 2)` 를 컴파일러가 `dynamicallyCall` 로 바꾼다. 인덱스에는 값의 참조만 남는다.
@dynamicCallable
struct DynamicAdder {
    func dynamicallyCall(withArguments values: [Int]) -> Int { values.reduce(0, +) }

    /// 규약이 아닌 메서드. 보고되어야 한다.
    func unusedBesideDynamicCall() {}

    // 이름은 같지만 컴파일러가 대신 부르지 않는 멤버들. 셋 다 보고되어야 한다.
    func dynamicallyCall(_ text: String) { print(text) }
    static func dynamicallyCall(withArguments values: [String]) { print(values) }
    var dynamicallyCall: String { "" }
}

/// 아무도 만들지 않는 `@dynamicCallable` 타입. 규약 메서드가 타입을 살리면 침묵한다. 타입 한 건으로 보고한다.
@dynamicCallable
struct DeadDynamicAdder {
    func dynamicallyCall(withKeywordArguments pairs: KeyValuePairs<String, Int>) -> Int { pairs.count }
}

/// 비최종 클래스의 메서드에는 인덱스가 dynamic 역할을 붙인다. 그 역할이 남으면 멤버도 타입도 영영 보고되지 않는다.
@dynamicCallable
class OpenDynamicAdder {
    func dynamicallyCall(withArguments values: [Int]) -> Int { values.count }

    /// 규약이 아닌 메서드. 보고되어야 한다.
    func unusedInOpenDynamicAdder() {}

    /// 상위 클래스의 속성을 물려받아 키워드 규약을 더한다. 상속 말고는 이 메서드로 이어지는 관계가 없다.
    class Named: OpenDynamicAdder {
        /// 침묵해야 한다. 지우면 `Named()(one: 1)` 이 컴파일되지 않는다.
        func dynamicallyCall(withKeywordArguments pairs: KeyValuePairs<String, Int>) -> Int { pairs.count }

        /// 규약이 아닌 메서드. 보고되어야 한다.
        func unusedInNamedAdder() {}
    }

    /// 안에 있을 뿐 상속하지 않으므로 값을 부를 수 없다. 규약 이름의 메서드도 보고되어야 한다.
    class Bystander {
        func dynamicallyCall(withKeywordArguments pairs: KeyValuePairs<String, Int>) -> Int { pairs.count }
    }
}

/// 기반 타입의 값으로만 불린다. 하위 클래스의 구현도 실행되므로 침묵해야 한다.
final class OverridingDynamicAdder: OpenDynamicAdder {
    override func dynamicallyCall(withArguments values: [Int]) -> Int { values.reduce(0, +) }
}

/// 속성이 프로토콜에 있다. 준수 타입이 요구사항에 없는 키워드 규약을 더해도 부를 수 있으므로 침묵해야 한다.
@dynamicCallable
protocol DynamicAdding {
    func dynamicallyCall(withArguments values: [Int]) -> Int
}

struct ConformingDynamicAdder: DynamicAdding {
    func dynamicallyCall(withArguments values: [Int]) -> Int { values.count }
    func dynamicallyCall(withKeywordArguments pairs: KeyValuePairs<String, Int>) -> Int { pairs.count }
}

/// 규약 메서드가 속성 없는 상위 클래스에 있다. 하위 클래스의 값을 부르면 실행되므로 침묵해야 한다.
class PlainAdderBase {
    func dynamicallyCall(withArguments values: [Int]) -> Int { values.count }
}

@dynamicCallable
final class InheritingDynamicAdder: PlainAdderBase {}

/// 아무도 만들지 않는 비최종 클래스. 규약 메서드도 무관한 멤버도 타입을 살리면 안 된다. 타입 한 건으로 보고한다.
@dynamicCallable
class DeadOpenDynamicAdder {
    func dynamicallyCall(withArguments values: [Int]) -> Int { values.count }
    func unrelatedInDeadAdder() {}
}

func exerciseCompilerCalledMembers() {
    let model = EnclosingModel()
    model.count += 1
    let adder = DynamicAdder()
    _ = adder(1, 2)
    let open: OpenDynamicAdder = OverridingDynamicAdder()
    _ = open(1, 2)
    _ = OpenDynamicAdder.Named()(one: 1)
    _ = OpenDynamicAdder.Bystander()
    _ = ConformingDynamicAdder()(one: 1)
    _ = InheritingDynamicAdder()(1, 2)
}
