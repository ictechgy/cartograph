import CartographCore

/// 한계로 센 자리 하나. 어느 파일의 어느 선언을 봐야 하는지 말하는 데 쓴다.
///
/// 요청 URL 이나 식 원문은 담지 않는다. 한계 문구는 마스킹 규칙을 거치지 않으므로 소스에서 온
/// 값(경로·토큰·host)을 실으면 사실에서 가린 것이 이쪽으로 샌다. 식별자(선언 이름·레이블)만 싣는다.
public struct RouteCallSite: Hashable, Sendable {
    public let location: SourceLocation
    /// 감싸는 선언(`Client.send(path:)`). 파일 최상위면 nil.
    public let declaration: String?
    /// 그 자리에서 문제가 된 인자 레이블·속성 이름. 없으면 빈 배열이다.
    public let names: [String]

    public init(location: SourceLocation, declaration: String? = nil, names: [String] = []) {
        self.location = location
        self.declaration = declaration
        self.names = names
    }
}

/// 사실로 만들지 못해 세기만 한 것. 문서의 호출 측 한계가 된다.
public struct RouteCallScanCounts: Hashable, Sendable {
    /// 함수 매개변수를 경로로 그대로 흘려보내는 싱크(선언되지 않은 래퍼로 보이는 것).
    public var undeclaredWrapperSites: [RouteCallSite] = []
    /// 요청 URL 식을 읽지 못한 직접 싱크.
    public var unreadableSinkSites: [RouteCallSite] = []
    /// 선언된 래퍼 함수와 이름·레이블이 맞지만 수신자 타입을 증명하지 못한 호출.
    public var unprovenReceiverSites: [RouteCallSite] = []
    /// 호출은 사실로 냈지만 구성된 v2 suffix segment를 정적으로 적용하지 못한 자리.
    public var wrapperSuffixUnresolvedSites: [RouteCallSite] = []
    /// 구성된 suffix 인자가 호출에 없고 알려진 어느 시그니처에도 없는 자리. 선언 파일의 레이블을 봐야 한다.
    public var undeclaredSuffixSites: [RouteCallSite] = []
    /// 이름이 경로 조각이라고 말하는데 선언에 없는 인자를 넘긴 래퍼 호출. 경로를 확정하지 않았다.
    public var undeclaredPathArgumentSites: [RouteCallSite] = []
    /// 생성한 래퍼 값의 경로 속성을 뒤에 바꾸는 자리. 경로를 확정하지 않았다.
    public var mutatedWrapperSites: [RouteCallSite] = []
    /// 선언된 소유 타입의 생성자 호출이지만 어느 선언의 경로 인자와도 맞지 않아 사실로 내지 못한 자리.
    public var unmatchedConstructorSites: [RouteCallSite] = []
    /// 경로는 확정했지만 선언에 없는 문자열 인자나 속성 변경이 있는 래퍼 호출.
    public var unmodelledArgumentSites: [RouteCallSite] = []
    /// 요청 조립을 읽지 못한 Alamofire 라우터(`URLRequestConvertible`)와 경로 멤버가 없는 Moya 타겟 수.
    public var unmodelledRouters = 0
    /// 요청 URL 을 바꾸는 Moya `endpointClosure` 매핑과 Alamofire 요청 어댑터 수.
    public var urlRewriters = 0
    /// 요청을 읽지 않는 HTTP 클라이언트 모듈 → 그 모듈의 import 문 수(파일마다 하나).
    public var unmodelledClientImports: [String: Int] = [:]
    /// OpenAPI 생성 클라이언트 런타임을 import 한 소스 수.
    public var generatedClientImports = 0

    public init() {}

    public var undeclaredWrapperSinks: Int { undeclaredWrapperSites.count }
    public var unreadableSinks: Int { unreadableSinkSites.count }
    public var unprovenReceiverCalls: Int { unprovenReceiverSites.count }
    public var wrapperSuffixUnresolved: Int { wrapperSuffixUnresolvedSites.count }

    /// 파일별 계수를 문서 단위로 합친다.
    public static func + (lhs: Self, rhs: Self) -> Self {
        var result = lhs
        result.undeclaredWrapperSites += rhs.undeclaredWrapperSites
        result.unreadableSinkSites += rhs.unreadableSinkSites
        result.unprovenReceiverSites += rhs.unprovenReceiverSites
        result.wrapperSuffixUnresolvedSites += rhs.wrapperSuffixUnresolvedSites
        result.undeclaredSuffixSites += rhs.undeclaredSuffixSites
        result.undeclaredPathArgumentSites += rhs.undeclaredPathArgumentSites
        result.mutatedWrapperSites += rhs.mutatedWrapperSites
        result.unmatchedConstructorSites += rhs.unmatchedConstructorSites
        result.unmodelledArgumentSites += rhs.unmodelledArgumentSites
        result.unmodelledRouters += rhs.unmodelledRouters
        result.urlRewriters += rhs.urlRewriters
        result.unmodelledClientImports.merge(rhs.unmodelledClientImports, uniquingKeysWith: +)
        result.generatedClientImports += rhs.generatedClientImports
        return result
    }
}
