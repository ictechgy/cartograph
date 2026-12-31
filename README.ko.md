# Cartograph

<img src="icon.png" alt="cartograph의 칼새 마스코트" width="112" height="112" align="right">

**Swift·iOS 코드베이스의 의존성 그래프에 질문을 던지는 도구.**

[English](README.md)

실제 고정 버전 IndexStoreDB CLI와의 비교 방법·독립 기대값·준비 비용·측정 한계는
[재현 가능한 비교 절차](docs/evaluation/indexstore-cli-benchmark.md)에 있다.
CI는 원시 증거를 보존하며, 합성 픽스처 통과만으로 보편적인 성능·정확도 우위를 주장하지 않는다.

Cartograph는 컴파일러가 이미 만들어 둔 인덱스 스토어를 읽어, 질문을 던질 수 있는 그래프로
바꿉니다. 미사용 코드, 순환 의존성, 아키텍처 지표, 레이어 규칙은 네 개의 다른 도구가 아니라
하나의 그래프에 던지는 네 가지 질의입니다.

```console
$ cartograph cycles --strict
Sources/Features/Home/HomeCoordinator.swift:14:1: error: Circular dependency: App.Home → App.Session → App.Home
    weakest link: App.Session → App.Home (reference, 2 references)

cycles: 1 error — module graph · 9 nodes · 36 edges
```

---

하나의 소스가 여러 타깃에 컴파일돼도 각 타깃의 연결을 보존한다. 분석은 로드마다 프로젝트 파일 목록을 공유하고, 모호하거나 없는 심볼 질의에서 found 선언에만 필요한 계산을 건너뛴다. 베이스라인 오류·측정된 한계·found 참조 근거는 그대로 유지한다.

## 왜 새로 만들었나

[Periphery](https://github.com/peripheryapp/periphery)는 Swift 진영 최고의 미사용 코드
탐지기였고, 아카이브된 소스는 지금도 이 문제를 가장 잘 설명한 자료입니다. 그 저장소는 MIT
라이선스로 공개된 채 보관되어 있으며, 현재 개발은 별도의 [상용 제품](https://periphery.pro)이
자체 약관으로 이어가고 있습니다. Cartograph는 MIT 라이선스이며, 상용 프로젝트를 포함해
유료 라이선스나 계정이 필요 없습니다. Cartograph는 Periphery의 포크도 아니고, 기능 대
기능으로 대응하는 무료판을 표방하지도 않습니다 — 컴파일러 그래프로 더 넓은 질문에 답하는
도구입니다.

Periphery의 제품 문장은 *"미사용 선언을 찾는다"*였고, 그래프는 그 목적을 위한 내부 수단이었습니다.
Cartograph의 문장은 *"의존성 그래프를 내놓는다"*이며, 미사용 코드는 그 위에 던지는 첫 번째
질의입니다.

그 차이가 주는 것:

| | Periphery(보관된 OSS) | Cartograph |
|---|---|---|
| 미사용 코드 | ✅ 제품 그 자체 | ✅ 보존 루트에서의 도달성 |
| 왜 살아남았나? | 답할 수 없음 | `dead --explain`이 이유나 경로를 출력 |
| 순환 의존성 | — | ✅ 끊기에 가장 약한 간선까지 표시 |
| 아키텍처 지표 | — | ✅ Ca, Ce, 불안정도, 추상도, 주계열 거리 |
| CI에서 레이어 규칙 강제 | — | ✅ YAML로 쓰는 ArchUnit 방식 규칙 |
| 이 심볼을 누가 쓰나? | 답할 수 없음 | `query`가 양방향을 JSON으로 답함 |
| 이 변경이 무엇에 영향을 주나? | — | `impact`가 편집 전에 직접·전이 소비자를 찾음 |
| 이 값이 이 함수까지 어떻게 오나? | 답할 수 없음 | `dataflow`가 한정된 함수 간 문맥을 JSON으로 답함 |
| Dart·JavaScript 쪽 호출자 | 보이지 않음 | `bridges`가 플랫폼 채널의 Swift 쪽을 내보내고 `--external-retentions`가 조인 결과를 읽어 옴 |
| 이 코드가 어떤 테이블을 건드는가 | 보이지 않음 | `schema`가 `relation-use` 사실을보내 isthmus가 SQL 카탈로그와 조인함 |
| 앱이 어떤 서버 라우트를 부르는가 | 보이지 않음 | `routes`가 `route-call` 사실(URLSession·URLComponents·Alamofire·Moya는 선언 없이)을 보내 isthmus가 서버 라우트·OpenAPI operation과 조인함 |
| 런타임·디스패치 전용 위험 | — | `impact`가 런타임 검토 대상과 디스패치 계약을 표시함 |
| 그래프 내보내기 | — | ✅ DOT, Mermaid, JSON, 단일 HTML |
| SARIF(code scanning) | — | ✅ |
| `@objc` 기본 보존 | ❌ 옵트인 | ✅ 기본 켜짐 |

보존 규칙 — *미사용처럼 보이지만 지우면 안 되는* 것에 대한, 오랜 시간에 걸쳐 얻은 지식 — 은
통째로 가져왔습니다. [보존 규칙](#보존-규칙)을 보세요.

## 설치

릴리스 대상은 **0.31.1**이다. [GitHub Releases](https://github.com/ictechgy/cartograph/releases)에서 같은 버전의 archive를 확인한다. Homebrew는 별도 배포 채널이다. 소스 검증은 [기여 안내](https://github.com/ictechgy/cartograph/blob/main/CONTRIBUTING.md)를 따른다.

발행된 CLI 버전과 내려받을 바이너리는
[GitHub Releases](https://github.com/ictechgy/cartograph/releases)에서 확인하세요.
아래 버전 고정 설치 예시는 재현성을 위해
[**0.31.1**](https://github.com/ictechgy/cartograph/releases/tag/0.31.1)을 대상으로 하며,
발행 여부를 확인한 버전으로만 바꾸세요.
소스 체크아웃의 `--version`은 소스 버전을 나타내며 배포 파일의 존재를 보장하지 않습니다.
0.25.1은 소스에서 준비됐지만 발행되지 않았습니다. 포함된 변경은 [CHANGELOG.md](CHANGELOG.md)를 보세요.

macOS 14 이상과 Swift 툴체인(Xcode 또는 Command Line Tools)이 필요합니다 — Cartograph가
실행 시 `libIndexStore`를 그 툴체인에서 불러오기 때문입니다. 개발은 Swift 6.4로 하며, CI는
러너에 설치된 최신 Xcode를 골라 그 툴체인으로 만든 컴파일러 픽스처를 검증합니다.
도구 프로세스와 `libIndexStore`의 아키텍처는 같아야 합니다. Apple Silicon의 arm64 전용
툴체인에서는 Cartograph도 네이티브로 실행하세요 — Rosetta로 Intel 슬라이스를 돌리면 그
라이브러리를 불러올 수 없습니다.
Swift 5 언어 모드 프로젝트도 지원합니다. Swift 6 툴체인으로 빌드하면 됩니다 — 언어 모드는
컴파일러 옵션이고 그렇게 쓰인 인덱스도 같은 방식으로 읽힙니다. 분석은 평소대로 하면 됩니다.

**Homebrew** — 미리 빌드한 유니버설 바이너리라 몇 초면 설치됩니다.

```bash
brew install ictechgy/tap/cartograph
```

[tap formula](https://github.com/ictechgy/homebrew-tap/blob/main/Formula/cartograph.rb)는 GitHub Releases와
별도로 갱신되므로 최신 릴리스보다 늦을 수 있습니다. 릴리스마다 Homebrew 설치·formula 테스트를 통과했는지는
[변경 기록](CHANGELOG.md)의 해당 버전 항목에 적습니다. 설치하거나 업그레이드한 뒤 `cartograph --version`을
확인하세요. 릴리스와 tap 갱신만으로 로컬 바이너리가 업그레이드되지는 않습니다.

**Mint** — 소스에서 빌드되며, tap을 추가할 필요가 없습니다.

```bash
mint install ictechgy/cartograph@0.31.1
```

**아예 설치하지 않기** — Swift 패키지라면 의존성으로 추가해 커맨드 플러그인을 씁니다.
팀 전원과 CI가 같은 버전을 쓰게 됩니다.

```swift
// Package.swift
.package(url: "https://github.com/ictechgy/cartograph", revision: "0.31.1"),
```

```bash
swift package cartograph dead --strict
swift package cartograph graph --format mermaid > graph.mmd
```

`from:`이 아니라 `revision:`이어야 합니다. Cartograph는 `indexstore-db`에 의존하는데, 그쪽은
semver 태그를 붙이지 않아 `release/6.4.1` 브랜치의 커밋 하나로 고정돼 있습니다. SwiftPM은
안정 버전을 요구받은 패키지가 불안정 버전 패키지에 의존하는 것을 거부합니다.

```
error: … package 'cartograph' is required using a stable-version but 'cartograph'
depends on an unstable-version package 'indexstore-db'.
```

`revision:`은 태그 이름을 받으므로 고정 값은 여전히 버전처럼 읽히고, 릴리스마다 손으로
올려야 하는 점도 같습니다. 플러그인은 쓰기 권한을 선언하지 않으므로 권한 요청창이 뜨지
않습니다. 출력을 남기려면 표준 출력을 파일로 리다이렉션하세요. 파일을 직접 쓰는 명령
(`--output`/`-o`, `baseline`, `fix --apply`, `skill`, `init`)은 그 실행에서 허락하지 않으면 패키지
디렉터리에 쓰지 못합니다: `swift package --allow-writing-to-package-directory cartograph baseline`.
또 SwiftPM은 플러그인 실패를 모두 종료 코드 1로 알리므로, 이 경로에서는 성공과 실패만 구분됩니다.
[CI](#ci)를 보세요.

`indexstore-db`를 브랜치가 아니라 커밋으로 고정하므로, 같은 Cartograph 태그를 쓰는 프로젝트는
자기 `Package.resolved`가 있든 없든 그 태그가 검증한 `indexstore-db`로 빌드됩니다. `indexstore-db`가
`release/6.4.x` 브랜치로 요구하는 `swift-lmdb`는 여전히 그 브랜치의 머리로 해석되므로, 고정하려면
`Package.resolved`를 커밋하세요. SwiftPM은 한 패키지를 서로 다른 revision으로 요구하는 그래프를
해석하지 못합니다. 다른 의존성이 `indexstore-db`를 브랜치나 다른 커밋으로 요구하면 "indexstore-db is
required using two different revision-based requirements"로 해석이 실패합니다.

**소스에서 빌드:**

```bash
git clone https://github.com/ictechgy/cartograph
cd cartograph
swift build -c release
cp "$(swift build -c release --show-bin-path)/cartograph" /usr/local/bin/
```

## 빠른 시작

Cartograph는 빌드를 대신 돌리지 않습니다. 컴파일러가 이미 써 둔 인덱스 스토어를 읽으므로
실제로 컴파일된 결과와 어긋날 수 없고, DerivedData를 두고 Xcode와 다투지도 않습니다.

**Swift Package Manager**

```bash
swift build          # SwiftPM이 부산물로 인덱스 스토어를 남깁니다
cartograph graph     # 자동으로 찾습니다
```

> `-Xswiftc -index-store-path`는 SwiftPM의 네이티브 빌드 시스템에서만 동작합니다. Swift 6.4부터
> 기본이 된 Xcode 기반 빌드 시스템은 이 플래그를 **무시**하고 `<스크래치 경로>/out`에 인덱스를 남깁니다.
> 자동 탐색에 맡기거나 `--index-store .build/out`을 쓰세요.

**Xcode 프로젝트/워크스페이스**

```bash
xcodebuild build -scheme MyApp \
  COMPILER_INDEX_STORE_ENABLE=YES \
  -derivedDataPath DerivedData
cartograph graph --index-store DerivedData/Index.noindex/DataStore
```

`--index-store`를 생략하면 흔한 위치를 모두 찾습니다 — `.build/index/store`,
`.build/debug/index/store`, `.build/out`, `~/Library/Developer/Xcode/DerivedData`.

DerivedData 아래에서 Xcode는 `<이름>-<해시>` 디렉터리를 그 디렉터리를 담은 폴더가 아니라
**연 문서**의 이름으로 짓습니다. 그래서 Cartograph는 프로젝트 루트가 제공하는 모든 이름을
시도합니다 — 루트 바로 아래의 각 `.xcodeproj`·`.xcworkspace`와 폴더 자신의 이름입니다.
Flutter나 React Native 프로젝트의 `ios/` 디렉터리에서 `cartograph dead`가 도는 것이 이
때문입니다 — 폴더는 `ios`이고 프로젝트는 `Runner.xcodeproj`이니까요. 루트 한 단계만 훑으므로
`Pods/Pods.xcodeproj`는 이름이 되지 않습니다.

이름으로 맞은 디렉터리의 `info.plist`가 `WorkspacePath`로 이 프로젝트를 가리키면 그것이
선택되고, 다른 워크스페이스를 가리키는 디렉터리는 아예 쓰지 않습니다. 남은 후보가 여럿이면
가장 최근에 쓰인 것을 고릅니다 — 낡은 인덱스로 분석하면 조용히 틀리기 때문입니다. 예외는
모호한 경우뿐입니다. 이름으로 맞은 디렉터리가 둘 이상 남았는데 `WorkspacePath`로 소유를
증명한 것이 하나도 없으면, 추측하는 대신 목록을 알립니다 — 모호한 이름에 후보를 돌려주는
`query`와 같은 규칙입니다. 최근 SwiftPM은 인덱스를 자동으로 남기므로, Swift 패키지라면
`cartograph graph`만으로 대개 충분합니다.

> **인덱스는 무언가 컴파일될 때만 만들어집니다.** 이미 최신인 패키지를 빌드하면 새 인덱스
> 데이터가 생기지 않습니다. CI에서는 새 체크아웃이라 항상 컴파일되므로 문제가 없습니다.
>
> **인덱스 스토어에는 낡은 유닛이 남습니다.** 파일을 옮기거나 지워도 예전 기록이 남아, 지운
> 타입이 유령 정점으로 보일 수 있습니다. 결과가 말이 안 될 때는 새 스크래치 경로로
> 빌드하세요(`swift build --scratch-path .build-fresh`).

```bash
cartograph init          # 주석 달린 .cartograph.yml 생성
```

## 명령

### `graph` — 의존성 그래프 내보내기

```bash
cartograph graph --level module --format dot   -o graph.dot
cartograph graph --level type   --format mermaid            # PR 본문에 그대로 붙여넣기
cartograph graph --level symbol --format json  -o graph.json
cartograph graph --level symbol --format json --evidence -o graph-with-evidence.json
cartograph graph --level symbol --format json --edge-kind call --include-self-loops -o calls.json
cartograph graph --level module --format html  -o graph.html
```

레벨은 `module`, `file`, `type`, `symbol` 네 가지입니다. HTML은 외부 CDN을 전혀 쓰지 않는
단일 파일이라 폐쇄망에서도 열리고 보안 검토를 통과합니다.

기본 그래프는 기존 그림 계약을 유지하기 위해 재귀 호출을 포함한 자기 간선을 생략합니다.
`--include-self-loops`는 인덱스의 자기 참조 간선을 명시적으로 보존하며 `--level symbol`이 필요합니다.
재귀 호출만 보려면 `--edge-kind call`, 각 호출 위치까지 보려면 `--evidence`를 함께 사용하세요.
기본 `cycles`, 질의의 시작점 제외, 모듈·파일·타입 롤업은 바꾸지 않으며 `--declaration-projection`과
함께 쓸 수 없습니다. 컴파일러 인덱스에 없는 호출을 복원하는 옵션은 아닙니다.

`--evidence`는 최종 간선을 뒷받침하는 모든 인덱스 참조 발생을 원래 USR·origin·position,
가능한 상대 파일/줄/열과 함께 내보냅니다. query 근거 상한은 적용하지 않습니다.
레벨 병합과 그래프 필터는 유지하며, 생성한 member 간선의 발생 위치는 만들지 않습니다.
별도 `moduleImports`는 import 선언 사실이고 source/index `inventory`는 미상과 알려진 빈 입력을
구분합니다. 위치 미상과 제외한 레코드를 세며, import 사실이 있지만 import 간선이 없으면
topology 한계를 알립니다. 이 JSON은 아직 전체 String을 버퍼링하는 선택적 내보내기입니다.

`graph --level symbol --format json --declaration-projection --primary-module Main`은 별도
`cartograph-declaration-projection` v1 artifact를 만듭니다. raw graph와 변형별 USR·모듈·접근 수준·
attributes를 보존하고 명시적으로 고른 대표 선언의 projection을 함께 냅니다. 정규화된 정확한
위치·이름·kind와 제한된 lexical parent 대응만 병합하며, 없거나 모호한 그룹은 raw로 남깁니다.
조건부 컴파일의 불확실성을 보고하며 의미상 동등함이나 소스 신선도를 증명하지 않습니다.
query·분석 ID는 유지합니다. `--evidence`와는 서로 다른 artifact를 고르는 옵션입니다.

### `cycles` — 순환 의존성 찾기

```bash
cartograph cycles --level module --strict
```

강한 연결 요소마다 그중 가장 짧은 순환을 대표로 보여 주고, 참조 횟수가 가장 적은 간선을 끊을
후보로 제시합니다. 스무 개의 타입이 서로 얽혀 있다는 말은 정확하지만 실용적이지 않습니다.
손댈 수 있는 구체적인 순환 하나는 다릅니다.

"가장 짧은"이 보장되는 것은 요소에 길이 2 순환(서로를 곧바로 참조하는 두 선언 — 요소 전체에서
찾습니다)이 있거나 요소의 정점이 32개 이하일 때입니다. 길이 2 순환이 없는 더 큰 요소는 식별자 순
앞쪽 32개 정점에서만 너비 우선 탐색을 하므로, 대표 순환은 그 정점 중 하나를 지나는 가장 짧은
순환이고 요소의 다른 곳에 더 짧은 순환이 있을 수 있습니다. 요소 자체는 언제나 빠짐없이 나옵니다.

`--explain <노드>`는 그다음 질문에 답합니다 — 이 정점이 어떤 순환에 끼어 있고 각각을 어디서
끊어야 하는지입니다.

```console
$ cartograph cycles --level type --explain Alpha
App.Alpha is part of 1 cycle(s):
  App.Beta → App.Gamma → App.Alpha → App.Beta
      weakest link: App.Gamma → App.Alpha (call, 1 references)
```

`--since`를 주면 강한 연결 요소의 정점 중 하나라도 바뀐 파일에 선언이 있을 때 그 요소의 순환을
보고합니다 — `check`와 같은 규칙이며, 대표 순환이 이번 변경이 건드리지 않은 파일만 지나가도
마찬가지입니다. 그래서 모듈 순환은 요소에 든 모듈 중 하나에 바뀐 파일이 있을 때만 보고합니다.

### `dead` — 미사용 선언 찾기

```bash
cartograph dead --report-format xcode
cartograph dead --explain UserRepository
```

미사용 코드를 *참조 0건*이 아니라 *보존 루트에서 도달할 수 없음*으로 정의합니다. 서로만
참조하는 선언 덩어리는 참조가 많아도 여전히 죽은 코드입니다.

`dead`는 살아 있는 함수의 본문이 한 번도 읽지 않는 파라미터도 `unused-parameter` 규칙의
경고로 보고합니다:

```console
Sources/Net/Client.swift:42:30: warning: parameter 'retry' of 'Net.fetch(_:retry:)' is never used
```

인덱스는 지역 심볼의 참조를 기록하지 않으므로, 사용 여부는 함수 본문을 직접 스캔해
증명합니다. 파라미터는 그 함수가 도달 가능할 때만 보고하고, 본문이 없는 프로토콜
요구사항과 스캔하지 못한 파일의 파라미터는 보고하지 않습니다. `unused-parameter` 경고는
`--strict` 계산에 넣지 않습니다 — 고치는 방법은 삭제가 아니라 `_` 표기입니다.

`dead`는 대입은 되지만 한 번도 읽히지 않는 프로퍼티도 `assign-only` 규칙의 경고로
보고합니다:

```console
Sources/Net/Client.swift:17:9: warning: property 'cacheKey' of 'Client' is assigned but never read
```

인덱스가 프로퍼티 참조마다 read/write 역할을 남기므로 이 검사는 소스 스캔이 필요 없습니다.
프로퍼티는 도달 가능할 때만, 그리고 관측된 접근이 전부 쓰기일 때만 보고합니다 —
멤버와이즈 이니셜라이저의 인자 라벨도 쓰기로 셉니다. 프로토콜 요구사항과 증인(프로토콜
경유의 읽기는 요구사항 심볼에 기록됨), 오버라이드, 런타임이 관리하는 선언(`@NSManaged`,
`@Observable`), Objective-C·Interface Builder 노출 멤버, 암시적 선언은 제외합니다. 합성
`Equatable`/`Hashable`/`Codable` 준수가 저장 프로퍼티를 인덱스에 흔적 없이 읽는 타입의
프로퍼티도 제외합니다. `&x`·동적 디스패치·매크로가 펼친 참조·암시적 참조처럼 방향을 알 수
없는 접근이 하나라도 있으면 추측하지 않고 보고를 억제합니다. `unused-parameter`와 마찬가지로
이 경고는 `--strict` 계산에 넣지 않습니다 — 고치는 방법이 삭제가 아니라 관측 지점일 수
있기 때문입니다.

`dead`는 파일의 참조가 한 번도 쓰지 않는 `import` 선언도 `unused-import` 규칙의 경고로
보고합니다:

```console
Sources/Net/Client.swift:3:1: warning: import 'Combine' is never used
```

Swift USR은 소유 모듈을 담고 있으므로, 파일이 실제로 참조한 모듈 집합을 인덱스에서
복원합니다. `import` 자체가 남기는 `c:@M@M` 표식은 사용으로 세지 않습니다. 사용이 재수출을
타고 올 수도 있기 때문에 보고는 보수적입니다 — 귀속하지 못한 참조(clang/Objective-C USR은
모듈을 담지 않음)가 있거나, import 없이 참조된 모듈이 있는 파일처럼 사용 근거가
불완전하면 억제합니다. `#if`가 어디든 있는 파일의 모든 import(인덱스는 빌드 구성 하나만 보므로 다른
분기의 사용은 보이지 않음), 재수출하는 import(`@_exported`, `public import`), `// cartograph:ignore`
표시가 붙은 import는 보고하지 않습니다.
`import struct Foundation.Bundle`처럼 종류를 좁힌 import는 탑레벨 모듈 기준으로 판정합니다 —
`Foundation`의 무엇이든 쓰면 사용으로 셉니다 — 그리고 진단에는 좁힌 형태 그대로를 적습니다.
다른 경고 규칙과 마찬가지로 `unused-import`는 `--strict` 계산에 넣지 않습니다.

`dead`는 아무것도 억제하지 않는 `cartograph:ignore` 주석도 `superfluous-ignore` 규칙의
경고로 보고합니다:

```console
Sources/Net/Client.swift:41:1: warning: ignore comment on 'Net.Client' and 2 declaration(s) it covers is superfluous — removing it would report nothing
```

일반 참조가 이미 살려 두는 선언에 붙은 주석은 아무 일도 하지 않지만, 그 코드가 죽었다는
잘못된 인상을 남깁니다. 판정은 반사실적입니다 — 그 주석만 뗀 상태로 도달성을 다시 돌려
새 발견이 하나도 생기지 않을 때만 보고합니다. 그래서 실제로 죽은 선언의 주석은 억제를
계속하고, 떼면 도달 불가 선언이 드러날 주석은 절대 표시하지 않습니다. 반사실은 데드코드만이
아닙니다 — 테스트 전용·assign-only 프로퍼티·미사용 import 발견도 모두 셉니다. 선언별 주석은
그 멤버 서브트리 전체를 덮습니다 — 주석이 무시하는 멤버는 자기 코멘트가 있는 것으로 오인하지
않고 그 주석의 판정에 접고, 자기 코멘트가 있는 멤버는 따로 판정합니다. 보존된 멤버는
자신을 담은 타입을 살리므로, 참조가 없는 타입의 자기 주석도 멤버의 주석이 살려 주고 있으면
불필요로 판정될 수 있습니다. 파일 범위
`cartograph:ignore:all` 주석은 한 단위로 판정해 한 건으로 보고하고, 선언별 주석은
파일의 모든 선언에 붙어 있어도 각각 따로 판정합니다. 주석은 소스 순서(경로, 줄, 열)대로
하나씩 판정하고, 불필요로 판정한 주석은 뒤의 판정에서도 뗀 채로 둡니다. 그래서 보고된 주석을
한꺼번에 떼어도 새 발견이 드러나지 않습니다 — 대신 서로만 살려 주는 주석들 가운데 어느 쪽이
보고되는지는 그 순서에 달려 있습니다. 서로만 참조하는 두 선언이면 앞선 주석이 보고되고, 그 뒤의
주석은 필요한 것으로 남습니다. 다른 경고 규칙과 마찬가지로
`superfluous-ignore`는 `--strict` 계산에 넣지 않습니다.

`dead`는 참조가 전부 자기 모듈 안에 있는 public 선언도 `redundant-public` 규칙의 경고로
보고합니다:

```console
Sources/Net/Client.swift:12:12: warning: class 'Net.Client' is referenced only within its own module (3 references) — it could be internal
```

모듈 자신이 유일한 사용자인 public 선언은 public일 필요가 없습니다. 판정은 보수적인 두
질문입니다. 다른 모듈에서 온 참조가 있는가? 출처 모듈이 선언 모듈임을 증명할 수 없는 참조가
있거나 컴파일러가 색인한 Git 무시 소스가 쓰면 보고하지 않습니다. 다른 공개 선언의
인터페이스가 이 선언을 참조하는가? 시그니처·상속 절·제네릭 제약·기본값의 타입 표기는
대상을 public으로 유지하고, 함수나 접근자 본문 안의 사용은 그렇지 않습니다 — 구문 분석이
참조마다 어느 쪽인지 분류하고, 자리를 판단하지 못한 참조는 인터페이스 사용으로 셉니다.
오버라이드, 프로토콜 요구사항, 프로토콜 증인, 열거형 케이스, `@objc`/`@objcMembers`/`@IBOutlet`/`dynamic`/`@NSManaged` 표식이 이미 붙은 선언은
보고하지 않습니다. 참조가 아예 없는 선언도 보고하지 않습니다 — 미사용 여부는
`unused-symbol`이 따로 답합니다. `retain_public`이 켜져 있으면 이 규칙은 침묵합니다 — 그
설정은 공개 표면이 의도적이라고 선언한 것이고, 모듈이 자기 공개 API를 읽는다는 이유로 표면
전체가 보고되기 때문입니다. 기본 모드(`retain_public` 꺼짐)에서 이 질문을 던지세요. 멤버는
각각 판정하므로, 타입이 모듈 밖에서 쓰여도 모듈 안에서만 불리는 public 메서드는 보고됩니다.
인덱스에 있는 모듈만 증거입니다 — 워크스페이스 밖 소비자는 보이지 않으므로 이 발견은 판정이
아니라 질문으로 읽어야 합니다. 다른 경고 규칙과 마찬가지로 `redundant-public`은 `--strict`
계산에 넣지 않습니다.

`--report-test-only`는 다른 질문에 답합니다 — **테스트나 프리뷰에서만** 도달하는 생산
선언이 무엇인가입니다. 죽은 코드가 아닙니다. 지우면 테스트가 깨집니다. 다만 테스트가 유일한
호출자라는 사실은 팀이 알아야 합니다. `info`로 보고하므로 빌드를 실패시키지 않습니다.

```console
$ cartograph dead --report-test-only
Sources/Models/Policy.swift:31:9: info: property 'App.isDenied' is reached only from tests or previews
```

테스트 타깃 안의 선언은 제외합니다. *테스트* 선언이 들어 있는 모듈은 테스트 타깃이고, 그
안의 도우미는 이 질문의 답이 아니기 때문입니다. 프리뷰는 이 판정에 넣지 않습니다.
`#Preview`는 미리 보는 뷰와 같은 생산 모듈에 살기 때문에, 그것을 표식으로 삼으면 앱 모듈
전체가 분석에서 빠집니다.

`--explain`은 Periphery가 답하지 못하던 질문에 답합니다.

```console
$ cartograph dead --explain HomeViewController
Presentation.HomeViewController is retained because it is connectable from Interface Builder.

$ cartograph dead --explain UserRepository
Data.UserRepository is reachable:
  Presentation.HomeView → Domain.UserService → Data.UserRepository
```

### `fix` — 기계적 편집 계획과 적용

파싱 성공은 타입 검사나 빌드 성공의 증명이 아닙니다. `--apply` 후 diff를 검토하고 관련 타깃을
모두 다시 빌드하세요. 쓰기는 전체 편집 집합이 아닌 파일 단위로 원자적입니다.
`--apply`와 함께 검증 명령 하나를 선택할 수 있습니다. 검증 실패 시 이 실행이 기록한 뒤
바뀌지 않은 파일만 복원하며, 충돌한 변경은 비공개 복구 근거와 함께 보존합니다.

```bash
cartograph fix                      # 계획만 출력; 파일을 쓰지 않음
cartograph fix --apply              # 수정을 기록
cartograph fix --since origin/main  # 바뀐 파일의 발견만
cartograph fix --apply --verify-command '["swift","build","--build-tests"]'
```

기계적으로 고칠 수 있는 경고는 딱 두 종류입니다. `unused-import`는 import 선언을 지우고,
`unused-parameter`는 파라미터의 내부 이름을 없애되 인자 레이블은 유지합니다
(`func f(retry:)`는 `func f(retry _:)`가 됩니다 — 레이블은 절대 떨어지지 않습니다). 첨자의 홑이름은
레이블이 아니므로 `subscript(index: Int)`는 `subscript(_: Int)`가 됩니다.
`dead`가 보고하는 나머지는 사람의 판단이 필요합니다.

기본은 드라이런입니다. 편집은 위치로 밀어 넣지 않고 **지금 소스**에서 다시 찾습니다:
기록된 자리의 선언이 요청과 일치해야 하고, import 줄에 다른 코드가 없어야 하며,
고쳐 쓴 파일이 다시 파싱되어야 씁니다. 파일의 바이트도 분석이 읽은 것과 같아야 합니다. `fix`가 도는
동안 저장한 파일은 `sourceChanged`로 건너뛰며, 다시 읽을 때와 쓰기 직전에 확인합니다. 프로젝트 루트 밖의
파일은 `outsideProject`로, 제 이름의 일반 파일이 아닌 경로(심볼릭 링크, 링크된 디렉터리를 거친 파일)는
`notRegularFile`로 건너뛰므로 링크를 일반 파일로 바꿔 쓰지 않습니다. 고쳐 쓴 파일의 권한 비트는 그대로
둡니다. 이 검사를 통과하지
못한 편집은 추측하지 않고 이유와 함께 건너뜁니다. 쓰기는 파일 단위로 원자적이지만 파일을 잠그지는
않으므로 적용하는 동안에는 다른 편집을 멈추세요. 베이스라인이 이미 받아들였거나
(`baseline`이 두 종류를 모두 기록합니다) `--since` 범위 밖인 발견은 건드리지 않습니다.
`--apply` 없이 `--strict`를 주면 계획이 남아 있는 동안 실패하고, `--apply`와 함께면 건너뛴
편집이 있을 때만 실패합니다.

```console
$ cartograph fix
Sources/Net/Client.swift:3:1: import 'Combine' is never used
Sources/Net/Client.swift:42:30: parameter 'retry' of 'Net.fetch(_:retry:)' is never used
2 fix(es) in 1 file(s) — dry run; pass --apply to write
```

새로 빌드한 인덱스에서 돌리세요. 계획은 `dead`가 읽는 같은 인덱스에서 나오고, 인덱스가
낡으면 편집이 잘못된 자리에 가지 않고 건너뛰어집니다. 인덱스 유닛이 쓰인 뒤에 고친 파일은 다시 빌드할
때까지 `unused-import`를 내지 않습니다. 그 뒤에 더한 사용처를 인덱스가 볼 수 없기 때문입니다. `--format json`은 각 편집의 파일·위치·
규칙·대체 텍스트를 담은 `mechanical-fixes` 문서를 돌려줍니다.

`--verify-command`는 JSON argv 배열이며 실제 프로젝트 루트에서 상속한 환경으로 직접 실행합니다.
셸 문자열로 해석하지 않습니다. `--verify-timeout` 기본값은 600초입니다. 프로젝트 밖의 새
`--recovery-directory`에 원래 바이트·journal·크기가 제한된 로그를 남길 수 있습니다.
실패·시간 초과·SIGINT/SIGTERM에서는 현재 바이트와 파일 식별이 Cartograph가 기록한 편집과
일치할 때만 복원합니다. 동시 편집은 보존하고 수동 검토를 요구합니다. 검증 실패 종료 코드는 2입니다.
검증기가 만든 별도 변경·Git 작업·빌드 산출물은 되돌리지 않으며, SIGKILL·전원 손실에서는
자동 복구가 실행되지 않습니다. 명령을 선택하기 전에
[실행·자식 프로세스 그룹·복구 계약](docs/FIX-VERIFICATION.md)을 확인하세요.

### `query` — 선언 하나에 대해 되묻기

```bash
cartograph query UserService
cartograph query 's:3App11UserServiceC' --depth 2 --limit 20
cartograph query --batch requests.json
```

심볼 하나에 대한 세 가지 질문 — 누가 쓰는가, 무엇을 쓰는가, 보존 루트에서 도달 가능한가 —
에 표준 출력의 JSON으로 답합니다. 다른 명령이 프로젝트 전체를 훑어 발견을 보고하는 것과
달리, 이 명령은 이미 갖고 있는 질문에 답합니다.

```console
$ cartograph query UserService
{
  "level" : "symbol",
  "limitations" : [
    "objective-c-sources: 12 file(s); the graph uses available Clang index evidence, while runtime dispatch and unindexed source paths may be absent",
    "index-staleness: 3 of 214 source file(s) changed after the file's index unit was written, so a call added since the last build is not here yet"
  ],
  "requested" : "UserService",
  "result" : {
    "dependsOn" : [
      { "qualifiedName" : "Data.UserRepository", "module" : "Data", "kind" : "class",
        "edges" : [ "call", "reference" ], "depth" : 1, ... }
    ],
    "members" : [
      { "qualifiedName" : "Domain.fetch(id:)", "edges" : [ "member" ], "depth" : 1, ... }
    ],
    "reachability" : {
      "path" : [ "Presentation.HomeView", "Domain.UserService" ],
      "state" : "reachable",
      "suppressedByBaseline" : false
    },
    "truncated" : { "dependsOn" : false, "members" : false, "usedBy" : false },
    "usedBy" : [
      { "qualifiedName" : "Presentation.HomeView", "module" : "Presentation", "kind" : "struct",
        "edges" : [ "call" ], "depth" : 1, ... }
    ]
  },
  "status" : "found"
}
```

이 출력이 일부러 지키는 다섯 가지가 있습니다.

- **지워도 된다고 말하지 않습니다.** `state`는 그래프에 대한 사실입니다 — `retained`,
  `retainedByMember`, `reachable`, `unreachable`, 그리고 선언이 심볼 레벨 도달성 그래프에 없을 때의
  `unknown`(근거가 없다는 뜻이지 미사용이 아닙니다). 그것이 삭제 가능을 뜻하는지는 판단의
  영역이며, 보존 근거는 값으로 줍니다(`"reason": "interfaceBuilder"`). 판단은 받는 쪽의
  몫입니다.
- **모든 답에 이 분석이 보지 못한 것을 싣습니다** — `notFound`에도 싣습니다. Objective-C로
  선언된 이름을 물었는데 "그런 것 없다"는 답만 받으면, 없는 것과 이 도구가 못 보는 것을
  구분할 수 없습니다. `limitations`는 일반론을 나열하는 것이 아니라 *당신의 프로젝트*를
  그래프와 같은 include/exclude 범위 안에서 세어 만듭니다. 알릴 것이 없으면 조용합니다.
  알리는 것은 Objective-C 소스, Interface Builder 문서, 인덱스 유닛이 쓰인 뒤 편집된 소스,
  `retain_public`이 꺼진 채 라이브러리 제품을 내보내는 패키지, 따라가지 않은 루트 밖 디렉터리
  링크, 기본보다 좁힌 경로 필터, 간선 종류 필터입니다 — 어느 것이든 `usedBy`가 빈 이유일 수
  있습니다. 기본 제외만으로는
  세지 않습니다 — 그것은 선택한 범위 축소가 아니라 잡음 제거 장치이고, 모든 프로젝트에서
  울리는 경보는 무시됩니다. 파일을 포함한 관측 유닛 중 가장 오래된 시각을 비교해 공유
  소스의 한 문맥만 재빌드해도 다른 문맥의 낡은 사실을 가리지 않게 합니다. 선언이 없어도
  범위 안의 헤더 의존성과 삭제된 소스 경로를 추적합니다. `unindexed-sources`는 유닛을
  찾지 못한 파일을, `missing-sources`는 인덱스에 있지만 사라진 파일을 셉니다. 이 경고는
  정렬된 프로젝트 상대 경로를 싣고 제어 문자를 이스케이프합니다. 경고마다 최대 64개,
  JSON 경로 배열의 UTF-8 8 KiB까지 표시하고 나머지는 `omitted-paths` 수로 알립니다.
  전체 파일 개수는 그대로 유지합니다. 스냅샷의 선택 필드
  `oldestIndexedFileDates`는 기존 최신 시각 API인 `indexedFileDates`와 별개입니다.
  옛 문서·공급자는 최신 시각으로 폴백하므로 여러 문맥의 신선도를 증명하지 못합니다.
  관측 유닛만 다루며 빌드하지 않은 구성은 알 수 없습니다. 이름 변경·증분 빌드 후 남은
  옛 유닛은 경고를 유지할 수 있으므로 이를 지우려면 새 인덱스를 만드세요.
  기본 Clang 분석 경로는 프로젝트·경로 필터 범위 안의 실제 `.h` record 의존성도 읽습니다.
  관측된 모든 유닛·레코드 문맥을 성공적으로 읽어야 하며 하나라도 실패하면 부분 스냅샷을 반환하지 않습니다.
  외부·제외·삭제 헤더는 프로젝트 선언으로 넣지 않습니다. raw·database 판독기는 같은 레코드 순회를 씁니다.
  선택 필드 `admittedHeaderPaths`는 날짜와 별개인 실제 헤더 레코드 admission 근거이며 캡처·루트 이동에도 남습니다.
  스냅샷 병합은 모든 입력이 확인한 교집합만 남겨 한 공급자의 불완전한 문맥을 다른 성공으로 가리지 않습니다.
  옛 문서·알 수 없는 admission, 기본 그래프에서 걸러지는 시스템 문맥, 같은 유닛·헤더에 읽은 record 없이
  file 의존성만 있는 관측 문맥과
  인덱스 없는 헤더는 `header-projection` 경고를
  유지해 테스트 축소와 닫힌 세계 완전성 주장을 막습니다. 다른 유닛의 record로 file-only 문맥을 확인하지 않습니다.
  admission이 있어도 신선도·런타임 한계는 남고
  빌드하지 않은 구성은 알 수 없습니다. `unreadable-sources`는 나머지 읽기 실패를 알립니다.
  그 파일의 선언은 접근을 복구하고 다시 분석할 때까지 `sourceUnavailable` 근거로 보존합니다.
  이 한계들은 `dead` 리포트에도, 나머지 발견 게이트에도 실립니다 — `cycles`와 `rules`는
  내보내는 모든 형식에 함께 싣고, `metrics`는 JSON의 같은 `limitations` 키와 표 아래
  `Limitation:` 줄로 실습니다. 분석이 눈먼 채 통과하는 게이트는 게이트가 해서는 안 되는
  단 하나의 일입니다.
- **팀이 이미 받아들인 베이스라인은 그렇다고 표시합니다**(`suppressedByBaseline`). 이미
  내린 결정을 다시 심사하지 않게 합니다. 실제로 보고되었을 선언에만 붙습니다.
- **이웃에 닿는 관계는 하나만 고르지 않고 전부 줍니다.** 호출하면서 동시에 오버라이드하는
  서브클래스는 `"edges": ["call", "overrides"]`로 옵니다. 하나만 보고하면 절반의 그림으로
  지우게 됩니다.
- **이름이 여러 선언에 걸리면 추측하지 않고 후보를 돌려줍니다.** USR이나 `타입.멤버`로 다시
  물으면 됩니다.

```console
$ cartograph query Client
{
  "candidates" : [
    {
      "kind" : "class", "module" : "Network", "qualifiedName" : "Network.Client",
      "location" : { "column" : 7, "line" : 12, "path" : "/p/Network/Client.swift" },
      "usr" : "s:7Network6ClientC"
    },
    {
      "kind" : "class", "module" : "Storage", "qualifiedName" : "Storage.Client",
      "location" : { "column" : 7, "line" : 4, "path" : "/p/Storage/Client.swift" },
      "usr" : "s:7Storage6ClientC"
    }
  ],
  "level" : "symbol",
  "limitations" : [ ... ],
  "requested" : "Client",
  "status" : "ambiguous"
}
```

후보에는 종류·모듈·선언 위치가 실립니다. `qualifiedName`이 `모듈.이름`이라 소유 타입이 빠지기
때문입니다. 실제 앱에 `body`를 물으면 후보 127개가 나오고 그중 122개가 글자까지 같은
`HealthMap.body`입니다 — 그것들을 가르는 것이 위치입니다. 그다음 USR을 통째로 복사하는 대신
`타입.멤버`로 되물을 수 있습니다 — `cartograph query PersistentMapTabHost.body`. 중첩은 깊이
제한 없이 되고(`Outer.Inner.leaf`), 가장 바깥 부분은 모듈 이름이어도 되며, 중간 컨테이너는
빼도 됩니다. 그래도 여럿에 걸리면 추측하는 대신 다시 후보를 줍니다. 익스텐션에 선언된
멤버는 확장 대상 타입의 이름으로 답합니다. `container`는 답을 그 자체로 완결되게 합니다 —
`qualifiedName`을 그대로 다시 물으면 122개가 다시 나오지만, `container`에 멤버 이름을 붙이면
정확히 하나가 됩니다. 후보는 파일과 줄 순서로 옵니다 — 사람이 후보를 가를 때 보는 것이
위치이기 때문입니다. `dead --explain`은 앞의 20개만 찍고 몇 개를 접었는지 말합니다.

`members`와 `declaredIn`은 포함 관계를 싣습니다. 사용 관계가 아닙니다. 심볼 레벨 그래프에서
타입 자신의 의존은 멤버가 들고 있으므로, 클래스의 `dependsOn: []`은 정상이며 그 클래스가
아무것도 의존하지 않는다는 뜻이 아닙니다 — `members`를 따라가면 됩니다.

`--depth`는 각 방향으로 간선을 몇 개까지 따라갈지, `--limit`은 이웃을 몇 개까지 담을지
정합니다. 각 이웃의 `depth`는 몇 걸음 떨어져 있었는지를, `truncated`는 한도에 걸렸는지를
알려 줍니다. 도달성은 항상 심볼 레벨 그래프에서 계산합니다 — `query`는 `--level`을 받지
않으므로 응답의 `level`은 항상 `"symbol"`입니다. 이웃의 `location`은 대상을 쓰는 자리가 아니라
그 이웃이 *선언된* 자리입니다. 값이 없는 필드는 `null`로 두지 않고 키 자체를 뺍니다 —
최상위 선언의 `declaredIn`, 보존되지 않은 선언의 `reason`, 도달하지 않은 선언의 `path`,
그리고 `status`에 따른 `result`와 `candidates`가 그렇습니다.

`usedBy`·`dependsOn` 이웃의 선택 필드 `referenceEvidence`는 실제 참조 위치, 간선의 양끝점,
중간 심볼 `viaUSR`, 근거 출처를 제공합니다. 모든 최단 홉 근거를 유지하므로, 간접 이웃이
대상을 직접 참조한 것처럼 표시하지 않습니다. 위치를 모르면 키가 없는 채로 둡니다. 이웃당
최대 20개, 결과당 최대 200개의 근거를 담으며, `totalCount`·`omittedCount`는 이웃 절단과
별도로 셉니다.

선택 필드 `localFunctionDiagnostics`는 구분되지 않은 지역 함수를 이름·선언 위치·소유자·
원인·권장 조치로 알려 줍니다. 상세가 있으면 모든 `status` 응답에 실리며, 최대 50개와
전체·생략 개수를 함께 싣습니다. 선택 근거가 없다는 것은 생산자가 제공하지 않았다는 뜻이지
완전성의 증명이 아닙니다. [전체 계약](docs/QUERY-EVIDENCE.md)을 보세요.

없는 이름을 물으면 종료 코드 64로 끝납니다 — 스크립트의 오타가 "아무도 안 씀"으로 조용히
넘어가지 않게 하기 위해서입니다.

#### `--batch` — 인덱스를 한 번만 읽고 여러 선언을 묻습니다

```bash
cartograph query --batch requests.json
```

`requests.json`은 이름이나 USR을 담은 JSON 배열입니다 — 1~1000개, 최대 1 MiB. 미사용 목록을
하나씩 훑으면 이름마다 프로세스 하나와 인덱스 읽기 한 번이 듭니다 — 답은 싸고 준비가
비쌉니다. 7,466개 심볼의 앱에서 발견 43건을 전부 물었을 때, 하나씩은 19.6초, 배치는
0.47초였고 답은 같았습니다.

<!-- dead-to-batch-example -->
```bash
sweep_dir="$(mktemp -d "${TMPDIR:-/tmp}/cartograph-sweep.XXXXXX")" &&
cartograph dead --report-format json > "$sweep_dir/dead.json" &&
jq '[.diagnostics[] | select(.ruleIdentifier == "unused-symbol") | .subject]' \
  "$sweep_dir/dead.json" > "$sweep_dir/requests.json" &&
if jq -e 'length == 0' "$sweep_dir/requests.json" >/dev/null; then
    echo "No unused-symbol findings to query."
elif jq -e 'length <= 1000' "$sweep_dir/requests.json" >/dev/null; then
    cartograph query --batch "$sweep_dir/requests.json"
else
    echo "Split $sweep_dir/requests.json into batches of at most 1000 requests before querying." >&2
    exit 64
fi
```

`unused-symbol` 진단만 고릅니다. `unused-import`와 `superfluous-ignore`의 subject는
`query`로 찾을 선언이 아니라 import나 무시 주석을 식별합니다. 빈 요청 배열은 유효하지
않으므로 발견이 없는 리포트에서는 질의를 건너뜁니다. 1000건을 넘으면 전체 배열을 각각
1~1000개, 1 MiB 이하의 JSON 배열로 나누고 파일마다 질의하세요. 발견을 잘라 버리지
마세요. 각 배치는 자기 스냅샷을 읽습니다.

발견이 있는 리포트의 배치 응답은 다음과 같습니다.

```console
{
  "format" : "symbol-query-batch",
  "results" : [ { "level" : "symbol", "requested" : "s:3App4FooV", "status" : "found", ... } ],
  "version" : 1
}
```

결과는 요청 순서대로, 중복을 그대로 두고 옵니다 — 부르는 쪽이 두 배열을 인덱스로 짝지을 수
있어야 하기 때문입니다. 각 원소는 단일 `query`가 내는 것과 똑같습니다. `ambiguous` 이름은
실패가 아니라 정상 결과입니다. `notFound` 결과에도 `candidates`가 실립니다 — 그래프에서
가장 가까운 이름들에 `qualifiedName`·USR·위치를 얹어 주므로, 오타는 다른 검색 없이 되물을 수
있습니다. 단건 질의는 표준 오류에 요청한 이름과 그 추천을 보여 줍니다. 하나라도 찾지 못하면
종료 코드는 64지만 **모든** 결과는 돌려줍니다 — 오타 하나가 나머지 마흔둘의 답을 버리게
하지 않습니다. 잘못된 요청 파일은 인덱스를 열기 전에 거부되고 2가 아니라 64로 끝납니다 —
분석 실패가 아니라 인자의 문제이기 때문입니다. 찾지 못한 이름들은 표준 오류에 적히므로,
실패한 스윕 때문에 JSON을 다시 diff하지 않아도 됩니다.

배치는 하나의 스냅샷으로 모든 요청에 답합니다. 하나씩 도는 스윕은 재빌드를 가로질러 절반의
질문을 다른 인덱스로 답할 수 있습니다.

이 형식은 dartograph가 쓰는 `symbol-query-batch` v1입니다 — 에이전트가 언어마다 다른 응답
모양을 배우지 않게 하기 위해서입니다.

`dead --report-format json`에도 같은 `limitations` 목록이 실립니다 — 미사용 목록에서 출발하는
스윕이 항목마다 `query`를 부르지 않고도 그래프가 보지 못한 것을 봅니다. `cycles`·`rules`·
`metrics`도 마찬가지입니다 — 이들 역시 CI 게이트입니다. CI가 읽는 형식들은 같은 방법으로
목록을 싣습니다 — `text`는 요약 줄에 개수를 세고 그 뒤에 `limitations:` 블록을 붙이고,
`xcode`는 위치 없는 `note:`를 내고, `github-actions`는 파일 없는 `::notice`를 내어 실행
요약에 달리게 하고, `sarif`는 `runs[].invocations[].toolExecutionNotifications`에 담습니다.
종료 코드도 발견 수도 바뀌지 않습니다. `checkstyle`만 예외입니다 — 스키마에 파일의 오류가
아닌 자리가 없고, 억지로 넣으면 소비자가 보는 발견 수가 늘어납니다. 한계가 필요하면 다른
형식과 함께 쓰세요.

### `impact` — 수정 전에 영향 범위 검토

```bash
cartograph impact UserService
cartograph impact UserService --depth 3 --limit 500 --format json
cartograph impact --file Sources/Features/Home.swift --file Sources/Router.swift
cartograph impact --since origin/main --format json
cartograph impact UserService --before .cartograph/before.json --format json
```

선택 모드는 정확히 하나만 고릅니다 — 선언 하나 이상, `--file` 경로 하나 이상, 또는
`--since <revision>`. 파일 경로는 현재 작업 디렉터리를 기준으로 풉니다. Git 모드는 커밋·
미커밋 추적 변경과 새 파일을 모두 포함하며, 삭제된 경로와 이름 변경의 양쪽 경로도 시드로
남깁니다 — 사후 트리만 남은 인덱스가 삭제를 `noChanges`로 바꾸지 않게 하기 위해서입니다.
모델링된 경로에는 Swift/Objective-C 소스, Interface Builder 문서, Core Data 모델 contents와
`.xccurrentversion`이 포함됩니다. 다른 변경 파일은 `limitations`에 남깁니다.

그래프는 프로젝트 전체에서 소비자를 계속 따라갑니다. `selected`는 직접 선택자와 맞은
선언이고, `changeScope`는 선택한 타입을 의미 있는 멤버와 익스텐션 멤버까지 확장한 범위입니다.
둘 다 실제로 편집했다는 뜻은 아닙니다. `affected`는 그 범위 밖의 직접·전이 소비자입니다.
항목의 `via`는 선택 범위로 향하는 바로 앞 정점이지 원래 시드와 항상 같지는 않습니다.
`depth`는 의미상 영향 단계이며 오버라이드나 프로토콜 디스패치 사슬을 접을 수 있습니다. 각
항목은 관련된 모든 간선을 싣습니다. 선택 필드 `dispatchContract`는 투영에 사용한 계약을
표시할 뿐입니다 — 직접 호출이 아니며 그 런타임 호출이 일어났다는 증명도 아닙니다.

현재 `impact`와 `affected`는 정확한 컴파일러 호출 위치와 신선한 `self` 구문이 서로 다른
final Swift 수신자를 증명할 때 공유 base 디스패치 경로를 정밀화할 수 있습니다. 선택 필드
`receiverPrecision`에 모드, 제외한 전이, 제한된 근거, 생략 수와 작업 예산을 남깁니다.
nonfinal·base/프로토콜·별칭·다른 객체·callable 값·런타임 경로는 보수적으로 유지합니다.
수신자 상태 충돌, 예산 초과 또는 최종 소스 검증 실패 시 기존 전체 후보를 이유와 함께
복구합니다. 소스 결합 근거는 snapshot에 저장하지 않아 과거 질의는 보수적으로 남습니다.
[수신자 근거의 한계](Fixtures/FalsePositiveCorpus/DispatchReceivers/README.md)를 함께 보세요.
현재 소스의 지문은 과거 컴파일 입력의 증명이 아니며 후보는 테스트 생략을 허가하지 않습니다.

JSON은 `change-impact` v1 문서입니다. `status`, `selected`, `changeScope`, `affected`, `tests`,
`entryPoints`, `runtimeReview`, `summary`, `selectionIssues`, `limitations`, `truncated`를 함께
읽으세요. `selected`는 직접 선택자와 맞은 선언이고, `changeScope`는 선택한 타입을 의미 있는
멤버와 익스텐션 멤버까지 확장한 범위입니다. 둘 다 실제 편집을 뜻하지 않습니다.
`runtimeReview`는 Objective-C, Interface Builder, 동적 디스패치, 외부 브리지, 프로퍼티 래퍼,
Codable, preview와 기타 런타임 관리 경로를 수동 또는 런타임 검증 대상으로 남깁니다. 이것은
영향 가능성에 대한 근거이지 삭제 승인이나 런타임 커버리지 완전성의 증명이 아닙니다.
`--limit`은 selected/change-scope 심볼, 파일, 모듈, 선택 이슈를 포함한 각 출력 섹션에
적용되며 summary에 생략된 항목의 전체 집계를 남깁니다. `truncated.sections`가 어떤 섹션이
잘렸는지 가리키고, 깊이 절단은 별도로 표시합니다.

해결하지 못한 심볼이나 선택한 소스 파일이 있으면 문서는 `status: "incomplete"`가 되고 부분
결과를 출력한 뒤 종료 코드 64를 냅니다. 관련 타깃을 다시 빌드하거나 삭제·이름 변경 선언에
대해 변경 전 인덱스를 확인하세요. 변경 경로가 하나도 없는 기준점은 선택 배열이 비어 있는
`status: "noChanges"`를 냅니다. `impact`는 사실 보고서이므로 `--strict`, `--report-format`,
`--level`을 거부합니다. `--format`은 기본 `text` 또는 `json`, `--depth`는 1부터 128,
`--limit`은 1부터 10000입니다. `--runtime-contracts <path>`는 계약 문서를 검증한 뒤 이 영향
실행의 선언된 런타임 의존성으로만 사용합니다 — dead/query 그래프나 보존 정책을 바꾸지
않습니다.

`--before <analysis-snapshot>`을 주면 현재와 과거 그래프를 각각 분석해 `current`와 `before`
아래에 담습니다. 삭제된 선언은 과거 스냅샷에서, 새 선언은 현재 스냅샷에서 해소할 수
있습니다. 명시한 입력이 양쪽에 없거나 어느 한쪽에서 모호하면 비교는 미해결로 남습니다.
명시적 미해결은 종료 코드 64, Git에서 유도한 선택과 미해결 런타임 근거는 불완전한 분석으로
종료 코드 2입니다. 두 그래프의 간선을 합쳐 경로를 만들지 않습니다.

영향 탐색은 변경 집합의 소비자만 걷기 때문에, 변경된 두 파일 사이에서 사라진 간선은
`affected`에 나타나지 않습니다 — 양 끝점이 전부 변경 범위 안에 들어가기 때문입니다.
`scopeDiff` 절이 양쪽 변경 범위의 합집합 위에 유도된 서브그래프를 대조해 이 공백을 메웁니다.
`addedSymbols`/`removedSymbols`는 한쪽 스냅샷의 범위에만 있는 선언이고,
`addedEdges`/`removedEdges`는 한쪽 그래프에만 있는 간선 삼중(출발, 도착, 종류)입니다.
상대 그래프의 필터가 담을 수 없던 간선 종류는 보고하지 않으며, 필터가 다르면 `limitations`에
그 사실을 적습니다. 각 목록은 `--limit`으로 잘리고 `*Count` 필드와 `scopeDiff.truncated`가
잘리지 않은 실제 개수를 보존합니다.

중첩된 런타임 검토 근거와 계약 ID 목록도 출력 한도를 지킵니다. 생략하면
`externalEvidenceCount`/`externalEvidenceOmitted` 또는
`runtimeContractsCount`/`runtimeContractsOmitted`로 전체/생략 개수를 표시합니다. 호출자
생략은 생산자의 기존 `callersOmitted`에 더하며, `truncated.sections`에 `runtimeEvidence`나
`runtimeContracts`를 표시합니다.

#### Enum case 확장 검토 (0.27.0부터)

`impact --before`는 선택한 enum 확장에 대해 JSON과 text에 `enumChangeReview`를 추가합니다.
컴파일러로 귀속한 `default`/`@unknown default` switch와 유한 배열 리터럴의 `contains`,
직접 부정을 찾아 새 case가 도달할 때 검토할 위치를 보여 줍니다. case 식별자, 소스 위치,
미해결 범위를 함께 보고하며 실제 동작 버그를 확정하지 않습니다. 사용자 정의 동등성도
membership 결과에 영향을 줄 수 있습니다.

enum 근거를 지원하는 Cartograph로 변경 전 기준 스냅샷을 먼저 캡처하고, 비교 가능한 타깃과
설정으로 현재 인덱스를 다시 빌드하세요. 옛 스냅샷은 읽을 수 있지만 누락된 enum 목록을
복원하지는 못합니다. 구문 캐시 형식 15는 옛 캐시를 자동으로 갱신하지만 저장한 기준
스냅샷을 업그레이드하지 않습니다. equality/inequality, if/guard case, filter와 동적 컬렉션은
첫 범위에 포함되지 않습니다. [Enum 확장 검토와 마이그레이션](docs/ENUM-CHANGE-REVIEW.md)을
참고하세요. 새 strict 실패 조건은 추가하지 않습니다.

#### isthmus 용 다중 root 순회 (`--format language-traversal`)

```bash
cartograph impact 's:3App6ClientC6logoutyyF' 's:3App6ClientC5fetchyyF' --format language-traversal
cartograph impact 's:3App6ClientC5fetchyyF' --format language-traversal --direction dependencies
cartograph impact --format language-traversal --roots-from routes.json   # 파일(또는 - 로 표준 입력)에서 root 읽기
```

이 형식은 `isthmus trace`가 읽는 [`language-traversal` v1](https://github.com/ictechgy/isthmus/blob/main/docs/LANGUAGE-TRAVERSAL.md)
문서 하나를 냅니다. 선언 인자 전부가 입력 순서대로 root입니다. root id와 도달 정점의
`symbol.usr`는 인덱스 USR과 바이트까지 같으므로 `routes`·`bridges` 사실의 `symbol.usr`를 그대로
넘기세요. 도달 정점마다 거기에 닿는 **모든** root를 싣습니다(`roots`, 오름차순, 64개 초과 시
`rootsTruncated`). 그래서 root마다 `change-impact`를 돌리지 않고도 어느 route가 어느 화면에
닿는지 잃지 않습니다. `depth`는 가장 가까운 root까지의 거리이고, 다른 root에서 닿은 root는 자기
인덱스 없이 다른 root 기준 depth로 실립니다. `via`는 최단 경로의 목격입니다.
`--direction dependents`(기본)는 `change-impact`와 똑같이 소비자를 따라가고,
`--direction dependencies`는 그 역관계(피호출자, 계약 호출에서 구현으로)를 따라갑니다.
`qualifiedName`에는 감싸는 타입이 붙습니다(`Module.body`가 아니라 `ProfileView.body`).

근거 등급(`evidence`, 모든 도달 정점에 실림)은 root마다 성립하는 하한입니다.

| 등급 | Swift 간선 |
|---|---|
| `direct` | 컴파일러 인덱스 간선만(호출, 참조, 준수, 상속, 익스텐션, 선언된 오버라이드) |
| `bound` | 여기에 더해, 구현과 준수 타입이 인덱스 전체에서 하나뿐임을 입증한 프로토콜 요구사항 dispatch |
| `candidate` | 여기에 더해, 다른 구현으로 갈 수 있는 오버라이드·프로토콜 dispatch나 자동 발견한 런타임 연결 |

`bound`는 닫힌 세계가 필요합니다. 인덱스가 프로젝트 전체를 담지 않는다는 한계(인덱스 없는·낡은·
사라진·읽지 못한 소스, 경로·간선 필터, Objective-C 소스, 라이브러리 내보내기, 따라가지 않은 루트 밖
디렉터리 링크)가 하나라도 있으면 그런 걸음을 `candidate`로 낮추고 `dispatch-bound-unproven`을 싣습니다.
문서는 `dispatch`를 선언하지
않고 `unresolvedCalls`도 싣지 않습니다. Swift 인덱스는 매개변수·지역 변수에 담긴 클로저 호출을
기록하지 않아 잇지 못한 호출을 빠짐없이 신고한다고 주장할 수 없고, isthmus는 없는 필드를
"알 수 없음"으로 읽습니다. 외부 프레임워크나 런타임이 부르는 선언 — SwiftUI `body`, `@main`,
`@objc`/Interface Builder 연결, 외부 프로토콜 구현 — 은 역방향에서
`runtime-invoked-entry-points`에 이름을 남깁니다. 프로그램 안에 호출자가 없어 순회가 거기서
멈추며, 호출자를 지어내지 않습니다. root는 멤버로 넓히지 않습니다(타입을 주면
`container-roots-not-expanded`가 알립니다). 해석하지 못한 root는 원문을 `id`로 두고 `symbol` 없이
실리며 `root-not-found:`와 `truncated`를 더한 뒤 문서를 출력하고 64로 끝납니다. `--limit` 기본값은
계약 상한인 100000이고, `--generated-at`으로 시각을 고정하면 같은 입력이 같은 바이트가 됩니다.
`revision`은 `--revision <rev>`를 주면 그 값이고, 주지 않으면 프로젝트 디렉터리에 커밋하지 않은
변경·추적되지 않는 파일이 없을 때만 git `HEAD` 커밋입니다. 작업 트리가 더럽거나, 서브모듈이
있거나, 저장소가 아니면 싣지 않습니다 — 고친 소스 위에서 `HEAD`를 실으면 isthmus가 낡은 분석을
최신으로 읽습니다. 이 조회는 저장소의 git 필터를 끄고 빠진 객체를 받아 오지 않으므로(알려진 한계
참고), git-lfs처럼 필터로 정규화되던 파일은 더럽게 보여 revision을 싣지 않고, 확인에 필요한 객체가
partial clone에 없을 때도 싣지 않습니다. 그런 경우 `--revision`을 직접 주세요.
`graphRevision`은 심볼 그래프의 정점 id·종류, 간선, 자동 발견 런타임 연결, 닫힌 세계 판정(위치 제외)의
`sha256:` 해시라서 같은 그래프 위의 정·역방향 문서가 같은 값을 냅니다. `project`는 `routes`·`bridges`와
같은 실제 경로입니다. 제어 문자가 든 root와 `--revision`은 isthmus가 그런 id를 거부하므로 64로 거부합니다.
파일·`--since`·`--before`·런타임 근거 입력은 `change-impact`의 입력이라 이 형식에서는 거부합니다.

`--roots-from <file|->`는 root를 파일에서, `-`면 표준 입력에서 더 읽습니다. route-call 심볼 수천 개를
넘겨도 인자 길이 상한에 걸리지 않게 하려는 것입니다. kartograph `--roots-from`과 같은 입력 — JSON 문자열
배열, 또는 사실의 `symbol.usr`를 문서 순서대로 root로 쓰는 bridge-facts 문서(`symbol.usr`가 없는 사실은
건너뛰고 그 수를 stderr 안내로 알립니다) — 에 더해 줄 형식도 받습니다: 한 줄에 root 하나, LF·CRLF,
앞뒤 공백 제거, 빈 줄과 `#`으로 시작하는 줄은 건너뜀. 공백이 아닌 첫 글자가 `[`나 `{`면 JSON으로 읽습니다
(USR은 둘 중 어느 것으로도 시작하지 않습니다). 파일 root는 위치 인자 root 뒤에 붙고, 똑같은 문자열은 한 번만
쓰며, 입력은 16 MiB, 합친 목록은 root 10000개까지입니다. 파일은 인덱스를 열기 전에 읽고 검사하며, 없거나
읽지 못하는 파일, 깨진 JSON, UTF-8이 아닌 텍스트, 크기 초과, 빈(공백뿐인) root, 제어 문자(탭과 홀로 선 CR은
떼지 않으므로 조용히 고치지 않고 거부합니다), root가 하나도 없음은 모두 사용 오류(64)입니다.
`--format language-traversal`과 `--format agent`에서만 받습니다.

#### 코딩 에이전트용 압축 출력 (`--format agent`)

```bash
cartograph impact 's:3App6ClientC5fetchyyF' --format agent                            # [IMPACT]: 소비자
cartograph impact 's:3App6ClientC5fetchyyF' --format agent --direction dependencies   # [REACH]: 피호출자
```

```text
[IMPACT] Client.fetch (Sources/Client.swift:3) | reached:27 | depth:4
  d1 Sources/Screen.swift:4 Screen.body [direct] | var body: some View {
  ... +26 more (re-run with --format json for full list)
unknown: 2 repo-wide limitation(s) (see --format json)
```

`language-traversal`과 같은 순회를 도달 선언당 한 줄로 냅니다. 깊이, 위치, 이름, 근거 등급, 그리고 읽을 수 있으면
선언이 있는 소스 줄의 앞 72자입니다. `--limit`은 보여 줄 줄 수(기본 20, 최대 10000)이고 `reached:`는 항상 순회
전체의 개수입니다. 깊이로 잘리면 첫 줄에 `truncated:depth`가 붙고, 해석하지 못한 root는 `not-found:`에 적은 뒤 64로
끝납니다. `--direction dependencies`나 `--roots-from`을 쓰면 `json`이 그 옵션을 받지 않으므로 안내가 `json` 대신
`language-traversal`을 가리킵니다. `json`은 `change-impact` 보고서라서 타입 root를 멤버까지 넓히고 `--limit`(기본
200)도 따로 있습니다. 이 텍스트는 읽기용이며 교환 계약이 아닙니다.

### `affected` — 이 변경에 도달하는 테스트

```bash
cartograph affected --since origin/main            # 이 브랜치 변경에 닿는 테스트
cartograph affected UserService                    # 선언 하나에 닿는 테스트
cartograph affected --file Sources/Net/Client.swift --format json
```

CI가 반복해서 묻는 질문은 impact보다 좁습니다 — **이 변경에 어떤 테스트를 돌려야 하나?** 이
명령은 `impact`와 같은 시드(선언·파일·`--since`)에서 출발해 소비자를 따라가다 테스트 선언
(XCTest 또는 swift-testing)을 만나면 그 거리와 도달 경로를 보고합니다:

```console
$ cartograph affected UserService
affected: 2 test declaration(s) reach this change — 11 affected symbol(s), 1 test file(s), 3 in change scope
  Tests/UserServiceTests.swift:42 App.UserServiceTests.testSelectsData() (depth 2 via App.Loader, dependent [call])
  Tests/UserServiceTests.swift:77 App.UserServiceTests.testRefresh() (depth 3 via App.Loader, dependent [call])
```

변경이 직접 건드린 테스트 파일은 depth 0의 `changed`로 올라옵니다. 테스트가 하나도 닿지 않으면
그 사실을 명시합니다 — 빈 목록은 그래프에 대한 진술이지 기존 테스트가 그 동작을 덮는다는 증거가
아니며, 모든 응답에 그 문장과 분석 한계가 함께 실립니다. 시드 선택·컨테이너 확장·디스패치 투영·
자동 발견 런타임 연결·깊이 제한은 기본 `impact` 명령과 같은 규칙을 씁니다. XIB·스토리보드·지원하는
Core Data 리소스 변경은 연결된 Swift 선언을 먼저 고른 뒤 소비자를 따라갑니다. `affected`는
`impact`의 선택적 계약·실행 추적 파일을 받지 않습니다.

자동 발견 관계는 `automaticRuntime`으로 남으며 컴파일러 호출이나 실행 관측으로 표현하지 않습니다.
이 연결로 직접 도달한 테스트에는 선택적 `runtimeEvidence`와, 한도로 생략했으면
`runtimeEvidenceOmitted`가 실립니다. `--limit`는 선택·테스트·요약의 모든 출력 목록을 제한하며,
미해결 입력의 후보들은 문서 전체 예산 하나를 공유합니다. `summary`의 전체 개수는 유지하고
`truncated.sections`에 생략한 모든 영역을 적습니다.

`--format xcodebuild`는 답을 `-only-testing:` 인자로 바꿔 한 줄에 하나씩 출력합니다. 스크립트에
그대로 넘길 수 있습니다:

```bash
xcodebuild test -scheme App $(cartograph affected --since origin/main --format xcodebuild)
```

```console
$ cartograph affected negate --format xcodebuild
-only-testing:CalcTests/AddTests/testNegate
```

틀린 클래스나 메서드는 없는 것보다 나쁩니다 — 없는 클래스를 받은 xcodebuild는 테스트를 하나도
돌리지 않고 성공으로 끝납니다(Xcode 27.0 실측). 그래서 정확한 XCTest 상속과 컴파일러 메서드 표식 및 그래프 조건이 확인된 식별자만 좁힙니다. 테스트
클래스가 `Module/Class`로, 테스트 메서드가 `Module/Class/method`로 좁혀지는 것은 그 클래스가 하위
클래스 없는 최상위 XCTest 클래스이고(하위 클래스는 상속한 테스트를 자기 이름으로 실행하므로 상위
클래스 식별자로는 빠집니다) Objective-C 런타임 이름이 소스 이름과 같으며, 메서드가 인덱스가 XCTest로
표시한 인자 없는 `test…` 메서드일 때뿐입니다. 클래스는 이런 메서드를 직접 소유하거나 상속해야 합니다.
구문 보존 표식과 옛 스냅샷은 후보를 유지하지만 선택자를 증명하지 않습니다. 그 밖에 도달한 테스트는 테스트 모듈 전체를 고릅니다 —
Xcode 릴리스마다 식별자 형식이 달라진 swift-testing 함수, 중첩 클래스, `@objc(…)`로 이름을 바꾼
클래스가 그렇습니다. 이렇게 넓힌 테스트 수와 분석 한계는 표준 오류로 알립니다. `edge_kinds`나
경로 필터로 좁힌 그래프는 영향을 받는 모든 테스트 모듈을 확인할 수 없으므로 선택 전체를 거부합니다.

`uncertain-test-identity`는 후보를 넓힌 이유를, `test-target-assumption`은 프레임워크 신원과
테스트 타깃 소속이 다르다는 한계를 알립니다. 일반 라이브러리에도 XCTest 하위 클래스가 있을 수 있습니다.
모듈 이름을 xcodebuild 테스트 타깃 이름으로 씁니다. SwiftPM 테스트 타깃과, 이름이 올바른 식별자인
Xcode 타깃에서는 둘이 같습니다. `My App Tests` 타깃의 모듈은 `My_App_Tests`입니다. 없는 클래스와
달리 없는 타깃은 요란하게 실패합니다 — xcodebuild가 "isn't a member of the specified test plan or
scheme"으로 멈추므로, 그런 프로젝트는 조용히 빈 실행이 아니라 불일치를 봅니다. 그때는 JSON 출력을
쓰세요. `--limit`·`--depth`로 목록이 잘렸거나 풀지 못한 입력이 있으면 인자를 하나도 출력하지 않고
종료 코드 2로 끝납니다(이름을 찾지 못한 선언은 여전히 64). 소스 누락·읽기 실패, 낡거나 없는
인덱스 유닛, 빈 인덱스, 경로·간선 필터로 좁힌 범위, 따라가지 않은 루트 밖 디렉터리 링크도 인자 없이
종료 코드 2로 끝납니다. 읽지 못한
소스가 런타임 사실을 하나도 만들지 못했어도 검사합니다. 자동 런타임 분석이 미해결·낡음·미지원
상태일 때도 누락된 경로로 추가 테스트가 닿을 수 있으므로 선택을 거부합니다.
`-only-testing:` 인자가 없으면 xcodebuild는 모든 테스트를 돌립니다. 실행 범위를 좁히기 전에
`runtime discover`를 검토하고 다시 빌드하세요. 이런 공백 없이 닿는 테스트가 없을 때는 아무것도
출력하지 않고 0으로 끝납니다. 실행을 건너뛰려는 목적이면 JSON의 `summary.testCount`를 확인하세요.

XCTest의 setUp/tearDown 의존성은 해당 클래스를 선택하며, 상속된 생명주기와 다른 테스트 모듈의
하위 클래스 실행도 포함합니다. 상속 테스트 메서드도 하위 클래스 실행을 보존합니다.
`automaticRuntime` 근거의 `xctest-lifecycle:`·`xctest-inherited-test:` ID는 정적인 실행 계약이며
관측된 호출이 아닙니다. 쓰이지 않는 일반 도우미는 소유 클래스를 선택하지 않고 포함 간선은 사용과 구분합니다.

소스 신선도·읽기 검사는 Swift·Objective-C/Objective-C++ 구현과 프로젝트 헤더를 포함합니다.
인덱스 유닛이 없는 헤더는 불확실성으로 남습니다. Swift 변경과 JSON 픽스처·빌드 설정 등 모델 밖 변경이
섞이면 부분 선택자를 내지 않고 종료 코드 2로 끝냅니다. 모델 밖 변경만 있으면 빈 선택자로 모든 테스트를
실행하는 기존 종료 코드 0 계약을 유지합니다.

### `snapshot` — 분석 입력 캡처

Git 루트에 있는 SwiftPM 패키지는 릴리스 archive와 소스 checkout에 포함된 helper로 두 개의
새 worktree·인덱스를 만들어 실제 patch를 비교할 수 있습니다.

```bash
python3 /path/to/cartograph/Scripts/cartograph-git-impact.py --project . --base origin/main --head HEAD
python3 /path/to/cartograph/Scripts/cartograph-git-impact.py --project . --base HEAD --working-tree
```

`--base`는 정확한 commit 비교이며 `--since`의 merge-base 선택과 다릅니다. 호출자의 checkout은
전환하지 않고 새 외부 디렉터리에 worktree, snapshot, 로그, `impact.json`을 보존합니다.
`--cartograph`로 실행 파일, `--output`으로 새 출력 디렉터리를 지정할 수 있습니다. 작업 트리 모드는
staged·unstaged·untracked 파일을 포함합니다. ignored 파일, symlink, submodule, Xcode 프로젝트나
저장소 하위 패키지는 수동 capture를 사용해야 합니다. 의존성 lockfile을 먼저 확정해야 하며,
빌드 도중 소스 트리가 바뀌면 캡처를 거부합니다. 빌드는 패키지 도구를 실행하므로 신뢰하는 코드에 사용하세요.

0.29 Homebrew formula 갱신 뒤에는 `$(brew --prefix cartograph)/libexec/cartograph-git-impact.py`를
Python 3.10+로 실행합니다. 이전 formula는 바이너리만 설치하므로 버전이 맞는 릴리스 archive나
소스 checkout의 helper를 사용하세요.

`changeInput`은 양쪽 commit·내용 SHA-256·빌드 중 소스 안정성·준비/분석 비용·모델 밖 변경을
기록합니다. 전체 시간에는 파일 준비·빌드·분석이 포함되며, 변경 선택은 비추적 복원 파일까지
포함한 양 끝점의 바이트와 실행 비트를 비교합니다. 내용 지문은 추적 파일과 무시되지 않은
비추적 일반 파일만 다룹니다. 무시된 입력·외부 의존성·도구체인·환경은 이 지문에 묶이지 않습니다.
파일 seed는 파일 전체 선언을 선택하므로 정밀도 한계를 남깁니다. 설정 변경과 빈 결과를
안전 판정으로 바꾸지 않으며 연결된 테스트는 실패 예측이나 생략 허가가 아닙니다. 일반 `--since`는
`--before`를 주지 않으면 현재 그래프만 탐색합니다. JSON의 선택 필드 `input`은 현재/과거 구분,
`unknown`/`stale` 신선도, 선택 정밀도, 깊이·출력 한도를 보존합니다. 옛 snapshot도 계속 읽습니다.
MCP `cartograph_impact`에도 `before: ".cartograph/before.json"`을 줄 수 있습니다. snapshot은
설정한 프로젝트 안의 JSON이어야 하며 현재 세션 지문과 과거 캡처 출처가 구분됩니다.

```bash
cartograph snapshot --revision before-change -o .cartograph/before.json
cartograph snapshot --runtime-contracts runtime-contracts.json -o .cartograph/before.json
```

v2 스냅샷은 자동 런타임 사실과 캡처 시점의 신선도, 보강된 컴파일러 인덱스, 간선 선택, 측정한
한계, 외부 보존 근거와 선택적 런타임 계약 선언을 저장합니다. `--revision`은 사용자가 주는
라벨입니다. 생략하면 확인 가능한 깨끗한 Git HEAD를 기록하고, dirty이거나 알 수 없으면 revision을
생략합니다. 선택 필드 `inputFingerprint`는 캡처한 소스·설정·인덱스의 내용 지문이며 캡처 전후
일관성을 검사합니다. 외부에서 전달한 Kit 컨텍스트(Core Data 근거 컨텍스트 포함)는 로드 세대를
확인할 수 없으므로 지문을 생략하고 입력 식별 한계를 남깁니다.
라벨이나 지문만으로 컴파일러가 같은 소스 바이트를 읽었다고 보장하지 않으며
인덱스 신선도 한계는 그대로 남습니다. 과거 소스 파일은 다시 읽지 않습니다.
정확한 파일 선택은 `impact --files-from <JSON 배열 파일>`로 전달할 수도 있습니다. 빈 배열은
빈 patch를 그대로 보존합니다. 최대 10000개 경로, 1 MiB이며 선언 인자·`--file`·`--since`와
함께 사용할 수 없습니다.
Git helper는 불완전한 결과도 보존한 보고서 경로를 출력한 뒤 종료 코드 2를 반환합니다.
`changeInput.analysisExitCode`에는 실제 분석기의 종료 상태가 남습니다.
스냅샷은 심볼 그래프와 JSON으로 고정되므로 `--level`, `--report-format`, `--strict`,
`--since`, `--baseline`을 거부합니다.

이전 v1 스냅샷도 읽을 수 있으며 자동 런타임 근거가 없다는 한계를 명시합니다. 스냅샷은
기본 제한은 계속 128 MiB입니다. 큰 프로젝트는 `snapshot`과 `impact --before` 양쪽에
`--snapshot-max-mib 512`를 지정하세요(범위 1–1024 MiB). Git capture helper도 같은 옵션을
두 캡처와 비교에 전달합니다. MCP `cartograph_impact`는 `before`와 함께 `snapshotMaxMiB`를
받으며 범위와 기본값이 같습니다. 끝 줄바꿈을 포함한 압축하지 않은 JSON 파일 전체를 셉니다.
읽기는 한도+1 바이트에서 멈추고 초과·잘림·손상·압축 입력을 거부하며 자동 압축 해제는 하지 않습니다.
인코딩·디코딩은 여전히 JSON과 그래프를 메모리에 구성하므로 **RSS 제한이 아니라 파일 크기 예산**입니다.
한도를 높이면 파일 크기의 몇 배에 이르는 메모리가 필요할 수 있습니다. 라이브러리의 `decode(from:)`는
기본값을 유지하며 `decode(from:maximumBytes:)`와 `encoded(maximumBytes:)`로 같은 예산을 선택할 수 있습니다.
런타임 `expectedValue`는 저장하지 않습니다. 현재 런타임 계약이 삭제한
대상을 계속 요구한다면 과거 호출자가 확인되어도 그 계약 오류는 남습니다.

### `check` — 한 문맥에서 CI 점검

```bash
cartograph check --strict
cartograph check --since origin/main --strict
cartograph check --report-format json
```

`check`는 인덱스 문맥 하나를 읽고 미사용 코드, 모듈 순환, 타입 순환, 설정된 레벨의 규칙을
실행합니다. 모듈 그래프가 깨끗해도 타입 순환은 항상 검사합니다. `--since`는 이 명령에서도
발견 위치를 거르는 렌즈이며 증분 분석이 아닙니다. JSON에는 점검별 요약, 정렬된 진단 목록,
공통 한계와 모든 임계값 초과가 담깁니다.
전체 CI 게이트에서는 `--since` 없이 `check --strict`를 사용하세요. 범위를 지정한 순환 진단은
구성원 파일 중 하나가 바뀌었을 때 그 순환을 포함하지만, 범위 지정 진단이 PR의 모든 영향을
검사했다는 뜻은 아닙니다.

### `serve` — MCP로 에이전트 도구 제공

```json
{
  "mcpServers": {
    "cartograph": {
      "command": "cartograph",
      "args": ["serve", "--project", "."]
    }
  }
}
```

`serve`는 stdio만 사용하며 네트워크나 서버 주도 요청을 만들지 않습니다. 최신 `2026-07-28`
요청의 요청별 `_meta` 프로토콜·클라이언트 능력 필드와 지원되는 레거시 초기화를 함께
받습니다. 세션은 늦게 만들어 빌드 전에도 discover와 도구 목록을 제공합니다.
`cartograph_status`, `cartograph_query`, `cartograph_impact`, `cartograph_affected`, `cartograph_check`,
`cartograph_runtime_discover`는 `{ "session": ..., "result": ... }` 봉투를 쓰고(status는
메타데이터를 직접 반환), 인덱스 입력이 바뀌면 다시 준비합니다. 입력 지문은 자동으로
최대 1초에 한 번만 다시 검증하며, 그 창 안의 호출은 마지막으로 검증된 세대로 응답합니다.
창 길이는 `--session-freshness-interval <초>`로 조절하고(`0`이면 요청마다 다시 검증,
`[0, 86400]` 밖의 값은 거부), 편집 직후 즉시 반영이 필요하면 `cartograph_status`에
`refresh: true`를 넘겨 창을 우회할 수 있고, 이어지는 도구 호출은 새로 만든 세대로
응답합니다. 서버가 빌드를 시작하지는 않습니다. query는 `symbols × limit` 공통 예산을
1000으로 제한하고, MCP 배치는 추가로 모든
결과에 걸쳐 참조 근거 200개와 지역 함수 상세 50개의 예산을 공유합니다 — 결과별 전체·생략
개수는 유지되며, 더 필요한 근거는 해당 심볼을 다시 질의해 확인할 수 있습니다. check는
limit을 받으며 진단이 잘려도 전체 발견 수를 보고합니다.
요청은 1 MiB, 인코딩한 응답은 4 MiB로 제한합니다. 너무 큰 응답은 범위나 limit을 줄이라는
명시적 오류를 내며 조용히 자르지 않습니다. 런타임 계약 라벨은 UTF-8 256바이트, 심볼·값은
4096바이트가 상한이므로 비ASCII 문자에도 바이트 제한이 적용됩니다. 빈 기대 값은 허용합니다.

준비된 세션은 장치·inode·크기·나노초 수정/변경 시각·권한·실제 경로를 확인하고 파일 digest를
재사용합니다. 이 정보를 주지 못하는 파일 시스템은 내용을 다시 해시합니다. 소스와 인덱스
유닛 시각도 입력 지문에 포함해 신선도 보고를 갱신합니다. `include`/`exclude` 범위 밖의 소스·헤더와
Interface Builder·Core Data 리소스 중 이 저장소의 Git이 무시한 것은 경로만(무시된 심볼릭 링크는 지금
가리키는 대상까지) 지문에 들어갑니다. `source-discovery-exclusions` 한계가 그 파일들을 세기 때문입니다.
그런 파일을 만들거나 지우거나, 추적을 풀고 무시하거나, 무시된 링크의 대상을 바꾸거나 대상이 사라지면 새
세대가 됩니다. 범위 밖이어도 이 저장소의 Git 목록에 있는 파일과, 중첩 저장소·서브모듈·worktree(자기 `.git`이
있는 디렉터리) 안으로만 닿는 범위 밖 파일은 들어가지 않습니다. 소스 발견은 그 디렉터리로 내려가지 않고, 지문은 그
`.git` 항목을 봅니다. 그 저장소 루트 아래 디렉터리를 가리키는 바깥의 루트 안 디렉터리 링크로도 닿는 파일은 발견이
세므로 지문에 들어갑니다. 저장소 루트 자체를 가리키는 링크는 그 링크의 `.git`이 있어 저장소처럼 건너뜁니다. 범위 안 파일은
중첩 저장소 안에 있어도(발견은 건너뛰지만) 내용까지 지문에 들어가, 편집하면 필요 없는 새 세대가 됩니다.
소스 발견은 `.git` 항목이 있는 디렉터리 항목을 모두 저장소로 세므로(링크와 저장소 중 무엇을 먼저 걷든 저장소 루트를
가리키는 링크와, 프로젝트 루트 밖 저장소를 가리키는 링크 포함), 지문도 디렉터리 항목마다 발견이 세는 경로로 그 `.git`
항목을 보며 탐색이 걷지 않는 항목도 봅니다.
그런 링크를 만들거나 루트 밖 저장소를 가리키는 링크 뒤의 `.git`이 사라지거나, 그런 링크를 트리 밖 홉을 거쳐 재지정하면
새 세대가 됩니다. 발견이 들어가지 않는 중첩 저장소 안의 그런 링크도 필요 없는 새 세대를 만듭니다. 걸은 디렉터리의 `.git`은
정확히 그 이름의 디렉터리나 파일로만 찾으므로, 대소문자를 가리지 않는 볼륨의 `.GIT`이나 FIFO·소켓 `.git`은 새 세대를
만들지 않습니다. 디렉터리는 그대로인데 대상의 종류가 바뀐 심볼릭 링크(끊어진 링크의 대상 생성, 파일이던 대상이 디렉터리로
바뀜, 대상을 잃은 디렉터리 링크)는 다시 탐색하게 합니다. 걸은 디렉터리의 디렉터리 아닌 링크는 따뜻한 확인마다 다시
봅니다(`stat` 한 번). 파일 목록 조회는 매번 수행하며,
이는 준비 과정의 캐시이지 증분 그래프 분석이나 자동 빌드가 아닙니다.

한 세대 안에서는 분석 한계, `cartograph_check` 결과, `cartograph_impact`·`cartograph_affected`가 쓰는
테스트 생명주기와 이름·파일 색인을 한 번만 만들어 재사용합니다. 그래서 모든 응답은 그 세대에서 센
한계를 `session` 봉투와 같은 목록으로 싣고, 재검증 창 안에서 한 편집은 세션이 다시 검증하면(또는
`refresh: true` 직후) `index-staleness`로 나타납니다. 예외는 인덱스 스토어 자체의 수정 시각입니다.
입력 지문은 이 시각을 보지 않으므로, 세대 안에서 이 시각이 바뀌면(스토어 루트에 항목이 생기거나
재검증 창 안에서 다시 빌드한 경우) 응답이 한계를 다시 세어 다음 세대까지 봉투와 다를 수
있습니다(예: `index-staleness`나 `external-retentions-stale` 항목).

### `runtime` — 연결 자동 발견과 실행 근거 수집

```bash
cartograph runtime discover
cartograph impact ScreenController --format json
```

계약 파일 없이 컴파일러 참조, Swift 구문, Interface Builder 객체 연결을 함께 분석합니다.
클래스·프로토콜 이름 조회, selector, `perform`, target/action, 타이머, 알림 등록/게시,
storyboard/XIB 클래스·action·outlet을 다룹니다. 불변 이름과 단순 문자열 조합을 따라가며,
동적이거나 모호한 경계는 미해결로 남깁니다. 해결된 관계, 기존 컴파일러 참조, selector 토큰,
사용자 동명 API, 낡은 입력을 구분해 보고합니다. `analyzed`라는 말이 모든 런타임 경로를
안다는 뜻은 아닙니다. `--strict`는 검토가 필요한 경계가 남으면 실패합니다.
알림 이름은 리터럴, 증명된 로컬 상수, 설치된 SDK 선언과 exact compiler USR이 일치하는
제한된 SDK 상수만 연결합니다. SDK처럼 보이는 임의 멤버와 컬렉션을 거친 이름은 미해결로
남깁니다.
기본 센터와 `NSWorkspace.shared.notificationCenter`는 안정된 신원으로 다룹니다. 지역에서 만든
센터나 nil이 아닌 object 필터는 한 직선 스코프에서 같은 불변 클래스 생성값을 사용하고
등록이 게시보다 앞선 경우만 연결합니다. 프로퍼티·매개변수 USR이 같다는 것은 객체 신원이
아닙니다.
불변 observer 토큰 별칭, 같은 분기 안의 제거와 게시, 이미 빠져나온 일반 `do`의 `defer`는
lifecycle 근거로 씁니다. 직접 `AnyCancellable.cancel()`한 검증된 publisher 구독도 종료된
것으로 봅니다. 가변·재할당 토큰, 합류 결과가 불명확한 분기, 함수 스코프 `defer`, 다른 센터,
사용자 정의 cancel은 잠재 관계를 유지합니다. 등록·구독은 여전히 콜백 실행 기록이 아닙니다.

알림 publisher는 컴파일러가 확인한 `sink`/`onReceive` 소비가 필요합니다. 직접
`NotificationCenter.notifications` 시퀀스를 쓰는 경우에는 컴파일러가 확인한 `for await`가
필요하며, 소비되지 않은 시퀀스는 검토 대상으로 남습니다. 두 형태 모두 호환되는 이름·센터·
object 근거를 요구합니다.

KVC의 리터럴 단일 키는 접근자 선택이 명확한 final `NSObject` 하위 클래스의 명시적 `@objc`
프로퍼티와 연결합니다. 점 경로는 별도 `keyPathRead`/`keyPathWrite` 연산으로 최대 16세그먼트를
전부 해소하거나 모두 미결로 둡니다. 각 중간 프로퍼티는 명시한 타입 annotation의 exact
compiler reference가 가리키는 final `NSObject`여야 합니다. 쓰기 가능성은 마지막 세그먼트에서만
요구합니다. 모든 반환 대상은 한 경로의 의존성이므로, write 결과의 중간 대상은 그 setter가
실행됐다는 뜻이 아닙니다. inline 또는 불변 local `NSPredicate(format:)`은 제한 문법이 전체
format을 소비하고, `%K`의 같은 인자 위치에 리터럴 문자열이 있고, 평가 root 타입과 predicate
생성·`evaluate(with:)` API를 컴파일러가 확인한 경우만 경로를 냅니다. collection operator,
`SUBQUERY`, 동적 format과 사용자 동명 API는 미결로 남깁니다.

표준 `Swift.Dictionary`의 불변 factory/router 레지스트리는 리터럴 문자열 키와 이름 있는
top-level 함수 값만 지원합니다. 불변 별칭은 같은 레지스트리 신원을 전달할 수 있지만
선언·함수 reference와 표준 `Dictionary` subscript를 컴파일러가 모두 확인해야 합니다. 범용
DI 규칙은 아닙니다 — 클로저, 인스턴스 메서드, 가변/동적 맵, 중복 키, 사용자 dictionary 타입,
외부 레지스트리 프레임워크는 미결로 남깁니다.

수동 Core Data 모델의 entity는 유일하게 인덱싱된 Swift `NSManagedObject` 하위 클래스와
연결합니다.
`.xcdatamodeld`는 범위 안의 contents가 하나뿐이어도 반드시 `.xccurrentversion`으로 활성 모델을
고릅니다. marker는 64 KiB 이하의 일반 비심볼릭링크 파일인 binary plist 또는 UTF-8 XML plist만
받으며, 선택이 없거나 잘못됐거나 제외됐거나 파일이 없으면 fallback하지 않습니다. 독립
`.xcdatamodel`에는 marker가 필요 없고, 비활성 버전은 migration 검토 대상으로 유지합니다.
`category` 생성은 기존 Swift 클래스의 Swift 이름과 Objective-C 런타임 이름이 모두 맞을 때만
연결합니다. 자동 생성 클래스, `customClass` fallback, 지원하지 않는 `manual` 문자열, 모호한
모듈, entity 이름만 있는 fetch 문자열은 추측하지 않습니다. 모델 내용과 `.xccurrentversion`은
세션 지문, 스냅샷, `impact --file`, `impact --since`, 과거 경로 재배치에 포함됩니다.

클래스 자동 생성 entity는 현재 빌드에 대한 명시적 근거가 필요합니다. 선택한 소스 모델과
리터럴 container 이름, main app 실행 파일, 정확한 생성 class 파일과 module로 근거를 만듭니다.

```bash
cartograph runtime prepare-coredata --model Model.xcdatamodeld --container Store \
  --executable Build/MyApp.app/Contents/MacOS/MyApp \
  --generated-source Generated/Record+CoreDataClass.swift --module MyApp \
  -o .cartograph/coredata-build-evidence.json
cartograph runtime discover --coredata-build-evidence .cartograph/coredata-build-evidence.json
```

`coredata-build-evidence` v1은 소스 모델, 선택 버전, current-version marker, main bundle의
컴파일 모델, bundle, 실행 파일, 생성 소스의 내용을 지문화합니다. 생성 USR은 정확한
파일·module에 속해야 하고 `/usr/bin/nm`이 Swift metadata symbol 정의를 main 실행 파일에서
찾아야 합니다. 동적 로드 framework에만 있는 class는 link-chain 근거가 없어 지원하지
않습니다. 이 opt-in 근거가 있으면 불변 local `NSPersistentContainer(name:)` → `viewContext` →
리터럴 `NSFetchRequest<NSManagedObject>` 경로의 fetch를 검증된 entity와 기본 포함
subentity에 연결합니다. request/entity/context를 바꾸거나 흘려내면 미결로 남깁니다.

현재 빌드의 `impact`와 `snapshot`도 같은 근거 옵션을 받으며, snapshot은 검증된 생성 소스를
과거 비교용으로 보존합니다. `--trace`와 함께 쓸 수 없고 기본 `query`·`dead` 그래프는 바꾸지
않습니다. MCP server는 `cartograph serve --coredata-build-evidence <path>`로 프로젝트 안 JSON
하나를 고정할 수 있습니다. client는 그 경로를 바꿀 수 없고 `coreDataBuildEvidence` metadata는
기본 session과 별도로 나갑니다.

`impact`는 검증한 정적 런타임 연결을 자동으로 따라가고 `automaticRuntime`에 근거를
표시합니다. 리소스 파일을 선택하면 그 연결이 참조하는 Swift 선언도 선택합니다. 이름·수신자를
모르면 간선을 추측하지 않고 한계로 알립니다.

**macOS 디버그 실행 파일**에서는 수동 계약 없이 실제 사건을 수집할 수 있습니다.

```bash
trace_dir="$(mktemp -d "${TMPDIR:-/tmp}/cartograph-trace.XXXXXX")"
cartograph runtime collect --executable .build/debug/MyApp --output "$trace_dir/runtime-trace.json" -- app-arguments
cartograph runtime discover --trace "$trace_dir/runtime-trace.json" --executable .build/debug/MyApp
cartograph impact ScreenController --trace "$trace_dir/runtime-trace.json" --executable .build/debug/MyApp --format json
```

`collect`는 설치된 Clang으로 로컬 수집기를 빌드한 뒤 지정한 실행 파일을 실행합니다.
Foundation 클래스·프로토콜·selector 조회, `performSelector` 세 형태, selector 기반 알림
등록을 수집합니다. 앱의 인자나 반환 payload는 기록하지 않으며 앱 stdout/stderr는 stderr로
전달합니다. 하위 프로세스에 상속된 계측 사건은 제외합니다. 조회·등록·정상 반환한 호출은
서로 다른 근거이며, selector 생성이 메서드 실행을, 등록이 실제 알림 전달을 증명하지
않습니다.

소스·인덱스와 실행 파일 내용이 수집 당시와 맞아야 합니다. 주입 실패, 시간 초과, 앱 오류,
사건 유실/손상, 입력 변경은 부분 결과와 종료 코드 2로 알립니다. 서명이나 entitlement를
바꾸지 않으며 hardened 앱은 주입을 거부할 수 있습니다.
설치된 **iOS 15 이상 시뮬레이터 디버그 테스트 앱**에서도 수집할 수 있습니다.

```bash
trace_dir="$(mktemp -d "${TMPDIR:-/tmp}/cartograph-trace.XXXXXX")"
cartograph runtime collect --simulator <booted-device-UUID> --bundle-id <app-bundle-id> \
  --executable <matching-build/MyApp.app/MyApp> --output "$trace_dir/simulator-trace.json" -- test-arguments
```

기기 UUID를 명시하며 기기 부팅이나 앱 설치는 하지 않습니다. 이미 실행 중인 앱은 거부하고,
설치된 실행 파일과 `--executable`이 수집 전후 같은지 검사합니다. 기본 종료 모드에서는
시나리오 뒤 `exit(0)`을 호출하는 전용 테스트 앱을 사용하세요. 앱이 충돌해도 `simctl`은 성공을
반환할 수 있으므로 앱 종료 코드와 수집 로그의 정상 완료 근거를 모두 요구합니다. 대화형 앱
강제 종료, `_exit`, 충돌, 시간 초과는 부분 결과입니다. iOS 실기기와 임의 API 전체 계측은
아직 지원하지 않습니다.

대화형 디버그 앱에서는 `--duration 30`을 추가하면 수집기 활성화 뒤 지정한 구간을 관측하고,
기록을 봉인한 다음 시작한 앱을 종료합니다. macOS와 시뮬레이터 모두 앱에 exit 호출을 추가할
필요가 없습니다. v2 trace는 `collectionComplete: false`를 유지하고 `evidenceComplete`와
`observationWindow`를 별도로 표시합니다. 봉인된 구간을 근거로 쓸 수 있다는 뜻이며 앱이나
시나리오의 성공 판정은 아닙니다. 조기 종료·봉인 실패·사건 유실·입력 변경은 미완료입니다.
봉인 뒤 반환한 호출은 구간 밖입니다. `--timeout`은 수집 상한이며 duration보다 길어야 합니다.
다른 DYLD 주입 라이브러리가 있으면 훅 충돌로 사건을 놓칠 수 있어 거부합니다. 실행 플랫폼·PID와
시뮬레이터 기기 UUID·bundle ID도 trace에 기록합니다. 실행한 경로와 계측한 API만 관측합니다.
`observedRuntime`에 근거를 분리하고 다른 빌드의 `impact --before`와 섞지 않습니다.

시나리오와 기대 결과를 명시적으로 검사하는 기존 계약 검증도 유지합니다.

```bash
cartograph runtime plan --contracts runtime-contracts.json --executable .build/debug/MyApp --strict
cartograph runtime check --contracts runtime-contracts.json --observations runtime-observations.json \
  --executable .build/debug/MyApp --strict
```

[발견·수집·계약 형식](docs/RUNTIME-CONTRACTS.md),
[알림·런타임 코퍼스](Fixtures/RuntimeDiscoveryCorpus/README.md),
[key-path 코퍼스](Fixtures/RuntimeKeyPathCorpus/README.md),
[불변 registry 코퍼스](Fixtures/RuntimeRegistryCorpus/README.md)를 참고하세요. 각 한정 집합의
지원 양성 관계는 현재 59건, 12건, 7건입니다. 서로 더해 범용 런타임 완성률로 표현할 수
없으며, 각 반례 집합의 회귀 결과일 뿐입니다.

### `dataflow` — 함수 경계를 넘는 값 흐름 추적

```bash
cartograph dataflow UserService.fetch
cartograph dataflow Worker.run --max-contexts 1024 --max-iterations 20000
cartograph dataflow 'Worker.run()' --call-depth 4
```

`dataflow`는 `query`와 다른 질문에 답합니다. 심볼 그래프와 `dependsOn` 간선의 의미는 그대로
두고, 요청한 함수 하나에 대해 제한된 별도 값 그래프를 만들어 항상 JSON으로 내보냅니다.
응답에는 호출 문맥 요약, 인자와 매개변수·반환과 호출 지점의 연결, 콜백, `inout` 쓰기, 필드
별칭이 담깁니다. 지원하지 않는 외부 호출이나 모호한 외부 선언을 건넌 값은 미상으로 남고,
오래된 선언과 문맥·반복·값·힙 예산으로 잘린 결과도 그렇게 표시됩니다. 함수를 찾지 못하면
명시적인 `notFound` 결과와 종료 코드 64를 내며, 알려진 진입 문맥이 없으면 입력과 외부
상태를 미상으로 둔 명시적인 요청 문맥을 만듭니다.

`selectedContexts`가 근거 그래프 안에서 요청한 함수의 문맥을 가리킵니다. 각 문맥에는 호출
전후의 메모리 효과가 담깁니다. 동적 class 디스패치, 가변 값 타입, 상속 초기화, 관찰자·매크로,
미해결 리터럴 타입은 미상으로 남깁니다. `bridges`는 소스 표현식의 모든 분석 문맥이 같은
문자열일 때만 계산된 이름을 사용합니다. 서로 다른 이름으로 호출한 wrapper는 bridge-facts
v1에서 동적으로 남습니다. [실측 범위와 비교](docs/scans/2026-09-value-flow-comparison.md)를
참고하세요.

기본값은 문맥 512개, 반복 10,000회, 노드당 값 32개, 힙 셀 10,000개, 추적할 호출 경로 깊이
2입니다. `--call-depth`는 1부터 8까지 받습니다. `--level`, `--since`, `--report-format`,
`--strict`는 거부합니다 — 값 분석에는 별도 문맥 그래프가 있고 한 대상에 답하며 출력 형식은
JSON으로 고정되어 있기 때문입니다. 이 정책은 CLI 전체의 것입니다 — 자기가 못 받는 플래그는
조용히 무시하지 않고 종료 코드 64로 거부합니다. `query`는 `--report-format`과 `--strict`를
거부하고(답은 언제나 JSON이고 발견 목록이 아니라 사실입니다), `graph`와 `bridges`는
`--report-format`(문서 형식은 거기서 `--format`입니다)과 `--strict`를 거부합니다.

### `bridges` — 언어 경계의 Swift 쪽 내보내기

```bash
cartograph bridges                       # bridge-facts JSON을 표준 출력으로
cartograph bridges --format text         # 사실마다 한 줄, 훑어보기용
cartograph bridges --target flutter      # 혼합 프로젝트에서 한 메커니즘만 분리
cartograph dead --external-retentions .isthmus/retentions.cartograph.json
```

Flutter 메서드 채널 핸들러나 React Native 모듈은 Dart나 JavaScript가 부릅니다. 컴파일러
인덱스는 그것을 보지 못하므로 도달 불가로 보고합니다. 두 쪽을 잇는 유일한 끈은 문자열입니다 —
`FlutterMethodChannel(name:)`의 채널 이름, 핸들러 안의 `case "takePhoto":`, 클래스의
`@objc(CalendarManager)`, `.m` 파일의 `RCT_EXPORT_METHOD(addEvent:)`. `bridges`는 그
리터럴을 SwiftSyntax(와 Objective-C Flutter 핸들러·React Native export 매크로용 스캐너)로
소스에서 읽고, 감싸는 선언의 USR을 인덱스에서 붙여, [isthmus](https://github.com/ictechgy/isthmus)가 다른 플랫폼의
사실과 조인하는 `bridge-facts` 교환 형식으로 씁니다.

출력의 `project`는 루트의 POSIX `realpath`입니다. 심볼릭 링크를 해결해 `/tmp`와
`/private/tmp`가 생산자 사이에서 같은 프로젝트를 가리키게 합니다. 해결할 수 없는 루트는
오류입니다. 사실의 위치는 프로젝트 상대 경로를 유지합니다. 소비자는 여전히 `project` 문자열의
정확한 일치를 요구하며, 정규화가 서로 다른 플러그인이나 모노레포 루트를 합치지는 않습니다.

0.9.0의 v1 확장은 선택적 `limitationScopes`를 추가합니다. 각 항목은 `limitationIndex`와
정확한 `channels` 배열로 구성됩니다. 읽지 못한 코드에서 발견한 이름 목록이 아니라, 해당
공백 전체를 포함하는 상한입니다. 외부 객체·팩토리가 제공한 Swift 핸들러는 영향을 받는 등록
채널을 모두 알 때만 `opaque-handler-bodies` 범위를 좁힙니다. 하나라도 모르면 기존 전체
target 범위를 유지하며, 다른 범위 불명 공백을 덮어쓰지 않습니다. `call.method`를 읽을 수 없는
방식(딕셔너리 조회, 접두사 비교, `case let name where …` 분기, 도우미 호출)으로 비교하는 인라인 핸들러도
핸들러마다 한 번 같은 공백으로 셉니다. `Method(rawValue: call.method)`에 대한 `switch`는 `Method`가 같은 파일의
`String` 열거형이고 `init(rawValue:)`를 직접 선언하지 않았을 때 읽습니다. 핸들러가 받은 호출 인자만 보며, 다른 값의
`.method`는 세지 않습니다.

Swift 브리지 이름은 같은 파일의 불변 `let` 별칭과 괄호를 최대 64단계 따라가고, 양쪽이
풀리는 `+` 연결은 합쳐진 리터럴로(한쪽만 풀리면 풀린 쪽이 접두사로) 풉니다. `self.x = 인자`
처럼 이니셜라이저 인자로만 채워지는 프로퍼티는 `Type(label:)` 호출 지점의 값으로 풀고,
`call`을 그대로 넘기는 한 홉 위임(`Task { await handleAsync(call, …) }`)은 등록 채널을 그대로
계승합니다. 가변 값, 값을 모르는 가림 선언, 다른 연산자·보간, 호출 지점 간 불일치, 다른
파일의 값은 dynamic으로 남깁니다.
[상수·Needle·스토리보드 실측](docs/scans/2026-09-analysis-blindspots.md)에 지원 범위와 입력
공백을 정리했습니다.

동적인 Swift 브리지 이름이 최신 인덱스 소스에서 나오면 `bridges`는 제한된 함수 간 값 흐름
분석도 실행합니다. 모든 분석 문맥이 같은 정확한 문자열에 동의할 때만 이름을 적용하므로,
지원되는 인자·반환·콜백·메모리 경로는 함수 사이에서도 해석됩니다. 문맥 간 불일치, 미상 값,
미지원 구문, 오래된 소스와 예산 초과는 `dynamic`으로 남습니다.
[함수 간 분석 실측](docs/scans/2026-09-interprocedural-flow.md)에 실행 값과 지원 범위를
비교했습니다.

`cartograph bridges --messages --target flutter`는 Flutter `BasicMessageChannel`과 Pigeon
핸들러를 위한 bridge-facts v2 확장입니다. 가상의 method를 만들지 않고 `message-handle`
사실과 closure 범위, 그 위치에서 실제 컴파일러 인덱스가 관찰한 호출·참조 심볼을 냅니다.
기존 감싸는 setup 심볼은 모든 사실에 그대로 남기며, 범위나 인덱스 근거가 불완전하면
소비자가 setup의 넓은 영향과 공백을 유지해야 합니다. dispatch 후보는 인덱스의 실제
`overrides` 관계가 있을 때만 포함합니다. 현재 범위는 공개 `url_launcher_macos@3.2.2` 생성
Swift 소스로 검증했으며, 모든 Pigeon 형태를 지원한다는 발행 호환성 약속은 아닙니다.

ObjC Flutter 스캔은 직접 채널 생성, 인라인 블록, 같은 파일의 registrar 위임과
`handleMethodCall:result:`를 지원합니다. 파일 범위의 불변 `NSString *const` 이름도 한 단계
풉니다. 긍정 `isEqualToString:` 분기는 `sourceLanguage: "objective-c"` 사실이 되며 Swift
심볼을 지어내지 않습니다. Clang 인덱스에 선언이 유일하게 있으면 실제 `c:` USR을 싣고,
없거나 위치가 모호하면 구문의 정규화된 이름(`Plugin.handleMethodCall:result:`)만 이름뿐인
심볼로 싣습니다(Swift 사실과 같은 대칭). 이름은 소스에서 결정적이지만 USR은 추측하지
않습니다. 0.20.0은 사용 가능한 Clang 인덱스 선언을 분석 그래프에 포함합니다. 조건부 컴파일·매크로·
재대입·미지원 위임은 불확실하게 남기고, 리터럴 일부를 읽었어도 일반 `objective-c-sources`
공백은 좁히지 않습니다. [제한된 스캔 실측](docs/scans/2026-09-objc-flutter.md)에 관측 범위를
기록했습니다.

cartograph 0.20.0은 isthmus 0.8.0 이상과 함께 사용합니다. 매치된 Objective-C 핸들러의
보존 근거에는 실제 Clang USR이 필요하며, 이름뿐이거나 식별자가 없으면 부분 보존 문서
대신 코드 2로 실패합니다. 옛 `omittedObjectiveCHandlers` 계수는 한계로 계속 읽지만,
새 isthmus 출력은 매치된 Objective-C 핸들러를 조용히 제외하지 않습니다. Swift 핸들러의
symbol 누락도 보존 생성 실패입니다.

```console
$ cartograph bridges
{
  "facts" : [
    {
      "channel" : "com.example/camera",
      "dynamic" : false,
      "kind" : "method-handle",
      "location" : { "column" : 18, "line" : 26, "path" : "CameraPlugin.swift" },
      "method" : "takePhoto",
      "symbol" : { "qualifiedName" : "CameraPlugin.handle", "usr" : "s:3App12CameraPlugin…" }
    }
  ],
  "format" : "bridge-facts",
  "generatedAt" : "2026-09-04T00:00:00.000Z",
  "limitations" : [ ],
  "platform" : "swift",
  "project" : "/app/ios",
  "target" : "flutter",
  "tool" : { "name" : "cartograph", "version" : "0.25.0" },
  "version" : 1
}
```

판정이 아니라 사실을 냅니다. 반대쪽에서 실제로 핸들러를 부르는지는 모릅니다. 리터럴이 아닌
이름은 버리지 않고 원문 표현식과 `dynamic: true`로 남겨, 소비자가 조인하지 못한 수를 셀 수
있게 합니다. 상수는 한 단계만 따라갑니다(`static let name = "…"`을
`FlutterMethodChannel(name: Self.name)`에 쓰는 경우). 그보다 깊으면 `dynamic`입니다.
핸들러 클로저 밖의 `case "…"`는 `FlutterMethodCall`을 받는 함수 안에서만 세고, 파일에
채널이 정확히 하나일 때 그 채널에 붙고, 아니면 `null`입니다. 핸들러를 달지 않고 채널을
만들기만 한 것은 사실이 아닙니다. `limitations`에는 동적 이름의 수, 채널을 못 정했거나
추측한 핸들의 수, USR이 없는 Swift 핸들러의 수(빌드 뒤 편집된 Swift — 이름뿐 심볼이 된
ObjC 핸들은 `objective-c-handlers` 쪽에서 셉니다), React Native 모듈로 가정한 `@objc(Name)`
클래스의 수, 이 형식이 다루지 않는 `FlutterEventChannel`과 Pigeon `BasicMessageChannel`의 수,
근거 파일로 살릴 수 없는 Objective-C 핸들러의 수, Flutter와 React Native가 섞인 프로젝트를
셉니다.

사실 위치는 프로젝트 상대 경로이고 `generatedAt`은 UTC 밀리초 형식입니다. 한 프로젝트에
여러 브리지 메커니즘이 있으면 isthmus v0.1에 넘기기 전에 `--target flutter` 또는
`--target react-native`로 문서를 분리합니다. target 문서는 제외한 사실 수를
`target-filter` limitation으로 알립니다.

개발 범위(미발행): external-retentions v0의 선택 상류 출처를 분석과 snapshot에 보존합니다.
항목이나 매치가 0개여도 문서 한계는 남습니다. 옛 문서는 출처 미상, 모르는 출처 버전은
미지원 문맥으로 알리며 매치된 루트는 계속 보존합니다. 새 변환 시각으로 상류 소스 변경
경고를 지우지 않습니다. 파일은 16 MiB, 출처는 헤더 256개·한계 4096개·정규 UTF-8 1 MiB로
제한합니다. scalar Unicode·정수 리터럴·중복 decoded 키·깊이 64를 원본 token 단계에서
검사하고 잘못되거나 초과한 입력은 빈 성공 대신 실패합니다. 표시는 escape 뒤 64개·8192바이트와
정확한 생략 수로 줄이지만 snapshot의 별도 compact JSON 필드는 전체 문맥을 보존합니다.
Foundation keyed Codable이 합치는 정규화 동등 Unicode 키도 구별하며 복원 때 다시 검증하고
두 출처 표현이 충돌하면 실패합니다. 임베더는 출처가 있는 외부 보존 문서를
`ExternalRetentionStore.load(from:)`로, snapshot을 `AnalysisSnapshotDocument.decode(from:)`로 읽어야 합니다.
출처 없는 옛 문서와 snapshot은 일반 JSONDecoder와 계속 호환됩니다. 시각은 실제 Gregorian 날짜,
t/z 대소문자, 시·offset 시 00–23, 분·offset 분 00–59, 초 00–59와 임의 소수 자릿수를 허용하는
명시적 profile입니다. 윤초 :60은 정규화하지 않고 미지원 형식으로 거부합니다. 원문을 보존하며
삭제 안전성을 뜻하거나 매치 보존을 취소하지 않습니다.

isthmus는 `external-retentions`를 돌려줍니다 — 호출자를 찾은 Swift 선언마다 USR과 근거입니다.
`--external-retentions <경로>`(또는 설정의 `external_retentions_path`)는 각각을 이유가
`externalBridge`인 보존 루트로 만들고, `--explain`은 파일을 가리키는 대신 근거를 문장으로
인용합니다.

```console
$ cartograph dead --external-retentions .isthmus/retentions.cartograph.json --explain CameraPlugin
App.CameraPlugin is retained because its member App.init(messenger:) is called from another platform across a bridge, per the external retentions file.
  evidence: dart lib/camera.dart:42 invokes 'takePhoto' on channel 'com.example/camera'
```

반대쪽에서 여러 위치로 부르면 근거의 `callers`에 전체 호출 위치를(생산자 상한을 넘은 만큼은
`callersOmitted`으로) 싣고 `--explain`은 이를 나열하되, 문장을 짧게 유지하려고 남은 수를
`+N more`로만 적습니다. 호출이 하나뿐인 문서는 기존과 같은 문장을 냅니다.

지정했는데 없는 파일은 조용히 넘어가지 않고 도구 실패(종료 코드 2)입니다. 파일을 준 사람은
그것이 반영되기를 기대합니다. `query`는 `limitations`에 파일의 출처와, 인덱스의 어느 선언과도
맞지 않는 근거의 수를 싣습니다. 이름을 바꾼 핸들러는 버그가 되기 전에 거기서 먼저 드러납니다.

### `schema` — 데이터베이스 관계 참조 보내기

```bash
cartograph schema                        # persistence bridge-facts JSON을 표준 출력으로
cartograph schema --format text          # 사실마다 한 줄, 훑어보기용
```

`sqlite3_prepare_v2(db, "DELETE FROM sessions …")`를 실행하는 Swift 파일은 컴파일러 인덱스가
모르는 테이블을 참조합니다 — 그 이름은 문자열 리터럴 안에만 존재합니다. `schema`는 소스에서 그
리터럴을 읽어 `target: "persistence"`인 `relation-use` 사실로 같은 `bridge-facts` 교환 형식에
담습니다. 그러면 [isthmus](https://github.com/ictechgy/isthmus)가 schemagraph가 라이브 카탈로그에서 낸 `relation-decl`
사실과 조인해, 삭제된 테이블을 참조하는 코드나 아무 코드도 건드리지 않는 테이블이 추측이 아니라
check 발견이 됩니다.

읽는 표면은 import로 게이트됩니다: sqlite3 C API 인자, GRDB `sql:` 인자·`Table(…)`·
`static let/var databaseTableName`, SQLite.swift `Table`/`prepare`/`run`, Fluent
`schema`/`query(_:)`·`static let schema`, 그리고 어디에 있든 게이트 없는 대문자 SQL 리터럴.
Core Data·SwiftData·Realm과 나머지 DB 프레임워크는 읽지 않고 `limitations`에 관측 개수로
남깁니다 — 엔티티 이름은 SQL 카탈로그의 관계가 아니므로, 사실로 만들면 존재하지 않는 선언을
찾는 진단이 됩니다. SQL이나 테이블로 쓴 이름은 상속한 멤버를 포함해 가장 가까운 선언으로, `let`만 거쳐
풉니다. 부모 타입이 다른 파일에 있으면 그 이름은 `dynamic`입니다. 리터럴이 아닌 SQL 인자와 정적으로 풀 수 없는 관계 이름은 문서에 `dynamic`
표식으로 남겨, 조인이 보지 못한 것을 셀 수 있게 합니다.

SQL 텍스트는 persistence 생산자들이 isthmus 계약으로 공유하는 관계 이름 규칙을 따르는 토큰
스캐너로 읽습니다. 함수 인자 안의 `FROM`(`EXTRACT(YEAR FROM created_at)`·
`TRIM(BOTH ' ' FROM name)`·`SUBSTRING(name FROM 2)`. 그 안의 하위 질의는 그대로 셉니다),
`;`로 나뉜 같은 문장의 CTE 이름인 한정자 없는 이름(비인용 이름은 대소문자 없이, 인용 이름은 쓴
그대로 비교합니다), `IS [NOT] DISTINCT FROM`의 피연산자는 관계가 아닙니다 — `relation-use`
사실이 되지 않고 `unjoined-dynamic-relations`에도 세지 않습니다. CTE 규칙은 문장 단위라 테이블과
이름이 같은 CTE는 그 테이블도 가립니다 — `WITH users AS (SELECT * FROM users …)`는 본문이 읽는
실제 `users`도 내지 않습니다.

`bridges`처럼 인덱스의 USR을 감싸는 선언에 붙일 수 있으면 붙입니다 — isthmus 보존 근거가
테이블을 건드는 함수를 가리킬 수 있게. 파일 최상위의 사실은 심볼을 싣지 않습니다.
`--since`, `--level`, `--report-format`, `--strict`를 거부하는 이유도 `bridges`와 같습니다:
이 문서는 발견 목록이 아니라 경계의 전체보내기입니다.

### `routes` — 앱이 만드는 HTTP 요청 보내기

```bash
cartograph routes                                        # 라이브러리 호출은 선언 없이
cartograph routes --wrappers http-wrappers.json          # 자체 래퍼까지, JSON을 표준 출력으로
cartograph routes --wrappers http-wrappers.json --include-tests --format text
```

앱은 리터럴 URL로 `URLSession`을 부르는 일이 드뭅니다. 자체 엔드포인트 타입이나
`send(path:method:)` 같은 도우미를 거치고, 어느 인자가 경로인지는 소스가 말해 주지 않습니다.
그런 래퍼를 `http-wrappers` v1 또는 v2 파일(스키마는 isthmus 소유,
[`HTTP-WRAPPERS.md`](https://github.com/ictechgy/isthmus/blob/main/docs/HTTP-WRAPPERS.md))에
선언하면 `routes`가 호출 지점마다(경로 인자가 삼항식이면 가지마다) `route-call` 사실을
`target: "http"`·`roles: ["client"]`인 `bridge-facts` 교환 형식으로 냅니다. [isthmus](https://github.com/ictechgy/isthmus)가 이것을 (동사, 경로 템플릿)으로 서버
라우트 선언·OpenAPI operation과 조인합니다.

```json
{"format": "http-wrappers", "version": 1, "wrappers": [
  {"language": "swift", "kind": "constructor", "owner": "Endpoint", "name": "init",
   "methodArg": {"label": "method"}, "pathArg": {"label": "path"},
   "methodEnum": {"get": "GET", "post": "POST"}, "pathAnchor": "root"}
]}
```

`owner`는 타입(최상위 함수면 모듈)이고 `name`은 `init` 또는 함수 이름입니다. `pathArg`와
`methodArg`는 `label`, 0부터 세는 `index`, 또는 둘 다로 인자를 가리킵니다. `methodArg`와
`defaultMethod` 중 하나 이상을 선언하고, `methodEnum`은 enum case를 동사로 바꿉니다. `pathAnchor`는
경로가 호스트 바로 뒤에서 시작하면 `root`, base URL 뒤에 붙으면 `base`입니다. `service`는 선택입니다.

`http-wrappers` v2는 기본 경로 뒤에 세그먼트를 붙이는 인자를 위한 명시적인 `pathSuffix` 목록도 지원합니다.

```json
{"format":"http-wrappers","version":2,"wrappers":[
  {"language":"swift","kind":"constructor","owner":"Endpoint","name":"init",
   "pathArg":{"label":"path"},"defaultMethod":"GET","pathAnchor":"root",
   "pathSuffix":[{"literal":"details"},{"argument":{"label":"segments"},"shape":"array"}]}
]}
```

각 항목은 디코딩된 단일 경로 세그먼트를 나타냅니다. 리터럴 `/`는 한 세그먼트 안의 `%2F`로
인코딩하므로 여러 세그먼트는 여러 항목으로 선언하세요. `scalar` 인자는 정확히 한 세그먼트이고 미상
값은 `{}`로 남깁니다. `array` 인자는 원소마다 한 세그먼트라 길이를 아는 리터럴·상수 배열만
펼칩니다. 미상 길이는 dynamic입니다.
파일은 1 MiB, 선언은 suffix 32항목, 확장은 64세그먼트로 제한합니다.
미상 main 경로는 dynamic으로 유지하며 suffix를 확정하지 못한 발생은 한계로 셉니다.
v2를 아직 지원하지 않는 자매 생산자에는 별도의 v1 설정을 사용하세요.
생성자 레이블·타입 추론 수정은 v1과 v2 모두에 적용하며, 이 버전에서 suffix 없는 v2는
v1과 같은 동작을 합니다. wrapper의 `service`로 선언한 HTTP 서비스를 구분할 수 있습니다.

오버로드마다 경로 인자가 다르면 하나씩 선언하세요.

```json
{"format":"http-wrappers","version":2,"wrappers":[
  {"language":"swift","kind":"constructor","owner":"Endpoint","name":"init",
   "methodArg":{"label":"method"},"pathArg":{"label":"pathKind"},
   "methodEnum":{"get":"GET","post":"POST"},"pathAnchor":"root"},
  {"language":"swift","kind":"constructor","owner":"Endpoint","name":"init",
   "methodArg":{"label":"method"},"pathArg":{"label":"pathKind"},
   "methodEnum":{"get":"GET","post":"POST"},"pathAnchor":"root",
   "pathSuffix":[{"argument":{"label":"suffix"},"shape":"scalar"}]},
  {"language":"swift","kind":"constructor","owner":"Endpoint","name":"init",
   "methodArg":{"label":"method"},"pathArg":{"label":"pathKind"},
   "methodEnum":{"get":"GET","post":"POST"},"pathAnchor":"root",
   "pathSuffix":[{"argument":{"label":"suffixes"},"shape":"array"}]}
]}
```

`PathKind.items`가 `"/a/b"`이면 `Endpoint(pathKind: .items, method: .get)`은 `/a/b`이고, `suffix: id`를
더하면 `/a/b/{}`, `suffixes: [id, "x"]`를 더하면 `/a/b/{}/x`입니다. 함수도 생성자처럼 호출이 실제로
넘긴 `pathArg`의 선언만 맞습니다. 매개변수나 지역 변수, 지역 함수가 같은 이름을 가린 자리의 한정 없는
호출은 래퍼 호출이 아닙니다. 가장 가까운 이름이 정하므로, 소유 타입 안에서 선언한 함수 자신을 담은 지역
이름(`let send = self.send`)으로 부르면 래퍼 호출입니다. 그 이름에 다른 함수를 대입했을 수 있으면 그 뒤로는
아닙니다. 다른 타입 안의 호출과, 가장 가까운 지역 선언으로 타입을 알 수 없는 수신자의 함수는 지역 이름으로
따라가지 않습니다. 함수 값으로 호출하면 인자 레이블이 사라지므로 레이블이 있는 함수는 놓칠 수 있습니다. 맞는
선언이 여럿이면 다음 순서로 고르므로 여기서는 적은 순서가 결과를 바꾸지 않습니다.

1. 호출할 수 있는 오버로드가 기본값으로 조각을 붙이는데 그 인자를 적지 않은 선언은 뺍니다. 남는 선언이
   없으면 `dynamic`입니다. 기본값을 쓰지 않는 오버로드도 맞으면 Swift는 그쪽을 부르지만, 둘 다 부를 수 있는
   호출일 때만 그렇습니다. 넘긴 인자와 후행 클로저의 타입, 접근 수준, 결과 타입, `static`·`mutating`·`async`,
   속성, 제네릭 조건, `#if` 조건이 갈리면 어느 쪽인지 모르는 것으로 봅니다.
2. 호출에 있는 `pathSuffix` 인자가 가장 많은 선언을 남깁니다.
3. 남은 선언이 같은 인자를 `scalar`와 `array`로 다르게 적었으면 매개변수의 타입이나 넘긴 리터럴·상수로
   가르고, 모르면 `dynamic`입니다.
4. 호출에 없는 인자가 가장 적은 선언, 그다음 먼저 적은 선언을 고릅니다.

상속한 메서드와 이니셜라이저, 프로토콜 확장이 더한 것도 오버로드이고, 거기에만 있는 레이블로 부른 호출도
맞는 호출입니다. 시그니처를 다 볼 수 없으면 본 것의 타입과 기본값으로 단정하지 않습니다. 3에서는 넘긴 인자만
보고, 다른 선언이 `pathSuffix`에 적은 인자를 생략한 호출은 `dynamic`입니다. 다 볼 수 없는 경우는 memberwise
이니셜라이저를 쓰는 struct(본문의 이니셜라이저가 모두 `#if` 안에 있는 struct도 듭니다), 소스에 확장만 있는
타입, 소스 밖 상위 타입이 있는 타입입니다. 경로를 받는 멤버를 더하지 않는다고 아는 상위 타입(`NSObject`,
`Sendable`, `URLSessionDelegate`, `URLRequestConvertible` 등)은 괜찮습니다. 소유 타입도 시그니처도 소스에
없으면 적은 선언을 그대로 따릅니다.

호출이 생략한 `pathSuffix` 인자는 스캔한 시그니처로 정합니다. 맞는 오버로드가 모두 같은 답일 때만입니다.

| 생략한 인자 | 경로 |
|---|---|
| 그 오버로드에 매개변수가 없거나 기본값이 `nil`·`[]`, 또는 값을 넘기지 않은 가변 매개변수 | 아무것도 붙지 않음 |
| 기본값이 비어 있지 않은 문자열 리터럴이거나 그런 배열 | 기본값을 붙임 |
| 기본값이 `""`이거나 리터럴이 아님, 또는 시그니처가 소스에 없거나 다 볼 수 없음 | `dynamic` |

명시한 `nil`은 `dynamic`으로 둡니다. 선언만으로 보증할 수 없는 경로도 확정하지 않습니다.

- 선언이 언급하지 않은 인자는, 같은 래퍼의 다른 선언이 `pathSuffix`에 적었거나 이름이 경로 조각을
  뜻하고(`path`·`subpath`·`suffix`·`segment`·`component`와 복수형. `keyPath`·`filePath` 따위는 제외)
  타입이 다른 것이라고 알려져 있지 않으면 사실을 `dynamic`으로 내리고 기본 경로를 `channelPrefix`로
  남깁니다. `any Encodable`이나 `Any`는 문자열을 받을 수 있어 알려진 타입으로 보지 않습니다.
  `http-wrapper-unresolved:`로 셉니다.
- 선언에 없는 그 밖의 `String`·`[String]` 인자(`body:`, `token:`)는 경로를 바꾸지 않고
  `http-wrapper-arguments-unmodelled:`에 적습니다. isthmus는 이것을 공백으로 보지 않습니다. 그중
  세그먼트를 붙이는 인자가 있으면 선언하세요.
- 생성한 뒤 지역 변수로 경로 속성을 바꾸면(`e.suffixes = […]`, `+=`, `.append`, 조건문과 `if let e` 안도
  포함) 사실은 `dynamic`입니다. 바뀐 값은 풀지 않습니다. `pathArg` 인자를 담은 속성을 바꾸면 접두사와 host도
  남기지 않고, `pathSuffix` 인자를 담은 속성을 바꾸면 접두사는 남깁니다. 어느 속성인지는 이니셜라이저
  본문(`self.kind = kind`)에서 읽으므로 위치로 선언한 인자(`{"index": 0}`)와 다른 이름으로 담은 인자도
  따라갑니다. 그런 대입이 없으면 매개변수 이름을 씁니다. 값을 먼저 지역 변수에 옮겨 담으면(`let copy = value;
  self.kind = copy`) 그 이름으로 따라가고, 지역 변수는 속성으로 세지 않으며, 이때는 매개변수 이름도 함께 씁니다.
  지역 변수는 선언한 스코프 안에서만 지역 변수입니다. `if let`·`for … in`·`case let`이 묶은 이름은 그 본문에서
  끝나고, 블록에서 선언한 이름은 블록과 함께 끝납니다. 값을 인자로 받은 호출(`Kind(rawValue: value.rawValue)`,
  `String(describing: kind)`)의 결과는 그 값을 담았을 수 있으므로, 그 결과를 대입한 속성도 매개변수 이름과 함께 씁니다.
  그 결과를 다른 이니셜라이저에 넘겨(`self.init(log: String(describing: kind))`) 거기서 담은 속성도 같습니다.
  `??`나 삼항식의 한 가지만 그런 결과여도, 그 값이 수신자이기도 해도(`kind.label(for: kind)`) 같습니다. 다른 이니셜라이저에 넘긴 값(`self.init(value: raw)`,
  `super.init(…)`)은 그 이니셜라이저의 본문까지 따라가고, 그 본문도 속성을 말하지 않거나 대상이 구조체의
  memberwise 이니셜라이저이면 넘긴 레이블과 매개변수 이름도 함께 씁니다. 호출이 생략해 기본값을 쓴 인자도 넘긴 인자와 같이 찾습니다. Swift가 고르지 않는다고 아는 오버로드의 본문은 보지 않습니다. 이니셜라이저가 서로를 부르거나
  여덟 단계를 넘게 넘기면, 또는 호출이나 그 뒤의 `self.init`·`super.init`이 닿았을 수 있는 이니셜라이저가
  무엇을 확장하는지 풀지 못한 익스텐션(`#if` 안의 `typealias`나 별칭의 별칭처럼 따라갈 수 없는 별칭을 거친
  것)에 있으면, 또는 읽지 못한 상위 타입이 있는데(`typealias Backend = Base`의 `final class Endpoint: Backend {}`,
  소스 밖의 상위 클래스) 호출이나 그런 위임과 맞고 그 자리에서 부를 수 있는 이니셜라이저가 소스에 없으면 어느
  속성을 바꿔도 사실은 `dynamic`입니다. 읽지 못한 상위 타입이 있는 동안에는, 호출이 적은 타입의 멤버이고 그
  자리에서 부를 수 있으며 `#if` 밖에 있고 `@available`·`async`·제네릭 조건이 없으면서 인자가 모두 매개변수
  타입의 리터럴인 이니셜라이저만 그 호출의 것으로 봅니다. `self.init`·`super.init`은 넘기는 매개변수와 타입을
  똑같이 적은 그런 대상이 있어야 합니다.
- 경로 인자가 삼항식이면 가지마다 사실을 냅니다(최대 8개). 읽지 못한 가지도 `dynamic`으로 함께 냅니다.
  읽은 가지가 하나도 없으면 식 전체가 `dynamic` 사실 하나입니다. 감싸는 함수의 매개변수를 그대로 넘기는
  가지는 사실로 내지 않고 `http-wrapper-undeclared:`로 셉니다.
- 선언된 소유 타입의 생성자를 부르지만 선언한 경로 인자가 없는 호출은 사라지지 않고 셉니다.

저장 프로퍼티, 클로저의 `$0.suffixes`, 별칭, 다른 함수를 거친 변경은 보지 못합니다. 생성 뒤에 동사
속성을 다시 대입하는 것도 보지 못합니다.

인자는 레이블을 먼저, 위치를 다음으로 묶습니다. 동사 인자를 생략하면 `defaultMethod`, enum
case(암시적 멤버 `.get` 포함)는 `methodEnum`으로 바꾸고, 그 밖은 `methodDynamic`입니다. 동사와
경로를 정적으로 증명할 수 있는 `URLRequest`·`URLSession` 직접 요청도 읽습니다 — 동사는 같은
본문의 `httpMethod` 대입에서 얻고, 대입 없이 함수 밖으로 나가거나 대입을 거치지 않았을 수 있는
요청은 `GET`으로 추측하지 않고 `methodDynamic`으로 둡니다. URL 이름은 가장 가까운 선언을 뜻하며,
쓰기 전에 바뀌었을 수 있는 URL은 `route-call-coverage:`로 셉니다. 경로는 공유 생산자 규칙과 그 적합성 벡터(`conformance/`에 벤더링)를
따릅니다: 세그먼트 전체 보간은 `{}`, query 꼬리와 증명된 query 접미 지역 변수는 떼고, 같은 파일
상수는 치환하며, `URL(string:relativeTo:)`는 `/x`를 root, `x`를 base로 봅니다. 그 밖은 증명된
`channelPrefix`와 함께 `dynamic`으로 남깁니다. userinfo·query·fragment·고엔트로피 세그먼트·웹훅
경로는 경로 문자열을 싣는 모든 필드에서 제거하거나 가립니다 — dynamic 사실의 원문 식도 포함입니다.

프로젝트의 다른 파일에 있는 `Paths.users.rawValue`, 불변 `static let` String 멤버와 모호하지 않은
타입 별칭도 스캔한 파일 전체에서 해석합니다. 문자열 리터럴·해당 멤버 참조·문자열 연결을 지원합니다.
조건부 선언, 이름 충돌, 지역 값·타입 이름 가림, String이 아닌 멤버, 가변 프로퍼티, 순환 참조와
깊이·경로 길이 제한을 넘는 식은 `dynamic`으로 남깁니다.
생성자 래퍼는 설정한 경로 인자가 실제 호출과 맞는 선언을 선택합니다. 암시적 경로 enum case는
완전하고 모호하지 않은 initializer 시그니처로 String 원시값 enum 타입을 증명할 때만 풉니다.
안전한 프로젝트 타입 별칭도 지원하며, 미상·경쟁 시그니처·상속·memberwise 가능성, 호출하는 자리에서
부를 수 없는 initializer(타입 밖에서 부른 `private` initializer, 다른 파일의 `private` 타입이 적은 것),
호출이 적은 이름을 호출한 자리에서 한 타입으로 풀지 못한 경우(그 타입의 initializer만 보고, 이름이 같은
`Other.Endpoint`의 것은 보지 않습니다. 호출한 자리에서 지역 `typealias`·타입·값·매개변수·함수가 가린 이름과,
`#if` 안에 선언한 중첩 타입이 바깥의 같은 이름 타입과 함께 있는 이름은 풀지 못한 것으로 봅니다), 문맥이 타입을
적지 않은 `.init(…)`(함수의 반환 타입이나 변수의 타입 표기에서만 읽고, `Other.Endpoint?`나 `Other?.Endpoint` 같은
옵셔널 표기에서는 읽지 않습니다), 프로토콜 익스텐션이 준 initializer나 읽지 못한 상위 타입 곁에 타입이
직접 적은 것이 모두 `#if` 안에 있거나 `@available` 같은 속성이 붙었거나 `async`이거나 제네릭 조건이 걸린 경우와
제네릭·지역 이름 가림은 dynamic으로 남깁니다.


흔한 라이브러리는 선언이 필요 없습니다. 규칙마다 라이브러리 소스를 따랐고, 로컬 서버가 실제로 받은
요청 줄과 대조했습니다(`experiments/http-client-oracle`, macOS 26.7·Alamofire 5.12.2·Moya 15.0.3에서
요청 35건. 테스트가 매번 그 기록을 다시 대조합니다):

| 라이브러리 | 선언 없이 읽는 것 |
|---|---|
| Foundation | `URL(string:)`, `URL(string:relativeTo:)`(base가 리터럴 URL이면 RFC 3986 병합), `appendingPathComponent`·`appending(path:)`·`appending(component:)`, 타입의 URL 상수, `httpMethod` 대입, `data(from:)`·`dataTask(with:)`·`dataTaskPublisher(for:)` |
| URLComponents | `.url`을 읽기 전 같은 블록에서 대입한 `scheme`·`host`·`port`·`path`·`percentEncodedPath`. 조건부 대입이나 `&components`가 있으면 URL을 읽지 않습니다 |
| Alamofire | `AF`·`Session.default`·`Session`으로 표기된 프로퍼티의 `request`·`download`·`streamRequest`·`upload(_:to:)`. 동사는 `method:` 또는 메서드 기본값(`upload`는 POST). `URLRequest(url:method:)`와 `request.method =`. `asURLRequest()`가 `path`를 base에 붙이는 `URLRequestConvertible` 라우터 |
| Moya | `TargetType`을 직접 또는 프로젝트 프로토콜을 거쳐 준수하는 타입. `baseURL`·`path`·`method` 분기로 enum case마다 사실 하나(프로토콜 익스텐션의 기본 구현 포함, `rawValue` 경로 포함) |

Foundation의 `appendingPathComponent`·`appending(path:)`·`URLComponents.path`는 디코드된 텍스트를
받아 `?`·`#`·`%`를 퍼센트 인코딩합니다. 그래서 Moya `path`가 `users/search?draft=1`이면
`/users/search%3Fdraft=1`로 전송되고 그대로 사실이 됩니다 — 조인이 그 호출이 `/users/search`에 닿지
않음을 보여 줍니다. `/`를 담을 수 있는 값(`appending(path: path)`)은 세그먼트 하나로 추측하지 않고
증명된 `channelPrefix`와 함께 `dynamic`으로 둡니다. 라우터 사실은 **enum case**(구조체 타겟이면 타입)에
귀속합니다. 인덱스가 case 참조를 모두 기록하므로 isthmus trace의 역방향 순회가
`provider.request(.users)`와, case를 매개변수로 받는 함수의 호출자까지 닿습니다 — 호출 지점 귀속으로는
따라갈 수 없던 곳입니다. `where`가 붙은 분기나 읽지 못한 분기의 case는 다른 분기의 경로를 빌리지 않고
`dynamic`입니다. `path`가 저장 프로퍼티인 구조체 타겟은 호출자가 값을 채우는 기술자입니다 —
이니셜라이저를 `http-wrappers`에 선언하세요(선언 전까지 `http-wrapper-undeclared:`로 셉니다). 선언한 래퍼의
소유 타입인 라우터는 선언에 맡겨 같은 요청을 두 번 내지 않습니다. 프로젝트가
`Session`·`TargetType`·`URLRequestConvertible` 타입을 직접 선언했으면 이 규칙으로 읽지 않습니다.

테스트 소스(프로젝트 상대 경로 기준 `Tests/`, `…Tests` 디렉터리, `…Tests.swift` 파일)는 읽지 않고
`sourceSets: {"tests": "excluded"}`를 선언합니다. `--include-tests`는 그것까지 읽고 사실에
`testSource`를 답니다. `--service`는 isthmus 귀속에 쓰는 문서의 서비스 이름입니다. 사실로 만들지
못한 것은 계약의 호출 측 접두사로 셉니다: 읽지 못한 요청 URL·요청 조립을 읽지 못한 라우터·모델링하지
않는 HTTP 클라이언트(APIKit·Get·Siesta·RxAlamofire·Apollo·AFNetworking)를 import한 파일은
`route-call-coverage:`, URL을 바꾸는 Moya endpoint 매핑·Alamofire 요청 어댑터는
`url-rewrite-interceptors:`, OpenAPI 생성 클라이언트 런타임을 import한 파일은
`generated-client-unscanned:`, 매개변수를
경로로 흘려보내는 함수는 `http-wrapper-undeclared:`, 선언과 맞는 심볼이나 호출이 없는 래퍼와 위에서
설명한 래퍼 호출은 `http-wrapper-unresolved:`, 알 수 없는 base 뒤의 상대 경로는
`ambiguous-base-join:`입니다. 호출에 대한 항목은 확인할 자리(`sites`: 프로젝트 상대 경로, 줄, 감싸는
선언. 최대 64개)로 끝납니다.
이 공백들은 숨긴 호출의 경로 상한을 증명할 수 없어 `limitationScopes`를 싣지 않습니다 — 계약대로
스코프 없는 한계는 모든 선언에 적용됩니다.
여기서는 인덱스가 선택입니다: 찾으면 USR을 붙이고, 없으면 qualifiedName만 싣고
`missing-route-usrs:`로 까닭을 알립니다. 인덱스 스토어 없음, 이 프로젝트의 선언이 없는 스토어, 맞는
선언이 여럿, 맞는 선언 없음, 다른 인자 레이블로 색인된 선언을 구분합니다. `--index-store`로 지정한 스토어에 프로젝트 선언이 하나도
없으면 다른 명령처럼 종료 코드 2로 실패합니다(`--allow-empty-index`면 이어 갑니다). 여러 모듈이 같은
파일을 컴파일하면 선언마다 모듈 수만큼 USR이 있습니다. 소스의 선언 이름과 같은 위치에 색인된 USR들
가운데 사전순 첫 값을 싣고 `route-usrs-multi-module:`에 모듈 이름을 적습니다. 그 위치에 색인된 USR이
없으면 이름이 같은 선언이 하나뿐이어도 그 USR을 붙이지 않고 맞는 선언 없음으로 셉니다. 어느 타깃도 켜지
않은 `#if` 안의 타입, 지역 함수, 빌드한 뒤 줄이 밀린 선언이 그렇습니다. 마지막 경우는 다시 빌드하면 붙습니다.
그 위치에 다른 인자 레이블로 색인된 함수나 이니셜라이저(소스는 `load(slug:)`인데 색인은 `load(id:)`)는
빌드했을 때의 선언입니다. 여러 모듈이 색인했어도 그 USR은 붙이지 않고, 다시 빌드하라는 말과 함께 따로 셉니다.
`bridges`가 거부하는 인자는 같은 이유로 거부합니다.

### `skill` — 코딩 에이전트에게 이 도구 쓰는 법 설치하기

```bash
cartograph skill
```

프로젝트에 `.claude/skills/cartograph/SKILL.md`를 씁니다. 먼저 읽어 보고 싶으면 저장소의
[`Skills/cartograph/SKILL.md`](Skills/cartograph/SKILL.md)에 같은 파일이 있습니다. 둘이
갈라지면 테스트가 실패하므로, 사람이 검토한 것과 에이전트가 실제로 받는 것이 다를 수
없습니다. `--project ~`로 설치하면 한 프로젝트가 아니라 전체에 적용됩니다.

이 문서의 대부분은 어떤 명령을 실행하라는 내용이 아닙니다. 에이전트는 판정을 망설임 없이
편집으로 옮기기 때문에, 답이 *증명하지 않는 것*에 분량을 씁니다 — `unreachable`은 그래프에
대한 사실이지 삭제 허가가 아니라는 것, `limitations`를 같은 호흡에 읽어야 한다는 것,
`suppressedByBaseline`은 팀이 이미 내린 결정이라는 것, 그리고 `graph --format json`을 통째로
컨텍스트에 밀어 넣어도 `query`로 답할 수 없는 질문에는 답하지 못한다는 것.

이 저장소는 Claude Code 플러그인이기도 합니다. 같은 스킬을 싣고 `serve`의 MCP 서버를 선언합니다.

```
/plugin marketplace add ictechgy/cartograph
/plugin install cartograph@cartograph
```

플러그인에는 바이너리가 없습니다. 서버는 `cartograph serve --project ${CLAUDE_PROJECT_DIR}`이고
`cartograph`를 이름으로 띄우므로, CLI를 먼저 설치하고(Homebrew나 릴리스 압축 파일, [설치](#설치)
참고) Claude Code가 쓰는 `PATH`에서 `cartograph --version`이 동작하는지 확인하세요. 없으면 플러그인의 서버가
시작하지 못하고 스킬의 명령도 같은 이유로 실패합니다. 서버는 그 `PATH`에서 처음 찾은
`cartograph`이므로 도구는 플러그인 버전이 아니라 그 바이너리의 버전을 따릅니다.

플러그인의 서버는 세션이 시작된 프로젝트 루트인 `${CLAUDE_PROJECT_DIR}`를 분석하고, 세션이 git
worktree로 들어가도 이 값은 그대로입니다. git worktree나 다른 디렉터리에서는 CLI에
`--project <그 디렉터리>`를 주세요. `--project`는 `.cartograph.yml`의 `project_path`보다도
우선하므로, Xcode 프로젝트가 하위 디렉터리에 있으면(Flutter·React Native 앱의 `ios/`)
`--project ios`를 준 `serve` 항목을 직접 추가하세요. Claude Code는 여러 곳에 설정된 같은 서버를
한 번만 연결하며 플러그인보다 local·project·user 범위를 우선하고, 플러그인의 서버는 명령으로
대조합니다. 인자까지 비교하는지는 문서에 없으므로 `/mcp`에 둘 다 보이면 플러그인 쪽을 끄세요.
모든 프로젝트에 설치한 플러그인은 Swift 코드가 없는 프로젝트에서도 서버를 띄웁니다. 도구를
부르기 전에는 아무것도 읽지 않고, 그런 프로젝트에서는 분석 도구가 답 대신 오류를 돌려줍니다.

### `metrics` — 아키텍처 지표

```bash
cartograph metrics --level module
```

Robert C. Martin의 패키지 지표를 이 그래프 위에서 계산합니다. 이 저장소에서 돌린 결과:

```
NODE                   Ca  Ce     I     A     D           ZONE
---------------------  --  --  ----  ----  ----  -------------
CartographCore          8   0  0.00  0.04  0.96   zone-of-pain
CartographAnalysis      2   1  0.33  0.00  0.67   zone-of-pain
CartographConfig        1   1  0.50  0.00  0.50   zone-of-pain
CartographIndexStore    1   1  0.50  0.00  0.50   zone-of-pain
CartographSyntax        1   1  0.50  0.00  0.50   zone-of-pain
CartographExport        1   2  0.67  0.06  0.27  main-sequence
CartographKit           1   5  0.83  0.00  0.17  main-sequence
CartographTestSupport   0   1  1.00  0.00  0.00  main-sequence
cartograph              0   3  1.00  0.00  0.00  main-sequence
```

`CartographCore`가 zone-of-pain 깊숙이 자리한 것은 예상대로입니다 — 모두가 의존하는 구체적인
도메인 모델이기 때문입니다. 지표는 따라야 할 규칙이 아니라 답해야 할 질문입니다.

지표에 상한이 꼭 필요하면 `.cartograph.yml`의 `thresholds`가 경고로 바꿔 줍니다. `max_instability`와
`max_distance`는 비율의 상한이고, `max_efferent_coupling`은 Ce 자체의 상한입니다. 불안정도는
비율이라 셋에 의존하는 모듈과 서른에 의존하는 모듈이 모두 1.00으로 읽힐 수 있습니다. 모든
계층에 손을 뻗는 모듈을 잡는 것은 절대 개수입니다. 고립 정점은 판정하지 않으며, 경고가 남으면
`metrics --strict`가 실행을 실패시킵니다.
`check`는 지표 임계값을 평가하지 않으므로 CI에서는 `metrics --strict`를 별도 단계로 돌리세요.
모든 임계값은 설정을 읽을 때 범위를 검사하므로 `metrics`만이 아니라 모든 명령에 적용됩니다. 개수
상한(`max_cycles`, `max_unused_symbols`, `max_rule_violations`, `max_efferent_coupling`)은 0 이상,
`max_instability`와 `max_distance`는 0 이상 1 이하여야 합니다. 그 밖의 값은 키 이름을 담은 설정
오류(종료 코드 2)입니다. 음수 개수는 모든 실행을 실패시키고, 백분율로 쓴 비율 상한(`90`)이나 `.nan`은
아무것도 걸지 못하기 때문입니다.

### `rules` — CI에서 아키텍처 강제

```yaml
# .cartograph.yml
layers:
  - name: Presentation
    match: ["Features/**", "*ViewController"]
  - name: Domain
    match: ["Domain/**"]
  - name: Data
    match: ["Data/**", "*Repository"]

rules:
  - name: 프레젠테이션은 데이터 계층에 직접 접근하지 않는다
    from: Presentation
    deny: [Data]
  - from: Domain
    allow: []          # 도메인 계층은 아무것에도 의존하지 않는다
```

```bash
cartograph rules --strict
```

레이어 판정은 정점 이름·모듈 이름·파일 경로를 모두 대상으로 삼습니다. 팀마다 레이어를
디렉터리로 정의하기도 하고 이름 규칙으로 정의하기도 하기 때문입니다. 어느 레이어에도 속하지
않는 정점은 `info`로 보고합니다 — 규칙이 무엇을 덮지 못하는지 모르면 "통과"라는 결과를
믿을 수 없습니다.

파일 패턴은 절대 경로와 `--project` 기준 상대 경로(기본값은 현재 디렉터리)를 모두 받습니다.
`Features/**`는 그 프로젝트 루트 아래의 컴파일러 위치와 맞고, 먼저 일치하는 레이어가 우선합니다.
모듈 그래프에는 소스 위치가 없으므로 그 레벨에서는 모듈 이름 패턴을 쓰세요. 디렉터리 규칙에는
`--level file` / `--level type`을 선택합니다. 서비스는 주입된 파일 시스템에서 루트 별칭을 확인합니다.
임베더는 순수 `LayerRuleEvaluator`에 리터럴 `projectPath`나 직접 확인해 준비한 `projectPaths`를
전달할 수 있습니다. 평가기 초기화는 별칭을 해석하거나 파일을 읽지 않습니다.

한쪽을 뜻한 패턴이 다른 쪽에 걸릴 수 있습니다. 모듈 이름으로 정의한 레이어
`match: ["Networking"]`는 `App` 모듈에 선언된 네임스페이스 타입 `enum Networking`에도 맞고, 먼저
일치하는 레이어가 우선하므로 그 타입은 네트워킹 레이어로 들어가 `App` 안의 사용이 네트워킹 레이어의
규칙으로 판정됩니다. `match_on`은 레이어의 패턴을 `name`, `module`, `path` 중 고른 대상에만
대조합니다. 값 하나나 목록으로 씁니다.

```yaml
layers:
  - name: Networking
    match: ["Networking"]
    match_on: module        # 또는 [name, path]; 생략하면 셋 모두
```

각 대상은 기본 판정이 이미 비교하던 것 그대로이므로, 기대기 전에 경계를 확인하세요.

- `name`은 선언 이름**과** 모듈을 붙인 정규화 이름(`App.Networking`)입니다. 그래서 `Network*` 같은
  이름 패턴은 `NetworkKit` 모듈의 모든 선언에도 여전히 맞습니다. 모듈 규칙에는 `match_on: module`을
  쓰세요.
- `path`는 프로젝트 기준 상대 경로입니다. 프로젝트 밖의 파일만 절대 경로로 대조합니다. `/`가 없는
  패턴은 gitignore 처럼 그 경로의 각 요소 — 모든 디렉터리와 파일 이름 — 에 대조됩니다. 그래서
  `*Network*`에 `match_on: path`를 줘도 `Network/` 디렉터리 아래의 모든 것과 이름을 딴 파일
  (`NetworkError.swift`)에 선언된 타입은 그대로 배정됩니다. 막아 주는 것은 선언 이름에 맞는 경우입니다
  — `Domain/Errors.swift`에 선언된 `NetworkError` 타입은 잡히지 않습니다. 프로젝트 루트 위의 디렉터리는
  후보가 아니므로 `~/NetworkApps/` 아래에 체크아웃해도 모든 정점이 배정되지 않습니다. 절대 경로를
  뜻한다면 절대 패턴(`/Users/me/NetworkApps/**`)으로 쓰세요. 디렉터리 규칙에는 `Network/**`처럼
  프로젝트 루트에 고정된 패턴을 쓰세요.

`match_on`이 없는 레이어는 예전과 똑같이 판정합니다. `path`만 보는 레이어는 소스 위치가 없는 모듈
정점에는 맞지 않습니다. 알 수 없는 값, 빈 목록, 값을 비운 `match_on:`은 설정 오류입니다.

`--explain <노드>`는 그 정점이 어느 레이어에 들어갔는지, 어느 패턴이 그렇게 만들었는지,
그 레이어에서 출발하는 규칙이 무엇인지 보여 줍니다 — 설정을 디버깅할 때 실제로 던지는
질문들입니다. 레이어가 `match_on`을 지정했으면 일치 줄 끝에 붙습니다. 예:
`matched: Networking against 'Networking' (match_on: module)`.

```console
$ cartograph rules --explain CartographKit
CartographKit is in layer 'Assembly'.
  matched: CartographKit against 'CartographKit'
  rules from 'Assembly':
    조립 계층은 인터페이스를 알지 못한다
```

규칙에는 선택 필드 `rationale`(왜 이 규칙이 있는지)과 `hint`(위반을 어떻게 고치는지)를 적을 수
있습니다. 위반만 알리면 읽는 쪽 — 특히 결과를 곧바로 편집으로 옮기는 코딩 에이전트 — 은 규칙을
피해 가는 가장 짧은 편집을 고릅니다. 팀이 적은 이유와 안내가 함께 가야 의도에 맞는 수정을
고를 수 있습니다.

```yaml
rules:
  - name: 프레젠테이션은 데이터 계층에 직접 접근하지 않는다
    from: Presentation
    deny: [Data]
    rationale: 뷰는 데이터베이스 없이 테스트할 수 있어야 한다.
    hint: Domain 계층의 유스케이스를 주입해 쓰세요.
```

두 값은 위반 진단의 `details`에 `rationale:`·`hint:` 줄로 실려 `text`와 `json` 리포트에 나오고,
`--explain`에도 보입니다. 한 줄 메시지만 싣는 형식(`xcode`, `github-actions`, `checkstyle`,
`sarif`)에는 나오지 않습니다. 여러 줄로 적으면 한 줄로 접고, 빈 값은 적지 않은 것으로 봅니다.
베이스라인 지문에는 들어가지 않으므로 문구를 고쳐도 기존 베이스라인이 깨지지 않습니다.

### `baseline` — 기존 코드베이스에 도입하기

```bash
cartograph baseline --write .cartograph-baseline.json
```

지금 있는 발견을 기록해 두고 *새로 생긴* 것만 빌드를 실패시킵니다. 지문은 USR 기반이라
코드를 파일 안에서 위아래로 옮겨도 억제한 발견이 되살아나지 않습니다. `dead`가 내는 경고
(`unused-import`·`unused-parameter`·`assign-only`·`superfluous-ignore`·`redundant-public`)를 전부
기록하므로 `dead`는 받아들인 경고를 억제한 수로 세고, 드라이런 `fix --strict`는 새로 생긴 것으로만
실패합니다. import와 파일 범위 `cartograph:ignore:all` 주석에는 USR이 없어 파일로 식별하며(import는
가져오는 이름도 함께), 파일은 프로젝트 루트 기준 상대 경로로 적습니다 — 커밋한 베이스라인이 다른
경로의 체크아웃에서도 맞습니다. 프로젝트 루트 밖 파일은 절대 경로 그대로입니다.
순환은 대표 경로의 정점들로 식별하므로, 대표가 바뀐 요소는 — 요소 안을 고쳤거나 릴리스가 다른 대표를
고르게 됐을 때(CHANGELOG 가 알립니다) — 새 발견으로 보고되고 예전 항목은 더 이상 맞지 않습니다.
확인한 뒤 베이스라인을 다시 쓰세요.

파일을 쓰는 자리는 언제나 명시적입니다 — `--write`로 주거나, 설정이 `baseline_path`를 정하지
않았다면 프로젝트 루트의 기본 이름(`.cartograph-baseline.json`)입니다. 설정의
`baseline_path` 키는 억제 발견을 *읽는* 위치를 나타낼 뿐, 베이스라인이 쓰이는 곳을 정하지
못합니다 — 분석 대상 저장소의 설정이 임의의 경로에 쓰기를 지시할 수 있어서는 안 되기
때문입니다. `baseline_path`가 설정된 채 `--write` 없이 `baseline`을 돌리면 64로 끝나고 그
이유를 말합니다.

`--baseline`이나 `baseline_path`로 이름을 붙인 베이스라인은 있어야 합니다. 없으면 베이스라인을
적용하는 명령(`dead`, `cycles`, `metrics`, `rules`, `fix`, `query`, `check`)이 모두 인덱스를 열기
전에 64로 끝납니다 — 경로 오타 하나에 억제가 전부 사라져 받아들인 발견이 새 발견으로 보고되는
일을 막기 위해서입니다. 기본 이름 `.cartograph-baseline.json`은 그대로 선택 사항입니다 — 이름을
붙이지 않으면 있을 때만 읽습니다. 기록은 베이스라인을 읽지 않으므로 커밋해 둔 `baseline_path`
자리에 `baseline --write`로 처음 파일을 만들 수 있고, 그동안 베이스라인을 적용하지 않는 명령은
그대로 돕니다. `serve`는 없는 `--baseline`이면 시작할 때 64로 끝나고, 없는 `baseline_path`면 파일이
생길 때까지 `cartograph_query`와 `cartograph_check`가 오류 결과를 냅니다. 이름 붙인 파일이 있는데
읽을 수 없으면 지금처럼 도구 실패(2)입니다.

### `--since` — 이번 PR이 건드린 자리만 보기

```bash
cartograph dead --since origin/main --strict
cartograph dead --since origin/main --since-lines --strict  # 선택적 현재 줄 필터
```

주어진 git 기준점 이후 바뀐 모델링 대상 파일**에 위치한** 발견만 보고합니다 — Swift,
Objective-C, Interface Builder 확장자를 대상으로 커밋된 변경, 추적 파일의 미커밋 변경,
아직 추가하지 않은 새 파일을 모두 포함합니다. 모델링하지 않는 변경은 한계로 알립니다.
그래프는 여전히 프로젝트 전체로 만듭니다 — 좁힌 그래프에서 나온 도달성 판정은 그냥 틀린
값이기 때문입니다. 좁히는 것은 보고뿐입니다. 순환에는 위치가 하나만 있지 않으므로 `cycles`와
`check`는 강한 연결 요소의 정점 중 하나라도 바뀐 파일에 선언이 있으면 대표 경로가 어디를 지나든
그 순환을 보고합니다 — 타입은 익스텐션도, 모듈은 그 모듈의 어느 파일이든 셉니다.

`dead --since <revision> --since-lines`는 진단의 **위치 줄**이 추가·수정된 경우로 보고를
더 좁히는 선택 기능입니다. 유일한 merge-base와 현재 추적 파일의 최종 작업 트리를 직접 비교해
커밋·staged·unstaged 변경을 현재 파일 좌표로 계산합니다. 중간에 바꿨다가 기준 내용으로 되돌린
줄은 선택하지 않습니다. 기존 파일 단위 `--since` 기본값은 그대로입니다. `dead`에서만 쓸 수
있고 비어 있지 않은 `--since`가 필요하며 `--explain`과 함께 쓰면 사용 오류(64)입니다.
베이스라인과 `--strict`는 필터를 거친 발견에 적용됩니다.

| 변경 또는 불확실성 | `--since-lines` 선택 |
|---|---|
| 텍스트 추가·교체 | 문맥 0인 hunk의 추가 측 줄, 1-based |
| 선언 위치는 그대로이고 아래 본문만 수정 | 선언 발견은 범위 밖이며 선언 전체 범위를 추론하지 않음 |
| 순수 삭제 | 현재 줄은 선택하지 않고 삭제 경로도 제외 |
| 이름 변경 | 감지를 끄므로 옛 경로 삭제와 새 파일 추가로 처리 |
| untracked 파일 | 무시되지 않은 파일 전체, 콘텐츠 필터 실행 없음 |
| binary·모드만 변경·symlink/gitlink·해석 불가/hunk 없는 patch | 파일 전체로 대체하고 stderr에 `since-lines:` note |
| 진단 위치 없음 | 보존; 선택된 파일의 알 수 없는/0 이하 줄도 보존 |
| unmerged index·복수 merge-base·UTF-8 아닌 경로·Git 실패 | 종료 2로 중단하며 일부 결과를 깨끗한 성공으로 내지 않음 |

경로는 NUL로 구분된 저장소 루트 기준 Git 출력에서 얻고 각 patch에는 literal pathspec을 써서
공백·탭·한글·Git pathspec 특수문자를 그대로 처리합니다. `--project`의 기존 작업 디렉터리 기준
해석을 유지하고 symlink 별칭은 대조 전에 정규화합니다. 편집 후 인덱스를 다시 빌드하세요.
이 렌즈는 진단 위치를 비교하며 오래된 컴파일러 좌표나 소스 동일성을 복구하지 않습니다.
범위 안 발견이 없다는 결과는 전체 CI 게이트를 대신하지 않습니다.
줄 모드는 변경된 추적 경로마다 patch를 하나씩 읽으므로 큰 변경에서는 파일 모드보다 비쌀 수 있습니다.

이것은 "이번 변경이 무엇을 건드렸나"에 답하지, "이번 변경이 무엇을 만들었나"에 답하지
않습니다. 건드리지 않은 파일에 선언된 심볼의 마지막 호출을 이번 커밋이 지웠다면 그 심볼은
죽지만, 발견의 위치는 건드리지 않은 파일이라 보고되지 않습니다. 그 경우는 다음 전체
실행에서 베이스라인이 잡습니다. `--since`는 렌즈이지 증명이 아닙니다. 그래서 `baseline`은
`--since`를 거부합니다 — 일부만 기록해 두면 나중에 범위 밖 부채가 전부 신규로 보이기
때문입니다. `query`도 거부합니다 — 선언 하나는 발견 목록이 아니라 렌즈를 걸 자리가
없습니다. `graph`(보고가 아닌 프로젝트 전체), `bridges`(일부만 내면 하류 조인이 빠진
핸들러로 읽습니다), `--explain` 답변(질의처럼 단일 대상)도 같습니다. `--since`가 듣는 것은
발견 목록을 내는 `dead`·`cycles`·`metrics`·`rules`뿐입니다. `impact --since`는 진단 위치를
거르는 렌즈가 아니라 바뀐 경로를 시드로 삼아 프로젝트 전체 그래프의 소비자를 따라가는 영향
분석입니다 — 삭제와 이름 변경 경로도 포함합니다. `impact`의 `noChanges`는 모델링된 소스
경로가 선택되지 않았다는 뜻이며, 모든 변경 파일이 안전하다는 증거가 아닙니다.

`baseline`과 `--since`는 다른 질문에 답하며 함께 쓸 수 있습니다 — 베이스라인은 오늘의 빚이
늘지 않게 하는 CI 래칫이고, `--since`는 PR을 보는 렌즈입니다. CI에서는 전체 이력을
받아야 합니다(`fetch-depth: 0`). 그러지 않으면 기준점을 찾지 못합니다.

이 git 조회는 분석 대상 저장소 안에서 콘텐츠 필터·외부 diff·textconv·hook·fsmonitor·서브모듈 설정을
끈 채 실행하므로(알려진 한계 참고), 내용은 같고 stat만 바뀐 추적 파일도 — 복사한 작업 트리나
같은 내용으로 다시 쓴 파일처럼, git이 인덱스를 갱신하기(`git status`가 갱신합니다) 전까지 —
변경으로 보고합니다. UTF-8이 아니거나 `=`·ASCII 제어 바이트가 있는 이름처럼 안전하게 끌 수 없는 필터 드라이버를 설정한 저장소에서는
`--since`가 그 명령을 실행하는 대신 오류(종료 2)로 멈춥니다.
비공개 임시 Git 설정 include로 Unicode 드라이버의 정확한 바이트 신원을 보존하며 분석 대상 저장소는 수정하지 않습니다.

이 조회는 partial clone의 promisor 원격에서 빠진 객체를 받아 오지도 않습니다. 이름 변경 감지를
끄므로 파일 단위 조회에서는 blobless 클론(`--filter=blob:none`)도 받아 올 것이 없고 보고하는 경로가 같습니다. 클론에
없는 트리가 필요한 비교는 — treeless 클론(`--filter=tree:0`)처럼 — 오류(종료 2)로 멈춥니다.
CI에서는 트리 필터 없이 받으세요.
`--since-lines`는 비교할 blob도 필요하며, 없으면 받아 오지 않고 종료 2로 멈춥니다.

## 설정

프로젝트 루트의 `.cartograph.yml`입니다. `cartograph init`으로 주석 달린 템플릿을 만드세요.
커맨드라인 옵션이 언제나 파일보다 우선합니다. `level` 키를 읽는 것은 해상도로 그리는
명령(`graph`, `cycles`, `metrics`, `rules`)뿐입니다 — 나머지에겐 아무 일도 안
합니다(`dead`·`query`는 항상 심볼 레벨이고 `dataflow`는 자체 값 문맥 그래프를 씁니다).
`--level` 플래그와
같은데, 그쪽은 명령이 앞에서 거부합니다.

```yaml
level: module
include: ["Sources/**"]
exclude: ["**/.build/**", "**/*.generated.swift"]

retention:
  retain_public: false            # 라이브러리라면 켜기
  retain_objc_accessible: true    # 기본값 켜짐. 아래 참조
  retain_interface_builder: true
  retain_tests: true
  retain_previews: true
  retain_codable_properties: true
  retain_equatable_properties: true
  retain_hashable_properties: true
  retain_raw_representable_enum_cases: true
  retained_names: ["*.shared"]
  retained_files: ["Sources/Generated/**"]

thresholds:                  # 개수는 0 이상, 비율은 0 이상 1 이하(아니면 종료 코드 2)
  max_cycles: 0
  max_unused_symbols: 0
  max_rule_violations: 0
  max_instability: 0.9       # 백분율이 아니라 비율(90이 아니라 0.9)
  max_distance: 0.8
  max_efferent_coupling: 8   # 정점 하나가 의존해도 되는 서로 다른 정점 수(Ce)

baseline_path: .cartograph-baseline.json    # 억제 발견을 읽어 오는 위치.
                                            # `cartograph baseline`은 --write 또는
                                            # 프로젝트 루트 기본값에만 씁니다. 정해 두면
                                            # 파일이 있어야 합니다(없으면 64)
external_retentions_path: .isthmus/retentions.cartograph.json   # isthmus 산출물. `bridges` 참조
derived_data_path: DerivedData    # CI가 -derivedDataPath로 둔 위치
report_format: text               # text json xcode checkstyle github-actions sarif
graph_format: dot                 # dot mermaid json html
strict: false
```

파일에 적은 상대 경로(`index_store_path`, `derived_data_path`, `baseline_path`,
`external_retentions_path`)는 명령을 어디서 실행하든 프로젝트 루트 기준입니다. 그래서 모노레포
루트에서 `cartograph check --project ios`를 돌리면 `derived_data_path: DerivedData`는
`ios/DerivedData`입니다. 같은 경로를 커맨드라인으로 주면(`--index-store`, `--derived-data`,
`--baseline`, `--external-retentions`) 현재 디렉터리 기준입니다.

모르는 키는 오류 대신 경고로 알립니다 — 오타 하나 때문에 빌드가 멈추는 대신 무엇이
무시됐는지 알려 줘야 하기 때문입니다.

## 보존 규칙

인덱스 스토어에는 컴파일러가 본 것만 기록됩니다. 런타임 셀렉터, 합성된 `Codable`,
Interface Builder 연결, 원시값 열거형의 동적 생성은 전부 보이지 않습니다. 아래 규칙이 그
공백을 메우며, 각 규칙은 *왜* 살렸는지를 함께 남기므로 `--explain`이 답할 수 있습니다.

| 보존 대상 | 근거 |
|---|---|
| `@main`, `@UIApplicationMain`, `@NSApplicationMain`과 그 타입의 `main()` | 진입점 |
| `main.swift`의 모든 최상위 선언 — 함수·타입·변수를 가리지 않음 | 진입점: 최상위 코드가 그 파일에서 실행되므로 거기 둔 안 쓰는 도우미는 보고되지 않습니다. `dead --explain`이 그렇게 말합니다 |
| `XCTestCase` 하위 클래스와 인자 없는 `test…()` | XCTest |
| `@Test`, `@Suite` | swift-testing |
| `retain_public`일 때 `public`/`open` | 공개 API |
| `@objc`, `@objcMembers`(멤버로 전파), Clang `c:` USR | Objective-C 런타임 |
| `@IBOutlet`, `@IBAction`, `@IBInspectable`, `@IBSegueAction` | Interface Builder |
| `.xib`/`.storyboard`의 `customClass`로 지정된 타입 | Interface Builder만 참조 |
| 원시값·`CaseIterable` 열거형의 케이스 | `init(rawValue:)`와 `allCases`가 동적. 열거형 자체가 도달 가능할 때만 |
| `CodingKeys` 케이스 | 합성된 `Codable` |
| `@propertyWrapper`의 `wrappedValue`, `projectedValue`, 이니셜라이저, `static subscript(_enclosingInstance:…)` | 래퍼 규약 |
| `@resultBuilder`의 `build*` | 빌더 규약 |
| `Codable` 타입의 저장 프로퍼티 | 합성된 인코딩이 참조를 남기지 않음 |
| 원시값 없는 `Codable` 열거형의 케이스(`retain_codable_properties`) | 합성 디코딩이 케이스 이름으로 만듦 |
| `Equatable`/`Hashable`(그리고 `Comparable`) 타입의 저장 프로퍼티 | 합성된 `==`/`hash(into:)`가 참조를 남기지 않음 |
| 분석 범위 밖 선언을 오버라이드하거나 준수하는 **멤버** | 프레임워크가 호출. 이 규칙만으로 소유 타입까지 살리지는 않음 |
| `@dynamicCallable` 타입, 그 속성을 상위 클래스나 프로토콜에서 물려받은 타입, 이 타입들에 메서드를 물려주는 상위 클래스와 프로토콜의 인스턴스 메서드 `dynamicallyCall(withArguments:)`, `dynamicallyCall(withKeywordArguments:)` | 컴파일러가 `value(1)` 자리에서 호출. 메서드를 선언한 타입 자체가 도달 가능할 때만. 익스텐션에서 메서드를 주는 프로토콜은 그것을 익스텐션에서 준수한(`extension Sum: Lending {}`) 살아 있는 호출 가능한 타입에서도 닿습니다. 상위 클래스의 익스텐션에 적은 준수도 같습니다. 같은 익스텐션에 적은 다른 프로토콜은 닿지 않습니다 |
| `subscript(dynamicMember:)`, `@_dynamicReplacement`, `dynamic` | 동적 디스패치 |
| 컴파일러 합성 선언 | 지울 수 없음. 그것을 담은 타입까지 살리지도 않음 |
| `// cartograph:ignore`, `// cartograph:ignore:all` | 사용자가 지정 |
| `retained_names`, `retained_files` 글롭 | 사용자가 지정 |
| 권한·I/O 오류로 소스를 읽지 못한 선언 | 보존 정보가 불완전함(`sourceUnavailable`). 접근을 복구하고 다시 분석 |
| `--external-retentions`가 지목한 선언 | 다른 플랫폼이 브리지를 넘어 호출. `--explain`이 근거를 인용 |
| 컴파일러가 색인한 Git 무시 소스(gitignore 한 R.swift·SwiftGen·Sourcery 출력) 중 `include`/`exclude` 범위 안의 파일이 쓰는 선언. `.build`·`DerivedData` 아래 빌드 도구 플러그인 출력은 살펴보지 않음 | 호출자가 분석 범위 밖에 있음(`ignoredSourceReference`) |

컴파일에 필요한 선언과 런타임 사용은 별개입니다. 컴파일러가 관측한 매크로 참조는 적용된
소유 타입이 도달 불가능해도 매크로를 보존합니다. 마찬가지로 소스에 남은 annotation은
프로퍼티 래퍼·결과 빌더와 규약 멤버를 컴파일에 요구할 수 있습니다. 이 선언의 보존이
annotation을 쓴 소유자의 런타임 도달성을 뜻하지는 않습니다. 도달 불가능한 소유자를
제거하는 것과 그 소스가 요구하는 선언만 제거하는 것은 다른 변경이며, `unreachable`은
삭제 권고가 아닙니다.

**`retain_objc_accessible`은 기본값으로 켜져 있습니다.** Periphery는 기본값이 꺼져 있었고,
그것이 혼합 언어 UIKit 프로젝트에서 오탐의 가장 큰 원인이었습니다. 아무도 믿지 않는 미사용
코드 탐지기는 없는 것만 못하므로, Cartograph는 살리는 쪽으로 기웁니다.

**`retain_equatable_properties`와 `retain_hashable_properties`도 기본값으로 켜져 있습니다.**
Periphery는 둘 다 꺼져 있습니다. 합성된 `==`나 `hash(into:)`만 읽는 저장 프로퍼티는 인덱스에
읽기 흔적을 남기지 않으므로, 살리는 쪽이 보수적입니다. 그런 프로퍼티를 보고받고 싶으면 둘을
끄세요. 이 두 보존 이유는 소유 타입이 도달 가능한 경우에만 적용됩니다. 생성되지 않는
중첩 `Equatable`/`Hashable` 타입의 저장 프로퍼티가 미사용 바깥 타입을 보존하지 않습니다.
`Codable`과 명시적 보존 규칙은 별도로 유지됩니다.

**열거형 케이스는 자기 열거형을 살리지 않습니다.** `init(rawValue:)`, `allCases`, 합성 디코딩은 아무도
이름으로 부르지 않은 케이스를 만들지만, 그 열거형을 이름으로 부르는 코드가 있을 때만 그렇습니다. 그래서
아무도 참조하지 않는 열거형은 열거형 한 건으로 보고합니다. 이름으로 부른 케이스는 자기 열거형을 살립니다.
컴파일러가 색인한 Git 무시 소스에서만 불러도 마찬가지입니다. `CodingKeys`는 무조건 보존합니다. 합성
코딩이 참조를 남기지 않아 그 소유자가 도달 가능해 보이는 일이 없기 때문입니다.

이 준수들은 상속 절뿐 아니라 컴파일러 인덱스에서도 읽습니다. 그래서 `Swift.Codable`, 조합
(`Codable & Hashable`), 타입 별칭(`typealias Model = Codable & Hashable`), 프로젝트 프로토콜 경유
(`protocol APIRequest: Encodable` 뒤의 `struct Login: APIRequest`)로 써도 적용됩니다. 상위 클래스의
준수는 하위 클래스가 더한 프로퍼티에 적용하지 않습니다. 합성 코딩이 그 프로퍼티를 읽지 않기 때문입니다.

프로토콜 요구사항은 오버라이드 관계를 역방향으로 따라가며 처리합니다. 요구사항이 호출되면
그 구현이 전부 도달 가능해집니다 — 단, 구현을 소유한 타입 자체가 도달 가능할 때만이어서,
한 번도 만들어지지 않는 타입이 자신이 호출하는 모든 것을 되살리지는 않습니다. 앞쪽 절반이
없으면 프로토콜 뒤의 타입이 전부 죽어 보이고, 뒤쪽 절반이 없으면 죽은 코드가 쓰이지 않는
준수 뒤에 숨습니다. 두 절반 모두 이 도구를 자기 자신에게 돌리는 과정과 외부 리뷰에서
드러났습니다.

구체 구현을 직접 호출했다고 그 프로토콜 요구사항까지 사용한 것은 아닙니다. 실제 요구사항
호출은 해당 구현과 프로토콜 익스텐션의 기본 구현을 활성화하며, 요구사항의 상속과 클래스
오버라이드 관계도 유지합니다. 선택한 그래프 밖의 프레임워크 계약은 보수적으로 다룹니다.

컴파일러의 넓은 `dynamic` 발생 역할은 Swift의 명시적 `dynamic` 제어자와 다릅니다. 유일한
소스 식별자 위치와 해석된 속성이 일치할 때만 인덱스 근거를 정정합니다. 명시적 `dynamic`,
런타임 치환, Objective-C 노출, 알 수 없는 매크로·소스는 계속 보호하며, 실제로 호출되지 않는
일반 익스텐션 도우미는 보고할 수 있습니다.

`--retain-public`에서는 프로토콜 요구사항과 enum case가 바깥 선언의 접근 수준을 상속하며,
접근 수준을 명시한 익스텐션은 멤버의 기본 접근을 정합니다. public class·struct의 일반 멤버는
여전히 기본값이 internal이고, 익스텐션의 개별 멤버는 기본 접근을 명시적으로 바꿀 수
있습니다.

### 알려진 한계

- **지역 함수 구분에는 소스와 인덱스 근거가 필요합니다.** 신선한 소스에서 함수·메서드·
  이니셜라이저·디이니셜라이저의 정확한 인덱스 소유자와, 모호하지 않은 지역 호출 또는 함수
  값 참조 사슬을 확인하면 지역 함수를 복원합니다. `query`·`impact`의 직접 소비자는 지역
  함수가 되고 바깥 함수는 실제 전이 깊이로 표시됩니다. 익명 클로저는 가장 가까운 이름 있는
  소유자에 남습니다. 기존 `usr` 필드의 `cartograph:local-function:`은 컴파일러 USR이 아닌
  Cartograph 합성 키이며 그대로 다시 질의할 수 있습니다. 지역 선언의 줄·열이 바뀌면 이 키도
  바뀝니다. 호출되지 않거나 재귀만 있는 지역 함수, 이름 가림·오버로드, 지원 밖 매크로·조건부
  컴파일, 낡거나 시각을 모르는 파일은 바깥 인덱스 소유자로 남기고 실제 개수를
  `local-function-projection`으로 알립니다 — 이런 경우 정확한 소유자는 소스를 확인해야
  합니다. 프로퍼티·서브스크립트 접근자는 구분하지 않으며, 호출·일반 참조·포함 관계를 제외한
  사용자 간선 필터에서는 구분을 끕니다. 기본 타입·파일·모듈 그래프는 그대로이고, 심볼
  그래프에는 복원된 지역 함수 사이의 실제 재귀 관계가 나타날 수 있습니다.

- **파일별 신선도가 모든 빌드 구성의 완전성을 뜻하지는 않습니다.** 파일을 포함한 관측 유닛의
  가장 오래된 시각으로 같은 파일의 일부 문맥만 재빌드한 경우를 알리고 범위 안의 헤더 의존성도
  포함합니다. 인덱스에 없던 구성은 알 수 없고, 옛 유닛이 남으면 새 인덱스를 만들 때까지
  낡거나 누락된 경로의 경고가 유지될 수 있습니다. 가장 오래된 시각이 없는 옛 스냅샷은
  기존 최신 시각으로 폴백하므로 여러 문맥의 신선도를 증명하지 못합니다. 유닛을 찾지 못한
  파일은 별도로 알립니다.

- **`#Preview` 매크로 본문.** `#Preview` 안에서만 쓰이는 타입은 매크로 확장 시 컴파일러가
  참조를 남긴 경우에만 보존됩니다. `PreviewProvider` 준수는 직접 인식하지만 `#Preview` 매크로는
  그렇지 않습니다.
- **Interface Builder 연결을 개별로 대조하지 않습니다.** `retain_interface_builder`가 켜져
  있으면 실제 연결 여부와 무관하게 모든 `@IBOutlet`·`@IBAction`을 보존하므로, 연결이 끊긴
  아웃렛은 보고되지 않습니다. 커스텀 클래스는 이름으로 대조합니다.
- **Objective-C는 컴파일된 Clang 인덱스 범위에서 분석합니다.** 개발 브랜치는 `.m`/`.mm`
  구현의 선언·참조를 그래프에 포함하고, 실제 `c:` USR의 외부 보존을 적용합니다.
  헤더 자체를 별도 스캔하거나 동적 메시지 전달을 완전히 해석하지는 않습니다.
  `retain_objc_accessible`의 보수적 기본값은 유지합니다. 인덱스가 없는 소스는 여전히 공백입니다.
- **다른 언어의 호출자는 isthmus를 통해서만 압니다.** `bridges`는 Swift가 선언한 것을
  내보낼 뿐이고, Dart나 JavaScript가 실제로 부르는지는 이 도구가 하지 않는 조인입니다.
- **그래프에서는 대입도 사용으로 셉니다.** `dead`는 인덱스가 남기는 read/write 역할로
  대입만 되는 프로퍼티를 `assign-only` 경고로 보고합니다(`dead` 절 참고). 하지만 그래프의
  참조 간선은 한 종류뿐이라 `counter.neverRead = 1`만 있어도 `bump()`는 `neverRead`의
  사용처가 됩니다. `query`는 `reachable`이라고 답하고 `impact`와 `graph`에도 그 간선이
  보입니다. 경고와 이 답들이 일치하리라 기대하지 말고 함께 읽으세요.
- **컴파일되지 않은 `#if` 분기는 존재하지 않습니다.** 인덱스 스토어는 실제로 빌드한 구성만
  압니다.
- **신뢰할 수 없는 저장소의 `.git` 읽기.** `--since`(이 옵션을 받는 모든 명령)와
  `language-traversal`의 기본 revision은 분석 대상 저장소 안에서 `git`을 실행합니다. `.git`이
  통째로 배포된 저장소는 git이 실행할 명령을 공격자가 고를 수 있으므로, 이 읽기 전용 조회는
  저장소가 설정한 콘텐츠 필터(`clean`·`smudge`·`process`), 외부 `diff`·`textconv` 드라이버,
  `fsmonitor`, 커밋 서명 표시, 서브모듈 설정을 끄고, 작업 트리를 필터로 다시 읽지 않습니다.
  partial clone의 promisor 원격에서 빠진 객체를 받아 오지도 않습니다(`GIT_NO_LAZY_FETCH=1`). 그
  fetch는 저장소 설정이 고른 명령(`remote.<이름>.uploadpack`, `core.sshCommand`, `ext::` URL)을
  실행하기 때문입니다. 이 변수를 모르는 git을 위해 빈 `GIT_ALLOW_PROTOCOL`도 함께 줍니다. 물려받은
  `GIT_*` 변수는 먼저 전부 지웁니다. git 훅 안에서는 `GIT_DIR` 때문에 다른 저장소의 답이 나올 수 있기
  때문입니다. `GIT_CONFIG_*`도 지우므로 `safe.directory` 같은 설정은 git 설정 파일에 두세요. git의 표준 입력은
  `/dev/null`이라 그것을 읽는 설정(`include.path=/dev/stdin`)이 호출한 쪽의 입력을 기다리거나 읽지 못합니다.
  소스를 고르는 `git ls-files`도 같습니다. 300초 안에 끝나지 않거나 256 MiB 넘게 출력하는 조회는 멈추고
  실패로 다룹니다. 그 결과 내용은 같고 stat만 바뀐 추적 파일(git이 인덱스를 갱신하기 전의 복사한
  작업 트리 등)도 변경으로 보고되고, git-lfs처럼 필터로 정규화되던 파일은 변경으로 보여 순회가
  `HEAD` revision을 싣지 않으며, 서브모듈이 있으면 순회가 revision을 생략하고, `-c`로 끌 수 없는
  필터 이름이 있거나 조회에 필요한 객체가 클론에 없으면(treeless 클론 `--filter=tree:0`의 옛 트리
  등) `--since`는 오류로 멈추고 순회는 revision을 생략합니다. blobless 클론(`--filter=blob:none`)은
  그대로 동작합니다. 서브모듈 안 소스를 분석해야 하면 `--revision`을 직접 주세요. git 자체는 여전히
  실행됩니다 — git의 SECURITY 문서도 완전히 공격자 통제 하의 `.git`에서는 어떤 git 명령도 안전하지
  않다고 하므로, 의심스러우면 `git clone --no-local` 사본을 분석하세요 — 사용자 전역 git 설정은 그
  밖에는 신뢰합니다. fetch 거부는 git 2.45 이상이나 이전 버전대의 2024년 5월 보안 릴리스(2.39.4,
  2.44.1 등)가 지원합니다. 그보다 오래된 git은 이 설정을 무시하고 객체를 받아 옵니다.
- **프로젝트 루트 밖을 가리키는 디렉터리 링크는 따라가지 않습니다.** 대상이 프로젝트 루트 밖으로
  풀리는 디렉터리 심볼릭 링크(`Sources/App/vendor -> ../shared`, `-> /`)는 프로젝트를 걷는 모든
  탐색이 건너뜁니다. 그 뒤의 소스·헤더·Interface Builder 문서는 읽지 않으므로 `dead`·`query`·
  `impact`·`check`·`routes`·`bridges`·`schema`·`dataflow`에 그 사실이 없고, 거기서만 호출되는
  선언은 도달할 수 없다고 보고될 수 있습니다. `limitations`를 싣는 답은 제외 범위 밖의 그런 링크
  수와 프로젝트 상대 경로를 `symlinked-directories-outside-root`로 알립니다. cartograph는 이 한계를
  사라진 소스처럼 다룹니다 — `impact --format language-traversal`은 `bound` dispatch를 증명하지 않고
  `affected --format xcodebuild`는 선택자를 내지 않습니다. 반면 isthmus는 이 접두사를 분석 공백으로
  읽지 않으므로 저장소에 심은 링크로 isthmus 검사의 심각도를 낮출 수 없습니다. 이렇게 연결한 공유
  코드까지 분석하려면 둘을 모두 품은 디렉터리를 `--project`로 주세요. 루트 안에 머무는 링크는
  지금처럼 따라가고, 파일 링크는 대상이 어디든 지금처럼 읽습니다.

## CI

종료 코드로 "코드에 문제가 있음"과 "도구가 실패했음"을 구분할 수 있습니다.

| 코드 | 의미 |
|---|---|
| `0` | 정상 |
| `1` | `--strict` 상태에서 문제 발견, 또는 설정한 임계값 초과 |
| `2` | 도구 실패 — 인덱스 스토어 없음, 인덱스가 이 프로젝트를 하나도 모름, 읽기 실패, 설정 오류 |
| `64` | 사용 오류 — 알 수 없는 옵션·하위 명령·값, 명령이 받을 수 없는 플래그 조합 |

SwiftPM 커맨드 플러그인을 거치면 `0`과 0이 아닌 값만 남습니다. SwiftPM은 플러그인이 실패하면
모두 1로 끝내고, 원래 코드는 `error: cartograph exited with status N` 줄에만 남습니다. 스크립트가
이 코드들을 구분해야 하면 바이너리나 공식 액션을 쓰세요.

### 공식 액션

컴포지트 액션이 릴리스 바이너리를 내려받고, 인덱스를 만들고, 게이트 하나를 돌린 뒤 SARIF
리포트를 code scanning에 올립니다.
[Marketplace의 Cartograph Swift Analysis](https://github.com/marketplace/actions/cartograph-swift-analysis?version=action-v1.0.0)에서 설치할 수 있습니다.

```yaml
name: Cartograph
on: [push, pull_request]
permissions:
  contents: read
  security-events: write          # upload-sarif 에 필요
jobs:
  cartograph:
    runs-on: macos-15             # Cartograph 는 Xcode 툴체인의 libIndexStore 를 읽습니다
    steps:
      - uses: actions/checkout@v7
        with:
          fetch-depth: 0          # --since 에 기준 커밋 이력이 필요
      - uses: ictechgy/cartograph@action-v1.0.0
        with:
          command: check
          version: 0.31.1
          args: --since ${{ github.event.pull_request.base.sha || github.event.before }}
```

`action-v1.0.0`은 액션 릴리스 태그이고, `version: 0.31.1`은 CLI 바이너리를 선택합니다.
재현 가능한 실행을 위해 둘을 함께 고정하고(`@main`은 개발 브랜치를 따릅니다), 압축 파일까지
고정하려면 `sha256`을 더하세요.
Marketplace의 기본 "Use latest version"은 저장소의 최신 CLI 릴리스를 따릅니다.
액션 릴리스를 쓰려면 `action-v1.0.0`을 선택하거나 위의 버전별 링크를 이용하세요. 입력:

| 입력 | 기본값 | 의미 |
|---|---|---|
| `command` | `check` | `check`(dead·cycles·rules 한 번에), `dead`, `cycles`, `rules` |
| `args` | — | 추가 인자, 예: `--limit 500`. 셸과 같은 따옴표 규칙으로 나누고 확장하지 않음 |
| `version` | `latest` | 내려받을 릴리스 태그, `latest`면 최신 릴리스(notice로 알림) |
| `sha256` | — | `cartograph-<version>-macos-universal.tar.gz`의 SHA-256. 다른 압축 파일이면 스텝이 실패 |
| `binary` | — | 이미 있는 바이너리 경로. 지정하면 내려받지 않음 |
| `project` | `.` | 분석할 프로젝트 루트. 인덱스 스토어는 여기서 자동 탐색 |
| `build` | `swift` | 분석 전 `swift build`, 직접 빌드했다면 `none` |
| `sarif-file` | `cartograph.sarif` | SARIF 2.1.0 리포트 경로 |
| `upload-sarif` | `true` | code scanning 업로드(`security-events: write` 필요) |
| `fail-on-findings` | `true` | `false`면 발견이 있어도 스텝을 실패시키지 않음 |

출력: `exit-code`(사용 오류 `64`를 포함한 원래 CLI 코드), `sarif-file`, `sarif-id`(GitHub 업로드
접수 ID, 업로드를 끄면 빈 값). Xcode 툴체인의
`libIndexStore`를 읽으므로 macOS 러너가 아니면 명확한 메시지와 함께 실패합니다.
`xcodebuild`로 빌드한다면 `build: none`으로 두고 만든 바이너리를 `binary`로 넘기거나,
Cartograph를 직접 설치해 아래 수동 명령을 쓰세요.

내려받은 압축 파일은 GitHub가 릴리스 자산에 기록한 SHA-256 digest와 대조하고, 그중 `cartograph`
실행 파일 하나만 풉니다. digest가 없거나 다르거나 실행 파일이 정규 파일이 아니면 아무것도 실행하기
전에 스텝이 실패합니다. 기록된 digest는 손상되거나 어긋난 다운로드를 잡지만, 릴리스 자산을 교체하면
GitHub가 digest를 다시 계산합니다. 그래서 압축 파일을 고정하는 것은 `sha256`입니다. 값은 릴리스
페이지의 자산 digest에서 `sha256:` 접두사를 뺀 것입니다. `version: latest`면 사용한 릴리스를
notice로 알립니다. 액션은 `GH_TOKEN`을 릴리스를 읽는 스텝에만 주고, 내려받은 바이너리는 토큰이
없는 스텝에서 `--version`으로 처음 실행됩니다.

`args`는 셸과 같은 따옴표 규칙(GitLab 컴포넌트와 같은 Python `shlex`)으로 단어를 나누지만, 셸로
평가하지는 않습니다. `$`, 백틱, 글롭 문자는 글자 그대로 남고, `--exclude "UI Tests/**"`는 패턴
하나로 CLI에 전달됩니다. 닫히지 않은 따옴표나 끝의 백슬래시가 있으면 CLI를 실행하기 전에
`exit-code` `64`로 스텝을 끝냅니다.

`action-v1.0.0`에는 이 검사들이 없습니다. 내려받은 바이너리를 검증 없이 실행하고, `sha256` 입력이
없으며, `args`를 셸의 단어 분할과 글롭 확장에 맡깁니다.

`action-v1.0.0` 액션은 예상 밖 종료 코드와 리포트 누락을 실패로 처리하고, 이전 실행이 남긴 리포트를
업로드하지 않습니다. 이 수정은 기존 `0.20.0` 액션 태그에 포함되지 않습니다.
[통합 워크플로](.github/workflows/action-sarif.yml)는 실제 코퍼스 발견을 업로드하며,
[검증 기록](docs/ACTION-CORPUS-CACHE.md)은 로컬 검사와 GitHub 수락 근거를 구분합니다.

액션 없이 같은 게이트를 돌리려면 두 줄이면 됩니다.

```yaml
- run: swift build
- run: cartograph check --strict --report-format github-actions
```

GitHub code scanning에는 SARIF를 냅니다.

```yaml
- run: cartograph dead --report-format sarif -o cartograph.sarif
- uses: github/codeql-action/upload-sarif@v4
  with:
    sarif_file: cartograph.sarif
```

stdio와 워크플로 검증 하네스는 원시 증거를 분석 대상 소스 트리 밖에 남깁니다.

```bash
Scripts/verify-mcp.py --cartograph .build/debug/cartograph
Scripts/benchmark-workflows.py --cartograph .build/debug/cartograph --project .
```

시간 초과, 잘못된 프로토콜 출력, 정합성 불일치가 있으면 실패하며, 비교가 유효하지 않은 속도
측정은 통과로 기록하지 않습니다.
검증 워크로드·측정값·적용 범위는 [워크플로 검증 기록](docs/WORKFLOW-VALIDATION.md)에 있습니다.

### GitLab CI/CD 컴포넌트

[GitLab Catalog의 Cartograph CI](https://gitlab.com/explore/catalog/ictechgy/cartograph-ci)는
macOS 러너에서 같은 분석기를 실행하고 Code Quality 진단과 원본 보고서를 함께 올립니다.

```yaml
include:
  - component: gitlab.com/ictechgy/cartograph-ci/cartograph@1.0.0
    inputs:
      runner-tags: [macos]
```

선택한 러너는 프로젝트에서 이미 사용할 수 있어야 하며, 컴포넌트가 러너를 설치하지는 않습니다.
기본 CLI는 archive 체크섬과 함께 `0.20.0`으로 고정합니다. 빌드 입력·보고 전용 모드·분석 한계와
GitLab 결과 표시는 [컴포넌트 안내](https://gitlab.com/ictechgy/cartograph-ci/-/blob/1.0.0/README.md)를 보세요.

## 구조

의존은 한 방향으로만 흐릅니다.

```
CartographCore  ←  Config · Syntax · Analysis · Export · IndexStore  ←  Kit  ←  CLI
```

| 모듈 | 책임 |
|---|---|
| `CartographCore` | 그래프 모델, 인덱스 추상화, 설정 타입. 외부 의존성 없음. |
| `CartographConfig` | `.cartograph.yml` 로딩(Yams). |
| `CartographSyntax` | SwiftSyntax로 접근 수준과 속성 읽기. |
| `CartographAnalysis` | 순환, 도달성, 보존, 지표, 레이어 규칙, 베이스라인. |
| `CartographExport` | 그래프 렌더러와 진단 리포터. |
| `CartographIndexStore` | IndexStoreDB를 건드리는 유일한 모듈. |
| `CartographKit` | 파이프라인 조립. 라이브러리로도 배포돼 임베드할 수 있음. |
| `cartograph` | 인자 파싱과 종료 코드. |

도메인과 알고리즘 계층은 IndexStoreDB가 존재한다는 사실조차 모릅니다. 그래서 픽스처 Xcode
프로젝트 하나 없이도 강제된 90% 커버리지 게이트를 지킬 수 있습니다 — 분석은 손으로 만든
스냅샷 위에서 돌아갑니다.
커버리지 게이트는 단위 테스트와 계측된 CLI 통합 하네스를 합산하며 단위 테스트만의 비율도
따로 표시합니다. 의존성 발견 재현율은 정답 코퍼스로 별도 측정하며 라인 커버리지에서
추론하지 않습니다.

`CartographKit`은 공개 라이브러리 제품이라, CLI를 호출하는 대신 파이프라인을 그대로 가져다
쓸 수 있습니다. 질의 API는 렌더링된 텍스트가 아니라 값을 돌려줍니다.

```swift
import CartographKit

let service = CartographService(configuration: configuration)
let context = try service.loadContext()          // 인덱스를 한 번만 읽는다

let (graph, cycles) = service.cycles(in: context)
let (_, unused) = service.unusedCode(in: context)
let (_, metrics, _) = service.metrics(in: context)
```

베이스라인·임계값·출력 형식은 CI 정책이라 별도의 명령 API(`detectCycles()`,
`detectUnusedCode()` 등)에 있습니다. 프로그램에서 호출하는 쪽이 표를 파싱할 일은 없습니다.

### 0.29 소스 마이그레이션

비동기 임베더는 `try await IndexStoreProvider(configuration: indexConfiguration).loadSnapshotAsync()`로
디스크·DB 작업을 Swift cooperative executor 밖에서 실행할 수 있습니다. 기존 동기 `loadSnapshot()`은
유지합니다. macOS 15 이상은 upstream 비동기 라이브러리 로더에 전용 task executor를 사용합니다.
macOS 14의 Swift task에서는 동기 API로 task를 막지 말고 비동기 진입로를 사용하세요.
raw reader의 async→sync 라이브러리·store 열기 bridge는 30초 대기 예산을 넘으면 부분 snapshot 없이
실패합니다. database-backed 모드의 선행 동기 DB 초기화와 전체 record scan은 이 예산 밖입니다.
공유 직렬 로더 queue에서 C 열기가 멈추면 후속 요청도 지연되거나 timeout될 수 있습니다. 요청별
격리나 queue 강제 초기화를 보장하지 않습니다. 취소는 협조적이며 비동기 진입로는 blocking read가 반환된 뒤 전달합니다.
C 작업의 강제 중단을 보장하지 않습니다. 최소 deployment target은 macOS 14 그대로이며 최신 runner의
통과가 macOS 14 runtime 검증을 뜻하지는 않습니다.

소스 버전은 `0.31.1`이며, 설치 태그로 고르기 전에 [GitHub Releases](https://github.com/ictechgy/cartograph/releases)의
게시된 asset을 확인하세요. 릴리스 archive에는 `Scripts/cartograph-git-impact.py`가 포함됩니다.
Python 3.10 이상, Git, Swift 도구체인과 같은 버전의 Cartograph 바이너리가 필요합니다.

기존 `impact`, `--since`, snapshot v1/v2 입력은 계속 지원합니다. `--since`의 현재 인덱스 선택 의미는
유지하므로 정확한 base/head·작업 트리 캡처에는 Git helper를 사용하세요. 새 `--files-from` 선택자는
빈 patch를 포함한 정확한 JSON 파일 목록을 보존합니다. `cartograph_impact`는 프로젝트 내부 snapshot을
받는 선택적 `before`를 추가합니다. MCP 응답을 가공할 때 비교 전체와 세션 메타데이터를 보존하세요.
각 revision의 그래프는 따로 순회합니다.

임베딩 클라이언트는 다시 빌드하세요. snapshot v2의 `inputFingerprint`와 impact v1의 `input`은 선택 필드입니다.
옛 캡처의 지문은 unknown이며 옛 decoder는 새 필드를 잃을 수 있습니다. 새 캡처는 실제 물리 루트를
기록해 컴파일러 경로를 일관되게 재배치합니다. 외부 `AnalysisContext`는 캡처 세대를 증명할 수 없어
지문을 생략합니다. 일반 API 호출은 기본 인자를 유지하지만 생성자·함수를 값으로 저장한 코드는 타입을
수정해야 할 수 있습니다. 정적 후보, 불완전 결과, unknown 신선도는 테스트 생략 허가가 아닙니다.

### 0.28 소스 마이그레이션

[0.28.0은 발행됐습니다](https://github.com/ictechgy/cartograph/releases/tag/0.28.0).
[릴리스 워크플로](https://github.com/ictechgy/cartograph/actions/runs/39179128842)는 발행 전에 압축을 푼
universal archive를 검증했으며, [tap 갱신](https://github.com/ictechgy/homebrew-tap/pull/63)도 macOS arm64에서
공개 archive 설치와 formula 테스트를 통과했습니다. 전체 범위와 측정 한계는 [변경 기록](CHANGELOG.md)을 보세요.

임베딩 클라이언트는 새 라이브러리로 다시 빌드하세요. 선택 필드
`IndexedSymbol.compilerUnitTest`는 컴파일러 관찰과 구문 기반 보존 표식을 구분합니다.
옛 스냅샷에는 이 근거가 없으며, `false`도 테스트가 아니라는 증명은 아닙니다.
일반 생성자 호출의 기본 인자는 유지하지만, 생성자를 함수 값으로 잡아 둔 코드는 타입 수정이
필요할 수 있습니다. 분석 스냅샷은 v2를 유지하며 옛 reader는 새 선택 근거를 잃을 수 있습니다.

`XCTestIdentityFacts`는 프레임워크 신원이며 테스트 타깃 소속의 증명이 아닙니다.
공개 SwiftPM 소속 모델과 순수 판정은 명시적으로 수집된 입력을 다루지만, receipt 획득·검증은
아직 테스트 지원 코드에만 있으며 일반 생산자 명령이나 입력 옵션은 없습니다.
그래프 전용 `XCTestIdentifier.identifier` 오버로드는 이제 보수적으로 `nil`을 반환합니다.
새 오버로드에는 같은 스냅샷의 신원 근거를 넘기고 문서의 모듈-타깃 이름 일치 가정을 유지하세요.
어느 형태도 안전한 테스트 생략이나 임의의 UI/E2E 실행을 증명하지 않습니다.

## 프로젝트 언어

문서와 사용자에게 보이는 출력은 영어, 소스 주석은 메인테이너의 작업 언어인 한국어,
식별자는 항상 영어입니다. PR은 어느 언어로 써도 됩니다.

## 기여

[CONTRIBUTING.md](https://github.com/ictechgy/cartograph/blob/main/CONTRIBUTING.md)를 보세요. 이 저장소에서 작업하는 에이전트는
[AGENTS.md](AGENTS.md)를 먼저 읽어야 합니다.

## Workspace와 로컬 패키지의 인덱스 범위

명시적 macOS Swift workspace는 [v3 캡처](docs/XCODE-AFFECTED-SCOPE.md#explicit-multi-project-workspace-receipt-v3)로
최대 32개 프로젝트와 16개 유한 로컬 패키지, 프로젝트 간 target/product 신원과 실제
compiler/record/link 증거를 대조합니다. workspace 루트 안의 공유 패키지와 프로젝트당 여러 패키지
의존성도 증거를 연결합니다. `Scripts/cartograph-xcode-scope.py --workspace Example.xcworkspace`로
캡처하고 같은 `--target-scope`와 index 경로를 사용하세요. 원래 제외 경로 경고와 불명확한 범위의
선택 거부를 유지하며, 재현하지 않은 사내 workspace나 iOS/UI 테스트 전체 지원을 주장하지 않습니다.

workspace scheme과 관련 로컬 패키지 target을 모두 빌드한 뒤 그 빌드의 인덱스를
`--index-store`로 지정하세요. 자동 선택은 target 범위가 아닌 store/unit 디렉터리의 최근
시각을 사용하며 후보가 여러 개면 선택 경로·후보 수·규칙을 결과에 남깁니다.
`unindexed-sources`, 삭제·오래된 경로와 알고 있는 로컬 target을 확인한 뒤 호출자 부재를
해석하세요. SDK·binary 의존성에 로컬 source unit이 없는 것은 정상일 수 있습니다.
PBXSourcesBuildPhase와 SwiftPM target 소속 전체를 재구성하지 못하므로 불명확한 범위에서는
좁힌 `xcodebuild` 선택을 계속 거부합니다. selector를 검증할 수 없다면 전체 suite를 실행하세요.

표준 로컬 SwiftPM `.../index/store`는 같은 configuration의 인접 `description.json`만 최대 8 MiB까지
읽으며 `Package.swift`를 실행하지 않습니다. 명령이 선택한 인덱스와 실재 로컬 Swift 소스를 명시한
경우에만 `build-module-coverage`가 기대 소스의 unit 시각을 관측하지 못한 모듈 이름을 표시합니다.
제외 소스·상충한 명령 소속·오래된 metadata·지원하지 않는 입력은 구분합니다. 이는 build metadata와의
관측 비교이며 현재 target 소속·정의 범위·빌드 신선도의 증명이 아닙니다. 로컬 소스가 없는 SDK·binary는
missing으로 분류하지 않으며 Xcode store와 compiler `out` override에는 이 매핑이 없습니다.
설명 파일도 세션 무효화 입력에 포함하지만 경고가 없다는 사실은 coverage 통과가 아닙니다.

Git ignored인 미추적 소스와 중첩 저장소는 탐색에서 제외하며 추적 파일은 ignore보다
우선합니다. 제외 경고가 없어졌다고 빌드 범위가 완전해진 것은 아닙니다. Git이 저장소 목록을 내지
못하면(5초 제한, 16 MiB 출력 예산, Git 오류) 루트 아래 소스를 전부 걷고
`source-discovery-git-unavailable`이 이유를 알립니다. 그때는 무시 파일도 섞여 Git이 성공한 실행과
답이 달라질 수 있기 때문입니다. 컴파일러가 색인한 무시 소스(gitignore 한 생성 코드)가 쓰는 선언은
`ignoredSourceReference`로 보존합니다. 무시 파일 자체는 여전히 발견·순환·레이어 간선을 더하지 않습니다.
`include`/`exclude`가 거른 무시 파일은 따라가지 않습니다. 기본 제외 `**/*.generated.swift`·`**/Generated/**`는
R.swift의 `R.generated.swift`와 흔한 Sourcery·SwiftGen 출력에 맞으므로 그 파일만 쓰는 선언은 여전히 보고되고,
`source-discovery-exclusions`가 그런 파일 수와 걸린 패턴을 알립니다. 따라가려면 해당 패턴을 뺀 `exclude`를
설정하세요. 그 패턴에 맞는 추적 파일도 그때부터 분석됩니다. 탐색은 `.build`·`DerivedData` 같은 빌드 디렉터리를
걷지 않으므로 SwiftPM·Xcode 빌드 도구 플러그인(R.swift·SwiftGen·Sourcery 플러그인 포함)이 그 안에 쓴 출력은
따라가지도 세지도 않습니다. 플러그인 출력만 쓰는 선언은 보고됩니다.
생성된 DI 파일은
호출 관계를 연결하므로 역할을 검토한 뒤 `retention.retained_files: ["Sources/Generated/**"]`로
선언을 보존하고 간선을 유지할 수 있습니다. 생성물처럼 보이는 이름이나 사람이 관리하는
디자인 token 파일을 자동 숨기지 않습니다.

파일·모듈 그래프는 고유한 근거가 있는 reference 발생 위치에 출처를 귀속하며 다른 모듈에서
선언한 extension도 포함합니다. 심볼·타입 그래프는 의미상 소유자를 유지합니다. 발생 위치의
모듈 근거가 없거나 충돌하면 출처 한계를 남깁니다.

`query.usedBy`는 구현 관계도 포함하는 역방향 의존 이웃입니다. 각 이웃의 `edges`를 확인하세요.
`overrides`·`conformance`·`extends`는 구현이나 타입 관계이며 runtime 호출을 증명하지 않습니다.
`call`·`reference`와 선택적인 발생 위치 근거를 함께 구분해 읽으세요. 생성된 Provider 구현을
자동으로 호출자라고 해석하지 않습니다.

## 라이선스

MIT. [LICENSE](LICENSE)를 보세요.

Cartograph는 독립 프로젝트이며 Periphery나 Apple과 관련이 없습니다.

## RN 이벤트 방출

이 릴리스의 Objective-C 보존·RN 이벤트 교환에는 isthmus 0.8.0 이상을 사용합니다.

`cartograph bridges --rn-events`는 React를 import한 직접 `RCTEventEmitter` 하위 타입의
`sendEvent(withName:body:)`를 별도 v2 `react-native-event` 문서로 냅니다. isthmus 0.8.0 이상의
`extract-js --events`와 조인합니다. 동적 이름은 그대로 남기며 ObjC 이벤트·Expo
모듈별 이벤트·래퍼·간접 상속은 해석하지 않습니다. Swift/ObjC 기본 브리지 출력과 별도 실행합니다.

### 선택적 후속 검토 출력

0.30.0 소스는 캡처에 묶인 SwiftPM target 소속 검토,
`dead --file-summary` / `--generated-suggestions`, JSON `--limitations summary`
(기본 `full`), MCP `cartograph_prepare` 준비 상태를 추가합니다. 원래 finding과
안전 신호를 유지합니다. Target 소속은 Xcode scheme을 증명하지 않으며 범위를
모르면 좁은 선택자를 거부하므로 호출자가 전체 suite를 실행해야 합니다.
[범위·예산·이행 예제](docs/FOLLOWUP-REVIEW.md)를 참고하세요.

### Xcode 영향 테스트 범위 캡처

선택적 [Xcode 캡처](docs/XCODE-AFFECTED-SCOPE.md)는 로컬 Swift 프로젝트 또는 명시 workspace의 scheme/test-plan, 실제 읽은 source record와 빌드된 테스트 bundle 바이트를 대조합니다. 선택 이름은 검증된 `.xctestrun` BlueprintName과 프로젝트 target 신원을 사용하고, JSON/MCP에는 bundle 제품명을 별도로 보존합니다. 확인된 범위 밖 target의 소스 경고는 근거와 함께 분리하여 검토용 선택자를 만들 수 있습니다. SwiftPM receipt는 기존처럼 진단 전용입니다. 범위 불명, 오래된 입력, 잘린 증거는 계속 거부하며 정적 후보는 테스트 생략 허가가 아닙니다.


iOS Simulator target-scope v4는 범위가 제한된 개발 프로필입니다. 공개 합성 앱 호스트와
로컬 패키지는 Xcode 27/iOS 27에서 전체 2개·선택 1개 테스트를 통과했습니다.
일반·사내 workspace와 다른 플랫폼 검증, 안전한 테스트 생략을 뜻하지는 않습니다.
[지원 범위와 남은 검증 공백](docs/XCODE-AFFECTED-SCOPE.md#ios-simulator-v4-development-draft)을 확인하세요.
