# Cartograph

<img src="icon.png" alt="cartograph의 칼새 마스코트" width="112" height="112" align="right">

**Swift 코드를 고치기 전에, 그 변경이 어디까지 닿는지 코딩 에이전트도 바로 읽을 수 있는 짧은 출력으로 보여 줍니다.**

[English](README.md)

Cartograph는 `swift build`와 Xcode가 이미 만들어 두는 인덱스 스토어를 읽어 Swift·iOS 코드베이스의 의존성 그래프 하나를 만듭니다. 변경 영향, 돌려야 할 테스트, 미사용 코드, 순환 의존성, 레이어 규칙을 모두 이 그래프에 묻습니다. MIT 라이선스이며 상용 프로젝트에서도 무료입니다.

## 30초 빠른 시작

```bash
brew install ictechgy/tap/cartograph     # macOS 14 이상, Xcode 또는 Command Line Tools 필요

swift build                              # 인덱스는 컴파일러가 씁니다. Cartograph가 대신 빌드하지는 않습니다
cartograph impact CycleDetector --format agent --limit 3
```

이 저장소에서 실제로 돌린 결과입니다. 여러분의 프로젝트에서는 타입 이름만 바꾸면 됩니다. 영향을 받는 선언마다 한 줄씩 나옵니다.

```text
[IMPACT] CycleDetector (Sources/CartographAnalysis/CycleDetector.swift:45) | reached:35 | depth:8
  d1 Sources/CartographKit/CartographService.swift:204 CartographService.cycles [direct] | public func cycles(
  d1 Sources/CartographAnalysis/ValueFlow/ValueFlowEvaluation.swift:120 ValueFlowSolver.cyclicBlocks [direct] | func cyclicBlocks(_ blocks: [ValueFlowBlock]) -> Set<Int> {
  d2 Sources/CartographKit/CartographService.swift:401 CartographService.detectCycles [direct] | public func detectCycles(level: GraphLevel? = nil) throws -> CommandOutc
  ... +32 more (re-run with --format json for full list)
unknown: 34 repo-wide limitation(s) (see --format json)
```

마지막 줄은 분석이 보지 못한 부분의 수입니다. Xcode 프로젝트라면 [프로젝트 인덱스 만들기](#프로젝트-인덱스-만들기)를 보세요. Claude Code를 쓴다면 [`cartograph skill`](#skill--코딩-에이전트에게-사용법-알려-주기)로 사용 지침을 설치할 수 있습니다.

## 언제 `grep`이나 LSP를 쓰고, 언제 `cartograph`를 쓰나요?

| 작업 | 추천 도구 | 이유 |
|---|---|---|
| 텍스트·주석·문자열이나 이름이 하나뿐인 심볼 찾기 | **`grep`** | 빌드 없이 수 밀리초면 끝납니다. 위의 `impact` 질의에는 약 4초가 걸렸습니다 |
| 편집 중 정의로 이동, 직접 참조 보기, 이름 바꾸기 | **LSP** | 이미 에디터에 있습니다. [첫 비교 실험](docs/evaluation/2026-09-15-comparison.md)에서 직접 소비자를 찾는 일은 Cartograph가 더 낫지 않았습니다 |
| 호출·오버라이드·프로토콜을 거쳐 변경이 닿는 모든 곳 | **`cartograph impact`** | 그래프를 끝까지 따라가고 근거가 얼마나 확실한지 표시합니다 |
| 이 변경에 돌려야 할 테스트 | **`cartograph affected`** | 변경에서 출발해 XCTest·swift-testing 선언까지 따라갑니다 |
| CI에서 미사용 코드·순환·레이어 규칙 검사 | **`cartograph check`** | 그래프 전체와, 런타임만 부르는 코드에 대한 규칙이 필요합니다 |
| 반대편의 서버 라우트, Flutter·React Native 호출, SQL 테이블 | **[`isthmus`](https://github.com/ictechgy/isthmus)** | 둘을 잇는 것이 문자열이라 Swift 인덱스로는 따라갈 수 없습니다 |

Cartograph는 컴파일된 코드만, 그것도 마지막 빌드 시점까지만 봅니다. 그래프에서 확인한 사실만 알리고 "지워도 된다"고 말하지 않습니다. [SourceKit-LSP·`grep`과 비교한 실측](docs/evaluation/2026-09-16-harder-comparison.md)과 [알려진 한계](#알려진-한계)도 함께 보세요.

## `isthmus`의 Swift / iOS 엔진

[isthmus](https://github.com/ictechgy/isthmus)는 언어 엔진 여덟 개를 묶는 정문이고, Cartograph는 그중 **Swift / iOS 엔진**입니다. Swift 안에서 끝나는 질문에는 Cartograph만 쓰면 됩니다. 변경이 서버, 웹·Android 클라이언트, Dart, JavaScript, 데이터베이스로 이어진다면 isthmus에서 시작하세요.

```bash
cartograph routes > swift-routes.json              # Swift 코드가 보내는 HTTP 요청
npx isthmus-cli try ./server swift-routes.json     # 그중 서버가 더는 받지 않는 요청
```

npm 패키지 이름은 `isthmus-cli`입니다. `npx isthmus`는 관계없는 패키지를 실행합니다. 경계의 Swift 쪽 정보는 [`routes`](#routes--앱이-보내는-http-요청-내보내기), [`bridges`](#bridges--네이티브-브리지-정보-내보내기), [`schema`](#schema--데이터베이스-테이블-참조-내보내기)가 내보냅니다.

## 설치

macOS 14 이상과 Swift 툴체인(Xcode 또는 Command Line Tools)이 필요합니다. Cartograph가 실행할 때 툴체인의 `libIndexStore`를 불러오기 때문입니다. Swift 5 언어 모드 프로젝트도 Swift 6 툴체인으로 빌드하면 그대로 분석할 수 있습니다.

| 방법 | 명령 |
|---|---|
| Homebrew, 미리 빌드한 유니버설 바이너리 | `brew install ictechgy/tap/cartograph` |
| Mint, 소스에서 빌드 | `mint install ictechgy/cartograph@0.32.0` |
| 릴리스 압축 파일 | [**0.32.0** 내려받기](https://github.com/ictechgy/cartograph/releases/tag/0.32.0) |
| SwiftPM 플러그인, 설치 없음 | `.package(url: "https://github.com/ictechgy/cartograph", revision: "0.32.0")` |

예시는 언제 실행해도 같은 결과가 나오도록 **0.32.0**으로 고정했습니다. 다른 버전으로 바꾸기 전에 [GitHub Releases](https://github.com/ictechgy/cartograph/releases)에 올라와 있는지 확인하세요. Homebrew tap은 따로 갱신되어 늦을 수 있으니 설치한 뒤 `cartograph --version`을 확인하세요.

<details>
<summary>SwiftPM 커맨드 플러그인으로 쓰기 (팀과 CI가 같은 버전 사용)</summary>

```swift
// Package.swift
.package(url: "https://github.com/ictechgy/cartograph", revision: "0.32.0"),
```

```bash
swift package cartograph dead --strict
swift package cartograph graph --format mermaid > graph.mmd
```

`from:`이 아니라 `revision:`을 써야 합니다. `indexstore-db`가 버전 태그를 내지 않아 Cartograph는
이 패키지를 커밋으로 고정하는데, SwiftPM은 안정 버전으로 요구한 패키지가 불안정 버전에 의존하면
거부합니다.

```
error: … package 'cartograph' is required using a stable-version but 'cartograph'
depends on an unstable-version package 'indexstore-db'.
```

- **파일 쓰기.** 플러그인은 쓰기 권한을 선언하지 않아 권한을 묻지 않습니다. 출력을 남기려면 표준
  출력을 파일로 보내세요. 파일을 직접 쓰는 명령(`--output`/`-o`, `baseline`, `fix --apply`, `skill`,
  `init`)은 `swift package --allow-writing-to-package-directory cartograph baseline`처럼 허용해야
  합니다.
- **종료 코드.** SwiftPM은 플러그인 실패를 모두 1로 알립니다. [CI](#ci)를 보세요.
- **의존성 해석.** `indexstore-db`가 브랜치로 요구하는 `swift-lmdb`는 그 브랜치의 최신 커밋으로
  해석됩니다. 고정하려면 `Package.resolved`를 커밋하세요. 다른 의존성이 `indexstore-db`를 다른
  revision으로 요구하면 "indexstore-db is required using two different revision-based requirements"
  오류로 실패합니다.

</details>

<details>
<summary>소스에서 빌드</summary>

```bash
git clone https://github.com/ictechgy/cartograph
cd cartograph
swift build -c release
cp "$(swift build -c release --show-bin-path)/cartograph" /usr/local/bin/
```

개발에는 Swift 6.4를 쓰고, CI는 러너에 있는 가장 새로운 Xcode를 고릅니다. 소스 체크아웃의
`--version`은 소스 버전일 뿐이며, 그 버전이 릴리스됐다는 뜻은 아닙니다.

</details>

<details>
<summary>Apple Silicon과 Rosetta</summary>

Cartograph와 `libIndexStore`의 아키텍처가 같아야 합니다. arm64 전용 툴체인에서는 Cartograph도
네이티브로 실행하세요. Rosetta로 Intel 슬라이스를 돌리면 라이브러리를 불러오지 못합니다.

</details>

## 프로젝트 인덱스 만들기

Cartograph는 빌드를 대신 돌리지 않고 컴파일러가 써 둔 인덱스를 읽습니다. 먼저 빌드하세요.

**Swift Package Manager**

```bash
swift build          # 빌드하면서 인덱스 스토어도 함께 만들어집니다
cartograph graph     # 자동으로 찾습니다
```

**Xcode 프로젝트·워크스페이스**

```bash
xcodebuild build -scheme MyApp \
  COMPILER_INDEX_STORE_ENABLE=YES \
  -derivedDataPath DerivedData
cartograph graph --index-store DerivedData/Index.noindex/DataStore
```

그다음 `cartograph init`을 실행하면 주석이 달린 `.cartograph.yml`이 생깁니다.

결과가 이상하면 이 두 가지부터 확인하세요.

- **인덱스는 무언가 컴파일될 때만 쓰입니다.** 이미 최신인 패키지를 빌드하면 새 데이터가 생기지
  않습니다. CI의 새 체크아웃은 항상 컴파일되므로 괜찮습니다.
- **오래된 기록이 남습니다.** 이름을 바꾸거나 지운 파일이 그래프에 남아 보일 수 있습니다. 새 경로에
  빌드해 보세요: `swift build --scratch-path .build-fresh`.

<details>
<summary>인덱스 스토어를 찾는 방법</summary>

`--index-store`를 생략하면 흔한 위치를 모두 찾습니다. `.build/index/store`,
`.build/debug/index/store`, `.build/out`, `~/Library/Developer/Xcode/DerivedData`.

DerivedData 아래의 `<이름>-<해시>` 디렉터리 이름은 그것을 담은 폴더가 아니라 Xcode에서 **연 문서**를
따릅니다. 그래서 Cartograph는 프로젝트 루트 바로 아래의 `.xcodeproj`·`.xcworkspace` 이름과 폴더
이름을 모두 시도합니다. 폴더는 `ios`인데 프로젝트는 `Runner.xcodeproj`인 Flutter·React Native
앱에서도 `cartograph dead`가 동작하는 이유입니다. 루트만 훑으므로 `Pods/Pods.xcodeproj`는 후보가
되지 않습니다.

이름이 맞은 디렉터리 중 `info.plist`의 `WorkspacePath`가 이 프로젝트를 가리키는 것을 먼저 고르고,
다른 워크스페이스를 가리키는 것은 쓰지 않습니다. 남은 후보 중에서는 가장 최근에 쓰인 것을 고릅니다.
다만 이름이 맞은 디렉터리가 둘 이상 남았는데 어느 것도 `WorkspacePath`로 확인되지 않으면, 추측하지
않고 목록을 보여 줍니다.

> `-Xswiftc -index-store-path`는 SwiftPM의 네이티브 빌드 시스템에서만 동작합니다. Swift 6.4부터
> 기본이 된 Xcode 기반 빌드 시스템은 이 플래그를 **무시**하고 `<스크래치 경로>/out`에 인덱스를 남깁니다.
> 자동 탐색에 맡기거나 `--index-store .build/out`을 쓰세요.

</details>

## 명령

| 질문 | 명령 |
|---|---|
| 이 변경이 어디까지 닿나? | [`impact`](#impact--수정-전에-영향-범위-검토) |
| 어떤 테스트가 이 변경에 닿나? | [`affected`](#affected--변경에-닿는-테스트-찾기) |
| 이 선언을 누가 쓰고, 이 선언은 무엇을 쓰나? | [`query`](#query--선언-하나에-대해-묻기) |
| 무엇이 쓰이지 않나? 왜 남겨 두나? | [`dead`](#dead--미사용-선언-찾기), [`fix`](#fix--기계적-편집-계획과-적용) |
| 아키텍처가 지켜지고 있나? | [`check`](#check--ci-점검을-한-번에), [`cycles`](#cycles--순환-의존성-찾기), [`rules`](#rules--ci에서-아키텍처-강제), [`metrics`](#metrics--아키텍처-지표) |
| 오래된 코드베이스에 어떻게 도입하나? | [`baseline`](#baseline--기존-코드베이스에-도입하기), [`--since`](#--since--pr이-건드린-곳만-보기) |
| 그래프가 어떻게 생겼나? | [`graph`](#graph--의존성-그래프-내보내기) |
| 런타임에는 무슨 일이 일어나나? | [`runtime`](#runtime--런타임-연결-발견과-실행-근거-수집), [`dataflow`](#dataflow--함수-경계를-넘는-값-흐름-추적) |
| 무엇이 다른 언어로 넘어가나? | [`routes`](#routes--앱이-보내는-http-요청-내보내기), [`bridges`](#bridges--네이티브-브리지-정보-내보내기), [`schema`](#schema--데이터베이스-테이블-참조-내보내기) |
| 에이전트는 어떻게 쓰나? | [`skill`](#skill--코딩-에이전트에게-사용법-알려-주기), [`serve`](#serve--mcp로-에이전트-도구-제공) |
| 변경 전 코드와 어떻게 비교하나? | [`snapshot`](#snapshot--분석-입력-저장) |

명령이 지원하지 않는 플래그는 무시하지 않고 종료 코드 64로 거부합니다.

### `impact` — 수정 전에 영향 범위 검토

```bash
cartograph impact UserService
cartograph impact UserService --format agent
cartograph impact --file Sources/Features/Home.swift --file Sources/Router.swift
cartograph impact --since origin/main --format json
cartograph impact UserService --before .cartograph/before.json --format json
```

선언, `--file` 경로, `--since <revision>` 중 하나로 시작점을 고르면, 프로젝트 전체에서 그것을 직접 또는
거쳐서 쓰는 곳을 따라갑니다.

| `--format` | 쓰임새 |
|---|---|
| `text` (기본값) | 터미널에서 읽기 |
| `agent` | 선언마다 한 줄, 코딩 에이전트용 |
| `json` | 테스트·진입점·런타임 검토 대상까지 담은 `change-impact` v1 보고서 |
| `language-traversal` | `isthmus trace`에 넘기기 |

결과는 영향을 받을 수 있는 곳의 목록입니다. 삭제해도 된다거나 런타임 경로를 모두 확인했다는 뜻은 아닙니다.

#### 코딩 에이전트용 압축 출력 (`--format agent`)

```bash
cartograph impact 's:3App6ClientC5fetchyyF' --format agent                            # [IMPACT]: 이 선언을 쓰는 쪽
cartograph impact 's:3App6ClientC5fetchyyF' --format agent --direction dependencies   # [REACH]: 이 선언이 부르는 쪽
```

```text
[IMPACT] Client.fetch (Sources/Client.swift:3) | reached:27 | depth:4
  d1 Sources/Screen.swift:4 Screen.body [direct] | var body: some View {
  ... +26 more (re-run with --format json for full list)
unknown: 2 repo-wide limitation(s) (see --format json)
```

줄마다 깊이, 위치, 이름, 근거 등급, 소스 줄의 앞 72자가 나옵니다. 이 저장소에서
`impact CycleDetector`의 크기는 `agent`가 3 KB(선언 20개 표시), `json`이 62 KB입니다.

- `--limit`은 보여 줄 줄 수입니다(기본 20, 최대 10000). `reached:`는 항상 전체 개수를 셉니다.
- `unknown:`은 분석하지 못한 부분의 수입니다. "없다"는 결과를 믿기 전에 `--format json`으로 확인하세요.
- 찾지 못한 시작점은 `not-found:`에 적고 종료 코드 64로 끝냅니다.

<details>
<summary>agent 형식 자세히 보기</summary>

깊이 제한에 걸리면 첫 줄에 `truncated:depth`가 붙습니다. `--direction dependencies`나 `--roots-from`을
쓰면 안내 문구가 `json` 대신 `language-traversal`을 가리킵니다. `json`은 그 옵션을 받지 않기 때문입니다.
`json`은 타입을 멤버까지 넓혀서 세고 `--limit` 기본값도 200으로 따로 있어, 개수가 `agent`와 다를 수
있습니다. 이 텍스트는 읽기용이며 교환 형식이 아닙니다.

</details>

<details>
<summary>시작점 고르기, JSON 보고서, 종료 코드</summary>

선언 하나 이상, `--file` 경로 하나 이상, `--since <revision>` 중 하나만 쓸 수 있습니다. 파일 경로는 현재
작업 디렉터리 기준입니다. Git 방식은 커밋한 변경과 커밋하지 않은 추적 파일의 변경, 새 파일을 모두
포함합니다. 삭제한 경로와 이름을 바꾸기 전후의 경로도 시작점으로 남기므로, 변경 후 코드만 담은 인덱스가
삭제를 `noChanges`로 만들지 않습니다.
시작점이 될 수 있는 파일은 Swift/Objective-C 소스, Interface Builder 문서, Core Data 모델의 contents와
`.xccurrentversion`입니다. 다른 변경 파일은 `limitations`에 남깁니다.

그래프는 프로젝트 전체에서 소비자를 계속 따라갑니다. `selected`는 직접 선택자와 맞은
선언이고, `changeScope`는 선택한 타입을 의미 있는 멤버와 익스텐션 멤버까지 확장한 범위입니다.
둘 다 실제로 편집했다는 뜻은 아닙니다. `affected`는 그 범위 밖의 직접·전이 소비자입니다.
항목의 `via`는 선택 범위로 향하는 바로 앞 정점이며, 처음 고른 시작점과 다를 수 있습니다.
`depth`는 의미상 영향 단계라서 오버라이드나 프로토콜 디스패치 사슬을 한 단계로 셀 수 있습니다. 각
항목은 관련된 모든 간선을 싣습니다. 선택 필드 `dispatchContract`는 그 관계를 잇는 데 쓴 계약을
표시할 뿐입니다. 직접 호출이라는 뜻도, 그 호출이 런타임에 일어났다는 증거도 아닙니다.

JSON은 `change-impact` v1 문서입니다. `status`, `selected`, `changeScope`, `affected`, `tests`,
`entryPoints`, `runtimeReview`, `summary`, `selectionIssues`, `limitations`, `truncated`를 함께
읽으세요. `runtimeReview`는 Objective-C, Interface Builder, 동적 디스패치, 외부 브리지, 프로퍼티 래퍼,
Codable, preview처럼 런타임이 관리하는 경로를 직접 확인할 대상으로 남깁니다. `--limit`은 심볼, 파일,
모듈, 선택 이슈를 포함한 각 섹션에 적용되고, 생략한 항목의 전체 개수는 summary에 남습니다.
`truncated.sections`는 잘린 섹션을 가리키며, 깊이 제한은 따로 표시합니다.

찾지 못한 심볼이나 선택한 소스 파일이 있으면 문서는 `status: "incomplete"`가 되고 부분
결과를 출력한 뒤 종료 코드 64를 냅니다. 관련 타깃을 다시 빌드하고, 지우거나 이름을 바꾼
선언은 변경 전 인덱스에서 확인하세요. 변경 경로가 하나도 없는 기준점은 선택 배열이 비어 있는
`status: "noChanges"`를 냅니다. `impact`는 사실 보고서이므로 `--strict`, `--report-format`,
`--level`을 거부합니다. `--format`은 `text`(기본), `json`, `agent`, `language-traversal` 중 하나이고, `--depth`는 1부터 128,
`--limit`은 1부터 10000입니다. `--runtime-contracts <path>`는 계약 문서를 검증한 뒤 이 영향
실행의 선언된 런타임 의존성으로만 씁니다. `dead`·`query`의 그래프나 보존 정책은 바꾸지
않습니다.

중첩된 런타임 검토 근거와 계약 ID 목록도 출력 한도를 지킵니다. 생략하면
`externalEvidenceCount`/`externalEvidenceOmitted` 또는
`runtimeContractsCount`/`runtimeContractsOmitted`로 전체/생략 개수를 표시합니다. 호출자
생략은 생산자의 기존 `callersOmitted`에 더하며, `truncated.sections`에 `runtimeEvidence`나
`runtimeContracts`를 표시합니다.

</details>

<details>
<summary>수신자 근거로 디스패치 범위 좁히기</summary>

`impact`와 `affected`는 컴파일러가 기록한 호출 위치와 최신 `self` 구문으로 수신자가 서로 다른
final Swift 타입임을 증명할 수 있으면, 함께 쓰는 base 디스패치 경로를 더 좁힙니다. 선택 필드
`receiverPrecision`에 모드, 제외한 전이, 제한된 근거, 생략 수와 작업 예산을 남깁니다.
final이 아닌 타입, base·프로토콜, 별칭, 다른 객체, 호출 가능한 값, 런타임 경로는 좁히지 않습니다.
수신자 상태가 충돌하거나 예산을 넘거나 마지막 소스 검증에 실패하면, 이유를 남기고 전체 후보로
되돌립니다. 이 근거는 소스에 묶여 있어 스냅샷에 저장하지 않으므로 과거 그래프는 좁히지 않습니다.
[수신자 근거의 한계](Fixtures/FalsePositiveCorpus/DispatchReceivers/README.md)를 함께 보세요.
현재 소스의 지문이 과거에 컴파일한 입력을 증명하지는 않으며, 후보 목록은 테스트를 건너뛰어도 된다는 근거가 아닙니다.

</details>

<details>
<summary>변경 전 코드와 비교하기 (<code>--before</code>와 Git 도우미)</summary>

`--before <analysis-snapshot>`을 주면 현재와 과거 그래프를 각각 분석해 `current`와 `before`
아래에 담습니다. 삭제된 선언은 과거 스냅샷에서, 새 선언은 현재 스냅샷에서 찾습니다.
지정한 입력이 양쪽에 모두 없거나 어느 한쪽에서 모호하면 비교는 미해결로 남습니다.
직접 지정한 입력이 미해결이면 종료 코드 64, Git으로 고른 입력이나 런타임 근거가 미해결이면
불완전한 분석으로 보고 종료 코드 2로 끝납니다. 두 그래프의 간선을 합쳐 경로를 만들지 않습니다.

영향 탐색은 변경 범위 밖의 소비자만 찾습니다. 그래서 바뀐 두 파일 사이에서 사라진 간선은
`affected`에 나오지 않습니다. `scopeDiff`가 양쪽 변경 범위를 합친 부분 그래프를 대조해 이 공백을
메웁니다.
`addedSymbols`/`removedSymbols`는 한쪽 스냅샷의 범위에만 있는 선언이고,
`addedEdges`/`removedEdges`는 한쪽 그래프에만 있는 간선(출발, 도착, 종류)입니다.
상대 그래프의 필터가 담을 수 없던 간선 종류는 보고하지 않으며, 필터가 다르면 `limitations`에
그 사실을 적습니다. 각 목록은 `--limit`으로 잘리고 `*Count` 필드와 `scopeDiff.truncated`가
잘리지 않은 실제 개수를 보존합니다.

SwiftPM 패키지가 Git 저장소 루트에 있으면, 변경 전후를 각각 새로 빌드해 비교할 수 있습니다.

```bash
python3 /path/to/cartograph/Scripts/cartograph-git-impact.py --project . --base origin/main --head HEAD
python3 /path/to/cartograph/Scripts/cartograph-git-impact.py --project . --base HEAD --working-tree
```

이 도우미는 릴리스 압축 파일과 소스 체크아웃에 들어 있습니다.
`--base`는 지정한 커밋과 그대로 비교하며, merge-base를 고르는 `--since`와 다릅니다. 지금 체크아웃은
그대로 두고, 새 외부 디렉터리에 worktree, 스냅샷, 로그, `impact.json`을 남깁니다.
`--cartograph`로 실행 파일, `--output`으로 새 출력 디렉터리를 지정할 수 있습니다. 작업 트리 모드는
staged·unstaged·untracked 파일을 포함합니다. ignored 파일, symlink, submodule, Xcode 프로젝트나
저장소 하위 패키지는 직접 캡처해야 합니다. 의존성 lockfile을 먼저 확정해야 하며,
빌드 도중 소스 트리가 바뀌면 캡처를 거부합니다. 빌드는 패키지 도구를 실행하므로 신뢰하는 코드에만 쓰세요.

Homebrew로 설치했다면 도우미는 `$(brew --prefix cartograph)/libexec/cartograph-git-impact.py`에 있습니다.
Python 3.10 이상으로 실행하세요.

`changeInput`은 양쪽 커밋·내용 SHA-256·빌드 중 소스 안정성·준비/분석 비용·모델 밖 변경을
기록합니다. 전체 시간에는 파일 준비·빌드·분석이 포함되며, 변경 선택은 비추적 복원 파일까지
포함한 양 끝점의 바이트와 실행 비트를 비교합니다. 내용 지문은 추적 파일과 무시되지 않은
비추적 일반 파일만 다룹니다. 무시된 입력·외부 의존성·툴체인·환경은 이 지문에 들어가지 않습니다.
파일을 시작점으로 쓰면 그 파일의 선언을 모두 고르므로 정밀도 한계를 남깁니다. 설정 변경이나 빈 결과를
안전하다고 판정하지 않으며, 연결된 테스트는 실패를 예측하거나 나머지를 건너뛰어도 된다는 뜻이 아닙니다. 일반 `--since`는
`--before`를 주지 않으면 현재 그래프만 탐색합니다. JSON의 선택 필드 `input`은 현재/과거 구분,
`unknown`/`stale` 신선도, 선택 정밀도, 깊이·출력 한도를 보존합니다. 옛 스냅샷도 계속 읽습니다.
MCP `cartograph_impact`에도 `before: ".cartograph/before.json"`을 줄 수 있습니다. 스냅샷은
설정한 프로젝트 안의 JSON이어야 하며 현재 세션 지문과 과거 캡처 출처가 구분됩니다.

정확한 파일 목록은 `impact --files-from <JSON 배열 파일>`로 넘길 수 있습니다. 빈 배열은 빈 변경을 뜻합니다.
경로는 최대 10000개, 파일은 1 MiB까지이며 선언 인자, `--file`, `--since`와 함께 쓸 수 없습니다. Git 도우미는
분석이 불완전해도 보고서 경로를 출력한 뒤 종료 코드 2로 끝나고, `changeInput.analysisExitCode`에 분석기의
실제 종료 코드를 남깁니다.

</details>

<details>
<summary>enum case 추가 검토</summary>

`impact --before`는 case가 늘어난 enum에 대해 `enumChangeReview`도 냅니다. 새 case가 걸릴 `default`·
`@unknown default` switch와 리터럴 배열의 `contains`를 찾아 검토할 곳으로 알려 줍니다. 버그라고 단정하는
것은 아닙니다. 기준 스냅샷은 0.27.0 이상으로 만드세요. 그 전 스냅샷에는 enum 목록이 없습니다.
[지원 범위와 이행 방법](docs/ENUM-CHANGE-REVIEW.md)을 보세요.

</details>

#### isthmus용 다중 root 순회 (`--format language-traversal`)

```bash
cartograph impact 's:3App6ClientC6logoutyyF' 's:3App6ClientC5fetchyyF' --format language-traversal
cartograph impact 's:3App6ClientC5fetchyyF' --format language-traversal --direction dependencies
cartograph impact --format language-traversal --roots-from routes.json   # 파일(또는 - 로 표준 입력)에서 root 읽기
```

`isthmus trace`가 읽는 [`language-traversal` v1](https://github.com/ictechgy/isthmus/blob/main/docs/LANGUAGE-TRAVERSAL.md)
문서 하나를 냅니다. `routes`와 `bridges`가 내는 `symbol.usr`를 그대로 넘기세요. 도달한 선언마다 그곳에
닿는 root를 모두 적으므로 한 번만 실행하면 됩니다.

<details>
<summary>근거 등급, root, revision, 제한</summary>

선언 인자는 모두 입력 순서대로 root가 됩니다. root id와 도달한 선언의 `symbol.usr`는 인덱스의 USR과
바이트까지 같습니다. 도달한 선언마다 그곳에 닿는 **모든** root를 싣습니다(`roots`, 오름차순, 64개를 넘으면
`rootsTruncated`). `depth`는 가장 가까운 root까지의 거리입니다. root가 다른 root에서도 닿으면 자기 번호는 빼고,
그 다른 root에서 잰 거리를 싣습니다. `via`는 최단 경로 하나를 보여 줍니다.
`--direction dependents`(기본)는 `change-impact`와 똑같이 소비자를 따라가고,
`--direction dependencies`는 그 역관계(피호출자, 계약 호출에서 구현으로)를 따라갑니다.
`qualifiedName`에는 감싸는 타입이 붙습니다(`Module.body`가 아니라 `ProfileView.body`).

근거 등급(`evidence`, 모든 도달 정점에 실림)은 root마다 성립하는 하한입니다.

| 등급 | Swift 간선 |
|---|---|
| `direct` | 컴파일러 인덱스 간선만(호출, 참조, 준수, 상속, 익스텐션, 선언된 오버라이드) |
| `bound` | 여기에 더해, 구현과 준수 타입이 인덱스 전체에서 하나뿐임을 입증한 프로토콜 요구사항 디스패치 |
| `candidate` | 여기에 더해, 다른 구현으로 갈 수 있는 오버라이드·프로토콜 디스패치나 자동 발견한 런타임 연결 |

`bound`는 인덱스가 프로젝트 전체를 담고 있을 때만 씁니다. 인덱스가 프로젝트 전체를 담지 않는다는 한계(인덱스 없는·낡은·
사라진·읽지 못한 소스, 경로·간선 필터, Objective-C 소스, 라이브러리 내보내기, 따라가지 않은 루트 밖
디렉터리 링크)가 하나라도 있으면 그런 걸음을 `candidate`로 낮추고 `dispatch-bound-unproven`을 싣습니다.
문서는 `dispatch`를 선언하지
않고 `unresolvedCalls`도 싣지 않습니다. Swift 인덱스는 매개변수·지역 변수에 담긴 클로저 호출을
기록하지 않으므로 잇지 못한 호출을 빠짐없이 알린다고 말할 수 없고, isthmus는 없는 필드를
"알 수 없음"으로 읽습니다. 외부 프레임워크나 런타임이 부르는 선언(SwiftUI `body`, `@main`,
`@objc`/Interface Builder 연결, 외부 프로토콜 구현)은 역방향에서
`runtime-invoked-entry-points`에 이름을 남깁니다. 프로그램 안에 호출자가 없어 순회가 거기서
멈추며, 호출자를 지어내지 않습니다. root는 멤버로 넓히지 않습니다(타입을 주면
`container-roots-not-expanded`가 알립니다). 해석하지 못한 root는 원문을 `id`로 두고 `symbol` 없이
실리며 `root-not-found:`와 `truncated`를 더한 뒤 문서를 출력하고 64로 끝납니다. `--limit` 기본값은
계약 상한인 100000이고, `--generated-at`으로 시각을 고정하면 같은 입력이 같은 바이트가 됩니다.
`revision`은 `--revision <rev>`를 주면 그 값이고, 주지 않으면 프로젝트 디렉터리에 커밋하지 않은
변경·추적되지 않는 파일이 없을 때만 git `HEAD` 커밋입니다. 작업 트리가 더럽거나, 서브모듈이
있거나, 저장소가 아니면 싣지 않습니다. 고친 소스 위에서 `HEAD`를 실으면 isthmus가 낡은 분석을
최신으로 읽습니다. 이 조회는 저장소의 git 필터를 끄고 빠진 객체를 받아 오지 않으므로(알려진 한계
참고), git-lfs처럼 필터로 정규화되던 파일은 더럽게 보여 revision을 싣지 않고, 확인에 필요한 객체가
partial clone에 없을 때도 싣지 않습니다. 그런 경우 `--revision`을 직접 주세요.
`graphRevision`은 심볼 그래프의 정점 id·종류, 간선, 자동 발견 런타임 연결, 인덱스 완전성 판정(위치 제외)의
`sha256:` 해시라서 같은 그래프 위의 정·역방향 문서가 같은 값을 냅니다. `project`는 `routes`·`bridges`와
같은 실제 경로입니다. 제어 문자가 든 root와 `--revision`은 isthmus가 그런 id를 거부하므로 64로 거부합니다.
파일·`--since`·`--before`·런타임 근거 입력은 `change-impact`의 입력이라 이 형식에서는 거부합니다.

`--roots-from <file|->`는 root를 파일에서, `-`면 표준 입력에서 더 읽습니다. route-call 심볼 수천 개를
넘겨도 인자 길이 상한에 걸리지 않게 하려는 것입니다. kartograph의 `--roots-from`과 같은 입력(JSON 문자열
배열, 또는 사실의 `symbol.usr`를 문서 순서대로 root로 쓰는 bridge-facts 문서(`symbol.usr`가 없는 사실은
건너뛰고 그 수를 표준 오류로 알립니다)에 더해 줄 형식도 받습니다. 한 줄에 root 하나, LF·CRLF,
앞뒤 공백 제거, 빈 줄과 `#`으로 시작하는 줄은 건너뜀. 공백이 아닌 첫 글자가 `[`나 `{`면 JSON으로 읽습니다
(USR은 둘 중 어느 것으로도 시작하지 않습니다). 파일 root는 위치 인자 root 뒤에 붙고, 똑같은 문자열은 한 번만
쓰며, 입력은 16 MiB, 합친 목록은 root 10000개까지입니다. 파일은 인덱스를 열기 전에 읽고 검사하며, 없거나
읽지 못하는 파일, 깨진 JSON, UTF-8이 아닌 텍스트, 크기 초과, 빈(공백뿐인) root, 제어 문자(탭과 홀로 선 CR은
떼지 않으므로 조용히 고치지 않고 거부합니다), root가 하나도 없음은 모두 사용 오류(64)입니다.
`--format language-traversal`과 `--format agent`에서만 받습니다.

</details>

### `affected` — 변경에 닿는 테스트 찾기

```bash
cartograph affected --since origin/main            # 이 브랜치 변경에 닿는 테스트
cartograph affected UserService                    # 선언 하나에 닿는 테스트
cartograph affected --file Sources/Net/Client.swift --format json
```

`impact`와 같은 시작점에서 출발해 XCTest·swift-testing 선언을 만날 때까지 따라가고, 테스트마다 거리와
경로를 알려 줍니다.

```console
$ cartograph affected UserService
affected: 2 test declaration(s) reach this change — 11 affected symbol(s), 1 test file(s), 3 in change scope
  Tests/UserServiceTests.swift:42 App.UserServiceTests.testSelectsData() (depth 2 via App.Loader, dependent [call])
  Tests/UserServiceTests.swift:77 App.UserServiceTests.testRefresh() (depth 3 via App.Loader, dependent [call])
```

찾은 테스트만 돌리려면 이렇게 씁니다.

```bash
xcodebuild test -scheme App $(cartograph affected --since origin/main --format xcodebuild)
```

목록이 비었다면 그래프에서 찾지 못했다는 뜻일 뿐, 기존 테스트가 그 변경을 검증한다는 뜻은 아닙니다.
`xcodebuild` 선택자를 확실히 정할 수 없으면 아무것도 출력하지 않고 종료 코드 2로 끝냅니다.

<details>
<summary>테스트를 고르는 방법</summary>

변경이 직접 건드린 테스트 파일은 depth 0의 `changed`로 올라옵니다. 닿는 테스트가 없으면
그렇다고 알리고, 모든 응답에 이 결과의 뜻과 분석 한계를 함께 싣습니다. 시작점 선택·컨테이너 확장·디스패치 처리·
자동 발견 런타임 연결·깊이 제한은 기본 `impact` 명령과 같은 규칙을 씁니다. XIB·스토리보드·지원하는
Core Data 리소스 변경은 연결된 Swift 선언을 먼저 고른 뒤 소비자를 따라갑니다. `affected`는
`impact`의 선택적 계약·실행 추적 파일을 받지 않습니다.

자동 발견 관계는 `automaticRuntime`으로 남으며 컴파일러 호출이나 실행 관측으로 표현하지 않습니다.
이 연결로 직접 도달한 테스트에는 선택적 `runtimeEvidence`와, 한도로 생략했으면
`runtimeEvidenceOmitted`가 실립니다. `--limit`는 선택·테스트·요약의 모든 출력 목록을 제한하며,
미해결 입력의 후보들은 문서 전체 예산 하나를 공유합니다. `summary`의 전체 개수는 유지하고
`truncated.sections`에 생략한 모든 영역을 적습니다.

</details>

<details>
<summary><code>--format xcodebuild</code>가 범위를 좁히거나 넓히거나 거부하는 경우</summary>

```console
$ cartograph affected negate --format xcodebuild
-only-testing:CalcTests/AddTests/testNegate
```

클래스나 메서드를 잘못 지정하면 아예 지정하지 않은 것보다 나쁩니다. 없는 클래스를 받은 xcodebuild는
테스트를 하나도 돌리지 않고 성공으로 끝납니다(Xcode 27.0에서 확인). 그래서 XCTest 상속, 컴파일러의 메서드 표식,
그래프 조건을 모두 확인한 식별자만 좁힙니다. 테스트
클래스가 `Module/Class`로, 테스트 메서드가 `Module/Class/method`로 좁혀지는 것은 그 클래스가 하위
클래스 없는 최상위 XCTest 클래스이고(하위 클래스는 상속한 테스트를 자기 이름으로 실행하므로 상위
클래스 식별자로는 빠집니다) Objective-C 런타임 이름이 소스 이름과 같으며, 메서드가 인덱스가 XCTest로
표시한 인자 없는 `test…` 메서드일 때뿐입니다. 클래스는 이런 메서드를 직접 소유하거나 상속해야 합니다.
구문으로 추정한 표식과 옛 스냅샷은 후보로는 남기지만 선택자의 근거로 쓰지 않습니다. 그 밖에 도달한 테스트는 테스트 모듈 전체를 고릅니다.
Xcode 릴리스마다 식별자 형식이 달라진 swift-testing 함수, 중첩 클래스, `@objc(…)`로 이름을 바꾼
클래스가 그렇습니다. 이렇게 넓힌 테스트 수와 분석 한계는 표준 오류로 알립니다. `edge_kinds`나
경로 필터로 좁힌 그래프는 영향을 받는 모든 테스트 모듈을 확인할 수 없으므로 선택 전체를 거부합니다.

XCTest의 setUp/tearDown 의존성은 해당 클래스를 선택하며, 상속된 생명주기와 다른 테스트 모듈의
하위 클래스 실행도 포함합니다. 상속 테스트 메서드도 하위 클래스 실행을 보존합니다.
`automaticRuntime` 근거의 `xctest-lifecycle:`·`xctest-inherited-test:` ID는 정적인 실행 계약이며
관측된 호출이 아닙니다. 쓰이지 않는 일반 도우미는 소유 클래스를 선택하지 않고 포함 간선은 사용과 구분합니다.

`uncertain-test-identity`는 후보를 넓힌 이유를, `test-target-assumption`은 프레임워크로 확인한 테스트라고 해서
테스트 타깃 소속까지 확인된 것은 아니라는 한계를 알립니다. 일반 라이브러리에도 XCTest 하위 클래스가 있을 수 있습니다.
모듈 이름을 xcodebuild 테스트 타깃 이름으로 씁니다. SwiftPM 테스트 타깃과, 이름이 올바른 식별자인
Xcode 타깃에서는 둘이 같습니다. `My App Tests` 타깃의 모듈은 `My_App_Tests`입니다. 없는 클래스와
달리 없는 타깃은 바로 드러납니다. xcodebuild가 "isn't a member of the specified test plan or
scheme"으로 멈추므로, 조용히 아무것도 돌리지 않는 일은 없습니다. 그때는 JSON 출력을
쓰세요. `--limit`·`--depth`로 목록이 잘렸거나 풀지 못한 입력이 있으면 인자를 하나도 출력하지 않고
종료 코드 2로 끝납니다(이름을 찾지 못한 선언은 여전히 64). 소스 누락·읽기 실패, 낡거나 없는
인덱스 유닛, 빈 인덱스, 경로·간선 필터로 좁힌 범위, 따라가지 않은 루트 밖 디렉터리 링크도 인자 없이
종료 코드 2로 끝납니다. 읽지 못한
소스가 런타임 사실을 하나도 만들지 못했어도 검사합니다. 자동 런타임 분석이 미해결·낡음·미지원
상태일 때도 누락된 경로로 추가 테스트가 닿을 수 있으므로 선택을 거부합니다.
`-only-testing:` 인자가 없으면 xcodebuild는 모든 테스트를 돌립니다. 실행 범위를 좁히기 전에
`runtime discover`를 검토하고 다시 빌드하세요. 이런 공백 없이 닿는 테스트가 없을 때는 아무것도
출력하지 않고 0으로 끝납니다. 실행을 건너뛰려는 목적이면 JSON의 `summary.testCount`를 확인하세요.

소스 신선도·읽기 검사는 Swift·Objective-C/Objective-C++ 구현과 프로젝트 헤더를 포함합니다.
인덱스 유닛이 없는 헤더는 불확실성으로 남습니다. Swift 변경과 JSON 픽스처·빌드 설정 등 모델 밖 변경이
섞이면 부분 선택자를 내지 않고 종료 코드 2로 끝냅니다. 모델 밖 변경만 있으면 빈 선택자로 모든 테스트를
실행하는 기존 종료 코드 0 계약을 유지합니다.

</details>

### `query` — 선언 하나에 대해 묻기

```bash
cartograph query UserService
cartograph query 's:3App11UserServiceC' --depth 2 --limit 20
cartograph query --batch requests.json
```

선언 하나에 대한 세 가지 질문에 JSON으로 답합니다. 누가 쓰는지, 무엇을 쓰는지, 보존 루트에서 닿는지입니다.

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

- **`state`는 그래프에서 확인한 사실이지 삭제 허가가 아닙니다.** 값은 `retained`, `retainedByMember`,
  `reachable`, `unreachable`, 그리고 선언이 그래프에 없을 때의 `unknown`입니다.
- **`limitations`는 이 프로젝트에서 분석이 보지 못한 것을 알려 줍니다.** 낡은 파일 등이 여기에 나옵니다.
  빈 `usedBy`를 믿기 전에 먼저 읽으세요.
- **`members`는 포함 관계이지 사용 관계가 아닙니다.** 클래스의 `dependsOn: []`은 정상입니다. `members`를
  따라가세요.
- **이름이 모호하면 추측하지 않고 후보를 돌려줍니다.** USR이나 `타입.멤버`로 다시 물으세요.
- **없는 이름은 종료 코드 64로 끝납니다.** 오타가 "아무도 안 씀"으로 읽히지 않습니다.

<details>
<summary>모호한 이름과 후보</summary>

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
`HealthMap.body`라서 위치로만 가려낼 수 있습니다. USR을 통째로 복사하는 대신
`cartograph query PersistentMapTabHost.body`처럼 `타입.멤버`로 다시 물을 수도 있습니다. 중첩은 깊이
제한 없이 되고(`Outer.Inner.leaf`), 가장 바깥 부분은 모듈 이름이어도 되며, 중간 컨테이너는
빼도 됩니다. 그래도 여럿에 걸리면 추측하는 대신 다시 후보를 줍니다. 익스텐션에 선언된
멤버는 확장 대상 타입의 이름으로 찾습니다. 후보에는 `container`도 실립니다.
`qualifiedName`을 그대로 다시 물으면 122개가 다시 나오지만, `container`에 멤버 이름을 붙이면
정확히 하나가 됩니다. 후보는 파일과 줄 순서로 정렬합니다. `dead --explain`은
앞의 20개만 보여 주고 몇 개를 생략했는지 알려 줍니다.

</details>

<details>
<summary>필드, 깊이, 참조 근거, 지역 함수</summary>

`suppressedByBaseline`은 원래 보고될 선언이지만 팀이 이미 받아들였다는 표시입니다. 이웃에는 그곳에 닿는
관계를 `"edges": ["call", "overrides"]`처럼 모두 싣습니다.

`--depth`는 각 방향으로 간선을 몇 개까지 따라갈지, `--limit`은 이웃을 몇 개까지 담을지
정합니다. 각 이웃의 `depth`는 몇 걸음 떨어져 있었는지를, `truncated`는 한도에 걸렸는지를
알려 줍니다. 도달성은 항상 심볼 레벨 그래프에서 계산합니다. `query`는 `--level`을 받지
않으므로 응답의 `level`은 항상 `"symbol"`입니다. 이웃의 `location`은 대상을 쓰는 자리가 아니라
그 이웃이 *선언된* 자리입니다. 값이 없는 필드는 `null`로 두지 않고 키 자체를 뺍니다.
최상위 선언의 `declaredIn`, 보존되지 않은 선언의 `reason`, 도달하지 않은 선언의 `path`,
그리고 `status`에 따른 `result`와 `candidates`가 그렇습니다.

선택 필드 `referenceEvidence`는 이웃마다 실제 참조 위치를 알려 줍니다. 이웃당 최대 20개, 결과당 최대
200개입니다. 선택 필드 `localFunctionDiagnostics`는 소유자와 구분하지 못한 지역 함수를 최대 50개까지
알려 줍니다. 둘 다 전체 수와 생략한 수를 함께 적으며, 필드가 없다고 해서 결과가 완전하다는 뜻은 아닙니다.
[전체 계약](docs/QUERY-EVIDENCE.md)을 보세요.

`query.usedBy`는 구현 관계도 포함하는 역방향 의존 이웃입니다. 각 이웃의 `edges`를 확인하세요.
`overrides`·`conformance`·`extends`는 구현이나 타입 관계이며 runtime 호출을 증명하지 않습니다.
`call`·`reference`와 선택적인 발생 위치 근거를 함께 구분해 읽으세요. 생성된 Provider 구현을
자동으로 호출자라고 해석하지 않습니다.

</details>

<details>
<summary><code>limitations</code>에 나오는 것</summary>

`limitations`는 그래프와 같은 include/exclude 범위 안에서 이 프로젝트를 직접 세어 만들고, 알릴 것이 없으면
비워 둡니다. Objective-C 소스, Interface Builder 문서, 인덱스 유닛이 쓰인 뒤 편집한 소스, `retain_public`을
끈 채 라이브러리 제품을 내보내는 패키지, 프로젝트 루트 밖으로 나가는 디렉터리 링크, 직접 좁힌 경로·간선
필터를 알립니다. 기본 제외만으로는 세지 않습니다.

**신선도.** 한 파일을 담은 유닛이 여럿이면 가장 오래된 시각과 비교합니다. 그래서 공유 소스를 일부 타깃에서만
다시 빌드해도 나머지가 낡았다는 사실이 가려지지 않습니다. 범위 안의 헤더 의존성과 삭제한 소스 경로도 선언
유무와 관계없이 추적합니다. `unindexed-sources`는 유닛을 찾지 못한 파일을, `missing-sources`는 인덱스에는
있지만 사라진 파일을 셉니다. 경고마다 프로젝트 상대 경로를 정렬해 최대 64개, UTF-8 JSON 배열로 8 KiB까지
보여 주고, 나머지는 `omitted-paths`로 셉니다. 전체 파일 수는 항상 정확합니다. 스냅샷의 선택 필드
`oldestIndexedFileDates`는 최신 시각을 담는 `indexedFileDates`와 별개입니다. 이 필드가 없는 옛 문서는 최신
시각으로 대신하므로 여러 타깃의 신선도를 증명하지 못합니다. 빌드하지 않은 구성은 알 수 없고, 이름을 바꾸거나
증분 빌드한 뒤 남은 유닛 때문에 경고가 계속되면 인덱스를 새로 만드세요.

**헤더.** 프로젝트와 경로 필터 범위 안에 있는 `.h`의 레코드 의존성도 읽습니다. 관측한 유닛과 레코드를 하나라도
읽지 못하면 일부만 담은 스냅샷을 내지 않고 실패합니다. 외부·제외·삭제된 헤더는 프로젝트 선언으로 넣지
않습니다. 선택 필드 `admittedHeaderPaths`는 실제로 레코드를 읽은 헤더를 기록하며, 스냅샷을 저장하거나 루트를
옮겨도 남습니다. 스냅샷을 합칠 때는 모든 입력이 읽은 헤더만 남깁니다. 읽었는지 알 수 없는 헤더, 기본
그래프에서 걸러지는 시스템 헤더, 같은 유닛에서 레코드 없이 파일 의존성만 보이는 헤더, 인덱스에 없는 헤더는
`header-projection` 한계로 남아 테스트 범위를 좁히거나 완전하다고 판단하는 것을 막습니다. 다른 유닛의 레코드로
대신 확인하지 않습니다.

**다른 명령.** `unreadable-sources`는 그 밖의 읽기 실패를 알립니다. 그 파일의 선언은 접근 권한을 되살려 다시
분석할 때까지 `sourceUnavailable` 이유로 보존합니다. `dead`, `cycles`, `rules`, `metrics`도 같은 목록을 싣습니다.
`text`는 요약 줄에 개수를 적고 `limitations:` 블록을 붙이며, `xcode`는 위치 없는 `note:`, `github-actions`는 파일
없는 `::notice`, `sarif`는 `runs[].invocations[].toolExecutionNotifications`로 냅니다. 종료 코드와 발견 수는 바뀌지
않습니다. `checkstyle`에는 넣을 자리가 없으니, 한계가 필요하면 다른 형식과 함께 쓰세요.

</details>

#### `--batch` — 인덱스를 한 번만 읽고 여러 선언 묻기

`requests.json`은 이름이나 USR 1~1000개를 담은 JSON 배열이며 최대 1 MiB입니다. 심볼이 7,466개인 앱에서
발견 43건을 물었을 때 하나씩은 19.6초, 배치는 0.47초가 걸렸고 답은 같았습니다. `dead`가 미사용으로 보고한
선언을 모두 물으려면 이렇게 씁니다.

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

<details>
<summary>배치 규칙과 응답 형식</summary>

`unused-symbol` 진단만 고릅니다. `unused-import`와 `superfluous-ignore`의 subject는
`query`로 찾을 선언이 아니라 import나 무시 주석을 식별합니다. 빈 요청 배열은 유효하지
않으므로 발견이 없는 리포트에서는 질의를 건너뜁니다. 1000건을 넘으면 전체 배열을 각각
1~1000개, 1 MiB 이하의 JSON 배열로 나누고 파일마다 질의하세요. 발견을 잘라 내지
마세요. 각 배치는 자기 스냅샷을 읽습니다.

발견이 있는 리포트의 배치 응답은 다음과 같습니다.

```console
{
  "format" : "symbol-query-batch",
  "results" : [ { "level" : "symbol", "requested" : "s:3App4FooV", "status" : "found", ... } ],
  "version" : 1
}
```

결과는 요청 순서대로, 중복도 그대로 둔 채 나옵니다. 부르는 쪽이 두 배열을 순번으로 짝지을 수
있게 하려는 것입니다. 각 원소는 단일 `query`가 내는 것과 똑같습니다. `ambiguous` 이름은
실패가 아니라 정상 결과입니다. `notFound` 결과에도 `candidates`가 실립니다. 그래프에서
가장 가까운 이름들의 `qualifiedName`·USR·위치를 주므로, 오타가 나도 따로 검색하지 않고 다시 물을 수
있습니다. 단건 질의는 표준 오류에 요청한 이름과 그 추천을 보여 줍니다. 하나라도 찾지 못하면
종료 코드는 64지만 **모든** 결과는 돌려줍니다. 오타 하나 때문에 나머지 답을 버리지
않습니다. 잘못된 요청 파일은 인덱스를 열기 전에 거부하고 64로 끝냅니다.
분석 실패(2)가 아니라 인자의 문제이기 때문입니다. 찾지 못한 이름은 표준 오류에도 적으므로
JSON을 뒤져 찾지 않아도 됩니다.

배치는 한 스냅샷으로 모든 요청에 답합니다. 하나씩 물으면 그사이 다시 빌드되어 답의 절반이 다른 인덱스에서
나올 수 있습니다.

`symbol-query-batch` v1은 dartograph가 쓰는 것과 같은 형식입니다.

</details>

### `dead` — 미사용 선언 찾기

```bash
cartograph dead
cartograph dead --explain UserRepository
```

*참조가 0건*인 선언이 아니라 *보존 루트에서 닿지 않는* 선언을 미사용으로 봅니다. 서로만 참조하는 선언들은
참조가 많아도 죽은 코드입니다.

`--explain`은 왜 남겨 두었는지 보여 줍니다.

```console
$ cartograph dead --explain HomeViewController
Presentation.HomeViewController is retained because it is connectable from Interface Builder.

$ cartograph dead --explain UserRepository
Data.UserRepository is reachable:
  Presentation.HomeView → Domain.UserService → Data.UserRepository
```

`dead`가 보고하는 규칙입니다. `--strict`에서 실패로 이어지는 것은 `unused-symbol`뿐이고, 나머지 경고는 그렇지 않습니다.

| 규칙 | 보고 대상 |
|---|---|
| `unused-symbol` | 어느 보존 루트에서도 닿지 않는 선언 |
| `unused-parameter` | 함수 본문이 한 번도 읽지 않는 파라미터 |
| `assign-only` | 값을 넣기만 하고 읽지 않는 프로퍼티 |
| `unused-import` | 파일의 참조가 쓰지 않는 import |
| `superfluous-ignore` | 아무것도 억제하지 않는 `cartograph:ignore` 주석 |
| `redundant-public` | 자기 모듈에서만 쓰이는 public 선언 |

`--report-test-only`를 주면 테스트나 프리뷰에서만 닿는 프로덕션 선언도 `info`로 알려 줍니다.

<details>
<summary><code>unused-parameter</code></summary>

```console
Sources/Net/Client.swift:42:30: warning: parameter 'retry' of 'Net.fetch(_:retry:)' is never used
```

인덱스는 지역 심볼의 참조를 기록하지 않으므로 함수 본문을 직접 읽어 확인합니다. 그 함수에 닿을 수 있을
때만 보고하며, 본문이 없는 프로토콜 요구사항과 읽지 못한 파일의 파라미터는 보고하지 않습니다. 고치는
방법은 삭제가 아니라 `_` 표기입니다.

</details>

<details>
<summary><code>assign-only</code></summary>

```console
Sources/Net/Client.swift:17:9: warning: property 'cacheKey' of 'Client' is assigned but never read
```

인덱스가 프로퍼티 참조마다 read/write 역할을 남기므로 이 검사는 소스 스캔이 필요 없습니다.
프로퍼티는 도달 가능할 때만, 그리고 관측된 접근이 전부 쓰기일 때만 보고합니다.
멤버와이즈 이니셜라이저의 인자 레이블도 쓰기로 셉니다. 프로토콜 요구사항과 그 구현(프로토콜을
거친 읽기는 요구사항 심볼에 기록됨), 오버라이드, 런타임이 관리하는 선언(`@NSManaged`,
`@Observable`), Objective-C·Interface Builder 노출 멤버, 암시적 선언은 제외합니다. 합성
`Equatable`/`Hashable`/`Codable` 준수가 저장 프로퍼티를 인덱스에 흔적 없이 읽는 타입의
프로퍼티도 제외합니다. `&x`·동적 디스패치·매크로가 펼친 참조·암시적 참조처럼 방향을 알 수
없는 접근이 하나라도 있으면 추측하지 않고 넘어갑니다. 삭제하는 대신 읽는 곳을 만들어야 할 수도 있습니다.

</details>

<details>
<summary><code>unused-import</code></summary>

```console
Sources/Net/Client.swift:3:1: warning: import 'Combine' is never used
```

Swift USR은 소유 모듈을 담고 있으므로, 파일이 실제로 참조한 모듈 집합을 인덱스에서
복원합니다. `import` 자체가 남기는 `c:@M@M` 표식은 사용으로 세지 않습니다. 사용이 재수출을
타고 올 수도 있기 때문에 확실할 때만 보고합니다. 어느 모듈의 것인지 모르는 참조(clang/Objective-C USR은
모듈을 담지 않음)가 있거나, import 없이 참조된 모듈이 있는 파일처럼 사용 근거가
불완전하면 보고하지 않습니다. `#if`가 어디든 있는 파일의 모든 import(인덱스는 빌드 구성 하나만 보므로 다른
분기의 사용은 보이지 않음), 재수출하는 import(`@_exported`, `public import`), `// cartograph:ignore`
표시가 붙은 import는 보고하지 않습니다.
`import struct Foundation.Bundle`처럼 종류를 좁힌 import는 최상위 모듈 기준으로 판정합니다.
`Foundation`의 무엇이든 쓰면 사용으로 세고, 진단에는 좁힌 형태를 그대로 적습니다.

</details>

<details>
<summary><code>superfluous-ignore</code></summary>

```console
Sources/Net/Client.swift:41:1: warning: ignore comment on 'Net.Client' and 2 declaration(s) it covers is superfluous — removing it would report nothing
```

주석 하나를 떼고 도달성을 다시 계산해, 새로 드러나는 발견이 하나도 없을 때만 보고합니다. 이미 다른 참조가
살려 두는 선언의 주석은 아무 일도 하지 않으면서 코드가 죽었다는 인상만 주기 때문입니다. 떼면 미사용 선언이
드러나는 주석은 보고하지 않습니다. 테스트 전용, `assign-only`, 미사용 import 발견도 함께 봅니다.

선언에 붙은 주석은 그 멤버 전체에 적용됩니다. 주석이 따로 없는 멤버는 바깥 주석과 함께 판정하고, 자기 주석이
있는 멤버는 따로 판정합니다. 보존된 멤버는 자기 타입도 살리므로, 멤버의 주석이 타입을 살리고 있으면 타입에
붙은 주석은 불필요하다고 나올 수 있습니다. 파일 범위 `cartograph:ignore:all`은 한 건으로 판정합니다.

주석은 소스 순서(경로, 줄, 열)대로 하나씩 판정하고, 불필요하다고 본 주석은 뗀 채로 다음을 판정합니다. 그래서
보고된 주석을 한꺼번에 떼어도 새 발견이 나오지 않습니다. 서로만 참조하는 두 선언에 각각 주석이 있으면 앞선
주석만 보고됩니다.

</details>

<details>
<summary><code>redundant-public</code></summary>

```console
Sources/Net/Client.swift:12:12: warning: class 'Net.Client' is referenced only within its own module (3 references) — it could be internal
```

모듈 자신만 쓰는 public 선언은 public일 필요가 없습니다. 다음 두 경우에는 보고하지 않습니다.

- 다른 모듈의 참조가 있거나, 참조가 어느 모듈에서 왔는지 확인할 수 없거나, 컴파일러가 인덱싱한 Git 무시 소스가
  쓰는 경우
- 다른 공개 선언의 시그니처, 상위 클래스, 제네릭 제약, 기본값에 나오는 경우. 함수나 접근자 본문 안의 사용은
  해당하지 않으며, 위치를 판단할 수 없는 참조는 인터페이스에 나온 것으로 봅니다.

오버라이드, 프로토콜 요구사항과 그 구현, enum case, `@objc`/`@objcMembers`/`@IBOutlet`/`dynamic`/`@NSManaged`가
붙은 선언은 보고하지 않습니다. 참조가 아예 없는 선언은 `unused-symbol`이 다룹니다. `retain_public`을 켜면 이
규칙은 꺼집니다. 멤버는 따로 판정하므로, 다른 모듈에서 쓰는 클래스라도 모듈 안에서만 부르는 public 메서드는
보고합니다. 워크스페이스 밖에서 쓰는지는 알 수 없으니 판정이 아니라 질문으로 읽으세요.

</details>

<details>
<summary><code>--report-test-only</code></summary>

지우면 테스트가 깨지므로 죽은 코드는 아니지만, 테스트나 프리뷰 말고는 부르는 곳이 없는 선언입니다.

```console
$ cartograph dead --report-test-only
Sources/Models/Policy.swift:31:9: info: property 'App.isDenied' is reached only from tests or previews
```

테스트 선언이 있는 모듈은 테스트 타깃으로 보고, 그 안의 도우미는 제외합니다. 프리뷰는 이 판단에 넣지
않습니다. `#Preview`는 프로덕션 모듈 안에 있어서, 기준으로 삼으면 앱 모듈 전체가 분석에서 빠지기 때문입니다.

</details>

### `fix` — 기계적 편집 계획과 적용

```bash
cartograph fix                      # 계획만 출력; 파일을 쓰지 않음
cartograph fix --apply              # 수정을 기록
cartograph fix --since origin/main  # 바뀐 파일의 발견만
cartograph fix --apply --verify-command '["swift","build","--build-tests"]'
```

자동으로 고치는 경고는 두 가지뿐입니다. `unused-import`는 import를 지우고, `unused-parameter`는 인자
레이블을 남긴 채 내부 이름만 지웁니다(`func f(retry:)` → `func f(retry _:)`). `dead`가 보고하는 나머지는
사람이 판단해야 합니다.

기본은 계획만 보여 주는 드라이런입니다. `--apply`를 쓴 뒤에는 diff를 확인하고 다시 빌드하세요. 구문 분석을
통과한 파일도 컴파일에는 실패할 수 있습니다.

<details>
<summary>안전 검사, 건너뛴 편집, 종료 코드</summary>

```console
$ cartograph fix
Sources/Net/Client.swift:3:1: import 'Combine' is never used
Sources/Net/Client.swift:42:30: parameter 'retry' of 'Net.fetch(_:retry:)' is never used
2 fix(es) in 1 file(s) — dry run; pass --apply to write
```

편집할 때마다 기록된 위치를 그대로 쓰지 않고 **지금 소스**에서 다시 찾습니다.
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

새로 빌드한 인덱스에서 돌리세요. 계획은 `dead`가 읽는 같은 인덱스에서 나오고, 인덱스가
낡았으면 엉뚱한 자리를 고치지 않고 그 편집을 건너뜁니다. 인덱스 유닛이 쓰인 뒤에 고친 파일은 다시 빌드할
때까지 `unused-import`를 내지 않습니다. 그 뒤에 더한 사용처를 인덱스가 볼 수 없기 때문입니다. `--format json`은 각 편집의 파일·위치·
규칙·대체 텍스트를 담은 `mechanical-fixes` 문서를 돌려줍니다.

`subscript`의 홑이름 파라미터는 레이블이 아니므로 `subscript(index: Int)`는 `subscript(_: Int)`가 됩니다.

</details>

<details>
<summary>자동으로 검증하고 되돌리기 (<code>--verify-command</code>)</summary>

```bash
cartograph fix --apply --verify-command '["swift","build","--build-tests"]'
```

명령은 JSON argv 배열이며, 셸을 거치지 않고 프로젝트 루트에서 실행합니다. `--verify-timeout` 기본값은
600초입니다. 실패하거나 시간이 초과되거나 중단되면 Cartograph가 고친 파일을 되돌리고, 그사이 다른 사람이
바꾼 파일은 그대로 둔 채 종료 코드 2로 끝냅니다. 명령 자체가 만든 다른 변경은 되돌리지 않습니다. 명령을
정하기 전에 [실행과 복구 계약](docs/FIX-VERIFICATION.md)을 읽으세요.

</details>

### `check` — CI 점검을 한 번에

```bash
cartograph check --strict
cartograph check --since origin/main --strict
cartograph check --report-format json
```

인덱스를 한 번 읽고 미사용 코드, 모듈 순환, 타입 순환, 레이어 규칙을 모두 검사합니다. CI의 전체 게이트에는
`--since` 없이 `check --strict`를 쓰세요.

<details>
<summary>검사 범위와 JSON 보고서</summary>

규칙은 설정한 레벨에서 검사하고, 타입 순환은 모듈 그래프에 순환이 없어도 항상 검사합니다. JSON에는 점검별
요약, 정렬한 진단 목록, 공통 한계, 임계값 초과가 모두 담깁니다. `--since`는 발견을 위치로 거를 뿐 증분 분석이
아닙니다. 순환은 구성원의 파일이 하나라도 바뀌면 보고하지만, 이 결과만으로 PR의 모든 영향을 검사했다고 볼 수는
없습니다. 지표 임계값은 `check`에 포함되지 않으니 `metrics --strict`를 따로 돌리세요.

</details>

### `cycles` — 순환 의존성 찾기

```bash
cartograph cycles --level module --strict
```

```console
Sources/Features/Home/HomeCoordinator.swift:14:1: error: Circular dependency: App.Home → App.Session → App.Home
    weakest link: App.Session → App.Home (reference, 2 references)

cycles: 1 error — module graph · 9 nodes · 36 edges
```

서로 얽힌 묶음마다 짧은 순환 하나와, 참조가 가장 적어 끊기 쉬운 간선을 보여 줍니다. `--explain <노드>`는 한
노드가 속한 순환을 모두 나열합니다.

<details>
<summary>대표 순환을 고르는 방법, <code>--explain</code>, <code>--since</code></summary>

보여 주는 순환이 가장 짧은 순환임이 보장되는 것은 묶음에 길이 2 순환(서로를 곧바로 참조하는 두 선언.
묶음 전체에서 찾습니다)이 있거나 묶음의 정점이 32개 이하일 때입니다. 길이 2 순환이 없는 더 큰 묶음은 식별자 순
앞쪽 32개 정점에서만 너비 우선 탐색을 하므로, 대표 순환은 그 정점 중 하나를 지나는 가장 짧은
순환이고, 묶음의 다른 곳에 더 짧은 순환이 있을 수 있습니다. 묶음 자체는 언제나 빠짐없이 나옵니다.

```console
$ cartograph cycles --level type --explain Alpha
App.Alpha is part of 1 cycle(s):
  App.Beta → App.Gamma → App.Alpha → App.Beta
      weakest link: App.Gamma → App.Alpha (call, 1 references)
```

`--since`를 주면 묶음의 정점 중 하나라도 바뀐 파일에 선언이 있을 때 그 묶음의 순환을 보고합니다.
`check`와 같은 규칙이며, 대표 순환이 이번 변경이 건드리지 않은 파일만 지나가도 마찬가지입니다.
그래서 모듈 순환은 묶음에 든 모듈 중 하나에 바뀐 파일이 있을 때만 보고합니다.

</details>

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

레이어는 노드 이름, 모듈 이름, 파일 경로로 정합니다. 먼저 일치한 레이어가 우선하며, 어느 레이어에도 속하지
않는 노드는 `info`로 알려 규칙이 닿지 않는 곳을 볼 수 있게 합니다. 모듈 그래프에는 파일 경로가 없으니,
디렉터리 규칙에는 `--level file`이나 `--level type`을 쓰세요.

`--explain <노드>`는 그 노드가 들어간 레이어, 일치한 패턴, 적용되는 규칙을 보여 줍니다.

```console
$ cartograph rules --explain CartographKit
CartographKit is in layer 'Assembly'.
  matched: CartographKit against 'CartographKit'
  rules from 'Assembly':
    조립 계층은 인터페이스를 알지 못한다
```

<details>
<summary>이름·모듈·경로 중 하나만 대조하기 (<code>match_on</code>)</summary>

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

대조하는 값은 기본 판정과 같습니다. 쓰기 전에 각 대상이 무엇을 포함하는지 확인하세요.

- `name`은 선언 이름**과** 모듈을 붙인 정규화 이름(`App.Networking`)입니다. 그래서 `Network*` 같은
  이름 패턴은 `NetworkKit` 모듈의 모든 선언에도 여전히 맞습니다. 모듈 규칙에는 `match_on: module`을
  쓰세요.
- `path`는 프로젝트 기준 상대 경로입니다. 프로젝트 밖의 파일만 절대 경로로 대조합니다. `/`가 없는
  패턴은 gitignore처럼 그 경로의 각 요소(모든 디렉터리와 파일 이름)에 대조합니다. 그래서
  `*Network*`에 `match_on: path`를 줘도 `Network/` 디렉터리 아래의 모든 것과 이름을 딴 파일
  (`NetworkError.swift`)에 선언된 타입은 그대로 배정됩니다. 막아 주는 것은 선언 이름에 맞는 경우입니다.
  `Domain/Errors.swift`에 선언된 `NetworkError` 타입은 잡히지 않습니다. 프로젝트 루트 위의 디렉터리는
  후보가 아니므로 `~/NetworkApps/` 아래에 체크아웃해도 모든 정점이 배정되지 않습니다. 절대 경로를
  뜻한다면 절대 패턴(`/Users/me/NetworkApps/**`)으로 쓰세요. 디렉터리 규칙에는 `Network/**`처럼
  프로젝트 루트에 고정된 패턴을 쓰세요.

`match_on`이 없는 레이어는 예전과 똑같이 판정합니다. `path`만 보는 레이어는 소스 위치가 없는 모듈
정점에는 맞지 않습니다. 알 수 없는 값, 빈 목록, 값을 비운 `match_on:`은 설정 오류입니다.

레이어에 `match_on`을 지정하면 `--explain`의 `matched:` 줄 끝에도 표시됩니다. 예:
`matched: Networking against 'Networking' (match_on: module)`.

</details>

<details>
<summary>규칙의 이유와 고치는 방법 적기 (<code>rationale</code>, <code>hint</code>)</summary>

규칙마다 왜 있는지와 어떻게 고치는지를 적을 수 있습니다. 이런 설명이 없으면 코딩 에이전트는 규칙을 피해 가는
가장 짧은 편집을 고르기 쉽습니다.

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

</details>

<details>
<summary>파일 패턴과 프로젝트 루트</summary>

파일 패턴은 절대 경로와 `--project` 기준 상대 경로(기본값은 현재 디렉터리)를 모두 받습니다.
`Features/**`는 그 프로젝트 루트 아래의 컴파일러 위치와 맞고, 먼저 일치하는 레이어가 우선합니다.
모듈 그래프에는 소스 위치가 없으므로 그 레벨에서는 모듈 이름 패턴을 쓰세요. 디렉터리 규칙에는
`--level file` / `--level type`을 선택합니다. 서비스는 주입된 파일 시스템에서 루트 별칭을 확인합니다.
라이브러리로 쓸 때는 `LayerRuleEvaluator`에 리터럴 `projectPath`나 직접 확인해 준비한 `projectPaths`를
전달할 수 있습니다. 평가기 초기화는 별칭을 해석하거나 파일을 읽지 않습니다.

</details>

### `metrics` — 아키텍처 지표

```bash
cartograph metrics --level module
```

Robert C. Martin의 패키지 지표를 그래프에서 계산합니다. 이 저장소의 결과입니다.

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

`CartographCore`는 모두가 의존하는 구체적인 도메인 모델이라 zone of pain에 있습니다. 지표는 지켜야 할 규칙이
아니라 생각해 볼 질문으로 쓰세요.

<details>
<summary>지표를 CI 제한으로 쓰기 (<code>thresholds</code>)</summary>

`.cartograph.yml`에 `thresholds`를 정하고 CI에서 `metrics --strict`를 별도 단계로 돌리세요. `check`는 지표
임계값을 보지 않습니다. `max_instability`와 `max_distance`는 비율의 상한이고 `max_efferent_coupling`은 Ce 자체의
상한입니다. 모듈 세 개에 의존하든 서른 개에 의존하든 불안정도는 똑같이 1.00일 수 있으므로, 모든 계층에 손을
뻗는 모듈은 절대 개수로 잡으세요. 고립된 노드는 판정하지 않습니다.

모든 임계값은 설정을 읽을 때 범위를 검사하므로 `metrics`만이 아니라 모든 명령에 적용됩니다. 개수
상한(`max_cycles`, `max_unused_symbols`, `max_rule_violations`, `max_efferent_coupling`)은 0 이상,
`max_instability`와 `max_distance`는 0 이상 1 이하여야 합니다. 그 밖의 값은 키 이름을 담은 설정
오류(종료 코드 2)입니다. 음수 개수는 모든 실행을 실패시키고, 백분율로 쓴 비율 상한(`90`)이나 `.nan`은
아무것도 걸지 못하기 때문입니다.

</details>

### `baseline` — 기존 코드베이스에 도입하기

```bash
cartograph baseline --write .cartograph-baseline.json
```

지금 있는 발견을 기록해 두고 새로 생긴 것만 빌드를 실패시킵니다. USR로 식별하므로 파일 안에서 코드를 옮겨도
되살아나지 않고, 다른 경로에 체크아웃해도 그대로 쓸 수 있습니다.

<details>
<summary>기록하는 내용, 파일 위치, 파일이 없을 때</summary>

`dead`가 내는 경고
(`unused-import`·`unused-parameter`·`assign-only`·`superfluous-ignore`·`redundant-public`)를 전부
기록하므로 `dead`는 받아들인 경고를 억제한 수로 세고, 드라이런 `fix --strict`는 새로 생긴 것으로만
실패합니다. import와 파일 범위 `cartograph:ignore:all` 주석에는 USR이 없어 파일로 식별하며(import는
가져오는 이름도 함께), 파일은 프로젝트 루트 기준 상대 경로로 적습니다. 그래서 커밋한 베이스라인이 다른
경로의 체크아웃에서도 맞습니다. 프로젝트 루트 밖 파일은 절대 경로 그대로입니다.
순환은 대표 경로의 정점들로 식별합니다. 그래서 묶음 안을 고쳤거나 새 릴리스가 다른 대표를 고르면
(CHANGELOG에서 알립니다) 새 발견으로 보고되고 예전 항목은 더 이상 맞지 않습니다.
확인한 뒤 베이스라인을 다시 쓰세요.

파일은 `--write`로 지정한 곳에 씁니다. 지정하지 않았고 설정에 `baseline_path`도 없으면 프로젝트
루트의 `.cartograph-baseline.json`에 씁니다. 설정의
`baseline_path` 키는 억제 발견을 *읽는* 위치일 뿐, 쓰는 곳을 정하지
못합니다. 분석 대상 저장소의 설정이 임의의 경로에 쓰기를 지시할 수 있어서는 안 되기
때문입니다. `baseline_path`가 설정된 채 `--write` 없이 `baseline`을 돌리면 그 이유를 알리고
64로 끝납니다.

`--baseline`이나 `baseline_path`로 지정한 베이스라인 파일은 반드시 있어야 합니다. 없으면 베이스라인을
적용하는 명령(`dead`, `cycles`, `metrics`, `rules`, `fix`, `query`, `check`)이 모두 인덱스를 열기
전에 64로 끝납니다. 경로 오타 하나 때문에 이미 받아들인 발견이 모두 새 발견으로 보고되는
일을 막기 위해서입니다. 기본 이름 `.cartograph-baseline.json`은 선택 사항이라, 따로
지정하지 않으면 있을 때만 읽습니다. 기록은 베이스라인을 읽지 않으므로 커밋해 둔 `baseline_path`
자리에 `baseline --write`로 처음 파일을 만들 수 있고, 그동안 베이스라인을 적용하지 않는 명령은
그대로 동작합니다. `serve`는 없는 `--baseline`이면 시작할 때 64로 끝나고, 없는 `baseline_path`면 파일이
생길 때까지 `cartograph_query`와 `cartograph_check`가 오류 결과를 냅니다. 지정한 파일이 있는데
읽을 수 없으면 도구 실패(2)입니다.

</details>

### `--since` — PR이 건드린 곳만 보기

```bash
cartograph dead --since origin/main --strict
cartograph dead --since origin/main --since-lines --strict  # 추가하거나 고친 줄만
```

지정한 revision 이후 바뀐 파일에 있는 발견만 보고합니다. 커밋하지 않은 변경과 새 파일도 포함합니다. 그래프는
여전히 프로젝트 전체로 만듭니다. CI에서는 전체 이력을 받으세요(`fetch-depth: 0`).

`--since`가 보여 주는 것은 변경이 건드린 곳이지, 변경이 일으킨 모든 결과가 아닙니다. 건드리지 않은 파일에 있는
심볼의 마지막 호출을 지웠다면 `--since`는 보고하지 않습니다. 그런 경우는 다음 전체 실행에서
[베이스라인](#baseline--기존-코드베이스에-도입하기)과 비교할 때 드러납니다.

<details>
<summary>지원하는 명령</summary>

`dead`, `cycles`, `metrics`, `rules`, `check`는 발견을 거르는 데 씁니다. `fix`는 편집 범위를 좁히고, `impact`와
`affected`는 바뀐 경로를 시작점으로 씁니다. `baseline`, `query`, `graph`, `bridges`와 `--explain`은 거부합니다.
일부만 담은 기록이나 내보내기는 나중에 잘못 읽히기 때문입니다.

대상은 Swift, Objective-C, Interface Builder 파일이며, 바뀐 다른 경로는 한계로 알립니다. 순환에는 위치가 하나만
있지 않으므로, `cycles`와 `check`는 서로 얽힌 노드 중 하나라도 바뀐 파일에 선언이 있으면 보고합니다. `impact`의
`noChanges`는 분석 대상 소스가 선택되지 않았다는 뜻이지, 바뀐 파일이 모두 안전하다는 뜻이 아닙니다.

</details>

<details>
<summary>줄 단위로 거르기 (<code>--since-lines</code>)</summary>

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
| binary·모드만 변경·symlink/gitlink·해석 불가/hunk 없는 패치 | 파일 전체로 대체하고 표준 오류에 `since-lines:` 알림 |
| 진단 위치 없음 | 보존; 선택된 파일의 알 수 없는/0 이하 줄도 보존 |
| unmerged index·복수 merge-base·UTF-8 아닌 경로·Git 실패 | 종료 2로 중단하며 일부 결과를 깨끗한 성공으로 내지 않음 |

경로는 NUL로 구분된 저장소 루트 기준 Git 출력에서 얻고 각 패치에는 literal pathspec을 써서
공백·탭·한글·Git pathspec 특수문자를 그대로 처리합니다. `--project`의 기존 작업 디렉터리 기준
해석을 유지하고 symlink 별칭은 대조 전에 정규화합니다. 편집 후 인덱스를 다시 빌드하세요.
이 필터는 진단 위치를 비교할 뿐 오래된 컴파일러 좌표나 소스 동일성을 복구하지 않습니다.
범위 안 발견이 없다는 결과는 전체 CI 게이트를 대신하지 않습니다.
줄 모드는 변경된 추적 경로마다 패치를 하나씩 읽으므로 큰 변경에서는 파일 모드보다 비쌀 수 있습니다.

</details>

<details>
<summary>Git 안전 설정, 복사한 작업 트리, partial clone</summary>

이 git 조회는 분석 대상 저장소 안에서 콘텐츠 필터·외부 diff·textconv·hook·fsmonitor·서브모듈 설정을
끈 채 실행하므로(알려진 한계 참고), 내용은 같고 stat만 바뀐 추적 파일도 변경으로
보고합니다. 복사한 작업 트리나 같은 내용으로 다시 쓴 파일이 그렇고, `git status`로 git 인덱스를 갱신하면
사라집니다. UTF-8이 아니거나 `=`·ASCII 제어 바이트가 있는 이름처럼 안전하게 끌 수 없는 필터 드라이버를 설정한 저장소에서는
`--since`가 그 명령을 실행하는 대신 오류(종료 2)로 멈춥니다.
드라이버 이름이 Unicode여도 임시 Git 설정으로 바이트까지 그대로 다루며, 분석 대상 저장소는 수정하지 않습니다.

이 조회는 partial clone의 promisor 원격에서 빠진 객체를 받아 오지도 않습니다. 이름 변경 감지를
끄므로 파일 단위 조회에서는 blobless 클론(`--filter=blob:none`)도 받아 올 것이 없고 보고하는 경로가 같습니다. 클론에
없는 트리가 필요한 비교는 오류(종료 2)로 멈춥니다. treeless 클론(`--filter=tree:0`)이 그렇습니다.
CI에서는 트리 필터 없이 받으세요.
`--since-lines`는 비교할 blob도 필요하며, 없으면 받아 오지 않고 종료 2로 멈춥니다.

</details>

### `graph` — 의존성 그래프 내보내기

```bash
cartograph graph --level module --format dot   -o graph.dot
cartograph graph --level type   --format mermaid            # PR 본문에 그대로 붙여넣기
cartograph graph --level symbol --format json  -o graph.json
cartograph graph --level symbol --format json --evidence -o graph-with-evidence.json
cartograph graph --level symbol --format json --edge-kind call --include-self-loops -o calls.json
cartograph graph --level module --format html  -o graph.html
```

`module`, `file`, `type`, `symbol` 네 가지 레벨로 그래프를 그립니다. HTML은 인터넷 없이도 열리는 단일
파일입니다.

<details>
<summary>자기 간선, 참조 근거, 선언 투영</summary>

기본 그래프는 재귀 호출을 포함한 자기 간선을 그리지 않습니다.
`--include-self-loops`는 인덱스의 자기 참조 간선을 명시적으로 보존하며 `--level symbol`이 필요합니다.
재귀 호출만 보려면 `--edge-kind call`, 각 호출 위치까지 보려면 `--evidence`를 함께 사용하세요.
기본 `cycles`, 질의의 시작점 제외, 모듈·파일·타입 롤업은 바꾸지 않으며 `--declaration-projection`과
함께 쓸 수 없습니다. 컴파일러 인덱스에 없는 호출을 복원하는 옵션은 아닙니다.

`--evidence`는 최종 간선을 뒷받침하는 모든 인덱스 참조 발생을 원래 USR·출처·위치,
가능하면 상대 경로의 파일/줄/열과 함께 내보냅니다. query 근거 상한은 적용하지 않습니다.
레벨 병합과 그래프 필터는 유지하며, 생성한 member 간선의 발생 위치는 만들지 않습니다.
별도 `moduleImports`는 import 선언 사실이고 source/index `inventory`는 미상과 알려진 빈 입력을
구분합니다. 위치 미상과 제외한 레코드를 세며, import 사실이 있지만 import 간선이 없으면
구조 한계를 알립니다. 이 출력은 아직 JSON 전체를 메모리에 만든 뒤 내보냅니다.

`graph --level symbol --format json --declaration-projection --primary-module Main`은 별도
`cartograph-declaration-projection` v1 문서를 만듭니다. 원래 그래프와 변형별 USR·모듈·접근 수준·
속성을 그대로 담고, 지정한 모듈에서 고른 대표 선언으로 묶은 결과를 함께 냅니다. 정규화된 정확한
위치·이름·종류와 제한된 어휘상 부모가 맞는 선언만 묶으며, 없거나 모호한 그룹은 원래대로 둡니다.
조건부 컴파일의 불확실성을 보고하며 의미상 동등함이나 소스 신선도를 증명하지 않습니다.
query와 분석의 ID는 바뀌지 않습니다. `--evidence`와는 출력하는 문서가 달라 함께 쓰지 않습니다.

파일·모듈 그래프는 참조가 실제로 나온 위치를 출처로 삼으며, 다른 모듈에서
선언한 익스텐션도 포함합니다. 심볼·타입 그래프는 의미상 소유자를 유지합니다. 발생 위치의
모듈 근거가 없거나 충돌하면 출처 한계를 남깁니다.

</details>

### `skill` — 코딩 에이전트에게 사용법 알려 주기

```bash
cartograph skill
```

프로젝트에 `.claude/skills/cartograph/SKILL.md`를 씁니다. `--project ~`를 주면 모든 프로젝트에 적용됩니다.
[같은 파일을 먼저 읽어 볼 수 있습니다](Skills/cartograph/SKILL.md). 에이전트는 판정을 곧바로 편집으로 옮기기
쉬워서, 내용의 대부분은 답이 증명하지 않는 것을 설명합니다.

이 저장소는 같은 스킬과 MCP 서버를 담은 Claude Code 플러그인이기도 합니다.

```
/plugin marketplace add ictechgy/cartograph
/plugin install cartograph@cartograph
```

플러그인에는 바이너리가 없습니다. CLI를 먼저 설치하고, Claude Code가 쓰는 `PATH`에서 `cartograph --version`이
동작하는지 확인하세요.

<details>
<summary>플러그인 경로, worktree, 하위 디렉터리</summary>

서버는 `cartograph serve --project ${CLAUDE_PROJECT_DIR}`이며 이름으로 실행합니다. `PATH`에서 처음 찾은
`cartograph`를 쓰므로, 도구는 플러그인이 아니라 그 바이너리의 버전을 따릅니다.

플러그인의 서버는 세션이 시작된 프로젝트 루트인 `${CLAUDE_PROJECT_DIR}`를 분석하고, 세션이 git
worktree로 들어가도 이 값은 그대로입니다. git worktree나 다른 디렉터리에서는 CLI에
`--project <그 디렉터리>`를 주세요. `--project`는 `.cartograph.yml`의 `project_path`보다도
우선하므로, Xcode 프로젝트가 하위 디렉터리에 있으면(Flutter·React Native 앱의 `ios/`)
`--project ios`를 준 `serve` 항목을 직접 추가하세요. Claude Code는 여러 곳에 설정된 같은 서버를
한 번만 연결하며 플러그인보다 local·project·user 범위를 우선하고, 플러그인의 서버는 명령으로
대조합니다. 인자까지 비교하는지는 문서에 없으므로 `/mcp`에 둘 다 보이면 플러그인 쪽을 끄세요.
모든 프로젝트에 설치한 플러그인은 Swift 코드가 없는 프로젝트에서도 서버를 띄웁니다. 도구를
부르기 전에는 아무것도 읽지 않고, 그런 프로젝트에서는 분석 도구가 답 대신 오류를 돌려줍니다.

</details>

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

`cartograph_status`, `cartograph_query`, `cartograph_impact`, `cartograph_affected`, `cartograph_check`,
`cartograph_runtime_discover`, [`cartograph_prepare`](docs/FOLLOWUP-REVIEW.md)를 stdio로 제공하며 네트워크는
쓰지 않습니다. 인덱스는 처음 쓸 때 읽고 입력이 바뀌면 다시 읽습니다. 서버가 빌드를 시작하지는 않습니다. 코드를
고치고 다시 빌드한 뒤 바로 반영하려면 `cartograph_status`에 `refresh: true`를 넘겨 1초의 재검증 간격을
건너뛰세요.

<details>
<summary>프로토콜, 신선도, 크기 제한</summary>

최신 `2026-07-28` 요청(요청별 `_meta` 프로토콜·클라이언트 기능 필드)과 프로토콜이 지원하는 이전 초기화 방식을
모두 받습니다. 빌드 전에도 discover와 도구 목록을 쓸 수 있습니다. 도구는 `{ "session": ..., "result": ... }`로
감싸 답하고, status는 메타데이터를 바로 돌려줍니다. 입력 지문은 자동으로
최대 1초에 한 번만 다시 검증하며, 그 사이의 호출은 마지막으로 검증된 세대로 응답합니다.
이 간격은 `--session-freshness-interval <초>`로 조절하고(`0`이면 요청마다 다시 검증,
`[0, 86400]` 밖의 값은 거부), 편집 직후 즉시 반영이 필요하면 `cartograph_status`에
`refresh: true`를 넘겨 기다리지 않을 수 있고, 이어지는 도구 호출은 새로 만든 세대로
응답합니다. query는 `symbols × limit` 공통 예산을
1000으로 제한하고, MCP 배치는 추가로 모든
결과에 걸쳐 참조 근거 200개와 지역 함수 상세 50개의 예산을 공유합니다. 결과별 전체·생략
개수는 유지되며, 더 필요한 근거는 해당 심볼을 다시 질의해 확인할 수 있습니다. check는
limit을 받으며 진단이 잘려도 전체 발견 수를 보고합니다.
요청은 1 MiB, 인코딩한 응답은 4 MiB로 제한합니다. 너무 큰 응답은 범위나 limit을 줄이라는
명시적 오류를 내며 조용히 자르지 않습니다. 런타임 계약 라벨은 UTF-8 256바이트, 심볼·값은
4096바이트가 상한이므로 비ASCII 문자에도 바이트 제한이 적용됩니다. 빈 기대 값은 허용합니다.

</details>

<details>
<summary>세션이 새 세대로 넘어가는 경우</summary>

준비된 세션은 장치·inode·크기·나노초 수정/변경 시각·권한·실제 경로를 확인하고 파일 해시를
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
바뀜, 대상을 잃은 디렉터리 링크)는 다시 탐색하게 합니다. 탐색한 디렉터리 안에서 디렉터리가 아닌 대상을 가리키는 링크는 재검증할 때마다 다시
봅니다(`stat` 한 번). 파일 목록 조회는 매번 수행하며,
이는 준비 과정의 캐시이지 증분 그래프 분석이나 자동 빌드가 아닙니다.

한 세대 안에서는 분석 한계, `cartograph_check` 결과, `cartograph_impact`·`cartograph_affected`가 쓰는
테스트 생명주기와 이름·파일 색인을 한 번만 만들어 재사용합니다. 그래서 모든 응답은 그 세대에서 센
한계를 `session` 봉투와 같은 목록으로 싣고, 재검증 창 안에서 한 편집은 세션이 다시 검증하면(또는
`refresh: true` 직후) `index-staleness`로 나타납니다. 예외는 인덱스 스토어 자체의 수정 시각입니다.
입력 지문은 이 시각을 보지 않으므로, 세대 안에서 이 시각이 바뀌면(스토어 루트에 항목이 생기거나
재검증 창 안에서 다시 빌드한 경우) 응답이 한계를 다시 세어 다음 세대까지 봉투와 다를 수
있습니다(예: `index-staleness`나 `external-retentions-stale` 항목).

</details>

### `snapshot` — 분석 입력 저장

```bash
cartograph snapshot --revision before-change -o .cartograph/before.json
cartograph snapshot --runtime-contracts runtime-contracts.json -o .cartograph/before.json
```

그래프를 저장해 두면 `impact --before`가 변경 후 코드와 비교할 수 있습니다.

<details>
<summary>저장 내용, 크기 제한, 이전 버전 스냅샷</summary>

v2 스냅샷은 자동 런타임 사실과 캡처 시점의 신선도, 보강된 컴파일러 인덱스, 간선 선택, 측정한
한계, 외부 보존 근거와 선택적 런타임 계약 선언을 저장합니다. `--revision`은 사용자가 주는
라벨입니다. 생략하면 확인 가능한 깨끗한 Git HEAD를 기록하고, 커밋하지 않은 변경이 있거나 알 수 없으면 revision을
생략합니다. 선택 필드 `inputFingerprint`는 캡처한 소스·설정·인덱스의 내용 지문이며 캡처 전후
일관성을 검사합니다. 외부에서 전달한 Kit 컨텍스트(Core Data 근거 컨텍스트 포함)는 로드 세대를
확인할 수 없으므로 지문을 생략하고 입력 식별 한계를 남깁니다.
라벨이나 지문만으로 컴파일러가 같은 소스 바이트를 읽었다고 보장하지 않으며
인덱스 신선도 한계는 그대로 남습니다. 과거 소스 파일은 다시 읽지 않습니다.
스냅샷은 심볼 그래프와 JSON으로 고정되므로 `--level`, `--report-format`, `--strict`,
`--since`, `--baseline`을 거부합니다.

이전 v1 스냅샷도 읽을 수 있으며, 자동 런타임 근거가 없다는 한계를 알립니다.
기본 제한은 계속 128 MiB입니다. 큰 프로젝트는 `snapshot`과 `impact --before` 양쪽에
`--snapshot-max-mib 512`를 지정하세요(범위 1–1024 MiB). Git 도우미도 같은 옵션을
두 캡처와 비교에 전달합니다. MCP `cartograph_impact`는 `before`와 함께 `snapshotMaxMiB`를
받으며 범위와 기본값이 같습니다. 끝 줄바꿈을 포함한 압축하지 않은 JSON 파일 전체를 셉니다.
읽기는 한도+1 바이트에서 멈추고 초과·잘림·손상·압축 입력을 거부하며 자동 압축 해제는 하지 않습니다.
인코딩·디코딩은 여전히 JSON과 그래프를 메모리에 구성하므로 **RSS 제한이 아니라 파일 크기 예산**입니다.
한도를 높이면 파일 크기의 몇 배에 이르는 메모리가 필요할 수 있습니다. 라이브러리의 `decode(from:)`는
기본값을 유지하며 `decode(from:maximumBytes:)`와 `encoded(maximumBytes:)`로 같은 예산을 선택할 수 있습니다.
런타임 `expectedValue`는 저장하지 않습니다. 현재 런타임 계약이 삭제한
대상을 계속 요구한다면 과거 호출자가 확인되어도 그 계약 오류는 남습니다.

</details>

### `runtime` — 런타임 연결 발견과 실행 근거 수집

```bash
cartograph runtime discover
cartograph impact ScreenController --format json
```

컴파일러가 호출로 기록하지 않는 연결을 찾습니다. 셀렉터, target/action, 알림, KVC, Interface Builder,
Core Data가 대상입니다. `impact`는 확인한 연결을 자동으로 따라가고 나머지는 한계로 알립니다. 계약 파일은
필요 없습니다.

macOS 디버그 실행 파일이나 iOS 시뮬레이터 앱에서는 `runtime collect`로 실제로 실행된 것을 기록할 수 있습니다.

```bash
trace_dir="$(mktemp -d "${TMPDIR:-/tmp}/cartograph-trace.XXXXXX")"
cartograph runtime collect --executable .build/debug/MyApp --output "$trace_dir/runtime-trace.json" -- app-arguments
cartograph runtime discover --trace "$trace_dir/runtime-trace.json" --executable .build/debug/MyApp
cartograph impact ScreenController --trace "$trace_dir/runtime-trace.json" --executable .build/debug/MyApp --format json
```

실행한 경로와 계측한 API만 관측합니다. `collect`는 지정한 앱을 실행합니다. 앱을 다시 서명하지 않으며,
hardened 앱은 거부할 수 있습니다. 시뮬레이터 앱에는 `--simulator <UUID>`와 `--bundle-id`를 주고, 대화형 앱은
`--duration 30`으로 정해진 시간만 관측합니다. iOS 실기기는 지원하지 않습니다.

`runtime plan`과 `runtime check`는 직접 적은 시나리오 계약을 검사합니다. 지원하는 패턴과 거부 조건, 문서 형식은
[런타임 안내](docs/RUNTIME-CONTRACTS.md)를 보세요. 회귀 테스트 사례는
[알림과 셀렉터](Fixtures/RuntimeDiscoveryCorpus/README.md), [key path](Fixtures/RuntimeKeyPathCorpus/README.md),
[불변 레지스트리](Fixtures/RuntimeRegistryCorpus/README.md)로 나뉘어 있습니다.

<details>
<summary>자동 생성된 Core Data 클래스 (<code>runtime prepare-coredata</code>)</summary>

Core Data가 클래스를 자동으로 생성하는 엔티티는 현재 빌드에서 얻은 근거를 직접 만들어 주어야 합니다. 소스 모델,
리터럴 컨테이너 이름, 메인 앱 실행 파일, 생성된 클래스 파일과 모듈을 지정하세요.

```bash
cartograph runtime prepare-coredata --model Model.xcdatamodeld --container Store \
  --executable Build/MyApp.app/Contents/MacOS/MyApp \
  --generated-source Generated/Record+CoreDataClass.swift --module MyApp \
  -o .cartograph/coredata-build-evidence.json
cartograph runtime discover --coredata-build-evidence .cartograph/coredata-build-evidence.json
```

`coredata-build-evidence` v1 문서는 소스 모델, 선택한 버전, 현재 버전 표식, 메인 번들의 컴파일된 모델, 번들,
실행 파일, 생성 소스의 지문을 담습니다. 생성된 USR은 지정한 파일과 모듈에 속해야 하고, `/usr/bin/nm`으로 메인
실행 파일에서 Swift 메타데이터 심볼의 정의를 찾을 수 있어야 합니다. 동적으로 불러오는 프레임워크에만 있는 클래스는
링크 근거가 없어 지원하지 않습니다. 이 근거가 있으면 불변 지역 변수로 이어지는 `NSPersistentContainer(name:)` →
`viewContext` → 리터럴 `NSFetchRequest<NSManagedObject>` 경로의 fetch를 검증된 엔티티와 기본으로 포함되는 하위
엔티티에 연결합니다. 중간에 요청·엔티티·컨텍스트를 바꾸면 미해결로 남깁니다.

현재 빌드의 `impact`와 `snapshot`도 같은 옵션을 받으며, 스냅샷은 검증된 생성 소스를 과거 비교용으로 보존합니다.
`--trace`와 함께 쓸 수 없고, 기본 `query`·`dead` 그래프는 바꾸지 않습니다. MCP 서버는
`cartograph serve --coredata-build-evidence <path>`로 프로젝트 안의 JSON 하나를 고정할 수 있습니다. 클라이언트는 이
경로를 바꿀 수 없으며, `coreDataBuildEvidence` 메타데이터는 기본 세션과 따로 나갑니다.

</details>

<details>
<summary>실행 기록에 남는 것, 시뮬레이터 앱, 대화형 앱</summary>

`collect`는 설치된 Clang으로 로컬 수집기를 빌드한 뒤 지정한 실행 파일을 실행합니다. Foundation의
클래스·프로토콜·셀렉터 조회, `performSelector` 세 형태, 셀렉터 기반 알림 등록을 기록합니다. 앱의 인자나 반환값은
기록하지 않고, 앱의 표준 출력과 표준 오류는 표준 오류로 보냅니다. 자식 프로세스에서 난 이벤트는 제외합니다. 조회,
등록, 정상 반환한 호출은 서로 다른 근거입니다. 셀렉터를 만들었다고 메서드가 실행된 것은 아니며, 등록했다고 알림이
전달된 것도 아닙니다.

기록은 현재 소스·인덱스 입력과 실행 파일의 내용에 묶입니다. 주입 실패, 시간 초과, 앱 오류, 이벤트 유실이나 손상,
입력 변경이 있으면 부분 결과를 내고 종료 코드 2로 끝납니다. 앱을 다시 서명하거나 entitlement를 바꾸지 않습니다.
설치된 **iOS 15 이상 시뮬레이터 디버그 테스트 앱**에서도 수집할 수 있습니다.

```bash
trace_dir="$(mktemp -d "${TMPDIR:-/tmp}/cartograph-trace.XXXXXX")"
cartograph runtime collect --simulator <booted-device-UUID> --bundle-id <app-bundle-id> \
  --executable <matching-build/MyApp.app/MyApp> --output "$trace_dir/simulator-trace.json" -- test-arguments
```

기기 UUID는 직접 지정하며, 기기를 부팅하거나 앱을 설치하지는 않습니다. 이미 실행 중인 앱은 거부하고, 설치된 실행
파일이 `--executable`과 같은지 수집 전후에 확인합니다. 기본 종료 모드에서는 시나리오가 끝나면 `exit(0)`을 호출하는
테스트 앱을 쓰세요. 앱이 충돌해도 `simctl`은 성공을 알릴 수 있으므로, 앱의 종료 코드와 수집 로그의 정상 완료 기록이
모두 있어야 합니다. 대화형 앱의 강제 종료, `_exit`, 충돌, 시간 초과는 부분 결과가 됩니다. iOS 실기기와 임의 API
계측은 지원하지 않습니다.

대화형 디버그 앱에 `--duration 30`을 주면 수집기가 켜진 뒤 그 시간만큼 관측하고, 기록을 봉인한 다음 시작한 앱을
종료합니다. macOS와 시뮬레이터 모두 앱에 종료 호출을 넣을 필요가 없습니다. v2 기록은 `collectionComplete: false`를
유지하고 `evidenceComplete`와 `observationWindow`를 따로 알립니다. 봉인된 구간을 근거로 쓸 수 있다는 뜻이지 앱이나
시나리오가 성공했다는 뜻은 아닙니다. 조기 종료, 봉인 누락, 이벤트 유실, 입력 변경은 미완료로 남고, 봉인 뒤에 반환한
호출은 구간에 들어가지 않습니다. `--timeout`은 전체 수집 시간의 상한이라 duration보다 길어야 합니다. 다른 DYLD 주입
라이브러리가 있으면 이벤트를 놓칠 수 있어 거부합니다. 기록에는 실행 플랫폼, 프로세스 ID, 시뮬레이터라면 기기 UUID와
번들 ID도 남습니다. 근거는 `observedRuntime`에 따로 담기며, 다른 빌드의 `impact --before`와 섞을 수 없습니다.

</details>

### `dataflow` — 함수 경계를 넘는 값 흐름 추적

```bash
cartograph dataflow UserService.fetch
cartograph dataflow Worker.run --max-contexts 1024 --max-iterations 20000
cartograph dataflow 'Worker.run()' --call-depth 4
```

값이 함수 하나까지 어떻게 오는지 추적합니다. 인자, 반환, 콜백, `inout` 쓰기, 필드 별칭을 다룹니다. 항상 JSON으로
답하며, 증명할 수 없는 값은 미상으로 둡니다.

<details>
<summary>문맥, 예산, 지원하지 않는 코드</summary>

심볼 그래프와 `dependsOn` 간선의 의미는 그대로 두고, 요청한 함수 하나에 대해 크기를 제한한 값 그래프를 따로
만듭니다.
응답에는 호출 문맥 요약, 인자와 매개변수·반환과 호출 지점의 연결, 콜백, `inout` 쓰기, 필드
별칭이 담깁니다. 지원하지 않는 외부 호출이나 모호한 외부 선언을 건넌 값은 미상으로 남고,
오래된 선언과 문맥·반복·값·힙 예산으로 잘린 결과도 그렇게 표시됩니다. 함수를 찾지 못하면
명시적인 `notFound` 결과와 종료 코드 64를 내며, 알려진 진입 문맥이 없으면 입력과 외부
상태를 미상으로 둔 명시적인 요청 문맥을 만듭니다.

`selectedContexts`가 근거 그래프 안에서 요청한 함수의 문맥을 가리킵니다. 각 문맥에는 호출
전후의 메모리 효과가 담깁니다. 동적 class 디스패치, 가변 값 타입, 상속 초기화, 관찰자·매크로,
미해결 리터럴 타입은 미상으로 남깁니다. `bridges`는 소스 표현식의 모든 분석 문맥이 같은
문자열일 때만 계산된 이름을 사용합니다. 서로 다른 이름으로 호출한 래퍼는 bridge-facts
v1에서 동적으로 남습니다. [측정 범위와 비교](docs/scans/2026-09-value-flow-comparison.md)를
보세요.

기본값은 문맥 512개, 반복 10,000회, 노드당 값 32개, 힙 셀 10,000개, 호출 경로 깊이 2입니다. `--call-depth`는
1부터 8까지 받습니다. `--level`, `--since`, `--report-format`, `--strict`는 거부합니다.

</details>

### `routes` — 앱이 보내는 HTTP 요청 내보내기

```bash
cartograph routes                                        # 라이브러리 호출은 선언 없이
cartograph routes --wrappers http-wrappers.json          # 자체 래퍼까지, JSON을 표준 출력으로
cartograph routes --wrappers http-wrappers.json --include-tests --format text
```

요청마다 `route-call` 사실을 하나씩 내보내면 [isthmus](https://github.com/ictechgy/isthmus)가 서버 라우트와
OpenAPI operation에 맞춰 봅니다. 아래 라이브러리는 설정 없이 읽습니다.

| 라이브러리 | 선언 없이 읽는 것 |
|---|---|
| Foundation | `URL(string:)`, `URL(string:relativeTo:)`(base가 리터럴 URL이면 RFC 3986 병합), `appendingPathComponent`·`appending(path:)`·`appending(component:)`, 타입의 URL 상수, `httpMethod` 대입, `data(from:)`·`dataTask(with:)`·`dataTaskPublisher(for:)` |
| URLComponents | `.url`을 읽기 전 같은 블록에서 대입한 `scheme`·`host`·`port`·`path`·`percentEncodedPath`. 조건부 대입이나 `&components`가 있으면 URL을 읽지 않습니다 |
| Alamofire | `AF`·`Session.default`·`Session`으로 표기된 프로퍼티의 `request`·`download`·`streamRequest`·`upload(_:to:)`. 동사는 `method:` 또는 메서드 기본값(`upload`는 POST). `URLRequest(url:method:)`와 `request.method =`. `asURLRequest()`가 `path`를 base에 붙이는 `URLRequestConvertible` 라우터 |
| Moya | `TargetType`을 직접 또는 프로젝트 프로토콜을 거쳐 준수하는 타입. `baseURL`·`path`·`method` 분기로 enum case마다 사실 하나(프로토콜 익스텐션의 기본 구현 포함, `rawValue` 경로 포함) |

직접 만든 엔드포인트 타입이나 `send(path:method:)` 같은 도우미는 어느 인자가 경로인지
[`http-wrappers`](https://github.com/ictechgy/isthmus/blob/main/docs/HTTP-WRAPPERS.md) 파일에 선언하세요. 증명할 수
없는 경로는 추측하지 않고 `dynamic`으로 표시합니다.

<details>
<summary>자체 래퍼 선언하기 (<code>http-wrappers</code> v1·v2)</summary>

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
인코딩하므로 여러 세그먼트는 여러 항목으로 선언하세요. `scalar` 인자는 정확히 한 세그먼트이고, 모르는
값은 `{}`로 남깁니다. `array` 인자는 원소마다 한 세그먼트라 길이를 아는 리터럴·상수 배열만
펼칩니다. 길이를 모르면 `dynamic`입니다.
파일은 1 MiB, 선언은 suffix 32항목, 확장은 64세그먼트로 제한합니다.
기본 경로를 모르면 `dynamic`으로 두고, suffix를 확정하지 못한 호출은 한계로 셉니다.
v2를 아직 지원하지 않는 다른 언어 엔진에는 별도의 v1 설정을 쓰세요.
suffix가 없는 v2는 v1과 똑같이 동작합니다. 래퍼의 `service`로 어느 HTTP 서비스의 요청인지
구분할 수 있습니다.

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

</details>

<details>
<summary>오버로드와 생략한 인자를 해석하는 방법</summary>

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

</details>

<details>
<summary>래퍼의 경로가 <code>dynamic</code>이 되는 경우</summary>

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

</details>

<details>
<summary>동사, URL, 상수를 읽는 방법</summary>

인자는 레이블을 먼저, 위치를 다음으로 묶습니다. 동사 인자를 생략하면 `defaultMethod`, enum
case(암시적 멤버 `.get` 포함)는 `methodEnum`으로 바꾸고, 그 밖은 `methodDynamic`입니다. 동사와
경로를 정적으로 증명할 수 있는 `URLRequest`·`URLSession` 직접 요청도 읽습니다. 동사는 같은
본문의 `httpMethod` 대입에서 얻고, 대입 없이 함수 밖으로 나가거나 대입을 거치지 않았을 수 있는
요청은 `GET`으로 추측하지 않고 `methodDynamic`으로 둡니다. URL 이름은 가장 가까운 선언을 뜻하며,
쓰기 전에 바뀌었을 수 있는 URL은 `route-call-coverage:`로 셉니다. 경로는 언어 엔진들이 함께 쓰는 규칙과 적합성 벡터(`conformance/`에 포함)를
따릅니다. 세그먼트 전체 보간은 `{}`, query 꼬리와 증명된 query 접미 지역 변수는 떼고, 같은 파일
상수는 치환하며, `URL(string:relativeTo:)`는 `/x`를 root, `x`를 base로 봅니다. 그 밖은 증명된
`channelPrefix`와 함께 `dynamic`으로 남깁니다. userinfo·query·fragment·고엔트로피 세그먼트·웹훅
경로는 경로 문자열을 싣는 모든 필드에서 제거하거나 가립니다. `dynamic` 사실의 원문 식도 마찬가지입니다.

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

</details>

<details>
<summary>라이브러리 호출을 읽는 방법</summary>

규칙마다 라이브러리 소스를 따랐고, 로컬 서버가 실제로 받은 요청 줄과 대조했습니다
(`experiments/http-client-oracle`, macOS 26.7·Alamofire 5.12.2·Moya 15.0.3에서 요청 35건). 테스트가 매번 그
기록을 다시 대조합니다.

Foundation의 `appendingPathComponent`·`appending(path:)`·`URLComponents.path`는 디코드된 텍스트를
받아 `?`·`#`·`%`를 퍼센트 인코딩합니다. 그래서 Moya `path`가 `users/search?draft=1`이면
`/users/search%3Fdraft=1`로 전송되고 그대로 사실이 됩니다. isthmus에서 맞춰 보면 그 호출이 `/users/search`에 닿지
않는다는 것이 드러납니다. `/`를 담을 수 있는 값(`appending(path: path)`)은 세그먼트 하나로 추측하지 않고
증명된 `channelPrefix`와 함께 `dynamic`으로 둡니다. 라우터 사실은 **enum case**(구조체 타겟이면 타입)에
귀속합니다. 인덱스가 case 참조를 모두 기록하므로 isthmus trace의 역방향 순회가
`provider.request(.users)`와, case를 매개변수로 받는 함수의 호출자까지 닿습니다. `where`가 붙은 분기나 읽지 못한 분기의 case는 다른 분기의 경로를 빌리지 않고
`dynamic`입니다. `path`가 저장 프로퍼티인 구조체 타겟은 호출자가 값을 채우므로,
이니셜라이저를 `http-wrappers`에 선언하세요(선언 전까지 `http-wrapper-undeclared:`로 셉니다). 선언한 래퍼의
소유 타입인 라우터는 선언에 맡겨 같은 요청을 두 번 내지 않습니다. 프로젝트가
`Session`·`TargetType`·`URLRequestConvertible` 타입을 직접 선언했으면 이 규칙으로 읽지 않습니다.

</details>

<details>
<summary>테스트 소스, 서비스 이름, 읽지 못한 요청, USR</summary>

테스트 소스(프로젝트 상대 경로 기준 `Tests/`, `…Tests` 디렉터리, `…Tests.swift` 파일)는 읽지 않고
`sourceSets: {"tests": "excluded"}`를 선언합니다. `--include-tests`는 그것까지 읽고 사실에
`testSource`를 답니다. `--service`는 isthmus 귀속에 쓰는 문서의 서비스 이름입니다. 사실로 만들지
못한 것은 계약의 호출 측 접두사로 셉니다. 읽지 못한 요청 URL·요청 조립을 읽지 못한 라우터·모델링하지
않는 HTTP 클라이언트(APIKit·Get·Siesta·RxAlamofire·Apollo·AFNetworking)를 import한 파일은
`route-call-coverage:`, URL을 바꾸는 Moya endpoint 매핑·Alamofire 요청 어댑터는
`url-rewrite-interceptors:`, OpenAPI 생성 클라이언트 런타임을 import한 파일은
`generated-client-unscanned:`, 매개변수를
경로로 흘려보내는 함수는 `http-wrapper-undeclared:`, 선언과 맞는 심볼이나 호출이 없는 래퍼와 위에서
설명한 래퍼 호출은 `http-wrapper-unresolved:`, 알 수 없는 base 뒤의 상대 경로는
`ambiguous-base-join:`입니다. 호출에 대한 항목은 확인할 자리(`sites`: 프로젝트 상대 경로, 줄, 감싸는
선언. 최대 64개)로 끝납니다.
이 공백들에 가려진 경로가 어디까지인지 증명할 수 없으므로 `limitationScopes`를 싣지 않습니다. 계약에 따라
범위 없는 한계는 모든 선언에 적용됩니다.
`routes`에는 인덱스가 없어도 됩니다. 찾으면 USR을 붙이고, 없으면 `qualifiedName`만 실은 뒤
`missing-route-usrs:`로 이유를 알립니다. 인덱스 스토어 없음, 이 프로젝트의 선언이 없는 스토어, 맞는
선언이 여럿, 맞는 선언 없음, 다른 인자 레이블로 색인된 선언을 구분합니다. `--index-store`로 지정한 스토어에 프로젝트 선언이 하나도
없으면 다른 명령처럼 종료 코드 2로 실패합니다(`--allow-empty-index`면 이어 갑니다). 여러 모듈이 같은
파일을 컴파일하면 선언마다 모듈 수만큼 USR이 있습니다. 소스의 선언 이름과 같은 위치에 색인된 USR들
가운데 사전순 첫 값을 싣고 `route-usrs-multi-module:`에 모듈 이름을 적습니다. 그 위치에 색인된 USR이
없으면 이름이 같은 선언이 하나뿐이어도 그 USR을 붙이지 않고 맞는 선언 없음으로 셉니다. 어느 타깃도 켜지
않은 `#if` 안의 타입, 지역 함수, 빌드한 뒤 줄이 밀린 선언이 그렇습니다. 마지막 경우는 다시 빌드하면 붙습니다.
그 위치에 다른 인자 레이블로 색인된 함수나 이니셜라이저(소스는 `load(slug:)`인데 색인은 `load(id:)`)는
빌드했을 때의 선언입니다. 여러 모듈이 색인했어도 그 USR은 붙이지 않고, 다시 빌드하라는 말과 함께 따로 셉니다.
`bridges`가 거부하는 인자는 같은 이유로 거부합니다.

</details>

### `bridges` — 네이티브 브리지 정보 내보내기

```bash
cartograph bridges                       # bridge-facts JSON을 표준 출력으로
cartograph bridges --format text         # 사실마다 한 줄, 훑어보기용
cartograph bridges --target flutter      # 혼합 프로젝트에서 한 메커니즘만 분리
cartograph dead --external-retentions .isthmus/retentions.cartograph.json
```

Flutter 핸들러나 React Native 모듈은 Dart나 JavaScript가 문자열로 부르므로 Swift만 보면 미사용으로 보입니다.
`bridges`가 그 이름을 `bridge-facts`로 내보내면 isthmus가 반대편과 맞춰 보고, 그 결과를
`--external-retentions`로 다시 읽어 옵니다.

```console
$ cartograph dead --external-retentions .isthmus/retentions.cartograph.json --explain CameraPlugin
App.CameraPlugin is retained because its member App.init(messenger:) is called from another platform across a bridge, per the external retentions file.
  evidence: dart lib/camera.dart:42 invokes 'takePhoto' on channel 'com.example/camera'
```

`bridges`는 사실만 냅니다. 반대편에서 핸들러를 실제로 부르는지는 알지 못합니다.

<details>
<summary>출력 예시와 사실로 세는 기준</summary>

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

리터럴이 아닌
이름은 버리지 않고 원문 표현식과 `dynamic: true`로 남겨, 소비자가 조인하지 못한 수를 셀 수
있게 합니다. 상수는 한 단계만 따라갑니다(`static let name = "…"`을
`FlutterMethodChannel(name: Self.name)`에 쓰는 경우). 그보다 깊으면 `dynamic`입니다.
핸들러 클로저 밖의 `case "…"`는 `FlutterMethodCall`을 받는 함수 안에서만 세고, 파일에
채널이 정확히 하나일 때 그 채널에 붙고, 아니면 `null`입니다. 핸들러를 달지 않고 채널을
만들기만 한 것은 사실이 아닙니다. `limitations`에는 동적 이름의 수, 채널을 정하지 못했거나
추측한 핸들러의 수, USR이 없는 Swift 핸들러의 수(빌드한 뒤 편집한 Swift. 이름만 남은
ObjC 핸들러는 `objective-c-handlers`에서 셉니다), React Native 모듈로 가정한 `@objc(Name)`
클래스의 수, 이 형식이 다루지 않는 `FlutterEventChannel`과 Pigeon `BasicMessageChannel`의 수,
근거 파일로 보존할 수 없는 Objective-C 핸들러의 수, Flutter와 React Native가 섞인 프로젝트를
셉니다.

사실 위치는 프로젝트 상대 경로이고 `generatedAt`은 UTC 밀리초 형식입니다. 한 프로젝트에
여러 브리지 메커니즘이 있으면 isthmus에 넘기기 전에 `--target flutter` 또는
`--target react-native`로 문서를 분리합니다. target 문서는 제외한 사실 수를
`target-filter` 한계로 알립니다.

`generatedAt`은 문서를 추출한 시각이며, 소스를 고친 시각이나 인덱스를 만든 시각이 아닙니다. 공유 v1/v2 계약에는
가장 최근에 바뀐 소스의 시각을 담는 선택 필드 `sourceModifiedAt`도 있지만 Cartograph는 내지 않습니다. 어느
시각도 인덱스가 지금 소스와 맞는다는 증거는 아니므로, 문서를 합칠 때 신선도 근거와 한계를 함께 남기세요.
[Kartograph 0.12.0 이하](https://github.com/ictechgy/kartograph/blob/v0.12.0/index/src/main/kotlin/dev/kartograph/index/BridgeFactScanner.kt)는
`generatedAt`에 소스 수정 시각을 썼으므로, 두 문서의 시각 차이가 크다고 해서 빌드가 낡았다고 볼 수는 없습니다.

출력의 `project`는 루트의 POSIX `realpath`입니다. 심볼릭 링크를 해결해 `/tmp`와
`/private/tmp`가 생산자 사이에서 같은 프로젝트를 가리키게 합니다. 해결할 수 없는 루트는
오류입니다. 사실의 위치는 프로젝트 상대 경로를 유지합니다. 소비자는 여전히 `project` 문자열의
정확한 일치를 요구하며, 정규화가 서로 다른 플러그인이나 모노레포 루트를 합치지는 않습니다.

</details>

<details>
<summary>Swift 이름과 핸들러 범위를 해석하는 방법</summary>

선택 필드 `limitationScopes`의 각 항목은 `limitationIndex`와
정확한 `channels` 배열로 구성됩니다. 읽지 못한 코드에서 발견한 이름 목록이 아니라, 해당
공백 전체를 포함하는 상한입니다. 외부 객체·팩토리가 제공한 Swift 핸들러는 영향을 받는 등록
채널을 모두 알 때만 `opaque-handler-bodies` 범위를 좁힙니다. 하나라도 모르면 기존 전체
target 범위를 유지하며, 범위를 모르는 다른 공백을 덮어쓰지 않습니다. `call.method`를 읽을 수 없는
방식(딕셔너리 조회, 접두사 비교, `case let name where …` 분기, 도우미 호출)으로 비교하는 인라인 핸들러도
핸들러마다 한 번 같은 공백으로 셉니다. `Method(rawValue: call.method)`에 대한 `switch`는 `Method`가 같은 파일의
`String` 열거형이고 `init(rawValue:)`를 직접 선언하지 않았을 때 읽습니다. 핸들러가 받은 호출 인자만 보며, 다른 값의
`.method`는 세지 않습니다.

Swift 브리지 이름은 같은 파일의 불변 `let` 별칭과 괄호를 최대 64단계 따라가고, 양쪽이
풀리는 `+` 연결은 합쳐진 리터럴로(한쪽만 풀리면 풀린 쪽을 접두사로) 풉니다. `self.x = 인자`처럼
이니셜라이저 인자로만 채워지는 프로퍼티는 `Type(label:)` 호출 지점의 값으로 풀고,
`call`을 그대로 넘기는 한 홉 위임(`Task { await handleAsync(call, …) }`)은 등록 채널을 그대로
계승합니다. 가변 값, 값을 모르는 가림 선언, 다른 연산자·보간, 호출 지점 간 불일치, 다른
파일의 값은 dynamic으로 남깁니다.
[상수·Needle·스토리보드 측정 결과](docs/scans/2026-09-analysis-blindspots.md)에 지원 범위와 입력
공백을 정리했습니다.

최신 인덱스에 있는 소스에서 동적인 Swift 브리지 이름이 나오면 `bridges`는 범위를 제한한 함수 간 값 흐름
분석도 실행합니다. 모든 분석 문맥에서 정확히 같은 문자열이 나올 때만 이름을 적용하므로,
지원되는 인자·반환·콜백·메모리 경로는 함수 사이에서도 해석됩니다. 문맥 간 불일치, 미상 값,
미지원 구문, 오래된 소스와 예산 초과는 `dynamic`으로 남습니다.
[함수 간 분석 측정 결과](docs/scans/2026-09-interprocedural-flow.md)에 실행 값과 지원 범위를
비교했습니다.

</details>

<details>
<summary>Flutter 메시지와 Pigeon, Objective-C, Expo, React Native 이벤트</summary>

**Flutter 메시지와 Pigeon.** `cartograph bridges --messages --target flutter`는 Flutter `BasicMessageChannel`과 Pigeon
핸들러를 위한 bridge-facts v2 확장입니다. 없는 메서드를 지어내지 않고 `message-handle`
사실과 클로저 범위, 그 위치에서 실제 컴파일러 인덱스가 관찰한 호출·참조 심볼을 냅니다.
핸들러를 감싸는 setup 심볼은 모든 사실에 그대로 남깁니다. 범위나 인덱스 근거가 불완전하면
결과를 쓰는 쪽에서 setup 전체가 영향받는 것으로 봐야 합니다. 디스패치 후보는 인덱스의 실제
`overrides` 관계가 있을 때만 포함합니다. 현재 범위는 공개 `url_launcher_macos@3.2.2` 생성
Swift 소스로 검증했으며, 모든 Pigeon 형태를 지원한다는 뜻은 아닙니다.

**Objective-C Flutter 핸들러.** ObjC Flutter 스캔은 직접 채널 생성, 인라인 블록, 같은 파일의 registrar 위임과
`handleMethodCall:result:`를 지원합니다. 파일 범위의 불변 `NSString *const` 이름도 한 단계
풉니다. `isEqualToString:`이 참인 분기는 `sourceLanguage: "objective-c"` 사실이 되며 Swift
심볼을 지어내지 않습니다. Clang 인덱스에 선언이 유일하게 있으면 실제 `c:` USR을 싣고,
없거나 위치가 모호하면 구문의 정규화된 이름(`Plugin.handleMethodCall:result:`)만
싣습니다. Swift 사실과 같은 방식이며, USR은 추측하지
않습니다. 조건부 컴파일·매크로·
재대입·미지원 위임은 불확실하게 남기고, 리터럴 일부를 읽었어도 일반 `objective-c-sources`
공백은 좁히지 않습니다. [스캔 측정 결과](docs/scans/2026-09-objc-flutter.md)에 관측 범위를
기록했습니다.

보존 정보를 내보내려면 isthmus 0.8.0 이상이 필요합니다. 연결된 Objective-C 핸들러에 실제 Clang USR이 없으면
일부만 담은 문서를 내지 않고 종료 코드 2로 실패합니다. Swift 핸들러의 심볼이 없을 때도 실패합니다. 옛 문서의
`omittedObjectiveCHandlers`는 한계로 계속 읽습니다.

**Expo Modules.** `--target react-native`에서 Expo Modules의 이름 사실(`module-export`, `component-export`)에는
`mechanism: "expo"`가 붙습니다. 이 필드가 없으면 기본 React Native입니다. `import ExpoModulesCore`가 있는 파일에서
`definition()` 빌더(`Name`, `View`, `Function`/`AsyncFunction` 등)나 `@ExpoModule`/`@JS` 매크로로 `Module` 하위
클래스를 알아봅니다. 모듈 이름은 Expo 규칙대로 `Name(...)`이나 매크로 인자를 쓰고, 없으면 클래스 이름을 씁니다.
`View` 정의는 모듈 이름으로 컴포넌트를 내보내며, `requireNativeViewManager(moduleName)`이 찾는 이름이 이것입니다.
교환 계약에 따라 `method-handle` 사실에는 `mechanism`을 붙이지 않습니다. 모듈에 `View`가 여럿이면 첫 번째만
나타냅니다. 나머지는 `requireNativeViewManager(module, viewName)`으로만 닿으며 별도 사실로 내지 않습니다.

**React Native 이벤트.** `cartograph bridges --rn-events`는 React를 import한 직접 `RCTEventEmitter` 하위 타입의
`sendEvent(withName:body:)`를 별도 v2 `react-native-event` 문서로 냅니다. isthmus 0.8.0 이상의
`extract-js --events`와 조인합니다. 동적 이름은 그대로 남기며 ObjC 이벤트·Expo
모듈별 이벤트·래퍼·간접 상속은 해석하지 않습니다. Swift/ObjC 기본 브리지 출력과 별도 실행합니다.

</details>

<details>
<summary>isthmus가 돌려준 보존 정보 쓰기</summary>

isthmus는 호출자를 찾은 Swift 선언마다 USR과 근거를 담아 `external-retentions`를 돌려줍니다.
`--external-retentions <경로>`(또는 설정의 `external_retentions_path`)는 각각을 이유가
`externalBridge`인 보존 루트로 만들고, `--explain`은 파일을 가리키는 대신 근거를 문장으로
인용합니다.

반대쪽에서 여러 위치로 부르면 근거의 `callers`에 전체 호출 위치를(생산자 상한을 넘은 만큼은
`callersOmitted`으로) 싣고 `--explain`은 이를 나열하되, 문장을 짧게 유지하려고 남은 수를
`+N more`로만 적습니다. 호출이 하나뿐인 문서는 기존과 같은 문장을 냅니다.

지정했는데 없는 파일은 조용히 넘어가지 않고 도구 실패(종료 코드 2)입니다. 파일을 준 사람은
그것이 반영되기를 기대합니다. `query`는 `limitations`에 파일의 출처와, 인덱스의 어느 선언과도
맞지 않는 근거의 수를 싣습니다. 이름을 바꾼 핸들러는 버그가 되기 전에 거기서 먼저 드러납니다.

파일에 담긴 상류 출처(선택)는 분석과 스냅샷에 그대로 남으며, 이미 연결된 보존을 취소하지 않습니다. 파일은
16 MiB까지이고, 잘못되었거나 한도를 넘은 입력은 실패합니다. 라이브러리로 쓸 때는
`ExternalRetentionStore.load(from:)`로 읽어야 합니다. 형식 규칙은 [변경 기록의 0.26.0](CHANGELOG.md)에 있습니다.

</details>

### `schema` — 데이터베이스 테이블 참조 내보내기

```bash
cartograph schema                        # persistence bridge-facts JSON을 표준 출력으로
cartograph schema --format text          # 사실마다 한 줄, 훑어보기용
```

SQL 문자열과 데이터베이스 라이브러리 호출에 나오는 테이블 이름을 내보내면 isthmus가 실제 카탈로그와 비교합니다.
sqlite3 C API, GRDB, SQLite.swift, Fluent, 대문자 SQL 리터럴을 읽습니다. Core Data, SwiftData, Realm 등은 읽지
않고 `limitations`에 개수만 남깁니다.

<details>
<summary>읽는 대상과 SQL 해석 규칙</summary>

`sqlite3_prepare_v2(db, "DELETE FROM sessions …")`를 실행하는 Swift 파일은 컴파일러 인덱스가
모르는 테이블을 참조합니다. 그 이름은 문자열 리터럴 안에만 있습니다. `schema`는 소스에서 그
리터럴을 읽어 `target: "persistence"`인 `relation-use` 사실로 같은 `bridge-facts` 교환 형식에
담습니다. 그러면 [isthmus](https://github.com/ictechgy/isthmus)가 schemagraph가 라이브 카탈로그에서 낸 `relation-decl`
사실과 조인해, 삭제된 테이블을 참조하는 코드나 아무 코드도 쓰지 않는 테이블을
찾아냅니다.

파일이 해당 라이브러리를 import할 때만 다음을 읽습니다. sqlite3 C API 인자, GRDB `sql:` 인자·`Table(…)`·
`static let/var databaseTableName`, SQLite.swift `Table`/`prepare`/`run`, Fluent
`schema`/`query(_:)`·`static let schema`, 그리고 import와 관계없이 대문자로 쓴 SQL 리터럴입니다.
Core Data·SwiftData·Realm과 나머지 DB 프레임워크는 읽지 않고 `limitations`에 발견한 수만
남깁니다. 엔티티 이름은 SQL 카탈로그의 관계가 아니어서, 사실로 내보내면 있지도 않은 선언을
찾는 진단이 됩니다. SQL이나 테이블로 쓴 이름은 상속한 멤버를 포함해 가장 가까운 선언으로, `let`만 거쳐
풉니다. 부모 타입이 다른 파일에 있으면 그 이름은 `dynamic`입니다. 리터럴이 아닌 SQL 인자와 정적으로 풀 수 없는 관계 이름은 문서에 `dynamic`
표식으로 남겨, 조인이 보지 못한 것을 셀 수 있게 합니다.

SQL 텍스트는 토큰 단위로 읽으며, 언어 엔진들이 isthmus 계약으로 공유하는 관계 이름 규칙을
따릅니다. 함수 인자 안의 `FROM`(`EXTRACT(YEAR FROM created_at)`·
`TRIM(BOTH ' ' FROM name)`·`SUBSTRING(name FROM 2)`. 그 안의 하위 질의는 그대로 셉니다),
`;`로 나뉜 같은 문장의 CTE 이름인 한정자 없는 이름(비인용 이름은 대소문자 없이, 인용 이름은 쓴
그대로 비교합니다), `IS [NOT] DISTINCT FROM`의 피연산자는 관계가 아닙니다. `relation-use`
사실이 되지 않고 `unjoined-dynamic-relations`에도 세지 않습니다. CTE 규칙은 문장 단위라 테이블과
이름이 같은 CTE는 그 테이블도 가립니다. `WITH users AS (SELECT * FROM users …)`는 본문이 읽는
실제 `users`도 내지 않습니다.

`bridges`처럼 가능하면 감싸는 선언에 인덱스의 USR을 붙입니다. 그래야 isthmus의 보존 정보가 테이블을 쓰는 함수를
가리킬 수 있습니다. 파일 최상위의 사실에는 심볼이 없습니다. 이 문서는 발견 목록이 아니라 경계 전체를 내보낸
것이므로 `bridges`와 같은 이유로 `--since`, `--level`, `--report-format`, `--strict`를 거부합니다.

</details>

## 설정

설정은 프로젝트 루트의 `.cartograph.yml`에 둡니다. `cartograph init`으로 주석이 달린 템플릿을 만드세요. 명령줄
옵션이 파일보다 우선하며, 모르는 키는 오류가 아니라 경고로 알립니다.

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

<details>
<summary>레벨과 상대 경로</summary>

`level` 키는 `graph`, `cycles`, `metrics`, `rules`만 읽습니다. `dead`와 `query`는 항상 심볼 레벨에서 동작하고,
`dataflow`는 자체 값 그래프를 씁니다.

파일에 적은 상대 경로(`index_store_path`, `derived_data_path`, `baseline_path`,
`external_retentions_path`)는 명령을 어디서 실행하든 프로젝트 루트 기준입니다. 그래서 모노레포
루트에서 `cartograph check --project ios`를 돌리면 `derived_data_path: DerivedData`는
`ios/DerivedData`입니다. 같은 경로를 커맨드라인으로 주면(`--index-store`, `--derived-data`,
`--baseline`, `--external-retentions`) 현재 디렉터리 기준입니다.

</details>

## 보존 규칙

런타임에만 쓰여 컴파일러 인덱스에 보이지 않는 코드가 있습니다. 셀렉터, 자동 합성된 `Codable`, Interface Builder
연결이 그렇습니다. 보존 규칙은 이런 코드를 남겨 두고, `dead --explain`은 어느 규칙이 적용됐는지 알려 줍니다.
확실하지 않으면 남겨 둡니다.

라이브러리라면 `retain_public`을 켜세요. 기본값은 꺼짐이라, 저장소 안에서 부르는 곳이 없는 공개 API는 미사용으로
나옵니다.

<details>
<summary>남겨 두는 코드와 이유 전체</summary>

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

</details>

<details>
<summary>규칙의 동작: 기본값, enum, 프로토콜 준수</summary>

컴파일에 필요한 선언과 런타임 사용은 별개입니다. 컴파일러가 관측한 매크로 참조는 적용된
소유 타입이 도달 불가능해도 매크로를 보존합니다. 마찬가지로 소스에 남은 어노테이션은
프로퍼티 래퍼·결과 빌더와 규약 멤버를 컴파일에 요구할 수 있습니다. 이 선언을 보존한다고 해서
어노테이션을 쓴 소유자가 런타임에 닿는다는 뜻은 아닙니다. 도달 불가능한 소유자를
제거하는 것과 그 소스가 요구하는 선언만 제거하는 것은 다른 변경이며, `unreachable`은
삭제 권고가 아닙니다.

**`retain_objc_accessible`은 기본으로 켜져 있습니다.** `@objc` 코드를 남겨 혼합 언어 UIKit 프로젝트의 오탐을
줄입니다. Periphery의 기본값은 꺼짐이었습니다.

**`retain_equatable_properties`와 `retain_hashable_properties`도 기본값으로 켜져 있습니다.**
Periphery의 기본값은 둘 다 꺼짐이었습니다. 합성된 `==`나 `hash(into:)`만 읽는 저장 프로퍼티는 인덱스에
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

프로토콜 요구사항은 오버라이드 관계를 거꾸로 따라가며 처리합니다. 요구사항이 호출되면 그 구현에도 모두 닿는
것으로 봅니다. 단, 구현을 가진 타입 자체에 닿을 수 있을 때만입니다. 그래서 한 번도 만들지 않는 타입이 자신이
부르는 코드를 되살리지 않습니다.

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

</details>

### 알려진 한계

- **컴파일된 코드만 봅니다.** 빌드하지 않은 `#if` 분기는 보이지 않고, 편집한 내용은 다음 빌드부터 반영됩니다.
- **런타임 디스패치는 일부만 보입니다.** Objective-C 메시지 전달과 동적 이름은 완전히 해석하지 못합니다.
- **다른 언어의 호출자는** isthmus로 연결하기 전까지 알 수 없습니다.
- **Interface Builder 아웃렛은** 연결 여부와 관계없이 모두 남겨 둡니다.
- **`query`와 `impact`에서는 대입도 사용으로 봅니다.** `dead`가 `assign-only`로 경고하는 프로퍼티도 마찬가지입니다.
- **프로젝트 루트 밖으로 나가는 디렉터리 링크는 따라가지 않습니다.**

실행할 때마다 그 프로젝트에서 실제로 발견한 빈틈을 `limitations`에 적습니다.

<details>
<summary>지역 함수, 신선도, 프리뷰, Objective-C</summary>

- **지역 함수 구분에는 소스와 인덱스 근거가 필요합니다.** 신선한 소스에서 함수·메서드·
  이니셜라이저·디이니셜라이저의 정확한 인덱스 소유자와, 모호하지 않은 지역 호출 또는 함수
  값 참조 사슬을 확인하면 지역 함수를 복원합니다. `query`·`impact`의 직접 소비자는 지역
  함수가 되고 바깥 함수는 실제 전이 깊이로 표시됩니다. 익명 클로저는 가장 가까운 이름 있는
  소유자에 남습니다. 기존 `usr` 필드의 `cartograph:local-function:`은 컴파일러 USR이 아닌
  Cartograph 합성 키이며 그대로 다시 질의할 수 있습니다. 지역 선언의 줄·열이 바뀌면 이 키도
  바뀝니다. 호출되지 않거나 재귀만 있는 지역 함수, 이름 가림·오버로드, 지원 밖 매크로·조건부
  컴파일, 낡거나 시각을 모르는 파일은 바깥 인덱스 소유자로 남기고 실제 개수를
  `local-function-projection`으로 알립니다. 이런 경우 정확한 소유자는 소스에서 확인해야
  합니다. 프로퍼티·서브스크립트 접근자는 구분하지 않으며, 호출·일반 참조·포함 관계를 제외한
  사용자 간선 필터에서는 구분을 끕니다. 기본 타입·파일·모듈 그래프는 그대로이고, 심볼
  그래프에는 복원된 지역 함수 사이의 실제 재귀 관계가 나타날 수 있습니다.

- **파일이 신선하다고 모든 빌드 구성을 확인한 것은 아닙니다.** 한 파일을 담은 유닛 중 가장 오래된 시각을 보므로
  일부 타깃만 다시 빌드한 경우를 알아챕니다. 하지만 인덱스에 들어온 적이 없는 구성은 알 수 없습니다. 옛 유닛이
  남아 있으면 인덱스를 새로 만들 때까지 경고가 계속될 수 있습니다. 가장 오래된 시각이 없는 옛 스냅샷은 여러
  타깃의 신선도를 증명하지 못합니다.

- **`#Preview` 매크로 본문.** `#Preview` 안에서만 쓰이는 타입은 매크로 확장 시 컴파일러가
  참조를 남긴 경우에만 보존됩니다. `PreviewProvider` 준수는 직접 인식하지만 `#Preview` 매크로는
  그렇지 않습니다.
- **Interface Builder 연결을 개별로 대조하지 않습니다.** `retain_interface_builder`가 켜져
  있으면 실제 연결 여부와 무관하게 모든 `@IBOutlet`·`@IBAction`을 보존하므로, 연결이 끊긴
  아웃렛은 보고되지 않습니다. 커스텀 클래스는 이름으로 대조합니다.
- **Objective-C는 컴파일된 Clang 인덱스로 분석합니다.** `.m`/`.mm`
  구현의 선언과 참조를 그래프에 넣고, 실제 `c:` USR의 외부 보존을 적용합니다.
  헤더 자체를 별도 스캔하거나 동적 메시지 전달을 완전히 해석하지는 않습니다.
  `retain_objc_accessible`의 보수적 기본값은 유지합니다. 인덱스가 없는 소스는 여전히 공백입니다.
- **그래프에서는 대입도 사용으로 셉니다.** `dead`는 인덱스가 남기는 read/write 역할로
  대입만 되는 프로퍼티를 `assign-only` 경고로 보고합니다(`dead` 절 참고). 하지만 그래프의
  참조 간선은 한 종류뿐이라 `counter.neverRead = 1`만 있어도 `bump()`는 `neverRead`의
  사용처가 됩니다. `query`는 `reachable`이라고 답하고 `impact`와 `graph`에도 그 간선이
  보입니다. 경고와 이 답들이 일치하리라 기대하지 말고 함께 읽으세요.

</details>

<details>
<summary>신뢰할 수 없는 저장소의 <code>.git</code></summary>

`--since`(이 옵션을 받는 모든 명령)와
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
실행됩니다. git의 SECURITY 문서도 공격자가 `.git` 전체를 통제하면 어떤 git 명령도 안전하지
않다고 하므로, 의심스러우면 `git clone --no-local` 사본을 분석하세요. 그 밖에 사용자 전역 git 설정은
신뢰합니다. fetch 거부는 git 2.45 이상이나 이전 버전대의 2024년 5월 보안 릴리스(2.39.4,
2.44.1 등)가 지원합니다. 그보다 오래된 git은 이 설정을 무시하고 객체를 받아 옵니다.

</details>

<details>
<summary>프로젝트 루트 밖을 가리키는 디렉터리 링크</summary>

대상이 프로젝트 루트 밖으로
풀리는 디렉터리 심볼릭 링크(`Sources/App/vendor -> ../shared`, `-> /`)는 프로젝트를 걷는 모든
탐색이 건너뜁니다. 링크 너머의 소스·헤더·Interface Builder 문서는 읽지 않으므로 `dead`·`query`·
`impact`·`check`·`routes`·`bridges`·`schema`·`dataflow`에 그 사실이 없고, 거기서만 호출되는
선언은 도달할 수 없다고 보고될 수 있습니다. `limitations`를 싣는 답은 제외 범위 밖의 그런 링크
수와 프로젝트 상대 경로를 `symlinked-directories-outside-root`로 알립니다. cartograph는 이 한계를
사라진 소스처럼 다룹니다. `impact --format language-traversal`은 `bound` 디스패치를 증명하지 않고
`affected --format xcodebuild`는 선택자를 내지 않습니다. 반면 isthmus는 이 접두사를 분석 공백으로
읽지 않으므로 저장소에 심은 링크로 isthmus 검사의 심각도를 낮출 수 없습니다. 이렇게 연결한 공유
코드까지 분석하려면 둘을 모두 품은 디렉터리를 `--project`로 주세요. 루트 안에 머무는 링크는
따라가고, 파일 링크는 대상이 어디든 읽습니다.

</details>

<details>
<summary>워크스페이스, 로컬 패키지, 무시·생성된 소스</summary>

워크스페이스 스킴과 관련 로컬 패키지 타깃을 모두 빌드한 뒤 그 빌드의 인덱스를
`--index-store`로 지정하세요. 자동 선택은 타깃 범위가 아니라 store/unit 디렉터리의 최근
시각으로 고르며, 후보가 여러 개면 선택 경로·후보 수·규칙을 결과에 남깁니다.
`unindexed-sources`, 삭제·오래된 경로와 알고 있는 로컬 타깃을 확인한 뒤에 호출자가 없다고
판단하세요. SDK·바이너리 의존성에 로컬 소스 유닛이 없는 것은 정상일 수 있습니다.
PBXSourcesBuildPhase와 SwiftPM 타깃 소속 전체를 재구성하지는 못하므로, 범위가 불명확하면
좁힌 `xcodebuild` 선택을 거부합니다. 선택자를 검증할 수 없으면 테스트 전체를 실행하세요.

표준 로컬 SwiftPM `.../index/store`는 같은 빌드 구성의 인접 `description.json`만 최대 8 MiB까지
읽으며 `Package.swift`를 실행하지 않습니다. 명령이 선택한 인덱스와 실제로 있는 로컬 Swift 소스를 적은
경우에만, `build-module-coverage`가 소스의 유닛 시각을 찾지 못한 모듈 이름을 알립니다.
제외한 소스, 서로 어긋나는 명령 소속, 오래된 메타데이터, 지원하지 않는 입력은 구분합니다. 빌드 메타데이터와
비교한 결과일 뿐, 현재 타깃 소속이나 정의 범위, 빌드 신선도를 증명하지는 않습니다. 로컬 소스가 없는 SDK·바이너리는
누락으로 보지 않으며, Xcode 스토어와 컴파일러 `out` 경로에는 이 검사가 없습니다.
이 파일이 바뀌면 세션도 새로 읽지만, 경고가 없다고 모든 소스를 확인했다는 뜻은 아닙니다.

Git이 무시하는 미추적 소스와 중첩 저장소는 탐색에서 제외합니다. 추적 중인 파일은 무시 규칙에 걸려도
포함합니다. 제외 경고가 없어졌다고 빌드 범위가 완전해진 것은 아닙니다. Git이 저장소 목록을 내지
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
생성된 DI 파일은 호출 관계를
 연결하므로 역할을 검토한 뒤 `retention.retained_files: ["Sources/Generated/**"]`로
선언을 보존하고 간선을 유지할 수 있습니다. 생성물처럼 보이는 이름이나 사람이 관리하는
디자인 토큰 파일이라고 자동으로 숨기지 않습니다.

직접 지정한 macOS Swift 워크스페이스는 [v3 캡처](docs/XCODE-AFFECTED-SCOPE.md#explicit-multi-project-workspace-receipt-v3)로
최대 32개 프로젝트와 16개 유한 로컬 패키지, 프로젝트 간 타깃·제품 식별 정보와 실제
컴파일·레코드·링크 근거를 대조합니다. 워크스페이스 루트 안의 공유 패키지와 프로젝트당 여러 패키지
의존성도 근거를 연결합니다. `Scripts/cartograph-xcode-scope.py --workspace Example.xcworkspace`로
캡처하고 같은 `--target-scope`와 인덱스 경로를 쓰세요. 제외 경로 경고와 불명확한 범위의
선택 거부는 그대로 적용됩니다. 모든 워크스페이스나 iOS·UI 테스트를 지원한다는 뜻은 아닙니다.

iOS 시뮬레이터용 target-scope v4는 범위를 제한한 개발 단계 기능입니다.
[지원 범위와 아직 검증하지 못한 부분](docs/XCODE-AFFECTED-SCOPE.md#ios-simulator-v4-development-draft)을 보세요.

</details>

## CI

```yaml
- run: swift build
- run: cartograph check --strict --report-format github-actions
```

종료 코드로 "코드에 문제가 있음"과 "도구가 실행되지 못함"을 구분합니다.

| 코드 | 의미 |
|---|---|
| `0` | 정상 |
| `1` | `--strict` 상태에서 문제 발견, 또는 설정한 임계값 초과 |
| `2` | 도구 실패 — 인덱스 스토어 없음, 인덱스가 이 프로젝트를 하나도 모름, 읽기 실패, 설정 오류 |
| `64` | 사용 오류 — 알 수 없는 옵션·하위 명령·값, 명령이 받을 수 없는 플래그 조합 |

SwiftPM 플러그인에서는 0인지 아닌지만 알 수 있습니다. 스크립트에서 코드를 구분해야 하면 바이너리나 공식 액션을
쓰세요.

### 공식 액션

릴리스 바이너리를 내려받아 인덱스를 만들고, 게이트 하나를 돌린 뒤 SARIF 보고서를 code scanning에 올리는 컴포지트
액션입니다. [Marketplace](https://github.com/marketplace/actions/cartograph-swift-analysis?version=action-v1.0.0)에
있습니다.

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
          version: 0.32.0
          args: --since ${{ github.event.pull_request.base.sha || github.event.before }}
```

`action-v1.0.0`은 액션의 버전이고 `version: 0.32.0`은 CLI 바이너리의 버전입니다. 항상 같은 환경에서 돌리려면 둘
다 고정하세요.

**`action-v1.0.0`은 내려받은 바이너리를 검증하지 않습니다.** `sha256` 입력도 없고, `args`는 셸의 단어 분할과 글롭
확장을 그대로 거칩니다. 아래 입력 표와 검사는 `main`에 있는 액션 기준입니다.

<details>
<summary>입력과 출력</summary>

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

</details>

<details>
<summary>다운로드 검사, <code>args</code>, 태그 고르기</summary>

내려받은 압축 파일은 GitHub가 릴리스 자산에 기록한 SHA-256 해시와 대조하고, 그중 `cartograph`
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

`@main`은 개발 브랜치를 따릅니다. Marketplace의 기본값 "Use latest version"은 저장소의 최신 CLI 릴리스를
가리키므로, 액션 릴리스를 쓰려면 `action-v1.0.0`을 고르세요. 액션은 예상하지 못한 종료 코드와 빠진 보고서를
실패로 처리하고, 이전 실행이 남긴 보고서는 올리지 않습니다. [통합 워크플로](.github/workflows/action-sarif.yml)는
실제 코퍼스의 발견을 올리며, [검증 기록](docs/ACTION-CORPUS-CACHE.md)은 로컬 검사와 GitHub에서 확인한 결과를
구분합니다.

</details>

<details>
<summary>액션 없이 SARIF 올리기</summary>

```yaml
- run: cartograph dead --report-format sarif -o cartograph.sarif
- uses: github/codeql-action/upload-sarif@v4
  with:
    sarif_file: cartograph.sarif
```

</details>

### GitLab CI/CD 컴포넌트

[GitLab Catalog의 Cartograph CI](https://gitlab.com/explore/catalog/ictechgy/cartograph-ci)는
macOS 러너에서 같은 분석기를 실행하고 Code Quality 진단과 원본 보고서를 함께 올립니다.

```yaml
include:
  - component: gitlab.com/ictechgy/cartograph-ci/cartograph@1.0.0
    inputs:
      runner-tags: [macos]
```

러너는 프로젝트에서 이미 쓸 수 있어야 하며, 컴포넌트가 만들어 주지는 않습니다. 기본 CLI는 압축 파일 체크섬과
함께 `0.20.0`으로 고정되어 있습니다. 빌드 입력, 보고 전용 모드, 분석 한계, GitLab 보고서 화면은
[컴포넌트 안내](https://gitlab.com/ictechgy/cartograph-ci/-/blob/1.0.0/README.md)를 보세요.

## 아키텍처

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

IndexStoreDB를 아는 모듈은 `CartographIndexStore`뿐이라, 분석은 직접 만든 스냅샷으로 테스트합니다. CI는 라인
커버리지 90%를 강제합니다.

### 라이브러리로 쓰기

`CartographKit`은 공개 라이브러리 제품입니다. 질의 API는 텍스트가 아니라 값을 돌려줍니다.

```swift
import CartographKit

let service = CartographService(configuration: configuration)
let context = try service.loadContext()          // 인덱스를 한 번만 읽는다

let (graph, cycles) = service.cycles(in: context)
let (_, unused) = service.unusedCode(in: context)
let (_, metrics, _) = service.metrics(in: context)
```

<details>
<summary>명령 API, 비동기 로딩, macOS 14</summary>

베이스라인·임계값·출력 형식은 CI 정책이라 별도의 명령 API(`detectCycles()`,
`detectUnusedCode()` 등)에 있습니다. 프로그램에서 호출하는 쪽이 표를 파싱할 일은 없습니다.

비동기 코드에서는 `try await IndexStoreProvider(configuration: indexConfiguration).loadSnapshotAsync()`를 쓰면
디스크·DB 작업이 Swift cooperative executor를 막지 않습니다. 동기 `loadSnapshot()`도 그대로 쓸 수 있습니다.
macOS 15 이상에서는 라이브러리 로더가 전용 task executor를 씁니다. macOS 14의 Swift task에서는 동기 API로 막지 말고
비동기 API를 부르세요.

- **시간 제한.** 라이브러리와 스토어를 여는 단계는 30초까지 기다리고, 넘으면 부분 스냅샷 없이 실패합니다.
  database 모드의 초기화와 전체 레코드 읽기에는 이 제한이 적용되지 않습니다.
- **대기열.** 여는 작업은 공유 직렬 대기열에서 돌아가므로, 하나가 멈추면 뒤의 요청도 늦어지거나 시간을 넘길 수
  있습니다. 대기열을 강제로 초기화하지는 않습니다.
- **취소.** 취소는 읽기가 끝난 뒤 전달되며, 실행 중인 C 작업을 중단하지 않습니다.

최소 지원 버전은 macOS 14입니다. 최신 러너에서 통과했다고 macOS 14에서의 동작까지 확인된 것은 아닙니다.

</details>

<details>
<summary>0.28·0.29 소스 마이그레이션</summary>

라이브러리를 쓰는 코드는 다시 빌드하세요. 일반 호출의 기본 인자는 그대로지만, 이니셜라이저나 함수를 값으로 담아
둔 코드는 타입을 고쳐야 할 수 있습니다. 전체 범위는 [변경 기록](CHANGELOG.md)에 있습니다.

- **0.29:** 스냅샷 v2에 선택 필드 `inputFingerprint`가, impact v1에 선택 필드 `input`이 생겼습니다. 옛 스냅샷의
  지문은 미상으로 남고, 옛 디코더는 새 필드를 잃을 수 있습니다. 직접 만든 `AnalysisContext`에는 지문이 없습니다.
  스냅샷 v1·v2는 계속 읽을 수 있습니다. MCP 응답을 가공할 때는 `before`/`current` 비교 전체와 세션 메타데이터를
  남기세요.
- **0.28:** 선택 필드 `IndexedSymbol.compilerUnitTest`가 컴파일러가 확인한 테스트와 구문으로 추정한 테스트를
  구분합니다. `false`가 테스트가 아니라는 증거는 아닙니다. 그래프만 받는 `XCTestIdentifier.identifier`는 이제
  `nil`을 돌려주므로, 같은 스냅샷의 `XCTestIdentityFacts`를 넘기세요. 이 정보는 프레임워크 기준의 식별이며 테스트
  타깃 소속을 뜻하지 않습니다.

어느 필드도 테스트를 건너뛰어도 된다는 근거가 아닙니다.

</details>

## 더 읽을 문서

| 주제 | 문서 |
|---|---|
| 릴리스별 변경 사항 | [CHANGELOG.md](CHANGELOG.md) |
| query의 근거 필드 | [QUERY-EVIDENCE.md](docs/QUERY-EVIDENCE.md) |
| target 범위, `dead --file-summary`, `--generated-suggestions`, `--limitations summary` | [FOLLOWUP-REVIEW.md](docs/FOLLOWUP-REVIEW.md) |
| Xcode 테스트 범위 캡처 | [XCODE-AFFECTED-SCOPE.md](docs/XCODE-AFFECTED-SCOPE.md) |
| enum case 추가 검토 | [ENUM-CHANGE-REVIEW.md](docs/ENUM-CHANGE-REVIEW.md) |
| 런타임 발견과 계약 | [RUNTIME-CONTRACTS.md](docs/RUNTIME-CONTRACTS.md) |
| 수정 검증과 복구 | [FIX-VERIFICATION.md](docs/FIX-VERIFICATION.md) |
| 프로젝트를 검증하고 측정하는 방법 | [워크플로 검증](docs/WORKFLOW-VALIDATION.md), [IndexStoreDB 비교](docs/evaluation/indexstore-cli-benchmark.md) |

## Periphery를 쓰고 있었다면

[Periphery](https://github.com/peripheryapp/periphery)는 Swift에서 가장 뛰어난 미사용 코드 탐지기였습니다. 오픈
소스 저장소는 보관 처리됐고, 개발은 별도의 [상용 제품](https://periphery.pro)으로 이어지고 있습니다. Cartograph는
포크가 아닙니다. Periphery가 쌓은 지식을 바탕으로 보존 규칙을 만들었고, "무엇이 쓰이지 않나" 말고도 여러 질문에
답합니다.

<details>
<summary>보관된 오픈 소스 버전과 비교</summary>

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
| 이 코드가 어떤 테이블을 건드리는가 | 보이지 않음 | `schema`가 `relation-use` 사실을 내보내고 isthmus가 SQL 카탈로그와 조인함 |
| 앱이 어떤 서버 라우트를 부르는가 | 보이지 않음 | `routes`가 `route-call` 사실(URLSession·URLComponents·Alamofire·Moya는 선언 없이)을 내보내고 isthmus가 서버 라우트·OpenAPI operation과 조인함 |
| 런타임·디스패치 전용 위험 | — | `impact`가 런타임 검토 대상과 디스패치 계약을 표시함 |
| 그래프 내보내기 | — | ✅ DOT, Mermaid, JSON, 단일 HTML |
| SARIF(code scanning) | — | ✅ |
| `@objc` 기본 보존 | ❌ 옵트인 | ✅ 기본 켜짐 |

</details>

## 기여

[CONTRIBUTING.md](https://github.com/ictechgy/cartograph/blob/main/CONTRIBUTING.md)를 보세요. 이 저장소에서 작업하는 에이전트는
[AGENTS.md](AGENTS.md)를 먼저 읽어야 합니다. 문서와 출력은 영어, 소스 주석은 한국어로 씁니다. PR은 어느 언어로
써도 됩니다.

## 라이선스

MIT. [LICENSE](LICENSE)를 보세요. Cartograph는 독립 프로젝트이며 Periphery나 Apple과 관련이 없습니다.
