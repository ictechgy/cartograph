// 준수를 익스텐션에 적은 `@dynamicCallable` 타입. 무시 파일과 무관하다.
//
// `Sum()(2, 3)` 은 인덱스에 `Sum` 의 참조만 남긴다. 규약 메서드는 프로토콜 익스텐션에 있고, `Sum` 과 `Lending` 을
// 잇는 것은 준수 익스텐션에서 나가는 관계뿐이다. 익스텐션을 가리키는 코드는 없으므로 `Sum` 이 살아도 `Lending` 과
// 메서드가 부르는 `lentTotal(_:)` 이 보고됐다. 지우면 `lentCall()` 이 컴파일되지 않는다.
protocol Lending {}

extension Lending {
    func dynamicallyCall(withArguments values: [Int]) -> Int { lentTotal(values) }
}

func lentTotal(_ values: [Int]) -> Int { values.reduce(0, +) }

@dynamicCallable
struct Sum {}

extension Sum: Lending {}

public func lentCall() -> Int { Sum()(2, 3) }

// 같은 모양이지만 아무도 값을 만들지 않는다. 프로토콜도 타입도 보고되어야 한다.
protocol IdleLending {}

extension IdleLending {
    func dynamicallyCall(withArguments values: [Int]) -> Int { values.count }
}

@dynamicCallable
struct IdleSum {}

extension IdleSum: IdleLending {}
