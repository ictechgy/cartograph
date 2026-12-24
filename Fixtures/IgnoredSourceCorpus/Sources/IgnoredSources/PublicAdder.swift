// 공개 선언의 접근 수준 경계. 아래 셋은 모두 이 모듈의 internalCaller 가 부르고, 추적되는 다른 모듈의 직접 참조는
// 인덱스에 없다. 그래도 internal 로 줄일 수 있는 것은 usedOnlyInsideModule 하나뿐이다.
@dynamicCallable
public struct PublicAdder {
    public init() {}

    // Client 가 `PublicAdder()(1, 4)` 로 부르지만 인덱스에는 값의 참조만 남는다. 무시 파일(GeneratedAccessors.swift)도
    // 부르므로 대표 보존 사유가 규약에서 ignoredSourceReference 로 바뀐다. redundant-public 으로 보고되면 안 된다.
    public func dynamicallyCall(withArguments values: [Int]) -> Int { values.reduce(0, +) }

    // 다른 모듈의 무시 파일(GeneratedClient.swift)이 부른다. redundant-public 으로 보고되면 안 된다.
    public func usedByIgnoredClient() -> Int { 1 }

    // 이 모듈의 추적 소스만 부른다. redundant-public 으로 보고되어야 한다.
    public func usedOnlyInsideModule() -> Int { 1 }
}

public func internalCaller() -> Int {
    let adder = PublicAdder()
    return adder.dynamicallyCall(withArguments: [3]) + adder.usedByIgnoredClient() + adder.usedOnlyInsideModule()
}
