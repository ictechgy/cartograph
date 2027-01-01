# Cartograph

<img src="icon.png" alt="cartograph's swift mascot" width="112" height="112" align="right">

**See everything a Swift change reaches before you make it, in output short enough for a coding agent to read.**

[한국어 문서](README.ko.md)

Cartograph reads the index store that `swift build` and Xcode already write and turns it into one dependency graph for your Swift or iOS codebase. Change impact, affected tests, unused code, cycles and layer rules are all queries over that graph. It is free and MIT-licensed, for commercial projects too.

## 30-Second Quickstart

```bash
brew install ictechgy/tap/cartograph     # macOS 14+, needs Xcode or the Command Line Tools

swift build                              # the compiler writes the index; Cartograph never builds for you
cartograph impact CycleDetector --format agent --limit 3
```

Real output, from running that on this repository; in your project, name one of your own types. Each reached declaration takes one line:

```text
[IMPACT] CycleDetector (Sources/CartographAnalysis/CycleDetector.swift:45) | reached:35 | depth:8
  d1 Sources/CartographKit/CartographService.swift:204 CartographService.cycles [direct] | public func cycles(
  d1 Sources/CartographAnalysis/ValueFlow/ValueFlowEvaluation.swift:120 ValueFlowSolver.cyclicBlocks [direct] | func cyclicBlocks(_ blocks: [ValueFlowBlock]) -> Set<Int> {
  d2 Sources/CartographKit/CartographService.swift:401 CartographService.detectCycles [direct] | public func detectCycles(level: GraphLevel? = nil) throws -> CommandOutc
  ... +32 more (re-run with --format json for full list)
unknown: 34 repo-wide limitation(s) (see --format json)
```

The last line counts what the analysis could not see. Using an Xcode project? See [Index your project](#index-your-project). Using Claude Code? [`cartograph skill`](#skill--teach-a-coding-agent-to-use-this) installs instructions for it.

## When to use `grep` or LSP, and when to use `cartograph`

| Task | Best tool | Why |
|---|---|---|
| Find text, comments, strings or a uniquely named symbol | **`grep`** | Answers in milliseconds with no build. The `impact` query above took about 4 seconds |
| Jump to a definition, list direct references, rename while editing | **LSP** | Already in your editor. In our [first comparison](docs/evaluation/2026-09-15-comparison.md), Cartograph had no advantage at finding direct consumers |
| Everything a change reaches, through calls, overrides and protocols | **`cartograph impact`** | Follows the graph to any depth and labels how strong the evidence is |
| Which tests reach this change | **`cartograph affected`** | Walks from the change to XCTest and swift-testing declarations |
| Unused code, cycles and layer rules in CI | **`cartograph check`** | Needs the whole graph, plus rules for code only the runtime calls |
| A server route, Flutter/React Native call or SQL table on the other side | **[`isthmus`](https://github.com/ictechgy/isthmus)** | The link is a string, which no Swift index can follow |

Cartograph sees only what was compiled, and only as of the last build. It reports facts about the graph, never "safe to delete". See the [measured comparison with SourceKit-LSP and `grep`](docs/evaluation/2026-09-16-harder-comparison.md) and the [known limitations](#known-limitations).

## Part of `isthmus`: the Swift / iOS engine

[isthmus](https://github.com/ictechgy/isthmus) is the front door to a family of eight language engines, and Cartograph is its **Swift / iOS engine**. Use Cartograph alone for questions inside Swift. Start from isthmus when a change crosses into a server, a web or Android client, Dart, JavaScript or a database:

```bash
cartograph routes > swift-routes.json              # the HTTP requests your Swift code makes
npx isthmus-cli try ./server swift-routes.json     # which of them the server no longer answers
```

`isthmus-cli` is the npm package name; plain `npx isthmus` runs an unrelated package. [`routes`](#routes--export-the-http-requests-the-app-makes), [`bridges`](#bridges--export-native-bridge-evidence) and [`schema`](#schema--export-database-relation-references) export the Swift side of each boundary.

## Install

You need macOS 14 or later and a Swift toolchain (Xcode or the Command Line Tools), because Cartograph loads `libIndexStore` from it at run time. Swift 5 language mode works: build with a Swift 6 toolchain as usual.

| Method | Command |
|---|---|
| Homebrew, prebuilt universal binary | `brew install ictechgy/tap/cartograph` |
| Mint, built from source | `mint install ictechgy/cartograph@0.32.0` |
| Release archive | [Download **0.32.0**](https://github.com/ictechgy/cartograph/releases/tag/0.32.0) |
| SwiftPM plugin, no install | `.package(url: "https://github.com/ictechgy/cartograph", revision: "0.32.0")` |

The examples pin **0.32.0** so that runs are repeatable. Before changing the pin, check that the version is on [GitHub Releases](https://github.com/ictechgy/cartograph/releases). The Homebrew tap is updated separately and can lag, so run `cartograph --version` after installing.

<details>
<summary>Use the SwiftPM command plugin (same version for the team and CI)</summary>

```swift
// Package.swift
.package(url: "https://github.com/ictechgy/cartograph", revision: "0.32.0"),
```

```bash
swift package cartograph dead --strict
swift package cartograph graph --format mermaid > graph.mmd
```

It has to be `revision:`, not `from:`. Cartograph pins `indexstore-db` to a commit because that
package publishes no version tags, and SwiftPM rejects a stable-version dependency that itself
depends on an unstable one:

```
error: … package 'cartograph' is required using a stable-version but 'cartograph'
depends on an unstable-version package 'indexstore-db'.
```

- **Writing files.** The plugin declares no write permission, so it never prompts. Redirect stdout to
  save output. Commands that write files themselves (`--output`/`-o`, `baseline`, `fix --apply`,
  `skill`, `init`) need
  `swift package --allow-writing-to-package-directory cartograph baseline`.
- **Exit codes.** SwiftPM reports every plugin failure as exit code 1. See [CI](#ci).
- **Resolution.** `swift-lmdb`, which `indexstore-db` requires by branch, still resolves to that
  branch's head; commit your `Package.resolved` to hold it. If another dependency asks for
  `indexstore-db` at a different revision, resolution fails with "indexstore-db is required using two
  different revision-based requirements".

</details>

<details>
<summary>Build from source</summary>

```bash
git clone https://github.com/ictechgy/cartograph
cd cartograph
swift build -c release
cp "$(swift build -c release --show-bin-path)/cartograph" /usr/local/bin/
```

Development uses Swift 6.4. CI selects the newest Xcode on its runner. A source checkout's
`--version` is its source version and does not mean that version was released.

</details>

<details>
<summary>Apple Silicon and Rosetta</summary>

Cartograph and `libIndexStore` must share an architecture. With an arm64-only toolchain, run
Cartograph natively; its Intel slice under Rosetta cannot load the library.

</details>

## Index your project

Cartograph never drives your build. It reads the index your compiler wrote, so build first.

**Swift Package Manager**

```bash
swift build          # SwiftPM writes an index store as a side effect
cartograph graph     # found automatically
```

**Xcode project or workspace**

```bash
xcodebuild build -scheme MyApp \
  COMPILER_INDEX_STORE_ENABLE=YES \
  -derivedDataPath DerivedData
cartograph graph --index-store DerivedData/Index.noindex/DataStore
```

Then run `cartograph init` to write a commented `.cartograph.yml`.

If a result looks wrong, check these two first:

- **An index is written only when something compiles.** Building an up-to-date package adds no index
  data. A fresh CI checkout always compiles.
- **Old units stay behind.** A renamed or deleted file can linger as a phantom node. Build into a fresh
  path: `swift build --scratch-path .build-fresh`.

<details>
<summary>How the index store is found</summary>

Omit `--index-store` and Cartograph looks in the usual places — `.build/index/store`,
`.build/debug/index/store`, `.build/out`, and `~/Library/Developer/Xcode/DerivedData`.

Under DerivedData, Xcode names the directory `<name>-<hash>` after **the document it opened**, not
after the folder that holds it. So Cartograph tries every name the project root offers: each
`.xcodeproj` and `.xcworkspace` directly inside it, plus the folder's own name. That is what makes
`cartograph dead` work from a Flutter or React Native `ios/` directory, where the folder is `ios`
and the project is `Runner.xcodeproj`. Only the root is scanned, so a `Pods/Pods.xcodeproj` never
becomes a name.

A name-matched directory whose `info.plist` points back at this project through `WorkspacePath`
wins outright, and one that names a different workspace is never used. Among the candidates that
remain, Cartograph takes the most recently written one, because a stale index fails quietly rather
than loudly. The exception is ambiguity: if two or more name-matched directories are left and none
proves ownership through `WorkspacePath`, Cartograph lists them instead of guessing — the same
rule that makes `query` return candidates instead of a guess.

> `-Xswiftc -index-store-path` is honored by SwiftPM's native build system but **ignored** by the
> Xcode-based one that became the default in Swift 6.4 — there the store goes to
> `<scratch path>/out` regardless. Rely on auto-detection, or pass `--index-store .build/out`.

</details>

## Commands

| Question | Command |
|---|---|
| What does this change reach? | [`impact`](#impact--review-change-impact-before-editing) |
| Which tests reach it? | [`affected`](#affected--which-tests-reach-a-change) |
| Who uses this declaration, and what does it use? | [`query`](#query--ask-about-one-declaration) |
| What is unused, and why is something kept? | [`dead`](#dead--find-unused-declarations), [`fix`](#fix--plan-and-apply-mechanical-edits) |
| Is the architecture holding? | [`check`](#check--run-the-ci-checks-in-one-context), [`cycles`](#cycles--find-circular-dependencies), [`rules`](#rules--enforce-architecture-in-ci), [`metrics`](#metrics--architecture-metrics) |
| How do I adopt it on an old codebase? | [`baseline`](#baseline--adopt-on-an-existing-codebase), [`--since`](#--since--review-only-what-a-pull-request-touched) |
| What does the graph look like? | [`graph`](#graph--render-the-dependency-graph) |
| What happens at run time? | [`runtime`](#runtime--discover-connections-and-collect-execution-evidence), [`dataflow`](#dataflow--trace-values-across-function-boundaries) |
| What crosses into another language? | [`routes`](#routes--export-the-http-requests-the-app-makes), [`bridges`](#bridges--export-native-bridge-evidence), [`schema`](#schema--export-database-relation-references) |
| How does my agent use it? | [`skill`](#skill--teach-a-coding-agent-to-use-this), [`serve`](#serve--provide-the-agent-tools-over-mcp) |
| How do I compare with the code before a change? | [`snapshot`](#snapshot--capture-an-analysis-input) |

A command rejects a flag it cannot honor with exit code 64 instead of ignoring it.

### `impact` — review change impact before editing

```bash
cartograph impact UserService
cartograph impact UserService --format agent
cartograph impact --file Sources/Features/Home.swift --file Sources/Router.swift
cartograph impact --since origin/main --format json
cartograph impact UserService --before .cartograph/before.json --format json
```

Pick one selector: declarations, `--file` paths, or `--since <revision>`. `impact` then follows direct
and transitive consumers through the whole project.

| `--format` | Use it for |
|---|---|
| `text` (default) | Reading in a terminal |
| `agent` | One line per declaration, for a coding agent |
| `json` | The full `change-impact` v1 report, with tests, entry points and runtime review targets |
| `language-traversal` | Feeding `isthmus trace` |

The result lists possible impact. It does not approve a deletion or prove that run-time coverage is complete.

#### Compact output for coding agents (`--format agent`)

```bash
cartograph impact 's:3App6ClientC5fetchyyF' --format agent                            # [IMPACT]: consumers
cartograph impact 's:3App6ClientC5fetchyyF' --format agent --direction dependencies   # [REACH]: callees
```

```text
[IMPACT] Client.fetch (Sources/Client.swift:3) | reached:27 | depth:4
  d1 Sources/Screen.swift:4 Screen.body [direct] | var body: some View {
  ... +26 more (re-run with --format json for full list)
unknown: 2 repo-wide limitation(s) (see --format json)
```

Each line gives the depth, location, name, evidence tier and the first 72 characters of the source
line. On this repository, `impact CycleDetector` takes 3 KB as `agent` (20 declarations shown) and
62 KB as `json`.

- `--limit` sets how many lines are shown (default 20, at most 10000). `reached:` always counts the whole traversal.
- `unknown:` counts the analysis gaps. Read them with `--format json` before relying on an absence.
- A root that cannot be resolved is listed under `not-found:`, and the command exits 64.

<details>
<summary>Details of the agent format</summary>

A depth cut adds `truncated:depth` to the first line. The hint names `language-traversal` instead of
`json` when `--direction dependencies` or `--roots-from` is used, because `json` does not take them.
`json` also expands a type root to its members and has its own `--limit` (default 200), so its counts
can differ from `agent`. The text is for reading, not an exchange contract.

</details>

<details>
<summary>Selectors, the JSON report and exit codes</summary>

Name one or more declarations, one or more `--file` paths, or `--since <revision>`; they cannot be
mixed. File paths are resolved from the current working directory. The Git form
includes committed and uncommitted tracked changes and untracked files; deleted paths and both
sides of a rename are retained as seeds so an index that only contains the post-change tree cannot
turn a deletion into `noChanges`.
Modeled paths include Swift/Objective-C sources, Interface Builder documents, Core Data model
contents and `.xccurrentversion`; other changed files remain listed in `limitations`.

The graph still follows consumers in the whole project. `selected` contains the declarations matched
by the direct selector; `changeScope` expands a selected type to its semantic members and extension
members. Neither field means that those declarations were actually edited. `affected` reports
direct and transitive consumers outside that scope. Its `via` field names the predecessor toward the
selected scope, not necessarily the original seed. `depth` is the semantic impact step and can
collapse an override or protocol dispatch chain. Each entry carries every relevant edge. An optional
`dispatchContract` identifies the contract used for a dispatch projection; it is not an ordinary
call and does not prove that the runtime call occurred.

JSON output is a `change-impact` v1 document. Read `status`, `selected`, `changeScope`, `affected`,
`tests`, `entryPoints`, `runtimeReview`, `summary`, `selectionIssues`, `limitations`, and `truncated`
together. `runtimeReview` keeps Objective-C, Interface Builder, dynamic dispatch, external bridge,
property-wrapper, Codable, preview, and other runtime-managed paths visible for manual or runtime
verification. `--limit` bounds each output section, including selected/change-scope symbols,
files, modules and selection issues; summary totals remain available for the omitted entries.
`truncated.sections` identifies exactly which sections were capped, while depth truncation remains
separate.

An unresolved symbol or selected source file makes the document `status: "incomplete"` and exits 64
after printing the partial result. Rebuild the relevant target or inspect the pre-change index for
deleted and renamed declarations. A revision with no changed paths returns `status: "noChanges"`
with empty selection arrays. `impact` is a fact report, so it rejects `--strict`, `--report-format`, and
`--level`. `--format` accepts `text` (the default), `json`, `agent` or `language-traversal`, `--depth` accepts 1 through 128,
and `--limit` accepts 1 through 10000. `--runtime-contracts <path>` adds declared runtime
dependencies after validating the contract document; these declarations are evidence for this
impact run only and do not mutate the dead-code/query graph or retention policy.

Nested runtime review evidence and contract ID lists also obey the output limit. Omitted entries
carry `externalEvidenceCount`/`externalEvidenceOmitted` or
`runtimeContractsCount`/`runtimeContractsOmitted`; caller omissions add to the producer's existing
`callersOmitted`. `truncated.sections` names `runtimeEvidence` or `runtimeContracts` when applicable.

</details>

<details>
<summary>Narrowing dispatch with receiver evidence</summary>

Current `impact` and `affected` queries can refine a shared-base dispatch path when exact
compiler call sites and fresh `self` syntax prove distinct final Swift receivers. Optional
`receiverPrecision` records the mode, excluded transitions, bounded witnesses, omitted counts
and work budgets. Nonfinal, base/protocol, alias, other-object, callable-value and runtime paths
remain conservative. Conflicting receiver states, exceeded budgets or a failed final source
check restore the entire legacy candidate result with a reason. These source joins are not
saved in snapshots; historical queries remain conservative. Read the
[receiver evidence limits](Fixtures/FalsePositiveCorpus/DispatchReceivers/README.md): current
source digests do not prove an earlier compiler's inputs, and candidates never authorize skipping tests.

</details>

<details>
<summary>Comparing with the code before a change (<code>--before</code> and the Git helper)</summary>

With `--before <analysis-snapshot>`, current and historical graphs are analyzed separately and
reported under `current` and `before`. Deleted declarations can resolve from the old snapshot and
new declarations from the current snapshot. If an explicit input is missing in both snapshots, or
ambiguous in either, the comparison stays unresolved. An unresolved explicit input exits 64;
Git-derived selections and unresolved runtime evidence are incomplete analysis (exit 2). No path
or consumer is synthesized by unioning the two graphs.

Because impact only walks consumers of the changed set, an edge that disappeared between two
changed files never shows up in `affected` — both endpoints sit inside the change scope. The
`scopeDiff` section closes that gap by diffing the subgraph induced on the union of both change
scopes: `addedSymbols`/`removedSymbols` list declarations that exist in only one snapshot's scope,
and `addedEdges`/`removedEdges` list edge triples (source, target, kind) that exist in only one
graph. Edge kinds the other graph's filter could not have contained are not reported, and a filter
mismatch is called out in `limitations`. Each list is capped by `--limit`; the `*Count` fields and
`scopeDiff.truncated` keep the uncapped truth.

For a SwiftPM package at a Git repository root, capture the actual patch with two fresh builds:

```bash
python3 /path/to/cartograph/Scripts/cartograph-git-impact.py --project . --base origin/main --head HEAD
python3 /path/to/cartograph/Scripts/cartograph-git-impact.py --project . --base HEAD --working-tree
```

The helper is included in the release archive and source checkout. It uses the installed `cartograph`
unless `--cartograph /path/to/binary` is supplied. `--base` is an exact commit comparison, unlike
`--since`'s merge-base selection. It retains isolated worktrees, both snapshots, build logs and
`impact.json` in a new external directory (`--output` can name one). It never switches the caller's
checkout. Working-tree mode includes staged, unstaged and untracked files; ignored files, symlinks,
submodules and non-root/Xcode packages need the manual capture workflow. Dependency lockfiles must
already be resolved: a source-tree change during build fails capture instead of claiming freshness.
Building executes package build tools; only use the helper on code you trust to build.

With Homebrew, the helper is at `$(brew --prefix cartograph)/libexec/cartograph-git-impact.py`; run it
with Python 3.10+.

`changeInput` reports exact revisions, all changed paths, unmodeled paths, source SHA-256 identities,
source stability during each fresh build, and input preparation, build, analysis and total seconds.
Changes compare the captured endpoints' bytes and executable mode, including untracked restorations.
Identities cover tracked and nonignored untracked regular files; ignored inputs, external dependencies,
the toolchain and environment are not content-bound by the helper. File seeds select every
declaration in the file, so candidate counts are conservative. Configuration-only changes remain
incomplete; empty results and statically connected tests do not establish safety, predict failures,
or authorize skipping tests. The general `impact --since` mode still uses only the current graph
unless `--before` is supplied. JSON's additive `input` field identifies each side, `unknown`/`stale`
freshness, selection precision and budgets; old snapshots without a fingerprint remain unknown.
The helper passes its exact file selection with `impact --files-from <json-array-file>`; an empty
array preserves an empty patch. This additive selector accepts at most 10000 paths and 1 MiB,
and is mutually exclusive with declaration arguments, `--file`, and `--since`.
The helper prints the retained report path even when analysis is incomplete, then exits 2;
`changeInput.analysisExitCode` preserves the native analyzer's status.

MCP `cartograph_impact` also accepts `before: ".cartograph/before.json"` with `symbols` or `files`.
The snapshot must be a JSON file inside the configured project. Its historical identity is retained
beside the session's current input fingerprint; the two graphs are never merged for traversal.

</details>

<details>
<summary>Enum expansion review</summary>

`impact --before` also adds `enumChangeReview` for enums that gained cases. It lists the `default` and
`@unknown default` switches and literal `contains` checks that a new case would reach, as review candidates
rather than proven bugs. Capture the baseline with 0.27.0 or later; older snapshots lack the enum inventory.
See [supported patterns and migration](docs/ENUM-CHANGE-REVIEW.md).

</details>

#### Multi-root traversal for isthmus (`--format language-traversal`)

```bash
cartograph impact 's:3App6ClientC6logoutyyF' 's:3App6ClientC5fetchyyF' --format language-traversal
cartograph impact 's:3App6ClientC5fetchyyF' --format language-traversal --direction dependencies
cartograph impact --format language-traversal --roots-from routes.json   # roots from a file (or - for stdin)
```

This form emits one [`language-traversal` v1](https://github.com/ictechgy/isthmus/blob/main/docs/LANGUAGE-TRAVERSAL.md)
document for `isthmus trace`. Pass the `symbol.usr` values that `routes` and `bridges` facts carry.
Every reached declaration lists the roots that reach it, so one run covers all of them.

<details>
<summary>Evidence tiers, roots, revision and limits</summary>

Every declaration argument is a root, in input order. Root ids and reached `symbol.usr` values are the
index USRs, byte for byte. Each reached declaration lists **every** root that reaches it
(`roots`, ascending, at most 64 with `rootsTruncated`), so one run replaces one `change-impact` run
per root without losing which route reached which view. `depth` is the distance to the nearest
root; a root reached from another root is listed without its own index, with its depth measured
from the other roots. `via` is a shortest-path witness. `--direction dependents` (the default)
follows consumers exactly like `change-impact`; `--direction dependencies` follows the inverse
relation (callees, and from a contract call to its implementations). `qualifiedName` includes the
enclosing type (`ProfileView.body`, not `Module.body`).

Evidence tiers (`evidence`, on every reached declaration) are per-root lower bounds:

| Tier | Swift edges |
|---|---|
| `direct` | compiler index edges only (calls, references, conformance, inheritance, extension, a declared override) |
| `bound` | also a protocol-requirement dispatch whose only implementation, and only conforming type, is proven across the whole index |
| `candidate` | also an override or protocol dispatch that may reach another implementation, or an automatically discovered runtime connection |

`bound` needs a closed world, so any limitation that says the index does not cover the whole
project (unindexed, stale, missing or unreadable sources, path or edge filters, Objective-C
sources, an exported library, directory symlinks outside the root that were not followed)
downgrades such hops to `candidate` and adds `dispatch-bound-unproven`. The document does not
declare `dispatch` and never carries
`unresolvedCalls`: the Swift index does not record calls through closures held in parameters or
local variables, so cartograph cannot claim complete unresolved-call reporting, and isthmus reads the
missing field as unknown. Declarations an external framework or the runtime invokes — SwiftUI
`body`, `@main`, `@objc`/Interface Builder hooks, external protocol witnesses — are named under
`runtime-invoked-entry-points` in the dependents direction; the traversal stops there because the
program has no caller, and no caller is invented. Roots are not expanded to their members
(`container-roots-not-expanded` says when a type was given). An unresolved root keeps its text as
`id` without `symbol`, adds `root-not-found:` and `truncated`, and exits 64 after printing.
`--limit` defaults to 100000 (the contract maximum) and `--generated-at` fixes the timestamp for
byte-identical output. `revision` is `--revision <rev>` when given; otherwise it is the git `HEAD`
commit only when the project directory has no uncommitted or untracked changes, and it is omitted
when the tree is dirty, contains a submodule, or is not a repository — a `HEAD` recorded over edited
sources would make isthmus treat a stale analysis as current. These lookups disable the repository's
git filters and never fetch missing objects (see Known limitations), so a file a filter normalized,
such as Git LFS, reads as dirty and omits the revision too, as does a partial clone missing an
object the check needs; pass `--revision` explicitly in those cases.
`graphRevision` is `sha256:` over the symbol graph's node ids and
kinds, its edges, the automatic runtime connections and the closed-world decision (locations
excluded), so dependents and dependencies documents over the same graph agree. `project` is the
project's real path, as in `routes` and `bridges`. Roots and `--revision` containing control
characters are rejected with exit 64 because isthmus rejects such ids. Files, `--since`, `--before` and runtime evidence inputs are
`change-impact` inputs and are rejected here.

`--roots-from <file|->` reads more roots from a file, or from stdin with `-`, so thousands of
route-call symbols do not hit the argument-length limit. It accepts the same inputs as kartograph's
`--roots-from` — a JSON string array, or a bridge-facts document whose facts' `symbol.usr` become
roots in document order (facts without a `symbol.usr` are skipped and counted in a stderr note) —
plus a plain line format: one root per line, LF or CRLF, surrounding spaces trimmed, blank lines and
lines starting with `#` skipped. A first non-blank character of `[` or `{` selects JSON; USRs never
start with either. File roots follow the positional roots, exact duplicates are dropped, the input
may be at most 16 MiB and the combined list at most 10000 roots. The file is read and checked before
the index is opened, and every problem — a missing or unreadable file, invalid JSON, non-UTF-8 text,
an oversized input, an empty or whitespace-only root, a control character (tabs and lone CRs are not
trimmed, so they are rejected rather than silently repaired), or no roots at all — is a usage error
(exit 64). `--roots-from` is only accepted with `--format language-traversal` or `--format agent`.

</details>

### `affected` — which tests reach a change

```bash
cartograph affected --since origin/main            # tests that reach this branch's change
cartograph affected UserService                    # tests that reach one declaration
cartograph affected --file Sources/Net/Client.swift --format json
```

Follows the same seeds as `impact` until it meets test declarations (XCTest or swift-testing), and
reports each test's distance and path:

```console
$ cartograph affected UserService
affected: 2 test declaration(s) reach this change — 11 affected symbol(s), 1 test file(s), 3 in change scope
  Tests/UserServiceTests.swift:42 App.UserServiceTests.testSelectsData() (depth 2 via App.Loader, dependent [call])
  Tests/UserServiceTests.swift:77 App.UserServiceTests.testRefresh() (depth 3 via App.Loader, dependent [call])
```

To run only those tests:

```bash
xcodebuild test -scheme App $(cartograph affected --since origin/main --format xcodebuild)
```

An empty list describes the graph. It does not show that existing tests cover the change. When
`xcodebuild` selectors cannot be proven, the command prints none and exits 2.

<details>
<summary>How tests are selected</summary>

A test file the change touched is listed at depth 0 as `changed`. When no test declaration reaches
the change the command says so explicitly — an empty list is a statement about the graph, not proof
that existing tests cover the behavior, and every response carries that sentence plus the analysis
limitations. Selection, container expansion, dispatch projection, automatically discovered runtime
connections and depth limits use the same rules as the default `impact` command. A changed XIB,
storyboard or supported Core Data resource selects its bound Swift declarations before following
consumers. `affected` does not accept `impact`'s optional contract or trace files.

Automatically discovered relationships remain `automaticRuntime`, never compiler calls or observed
execution. A test directly reached through one carries optional `runtimeEvidence` (and
`runtimeEvidenceOmitted` when capped). `--limit` caps every displayed selection, test and summary
list; unresolved-input candidates share one document-wide budget. `summary` retains uncapped
counts and `truncated.sections` names every omitted section.

</details>

<details>
<summary>When <code>--format xcodebuild</code> narrows, widens or refuses</summary>

```console
$ cartograph affected negate --format xcodebuild
-only-testing:CalcTests/AddTests/testNegate
```

A wrong class or method is worse than none — given an unknown class, xcodebuild runs zero tests and
reports success (measured with Xcode 27.0) — so narrowing requires exact compiler XCTest ancestry and method provenance as well as graph checks. A
test class is narrowed to `Module/Class`, and a test method to `Module/Class/method`, only when the
class is a top-level XCTest class with no subclass (a subclass runs the inherited test under its own
name, which the base-class identifier skips) whose Objective-C runtime name is its source name, and
the method is a parameterless `test…` method with the compiler test bit. A class must own or inherit at least
one such verified method. Syntax-only and legacy markers retain candidates but do not prove selectors. Every other reached test
selects its whole test module: swift-testing functions, whose identifier format has varied between
Xcode releases, nested classes, and classes renamed with `@objc(…)`. Standard error says how many
tests were widened this way, followed by the analysis limitations. A graph narrowed by `edge_kinds`
or path filters cannot establish all affected test modules, so it refuses selection entirely.

XCTest setup/teardown dependencies select the executing class, including inherited hooks and
classes in other test modules. Inherited test methods also retain descendant execution. These
links carry `automaticRuntime` evidence with `xctest-lifecycle:` or `xctest-inherited-test:` IDs;
they are static execution contracts, not observed calls. Ordinary unused helpers do not promote
their owning class, and membership edges remain distinct from usage.

The `uncertain-test-identity` limitation explains widened candidates. `test-target-assumption` makes
explicit that framework identity does not establish test-target membership: ordinary libraries can
also contain XCTest subclasses. The module name stands in for the xcodebuild test target name. They match for SwiftPM test targets
and for Xcode targets whose names are valid identifiers; a target named `My App Tests` has the
module `My_App_Tests`. Unlike an unknown class, an unknown target is a loud failure — xcodebuild
stops with "isn't a member of the specified test plan or scheme" — so such a project sees the
mismatch rather than a silently empty run; use the JSON output there. When the list is truncated by `--limit` or
`--depth`, or an input is unresolved, the command prints no arguments and exits 2 (unresolved named
declarations still exit 64). Missing/unreadable sources, stale or absent index units, an empty index,
narrowing path/edge filters, and directory symlinks outside the root that were not followed also
print no selectors and exit 2. Freshness and readability
checks cover Swift, Objective-C/Objective-C++ implementations, and project headers; an unindexed
header is an uncertainty, not proof that its consumers are absent. Mixed modeled and unmodeled
changes (for example a Swift edit plus a JSON fixture or build configuration) refuse partial
selectors with exit 2. If only unmodeled files changed, the empty all-tests fallback remains exit 0. These checks apply even when a
skipped source produced no runtime facts. Unresolved, stale or unsupported automatic runtime analysis
likewise refuses selection: additional tests may reach the change through those paths. With no
`-only-testing:` argument xcodebuild runs every test. Inspect `runtime discover` and rebuild before
narrowing the run. When there are no such gaps, no reached test prints nothing and exits 0; check
`summary.testCount` in the JSON if skipping the test run is the intent.

</details>

### `query` — ask about one declaration

```bash
cartograph query UserService
cartograph query 's:3App11UserServiceC' --depth 2 --limit 20
cartograph query --batch requests.json
```

Answers three questions about one declaration as JSON: who uses it, what it uses, and whether it is
reachable from a retained root.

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

- **`state` is a fact about the graph, not permission to delete.** It is `retained`,
  `retainedByMember`, `reachable`, `unreachable`, or `unknown` when the declaration is not in the graph.
- **`limitations` lists what the analysis could not see in your project**, such as stale files. Read it
  before trusting an empty `usedBy`.
- **`members` is containment, not use.** A class with `dependsOn: []` is normal; follow its `members`.
- **An ambiguous name returns candidates, not a guess.** Ask again with a USR or `Container.member`.
- **An unknown name exits 64**, so a typo does not read as "nothing uses it".

<details>
<summary>Ambiguous names and candidates</summary>

```console
$ cartograph query Client
{
  "candidates" : [
    {
      "container" : "Network", "kind" : "class", "module" : "Network",
      "location" : { "column" : 7, "line" : 12, "path" : "/p/Network/Client.swift" },
      "qualifiedName" : "Network.Client", "usr" : "s:7Network6ClientC"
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

A candidate carries its `kind`, `module` and declaration site because `qualifiedName` is
`Module.name` and leaves out the owning type. Asking a real app about `body` returns 127
candidates of which 122 print as the same string, `HealthMap.body`; the location is what tells
them apart. You can then ask again with `Container.member` — `cartograph query
PersistentMapTabHost.body` — instead of copying a USR. Nesting works to any depth
(`Outer.Inner.leaf`), the outermost part may be the module, and an intermediate container may be
left out; if that still matches several declarations you get `ambiguous` again rather than a
guess. The container may be the type that an extension extends, so a member declared in an
extension answers to its type's name. `container` is there so the answer is self-sufficient:
typing `qualifiedName` back re-ambiguates at 122, while `container` plus the member name resolves
to exactly one. Candidates come in file and line order, because the location column is what a
reader scans. `dead --explain` prints the first 20 and says how many it left out.

</details>

<details>
<summary>Fields, depth, reference evidence and local functions</summary>

`suppressedByBaseline` marks a declaration that would have been reported but that the team already
accepted. A neighbor carries every relation that reaches it, such as `"edges": ["call", "overrides"]`.

`--depth` follows more than one edge in each direction and `--limit` caps how many neighbors come
back; `depth` on each neighbor says how far it was, and `truncated` tells you when the cap bit.
Reachability is always computed on the symbol-level graph — `query` takes no `--level` — so `level`
in the response always reads `"symbol"`. A neighbor's `location` is where it is *declared*, not where it uses
the subject. Fields with no value are omitted rather than set to null: `declaredIn` on a top-level
declaration, `reason` on one that is not retained, `path` on one that is not reached, and `result`
or `candidates` depending on `status`.

Optional `referenceEvidence` on a neighbor gives the actual reference locations, at most 20 per neighbor and
200 per result. Optional `localFunctionDiagnostics` lists local functions that could not be separated from
their owner, at most 50. Both report total and omitted counts, and an absent field does not prove
completeness. See the [full contract](docs/QUERY-EVIDENCE.md).

`query.usedBy` contains reverse dependency neighbors, including implementation relationships.
Read each neighbor's `edges`: `overrides`, `conformance`, and `extends` describe implementation or
type relationships; they do not prove runtime invocation. `call`/`reference` and optional occurrence
evidence distinguish those observations. Generated Provider implementations are not automatically callers.

</details>

<details>
<summary>What <code>limitations</code> counts</summary>

`limitations` is counted from your project, within the include/exclude scope the graph uses, and stays
quiet when there is nothing to report. It covers Objective-C sources, Interface Builder documents,
sources edited since their index unit was written, a package that exports library products while
`retain_public` is off, directory symlinks that leave the project root, and path or edge-kind filters
you chose. The default excludes alone do not count.

**Freshness.** File-level
timestamps use the oldest observed covering unit, so rebuilding only one context of a shared
source cannot hide another context's stale facts. Scoped project-header dependencies and deleted
source paths are tracked even without graph declarations. `unindexed-sources` counts files without
a known covering unit; `missing-sources` counts indexed files that disappeared. These diagnostics
identify sorted project-relative paths with escaped control characters. Each diagnostic displays
at most 64 paths and an 8 KiB UTF-8 JSON path array; `omitted-paths` explicitly counts any omitted
paths while the aggregate file counts stay exact. The snapshot's optional
`oldestIndexedFileDates` preserves this evidence separately from the latest-date `indexedFileDates`
API; older snapshots/providers fall back to the latter and cannot prove multi-context freshness.
This covers observed units, not unbuilt configurations. Obsolete units can keep warnings active
after a rename or incremental rebuild; create a fresh index to remove them.

**Headers.** The normal Clang-enabled pipeline also reads existing project `.h` record dependencies within
the configured project/path scope. All observed unit/record contexts must read successfully;
a failed context aborts the snapshot rather than returning partial header coverage. External,
excluded and deleted headers are not admitted as project declarations. Raw and database-backed
readers use the same record pass. Optional `admittedHeaderPaths` records actual header-record
admission independently of dates and survives snapshot capture/rebase. Snapshot merges conservatively
keep only headers admitted by every input; an incomplete input cannot be hidden by another reader. Legacy or unknown
admission, system-marked contexts filtered by the default graph, any observed file-only context
without a successfully read record for that same header in that same unit,
and unindexed headers retain the separate
`header-projection` limitation, which blocks narrowed tests and closed-world completeness.
A record in another unit cannot establish coverage for a file-only context.
Freshness/runtime limitations still apply to admitted headers; unbuilt configurations remain unknown.

**Other commands.** `unreadable-sources` reports other read failures: declarations in those files are kept with
reason `sourceUnavailable` until source access is restored and the analysis is rerun. `dead`, `cycles`,
`rules` and `metrics` carry the same list. `text` counts them in the summary line and prints a
`limitations:` block after it, `xcode`
emits a location-less `note:`, `github-actions` emits a `::notice` with no file so it lands on the
run summary, and `sarif` puts them in `runs[].invocations[].toolExecutionNotifications`. None of
that changes the exit code or the finding count. `checkstyle` is the exception: its schema has no
slot that is not a file's error, and adding one would raise the finding count its consumers show,
so pair it with one of the others when you need the limitations.

</details>

#### `--batch` — ask about many declarations from one index read

`requests.json` is a JSON array of 1 to 1000 names or USRs, at most 1 MiB. On a 7,466-symbol app, 43
findings took 19.6 s one at a time and 0.47 s in one batch, with identical answers. To ask about
everything `dead` reports as unused:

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
<summary>Batch rules and response format</summary>

Select only `unused-symbol` diagnostics: `unused-import` and `superfluous-ignore` subjects
identify imports or ignore comments, not declarations that `query` can resolve. A clean report
skips the query because an empty request array is invalid. Above 1000 findings, split the full
array into nonempty JSON arrays of at most 1000 requests and 1 MiB each, then query each file;
do not truncate the findings. Each batch reads its own snapshot.

For a nonempty report, the batch response looks like this:

```console
{
  "format" : "symbol-query-batch",
  "results" : [ { "level" : "symbol", "requested" : "s:3App4FooV", "status" : "found", ... } ],
  "version" : 1
}
```

Results come back in request order with duplicates kept, so the caller can pair the two arrays by
index. Each element is exactly what a single `query` returns. An `ambiguous` name is a normal
result, not a failure. A `notFound` result carries `candidates` too — the closest names in the
graph, each with its `qualifiedName`, USR and location — so a typo can be retried without another
grep, and the single-query form echoes the requested name (and those suggestions) on stderr. If any
name is not found the exit code is 64, but **every** result is still
returned — one typo does not cost you the other forty-two answers. A malformed requests file is
rejected before the index is opened and exits 64, not 2, because it is an argument problem rather
than a failure to analyze. The names that were not found are listed on stderr, so a failed sweep
does not send you back to diff the JSON.

A batch answers every request from one snapshot. A sweep run one name at a time can straddle a
rebuild and answer half its questions from a different index.

`symbol-query-batch` v1 is the same format dartograph writes.

</details>

### `dead` — find unused declarations

```bash
cartograph dead
cartograph dead --explain UserRepository
```

A declaration is unused when it is *unreachable from a retained root*, not when it has *zero
references*. Declarations that only reference each other are still dead.

`--explain` prints why something is kept:

```console
$ cartograph dead --explain HomeViewController
Presentation.HomeViewController is retained because it is connectable from Interface Builder.

$ cartograph dead --explain UserRepository
Data.UserRepository is reachable:
  Presentation.HomeView → Domain.UserService → Data.UserRepository
```

`dead` reports these rules. Only `unused-symbol` findings fail `--strict`; the warnings do not.

| Rule | Reports |
|---|---|
| `unused-symbol` | A declaration no retained root reaches |
| `unused-parameter` | A parameter the function body never reads |
| `assign-only` | A property that is assigned but never read |
| `unused-import` | An import the file's references never use |
| `superfluous-ignore` | A `cartograph:ignore` comment that suppresses nothing |
| `redundant-public` | A public declaration used only inside its own module |

`--report-test-only` also lists production declarations reached only from tests or previews, as `info`.

<details>
<summary><code>unused-parameter</code></summary>

```console
Sources/Net/Client.swift:42:30: warning: parameter 'retry' of 'Net.fetch(_:retry:)' is never used
```

The index does not record references to local symbols, so usage is proven by scanning the
function body itself. A parameter is reported only when its function is reachable; parameters of
protocol requirements (which have no body) and parameters in files that could not be scanned are
never reported. The fix is a `_` name, not a deletion.

</details>

<details>
<summary><code>assign-only</code></summary>

```console
Sources/Net/Client.swift:17:9: warning: property 'cacheKey' of 'Client' is assigned but never read
```

The index records a read/write role on every property reference, so this check needs no source
scan. A property is reported only when it is reachable and every observed access is a write —
memberwise-initializer argument labels count as writes. Protocol requirements and witnesses are
excluded (reads through the protocol record on the requirement symbol), as are overrides,
runtime-managed declarations (`@NSManaged`, `@Observable`), Objective-C- and Interface
Builder-exposed members, implicit declarations, and stored properties of types whose synthesized
`Equatable`/`Hashable`/`Codable` conformances read them without leaving index evidence. Accesses
with ambiguous direction — `&x`, dynamic dispatch, macro-expanded or implicit references —
suppress the finding rather than guess. The fix may be an observation point, not a deletion.

</details>

<details>
<summary><code>unused-import</code></summary>

```console
Sources/Net/Client.swift:3:1: warning: import 'Combine' is never used
```

A Swift USR encodes its owning module, so the set of modules a file actually references is
recovered from the index; the `c:@M@M` marker an `import` itself leaves behind never counts as
usage. Because usage can also arrive through a re-export, reporting is deliberately
conservative: an import is reported only when the file's usage evidence is complete — no
unattributable references (clang/Objective-C USRs carry no module) and no referenced module the
file never imported. Every import in a file that contains `#if` anywhere (the index sees one build
configuration, so a use in another branch is invisible), re-exporting imports (`@_exported`,
`public import`), and imports marked `// cartograph:ignore` are never reported. Scoped imports
like `import struct Foundation.Bundle` are judged by their head module — a use of anything in
`Foundation` counts as use of the import — and the diagnostic spells the full form.

</details>

<details>
<summary><code>superfluous-ignore</code></summary>

```console
Sources/Net/Client.swift:41:1: warning: ignore comment on 'Net.Client' and 2 declaration(s) it covers is superfluous — removing it would report nothing
```

A comment on a declaration that ordinary references already keep alive does no work, yet leaves
the false impression that the code is dead. The check is counterfactual: the analysis re-runs
reachability with only that comment removed, and the comment is reported only when no new
finding appears — so a comment on genuinely dead code keeps suppressing it, and a comment whose
removal would expose an unreachable declaration is never flagged. Dead-code is not the only
counterfactual: test-only, assign-only-property and unused-import findings count too. A
declaration-level comment covers its whole member subtree — a member it ignores is folded into
that comment's judgement rather than treated as a comment of its own, while a member carrying
its own comment is judged separately. Since a retained member keeps its containing type alive,
an unreferenced type's own comment can be judged superfluous when a member's comment is doing
the retaining. A file-level `cartograph:ignore:all` comment is judged as
one file-scope unit and reported once; comments on individual declarations are judged
independently, even when every declaration in a file carries one. Comments are judged one at a
time in source order (path, line, column), and a comment found superfluous stays removed for the
ones after it. Removing every reported comment together therefore exposes nothing — but when
comments keep only each other alive, which of them is reported depends on that order: of two
declarations that reference only each other, the earlier comment is reported and the later one is
then needed.

</details>

<details>
<summary><code>redundant-public</code></summary>

```console
Sources/Net/Client.swift:12:12: warning: class 'Net.Client' is referenced only within its own module (3 references) — it could be internal
```

A public declaration the module itself is the only user of does not need to be public. The check
asks two conservative questions. Does any reference come from another module? A reference whose
source module cannot be proven to be the declaring module suppresses the finding, and so does a use
in a Git-ignored source the compiler indexed. Is the declaration mentioned in the interface of
another public declaration? A type mention in a signature, superclass clause, generic constraint or
default argument keeps the target public, while a use inside a function or accessor body does not —
syntax analysis classifies every reference, and a reference whose position cannot be determined
counts as an interface mention.
Overrides, protocol requirements, protocol witnesses, enum cases, and declarations already marked
`@objc`/`@objcMembers`/`@IBOutlet`/`dynamic`/`@NSManaged` are never reported. A declaration with
no references at all is left alone too: `unused-symbol` answers the unused question separately.
With `retain_public` enabled the rule stays silent — that setting declares the public surface
intentional, and a module reading its own public API would otherwise flood the report; run the
default mode (where `retain_public` is off) to ask this question. Members are judged individually,
so a public method only the module calls is reported even when its class is used across modules.
Only the modules in the index are evidence — a consumer outside the workspace is invisible, so
read the finding as a question, not a verdict.

</details>

<details>
<summary><code>--report-test-only</code></summary>

These declarations are not dead, since deleting one breaks a test, but tests or previews are their
only callers.

```console
$ cartograph dead --report-test-only
Sources/Models/Policy.swift:31:9: info: property 'App.isDenied' is reached only from tests or previews
```

Declarations inside test targets are excluded: a module that contains *test* declarations is a test
target, so its own helpers are not the answer to this question. Previews do not count for that
judgement — a `#Preview` lives in the production module beside the view it previews, so treating it
as a marker would drop the whole app module from the analysis.

</details>

### `fix` — plan and apply mechanical edits

```bash
cartograph fix                      # print the plan; writes nothing
cartograph fix --apply              # write the fixes
cartograph fix --since origin/main  # only findings in changed files
cartograph fix --apply --verify-command '["swift","build","--build-tests"]'
```

Only two warnings are fixed mechanically. `unused-import` removes the import, and `unused-parameter`
drops the internal name but keeps the argument label (`func f(retry:)` becomes `func f(retry _:)`).
Everything else `dead` reports needs a human decision.

The default is a dry run. After `--apply`, review the diff and rebuild: a file that parses can still
fail to compile.

<details>
<summary>Safety checks, skipped edits and exit codes</summary>

```console
$ cartograph fix
Sources/Net/Client.swift:3:1: import 'Combine' is never used
Sources/Net/Client.swift:42:30: parameter 'retry' of 'Net.fetch(_:retry:)' is never used
2 fix(es) in 1 file(s) — dry run; pass --apply to write
```

Every edit is looked up in the current source rather than applied by
position: the declaration at the recorded location must still match, an import line must not carry
other code, and the rewritten file must re-parse before anything is written. The file's bytes must
also be the ones the analysis read: a file saved while `fix` runs is skipped as `sourceChanged`,
checked when it is read again and once more just before it is written. A file outside the project
root is skipped as `outsideProject`, and a path that is not a plain file of its own — a symbolic link,
or a file reached through a linked directory — as `notRegularFile`, so a link is never replaced by a
regular file. A rewritten file keeps its permission bits. Anything that fails those
checks is reported as skipped with a reason instead of guessed at. Writes are atomic per file, but
files are not locked, so keep other edits idle while applying. Findings already accepted in the
baseline (`baseline` records both classes) or outside `--since` are left alone. Without `--apply`,
`--strict` fails while the plan is non-empty; with `--apply` it fails only when an edit had to be
skipped.

Run it on a fresh build: the plan comes from the same index `dead` reads, and a stale index makes
edits get skipped rather than misplaced. A file edited after its index unit was written reports no
`unused-import` until it is rebuilt, because the index cannot see a use added since. `--format json`
returns the `mechanical-fixes` document with each edit's file, position, rule and replacement text.

A lone subscript parameter name is not a label, so `subscript(index: Int)` becomes `subscript(_: Int)`.

</details>

<details>
<summary>Verify and roll back automatically (<code>--verify-command</code>)</summary>

```bash
cartograph fix --apply --verify-command '["swift","build","--build-tests"]'
```

The command is a JSON argv array, run at the project root without a shell. `--verify-timeout` defaults to 600
seconds. If it fails, times out or is interrupted, Cartograph restores the files it edited, keeps any file
someone else changed meanwhile, and exits 2. Side effects of the command itself are not undone. Read the
[execution and recovery contract](docs/FIX-VERIFICATION.md) before choosing a command.

</details>

### `check` — run the CI checks in one context

```bash
cartograph check --strict
cartograph check --since origin/main --strict
cartograph check --report-format json
```

Runs dead code, module cycles, type cycles and layer rules over one loaded index. For the full CI gate,
run `check --strict` without `--since`.

<details>
<summary>Scope and JSON report</summary>

Rules run at the configured level. Type cycles are always checked, even when the module graph is clean.
The JSON document contains each check summary, one sorted diagnostic list, shared limitations and all
threshold failures. `--since` filters findings by location; it is not incremental analysis. Scoped
cycle diagnostics include a component when any participant's file changed, but they do not prove every
effect of a PR was checked. Metric thresholds are not part of `check`; run `metrics --strict` separately.

</details>

### `cycles` — find circular dependencies

```bash
cartograph cycles --level module --strict
```

```console
Sources/Features/Home/HomeCoordinator.swift:14:1: error: Circular dependency: App.Home → App.Session → App.Home
    weakest link: App.Session → App.Home (reference, 2 references)

cycles: 1 error — module graph · 9 nodes · 36 edges
```

For each group of mutually dependent nodes, it shows one short cycle and the edge with the fewest
references, which is the cheapest to cut. `--explain <node>` lists the cycles one node takes part in.

<details>
<summary>Which cycle is shown, <code>--explain</code> and <code>--since</code></summary>

"Shortest" is guaranteed when the component contains a two-node cycle — two declarations that refer
to each other directly, found across the whole component — or has at most 32 nodes. A larger
component without a two-node cycle is searched breadth-first from its first 32 nodes in identifier
order only, so its representative is the shortest cycle through one of those nodes, and a shorter
cycle elsewhere in the component can exist. The component itself is always complete.

```console
$ cartograph cycles --level type --explain Alpha
App.Alpha is part of 1 cycle(s):
  App.Beta → App.Gamma → App.Alpha → App.Beta
      weakest link: App.Gamma → App.Alpha (call, 1 references)
```

With `--since`, a component's cycle is reported when any node of that strongly connected component
has a declaration in a changed file — the rule `check` uses — even if the representative cycle
passes only through files the change did not touch. A module cycle is therefore reported only when
one of the component's modules has a changed file.

</details>

### `rules` — enforce architecture in CI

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
  - name: Presentation must not reach the data layer directly
    from: Presentation
    deny: [Data]
  - from: Domain
    allow: []          # the domain layer depends on nothing
```

```bash
cartograph rules --strict
```

Layers match node names, module names and file paths. The first matching layer wins, and nodes that
match no layer are reported as `info` so you can see what the rules do not cover. Module graphs have no
file paths; use `--level file` or `--level type` for directory rules.

`--explain <node>` shows which layer a node landed in, which pattern matched and which rules apply:

```console
$ cartograph rules --explain CartographKit
CartographKit is in layer 'Assembly'.
  matched: CartographKit against 'CartographKit'
  rules from 'Assembly':
    the assembly layer does not know about the interface
```

<details>
<summary>Match only names, modules or paths (<code>match_on</code>)</summary>

A pattern meant for one of those can catch another: a layer defined by module name,
`match: ["Networking"]`, also catches a namespace type `enum Networking` declared in the `App`
module, and since the first matching layer wins, that type lands in the networking layer and its
uses inside `App` are judged by the networking layer's rules. `match_on` restricts a layer's
patterns to `name`, `module` or `path`, as one value or a list:

```yaml
layers:
  - name: Networking
    match: ["Networking"]
    match_on: module        # or [name, path]; omitted means all three
```

Each target is exactly what the default already compares, so read the boundaries before relying on
one:

- `name` is the declaration name **and** its module-qualified name (`App.Networking`). A name
  pattern such as `Network*` therefore still matches every declaration of a module named
  `NetworkKit`; use `match_on: module` for module rules.
- `path` is the project-relative file path; files outside the project are matched by their absolute
  path. A pattern without `/` is matched gitignore-style against each component of that path — every
  directory and the file name. So `*Network*` with `match_on: path` still places anything under a
  `Network/` directory and a type declared in a file that carries its name (`NetworkError.swift`).
  What it stops is the pattern matching a declaration's name — a type `NetworkError` declared in
  `Domain/Errors.swift` is not caught. Directories above the project root are not candidates, so a
  checkout under `~/NetworkApps/` does not place every node; write an absolute pattern
  (`/Users/me/NetworkApps/**`) when you do mean the absolute path. For a directory rule, prefer a
  pattern anchored at the project root such as `Network/**`.

A layer without `match_on` matches exactly as before. A `path`-only layer never matches a module
node, which has no source location. An unknown value, an empty list or an empty `match_on:` is a
configuration error.

When the layer sets `match_on`, the `matched:` line of `--explain` ends with it, for example
`matched: Networking against 'Networking' (match_on: module)`.

</details>

<details>
<summary>Explain a rule to whoever breaks it (<code>rationale</code> and <code>hint</code>)</summary>

A rule can say why it exists and how to fix a violation. Without that, a coding agent tends to pick the
shortest edit that gets around the rule.

```yaml
rules:
  - name: Presentation must not reach the data layer directly
    from: Presentation
    deny: [Data]
    rationale: Views stay testable without a database.
    hint: Inject a use case from the Domain layer instead.
```

Both appear as `rationale:` and `hint:` lines in the violation's `details`, which the `text` and
`json` reports print, and under `--explain`. Formats that carry a single message line (`xcode`,
`github-actions`, `checkstyle`, `sarif`) do not show them. Multi-line values are folded onto one
line and empty values count as absent. Neither is part of the baseline fingerprint, so rewording
them never invalidates a baseline.

</details>

<details>
<summary>File patterns and project roots</summary>

File patterns accept both absolute paths and paths relative to `--project` (the working directory
by default), so `Features/**` matches compiler locations under that project root. The first matching
layer wins. Module graphs have no source location; use module-name patterns at that level, or select
`--level file` / `--level type` for directory rules. The service confirms root aliases through its
injected file system. Embedders can pass a literal `projectPath`, or prepared and verified
`projectPaths`, to the pure `LayerRuleEvaluator`; its initializers do not resolve aliases or read files.

</details>

### `metrics` — architecture metrics

```bash
cartograph metrics --level module
```

Robert C. Martin's package metrics on your graph. From this repository:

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

`CartographCore` sits in the zone of pain because everything depends on a concrete domain model. Treat
a metric as a question, not a rule.

<details>
<summary>Turn a metric into a CI limit (<code>thresholds</code>)</summary>

Set `thresholds` in `.cartograph.yml`, then run `metrics --strict` as its own CI step; `check` does not
evaluate metric thresholds. `max_instability` and `max_distance` bound the ratios, and
`max_efferent_coupling` bounds Ce itself. A module that depends on three others and one that depends on
thirty can both have an instability of 1.00, so use the absolute count to catch a module that reaches
into every layer. Isolated nodes are never flagged.

Every threshold is range-checked when the configuration loads, so this applies to every command, not
only `metrics`: count limits (`max_cycles`, `max_unused_symbols`, `max_rule_violations`,
`max_efferent_coupling`) must be 0 or greater, and `max_instability` and `max_distance` must be from 0
to 1 inclusive. Anything else is a configuration error (exit 2) that names the key, because a negative
count fails every run and a ratio limit written as a percentage (`90`) or `.nan` would never fire.

</details>

### `baseline` — adopt on an existing codebase

```bash
cartograph baseline --write .cartograph-baseline.json
```

Records today's findings so that only new ones fail the build. Findings are identified by USR, so moving
code within a file does not bring one back, and the file works in a checkout at another path.

<details>
<summary>What is recorded, where it is written and missing files</summary>

The record includes every warning
`dead` reports (`unused-import`, `unused-parameter`, `assign-only`, `superfluous-ignore` and
`redundant-public`), so `dead` counts the accepted ones as suppressed and a `fix --strict` dry run
fails only on new ones. An import and a file-level `cartograph:ignore:all` comment have no USR, so
they are identified by their file (an import also by the imported name), with the file written
relative to the project root: the committed baseline matches in a checkout at another path. A file
outside the project root keeps its absolute path. A cycle is identified by the nodes of its
representative path, so a component whose representative changes — after an edit inside it, or when
a release picks a different representative, which the changelog calls out — is reported as new and
its old entry no longer matches; review it and rewrite the baseline.

Where the file is written is always an explicit decision: `--write`, or the project root default
(`.cartograph-baseline.json`) when the configuration sets no `baseline_path`. The `baseline_path`
configuration key names where suppression findings are *read* from, never where a baseline is
written — a key in the analyzed repository's config must not be able to point a write at an
arbitrary path, and if `baseline_path` is set while `--write` is missing, `baseline` exits 64 and
says so rather than guessing.

A baseline you name — with `--baseline` or `baseline_path` — must exist. When it does not, every
command that applies a baseline (`dead`, `cycles`, `metrics`, `rules`, `fix`, `query`, `check`)
exits 64 before opening the index, because a mistyped path would otherwise drop every suppression
and report the accepted findings as new ones. The default `.cartograph-baseline.json` stays
optional: with no name given, it is read only if it exists. Writing never reads a baseline, so
`baseline --write` can create the file a committed `baseline_path` names, and commands that do not
apply one run meanwhile. `serve` exits 64 at start for a missing `--baseline`; a missing
`baseline_path` makes `cartograph_query` and `cartograph_check` return an error result until the
file exists. A named file that exists but cannot be read is still a tool failure (exit 2).

</details>

### `--since` — review only what a pull request touched

```bash
cartograph dead --since origin/main --strict
cartograph dead --since origin/main --since-lines --strict  # only added or modified lines
```

Reports only findings located in files changed since a revision, including uncommitted and new files.
The graph is still built from the whole project. In CI, check out full history (`fetch-depth: 0`).

`--since` shows what a change touched, not everything it caused. If you delete the last call to a symbol
in a file you did not touch, `--since` does not report it; the next full run against the
[baseline](#baseline--adopt-on-an-existing-codebase) does.

<details>
<summary>Which commands accept it</summary>

`dead`, `cycles`, `metrics`, `rules` and `check` filter their findings by it. `fix` uses it to limit
edits, and `impact` and `affected` use the changed paths as starting points instead. `baseline`, `query`, `graph`, `bridges` and
`--explain` refuse it: a partial record or export would be misread later.

It covers Swift, Objective-C and Interface Builder files; other changed paths are listed as limitations.
A cycle has no single location, so `cycles` and `check` report it when any node of its strongly
connected component has a declaration in a changed file. A `noChanges` impact result means no modeled
source path was selected; it is not evidence that all changed files are safe.

</details>

<details>
<summary>Line-level filtering (<code>--since-lines</code>)</summary>

`dead --since <revision> --since-lines` optionally narrows the report to diagnostics whose
**location line** was added or modified. It compares the unique merge-base with the current tracked
working-tree content, so committed, staged and unstaged edits use final current-file coordinates.
Intermediate edits reverted to the base have no selected lines. The default `--since` file lens is
unchanged. This option belongs only to `dead`, requires a nonempty `--since`, and cannot accompany
`--explain` (usage errors exit 64). Baseline suppression and `--strict` use the filtered findings.

| Change or uncertainty | `--since-lines` selection |
|---|---|
| Textual addition or replacement | Added-side, 1-based hunk lines with zero context |
| A body edit below an unchanged declaration location | The declaration finding is outside the lens; declaration ranges are not inferred |
| Pure deletion | No current lines selected; deleted paths are omitted |
| Rename | Rename detection is disabled: the old path is deleted and the new path is an added file |
| Untracked file | The whole non-ignored file, without running content filters |
| Binary, mode-only, symlink/gitlink or unparseable/no-hunk patch | Whole-file fallback with a `since-lines:` note on stderr |
| Missing diagnostic location | Kept; an unknown/nonpositive line is also kept in a selected file |
| Unmerged index, multiple merge-bases, invalid UTF-8 paths or Git failure | Stop with exit 2; do not emit a clean partial result |

Paths come from NUL-delimited, repository-root-relative Git output; each patch uses a literal
pathspec, including spaces, tabs, non-ASCII names and Git pathspec metacharacters. `--project` has
its normal current-directory resolution, and symlink aliases are canonicalized before matching.
Rebuild the index after edits: the lens compares diagnostic locations, not source identity, and
does not repair stale compiler coordinates. A clean scoped result is not a complete CI gate.
Line mode reads one patch per changed tracked path and can cost more than file mode on large changes.

</details>

<details>
<summary>Git safety, copied working trees and partial clones</summary>

These git lookups run inside the repository under analysis with its content filters, external diff
and textconv drivers, hooks, fsmonitor and submodule configuration disabled (see Known limitations), so a
tracked file whose content is unchanged but whose stat differs — for example in a copied working
tree or after a file is rewritten with the same bytes, until git refreshes its index (`git status`
does) — is reported as changed. A repository that configures a filter driver whose name cannot be
safely disabled (including non-UTF-8, `=` or ASCII control bytes in a name) makes `--since` stop
with an error (exit 2) rather than risk running it. Private temporary Git config includes preserve
exact Unicode driver identities without modifying the analyzed repository.

The lookups also never fetch missing objects from a partial clone's promisor remote. File-level
lookups in a blobless clone (`--filter=blob:none`) need no fetch, because rename detection is off and the reported paths
are the same without it; a comparison that needs a tree the clone does not hold, as in a treeless
clone (`--filter=tree:0`), stops with an error (exit 2). Check out without a tree filter in CI.
`--since-lines` also needs the compared blobs; if they are missing it exits 2 without fetching.

</details>

### `graph` — render the dependency graph

```bash
cartograph graph --level module --format dot   -o graph.dot
cartograph graph --level type   --format mermaid            # paste into a PR description
cartograph graph --level symbol --format json  -o graph.json
cartograph graph --level symbol --format json --evidence -o graph-with-evidence.json
cartograph graph --level symbol --format json --edge-kind call --include-self-loops -o calls.json
cartograph graph --level module --format html  -o graph.html
```

Draws the graph at four levels: `module`, `file`, `type` and `symbol`. The HTML export is one
self-contained file that opens offline.

<details>
<summary>Self-loops, evidence and declaration projection</summary>

Graphs omit self-loops by default, including recursive calls, to preserve the existing diagram contract.
`--include-self-loops` explicitly retains indexed self-reference edges and requires `--level symbol`;
combine it with `--edge-kind call` for recursive call edges and `--evidence` for their source occurrences.
It does not change default `cycles`, query seed exclusion, or module/file/type roll-ups, and cannot be
combined with `--declaration-projection`. It does not recover calls missing from the compiler index.

`--evidence` adds all indexed reference occurrences supporting the final graph edges, with relative
file/line/column when available, original USRs, origin and position. It has no query evidence cap.
Roll-up and graph filters still apply; generated member edges receive no invented occurrence.
Separate `moduleImports` are declaration facts, and source/index `inventory` preserves unknown
versus known-empty coverage. Unlocated and omitted records are counted. An import-topology
limitation identifies recorded imports that are absent from the graph's import edges. This optional
JSON output still buffers a complete String; it is not a streaming export.

`graph --level symbol --format json --declaration-projection --primary-module Main` writes a separate
`cartograph-declaration-projection` v1 artifact. It keeps the raw graph and every variant's USR,
module, access and attributes, alongside a projection with an explicitly selected representative.
Only exact normalized declaration location/name/kind and bounded lexical parent correspondence are
merged. Missing or ambiguous groups remain raw. The output reports conditional-compilation uncertainty;
lexical correspondence does not prove semantic equivalence or source freshness. Query/analysis IDs
remain unchanged. This option and `--evidence` select different artifacts.

File/module graphs use uniquely evidenced occurrence ownership, including extensions declared
outside the original type's module. Symbol/type graphs retain semantic ownership. Missing or
conflicting occurrence ownership remains an explicit attribution limitation.

</details>

### `skill` — teach a coding agent to use this

```bash
cartograph skill
```

Writes `.claude/skills/cartograph/SKILL.md` into the project, or for every project with `--project ~`.
You can [read the same file first](Skills/cartograph/SKILL.md). Most of it covers what an answer does not
prove, because an agent tends to turn a verdict straight into an edit.

The repository is also a Claude Code plugin with the same skill and the MCP server:

```
/plugin marketplace add ictechgy/cartograph
/plugin install cartograph@cartograph
```

The plugin contains no binary. Install the CLI first and check that `cartograph --version` works on the
`PATH` Claude Code uses.

<details>
<summary>Plugin paths, worktrees and subdirectories</summary>

The server is `cartograph serve --project ${CLAUDE_PROJECT_DIR}`, started by name. It is whichever
`cartograph` comes first on the `PATH`, so its tools follow that binary's version, not the plugin's.

The plugin's server analyzes `${CLAUDE_PROJECT_DIR}`, the project root where the session started,
which stays put when the session enters a git worktree. In a git worktree or another directory, run
the CLI with `--project <that directory>`. `--project` also takes precedence over `project_path` in
`.cartograph.yml`, so when the Xcode project sits in a subdirectory (`ios/` in a Flutter or React
Native app), add your own `serve` entry with `--project ios`. Claude Code connects a server that is
configured more than once only once, preferring local, project and user scope over a plugin, and it
matches a plugin's server to yours by its command; the documentation does not say whether arguments
are compared, so if both appear in `/mcp`, turn the plugin's off there. A plugin installed for all
your projects also starts the server in projects without Swift code. It loads nothing until a tool
is called, and its analysis tools return an error there instead of an answer.

</details>

### `serve` — provide the agent tools over MCP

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

Serves `cartograph_status`, `cartograph_query`, `cartograph_impact`, `cartograph_affected`,
`cartograph_check`, `cartograph_runtime_discover` and [`cartograph_prepare`](docs/FOLLOWUP-REVIEW.md)
over stdio, with no network access. The index is loaded on first use and refreshed when inputs change.
The server never starts a build. After an edit and a rebuild, call `cartograph_status` with
`refresh: true` to skip the one-second freshness window.

<details>
<summary>Protocol, freshness and size limits</summary>

It supports modern
`2026-07-28` requests with per-request `_meta` protocol and client-capabilities fields, plus the
legacy initialization versions supported by the protocol. Discover and tool listing work before a
project is built. Tools return `{ "session": ..., "result": ... }` envelopes; status returns metadata
directly. Input
fingerprints are automatically re-verified at most once per second; calls inside that window
are answered by the last verified generation. `--session-freshness-interval <seconds>` tunes the window
(`0` re-verifies every request, values outside `[0, 86400]` are rejected). Pass
`refresh: true` to `cartograph_status` to bypass the
window and re-verify inputs immediately after an edit; subsequent tool calls then answer from
the refreshed generation. Query responses cap the shared `symbols × limit` budget at 1000;
MCP batches additionally share 200 reference-evidence and 50 local-diagnostic records across
all results, retaining each result's total and omitted counts. Re-query a symbol for more detail.
Check accepts a limit and reports full finding counts even when diagnostics are clipped.
Requests are limited to 1 MiB and encoded responses to 4 MiB. An oversized response returns an
explicit error asking for a smaller scope or limit; it is never silently cut. Runtime contract
labels allow 256 UTF-8 bytes and symbol/value strings 4096 bytes; byte limits also apply to
non-ASCII strings. Empty expected values are allowed.

</details>

<details>
<summary>What starts a new session generation</summary>

Warm sessions cache file digests after checking device/inode, size, nanosecond modification and
change times, permissions and resolved path. Filesystems without these stamps are rehashed.
Sources and index-unit timestamps also participate in the input fingerprint so freshness reports
are refreshed. Sources, headers and Interface Builder or Core Data resources outside the
`include`/`exclude` scope that this repository's Git ignores take part by path only (an ignored symbolic
link also by its current target), because the `source-discovery-exclusions` limitation counts them:
creating or deleting such a file, untracking and ignoring one, or retargeting an ignored link or
removing its target starts a new generation. Files outside the scope that Git lists in this repository
do not, and neither do files outside the scope that are only reached through a nested repository,
submodule or worktree (a directory with its own `.git`, which discovery does not enter and whose `.git`
entry the fingerprint watches). A file in such a repository that is also reached through an in-root
directory link to a directory below that repository's root is counted by discovery and fingerprinted; a
link to the repository root itself is skipped like the repository, because its `.git` exists. Files
inside the scope are
fingerprinted by content even inside a nested repository, although discovery skips them, so editing one
starts a generation that is not needed. Discovery counts every directory entry with a `.git` entry as a
repository, including a link to a repository root (whether the walk visits the link or the repository
first) and a link to a repository outside the project root, so the fingerprint watches the `.git` entry of
every directory entry under the path discovery counts, also where it does not walk: creating such a link,
or removing the `.git` behind a link to an outside repository, starts a new generation, and so does
retargeting such a link through a hop outside the tree. Such a link inside a nested repository, which
discovery does not enter, starts one too, although it is not needed; and a walked directory's `.git` is
found by exact name as a directory or file, so a `.GIT` entry on a case-insensitive volume, or a `.git` FIFO
or socket, does not. A symbolic link whose target changes kind without its directory changing (a broken
link whose target appears, a file target replaced by a directory, a directory link that loses its target)
makes the session walk again: each non-directory link in the walked directories is re-checked on every warm
check (one `stat`). File enumeration still occurs;
this is cached preparation, not incremental graph analysis or an automatic compiler build.

Within one generation the analysis limitations, the `cartograph_check` result and the test
lifecycle and name/file indexes behind `cartograph_impact` and `cartograph_affected` are computed
once and reused. Every response therefore carries the limitations counted for its generation, the
same list as its `session` envelope, so an edit made inside the freshness window shows up as
`index-staleness` once the session re-verifies, or right after `refresh: true`. The index store's
own modification time is the exception: the input fingerprint does not cover it, so when it moves
within a generation (an entry added at the store root, or a rebuild inside the freshness window),
responses count their limitations again and can differ from the envelope, for example by an
`index-staleness` or `external-retentions-stale` entry, until the next generation.

</details>

### `snapshot` — capture an analysis input

```bash
cartograph snapshot --revision before-change -o .cartograph/before.json
cartograph snapshot --runtime-contracts runtime-contracts.json -o .cartograph/before.json
```

Saves the graph so that `impact --before` can compare it with the code after a change.

<details>
<summary>Contents, size limit and older snapshots</summary>

The v2 snapshot stores automatic runtime facts and their captured freshness, plus the enriched compiler index, edge selection, measured limitations, external
retentions and optional runtime contract declarations. An explicit `--revision` remains a user label.
When omitted, a clean Git HEAD is recorded when available; dirty or unknown state has no revision.
The additive `inputFingerprint` identifies source/configuration/index content at capture time, with
before/after stability checks. Externally supplied Kit contexts (including Core Data evidence contexts)
omit that fingerprint and record an input-identity limitation because their load generation is unknown.
Neither the revision nor fingerprint proves that the compiler read
those exact source bytes; index freshness limitations remain. Historical source files are never read again. A snapshot always
uses the symbol graph and JSON output, so `--level`, `--report-format`, `--strict`, `--since` and
`--baseline` are rejected.

Older v1 snapshots remain readable and explicitly report missing automatic runtime evidence.
The default snapshot limit remains 128 MiB. For larger projects, set `--snapshot-max-mib 512`
on both `snapshot` and `impact --before` (accepted range: 1–1024 MiB); the Git capture helper
forwards the same option to both captures and the comparison. MCP `cartograph_impact` accepts
`snapshotMaxMiB` with `before`, with the same range and default. The limit counts the entire
uncompressed JSON file, including its trailing newline. Reads stop at limit + 1 bytes before
decoding; oversized, truncated, corrupt and compressed inputs are rejected. There is no automatic
decompression. Encoding and decoding still materialize the JSON and graph in memory, so this is
a file-size budget, **not an RSS limit**; raising it can require several times the file size in RAM.
The library keeps `decode(from:)` at the default and adds `decode(from:maximumBytes:)` and
`encoded(maximumBytes:)` for the same bounded policy. Runtime `expectedValue` fields remain omitted. If a current runtime
contract still requires a deleted target, historical callers do not cancel that broken contract.

</details>

### `runtime` — discover connections and collect execution evidence

```bash
cartograph runtime discover
cartograph impact ScreenController --format json
```

Finds connections the compiler does not record as calls: selectors, target/action, notifications, KVC,
Interface Builder and Core Data. `impact` follows the ones it can prove and lists the rest as
limitations. No contract file is needed.

On a macOS debug executable or an iOS Simulator app, `runtime collect` records which of these actually
ran:

```bash
trace_dir="$(mktemp -d "${TMPDIR:-/tmp}/cartograph-trace.XXXXXX")"
cartograph runtime collect --executable .build/debug/MyApp --output "$trace_dir/runtime-trace.json" -- app-arguments
cartograph runtime discover --trace "$trace_dir/runtime-trace.json" --executable .build/debug/MyApp
cartograph impact ScreenController --trace "$trace_dir/runtime-trace.json" --executable .build/debug/MyApp --format json
```

Only executed paths and instrumented APIs are observed. `collect` launches the app you name. It does not
re-sign it, and a hardened app may refuse. Simulator apps take `--simulator <UUID>` and `--bundle-id`, and
`--duration 30` observes an interactive app for a fixed interval. Physical iOS devices are not supported.

`runtime plan` and `runtime check` test explicit scenario contracts. The
[runtime guide](docs/RUNTIME-CONTRACTS.md) describes the supported patterns, the refusal rules and the document
formats. The regression cases cover [notifications and selectors](Fixtures/RuntimeDiscoveryCorpus/README.md),
[key paths](Fixtures/RuntimeKeyPathCorpus/README.md) and
[immutable registries](Fixtures/RuntimeRegistryCorpus/README.md).

<details>
<summary>Generated Core Data classes (<code>runtime prepare-coredata</code>)</summary>

Class-generated entities require explicit current-build evidence. Prepare it from the selected source
model, literal container name, main app executable, exact generated class files and module:

```bash
cartograph runtime prepare-coredata --model Model.xcdatamodeld --container Store \
  --executable Build/MyApp.app/Contents/MacOS/MyApp \
  --generated-source Generated/Record+CoreDataClass.swift --module MyApp \
  -o .cartograph/coredata-build-evidence.json
cartograph runtime discover --coredata-build-evidence .cartograph/coredata-build-evidence.json
```

The `coredata-build-evidence` v1 document fingerprints the source model, selected version, current-version
marker, main-bundle compiled model, bundle, executable and generated sources. Generated USRs must belong to
the exact file/module and `/usr/bin/nm` must find their Swift metadata symbols defined by the main
executable; a class only in a dynamically loaded framework is unsupported without link-chain evidence.
With this opt-in evidence,
an immutable local `NSPersistentContainer(name:)` → `viewContext` → literal
`NSFetchRequest<NSManagedObject>` chain can connect a fetch to the verified entity and its default
subentities. Mutated request/entity/context state remains unresolved.

The same evidence option is accepted by current-build `impact` and `snapshot`; snapshots preserve verified
generated sources for historical comparison. It cannot be combined with `--trace`, and it does not change
the default `query` or `dead` graph. An MCP server may fix one project-contained JSON path with
`cartograph serve --coredata-build-evidence <path>`. Clients cannot replace that path, and
`coreDataBuildEvidence` metadata is reported separately from the base session.

</details>

<details>
<summary>What a trace records, Simulator apps and interactive apps</summary>

`collect` builds a local native collector with the installed Clang toolchain and launches the supplied
executable. It records Foundation class/protocol/selector lookup, three `performSelector` variants,
and selector-based notification registration; application arguments and return payloads are not
recorded. App stdout/stderr go to stderr. Events from inherited child processes are excluded.
Lookup, registration and normally returned invocation are different evidence. A selector token does
not prove a method ran, and registration does not prove delivery.

The trace is tied to current source/index inputs and executable bytes. Missing injection, timeout,
app failure, dropped/corrupt events or changed inputs produce an explicit partial result (exit 2).
The collector does not re-sign an app or change entitlements. Hardened apps may reject injection.
An installed **iOS 15+ Simulator debug test app** can also be collected:

```bash
trace_dir="$(mktemp -d "${TMPDIR:-/tmp}/cartograph-trace.XXXXXX")"
cartograph runtime collect --simulator <booted-device-UUID> --bundle-id <app-bundle-id> \
  --executable <matching-build/MyApp.app/MyApp> --output "$trace_dir/simulator-trace.json" -- test-arguments
```

The device UUID is explicit; the command does not boot devices or install apps. It refuses an already
running app and verifies that the installed executable matches `--executable` before and after the run.
In the default exit mode, use a test app that calls `exit(0)` after its scenario. Its exit code and completed
collector log must both be present: `simctl` can report success after an app crash. Force-closing an
interactive app, `_exit`, a crash or timeout produces a partial trace. Physical iOS devices and arbitrary
API instrumentation remain outside this collector's scope.

For an interactive debug app, add `--duration 30` to observe an interval after collector activation,
seal the trace, and stop the launched app. This works for macOS and Simulator apps without adding
an exit call. The v2 trace keeps `collectionComplete: false` and reports `evidenceComplete` plus an
`observationWindow`: a sealed interval is usable evidence, but does not verify application or scenario
success. Early exit, a missing seal, lost events, or changed inputs remain incomplete. Calls returning
after the seal are outside the interval. `--timeout` still bounds capture and must exceed the duration.
Existing DYLD injection libraries are rejected because competing hooks can hide events. Traces retain
the launch platform, process ID and, for Simulator runs, the device UUID and bundle ID.
Only executed paths and instrumented APIs are observed. Trace evidence is kept separate under
`observedRuntime`, and it cannot be mixed with `impact --before` from a different build.

</details>

### `dataflow` — trace values across function boundaries

```bash
cartograph dataflow UserService.fetch
cartograph dataflow Worker.run --max-contexts 1024 --max-iterations 20000
cartograph dataflow 'Worker.run()' --call-depth 4
```

Traces how values reach one function: arguments, returns, callbacks, `inout` writes and field aliases.
It always prints JSON, and anything it cannot prove stays unknown.

<details>
<summary>Contexts, budgets and unsupported code</summary>

The symbol graph and its `dependsOn` edges keep
their meaning; this command builds a separate, bounded value graph for one function and always emits
JSON. The response includes context summaries, argument-to-parameter and return-to-call links,
callbacks, `inout` writes, and field aliases. A value that crosses an unsupported or ambiguous external
call remains unknown, as does a stale declaration or a result cut off by a context, iteration, value,
or heap budget. A missing function is an explicit `notFound` result with exit code 64; a function with
no known entry context gets an explicit requested context with unknown inputs and external state.

`selectedContexts` identifies the requested function's contexts inside the evidence graph. Each context
includes memory effects before and after the call. Unsupported dynamic class dispatch, mutable value
types, inherited initialization, observers/macros, and unresolved literal types stay unknown. The
`bridges` command uses a computed string only when all analyzed contexts at that source expression
agree; a wrapper called with different names remains dynamic in bridge-facts v1. See the
[measured scope and comparison](docs/scans/2026-09-value-flow-comparison.md).

The defaults are 512 contexts, 10,000 iterations, 32 values per node, 10,000 heap cells, and call-string
depth 2. `--call-depth` accepts 1 through 8. The command rejects `--level`, `--since`, `--report-format`
and `--strict`.

</details>

### `routes` — export the HTTP requests the app makes

```bash
cartograph routes                                        # library calls, no declarations needed
cartograph routes --wrappers http-wrappers.json          # plus your own wrappers; JSON on stdout
cartograph routes --wrappers http-wrappers.json --include-tests --format text
```

Exports one `route-call` fact per request, which [isthmus](https://github.com/ictechgy/isthmus) matches
against server routes and OpenAPI operations. These libraries need no setup:

| Library | Read without declarations |
|---|---|
| Foundation | `URL(string:)`, `URL(string:relativeTo:)` (RFC 3986 merge when the base is a literal URL), `appendingPathComponent` / `appending(path:)` / `appending(component:)`, URL constants on types, `httpMethod` assignments, `data(from:)` / `dataTask(with:)` / `dataTaskPublisher(for:)` |
| URLComponents | `scheme`, `host`, `port`, `path`, `percentEncodedPath` assigned in the same block before `.url` is read; a conditional assignment or `&components` makes the URL unreadable |
| Alamofire | `request` / `download` / `streamRequest` / `upload(_:to:)` on `AF`, `Session.default` or a property typed `Session`, with `method:` or the method's default verb (`upload` is POST); `URLRequest(url:method:)` and `request.method =`; routers conforming to `URLRequestConvertible` whose `asURLRequest()` appends `path` to a base |
| Moya | types conforming to `TargetType`, directly or through a project protocol: one fact per enum case from the `baseURL`, `path` and `method` switches (a protocol-extension default counts), `rawValue` paths included |

For your own endpoint type or `send(path:method:)` helper, declare which argument is the path in an
[`http-wrappers`](https://github.com/ictechgy/isthmus/blob/main/docs/HTTP-WRAPPERS.md) file. A path that
cannot be proven is marked `dynamic` rather than guessed.

<details>
<summary>Declare your own wrappers (<code>http-wrappers</code> v1 and v2)</summary>

```json
{"format": "http-wrappers", "version": 1, "wrappers": [
  {"language": "swift", "kind": "constructor", "owner": "Endpoint", "name": "init",
   "methodArg": {"label": "method"}, "pathArg": {"label": "path"},
   "methodEnum": {"get": "GET", "post": "POST"}, "pathAnchor": "root"}
]}
```

`owner` is the type (or the module, for a top-level function) and `name` is `init` or the function name.
`pathArg` and `methodArg` point at an argument by `label`, by zero-based `index`, or both. Declare
`methodArg`, `defaultMethod` or both; `methodEnum` maps enum cases to verbs. `pathAnchor` is `root` when
the path starts at the host and `base` when it is appended to a base URL. `service` is optional.

`http-wrappers` v2 also supports an explicit `pathSuffix` list for arguments that add path segments
after the main path:

```json
{"format":"http-wrappers","version":2,"wrappers":[
  {"language":"swift","kind":"constructor","owner":"Endpoint","name":"init",
   "pathArg":{"label":"path"},"defaultMethod":"GET","pathAnchor":"root",
   "pathSuffix":[{"literal":"details"},{"argument":{"label":"segments"},"shape":"array"}]}
]}
```

Each suffix entry describes decoded single path segments. Literal `/` is encoded as `%2F` inside
one segment; use multiple entries to describe multiple segments. A `scalar` argument is exactly one
segment and an unknown value becomes `{}`; an `array` argument is one segment per element, so expansion
requires a known literal/constant array, and unknown length remains dynamic.
Files are limited to 1 MiB, declarations to 32 suffix entries, and expansion to 64 segments.
A dynamic main path stays dynamic and unresolved suffix composition is counted.
Use separate v1 configuration for sibling producers that have not adopted v2.
Constructor label/type inference fixes apply to both v1 and v2; v2 without suffix has the same
behavior as v1 in this version. Wrapper `service` can distinguish configured HTTP services.

When overloads take different path arguments, declare each one:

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
<summary>How overloads and omitted arguments are resolved</summary>

With `PathKind.items` being `"/a/b"`, `Endpoint(pathKind: .items, method: .get)` is `/a/b`, adding
`suffix: id` gives `/a/b/{}` and `suffixes: [id, "x"]` gives `/a/b/{}/x`. A function declaration matches,
like a constructor, only when the call passes its `pathArg`. An unqualified call is not a wrapper call where a
parameter, local variable or local function hides the name. The nearest one decides, so inside the declaring
type a local name that holds the declared function itself (`let send = self.send`) still counts, until another
function may have been assigned to it. Such a call is not followed inside another type, or when the receiver is
a value whose nearest local declaration does not show its type. Calls through local function values omit
argument labels, so functions with labeled parameters may be missed. Among declarations that match a call the
choice is made in this order, so the order they are written in does not matter here:

1. A declaration is ruled out when an overload the call can reach appends a default for an argument the
   declaration does not mention. If that rules out all of them, the path is `dynamic`. When an overload
   that uses no default fits as well, Swift calls that one, but only where both can be called. If the types
   of the arguments and trailing closures, access level, result type, `static`, `mutating` or `async`,
   attributes, generic requirements or `#if` conditions differ, it is not known which one runs.
2. The declarations with the most `pathSuffix` arguments present in the call stay.
3. When those give the same argument as both `scalar` and `array`, the type of the parameter, or the
   literal or constant passed, decides; if neither is known, the path is `dynamic`.
4. The fewest absent arguments win, then the earlier declaration.

Inherited methods and initializers and the ones a protocol extension adds are overloads too, and a call that
uses a label only they have still matches. When not every signature is visible, the types and defaults of the
visible ones prove nothing: step 3 looks at the argument alone, and a call that omits an argument another
declaration lists in `pathSuffix` is `dynamic`. That is the case for a struct built with its memberwise
initializer (including one whose body declares initializers only inside `#if`), a type the sources only
extend, and a type with a supertype outside the sources, except those known to add no member that takes a
path (`NSObject`, `Sendable`, `URLSessionDelegate`, `URLRequestConvertible` and the like). When neither the
owner type nor a signature is in the sources, the declarations are taken at their word.

A `pathSuffix` argument the call omits is decided by the scanned signature, when every matching
overload agrees:

| Omitted argument | Path |
|---|---|
| the overload has no such parameter, its default is `nil` or `[]`, or it is a variadic parameter given no value | nothing is appended |
| the default is a non-empty string literal, or an array of them | the default is appended |
| the default is `""` or not a literal, or the signature is not in the sources, or not every signature is visible | `dynamic` |

</details>

<details>
<summary>When a wrapper path becomes <code>dynamic</code></summary>

An explicit `nil` stays `dynamic`. A path the declaration cannot vouch for is not finalized either:

- An argument the declaration does not mention makes the fact `dynamic`, with the main path as
  `channelPrefix`, when a sibling declaration lists it in `pathSuffix` or its name says path segment
  (`path`, `subpath`, `suffix`, `segment`, `component` and their plurals; not `keyPath`, `filePath` and
  the like) and its type is not known to be something else. `any Encodable` and `Any` can hold a string,
  so they do not count as known. It is counted under `http-wrapper-unresolved:`.
- Any other undeclared `String` or `[String]` argument (`body:`, `token:`) leaves the path alone and is
  listed under `http-wrapper-arguments-unmodelled:`, which isthmus does not treat as a gap. If one of
  them does add a segment, declare it.
- A path property changed after construction through the local variable (`e.suffixes = […]`, `+=`,
  `.append`, also inside a condition or `if let e`) makes the fact `dynamic`. The new value is not
  resolved. Changing the property that holds the `pathArg` argument drops the prefix and the host as
  well, and changing one that holds a `pathSuffix` argument keeps the prefix. Which property that is
  comes from the initializer body (`self.kind = kind`), so it also works for an argument declared by
  position (`{"index": 0}`) or stored under another name; without such an assignment the parameter's
  name is used. A local the value is copied into first (`let copy = value; self.kind = copy`) is followed
  under its own name and is not a property itself; the parameter's name is then used as well. That
  holds inside the scope declaring the local: a name bound by `if let`, `for … in` or `case let` ends
  with its body, and a block's local ends with the block. The result of a call that takes the value
  as an argument (`Kind(rawValue: value.rawValue)`, `String(describing: kind)`) may hold it: a property
  assigned from it counts as well, beside the parameter's name, and so does the property another
  initializer stores such a result in (`self.init(log: String(describing: kind))`), also when only one
  branch of `??` or a ternary is such a result, or when the value is the receiver as well
  (`kind.label(for: kind)`). A value handed to another initializer (`self.init(value: raw)`, `super.init(…)`) is
  followed into that initializer's body; where that body does not show the property either, or the
  target is a struct's memberwise initializer, the label it was passed under and the parameter's name
  are used as well. An argument the call leaves to its
  default is traced like one it passes. An overload Swift is known not to pick is not consulted. When initializers call each
  other in a circle or more than eight deep, or an initializer the call or a `self.init`/`super.init` on
  the way may have reached sits in an extension whose type cannot be resolved (written through a
  `typealias` that cannot be followed, such as one inside `#if` or an alias of an alias), or the call
  or such a delegation fits no initializer it can reach in the sources while a supertype cannot be read
  (`final class Endpoint: Backend {}` with `typealias Backend = Base`, or a superclass outside the
  sources), a change to any property makes the fact `dynamic`. While a supertype cannot be read, an
  initializer counts as the one called only when it is a member of the type the call names, reachable,
  outside `#if`, without `@available`, `async` or a generic constraint, and every argument is a
  literal of the parameter's type; a `self.init`/`super.init` needs such a target whose parameter is
  written with the same type as the one passed on.
- A ternary path argument yields one fact per branch, up to eight; a branch that cannot be read is
  emitted as `dynamic` next to the others. If no branch can be read, the whole expression is one
  `dynamic` fact. A branch that passes a parameter of the enclosing function through is not emitted but
  counted under `http-wrapper-undeclared:`.
- A constructor call of a declared owner without the declared path argument is counted instead of
  disappearing.

Changes made through a stored property, a closure's `$0.suffixes`, an alias or another function are not
seen, and neither is a verb property reassigned after construction.

</details>

<details>
<summary>How verbs, URLs and constants are read</summary>

Arguments bind by label first and position second; an omitted verb takes `defaultMethod`, an enum
case (including the implicit member `.get`) maps through `methodEnum`, and anything else is
`methodDynamic`. Direct `URLRequest` and `URLSession` requests are read too when their verb and path
are statically provable — the verb comes from `httpMethod` assignments in the same body, and a
request that leaves the function unassigned, or that an assignment may not have reached, is
`methodDynamic` rather than a guessed `GET`. A URL name means its nearest declaration, and a URL that
may have been changed before it is used is counted under `route-call-coverage:`. Paths
follow the shared producer rules and their conformance vectors (vendored under `conformance/`): a
whole-segment interpolation becomes `{}`, a query tail and a proven query-suffix local are stripped,
same-file constants are substituted, `URL(string:relativeTo:)` roots `/x` and bases `x`, and
anything else is kept as `dynamic` with the proven `channelPrefix`. Userinfo, query, fragment,
high-entropy segments and webhook paths are removed or masked in every field that carries path
text, including the source expression of a dynamic fact.

Paths can also come from another file in the project: `Paths.users.rawValue`, immutable
`static let` String members, and unambiguous type aliases are resolved across the scanned files.
Literal strings, references to those members and string concatenation are supported. Conditional
declarations, conflicting names, local value/type shadows, non-String members, mutable properties,
cycles and expressions exceeding the depth or path-length limits stay dynamic.
Constructor wrappers select a declaration whose configured path argument actually matches the call.
An implicit path enum case is resolved only when a complete, unambiguous initializer signature
proves its String-backed enum type, including safe project type aliases. Missing or competing
initializer surfaces, inherited/memberwise possibilities, initializers the call cannot reach
(`private` ones called from outside the type, those of another file's `private` type), a called name
that does not resolve to one type where the call is (only that type's initializers count, not those of
a same-named `Other.Endpoint`; a name hidden where the call is by a local `typealias`, type, value,
parameter or function, or a nested type declared inside `#if` beside an outer type of the same name,
does not resolve), a `.init(…)` whose type the context does not write (it is read from a function's
result type or a binding's annotation only, and not from an optional one such as `Other.Endpoint?` or
`Other?.Endpoint`),
a type's own initializers that are all conditional, marked with an
attribute such as `@available`, `async` or generically constrained beside one a protocol extension adds
or a supertype that cannot be read, and generic/local shadows stay dynamic.

</details>

<details>
<summary>How library calls are read</summary>

Each rule follows the library's source and was checked against
the request line a local server actually received (`experiments/http-client-oracle`, 35 requests on
macOS 26.7 with Alamofire 5.12.2 and Moya 15.0.3; a test replays the recording on every run).

Foundation's `appendingPathComponent`, `appending(path:)` and `URLComponents.path` take decoded text
and percent-encode `?`, `#` and `%`, so a Moya `path` of `users/search?draft=1` is sent as
`/users/search%3Fdraft=1` and emitted that way — the join then shows the call never reaches
`/users/search`. A value that may hold slashes (`appending(path: path)`) is not guessed to be one
segment: the fact is `dynamic` with the proven `channelPrefix`. Router facts are attributed to the
**enum case** (or the target type, for a struct target): the index records every reference to the
case, so isthmus trace's reverse traversal reaches `provider.request(.users)` and the callers of a
function that receives the case as a parameter, which call-site attribution could not follow. A switch
arm with `where`, or one the command cannot read, makes that case `dynamic` rather than borrowing
another arm's path. A struct target whose `path` is a stored property is a descriptor filled in by its
callers — declare its initializer in `http-wrappers` (it is counted under `http-wrapper-undeclared:`
until you do); a router type that owns any declared wrapper is left to the declaration, so one request
is never emitted twice. A project that declares its own `Session`, `TargetType` or `URLRequestConvertible`
type is not read with these rules.

</details>

<details>
<summary>Tests, service names, gaps and USRs</summary>

Test sources — `Tests/`, `…Tests` directories and `…Tests.swift` files, judged on the
project-relative path — are skipped and declared `sourceSets: {"tests": "excluded"}`;
`--include-tests` reads them and marks their facts `testSource`. `--service` names the document's
service for isthmus attribution. What the command could not turn into a fact is counted with the
contract's client-side prefixes: `route-call-coverage:` for request URLs it could not read, routers
whose request assembly it could not read, and files importing HTTP clients it does not model (APIKit,
Get, Siesta, RxAlamofire, Apollo, AFNetworking), `url-rewrite-interceptors:` for a custom Moya
endpoint mapping or an Alamofire request adapter that rewrites the URL, `generated-client-unscanned:`
for files importing an OpenAPI generated-client runtime,
`http-wrapper-undeclared:` for functions that pass a parameter through as the path,
`http-wrapper-unresolved:` for a declared wrapper that matched no declaration or no call and for the
wrapper calls described above, and
`ambiguous-base-join:` for a relative path after an unknown base. Entries about calls end with the
places to look at (`sites`: project-relative path, line and enclosing declaration, at most 64). None of these gaps can bound the
paths of the calls they hide, so the document carries no `limitationScopes` and each gap applies to
every declaration, as the contract prescribes for unscoped limitations. The index is optional here: USRs
are attached when one is found, otherwise facts carry qualified names and `missing-route-usrs:`
says why: no index store, a store without this project's declarations, several matching declarations,
none, or a declaration indexed with other argument labels. A store named with `--index-store` that has no declarations of the project fails with exit 2, as it
does for the other commands, unless you pass `--allow-empty-index`. When several modules compile the same
file, a declaration has one USR per module; the fact carries the first in sorted order among those indexed
at the position of the declaration's name in the source, and `route-usrs-multi-module:` names the modules.
If nothing is indexed there, the fact does not take the USR of a namesake, not even of the only one, and counts
as having no matching declaration. That covers a type inside an `#if` no target enables, a local function, and a
declaration whose line moved since the build, which gets its USR back after a rebuild. A function or
initializer indexed at that position with other argument labels (`load(id:)` where the source now says
`load(slug:)`) is the declaration as it was built: its USR is not attached either, also when several
modules indexed it, and it is counted on its own with a request to rebuild. The same flags
`bridges` refuses are refused for the same reason.

</details>

### `bridges` — export native bridge evidence

```bash
cartograph bridges                       # bridge-facts JSON on stdout
cartograph bridges --format text         # one line per fact, for a quick look
cartograph bridges --target flutter      # split one mechanism from a mixed project
cartograph dead --external-retentions .isthmus/retentions.cartograph.json
```

A Flutter handler or a React Native module is called from Dart or JavaScript through a string, so Swift
alone reports it as unused. `bridges` exports those names as `bridge-facts`, isthmus joins them with the
other side, and `--external-retentions` brings the result back:

```console
$ cartograph dead --external-retentions .isthmus/retentions.cartograph.json --explain CameraPlugin
App.CameraPlugin is retained because its member App.init(messenger:) is called from another platform across a bridge, per the external retentions file.
  evidence: dart lib/camera.dart:42 invokes 'takePhoto' on channel 'com.example/camera'
```

`bridges` states facts only. It does not know whether the other side calls a handler.

<details>
<summary>Example output and what counts as a fact</summary>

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

It states facts, not verdicts: it does not know whether anything on the other side calls the
handler. A name that is not a literal is kept with its source expression and `dynamic: true`
rather than dropped, so the consumer can count what it could not join. One level of constant is
followed (`static let name = "…"` used as `FlutterMethodChannel(name: Self.name)`); anything deeper
is `dynamic`. A `case "…"` outside a handler closure counts only inside a function that takes a
`FlutterMethodCall`; it is attributed to the file's single channel when there is exactly one, and
to `null` otherwise. Creating a channel without attaching a handler is not a fact. `limitations`
counts the dynamic names, the unattributed and inferred channels, the Swift handlers with no USR (Swift
not rebuilt since the edit; Objective-C handlers with a name-only symbol are counted under
`objective-c-handlers` instead), the `@objc(Name)` classes assumed to be React Native modules, the
`FlutterEventChannel`s and Pigeon `BasicMessageChannel`s this format does not cover, the
Objective-C handlers that cannot be retained through a retentions file, and a project that mixes
Flutter and React Native.

Fact locations are project-relative and `generatedAt` is normalized to UTC milliseconds. When a
project contains more than one bridge mechanism, pass `--target flutter` or
`--target react-native` before feeding the document to isthmus v0.1. The targeted document reports
the number of omitted facts under the `target-filter` limitation.

`generatedAt` records document extraction time, not source modification or index build time.
The shared v1/v2 contract also permits `sourceModifiedAt` for the newest observed source mtime;
cartograph does not collect that inventory and omits the optional field. Neither timestamp proves
that the compiler index matches the current sources. Keep index freshness evidence and limitations
when joining documents. [Kartograph versions through 0.12.0](https://github.com/ictechgy/kartograph/blob/v0.12.0/index/src/main/kotlin/dev/kartograph/index/BridgeFactScanner.kt) used source mtime for their default
`generatedAt`, so a large cross-producer time difference alone is not evidence of an old build.

The exported `project` is the root's POSIX `realpath`, resolving symlinks so `/tmp` and
`/private/tmp` identify the same project across producers. An unresolvable root is an error.
Fact locations remain relative to the project. Consumers still require exact `project` equality;
normalization does not combine different plugin or monorepo roots.

</details>

<details>
<summary>How Swift names and handler scopes are resolved</summary>

The optional `limitationScopes` bind a `limitationIndex`
to an exact `channels` array. This is an upper bound on the entire gap, never a list of names
merely found in unread code. External-object or factory-supplied Swift handlers produce a scoped
`opaque-handler-bodies` gap only when every affected registration channel is known. Any unknown
channel leaves that gap unscoped; unscoped gaps continue to apply to the whole target. An inline
handler that compares `call.method` in a way the scan cannot read (a dictionary lookup, a prefix
test, a `case let name where …` branch, a helper call) counts the same way, once per handler. A `switch` over
`Method(rawValue: call.method)` is read when `Method` is a `String` enum in the same file that does not
declare its own `init(rawValue:)`. Only the handler's own call argument counts, not `.method` of another value.

Swift bridge-name resolution follows immutable `let` aliases and parentheses within one file
(up to 64 steps), joins `+` concatenation when both sides resolve (a resolved head alone stays
as the name's prefix), resolves a property only ever assigned its initializer's parameter
(`self.x = arg`) through `Type(label:)` call sites, and attributes a handler's `call`-unchanged
one-hop forward (`Task { await handleAsync(call, …) }`) to the registered channel. Mutable
strings, unknown shadowing bindings, other operators, interpolation, disagreeing call sites and
cross-file values remain dynamic. See the [constant/Needle/storyboard checks](docs/scans/2026-09-analysis-blindspots.md).

When a dynamic Swift name comes from a fresh indexed source, `bridges` also runs the bounded
interprocedural value-flow analysis and applies a name only when every analyzed context agrees on
the same exact string. Supported argument, return, callback and memory paths can therefore resolve
names across functions; disagreement, unknown values, unsupported syntax, stale sources and an
exhausted analysis budget remain `dynamic`. See the [interprocedural analysis check](docs/scans/2026-09-interprocedural-flow.md)
for runtime comparisons and scope.

</details>

<details>
<summary>Flutter messages and Pigeon, Objective-C, Expo and React Native events</summary>

**Flutter messages and Pigeon.** `cartograph bridges --messages --target flutter` is a bridge-facts v2 extension for Flutter
`BasicMessageChannel` and Pigeon handlers. It emits `message-handle` facts
without a synthetic method, plus a closure range and the call/reference symbols observed at those
source locations in the compiler index. The existing enclosing setup symbol remains in every fact;
when the range and index evidence are incomplete, consumers must keep the broad setup impact and
report the gap. Dispatch candidates are included only for actual index `overrides` relationships.
The current scope was verified against the public `url_launcher_macos@3.2.2` generated Swift source;
it is not a published compatibility promise for every Pigeon form.

**Objective-C Flutter handlers.** Objective-C Flutter scanning supports direct channel construction, inline handler blocks and
same-file registrar/delegate `handleMethodCall:result:` implementations, including file-local
immutable `NSString *const` names. Positive `isEqualToString:` branches become facts with
`sourceLanguage: "objective-c"` and an actual Clang `c:` USR when the index uniquely identifies the enclosing declaration.
When it cannot — no index for that file, a stale line, or an ambiguous match — the fact still carries the syntactic
qualified name (`Plugin.handleMethodCall:result:`) as a name-only symbol, mirroring Swift facts. The name is deterministic
from the source; a wrong USR is worse than none, and USRs are never guessed. Conditional or macro-dependent
files, rebinding and unsupported delegation remain uncertain. The general `objective-c-sources`
gap stays unscoped even when some literals were extracted. See the [bounded scan results](docs/scans/2026-09-objc-flutter.md).

Retention export needs isthmus 0.8.0 or later: matched Objective-C handlers require actual Clang USRs, and
name-only or missing identities fail with code 2 instead of producing a partial retention document.
Legacy `omittedObjectiveCHandlers` counts remain readable as limitations, but new isthmus output
does not silently omit matched Objective-C handlers. Missing Swift handler symbols also fail.

**Expo Modules.** Within `--target react-native`, Expo Modules are marked with `mechanism: "expo"` on the
name-boundary facts (`module-export`, `component-export`); omitted means core React Native.
A `Module` subclass is recognized by its `definition()` builder (`Name`, `View`,
`Function`/`AsyncFunction`, …) or the `@ExpoModule`/`@JS` macros, gated on
`import ExpoModulesCore` so lookalike names elsewhere stay silent. The module name follows
Expo's rules — `Name(...)`/the macro argument, otherwise the class name — and a `View`
definition exports a component under the module name, which is what
`requireNativeViewManager(moduleName)` looks up. `method-handle` facts carry no `mechanism`
per the exchange contract. A module that defines several `View`s is represented by the first
one — secondary views are only reachable through `requireNativeViewManager(module, viewName)`
and are not separate name-boundary facts.

**React Native events.** `cartograph bridges --rn-events` exports `sendEvent(withName:body:)` from directly declared
`RCTEventEmitter` subclasses importing React, as a separate v2 `react-native-event` document.
Join it with an isthmus 0.8.0+ `extract-js --events` document. Dynamic names remain
unresolved; Objective-C events, Expo module events, wrappers and indirect inheritance are outside
this scan. Run this separately from the default bridge export.

</details>

<details>
<summary>Retentions returned by isthmus</summary>

isthmus hands back `external-retentions`: for each Swift declaration it found a caller for, the USR
and the evidence. `--external-retentions <path>` (or `external_retentions_path` in the
configuration) turns each into a retained root with reason `externalBridge`, and `--explain` quotes
the evidence rather than pointing at the file.

When the other side calls from several locations, `evidence` carries every call site in `callers` (plus
`callersOmitted` for what the producer's cap left out) and `--explain` lists them, keeping the line short
with a `+N more` marker; a single-caller document renders exactly as before.

A path that is configured but missing is a tool failure (exit 2), not a silent no-op: someone who
supplied the file expects it to be applied. `query` lists the file's provenance under
`limitations`, along with how many of its retentions name no declaration in the index — a renamed
handler shows up there before it shows up as a bug.

Optional upstream provenance in the file is kept through analysis and snapshots and never cancels a matched
retention. The file is limited to 16 MiB, and invalid or oversized input fails. Embedders must load it with
`ExternalRetentionStore.load(from:)`. See [0.26.0 in the changelog](CHANGELOG.md) for the format rules.

</details>

### `schema` — export database relation references

```bash
cartograph schema                        # persistence bridge-facts JSON on stdout
cartograph schema --format text          # one line per fact, for a quick look
```

Exports the tables your Swift code names inside SQL strings and database libraries, so that isthmus can
compare them with the real catalog. It reads the sqlite3 C API, GRDB, SQLite.swift, Fluent and uppercase
SQL literals. Core Data, SwiftData, Realm and others are counted under `limitations`, not read.

<details>
<summary>What is read and how SQL is parsed</summary>

A Swift file that runs `sqlite3_prepare_v2(db, "DELETE FROM sessions …")` references a table the
compiler index knows nothing about — the name only ever exists inside a string literal. `schema`
reads those literals out of the sources and writes `relation-use` facts in the same `bridge-facts`
exchange format, with `target: "persistence"`, so [isthmus](https://github.com/ictechgy/isthmus) can join them against the
`relation-decl` facts schemagraph produces from the live catalog: code that references a dropped
table, or a table no code touches, becomes a check finding instead of a guess.

The covered surface is evidence-gated by import: sqlite3 C API arguments, GRDB `sql:` arguments,
`Table(…)` and `static let/var databaseTableName`, SQLite.swift `Table`/`prepare`/`run`, Fluent
`schema`/`query(_:)` and `static let schema`, plus ungated uppercase SQL literals anywhere. Core
Data, SwiftData, Realm and other database frameworks are counted under `limitations` rather than
read — entity names are not SQL catalog relations, and emitting them as facts would produce
diagnostics for declarations that were never supposed to exist. A name used as SQL or as a table is
resolved to the nearest declaration in scope, inherited members included, and only through `let`; a
parent type declared in another file leaves the name `dynamic`. SQL arguments that are not
literals, and relation names that cannot be resolved statically, stay in the document marked
`dynamic` so the join can count what it could not see.

SQL text is read by a token scanner that follows the relation-name rules every persistence
producer shares through the isthmus contract. A `FROM` inside function arguments
(`EXTRACT(YEAR FROM created_at)`, `TRIM(BOTH ' ' FROM name)`, `SUBSTRING(name FROM 2)`; a subquery
inside them still counts), an unqualified name that is a CTE of the same `;`-separated statement
(unquoted names compare case-insensitively, quoted names as written), and the operand of
`IS [NOT] DISTINCT FROM` are not relations: none of them becomes a `relation-use` fact or is
counted under `unjoined-dynamic-relations`. The CTE rule covers the whole statement, so a CTE
named after a table hides that table too — `WITH users AS (SELECT * FROM users …)` drops the real
`users` its body reads.

Like `bridges`, the command attaches the index's USR to the enclosing declaration when it can,
so isthmus retentions can name the function that touches a table. Facts at file scope carry no
symbol. The command refuses `--since`, `--level`, `--report-format` and `--strict` for the same
reasons `bridges` does: the document is a complete boundary export, not a finding.

</details>

## Configuration

Settings live in `.cartograph.yml` in the project root. Run `cartograph init` for a commented template.
Command-line options win over the file, and unknown keys are warnings, not errors.

```yaml
level: module
include: ["Sources/**"]
exclude: ["**/.build/**", "**/*.generated.swift"]

retention:
  retain_public: false            # turn on for libraries
  retain_objc_accessible: true    # on by default; see below
  retain_interface_builder: true
  retain_tests: true
  retain_previews: true
  retain_codable_properties: true
  retain_equatable_properties: true
  retain_hashable_properties: true
  retain_raw_representable_enum_cases: true
  retained_names: ["*.shared"]
  retained_files: ["Sources/Generated/**"]

thresholds:                  # counts 0 or greater, ratios 0 to 1 inclusive (exit 2 otherwise)
  max_cycles: 0
  max_unused_symbols: 0
  max_rule_violations: 0
  max_instability: 0.9       # a fraction, not a percentage (0.9, not 90)
  max_distance: 0.8
  max_efferent_coupling: 8   # distinct nodes one node may depend on (Ce)

baseline_path: .cartograph-baseline.json    # where --baseline READS suppression findings;
                                            # `cartograph baseline` writes only via --write or the
                                            # project-root default, never to this key; once set,
                                            # the file must exist (exit 64 otherwise)
external_retentions_path: .isthmus/retentions.cartograph.json   # from isthmus, see `bridges`
derived_data_path: DerivedData    # where CI put -derivedDataPath
report_format: text               # text json xcode checkstyle github-actions sarif
graph_format: dot                 # dot mermaid json html
strict: false
```

<details>
<summary>Levels and relative paths</summary>

The `level` key is read only by `graph`, `cycles`, `metrics` and `rules`. `dead` and `query` always work
at symbol level, and `dataflow` uses its own value graph.

Relative paths in the file — `index_store_path`, `derived_data_path`, `baseline_path` and
`external_retentions_path` — resolve against the project root wherever the command runs, so
`cartograph check --project ios` from a monorepo root reads `derived_data_path: DerivedData` as
`ios/DerivedData`. The same paths given on the command line (`--index-store`, `--derived-data`,
`--baseline`, `--external-retentions`) resolve against the current directory.

</details>

## Retention rules

Some code is used only at run time, where the compiler index cannot see it: selectors, synthesized
`Codable`, Interface Builder connections. These rules keep such code, and `dead --explain` tells you
which rule applied. When in doubt, Cartograph keeps the declaration.

For a library, turn on `retain_public`. It is off by default, so a public API with no caller in the
repository is reported as unused.

<details>
<summary>Everything that is kept, and why</summary>

| Kept | Reason |
|---|---|
| `@main`, `@UIApplicationMain`, `@NSApplicationMain` and the type's `main()` | entry point |
| Every top-level declaration in `main.swift` — functions, types and variables alike | entry point: top-level code runs from that file, so an unused helper declared there is never reported; `dead --explain` says so |
| `XCTestCase` subclasses and no-argument `test…()` methods | XCTest |
| `@Test`, `@Suite` | swift-testing |
| `public` / `open` when `retain_public` | public API |
| `@objc`, `@objcMembers` (cascading to members), Clang `c:` USRs | Objective-C runtime |
| `@IBOutlet`, `@IBAction`, `@IBInspectable`, `@IBSegueAction` | Interface Builder |
| Types named by `customClass` in a `.xib` or `.storyboard` | only Interface Builder references them |
| Cases of raw-value and `CaseIterable` enums | `init(rawValue:)` and `allCases` are dynamic — only once the enum itself is reachable |
| `CodingKeys` cases | synthesized `Codable` |
| `wrappedValue`, `projectedValue`, initializers and `static subscript(_enclosingInstance:…)` on `@propertyWrapper` types | wrapper contract |
| `build*` on `@resultBuilder` types | builder contract |
| Stored properties of `Codable` types | synthesized coding leaves no reference |
| Cases of `Codable` enums without raw values (`retain_codable_properties`) | synthesized decoding creates them by name |
| Stored properties of `Equatable`/`Hashable` (and `Comparable`) types | synthesized `==`/`hash(into:)` leaves no reference |
| Members that override or satisfy a declaration outside the analyzed code | the framework calls them — the owning type is not kept by this rule |
| `dynamicallyCall(withArguments:)`, `dynamicallyCall(withKeywordArguments:)` instance methods on `@dynamicCallable` types, on types that inherit the attribute from a superclass or protocol, and on the superclasses and protocols those types inherit the methods from | the compiler calls them for `value(1)` — only once the declaring type itself is reachable. A protocol whose extension declares them is also reached from a live type that can be called and conforms to it in an extension (`extension Sum: Lending {}`), its own or a superclass's; other protocols named in that extension are not |
| `subscript(dynamicMember:)`, `@_dynamicReplacement`, `dynamic` | dynamic dispatch |
| Compiler-synthesized declarations | you cannot delete them — they do not keep their type alive either |
| `// cartograph:ignore`, `// cartograph:ignore:all` | you said so |
| `retained_names`, `retained_files` globs | you said so |
| Declarations whose source cannot be read (permissions or I/O failure) | retention annotations are unknown (`sourceUnavailable`); restore access and rerun |
| Declarations named in `--external-retentions` | another platform calls them across a bridge; `--explain` quotes the evidence |
| Declarations used by a Git-ignored source the compiler indexed (gitignored R.swift, SwiftGen or Sourcery output) inside the `include`/`exclude` scope; build-tool plugin output under `.build` or `DerivedData` is not examined | the caller is outside the analysis scope (`ignoredSourceReference`) |

</details>

<details>
<summary>How the rules behave: defaults, enums, conformances and protocols</summary>

Compiler requirements and runtime use are separate. A compiler-observed macro reference keeps
the macro even when its annotated owner is unreachable. Likewise, an annotation still present
in source can require a property wrapper or result builder and its contract members to compile.
Keeping those declarations does not establish runtime reachability of the owner that uses the
annotation. Removing an unreachable owner and removing only its required declaration are different
edits; `unreachable` is not a deletion recommendation.

**`retain_objc_accessible` is on by default.** Keeping `@objc` code avoids false positives in
mixed-language UIKit projects. Periphery defaulted it off.

**`retain_equatable_properties` and `retain_hashable_properties` also default to on.** Periphery
defaults both off. A stored property whose only reader is the synthesized `==` or `hash(into:)`
leaves no index evidence, so keeping it is the conservative side; turn them off when you want such
properties reported. These two reasons apply only when the containing type is reachable.
A nested, never-created `Equatable` or `Hashable` type cannot retain an otherwise unused outer
type through its stored properties. `Codable` and explicit retention rules remain separate.

**Enum cases do not keep their enum alive.** `init(rawValue:)`, `allCases` and synthesized decoding
create cases nobody names, but only for code that names the enum, so an enum nothing refers to is
reported once, as the enum. A case that is used by name does keep its enum, also when the only use
is in a Git-ignored source the compiler indexed. `CodingKeys` stay unconditional: synthesized coding
leaves no reference to them, so their owner never looks reachable.

These conformances are read from the compiler index as well as the inheritance clause, so they also
apply when written as `Swift.Codable`, as a composition (`Codable & Hashable`), through a type alias
(`typealias Model = Codable & Hashable`), or through a project protocol (`protocol APIRequest:
Encodable` followed by `struct Login: APIRequest`). A superclass's conformance does not reach
properties a subclass adds, because synthesized coding does not read them.

Protocol requirements are handled by walking override relations in reverse: if a requirement is
called, every implementation of it is reachable — but only once the implementing type itself is
reachable, so a type that is never constructed does not resurrect everything it calls.

A direct call to a concrete implementation does not establish use of its protocol requirement.
Actual requirement calls still activate eligible implementations and protocol-extension defaults;
requirement refinement and class override chains remain traversable. Framework contracts outside
the selected graph remain conservative.

The compiler's broad `dynamic` occurrence role is distinct from Swift's explicit `dynamic` modifier.
Cartograph refines that role only with a unique exact source identifier match and understood
attributes. Explicit `dynamic`, dynamic replacement, Objective-C exposure, and unknown macro/source
contexts remain protected. Uncalled ordinary extension helpers can therefore be reported without
turning off those safeguards.

With `--retain-public`, protocol requirements and enum cases inherit their enclosing declaration's
access, and explicitly access-qualified extensions supply their members' default access. Ordinary
members of a public class or struct still default to internal. Individual extension members can
override the extension's default access.

</details>

### Known limitations

- **Only compiled code exists.** An `#if` branch you did not build is invisible, and edits count after
  the next build.
- **Run-time dispatch is partly visible.** Objective-C message dispatch and dynamic names are not fully resolved.
- **Callers in other languages are unknown** until isthmus joins them.
- **Interface Builder outlets are all kept**, connected or not.
- **An assignment counts as a use** in `query` and `impact`, even though `dead` warns about `assign-only` properties.
- **Directory symlinks that leave the project root are not followed.**

Each run also counts the gaps it found in your project under `limitations`.

<details>
<summary>Local functions, freshness, previews and Objective-C</summary>

- **Local-function refinement requires source and index evidence.** For fresh source, Cartograph
  can recover named locals inside functions, methods, initializers, and deinitializers when an
  unambiguous lexical call or function-value reference chain starts at the exact indexed owner.
  `query`/`impact` then show the local as the direct consumer and the outer function at its actual
  transitive depth. Closures keep their nearest named owner. Synthetic local keys use
  `cartograph:local-function:` in the existing `usr` field; these are Cartograph keys, not compiler
  USRs, and change when the local declaration's line/column changes. They can be queried again.
  Uncalled or recursive-only locals, shadowed/overloaded names, unsupported macros/conditional
  compilation, and stale or undated files retain the compiler's outer projection. Their observed
  count is reported as `local-function-projection`; inspect source for exact ownership in those
  cases. Property/subscript accessors are not refined. Custom edge filters excluding calls,
  references, or containment disable refinement. Default type/file/module rollups stay unchanged; symbol graphs can now
  show actual recursion between promoted locals.

- **File-level freshness is not build-configuration completeness.** The oldest observed covering
  unit exposes partial rebuilds of the same file, including scoped header dependencies. It cannot
  reveal configurations never indexed. Obsolete units may keep a file stale or missing until a fresh
  index removes them. Legacy snapshots without oldest-unit metadata use the prior latest-date
  fallback and cannot establish multi-context freshness. Files without a known unit are reported separately.

- **`#Preview` macro bodies.** Types used only inside a `#Preview` block are kept only when the
  compiler recorded the reference during macro expansion. `PreviewProvider` conformances are
  detected directly; `#Preview` is not.
- **Interface Builder connections are not matched individually.** Every `@IBOutlet` and `@IBAction`
  is kept when `retain_interface_builder` is on, whether or not a xib actually connects it, so
  disconnected outlets are not reported. Custom classes *are* matched by name.
- **Objective-C uses compiled Clang index evidence.** The graph includes declarations and
  references from `.m`/`.mm` implementations and applies external retentions using actual `c:` USRs.
  Headers are not separately scanned and runtime message dispatch is not completely resolved.
  The conservative `retain_objc_accessible` default remains; unindexed sources remain a gap.
- **Assignment still counts as a use in the graph.** `dead` reports a property that is only ever
  assigned as an `assign-only` warning, using the read/write roles the index records (see `dead`).
  The graph itself has one `reference` edge kind, though, so `counter.neverRead = 1` still makes
  `bump()` a user of `neverRead`: `query` answers `reachable`, and `impact` and `graph` show the
  edge. Read the warning together with those answers rather than expecting them to agree.

</details>

<details>
<summary>Analyzing an untrusted repository's <code>.git</code></summary>

`--since` (on every command that accepts it) and the
default `language-traversal` revision run `git` inside the repository under analysis. A repository
distributed with its `.git` directory can point git at commands of its own choosing, so these
read-only lookups disable repository-configured content filters (`clean`/`smudge`/`process`),
external `diff`/`textconv` drivers, `fsmonitor`, commit-signature display and submodule
configuration, and never re-read the working tree through a filter. They also never fetch a
missing object from a partial clone's promisor remote (`GIT_NO_LAZY_FETCH=1`), because that fetch
runs commands the repository's configuration chooses (`remote.<name>.uploadpack`,
`core.sshCommand`, an `ext::` URL); an empty `GIT_ALLOW_PROTOCOL` covers git versions that do not
know that variable. Every inherited `GIT_*` variable is dropped first: inside a git hook `GIT_DIR`
would otherwise answer for another repository. That includes `GIT_CONFIG_*`, so put settings such as
`safe.directory` in a git configuration file. git's standard input is `/dev/null`, so a setting that
reads it (`include.path=/dev/stdin`) can neither wait for nor consume the caller's input; the same
holds for the `git ls-files` that selects sources. A lookup that has not finished after 300 seconds,
or that writes more than 256 MiB, is stopped and fails. As a result a tracked file that is byte-identical but
stat-changed (for example in a copied working tree, until git refreshes its index) is reported as
changed; a file a filter normalized, such as Git LFS, looks changed and makes the traversal omit
its `HEAD` revision; a submodule makes the traversal omit the revision; and a filter driver whose
name cannot be disabled, or an object a lookup needs that the clone does not hold (an old tree in
a treeless `--filter=tree:0` clone, say), makes `--since` fail and the traversal omit the
revision. A blobless clone (`--filter=blob:none`) works as before. If a submodule holds sources
you need analyzed, pass `--revision` yourself. git still runs — its own SECURITY notes warn that
no git command is safe on a fully attacker-controlled `.git`, so analyze a `git clone --no-local`
copy when in doubt — and your user-global git configuration is otherwise trusted. Refusing the
fetch needs git 2.45 or a May 2024 security release of an older line (such as 2.39.4 or 2.44.1);
an older git ignores the setting and still fetches.

</details>

<details>
<summary>Directory symlinks that leave the project root</summary>

A directory symlink whose
target resolves outside the project root (`Sources/App/vendor -> ../shared`, `-> /`) is skipped by
every walk of the project, so the sources, headers and Interface Builder documents behind it are
never read: their facts are absent from `dead`, `query`, `impact`, `check`, `routes`, `bridges`,
`schema` and `dataflow`, and a declaration called only from there can be reported unreachable.
Each `limitations` list counts such links outside your excludes as
`symlinked-directories-outside-root`, with their project-relative paths. Cartograph treats it like a
missing source: `impact --format language-traversal` proves no `bound` dispatch and
`affected --format xcodebuild` prints no selectors. isthmus, by contrast, does not read that prefix
as a coverage gap, so a link planted in the repository cannot soften an isthmus check.
To analyze shared code reached this way, run with `--project` at a directory that contains both.
Symlinks that stay inside the root are followed as before, and file symlinks are still read
wherever they point.

</details>

<details>
<summary>Workspaces, local packages and ignored or generated sources</summary>

Build the workspace scheme and all relevant local-package targets, then pass that build's index
with `--index-store`. Automatic selection uses store/unit-directory recency, not target coverage;
when several candidates exist, output records the selected path, candidate count, and rule.
Compare `unindexed-sources`, stale/missing paths, and known local targets before relying on absent
callers or import-removal candidates. SDK/binary dependencies can legitimately have no local source
units. PBXSourcesBuildPhase/SwiftPM target membership is not fully reconstructed; unresolved coverage
continues to block narrowed `xcodebuild` selection. Run the whole suite when selectors cannot be verified.

For a standard local SwiftPM `.../index/store`, Cartograph reads only the adjacent configuration's
`description.json` (8 MiB cap), without executing `Package.swift`. A command must explicitly name
the selected index and existing local Swift sources before `build-module-coverage` can name a module
whose expected sources lack captured unit timestamps. Excluded sources, conflicting command membership,
stale metadata and unsupported input stay distinct. This is an observation against build metadata, not
proof of current target membership, definition coverage or build freshness. SDK/binary modules without
local sources are not marked missing. Xcode stores and compiler `out` overrides have no such mapping.
The description also participates in session invalidation; absence of a warning is not a coverage pass.

Git-ignored untracked sources and nested repositories are excluded from discovery; tracked files
take precedence over ignore rules. Exclusions are reported and do not prove build completeness.
When Git cannot list a repository (a 5-second limit, a 16 MiB output budget or a Git error), every
source under the root is walked instead and `source-discovery-git-unavailable` reports why, because
ignored files are then included and results can differ from a run where Git succeeded.
When the compiler indexed an ignored source (gitignored generated code), the declarations it uses
are retained as `ignoredSourceReference`; the ignored file itself still adds no findings, cycles or
layer edges. An ignored file that `include`/`exclude` filters out is not followed. The default
excludes `**/*.generated.swift` and `**/Generated/**` match R.swift's `R.generated.swift` and common
Sourcery and SwiftGen outputs, so declarations used only there are still reported, and
`source-discovery-exclusions` counts such files and names the patterns that matched them. To follow
them, set `exclude` without the matching pattern; tracked files that match it are then analyzed too.
Discovery never walks build directories such as `.build` and `DerivedData`, so the output that
SwiftPM and Xcode build-tool plugins (including the R.swift, SwiftGen and Sourcery plugins) write
there is neither followed nor counted: declarations used only by plugin output are reported.
Generated DI files can connect real callers. After reviewing their role, use
`retention.retained_files: ["Sources/Generated/**"]` to retain declarations without discarding edges.
A generated-looking name or a human-maintained design-token file is not automatically hidden.

For explicit native macOS Swift workspaces, [capture v3](docs/XCODE-AFFECTED-SCOPE.md#explicit-multi-project-workspace-receipt-v3)
binds up to 32 projects and 16 finite local packages, including shared workspace-level packages
and multiple dependencies per project, cross-project target/product
identities and actual compiler/record/link evidence. Use `--workspace Example.xcworkspace` with
`Scripts/cartograph-xcode-scope.py`, then consume its exact `--target-scope` and index path.
Unknown membership still refuses selectors and preserves the original excluded-path warnings;
this does not establish support for an unobserved private workspace or iOS/UI tests.

The iOS Simulator target scope (v4) is a bounded development profile. See its
[support boundaries and validation gaps](docs/XCODE-AFFECTED-SCOPE.md#ios-simulator-v4-development-draft).

</details>

## CI

```yaml
- run: swift build
- run: cartograph check --strict --report-format github-actions
```

Exit codes tell "your code has problems" from "the tool did not run":

| Code | Meaning |
|---|---|
| `0` | Success |
| `1` | Findings with `--strict`, or a configured threshold exceeded |
| `2` | Tool failure — no index store, an index that knows nothing about this project, unreadable index, invalid configuration |
| `64` | Usage error — unknown option, unknown subcommand, invalid value, or a flag combination the command cannot honor |

The SwiftPM plugin keeps only zero and non-zero. Use the binary or the official action when a script
must tell these codes apart.

### The official action

The composite action downloads a release binary, builds the index, runs one gate and uploads the SARIF
report to code scanning. It is
[on the Marketplace](https://github.com/marketplace/actions/cartograph-swift-analysis?version=action-v1.0.0).

```yaml
name: Cartograph
on: [push, pull_request]
permissions:
  contents: read
  security-events: write          # needed for upload-sarif
jobs:
  cartograph:
    runs-on: macos-15             # Cartograph loads libIndexStore from the Xcode toolchain
    steps:
      - uses: actions/checkout@v7
        with:
          fetch-depth: 0          # --since needs the base commit
      - uses: ictechgy/cartograph@action-v1.0.0
        with:
          command: check
          version: 0.32.0
          args: --since ${{ github.event.pull_request.base.sha || github.event.before }}
```

`action-v1.0.0` is the action release and `version: 0.32.0` selects the CLI binary. Pin both for a
repeatable setup.

**`action-v1.0.0` does not verify the binary it downloads**, has no `sha256` input, and leaves `args` to the shell's
word splitting and globbing. The input table and the checks below describe the action on `main`.

<details>
<summary>Inputs and outputs</summary>

| Input | Default | Meaning |
|---|---|---|
| `command` | `check` | `check` (dead + cycles + rules together), `dead`, `cycles` or `rules` |
| `args` | — | Extra arguments, for example `--limit 500`, split with shell-like quoting and never expanded |
| `version` | `latest` | Release tag to download, or `latest` for the newest release (logged as a notice) |
| `sha256` | — | SHA-256 of `cartograph-<version>-macos-universal.tar.gz`; any other archive fails the step |
| `binary` | — | Path to an existing binary; skips the download |
| `project` | `.` | Project root; the index store is discovered from it |
| `build` | `swift` | `swift build` before analyzing, or `none` when you build yourself |
| `sarif-file` | `cartograph.sarif` | Where to write the SARIF 2.1.0 report |
| `upload-sarif` | `true` | Upload to code scanning (requires `security-events: write`) |
| `fail-on-findings` | `true` | `false` reports without failing the step |

Outputs: `exit-code` (the raw CLI code, including `64` for usage errors), `sarif-file` and `sarif-id`
(GitHub's upload receipt, empty when upload is disabled). The action
fails with a clear message on a non-macOS runner, because the tool loads `libIndexStore` from the
Xcode toolchain. Building with `xcodebuild`? Set `build: none` and either pass your binary through
`binary` or install Cartograph yourself and keep the manual commands below.

</details>

<details>
<summary>Download checks, <code>args</code> and choosing a tag</summary>

Every download is checked against the SHA-256 digest GitHub recorded for the release asset, and
only the `cartograph` executable is extracted; a missing or different digest, or an executable that
is not a regular file, fails the step before anything runs. The recorded digest catches a corrupted
or mismatched download, but GitHub computes it again when a release asset is replaced, so `sha256`
is what pins the archive: copy the asset digest from the release page without its `sha256:` prefix.
With `version: latest` the action logs a notice naming the release it used. The action gives
`GH_TOKEN` only to the step that reads the release; the downloaded binary first runs, as
`--version`, in a step without it.

`args` is split into words with shell-like quoting (Python `shlex`, as in the GitLab component),
but no shell evaluates it: `$`, backticks and glob characters stay literal, and
`--exclude "UI Tests/**"` reaches the CLI as one pattern. An unclosed quote or a trailing backslash
ends the step with `exit-code` `64` before the CLI runs.

`@main` tracks the development branch. Marketplace's default "Use latest version" follows the
repository's latest CLI release, so select `action-v1.0.0` for the action release. The action rejects
unexpected exit codes and missing reports, and never uploads a report left by an earlier run. The
[integration workflow](.github/workflows/action-sarif.yml) uploads actual corpus findings; the
[validation notes](docs/ACTION-CORPUS-CACHE.md) separate local checks from GitHub acceptance.

</details>

<details>
<summary>Upload SARIF without the action</summary>

```yaml
- run: cartograph dead --report-format sarif -o cartograph.sarif
- uses: github/codeql-action/upload-sarif@v4
  with:
    sarif_file: cartograph.sarif
```

</details>

### GitLab CI/CD component

[Cartograph CI in the GitLab Catalog](https://gitlab.com/explore/catalog/ictechgy/cartograph-ci)
runs the same analyzer on a macOS runner and publishes Code Quality findings alongside the native report:

```yaml
include:
  - component: gitlab.com/ictechgy/cartograph-ci/cartograph@1.0.0
    inputs:
      runner-tags: [macos]
```

The component does not provision a runner; yours must already be available to the project. Its default
CLI is pinned to `0.20.0`, with its archive checksum. See the
[component guide](https://gitlab.com/ictechgy/cartograph-ci/-/blob/1.0.0/README.md)
for build inputs, report-only mode, analysis limitations and GitLab report views.

## Architecture

Dependencies flow one way only:

```
CartographCore  ←  Config · Syntax · Analysis · Export · IndexStore  ←  Kit  ←  CLI
```

| Module | Responsibility |
|---|---|
| `CartographCore` | Graph model, index abstraction, configuration types. No external dependencies. |
| `CartographConfig` | `.cartograph.yml` loading (Yams). |
| `CartographSyntax` | Accessibility and attributes via SwiftSyntax. |
| `CartographAnalysis` | Cycles, reachability, retention, metrics, layer rules, baseline. |
| `CartographExport` | Graph renderers and diagnostic reporters. |
| `CartographIndexStore` | The only module that touches IndexStoreDB. |
| `CartographKit` | Pipeline assembly. Ships as a library so you can embed it. |
| `cartograph` | Argument parsing and exit codes. |

Only `CartographIndexStore` knows IndexStoreDB exists, so the analysis is tested on hand-written
snapshots. CI enforces 90% line coverage.

### Embed it as a library

`CartographKit` is a public library product. Its query API returns values, not rendered text:

```swift
import CartographKit

let service = CartographService(configuration: configuration)
let context = try service.loadContext()          // reads the index once

let (graph, cycles) = service.cycles(in: context)
let (_, unused) = service.unusedCode(in: context)
let (_, metrics, _) = service.metrics(in: context)
```

<details>
<summary>Command API, async loading and macOS 14</summary>

Baselines, thresholds and output formatting are CI policy and live in the separate command API
(`detectCycles()`, `detectUnusedCode()`, …), so a programmatic caller never has to parse a table.

Async embedders can use `try await IndexStoreProvider(configuration: indexConfiguration).loadSnapshotAsync()`
to keep blocking disk/database work off the Swift cooperative executor. The existing synchronous
`loadSnapshot()` API remains available. On macOS 15+, its upstream async library loader uses a dedicated
task executor; on macOS 14, call the async entry from Swift tasks instead of blocking those tasks with
the synchronous API. The raw reader's async-to-sync library/store opening bridge has a 30-second wait
budget and fails without returning a partial snapshot. The database-backed mode's preceding synchronous
database initialization and the entire record scan are outside that budget. A C opening call that stalls
on the shared serial loader queue can delay later requests until they time out; requests are not isolated
from that stall and the queue is not forcibly reset. Cancellation is cooperative;
the async entry delivers cancellation after the blocking read returns, without claiming that C work
was interrupted. The minimum supported deployment target remains macOS 14; newer-runner validation
does not establish macOS 14 runtime coverage.

</details>

<details>
<summary>Source migration notes for 0.28 and 0.29</summary>

Rebuild embedding clients against the new library. Ordinary calls keep their default arguments, but
captured initializer or function references may need their types updated. [CHANGELOG.md](CHANGELOG.md) has the full scope.

- **0.29:** snapshot v2 adds optional `inputFingerprint`, and impact v1 adds optional `input`. Older
  captures leave fingerprints unknown, and older decoders may drop the new fields. An externally
  supplied `AnalysisContext` has no fingerprint. Snapshot v1/v2 inputs remain readable. When adapting
  MCP responses, keep the whole `before`/`current` comparison and its session metadata.
- **0.28:** optional `IndexedSymbol.compilerUnitTest` separates a compiler observation from syntax-based
  retention; `false` is not proof of a non-test. The graph-only `XCTestIdentifier.identifier` overload
  now returns `nil`; pass `XCTestIdentityFacts` from the same snapshot instead. Those facts describe
  framework identity, not test-target membership.

None of these fields authorizes skipping tests.

</details>

## More documentation

| Topic | Document |
|---|---|
| Changes in each release | [CHANGELOG.md](CHANGELOG.md) |
| Query evidence fields | [QUERY-EVIDENCE.md](docs/QUERY-EVIDENCE.md) |
| Target scope, `dead --file-summary`, `--generated-suggestions`, `--limitations summary` | [FOLLOWUP-REVIEW.md](docs/FOLLOWUP-REVIEW.md) |
| Captured Xcode test scope | [XCODE-AFFECTED-SCOPE.md](docs/XCODE-AFFECTED-SCOPE.md) |
| Enum expansion review | [ENUM-CHANGE-REVIEW.md](docs/ENUM-CHANGE-REVIEW.md) |
| Runtime discovery and contracts | [RUNTIME-CONTRACTS.md](docs/RUNTIME-CONTRACTS.md) |
| Verified fixes and recovery | [FIX-VERIFICATION.md](docs/FIX-VERIFICATION.md) |
| How the project is validated and measured | [Workflow validation](docs/WORKFLOW-VALIDATION.md), [IndexStoreDB comparison](docs/evaluation/indexstore-cli-benchmark.md) |

## Coming from Periphery

[Periphery](https://github.com/peripheryapp/periphery) was the best unused-code detector Swift had. Its
open-source repository is archived, and development continues as a separate
[commercial product](https://periphery.pro). Cartograph is not a fork. Its retention rules build on what
Periphery learned, and the graph answers more than "what is unused".

<details>
<summary>Compare with the archived open-source version</summary>

| | Periphery (archived OSS) | Cartograph |
|---|---|---|
| Dead code | ✅ the product | ✅ reachability from tagged roots |
| Why is this retained? | not answerable | `dead --explain` prints the reason or the path |
| Circular dependencies | — | ✅ with the weakest link to cut |
| Architecture metrics | — | ✅ Ca, Ce, instability, abstractness, distance |
| Layering rules in CI | — | ✅ ArchUnit-style rules in YAML |
| Who uses this symbol? | not answerable | `query` answers both directions as JSON |
| What will this change affect? | — | `impact` finds direct and transitive consumers before editing |
| How does a value reach this function? | not answerable | `dataflow` returns bounded interprocedural contexts as JSON |
| Callers in Dart or JavaScript | invisible | `bridges` exports the Swift side of a platform channel; `--external-retentions` reads the join back |
| Which tables does this code touch? | invisible | `schema` exports `relation-use` facts for isthmus to join with the SQL catalog |
| Which server routes does the app call? | invisible | `routes` exports `route-call` facts (URLSession, URLComponents, Alamofire and Moya without declarations) for isthmus to join with server routes and OpenAPI operations |
| Runtime or dispatch-only risk | — | `impact` marks runtime review targets and dispatch contracts |
| Graph export | — | ✅ DOT, Mermaid, JSON, self-contained HTML |
| SARIF for code scanning | — | ✅ |
| `@objc` retained by default | ❌ opt-in | ✅ on by default |

</details>

## Contributing

See [CONTRIBUTING.md](https://github.com/ictechgy/cartograph/blob/main/CONTRIBUTING.md). Agents working in this repository should read
[AGENTS.md](AGENTS.md) first. Documentation and user-facing output are in English, and source comments are
in Korean. Pull requests may be written in either language.

## License

MIT. See [LICENSE](LICENSE). Cartograph is an independent project. It is not affiliated with Periphery or Apple.
