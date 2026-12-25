import CartographCore

/// route-call 사실 하나를 감싸는 선언과, 거기에 인덱스의 USR 을 붙인 결과.
///
/// 못 붙인 까닭을 함께 돌려준다. 까닭 없이 "USR 이 없다"고만 하면 사용자는 색인을 다시 만들지, 스토어를 바꿀지,
/// 타깃 구성을 볼지 알 수 없다.
struct RouteSymbolMatch {
    enum Outcome: Hashable {
        case matched
        /// 같은 소스 선언이 여러 모듈로 컴파일돼 USR 이 여럿이다. 그중 하나를 붙였다.
        case multipleModules([String])
        /// 맞는 심볼이 여럿인데 같은 선언의 모듈별 사본이라고 증명하지 못해 어느 쪽도 고르지 않았다.
        case ambiguous
        /// 이 선언이 인덱스에 없다. 지역 함수, `#if` 로 빠진 선언, 빌드 뒤 바뀐 소스가 여기에 든다.
        case notIndexed
        /// 이름 토큰의 자리에 인자 레이블이 다른 호출 가능 선언만 색인돼 있다(`load(slug:)` 자리에 `load(id:)`).
        /// 빌드 뒤에 시그니처를 바꾼 소스다. 색인의 USR 은 옛 선언의 것이라 붙이지 않았다.
        case relabelled
    }

    let symbol: BridgeFact.Symbol?
    let outcome: Outcome
}
