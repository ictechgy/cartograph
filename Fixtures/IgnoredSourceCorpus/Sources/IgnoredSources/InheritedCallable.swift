// 무시 파일이 쓰지 않는 대조군. 다른 모듈의 `Command.Named()(one: 1)` 은 메서드의 참조를 남기지 않는데, 속성은
// 상위 클래스에만 있고 메서드는 하위 클래스가 더했다. 이 둘을 잇는 것은 상속 관계뿐이다.
@dynamicCallable
public class Command {
    public init() {}
    public func dynamicallyCall(withArguments values: [Int]) -> Int { values.count }

    public class Named: Command {
        // internal 로 줄이면 Client 가 컴파일되지 않는다. redundant-public 으로 보고되면 안 된다.
        public func dynamicallyCall(withKeywordArguments values: KeyValuePairs<String, Int>) -> Int {
            values.reduce(0) { $0 + $1.value }
        }

        // 이 모듈만 부른다. redundant-public 으로 보고되어야 한다.
        public func localOnly() -> Int { 0 }
    }
}

public func localCall() -> Int {
    let command = Command.Named()
    return command.dynamicallyCall(withKeywordArguments: ["one": 1]) + command.localOnly()
}
