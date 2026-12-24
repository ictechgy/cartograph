# False-positive corpus

Patterns that produced false positives in real code, kept as a fixture that actually compiles.

`LocalFunctions.swift` reproduces Kingfisher's omitted named-local consumer: an outer function
uses a handler, which uses a local consumer, which calls the target. The CLI harness requires
that exact depth-1/2/3 chain. The previous binary fails by returning only the outer function
at depth 1. Whole dead-code lists must remain unchanged, so attribution cannot break liveness.

Unit tests run on hand-built snapshots, so they cannot check what the compiler really writes into
the index store. Every false positive found in this repository lived exactly there. `Scripts/verify-fixtures.sh`
builds this package and compares the whole finding list, in both directions: a new false positive
and a lost detection are equally a failure.

The package uses SwiftUI, deliberately. A hand-written property wrapper does **not** reproduce the
symbol shape that matters: the compiler emits `$name` as a separate implicit symbol only for
wrappers like `@State`, and that split is precisely what the false positive was about. The first
version of this fixture used a local wrapper and passed while the bug was reinstated — it proved
nothing. Building against SwiftUI measured at 7 seconds, so fidelity won.

| File | Pattern | Was reported as unused |
|---|---|---|
| `PropertyWrappers.swift` | a property read only through `$projected` | the wrapped property |
| `PropertyWrappers.swift` | a wrapper on a class property, which the compiler reads and writes through `static subscript(_enclosingInstance:wrapped:storage:)`, and a call through a `@dynamicCallable` value; found in the 2026-12 parallel review of cartograph 0.30.0 (`e69bfc5`) | the subscript and everything only it calls, and `dynamicallyCall(withArguments:)`; an ordinary subscript and method beside them, members that only share the `dynamicallyCall` name (another label, `static`, a property) and a `@dynamicCallable` type nobody creates stay reported |
| `Accessors.swift` | calls inside a getter and a `willSet` | the callee |
| `Enums.swift` | a case consumed only through `allCases` | the case |
| `Names.swift` | `` `default` ``, `init?(rawValue:)` | analysed as internal, then unused |
| `Names.swift` | a local shadowing a member name | the member lost its facts |
| `Names.swift` | a generic parameter | reported as a dead type alias |
| `CorpusApp/main.swift` | top-level statements | the whole executable |
| `Bridges.swift` | a Flutter method-call handler that only Dart invokes | the handler's type, until `--external-retentions` supplies the caller |
| `Bridges.swift` | the standard `FlutterPlugin` shape: `addMethodCallDelegate(instance, channel:)` plus `handle(_:result:)` | the handler method; the registration call names the channel without guessing, and the retention round-trips by the method's real USR |
| `Bridges.swift` | a handler passed as a method reference, `setMethodCallHandler(handleCall)` (audioplayers) | the arms of that method had no channel |
| `SynthesizedConformance.swift` | `Encodable` inherited through a project protocol (`protocol APIRequest: Encodable`), a `Codable & Hashable` type alias, and cases of a `Codable` enum without raw values; found in the 2026-11 family review of cartograph 0.30.0, where the inheritance-clause text check missed them | the stored properties read only by synthesized coding, and the cases created only by synthesized decoding |
| `ConditionalImport.swift` | an unconditional `import Combine` used only inside `#if os(iOS)`; the macOS index sees no use (same review) | the import, which `fix --apply` would remove and break the iOS build |
| `CorpusObjC/RNCalendar.m` | an Objective-C source with React Native export macros | Clang declarations enter the graph; bridge facts carry actual class/method USRs, while Objective-C runtime gaps remain in limitations |

`expected-bridges.json` is the `bridges` output with the generation time, tool version and project
path replaced by placeholders; it pins that the literal found by syntax gets the USR the compiler
actually wrote. `external-retentions.json` is the file isthmus would hand back for that handler, and
`expected-unused-with-retentions.txt` is the report once it is applied. The script also checks that
the two reports differ — a retentions file that changes nothing has silently failed.

`lib/camera.dart` is not part of the SwiftPM build. It gives dartograph a real caller under the same
project root, so isthmus can run both producers and return retention evidence without rewriting
either document's `project` field.

The `CorpusObjC` target verifies actual Clang declarations in the graph, source-language
markers and class/method identities in bridge facts, and the remaining `objective-c-sources`
limitation. Its module/method macro identities are checked in the complete expected bridge
document. An absent or ambiguous compiler identity remains unresolved.

`expected-unused.txt` lists what *should* be reported. `verify-fixtures.sh` also runs with
`--retain-public` and compares against `expected-retain-public.txt`: every declaration a consumer
could reach is `public`, so any declaration whose syntax facts failed to attach would lose that
`public` and surface as a new line. What remains in that file is declared `private` on purpose, or
is internal and reached from a public entry point (`Bridges.swift`).

## Retention.swift — both directions in one file

The other files here are false positives: shapes that must **not** be reported. `Retention.swift`
holds both directions, because the rules it exercises were narrowed rather than widened and a
narrower rule fails silently — the corpus keeps passing while the tool stops reporting something.

Reported on purpose: a `View` nobody draws (HealthMap had five, including `CourseTag` and
`CourseThumbnail`), the same shape written as `extension X: View` so the two spellings cannot drift
apart, an `Equatable` enum nobody constructs (HealthMap's `HealthMapListSectionState`, whose four
cases used to be reported one by one while the enum itself was not), and a struct kept alive only by
its synthesized memberwise initializer (`NotificationPreferencesController`).

Also reported on purpose, from the 2026-12 parallel review of cartograph 0.30.0 (`e69bfc5`): a raw-value
enum and a `CaseIterable` enum nothing refers to. `init(rawValue:)` and `allCases` used to keep the cases,
and the cases kept the enum, so neither was ever reported.

Retained on purpose, in the same file: a view used only inside another view's body, a struct built
only through its memberwise initializer, and a type used only as an enum case's associated value. So are
the cases of an enum created only through `init(rawValue:)`, and `CodingKeys` whose conformance is written
through a type alias or a project protocol: synthesized coding leaves no reference to them, so treating
them as plain raw-value cases would report the keys of a live type.
The users live in `exerciseRetentionShapes()` inside the module rather than in `main.swift`, because
a synthesized initializer is internal and giving these types an explicit `public init` would delete
the very shape the case exists to test.

The Objective-C `ObjCCameraPlugin` in `RNCalendar.m` combines the file-local immutable channel
constant from [share_plus at 13e1704](https://github.com/fluttercommunity/plus_plugins/blob/13e1704/packages/share_plus/share_plus/ios/share_plus/Sources/share_plus/FPPSharePlusPlugin.m)
and the direct registrar/delegate shape from package_info_plus at the same revision. It is a
small handwritten fixture, not copied plugin implementation. Its registration and `nativePhoto`
branch must be exported with `sourceLanguage: objective-c` and no fabricated Swift symbol. The
header only supplies types so the Objective-C compiler can index the shape without Flutter SDK.
The Swift dead-code lists must remain identical because this declaration is outside that graph.
## Conformance typealiases

`AliasConformance.swift` reproduces Kingfisher's macOS
`KFCrossPlatformViewRepresentable` conformance alias (revision
`ab1c1de54a1ce1adfe1733c7195056a153029d3a`, `KFAnimatedImage.swift:77,85`).
The compiler emits a relationless explicit alias reference and a co-located
implicit protocol/baseOf occurrence. `LivePlatformViewAlias` must stay reachable;
`UnusedPlatformViewAlias` must remain reportable. A nearest-type fallback is not
valid evidence for this connection.

## Dispatch and public contracts

`StaticExtensionDispatch.swift` covers the over-retained protocol/generic extension helpers found
in Alamofire (`Protected.swift`, `OfflineRetrier.swift`) and Swift Argument Parser
(`HelpGenerator.swift`, `SequenceExtensions.swift`). Called helpers, explicit Swift `dynamic`,
and dynamic replacements must survive; uncalled ordinary helpers must be reported.

`ProtocolDispatch.swift` pairs the unused-requirement shapes from Kingfisher's
`DisplayLinkCompatible.timestamp` and Argument Parser's `ArgumentSetProvider._visibility` with
live existential/generic calls, inherited protocol defaults, class overrides, and an external
`Array: Identifiable` witness. Its two unused `run()` declarations are distinct USRs, so the
expected message lists intentionally contain that line twice.

`InheritedAccess.swift` preserves public protocol requirements and public extension APIs under
`--retain-public`, matching the public `AlamofireExtended`, `DataResponseSerializerProtocol`, and
Kingfisher `CallbackOperationQueue` contracts. The host is instantiated, but its extension APIs
are deliberately uncalled: default analysis reports them, while public retention keeps them.
The explicit public member inside a private extension intentionally produces a compiler warning;
its access remains public and was also checked from a separately compiled client.

Removing receiver-as-caller edges makes the uninstantiated Flutter channel stub reportable as a
type instead of separate initializer/method findings. The registrar protocol is used only by an
unreached registration method unless public APIs are retained. External bridge roots still keep
the actual channel/handler paths they identify.

## Ignore comments — both judgements

`IgnoreComments.swift` and `FileIgnored.swift` pin the two verdicts a `cartograph:ignore`
comment can get, matching Periphery 3.7's superfluous-ignore detection. `IgnoredButUsed` is
called by `exerciseIgnoreCommentShapes()` (itself reachable from `main.swift`), so its comment
suppresses nothing and must be reported. `IgnoredAndDead` is genuinely unreachable, so its
comment is doing real work: it must neither be reported as superfluous nor let the declaration
surface in `expected-unused.txt`. `FileIgnored.swift` carries `cartograph:ignore:all` over a
file whose only declaration is used, producing one file-scope diagnostic instead of one per
declaration. The full list lives in `expected-superfluous-ignore.txt`.

## Public accessibility, mechanical fixes and test impact

`Scripts/verify-fixtures.sh` asserts that `redundant-public` reports nothing under
`--retain-public`. That mode declares the public surface intentional, so the rule must fall silent
instead of listing every public member the module reads itself. The default mode is pinned in
`expected-redundant-public.json`: seven complete diagnostics, including source locations and USRs,
cover actual same-module references in the existing accessor, enum, name, inherited-access and
SwiftUI wrapper cases. Cross-module and public-interface dependencies remain absent from that list.

`expected-fix.json` records the three parameter-name edits in Kingfisher's alias-conformance
reproduction. `verify-corpus-commands.py` checks the entire plan and verifies that a dry run leaves
all Swift source bytes unchanged. No fixture is edited by `fix --apply`.

`expected-affected.json` pins the real `CorpusTests.exercisesTestOnlyCode()` consumer of
`onlyTestsCallThis()`. The changed-test and empty-result goldens separately cover a directly selected
test at depth zero and a production function with no test consumer. The fixture has no configuration
excluding tests; `--build-tests` provides their index. An explicit temporary configuration excludes
`Tests/**` to verify that an empty test list then includes the path-filter limitation. These are
compiler-backed command contracts, not claims about test coverage.

Swift 6.3 and 6.4 emit different numbers of `@Test` helper declarations. For `affectedSymbols`
only, the harness first checks the raw count against the full `impact` consumer list, then excludes
compiler-marked implicit nodes at this fixture's exact `@Test` expansion site from the golden count.
The helper names and raw counts remain in the log. All explicit consumers, the complete test list,
depths, relationships and other fields still compare exactly; no product output is changed.

The compiler-backed command goldens no longer report the included project header
`Sources/CorpusObjC/include/CorpusObjC.h` as unindexed: its covering Clang unit now
supplies dependency freshness metadata. Headers without a covering unit still
produce the warning. The header-record admission change reads every observed
in-scope record context, so these goldens no longer mark this actually read
header as `header-projection`. Fresh timestamps alone still do not clear that
limitation: missing admission metadata, file-only dependencies and unindexed
headers remain conservative. The unused-declaration lists remain independently
checked; no expected source identity or caller oracle is derived from output.

The separate [TestClassification](TestClassification/README.md) package generalizes
the reported application `test_*` debug methods and sibling dispatch candidates.
Its real compiler harness also records XCTest method ownership across a separate
extension file and keeps an unrelated application extension as a negative control.

The command goldens preserve index-selection, build-metadata, unknown Clang module,
and unindexed-source diagnostics, including counts and the complete listed paths.
The nested feedback packages are separate build inputs; this package's build does
not establish their index coverage. Only the host architecture segment in this
project's SwiftPM `.build` path is replaced with `<triple>` for comparison.
Missing or additional limitations still fail the comparison. Each command's raw
stdout, stderr, arguments and exit status is saved under `CARTOGRAPH_CORPUS_EVIDENCE`
(CI: the runner temporary directory's `cartograph-corpus/corpus-commands`).
