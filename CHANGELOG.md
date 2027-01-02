# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project
adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.33.0] - 2027-01-02

### Changed

- Align Cartograph MCP server to the 9-tool common MCP v1 standard: add `cartograph mcp` subcommand (`serve` kept as alias), 4-version negotiation including `2025-03-26`, canonical short tool names (`cartograph_*` kept as callable aliases), and `-32700` oversized frame error.

## [0.32.0] - 2027-01-01

### Added

- `impact --format agent` prints the traversal as one line per reached declaration; other formats are unchanged.

## [0.31.1] - 2026-12-30

### Changed

- Some `routes`, `schema` and `bridges` facts that rested on a guess are now `dynamic`, `methodDynamic` or
  counted in `limitations`, so a project may see fewer resolved facts and more reported gaps after upgrading.
  The document format and limitation prefixes are unchanged.

### Fixed

- `routes` resolves a URL name to its nearest declaration. A parameter, closure argument or `if let` binding
  that shadows a URL constant no longer produces a request to that constant's path.
- `routes` no longer turns a URL that may have been changed before use (reassigned, passed `inout`, extended
  with `appendPathComponent` and similar, or changed through `request.url`) into a fact with its first path.
  Such requests are counted under `route-call-coverage:`, also when Alamofire sends the URL without `method:` or
  the URL is bound with `if let url: URL = …`. Query-only changes, and changes after the last send, keep the path.
- `routes` reports `methodDynamic` when an `httpMethod` assignment may not run before the request is sent, for
  example inside an `if`, instead of reporting the assigned verb as certain.
- `routes` follows a request through `try`, parentheses, a ternary, `if let` and a later assignment, so
  `httpMethod` and `url` changes after `q = URLRequest(…)` or on a stored property no longer leave a certain
  `GET` with the first path. When the verb cannot be proven it is `methodDynamic`.
- `routes` skips `load(_:)` as a page load on a web view, including `screen.browser`, an `as? WKWebView`
  binding, a project subclass and a request held in a local first. It reads the request when the receiver is
  proven to be another type, and counts it under `route-call-coverage:` when the receiver is unknown. Calls on a
  proven `URLSession` whose URL cannot be read are counted there too.
- `schema` and the SQL reader no longer lose the statements after a string that ends in a backslash, such as
  `ESCAPE '\'` or `'C:\'`. A backslash is an escape unless that leaves a string open that would otherwise close;
  in `E'…'` it is always an escape. They also read `UPDATE OR IGNORE t` and its variants, `UPDATE` after a CTE, and
  `CREATE`/`DROP` of `TEMP`, `TEMPORARY`, `VIRTUAL` and `UNLOGGED` tables. The matching shared conformance cases
  are not in the vendored vectors yet; until isthmus adds them, only the tests in this repository cover these rules.
- The SQL reader takes a relation only from the first `ON` of `CREATE INDEX`, `CREATE TRIGGER` and
  `CREATE POLICY`. `ON CONFLICT` and `JOIN … ON a.id = b.id` in the body no longer produce relations such as
  `CONFLICT` or `a.id`.
- `schema` resolves SQL and table names by scope and only through `let`. A parameter, another function's local
  or another type's member with the same name is no longer used as the value, and a `var` is `dynamic`. A
  `databaseTableName`, `schema` or `Table` constant counts only when its framework is imported. An inherited
  constant comes before a file-level one with the same name, and a parent declared in another file makes the name
  `dynamic`. A constant repeated with the same value in `#if` branches is counted once.
- Reading SQL literals with many `INTO`, `ON` or `UPDATE` tokens, or deeply nested parentheses, takes time
  proportional to their length instead of its square. The same holds for `schema` on functions with many local
  names, and `routes` no longer rebuilds a protocol index for every `load(_:)`.
- `bridges` counts an inline method-call handler whose `call.method` dispatch it cannot read under
  `opaque-handler-bodies`, instead of reporting nothing. This includes a `case let name where …` branch and a
  lookup such as `handlers["prefix.\(call.method)"]`. References in an unread branch are no longer attributed to
  registration, and the other branches of that handler are reported as incomplete.
- `bridges` reads `switch Method(rawValue: call.method)` when `Method` is a `String` enum in the same file
  without its own `init(rawValue:)`. Only the handler's own call counts, so `.method` of another value no longer
  produces a method handler.

## [0.31.0] - 2026-12-25

### Added

- The Claude Code plugin now declares the MCP server as well as the skill. Enabling it starts
  `cartograph serve --project ${CLAUDE_PROJECT_DIR}`, so the MCP tools the skill tells agents to reuse
  are there without configuring a server by hand. The plugin contains no binary: it runs the
  `cartograph` found on `PATH` (Homebrew or a release archive), the tools follow that binary's version,
  and without it the server fails to start. The declaration is inline in `.claude-plugin/plugin.json`,
  not in a root `.mcp.json`, which would also act as a project MCP server for anyone working in this
  repository. The server analyzes the directory the session started in, also after the session enters a
  git worktree, and `--project` takes precedence over `project_path` in `.cartograph.yml`; for a worktree
  or an Xcode project in a subdirectory such as `ios/`, use the CLI or your own `serve` entry with
  `--project`. CI fails when the declaration is missing or different, when a root `.mcp.json` is
  tracked, or when the CLI source no longer contains the declared `serve` and `--project` (a source-text
  tripwire in `Scripts/verify-plugin-manifest.py`). The execution guarantee is the MCP harness, which
  starts its first server from the declaration, so CI and the release gate run it with the real binary.
- `routes` limitations about calls end with the places to look at: `sites` lists the project-relative path,
  line and enclosing declaration, and `arguments` the labels involved, at most 64 entries and 8 KiB each with
  the omitted count. The messages said how many calls were affected but not which ones. No URL or expression
  text is included. The leading sentence and prefix of each message are unchanged.
- `routes` reads a ternary passed as a wrapper's path argument (`flag ? .items : .users`) branch by branch, up
  to eight, and emits one fact each. A branch it cannot read is emitted as `dynamic` next to the others, so
  one call site can now carry several facts. If no branch can be read there is one `dynamic` fact, and a branch
  that passes a function parameter through is counted under `http-wrapper-undeclared:` instead.
- `routes` reports what a wrapper declaration does not cover. `http-wrapper-unresolved:` now also counts
  constructor calls of a declared owner that have no declared path argument, which used to disappear without
  a trace, and `pathSuffix` arguments that no scanned signature has, which usually means a misspelled label.
  `http-wrapper-arguments-unmodelled:` lists undeclared `String` and `[String]` arguments that leave the path
  as it is; isthmus does not treat that prefix as a gap.

### Changed

- **Upgrade note:** `fix --apply` without `--verify-build` writes only to regular files inside the project
  root, as the verified path already did. A file outside the root is skipped as `outsideProject`, and a
  symbolic link or a file reached through a linked directory as `notRegularFile` (two new
  `skipped[].reason` values, also in the dry run); a link used to be replaced by a regular file. A
  rewritten file keeps its permission bits, and the check just before the write also compares the file's
  identity, not only its bytes.
- **Upgrade note:** `routes` proves a receiver's type only from declarations visible at the call. A
  parameter or local annotated in one function typed every receiver of that name in the file, so
  `session.request(…)` or a wrapper method on an unrelated value was emitted as an HTTP call. Such calls
  are no longer facts; a receiver that cannot be proven is counted under `route-call-coverage:`. A name
  is read as a local first, then as a property of the enclosing types (also one declared in another
  file or inherited), and only an unqualified name that is neither is read as a file-scope value. The
  innermost type that declares or inherits the name decides, even when its type is not written, and a
  written annotation (`let client: APIClient = MyClient()`) comes before the initializer. When a
  supertype is outside the sources, is named through a `typealias`, or its name cannot be resolved
  from where it is written and fits several project types, the name may be inherited from a type the
  sources do not show: the receiver stays unproven,
  also when another supertype or a same-named class declares that property. A property the call cannot
  read does not hide the name: a superclass's `private` property, or a `fileprivate` one in another
  file, is skipped and the unqualified name goes on to the next scope. A level written on the member
  (`private extension Base { internal var client … }`) comes before the extension's default. `self.client` is looked up in the
  current type and its supertypes only: never in an outer type, never as a file-scope value. A protocol
  requirement is not a file-scope value. An uppercase call that the sources declare as a function
  (`Factory.APIClient()` with `static func APIClient()`) is not read as a constructor, in a property, a
  file-scope value or a local (`let client = Factory.APIClient()`). The qualifier is resolved from where
  the call stands, so `Other.Env.APIClient(_:)` does not turn `Env.APIClient()` into a function call;
  the function must accept the call's labels and argument count and be visible there, and one inherited
  from a superclass (`final class Factory: Provider {}`) counts. A nested type the call cannot see
  (`struct Screen { private struct Env {} }` in another file) is not the qualifier, the outer `Env` is;
  each further name is also looked up among the types nested in a supertype, so `Factory.Env` finds
  `Provider.Env`. A path written in the inheritance clause (`Factory: Network.Provider`) is resolved
  from where it is written, the first name by scope and the rest in that type and its supertypes: it
  selects `Network.Provider` over a same-named `Alpha.Provider`, and `Actual.Provider` when `class
  Network: Actual {}`, not a `Zeta.Network.Provider` that only ends the same. A single name is resolved
  the same way: `final class Endpoint: Env {}` inside `extension Actual.Provider` inherits from the
  `Env` nested in `Actual.Provider`, together with what another file's extension of that `Env` adds,
  and `Factory: Provider` inside `enum Network` is `Network.Provider`, not a same-named
  `Alpha.Provider`. A path that goes through a
  `typealias` is not resolved; then, and where a name cannot be resolved there and fits several types,
  every same-named
  type stays a candidate for the initializers that store the path, a type nested in one of them is not
  picked and the receiver stays unproven. The path is looked up from the file its clause is in: a
  `private` or `fileprivate` `Outer.Network` declared in another file is skipped and the top-level
  `Network.Provider` is the supertype, and where that file is not known every same-named type stays a
  candidate. A name only an extension writes (`extension Network.Provider {}` with `class Network:
  Actual {}`) does not stand in for the inherited `Actual.Provider`; the extension's initializers and
  functions are read as that type's, and so are a type declared inside it (`extension Network.Provider {
  enum Env {} }` is `Actual.Provider.Env` as well) and a protocol it adopts (`extension Network.Provider:
  Service {}` gives `Actual.Provider` the functions of `Service`). Which type an extension extends is
  decided in the extension's own file, so one written through a `private` or `fileprivate` name
  (`private class Network: Actual {}`) counts in every file; only its members' access is judged from
  the calling file. What such an extension declares is the type's own, not inherited: its property
  comes before a same-named one from a protocol or a superclass, and its `private` members and nested
  types are seen from the type's other extensions in the same file, whichever path those are written
  with. Two files that each declare a `private` or `fileprivate` type of one name declare two types,
  and each follows the inheritance clause and the members of its own file. One spelling can then
  extend a different type in each file (`extension Network.Provider` beside `private class Network:
  Actual {}` in one file and beside `private class Network: Other {}` in another): the properties,
  functions, initializers, nested types and conformances such an extension writes belong to the type
  its own file extends and are no longer read as the other type's, while a type's `internal` members
  stay visible from every file. A type that another file nests in its own private type under the same
  spelling (`private class Network { class Provider {} }`) no longer hides what the extension extends.
  A type nested in such an extension stays the declaration of the file that wrote it once a path has
  found it: `Actual.Provider.Env`, written in a file that declares its own `private class Network {}`,
  still reads the functions, properties, initializers and supertypes of the `Env` the other file's
  `extension Network.Provider` declared, whether the path is a qualifier, the head of an extension or
  a superclass (`final class Endpoint: Actual.Provider.Env {}`); the file that writes the path only
  decides whether it may see the declaration.
  An extension another file writes under the same spelling belongs to that type when its own file
  resolves it there: with `private class Network: Actual {}` in both files, the second file's
  `extension Network.Provider.Env` gives its functions, properties, initializers, nested types and
  conformances to the `Env` the first file declared, and an extension that resolves to a different
  type stays excluded.
  An extension written through a `typealias` (`typealias Backend = Base`, `extension Backend`) extends
  the type the alias names, looked up from where the alias is declared, and what it writes is that
  type's. Where the alias cannot be followed (declared inside `#if`, an alias of an alias, a target that
  is not a plain name), the extension may extend any type its name ends with or the alias may name: a
  call to one of its functions stays unproven instead of becoming a constructor, and an initializer it
  writes may be the one a call reached.
  An alias that names generic arguments (`typealias Backend = Endpoint<Int>`) gives its extension only
  to those arguments: an initializer written there is no longer taken as the overload Swift prefers to
  the type's own, so `Endpoint<String>("…")` still follows `init(_:retries:)` into the property it
  stores. A protocol extension written through an alias (`typealias Serving = Service`,
  `extension Serving`) is a protocol extension wherever that decides the order: a nested type still
  comes before a factory it gives, and the type's own initializer before an initializer it gives.
  Generic arguments are compared where they are written: two extensions count as holding under the
  same condition only when they go through the same alias declaration, or write the same constraint
  (`extension Endpoint<Marker>`, `where T == Marker`) in the same file. With `private struct Marker {}`
  in two files, an initializer in one file's extension no longer displaces the overload the other
  file's `Endpoint<Marker>("…")` calls.
  A nested type declared only inside `#if` does not come before a factory a protocol gives: the build
  may not have it, so `Provider.APIClient(host:)` is not read as constructing it. Only the type's own
  declaration counts for that: an `#if DEBUG extension Provider.APIClient {}` before or after it, or a
  conditional type of the same name in another file, no longer makes an unconditional
  `class APIClient` look conditional, which had dropped the calls through it. A nested type declared
  inside `#if` is also not taken as the one a name means when an enclosing scope has a type of that
  name (`struct Client { #if false struct Endpoint … #endif }` beside a file-level `Endpoint`): the
  build decides which one `Endpoint(.users)` constructs, so the name stays unresolved.
  A `private` or `fileprivate` protocol or `typealias` in another file no longer stands in for this
  file's type of the same name: `class APIClient: Base` beside `private class Base` inherits that
  class's initializers although another file declares `private protocol Base {}` or `private typealias
  Base = Int`.
  Where only a protocol gives the
  function (`extension Service { static func APIClient() }`) and the type nests a type of that name the
  call can construct, the call is that constructor. Whether the call can construct it also counts what
  the compiler supplies: a struct's memberwise initializer (its stored properties in order, `lazy`
  ones included, those with a default omittable), the no-argument initializer, and the initializers a
  class inherits when its body declares none; an `init` written in an extension removes none of these.
  Properties declared together share the annotation that follows them, so both of `var x, y: String?`
  start as `nil` and can be omitted; a `private` or `fileprivate` property that starts as `nil` leaves
  the initializer without it callable from other code, as one with a written default does; and a
  standard attribute that leaves the storage alone (`@usableFromInline`, `@available`, `@MainActor`)
  is not taken for a property wrapper. The superclass is found the way a qualifier is, so
  `class APIClient: Network.Base` beside `class Network: Actual {}` inherits the initializers of
  `Actual.Base`. A type another file declares under the same spelling
  (`Network.Provider.APIClient` nested in a different `Provider`) is another type and no longer
  makes these initializers unknown: the kind, the stored properties and the inheritance clause are
  read from the declaration the call resolves to. Where that cannot
  be decided (a property wrapper or `#if` among the stored properties, a superclass outside the
  sources) the call stays unproven. A leading `Self` (`Self.Env.APIClient()`) is the
  enclosing type. Each type's supertypes are worked out once per lookup, so resolving such paths no
  longer doubles with every level of nesting, also when an unrelated extension ends in the same name
  (`extension Proxy.Network {}`).
- **Upgrade note:** `routes` no longer attaches a USR when the function or initializer indexed at the
  declaration's position has other argument labels (`load(id:)` in the index, `load(slug:)` or `load()` in
  the source). That index is older than the source, and the new request was attributed to the old method,
  also by picking one of several modules' copies. The fact keeps its qualified name and
  `missing-route-usrs:` counts it as "matched a declaration indexed with other argument labels (rebuild the
  project)". `bridges` is unchanged.
- **Upgrade note:** `routes` emits more wrapper calls as `dynamic`. A call that passes a path segment the
  declaration does not mention (`suffix:`, `subpath:`, `pathComponents:`), or that changes such a property
  after construction (`endpoint.suffixes = […]`, also inside `if let endpoint`), was emitted with only its
  leading path as if it were complete, and isthmus could report a call to a route the server does not have.
  These facts keep the leading path as `channelPrefix` and are counted under `http-wrapper-unresolved:`, so
  some isthmus findings may move to their `-unverified` form. When the path property itself changes, neither
  the prefix nor the host is kept. Declare the arguments with `pathSuffix` in an `http-wrappers` v2 file to get
  static paths back. Other undeclared arguments (`headers:`, `timeout:`, `body:`) do not change the path.
- **Upgrade note:** `routes --index-store` exits with 2 when the store has no declarations of the project, like
  the other commands, instead of succeeding without a single USR. `--allow-empty-index` keeps the old
  behavior, and an automatically found empty store still only adds a limitation.
- **Upgrade note:** layer `path` matching now uses only the project-relative path for files inside the
  project. Previously the absolute path was also a candidate for every pattern, so a directory name
  above the project root (a checkout under `~/NetworkApps/` with `*Network*`) placed every node in that
  layer and `rules --strict` could pass or fail depending on where the repository was cloned. Absolute
  patterns (`/…`) still match absolute paths, and files outside the project are still matched by their
  absolute path. `rules --explain` now reports the relative path as the matched candidate. A layer
  that only matched through an ancestor directory name no longer matches; anchor it at the project root
  (`Network/**`) or write the absolute path.

### Fixed

- `dead` keeps a `@dynamicCallable` default implementation that a type gets through a conformance written
  in an extension. With `extension Sum: Lending {}` and `dynamicallyCall` in an extension of `Lending`,
  `sum(2, 3)` leaves no call in the index and nothing led from `Sum` to `Lending`, so the protocol and
  whatever the method calls were reported as unused although removing them breaks the build. A live type
  whose values can be called now leads through such an extension, also one of a superclass
  (`extension Base: Lending {}` for `@dynamicCallable final class Sum: Base`), to the protocol that hands
  the method down, and `--explain` shows that path. Only that conformance is followed: another protocol
  named in the same extension (`extension Sum: Lending, Marker {}`) and a conformer that is not
  `@dynamicCallable` keep nothing alive, so an unused protocol is still reported.
- `routes` follows a wrapper's path argument into the property that stores it. With a path declared by
  position (`pathArg: {"index": 0}`) or stored under another name, `var e = Endpoint(.items); e.kind =
  .users` kept the static `GET /items`. The initializer body now says which property holds the path and
  which the suffix: changing the first drops prefix and host, changing the second keeps the prefix. A
  value handed on (`self.init(value: raw)`, `super.init(…)`) is followed into the initializer it reaches,
  an argument left to its default is traced like one that is passed, and an overload Swift is known not
  to pick is ignored, also when another file declares a different type under the same spelling (each
  initializer belongs to the declaration its own file resolves to). Where the initializer it reaches
  does not show the property, the label it was
  passed under and the parameter's name are kept. A local the value is copied into (`let copy: Kind;
  copy = value; self.kind = copy`) is followed under its own name and is not itself a property; the
  parameter's name is kept beside what such a copy proves. A local is one only inside the scope that
  declares it: a name bound by `if let`, `for … in` or `case let` ends with that body (`guard let` stays
  for the statements after it), and a block's `let tmp` ends with the block, together with the value it
  held. `case let` reads the switch's subject also when `#if` wraps the case. The result of a call or
  subscript that takes the value as an argument (`Kind(rawValue: value.rawValue)`, `Optional(value)`,
  `routes[kind]`) may hold it, so rebinding the parameter's own name to such a call does not lose it; a
  property assigned from such a result is a candidate beside the parameter's name and the delegation
  label, not a proof, so `self.log = String(describing: kind)` does not hide a change to `kind`. That
  also holds when the result is handed on (`self.init(log: Self.labels[kind]!)`, `super.init(log:
  String(describing: kind))`): the property the reached initializer stores it in is a candidate, and a
  property the body assigns the parameter to directly stays proven. Where only one branch of `??` or a
  ternary goes through a call (`self.init(log: Self.labels[kind] ?? kind.rawValue)`, `self.kind =
  routes[kind] ?? kind`), both ways are kept, so the direct branch no longer hides the other. A call or
  subscript on the value that also takes it as an argument (`kind.labels[kind]`, `kind.label(for: kind)`)
  counts both ways too. A delegating initializer written in an extension follows the initializers of
  the type its own file extends, not those of another type a different file extends under the same
  spelling. Initializers that call each other in a circle, or
  more than eight deep, make a change to any property count, and so does a delegating initializer in
  an extension whose type cannot be resolved (written through a `typealias` that cannot be followed), or
  an initializer of such an extension that the call, or a `self.init` or `super.init` on the way, may
  have reached. So does a call that fits no initializer in the sources when a supertype cannot be read
  (`final class Endpoint: Backend {}` with `typealias Backend = Base` inherits `init(_:)` from an
  extension of `Base`); an initializer the call cannot reach (`private convenience init(_ input: Int)`
  called from outside) or a memberwise struct of the same name in another file does not count as
  fitting. A `self.init` or `super.init` that finds no initializer to go to while a supertype cannot
  be read (`super.init(label:)` in that `Endpoint`, or in a subclass of a class outside the sources)
  does the same instead of guessing from the label; a struct's `self.init` to its memberwise
  initializer still goes by the label. While a supertype cannot be read, an initializer in the
  sources settles the call only when it is shown to be the one called: a member of the type the call
  names (not of a same-named `Other.Endpoint`), reachable from the call, outside `#if`, without
  `@available` or `async` or a generic constraint, and with every argument a literal of the
  parameter's type (`Endpoint("/items")` for `init(_ route: String)`; an `Int` overload, an
  `#if false` one or a variable argument does not show it). A `self.init` or `super.init` there needs
  a target under the same conditions whose parameter is written with the same type as the one passed
  on. Otherwise an inherited initializer may be the one that runs, and a change to any property makes
  the fact `dynamic`. `partition(by:)`, `popFirst()`,
  `replace(_:with:)`, `trimPrefix(_:)` and the `withUnsafeMutableBufferPointer` family count as in-place
  changes of a suffix array like `reverse()` did.
- Every `git` child runs through one runner with `/dev/null` as standard input. `--since` and the
  `git ls-files` source selection inherited the caller's input, so a repository setting such as
  `include.path=/dev/stdin` made the lookup wait on an open pipe or consume input meant for something
  else. Source selection now also sets an empty `GIT_ALLOW_PROTOCOL`, as `--since` does. `--since`
  output is limited to 256 MiB: beyond it the pipes are closed, git is stopped
  (`SIGTERM`, then `SIGKILL`) and the command fails instead of using a partial list.
- `routes` picks the wrapper declaration that fits the call when overloads are declared separately. The first
  one that matched `pathArg` was used, so a `suffix:` call was read with the declaration without a suffix, and
  the result depended on the order in the file. The declaration with the most `pathSuffix` arguments present
  in the call now wins, then the one with the fewest absent, then the earlier one. A declaration is not used
  when an overload the call can reach appends a default it does not mention, unless an overload without that
  default is known to be callable wherever the other one is. A function declaration has to bind the path the
  call passes, and declarations that disagree on `scalar` and `array` are told apart by type or leave the path
  `dynamic`. When several declarations share a name, limitations add their position
  (`Endpoint.init (wrappers[2])`).
- `routes` no longer drops a wrapper call that uses a label only an inherited method, an inherited initializer
  or a protocol extension has. The call matched none of the owner's own signatures and left no trace. It is read
  with the inherited signature, and when a supertype that cannot be read could supply the signature, the call is
  kept and an omitted `pathSuffix` argument makes it `dynamic`. That holds for a `pathArg` given by `index` too.
- `routes` no longer reads an unqualified call as a wrapper call when a parameter, a local variable or a local
  function hides the declared function's name. A local function declared in one `#if` branch does not hide
  a call in another branch of the same `#if` (`#if DEBUG func send(…) … #else send("/items") #endif`), also
  when that call sits in a local function of the other branch. Inside
  the declaring type a local name that holds the function
  itself (`let send = self.send`) does not hide it until another function may have been assigned to it.
- `routes` leaves an enum case passed without its type (`path: .items`) `dynamic` when the struct declares its
  initializers only inside `#if`. A build without them uses the memberwise initializer, whose parameter may have
  another type. So does a class whose superclass gets a fitting initializer from an extension written under
  another path: with `class Network: Actual {}`, `extension Network.Base { convenience init(_ value: Live) }` is
  inherited by `final class Endpoint: Network.Base`, and `Endpoint(.users)` is no longer read with the type of
  `Endpoint`'s own `init(_ value: Old, retries: Int = 0)`; an extension written through a `typealias` of the
  superclass (`typealias Backend = Base`, `extension Backend`) counts the same. An initializer the call cannot
  reach does not decide the type either: called from outside the type, `private convenience init(_ value: Old)`
  leaves `Endpoint(.users)` to an inherited initializer or to one a protocol extension adds
  (`extension Service { init(_ value: Live) }`), so the path stays `dynamic`. An initializer of another file's
  `private` or `fileprivate` type of the same name is not one the call can reach, whatever access the
  initializer itself has, and neither is one of a same-named type nested elsewhere (`Other.Endpoint`): the
  name the call writes is resolved where the call is, only that type's initializers decide, and the path stays
  `dynamic` when the name cannot be resolved to one type. That includes a name hidden where the call is by a
  local `typealias Endpoint = Other.Endpoint`, a local `struct Endpoint`, or a local value, parameter or
  function called `Endpoint`, or a generic parameter of that name, with or without backticks; a declaration in
  a block that has ended (`do { let Endpoint = … }`, `if let`, `for`, `case let`) or a value declared after the
  call hides nothing, while a local function hides the name anywhere in its block, also when it is declared
  inside `#if` below the call. In an extension the generic parameters of the extended type count as well:
  with `struct Endpoint<Other: Namespace>`, `Other.Endpoint` written in `extension Endpoint` is not the
  module's `Other.Endpoint`. This covers the type enclosing a nested type declared through an alias
  (`extension Alias { struct Inner {} }` with `typealias Alias<U> = Box<U>`), and leaves out a primary
  declaration in another branch of the `#if` that holds the extension. When every primary declaration is in
  another branch (`#if DEBUG struct Box<Paths> {} #else typealias Box = Base … #endif`), the extension's own
  branch decides the type through its alias or inherited nested type; otherwise the name stays unresolved.
  There a nested type declared directly (also through an alias of the enclosing type) comes before an inherited
  one, an alias under a further `#if` keeps the alias-free type in play, and inheritance clauses of other
  branches are left out. A nearer nested type hides the same name only above its own type, and only when the
  extension can see it and it is always compiled with the extension. This holds for a type or alias written
  directly under the extended name too: `class Box: Parent { private struct Inner<T> {} }` or a
  `private typealias Inner` leaves `extension Box.Inner` on the inherited `Inner`, and
  `#if MOCK extension Box { struct Inner<T> {} } #endif` keeps both in play. Access is read from the
  declaration in the extension's own `#if` branch, and an `extension Alias` extends a same-named `struct Alias`
  only when that type is always compiled with that extension (`#if MOCK struct Alias {} #else typealias Alias<U>
  = Box<U> #endif` leaves an `extension Alias` after the `#endif` unresolved). The path an extension writes is
  followed name by name: under an intermediate type that is hidden or conditional (`extension Box.Inner.Leaf`
  with `private struct Inner`) the rest is looked up again in the inherited type, and a nested type that an
  unresolved alias extension may declare directly is considered even when no other branch declares that name.
  When the first name is such a conditional type next to an alias (`extension Alias` or `extension Alias.Inner`
  after that `#endif`), the alias target and the rest of the path under it are read too. The same holds when
  that name is a protocol in the other branch, and a target written as a path (`typealias Alias = Parent.Link`)
  is followed name by name in the branch of the alias, so a `Parent.Link` declared only in another branch does
  not hide the inherited `Root.Link`; this also applies when the extension sits in the alias's own branch.
  A `.init(path: .users)` without a type is read from the type its context writes,
  the result type of the function that returns it or the annotation of the binding it initializes, and no
  longer as the enclosing type's own initializer; as an argument or inside a closure it stays `dynamic`, and so
  it does under `Other.Endpoint?`, `Other.Endpoint!` or `Other?.Endpoint`, where the initializer may be one of
  `Optional` itself. The name that context writes is looked up as a type, so a local function or value of the
  same name in the body (`func Other() {}`) does not hide it. Where the call can reach it, the type's own
  initializer comes before a protocol extension's, unless every such initializer is inside `#if`, carries an
  attribute such as `@available`, is `async` or has a generic constraint (`where T == Int`,
  `extension Endpoint<Int>`): the call may not be able to use those, so the path stays `dynamic`. The same
  holds when no protocol extension's initializer is seen but a supertype cannot be read
  (`struct Endpoint: Serving` with `typealias Serving = Service`).
- `routes` resolves a `pathSuffix` argument the call omits instead of always emitting `dynamic`: an overload
  without that parameter and a `nil` or `[]` default add nothing, and a non-empty literal default is appended.
  It stays `dynamic` when the signature is unknown, matching overloads disagree, or the default is `""` or not
  a literal, and an explicit `nil` stays `dynamic` too. Inherited methods and initializers and the ones a
  protocol extension adds count as overloads. When not every signature is visible (a memberwise initializer,
  also when the body declares initializers only inside `#if`, a type the sources only extend, a supertype outside
  the sources), the visible ones decide neither a default nor whether an argument is a string or an array.
  Variadic parameters match any number of values.
- `routes` attaches USRs in projects where several modules compile the same files (a production and a
  development target, for example). Every declaration then has one USR per module on the same line, the tie was
  rejected, and no fact had a USR. The first USR in sorted order is used when name and kind match and all of
  them are indexed at the position of the declaration's name in the source, and `route-usrs-multi-module:`
  names the modules. `bridges` still rejects such ties, because the USR it picks becomes retention evidence for
  `dead`.
- `routes` attaches a USR only when the symbol is indexed at the position of the declaration's name. A
  declaration missing from the index (inside an `#if` no target enables, or a local function) took the USR of
  the only other declaration with its name, and following that USR led to a method that does not make the
  request. A declaration whose line moved since the build now has no USR until the project is rebuilt.
- `missing-route-usrs:` says why: no index store, a store without this project's declarations, several matching
  declarations, or none.
- The READMEs link to isthmus by URL. `../isthmus/…` only worked with both repositories checked out side by
  side and was dead in the release archive. They also document the `http-wrappers` v2 fields with an overload
  example, and `routes --help` mentions v2. The release workflow check rejects relative links that leave the
  repository.
- `fix` no longer deletes an import a file started using after the last build. Import positions come from
  the current source and usage evidence from the index, so in a file edited since its index unit was
  written a needed import looked unused and `fix --apply` could remove it. Such files now report no
  `unused-import` until they are rebuilt (`index-staleness` still counts them), and a
  `cartograph:ignore:all` comment covering such an import is not called superfluous. Files whose index
  date is unknown behave as before. A file saved while `fix` runs is skipped with the new reason
  `sourceChanged`: `fix` compares its bytes with the ones the analysis read, when it reads the file again
  and once more just before writing.
- `fix` rewrites an unused subscript parameter to `_` when it has a single name. `subscript(index: Int)`
  became `subscript(index _: Int)`, which adds an argument label and breaks every `value[1]` call.
- Two identical unused imports in one file are each fixed at their own line. Both findings resolved to
  the first line, so one import survived, and a `--since` line scope on the second line edited the first.
  Baseline subjects are unchanged.
- `fix --recovery-directory` rejects every new path inside the project. A path that did not exist yet was
  compared before its existing parents were resolved, so a symbolic link or the `/tmp` spelling of
  `/private/tmp` let original backups be written into the analyzed project.
- `--since` and the other read-only git lookups drain git's output and error streams together. More than
  about 64 KiB of git warnings (many unreadable directories, for example) blocked both processes forever.
  A lookup is now stopped after 300 seconds and fails with exit 2. Inherited `GIT_*` variables are
  dropped, because inside a git hook `GIT_DIR` made the lookup answer for another repository, and an empty
  `GIT_ALLOW_PROTOCOL` blocks remote access on git versions without `GIT_NO_LAZY_FETCH`. **Upgrade note:**
  configuration passed through `GIT_CONFIG_*` (such as `safe.directory`) is no longer seen by these
  lookups; put it in a git configuration file.
- `baseline` records every warning `dead` filters through it. `assign-only`, `superfluous-ignore` and
  `redundant-public` were never written, so they stayed in `dead` after a new baseline. File-level
  `superfluous-ignore` fingerprints use a path relative to the project root, like `unused-import`.
  **Upgrade note:** rewrite the baseline to accept these warnings. `baseline` now also computes
  superfluous ignore comments, the most expensive step of `dead`.
- A recursive call inside a member declared in `main.swift` is no longer read as top-level code. Dropping
  the self-edge left the call without an owner, so a method nothing calls looked used from the entry point.
- Members only the compiler calls are no longer reported as unused: the
  `static subscript(_enclosingInstance:wrapped:storage:)` (and `projected:`) of a `@propertyWrapper` type,
  and the instance methods `dynamicallyCall(withArguments:)` and `dynamicallyCall(withKeywordArguments:)` of
  a `@dynamicCallable` type that is itself reachable (new retention reason `dynamicCallableRequirement`).
  The attribute also counts when a superclass or an adopted protocol carries it, and the method also when a
  superclass or protocol without the attribute declares it. A type that is only nested in such a type does
  not count.
  Unused members of a non-final `@dynamicCallable` class, and the class itself when nothing uses it, are now
  reported. The attribute was not recognized, so the dynamic role the index gives every overridable member
  kept all of them.
  **Upgrade note:** an analysis snapshot saved by this version can contain the new `dynamicCallable`
  attribute, which earlier versions refuse to read (exit 2). When versions are mixed, upgrade the one that
  reads snapshots first. Snapshots saved by earlier versions still load.
- Raw-value and `CaseIterable` enums nothing refers to are now reported. Their cases were kept
  unconditionally and kept the enum alive. The cases are now kept only while the enum is reachable, and a
  case that is used, also from a Git-ignored source the compiler indexed, keeps its enum. `CodingKeys` stay
  unconditional, also when the conformance is written through a type alias or a project protocol. In
  Alamofire, Kingfisher and Swift Argument Parser at the revisions pinned in
  `Scripts/verify-retention-feedback.py`, nothing changed with `--retain-public`. Without it, ten enums whose
  cases reachable code uses are no longer reported (six in Alamofire, four in Kingfisher), and six
  Alamofire declarations that were folded into those enums are now reported on their own.
- Rebasing a saved analysis snapshot to another project root keeps every import flag. Losing the
  file-comment origin changed the superfluous-ignore answer for the same source.
- A malformed `.xctestrun` target row is reported as an invalid target scope instead of relying on a
  forced cast that could stop the process.
- `.cartograph.yml` thresholds outside their range are now configuration errors (exit 2) for every
  command, as a negative `max_efferent_coupling` already was (its message is unchanged). The message names
  the key and the value and says how to fix it. A negative `max_cycles`, `max_unused_symbols` or
  `max_rule_violations` failed every run, even one with no findings ("found 0, allowed at most -1").
  `max_instability` and `max_distance` bound ratios from 0 to 1 inclusive, so a limit written as a
  percentage (`max_instability: 90`) or `.nan` never fired and `metrics --strict` passed with no
  protection, while a negative one flagged every connected node. **Upgrade note:** a configuration that
  set such a value now stops before analysis; write the ratio as a fraction (`0.9`) or remove the key.
  `0` and `1` are still accepted, also written as integers. Thresholds built in code by `CartographKit`
  embedders are not checked.
- Declarations used only by Git-ignored sources that the compiler indexed (gitignored R.swift, SwiftGen
  or Sourcery output) are no longer reported as unreachable. Source discovery excludes ignored files,
  so their callers vanished and `retained_files` could not help because the files were never read. The
  ignored files are now read from the index separately, and the declarations they use are retained as
  `ignoredSourceReference`. The ignored files themselves still add no findings, cycles or layer edges,
  and uncompiled ignored copies (such as agent worktrees) contribute nothing. An unconditional
  reason (entry point, test, public API, synthesized) still comes first, so test-root classification does
  not change. `redundant-public` says nothing about such declarations: the ignored caller can be in another
  module, and making the declaration internal would break it. `impact` lists them under runtime review
  because their ignored callers never appear on an impact path. The supplemental read reuses the store the
  main analysis selected, so it obeys `--index-store`, and runs only when such files exist: it opens every unit to scan its dependency list and reads
  records only for the ignored files. An ignored file outside the `include`/`exclude` scope is not followed, and the
  default exclude patterns `**/*.generated.swift` and `**/Generated/**` cover R.swift's default
  `R.generated.swift` and common Sourcery and SwiftGen output paths: declarations used only by such a file are
  still reported. The `source-discovery-exclusions` limitation counts these files, names the `exclude` patterns
  that matched them (or that they fall outside `include`) and says how to follow them, instead of stating only
  that ignored sources are followed, which read as if it covered them too. A Git-ignored link to a tracked file
  is not counted. Discovery never walks build directories such as `.build` and `DerivedData`, so output that
  SwiftPM and Xcode build-tool plugins (including the R.swift, SwiftGen and Sourcery plugins) write there is
  neither followed nor counted; the limitation says so whenever it mentions ignored sources.
  `Scripts/verify-fixtures.sh` now builds a dedicated corpus
  (`Fixtures/IgnoredSourceCorpus`) that pins both directions on a real compiler index: a followed generated file,
  an excluded one, an uncompiled worktree copy, an extension-only use, an ignored link to tracked dead code and
  public declarations used from an ignored file in the same or another module.
- `cartograph serve` sessions (and other users of the session input fingerprint) now start a new generation
  when a Git-ignored source, header or Interface Builder/Core Data resource outside the `include`/`exclude`
  scope is created or deleted, or when a file outside the scope is untracked and ignored. The fingerprint
  covered only files inside the scope, while the `source-discovery-exclusions` limitation counts ignored
  files on both sides, so a long-lived session kept answering with the old count, path list and
  outside-scope sentence until some other input changed. For example, a newly ignored `R.generated.swift`
  under the default `**/*.generated.swift` exclude was missing from every session response but present in
  a fresh CLI run. Such files contribute their paths only (their contents are not read), and an ignored
  symbolic link also contributes its current target, so retargeting it or removing its target starts a new
  generation as well: whether the link counts depends on whether its target is a source Git lists. (A link
  that was already broken when its directory was last listed is covered by the next entry.) Files outside
  the scope that Git lists in this repository, and files outside
  the scope that are only reached through a nested repository, submodule or worktree (the limitation counts
  each of those as one excluded directory, and the fingerprint already watched its `.git` entry), still do
  not refresh a session. Nesting follows the walked path as discovery does, so a file reached through an
  in-root directory link to a directory below such a repository's root is still fingerprinted, while a link
  to the repository root itself is skipped like the repository. Files inside the scope are fingerprinted by
  content even inside a nested repository, as before, although discovery skips them. Each Git-ignored
  symbolic link outside the scope is resolved with `realpath` on every check, because discovery decides by
  canonical path; on a Linux release build 20,000 such links made a warm check take 0.47–0.61 s, against
  0.12–0.13 s for as many ignored files. Projects without such files keep the same fingerprint. **Upgrade note:** in projects that have them, a
  target-scope capture for `affected --target-scope` recorded by an earlier version no longer matches the
  input fingerprint and is treated like any stale capture; capture it again. The reason of a failed Git
  selection is still not part of the fingerprint.
- Input-fingerprint gaps that left a long-lived `cartograph serve` session on its old generation while a fresh
  CLI run answered differently, all in directory entries the walk does not enter or link entries whose target
  changes without their directory changing.
  - Source discovery counts every directory entry that has a `.git` entry as one excluded repository before it
    checks whether it already walked the target, but the fingerprint only looked for `.git` in the directories
    it walked. A new link to a nested repository's root (`App/LibLink -> ../Vendor/Lib`, whose target was
    already walked) added one to the `source-discovery-exclusions` count without a new generation, and a link
    to a repository outside the project root kept counting as a repository after that repository's `.git` was
    removed, instead of turning into an outside-root link. A link to a repository root that the walk visits
    before the repository itself was missed as well: a session recorded `.git` entries under the listed
    spelling, which for a directory reached through a link is the real path (`Vendor/Lib/.git`). The
    fingerprint now adds the `.git` entry of every directory entry it does not walk (such links, and a
    directory whose real path a link reached first) and records the `.git` of walked directories under the
    walked path (as discovery counts it, and as a fingerprint without a session cache already did). A warm
    check re-checks, for each unwalked directory entry, whether its `.git` exists and whether the entry still
    resolves to the same directory, so a link retargeted through a hop outside the tree
    (`App/L -> /outside/hop`) is noticed too.
  - The session cached each directory listing with the kind every symbolic link resolved to, and a link's
    target can change without its directory changing. A link that was broken when listed was not noticed when
    its target appeared somewhere the walk does not see (`.build`, outside the root): an ignored link outside
    the scope kept the old outside-scope count, and a link inside the scope left the new source out. A link to
    a regular file whose target became a directory was not walked into. A walked directory link that lost its
    target kept its old listing, so its `.git` stayed a boundary (the exclusion count stayed one too high) and
    every later warm check walked again. Now a cached listing is used only while every symbolic link in it
    still resolves to the kind it was listed as, the listing of a directory without a file-system stamp is
    dropped, and a warm check reuses the previous walk only while every non-directory link in the walked
    listings still resolves to its listed kind (directory links are covered by their own stamps or by the
    unwalked-entry check).
  - Cost, only where such entries exist: one `stat` per non-directory symbolic link in the walked directories
    and one `stat` plus one or two existence checks per unwalked directory entry on each warm check, and one
    `stat` per symbolic link in a listing that is read again when the walk is redone; all linear in the number
    of such entries. On a shared Linux debug build (medians of 25 warm checks; ranges are two runs), 2,000
    directory links to an already walked directory made a warm check 14–46 ms slower, 2,000 broken links 17 ms,
    and 2,000 and 20,000 links to regular files 12–18 ms and 146–373 ms: roughly 6–23 µs per entry in a debug
    build.
  - Like the other nested-repository rules, these `.git` entries are also fingerprinted inside nested
    repositories, which discovery does not enter, so creating such a link there (for example `up -> ..`) starts
    a generation that is not needed. The `.git` of a walked directory is still found by exact name and only as
    a directory or regular file, so on a case-insensitive volume a `.GIT` entry, or a `.git` FIFO or socket,
    which discovery counts, does not refresh a session.
  - The persisted input fingerprint (the one recorded in target-scope captures, runtime plans and runtime
    traces) changes only for projects with an unwalked directory entry that has a `.git` entry: a link to a
    repository root the walk already visited, a repository root that a link reached first, or a link to a
    repository outside the project root. On this repository, Yams 5.4.0 and swift-argument-parser 1.8.2,
    which have none, the session fingerprint and limitations stayed the same. A `serve` session's own
    fingerprint, which is never stored, also changes
    for a walked directory link whose target has a `.git` entry (for example
    `Sources/Dep -> ../Carthage/Checkouts/Dep`). **Upgrade note:** in projects with such an unwalked entry,
    target-scope captures for `affected --target-scope`, runtime plans and runtime traces recorded by an
    earlier version report changed inputs; record them again.
- When Git source selection fails inside a repository (5-second limit, 16 MiB output budget, or a Git
  error such as a corrupt index), analysis responses now carry a `source-discovery-git-unavailable`
  limitation with the reason. The fallback walks every source, including Git-ignored files, so the same
  commit could silently produce different findings. Projects outside a Git repository no longer start
  `git` at all and report nothing, as before.
- `unused-import` no longer reports imports in files that contain `#if`. The index sees one build
  configuration, so an unconditional `import Combine` used only inside `#if os(iOS)` looked unused
  in a macOS index, and `fix --apply` removed it and broke the other configuration. Import facts
  carry an optional `fileHasConditionalCompilation` flag; older saved snapshots without it still load.
- Synthesized `Codable`/`Equatable`/`Hashable` retention now follows the compiler index as well as the
  inheritance clause. Stored properties are kept when the conformance is written as `Swift.Codable`, a
  composition, a type alias, or inherited through a project protocol (`protocol APIRequest: Encodable`,
  `struct Login: APIRequest`); these were reported as unused although synthesized coding reads them.
  `Comparable` now counts as `Equatable`. A superclass conformance still does not reach subclass
  properties. Retention only widens, so findings can disappear but not appear.
- Cases of `Codable` enums without raw values are retained while the enum itself is used
  (`codableEnumCase`, governed by `retain_codable_properties`): synthesized decoding creates them by
  name. Like the synthesized `Equatable`/`Hashable` properties, the cases do not keep their enum alive,
  so a `Codable` enum nobody uses is still reported.
- Target-scope capture inventories (SwiftPM and Xcode) now skip SwiftPM scratch directories such as
  `.build-fresh` the way they already skipped `.build`. Dependency checkouts under a leftover scratch
  path were hashed as project inputs and could exceed the inventory budget, refusing the capture.
  `Pods`, `Carthage` and checkouts outside scratch paths are still inventoried because they can be
  real build inputs.
- The agent skill now lists the MCP `cartograph_prepare` tool and how to use it. It shipped in 0.30.0
  without a mention in the skill, so agents could not discover background preparation. A test now
  fails when any published MCP tool is missing from the skill.
- The Claude Code plugin manifest (`.claude-plugin/plugin.json`) declared version `0.19.0` through
  0.30.0, so a plugin cache keyed on the manifest version could keep serving the old skill. It now
  matches the CLI version, and both CI and the release workflow fail when the two differ.
- The `query` contract now documents the fifth reachability `state`, `unknown`, returned when the
  declaration is not in the symbol-level reachability graph. Consumers that only handled the four
  documented values should treat it as missing evidence, never as `unreachable` or unused.

## [0.30.0] - 2026-11-03

- Keep value-flow value and origin budget states absorbing across later joins.
- Count nominal types and protocols in Martin abstractness, excluding type aliases
  and associated types without changing graph projection or retention semantics.
- Locate layer violations at observed references rather than source declarations;
  missing reference locations remain unknown.
- Build each strongly connected component's adjacency once when `cycles` looks for its
  representative path, instead of re-filtering and re-sorting every vertex's edges for each of
  up to 32 search starts. Reported cycles are byte-identical; a 5,000-vertex component searched
  from all 32 starts goes from 78 ms to 6 ms.
- `cycles` finds a two-node cycle anywhere in a strongly connected component before its bounded
  breadth-first search. A component larger than 32 nodes whose only two-node cycle lay past the
  first 32 search starts was represented by a longer cycle. Components of at most 32 nodes, or
  whose two-node cycle the bounded search already reached, report the same cycle as before; the
  READMEs now state when the representative cycle is guaranteed shortest.
  **Upgrade note:** a cycle's baseline fingerprint is the sorted node list of its representative
  path, so an affected component is re-keyed — `cycles`/`check` with a baseline report its
  two-node cycle as new and the old entry stops matching, and its SARIF result carries a new
  message and location, so a code-scanning alert for it closes and a new one opens. If a
  suppressed component surfaces this way after upgrading, review it and rewrite the baseline with
  `cartograph baseline --write`. Library callers that set `CycleDetector.Options.minimumLength`
  above 2 (the CLI uses 2) now filter such components out, as they already did for components of
  32 nodes or fewer, because the representative is the two-node cycle.
- Add an optional `match_on` to layer definitions (`name`, `module`, `path`, one value or a list)
  so a pattern meant for one kind of candidate stops matching the others — for example a module
  rule `Networking` no longer catches an `App.Networking` namespace type with `match_on: module`.
  `name` includes the module-qualified name, and a `path` pattern without `/` is matched against
  every component of the absolute and relative path (each directory and the file name), so a
  `path`-only `*Network*` still matches files under a `Network/` directory, a file named after its
  type, and every file when a directory above the project root matches. Layers without
  `match_on` match name, module and path exactly as before and
  serialize unchanged; an unknown value, an empty list or an empty `match_on:` is a configuration
  error, and `validate()` rejects an empty list built in code. `rules --explain` appends the
  restriction to the matched line only for layers that set it.
- Layer rules no longer count synthesized `retention` edges as dependencies, matching coupling
  metrics and cycle detection, which already excluded them. No analysis currently emits such
  edges; graphs built by embedders are affected. Reachability still follows them.
- New public API in `CartographCore`/`CartographAnalysis`: `LayerMatchTarget`,
  `LayerDefinition.matchTargets` (and the `matchTargets:` initializer parameter, default `nil`),
  `LayerRuleEvaluator.LayerAssignment.Match.matchTargets` and `EdgeKind.isSourceDependency`.
  All are additive; existing signatures keep working.
- `dead --explain` says that a top-level declaration in `main.swift` is kept because it is
  top-level there, instead of calling it an `@main` entry point, and that such declarations are
  kept whether or not top-level code uses them. The retention reason value (`entryPoint`) and
  the JSON outputs are unchanged; the READMEs' retention table now lists the rule.
- Document that `superfluous-ignore` judges comments in source order: of comments that keep only
  each other alive, the earlier one is reported. Behavior is unchanged and now pinned by tests for
  both orders.

## [0.29.0] - 2026-10-25

- Add opt-in bounded Xcode affected-test captures with explicit scheme/test-plan target membership,
  consumed source-record module evidence, built bundle identity and whole-product byte validation.
  Matched scope can emit review selectors while retaining excluded-path warnings; unknown or
  truncated proof still refuses. CLI and MCP bind the same captured input generation.
- Bind Xcode selectors to verified `.xctestrun` BlueprintName/project targets, while
  preserving compiler-module and built-bundle identities separately. Missing selector
  identity evidence refuses narrowing even when an older scope document still decodes.

0.29.0 was published on 2026-10-25. The universal archive and Homebrew formula
are available. Fresh archive, Mint and SwiftPM CLI contracts passed, together with
Homebrew installation and formula tests. See the [published release](https://github.com/ictechgy/cartograph/releases/tag/0.29.0)
for the immutable source tag and archive.

### iOS development profile and validation limits

- Add the bounded v4 iOS Simulator source/producer connection. The generic capture command
  uses build-for-testing without operating a device.
  Corrected sources compile and pass the Swift tests and coverage gate. Preserve workspace
  xcconfig identities through the Python producer as well as the Swift consumer, with
  merge-to-membership regressions. Generic SDK capture and actual CLI/MCP consumption pass
  for a controlled app-hosted XCTest/local-package fixture, including malformed proof and
  same-mtime record rejection. A separate controlled Xcode 27/iOS 27 app-hosted run passes
  full two-test and selected one-test execution. General/private workspace acceptance and
  other platform combinations remain unverified; static candidates do not authorize test omission.
- Keep shared input syntax and the five-value iOS validation context independent of the
  membership and receipt store, removing the draft's two strict type cycles without
  changing the receipt format or refusal conditions.

### Added

- `fix --apply --verify-command` optionally runs one explicit JSON argv verification command
  at the project root. Failed or interrupted verification restores unchanged Cartograph-owned
  edits from private byte backups; conflicting changes remain intact with a recovery journal.
  The default dry run and unverified explicit apply behavior remain available.

- Capture explicit multi-project macOS Swift workspaces in target-scope receipt v3, preserving
  project-qualified PBX identities, cross-project product/dependency proofs and finite local
  packages. Missing or ambiguous workspace evidence refuses selectors with the original warnings.
  Packages may be shared inside the workspace root and targets may consume several distinct
  packages; actual source/record/object/aggregate/optional-framework/native link chains remain
  required. Candidate proof documents share regular-file byte budgets, raw test product paths
  reject outside aliases, and UTF-8-only workspace/scheme XML keeps DTD refusal encoding-safe.

- `dead --since <revision> --since-lines` optionally filters diagnostic locations to changed
  current lines, keeping the file-level default and whole-project analysis. Net merge-base-to-worktree
  hunks preserve final staged/unstaged coordinates; uncertain mappings retain whole files, and
  unresolved conflicts or ambiguous merge-bases fail instead of silently narrowing the report.

- Optional `receiverPrecision` evidence in current `impact` and `affected` results explains
  bounded final-receiver/self-call refinement, exclusions and fallback budgets. Unknown,
  nonfinal, polymorphic, callable-value and historical paths remain conservative; source
  verification failure or conflicting states restore the whole prior candidate traversal.
- Optional `affected --target-scope` verifies a bounded SwiftPM source-membership capture
  against current inputs and separates blocker paths. Original coverage warnings and Xcode
  scheme uncertainty remain; this does not authorize test omission.
- `dead --file-summary` and `--generated-suggestions` add file/rule/severity counts and
  bounded observed-header suggestions without suppressing findings or changing retention.
- JSON `--limitations summary` aggregates exact codes with counts, bounded original examples
  and omitted details; the default full output, status and safety signals remain unchanged.
- MCP `cartograph_prepare` starts, polls and cancels one background preparation generation.
  Deadlines and late-result discard are explicit; native reads are not forcibly interrupted.

- Reproducible SwiftPM Git change capture (`Scripts/cartograph-git-impact.py`) builds independent
  before/current worktrees with fresh indexes, preserves deleted/renamed file seeds, and reports
  exact commits, source content stability, preparation cost, and unmodeled changes.
- `cartograph_impact` accepts an optional project-local `before` snapshot. Impact results preserve
  side identity, capture fingerprint/revision when available, freshness uncertainty, selection
  precision, and depth/output budgets. Snapshot v2 remains compatible with older captures.
- `impact --files-from` accepts a bounded JSON path array, including an empty actual patch.
  Fresh snapshots use a physical project root so macOS path aliases remain relocatable without
  rereading historical sources. Externally supplied contexts retain an unknown input fingerprint.

- Expose `IndexStoreLocator.storeRecency(at:)`, the store recency that candidate selection and
  index freshness now share; `CoreDataGeneratedClassScanner.topLevelClassName(source:)`, the
  "exactly one top-level class" rule that `inspect` applies; and
  `ReachabilityAnalyzer.Options.computesSuperfluousIgnores` (default `true`) for callers that do
  not read superfluous-ignore findings.
- The GitHub Action accepts an optional `sha256` input, the SHA-256 of
  `cartograph-<version>-macos-universal.tar.gz`. The download must then match it as well as the
  digest GitHub recorded, so a replaced release asset fails the step. Combining it with `binary`,
  which skips the download, is rejected (exit 64).

### Fixed

- Layer rules and `rules --explain` match compiler locations against project-relative paths as
  well as absolute paths. Anchored directory patterns such as `Features/**` now enforce the same
  rules as their absolute equivalents; existing first-layer precedence and module-name rules remain.

- Git lookups reject non-UTF-8 filter-driver names before reading worktree contents, preserving
  exact Unicode driver identities through private temporary Git config includes. Analysis-session
  fingerprints include line-scope selections so a
  factory changing only selected lines cannot reuse a stale report scope.

- Keep concurrent synchronous index loads from starving the upstream async library registry on
  macOS 15+ by using a dedicated task executor. Preserve macOS 14 deployment compatibility, add
  `IndexStoreProvider.loadSnapshotAsync()` for blocking work outside Swift tasks, and bound library/store
  opening bridge waits to 30 seconds. Preceding database-backed initialization and record scanning are
  outside that budget. This is not per-request stall isolation or a guarantee of C-work cancellation.

- Import usage includes extension members' observed declaration modules, including `Int` extensions.
  Missing source index units suppress import-removal candidates; parse-only fixes explicitly require a rebuild.
- Compiler-observed macro references retain the macro independently of the annotated type's runtime reachability.
- Source inventory respects Git ignore rules, tracked-file precedence and nested repository boundaries,
  retaining explicit coverage uncertainty for excluded inputs.
- Adjacent SwiftPM build metadata can identify expected local module sources absent from the selected
  capture, with bounded input and explicit unverified membership/freshness. This is not Xcode coverage proof.
- Same-type query names resolve compiler-proven extensions to their unique nominal type; genuinely
  different types and uncertain extension identities remain ambiguous.
- Snapshot capture and comparison share an explicit bounded `--snapshot-max-mib` budget (default 128,
  maximum 1024), also available through MCP and the Git capture helper. Compression remains unsupported.
- Preserve compiler-associatedtype witnesses with reachable-owner evidence; retain synthesized
  Equatable/Hashable members only when their owner is reachable.
- Attribute file/module reference edges to evidenced declaration sites, preserving uncertainty when
  occurrence ownership is unavailable; keep semantic symbol/type graph ownership.
- Preserve known Clang implementation unit modules and report unknown local Clang ownership.

- Filter control (Cc) and format (Cf) characters, such as line feeds, carriage returns, ESC and
  U+202E, from human-readable output with the same `PrintableText` rule the machine reporters
  use: the default text reporter, the `metrics` table, DOT and Mermaid graphs, `routes`, `bridges`
  and `schema` text, `dead`, `cycles` and `rules --explain`, and the not-found and ambiguous-name
  messages of `--explain` and single-name `query`, including the one written to standard error.
  In these outputs file paths, declaration names and `.cartograph.yml` text can no longer add
  lines, clear the screen, set the clipboard (OSC 52) or reverse displayed text. DOT node IDs and
  cluster names spell such characters as visible escapes like `\u{200B}` instead of dropping them,
  so files whose names differ only by them stay separate nodes with their own edges. Unicode line
  and paragraph separators (U+2028, U+2029) are neither control nor format characters and still
  pass through. Output changes only when such characters are present; JSON, SARIF and the other
  machine formats are unchanged.
- `InterfaceBuilderScanner.scan(roots:)` and `SnapshotEnricher` given `interfaceBuilderRoots` now
  skip the shared build-artifact directories, including `node_modules`, `.build-*`, `.swift-build`,
  `.benchmark-results` and `.omc`, so embedders that pass roots no longer retain app types named by
  third-party or rebuild-scratch documents. The CLI already filtered its inventory this way; its
  output is unchanged.
- `baseline` now records module- and type-level cycles, the two levels `check` gates, plus the
  configured level when it is `file` or `symbol`, deduplicated by fingerprint. It previously
  recorded only the configured level (module by default), so existing type cycles kept
  `check --strict` and `cycles --level type --strict` failing after a baseline was adopted.
  Existing baseline files stay valid; rewrite them to add type-cycle fingerprints, which raises the
  "Wrote N findings" count. It also records the `unused-import` and `unused-parameter` warnings
  that `fix` leaves alone once the baseline accepts them, so `baseline` followed by a `fix --strict`
  dry run exits 0 instead of failing on existing imports and parameters. Import entries name the
  file relative to the project root (absolute only for a file outside it), so a committed baseline
  also matches in a checkout at another path; an entry written with an absolute path still matches
  at that path.
- `cycles --explain` applies the baseline as `dead --explain` does. Cycles the baseline suppresses
  no longer count as findings, so `--strict` exits 0 for them, and
  `CommandOutcome.suppressedCount` reports how many were suppressed. The explanation text is
  unchanged, and `max_cycles` is still not applied.
- When several index stores remain candidates, choose the one whose units were written most
  recently (the latest of the store root, `v5/units` and `units`), as the README describes, instead
  of comparing store-root modification times. Roots keep their creation time while records
  accumulate in `v5/units`, so a DerivedData store created yesterday could win over a long-lived
  `.build/out` store whose units were written today. Index freshness uses the same definition. A
  single candidate or an explicit `--index-store` path selects the same store as before.
- Read the Interface Builder and Core Data model resources that runtime discovery scans (8 MiB),
  runtime evidence (2 MiB) and Core Data generated sources (4 MiB) only up to their documented
  limits instead of loading the whole file before the size check. Session input fingerprints hash
  files in 1 MiB chunks instead of loading each input whole. Limitation and error messages are
  unchanged. Fingerprint values change, so runtime traces and runtime plans recorded by an earlier
  version report changed inputs and must be collected again. Other reads still have no size limit:
  syntax enrichment reads each source and Interface Builder document whole, and so do `routes`,
  `bridges`, `schema`, `fix` and `dataflow` for the sources they scan.
- A discovered source or resource whose path or symlink target looks sensitive, such as
  `Config/.env.swift` or a link to `cert.pem`, no longer fails session fingerprinting with
  `sensitiveInput`. Neither does the index unit that a per-file (non-whole-module) build names after
  such a source's object file (`.env.o-<hash>`). The failure repeated on every `serve` tool call and
  on `runtime collect`, `plan` and `check`, `impact --trace` and `--coredata-build-evidence`. Such
  inputs now contribute their path and file status (including change time, so edits still change
  the fingerprint) without being read. Configured inputs (configuration file, baseline, external
  retentions), the index-store library and build-evidence paths are still rejected.
- `routes` keeps same-file static path facts such as `API.base + Route.users.rawValue` when the
  value-flow rescan spells a file path differently from the first pass, as macOS does for projects
  under `/tmp` or `/private` or reached through a symlink. The duplicated declarations made those
  values ambiguous, so the call was counted only as an unreadable request sink.
- Runtime-name resolution in the default syntax enrichment, which `dead`, `cycles`, `rules`,
  `query` and MCP all run, no longer grows exponentially on alias chains that reuse an earlier alias
  (`x1 = x0 + x0`) or on interpolations that branch at every step; a 25-line file could use tens of
  gigabytes. Exported `nameAPIReferences` drop exact duplicates, and
  `SwiftSyntaxAnalyzer.analysisRevision` moves to 23 so syntax caches from earlier versions are
  rebuilt.
- Reading a crafted index whose USR has a non-ASCII digit where a module-name length is expected no
  longer crashes. Compiler-generated USRs are ASCII, so results for real indexes are unchanged.

### Changed

- `--since` now reports a tracked file whose content is unchanged but whose stat differs (for
  example in a copied working tree or after a file is rewritten with the same bytes, until git
  refreshes its index) as changed, because the working-tree diff no longer refreshes the index. A
  file a filter normalized (such as Git LFS) looks changed in that state too, because git now
  compares it without the filter, so `--since` includes it and
  `impact --format language-traversal` omits the `HEAD` revision.
- `impact --format language-traversal` also omits the `HEAD` revision when the project contains a
  submodule; pass `--revision` to record one. A repository that configures a filter driver whose
  name cannot be disabled with `-c` (it contains `=`) makes `--since` fail (exit 2) and the
  revision be omitted; analyze a fresh checkout such as a `git clone --no-local` copy instead.
- In a partial clone, `--since` and the language-traversal revision no longer let git fetch missing
  objects, and the commit-range comparison of `--since` no longer detects renames, which read old
  blob contents; the reported paths are the same. A blobless clone (`--filter=blob:none`) therefore
  works without fetching, while a comparison that needs a tree the clone does not hold, as in a
  treeless clone (`--filter=tree:0`), fails (exit 2), and a revision check that needs a missing
  object omits the revision. The `--since` error now also suggests checking out without a tree
  filter.
- `schema` no longer emits `relation-use` facts for three SQL shapes that name no relation,
  following the rules every persistence producer shares through the isthmus contract: a CTE name
  used unqualified in the same statement, a `FROM` inside function arguments
  (`EXTRACT(YEAR FROM created_at)`, `TRIM(BOTH ' ' FROM name)`, `SUBSTRING(name FROM 2)`), and the
  operand of `IS [NOT] DISTINCT FROM`. A placeholder in those positions is no longer counted under
  `unjoined-dynamic-relations`. The CTE rule covers the whole statement, so a CTE named after a
  table also hides that table's use there.
- Sources behind a directory symlink that leaves the project root are no longer analyzed, so a
  declaration used only from there can now be reported unreachable. Every response that carries
  `limitations`, including the `routes`, `bridges`, `schema` and `dataflow` documents, then lists
  `symlinked-directories-outside-root` with the links' project-relative paths; like a missing
  source it downgrades `bound` dispatch to `candidate` in `impact --format language-traversal` and
  makes `affected --format xcodebuild` print no selectors (exit 2). Run with `--project` at a
  directory that contains the linked code to keep analyzing it.
- The GitHub Action splits `args` with shell-like quoting (Python `shlex`, as the GitLab component
  does) instead of plain word splitting: quotes group words and a backslash escapes the next
  character, while `$`, command substitution and glob characters stay literal. Quote and backslash
  characters therefore no longer reach the CLI verbatim, and `args` with an unclosed quote or a
  trailing backslash now fail the step with `exit-code` `64` before the CLI runs.
- With `version: latest` (the default) the action logs a notice naming the release it used and
  recommending to pin `version` and `sha256`. A latest release that is not a CLI release (such as
  `action-v1.0.0`) now fails with a clear error instead of a missing-asset download failure.
- `cycles --since` now scopes cycles the way `check --since` does: a strongly connected
  component's cycle is reported when any node of the component (a type's extension members and any
  file of a module included) has a declaration in a changed file. It used to keep a cycle only when
  its representative path started in a changed file, so a pull request that closed a cycle from
  another member's file passed `cycles --level type --since … --strict` while `check --since`
  failed. Module cycles, which have no location and were therefore always reported, now need a
  changed file in one of the component's modules. Output without `--since` is unchanged.
- After the baseline is written again, `dead` no longer prints the `unused-import` and
  `unused-parameter` warnings it records and counts them as suppressed, and "Wrote N findings"
  grows by their number. The `check` output, the diagnostics' JSON `subject` values and the
  `dead --strict` exit code, which counts only `unused-symbol`, are unchanged. Earlier releases do
  not match the new relative import entries and keep reporting those imports.
- Relative `index_store_path` and `derived_data_path` in `.cartograph.yml` now resolve against the
  project root, like `baseline_path` and `external_retentions_path`, instead of the directory the
  command runs in. `cartograph check --project ios` from a monorepo root therefore finds
  `derived_data_path: DerivedData` at `ios/DerivedData`, as the `init` template suggests; a
  configuration that spelled the path from the working directory (`ios/DerivedData`) must drop
  that prefix. `--index-store` and `--derived-data` still resolve against the current directory
  and are passed on as absolute paths, so "Searched:" lists absolute paths.
- A baseline named with `--baseline` or `baseline_path` that does not exist now stops `dead`,
  `cycles`, `metrics`, `rules`, `fix`, `query` and `check` with a usage error (exit 64) before the
  index is opened. It used to be skipped silently, so every accepted finding came back as new and
  `query` lost its `suppressedByBaseline` marks. `serve` refuses a missing `--baseline` at start,
  and a missing `baseline_path` makes `cartograph_query` and `cartograph_check` return an error
  result. The default `.cartograph-baseline.json` is still read only if it exists,
  `baseline --write` does not need the file, and a named file that cannot be read still exits 2.
  For library users, `CartographService` methods that apply a baseline throw
  `CartographError.invalidBaseline` for a missing named file
  (`CartographError.missingBaseline(at:)`), and `requireConfiguredBaseline()` checks it up front.
- `Package.swift` pins `indexstore-db` to commit `64aa0b26913249c4e7c21d351a215fba02702003`, the
  `release/6.4.1` head this release was built and tested with, instead of following the branch.
  SwiftPM ignores a dependency's `Package.resolved`, so a project that added Cartograph with
  `revision: "<tag>"` for the command plugin got whatever the branch held when it resolved; it now
  builds the tested commit. `swift-lmdb`, which `indexstore-db` requires by its `release/6.4.x`
  branch, still follows that branch unless the project commits its `Package.resolved`. A graph in
  which another package requires `indexstore-db` by a branch (even `release/6.4.1`) or by another
  commit now fails to resolve ("required using two different revision-based requirements").
- Interface Builder enrichment collects only the `customClass` names that retention marking reads
  instead of also scanning outlets and actions in every document. Retention marks are unchanged,
  and the Interface Builder phase takes about half as long on large storyboards.
- Syntax scanning repeats less work. `bridges` builds the React Native macro patterns once per file
  and skips lines without a macro marker; Objective-C files without macros went from about 650 µs
  to under 4 µs per line. Per-file `routes` scanning no longer copies the project surface, computes
  conformances only for adapter candidates and looks up type and router protocol chains by last
  name, so its cost no longer grows with project size. The enum-decision and local-function binders
  index only the positions they look up, and the local-function scanner skips bodies without a
  nested function declaration.
- Reachability and queries repeat less work. `CodeGraph` sorts its node list once when created.
  Superfluous-ignore counterfactuals no longer copy the closed reachable set for every ignore unit,
  and `check`, `baseline`, `fix` and `dead --explain`, which never report them, skip them. notFound
  suggestions use a lazily built name index with bit-parallel edit distance and are computed once
  per distinct name within `query --batch`, an MCP query batch or an Impact symbol selection.
  Runtime discovery looks declarations up by name instead of scanning all of them per boundary.
- Index reading keeps occurrence-deduplication keys only for the current record and compares
  relations as sorted (USR, role) pairs, lowering peak RSS by about 13% at 3.5 million occurrences.
  Snapshot conversion no longer builds discarded strings or rehashes path keys for each occurrence.
  Crafted USRs containing `,` or `:` no longer merge occurrences whose relation sets differ.
- Kit resolves each path once per operation instead of once per occurrence, node or diagnostic in
  value-flow loading, limitation collection and runtime plan/check freshness. Core Data
  generated-class verification reads each generated source once and builds its lookup tables once
  per call. Path-filter glob matching pre-splits pattern segments, and Kit no longer rebuilds the
  path filter for each item.
- The syntax cache in `$TMPDIR/cartograph-syntax-cache` now uses format 16. Locations inside a
  file's entry no longer repeat that file's path, and blocks nested in a recorded function or
  accessor body are no longer stored as separate body ranges (the covered positions are the same).
  On this repository the cache shrank from 17.4 MB to 5.8 MB and warm runs used 13–22% less peak
  memory; on synthetic projects of 250 to 2,000 files it shrank by 71% at every size. Analysis
  output is unchanged. The first run after upgrading discards older caches and parses every Swift
  file again. For library users, `SourceFileFacts.bodyRanges` no longer lists the nested blocks and
  `SwiftSyntaxAnalyzer.analysisRevision` is 24.
- In an MCP session the analysis limitations, the `cartograph_check` result and the test
  lifecycle and name and file indexes that `cartograph_affected` now shares with
  `cartograph_impact` are computed once per generation instead of on every call. Repeated calls in
  one generation answered 49–61% faster for `cartograph_impact` and `cartograph_affected` on this
  repository and 59–79% faster on synthetic projects of 1,000 to 4,000 files, and
  `cartograph_check` answered in about 3–5 ms instead of 0.1–0.7 s, a cost that grew with the
  project. Responses are unchanged. Each response in a generation carries the limitations counted
  for that generation, the same list as its `session` envelope, so an edit made inside the
  freshness window shows up as `index-staleness` once the session re-verifies or after
  `refresh: true`. The exception is the index store's own modification time, which the input
  fingerprint does not cover: when it moves within a generation, responses count their
  limitations again and can differ from the envelope until the next generation.
- `impact --format language-traversal` hashes `graphRevision` by streaming the same bytes into
  SHA-256 instead of building the sorted rows and their JSON encoding in memory, and
  `runtime plan` and `runtime check` encode the graph for `graphFingerprint` 4,096 nodes or edges
  at a time. Both values are unchanged, so isthmus comparisons and stored runtime observations stay
  valid. On a synthetic graph of 200,000 nodes and 1.96 million edges, `graphRevision` took 1.6 s
  instead of 4.7 s and no longer added about 0.9 GB of memory, and encoding the runtime graph
  fingerprint added 464 MB instead of 2.1 GB. On a 5,000-file synthetic project the
  language-traversal command ran 6% faster, and `runtime plan` peaked 13% lower in the runs whose
  peak was the graph fingerprint.
- `runtime plan` and `runtime check` hash `--executable` in 1 MiB pieces instead of reading the
  whole file, and the chunked reads behind the session input fingerprint no longer keep every
  piece until the command ends. With a 512 MiB executable, `runtime plan` peaked at 51 MB instead
  of 570 MB. Fingerprints are unchanged.
- Except where a Fixed entry or a behavior change listed above says otherwise, output and exit
  codes are unchanged. The measurements behind these changes used synthetic release-build
  harnesses, apart from the figures an entry gives for this repository, and show reduced work on
  those shapes, not a general end-to-end speedup. `CodeGraph`'s stored sorted arrays add about 6%
  peak RSS on large graphs without ignore comments, and the suggestion index adds memory after the
  first notFound suggestion (about 9% peak RSS on a 420,000-node synthetic graph).

### Security

- `--since` (every command that accepts it) and the lookup of the default
  `impact --format language-traversal` revision no longer run content filter drivers
  (clean/smudge/process), external diff or textconv drivers, fsmonitor, commit-signature programs
  or submodule configuration defined by the repository under analysis. They also set
  `GIT_NO_LAZY_FETCH=1`, so git no longer fetches a missing object from a partial clone's promisor
  remote, a fetch that runs commands the repository's configuration chooses
  (`remote.<name>.uploadpack`, `core.sshCommand`, an `ext::` URL). This extends the 0.12.0
  guarantee for a crafted `.git` directory, which covered fsmonitor only, to git's content filters
  and lazy fetches. Refusing the fetch needs git 2.45 or a May 2024 security release of an older
  line (such as 2.39.4 or 2.44.1); an older git ignores the setting and still fetches.
- Project walks no longer follow a directory symlink whose target resolves outside the project
  root. One link such as `Sources/App/vendor -> /` made every command enumerate (and the MCP
  session hash) the whole target tree, and mixed facts from foreign sources, with absolute paths
  outside the project, into `dead`, `routes`, `bridges` and `schema`. Symlinks that stay inside the
  root and file symlinks are followed as before.
- The GitHub Action checks each downloaded release archive against the SHA-256 digest GitHub
  recorded for the asset before extracting it, extracts only the `cartograph` executable (a link
  there is rejected), and runs the binary for the first time (`--version`) in a separate step that
  does not receive `GH_TOKEN`. The nested `github/codeql-action/upload-sarif` is pinned to the
  v4.39.0 commit. `version` must be `latest` or `MAJOR.MINOR.PATCH` (exit 64 otherwise), because it
  reaches gh's request path and jq filter. These and the other action changes above reach
  consumers with the next `action-v*` release; `action-v1.0.0` does not have them.
- The release workflow publishes only commits that are already on `main`. Before building, it
  fetches `main`'s history and stops when the source commit is not an ancestor, for a version-tag
  push and a manual dispatch alike, so a tag pushed on an unmerged branch commit no longer builds
  or publishes a release. A hotfix is merged to `main` before it is released.

## [0.28.0] - 2026-10-19

[Published release](https://github.com/ictechgy/cartograph/releases/tag/0.28.0), from reviewed source
`a7f3f6b0d4e133bc9fe70ea8218261f8157555d1`. The
[release workflow](https://github.com/ictechgy/cartograph/actions/runs/39179128842) passed the universal
build and extracted-package verification gates before publication. The
[Homebrew update](https://github.com/ictechgy/homebrew-tap/pull/63) passed public archive installation
and formula tests on macOS arm64, including
[post-merge validation](https://github.com/ictechgy/homebrew-tap/actions/runs/39181570778).
The release archive SHA256 is `df5a9a8fea14769e7904e0c315421c527c29907969d4fce00e0e28c013cc3b17`.

### Added

- Preserve optional `IndexedSymbol.compilerUnitTest` declaration provenance independently of
  syntax-based retention: `true` records an observed compiler test bit, `false` records its absence,
  and `nil` means it was not captured. Neither `false` nor `nil` proves a declaration is not a test.
  Exact-USR merging and snapshot/value-flow copies retain the observation.
- Expose `XCTestIdentityFacts` for exact compiler XCTest ancestry and supported method identities.
  Same-named declarations in different modules retain separate USRs, owners and ambiguity results.
- Add the public SwiftPM target-evidence data model, `SwiftPMDeclaredTarget` and pure
  `TestTargetMembershipFacts`. These describe explicitly captured source membership, not current
  package completeness or executable tests. Receipt acquisition and validation remain controlled
  test-support code: there is no production producer command or receipt-input option, and this
  data is not used to authorize CLI test selectors.

### Fixed

- Keep conditional framework witnesses conditional when calculating `dead --report-test-only`.
  A witness reached only from tests or previews no longer becomes an unconditional production
  seed. Production paths still activate the same witness; ordinary dead-code reachability is unchanged.
- Avoid assign-only property findings when a raw compiler override refers to a requirement outside
  the admitted graph, or when source evidence is unavailable. Ordinary write-only controls remain
  reportable; matching is by exact USR rather than a property's name.
- Rank suggestions using each exact node's best alias before applying the existing deterministic
  ordering and limit. Alias dictionary visitation order no longer fixes a worse score prematurely.
- Include Interface Builder `outletCollection` property connections in the existing owner-scoped
  XIB/storyboard resolver and retain the XML connection kind in its evidence. Explicit
  `customModule` disambiguates same-named owners; missing or unknown module evidence does not select
  an arbitrary owner. These are resource-to-code dependencies, not proof of a UI action, navigation
  path or cross-process UI/E2E execution.

### Changed

- Narrow `affected` XCTest class/method selectors only with exact framework ancestry, compiler
  method provenance and the existing hierarchy/runtime-name checks. A selected class must own or
  inherit a verified method. Legacy/name-only candidates remain included, but select their module
  rather than an unproved class or method. Swift Testing and other unsupported narrow forms also
  retain module-wide selection.
- Report uncertain framework identity and the explicit assumption that indexed module names match
  test-target names in the chosen scheme. Framework identity alone is not target membership,
  executable-test discovery or permission to skip other tests.
- Reuse graph-bound XCTest lifecycle preparation, raw file-to-node grouping and symbol-name lookup
  within one immutable analysis context. File-only requests skip name lookup; source refresh and
  supplemental Core Data contexts prepare independent values. Runtime contracts and traces remain
  request-specific. Every file request still resolves current path aliases, including symlink
  retargets, and constructs its selected results.
- Found-symbol queries share the existing reachability kernel without computing dead-code-only
  findings and counterfactuals. Full dead-code analysis, public `UnusedCodeReport` storage/equality,
  retention explanations and query documents keep their existing contracts.
- Correct benchmark accounting to compare end-to-answer clocks, prepare reverse adjacency once
  per generation and keep baseline-only oracle validation outside timed preparation. Rotate the
  completed one-off Impact timing experiment to the bounded paired query diagnostic; historical
  Impact receipts and ordinary Impact correctness/cache/refresh checks remain.

### Compatibility and migration

- This minor version includes additive public metadata and analysis APIs as well as correctness
  fixes. Existing ordinary `IndexedSymbol` initializer calls retain their defaulted arguments.
  Captured initializer function references may need their types updated. Swift binary ABI
  compatibility is not promised: rebuild embedding clients against the new library.
- Analysis snapshots remain v2. Older snapshots decode with unavailable compiler-test provenance;
  older readers can ignore and lose the new optional field on round-trip. Rebuild/reindex as needed
  and recapture with a capable version to obtain facts absent from an old snapshot. Syntax-cache
  facts are not a substitute for compiler provenance.
- The original graph-only `XCTestIdentifier.identifier` signature remains callable but returns
  `nil` because a graph alone cannot prove the raw framework identity. Embedders that need a narrow
  identifier must supply `XCTestIdentityFacts` from the same snapshot and retain the documented
  module-to-target assumption. Handle `nil` conservatively rather than treating it as no affected tests.
- Test lifecycle dependencies, inherited hooks, async XCTest declarations and indexed Swift Testing
  declarations remain covered by regression fixtures. Parameterized cases and UI/integration/E2E
  runtime relationships are not inferred solely from names or framework ancestry. Module-collision
  tests combine actual compiler evidence with separately labelled synthetic graph/resource controls.

### Performance evidence

- The [isolated query run](https://github.com/ictechgy/cartograph/actions/runs/39160819347) compared
  pre-split `54b1b41c` with the reviewed query candidate on one frozen project. All 28 fresh-process
  calls passed complete output/exit/ordinary-stderr and input-identity checks. Instrumented found-facts
  medians were **29.584 -> 15.727 ms**; uninstrumented whole-command medians were
  **439.263 -> 440.911 ms**. The median of paired baseline/candidate wall ratios was 1.041, a different
  statistic from the ratio of those absolute medians.
- The separate [combined-main run](https://github.com/ictechgy/cartograph/actions/runs/39163522638)
  at `3f418d41` passed the same 28-call checks: found-facts medians **30.357 -> 17.749 ms**,
  uninstrumented whole-command medians **513.476 -> 410.261 ms**, and instrumented whole-command
  medians **488.747 -> 502.183 ms**. Four pairs per instrumentation state cover the found case;
  each other request shape has only one pair per state.
- These receipts support reduced preparation work on the measured workload, not a general latency
  or IndexStoreDB-superiority claim. Impact and whole-command measurements remain mixed.
  Timing uses fresh processes rather than a proven cold cache; RSS is process-lifetime high-water,
  not phase or process-tree memory. Instrumentation overhead is not isolated and
  `final_evidence: false` remains unchanged.

## [0.27.1] - 2026-10-17

[Published release](https://github.com/ictechgy/cartograph/releases/tag/0.27.1) from
`41eb2df349eed5e5593d0edf948c86c3750150c7`, after the
[universal-package verification](https://github.com/ictechgy/cartograph/actions/runs/39046187278) passed.

### Changed

- Prepare the initial Impact traversal frontier from the already-sorted changed IDs instead of
  sorting every graph ID. Preserve the sorted-frontier invariant without sorting it again at each
  traversal layer, including the existing first-witness dispatch-parent ordering.
- Build the symbol-name query index only when an Impact request includes symbols. File-only,
  resource-only and empty selections avoid that unused preparation while retaining their existing
  selection and issue reporting.

### Compatibility and evidence

- Traversal depth, output limits, complete summaries, runtime evidence and deterministic candidate
  ordering are unchanged. No new snapshot format, cache migration or query mode is introduced.
- Regression tests verify complete output equivalence and targeted preparation counts. They do not
  establish an end-to-end Impact speedup or the cause of a particular user's slow request. Context
  loading, file indexing, reachable graph traversal and complete result construction still have
  their existing costs. Existing comparison evidence, including `final_evidence: false`, is unchanged.

## [0.27.0] - 2026-10-17

### Added

- `impact --before` now includes `enumChangeReview` in JSON and text. Compiler-attributed
  `default`/`@unknown default` switches and finite array-literal `contains`/direct negation
  identify decisions to review when cases are added between indexed snapshots. Candidates carry
  enum/case identities, current source locations and explicit coverage limitations; they are not
  proven bugs or runtime paths.
- The packaged-binary change-impact gate exercises paired real compiler snapshots for enum
  expansion, positive/negated membership and fallback decisions through the public CLI.

### Fixed

- Preserve repository-wide tracked changes when `diff.relative=true` and Cartograph runs from a
  subdirectory. Committed, staged and unstaged paths, including rename/deletion seeds, remain
  repository-root relative.
- Validate and relocate historical snapshot roots lexically, preserving `/private/var` and
  `/private/tmp` spellings without resolving historical files or guessing filesystem aliases.

### Compatibility and migration

- Analysis snapshots remain v2. New enum inventory/use facts and comparison output are additive;
  old snapshots still decode, but missing inventories are unavailable coverage, never an empty
  complete case set. Rebuild and recapture the pre-change baseline with enum-aware Cartograph
  before comparing an expansion. Upgrading the tool cannot reconstruct facts absent from an old
  snapshot.
- Syntax cache schema 15 invalidates older cached facts automatically. This cache refresh is
  separate from rebuilding the compiler index and recapturing historical snapshots.
- The first slice requires compiler-bound identities and supported typed-parameter decisions.
  Equality/inequality, if/guard case, filters, dynamic/aliased collections and `allCases` remain
  unsupported. Unknown/custom targets, incomplete inventories and differing build scope stay
  explicit. Ordinary impact status/exit behavior is unchanged; enum candidates add no strict gate.
- See [Enum expansion review](docs/ENUM-CHANGE-REVIEW.md) for migration steps, toolchain limits and
  review guidance. Existing benchmark evidence, including `final_evidence: false`, is unchanged;
  this release does not establish general superiority over IndexStoreDB.

## [0.26.0] - 2026-10-14

Version 0.25.1 was prepared in source but never published. Those fixes are included in this release.

- Preserve optional external-retentions upstream provenance and limitations through analysis,
  explain notes and lossless snapshots. Bound raw input and display independently; stale, unknown,
  legacy and zero-entry context stays explicit without changing retention matching. Source-built
  macOS roundtrip, public-plugin and limitation-scope integration gates passed. Composition using
  compiler-backed Kotlin identities, actual Dartograph/Isthmus producers and the candidate Kartograph
  consumer also passed with authored Flutter API stubs; no Dart/Flutter application build or runtime
  is established. At validation time, published Isthmus and Kartograph versions did not yet include
  the coordinated provenance feature. Companion merge and publication gates remain independent
  of this validated Cartograph support.

### Added

- Reproducible comparison against the pinned upstream `index-dump` executable, with independent
  source oracles, real release-build costs, caller precision/recall, incremental freshness and raw
  timing/RSS evidence. The bounded synthetic fixtures do not establish universal superiority.
- Add explicit `graph --include-self-loops --level symbol` export for recursive compiler calls and
  their occurrence evidence, while preserving default graph, query and architecture-cycle behavior.
- Add opt-in fresh-query phase diagnostics with `CARTOGRAPH_DIAGNOSTIC_QUERY_PHASES=1`.
  Timing is diagnostic and instrumented; ordinary stdout and command outcomes remain unchanged.

### Compatibility

- Ordinary source calls retain defaulted arguments and graph/query defaults. Added initializer parameters
  can affect captured initializer function references; binary ABI compatibility is not promised.
- External-retentions v0, analysis-snapshot v2 and affected-output v1 retain their format versions with
  optional context fields. Older readers may ignore these fields and lose new provenance on roundtrip.
- Embedders must use `ExternalRetentionStore.load(from:)` for provenance-bearing retention documents and
  `AnalysisSnapshotDocument.decode(from:)` for provenance-bearing snapshots so raw input is validated.
  Plain `JSONDecoder` remains supported for legacy documents and snapshots without provenance.
- More complete header and runtime facts can change analysis results and limitations. Conservative
  `affected --format xcodebuild` refusals and bounded batch-input admission are intentional correctness fixes.

### Fixed

- Bound `query --batch` request-file reads to the advertised 1 MiB limit and reject
  nonregular inputs before opening the index; ordinary files and symlinks to them remain supported.
- Read all observed, scoped project-header record contexts in the Clang-enabled graph pipeline,
  including inline call bodies. Record header admission separately from dependency timestamps;
  missing, excluded, unindexed and legacy/unknown header coverage remains conservative.
- Track scoped header and deleted-source dependency dates independently of graph declarations;
  identify affected relative paths in freshness/readability limitations, preserve oldest observed
  coverage across partial multi-context rebuilds, and invalidate cached analyses on header edits.
  The latest-unit timestamp API and legacy snapshot decoding remain compatible.
- Refuse partial `affected --format xcodebuild` selectors when modeled source edits coexist with
  unmodeled configuration or fixture changes; preserve the all-unmodeled all-tests fallback.
- Include Clang implementations and project headers in source/index coverage diagnostics and
  check indexed Clang source readability before narrowing tests.
- Preserve XCTest lifecycle and inherited test execution with explicit automatic provenance,
  including descendants in other test modules, without turning membership into usage.
- `affected` now follows the same automatically discovered runtime connections and resource-to-Swift
  bindings as default `impact`, preserving automatic evidence separately from compiler calls.
  String-based class lookup and resource changes no longer silently omit reachable tests.
- `affected --format xcodebuild` refuses a narrowed test run when automatic runtime analysis has
  unresolved, stale or unsupported paths, or source/index coverage is incomplete. Missing/unreadable
  sources, stale/unindexed files, empty indexes and narrowing filters also block partial selectors,
  including files that produced no runtime facts. JSON/text still report known tests and limitations.
- Affected-result selection, summary and unresolved-input lists now report every output truncation;
  ambiguous candidates share a document-wide budget and colliding test names have deterministic ordering.

## [0.25.0] - 2026-10-09

### Added

- Optional full graph occurrence evidence, source/index inventories and separate module import facts
  support location-aware graph consumers without the bounded query evidence window.
- A separate shared-declaration projection preserves raw graph identities and per-module variants while
  choosing an explicit primary module; unresolved and conditionally compiled correspondence stays visible.
- Explicit `http-wrappers` v2 suffix segment bindings support scalar/array paths with bounded expansion,
  encoding and dynamic fallback. Suffix-free v2 and v1 use the same behavior in this version;
  constructor label/type fixes apply to both.

### Fixed

- Constructor wrapper selection checks the configured path argument for every constructor spelling.
  Implicit enum paths use uniquely resolved initializer parameter types across source files; ambiguous,
  generic, shadowed and trailing-closure cases remain dynamic.

## [0.24.0] - 2026-10-08

### Changed

- CLI analysis reads compiler records and per-file unit dates directly, sharing one relevant-file inventory across graph, resource, limitation, and route scans. The library provider retains its database-backed default mode.
- Ambiguous and missing-symbol queries avoid constructing found-symbol reports and reference indexes. Baseline validation and measured limitations remain eager; mixed and later found queries prepare the same facts once.


### Fixed

- Read every compiler record for a shared Swift file compiled in multiple targets, preserving
  module-specific declarations, cross-target calls and orphan-reference ownership. Relative and
  symbolic-link paths match the selected sources while declaration locations retain their real paths.
- Resolve cross-file String enum raw values, immutable static String members and unambiguous type
  aliases in HTTP paths. Conditional or conflicting declarations, lexical shadows, non-String values
  and bounded evaluation failures remain dynamic instead of producing a guessed route.

## [0.23.1] - 2026-10-01

### Fixed

- Stop reporting table-valued SQL functions such as `pragma_table_info(...)` as table relations; retain unresolved evidence and subsequent real tables.


## [0.23.0] - 2026-09-30

### Added

- `cartograph routes` exports the HTTP requests Swift code makes as an http bridge-facts document
  (`target: "http"`, `roles: ["client"]`, one `route-call` per call site), so isthmus can join app
  calls with server routes and OpenAPI operations by (method, path template). Apps call their own
  endpoint types rather than `URLSession`, and which argument is the path is not in the source, so
  wrappers are declared in an `http-wrappers` v1 file (`--wrappers`); direct `URLRequest`/`URLSession`
  requests are read when their verb and path are provable. Path composition, masking and argument
  binding follow the shared rules of the isthmus contract, and the vendored conformance vectors run
  in the test suite. Unreadable requests, pass-through helpers and stale wrapper declarations are
  counted under the contract's client-side limitation prefixes instead of disappearing, test sources
  are excluded unless `--include-tests`, and the index is optional — without one facts carry
  qualified names and `missing-route-usrs` says so.
- `cartograph routes` reads common Swift HTTP libraries without an `http-wrappers` declaration:
  URLSession/URLRequest (type URL constants, `dataTaskPublisher(for:)`, literal `relativeTo:` bases
  merged per RFC 3986), URLComponents (straight-line `scheme`/`host`/`port`/`path`/
  `percentEncodedPath` assignments), Alamofire (`AF`/`Session` requests with `method:` or the method's
  default verb, `URLRequest(url:method:)`, `request.method =`, and `URLRequestConvertible` routers), and
  Moya (`TargetType`, one fact per enum case). Apps that use these libraries directly had no facts
  unless they wrote declarations for library code. The rules follow the library sources and a recorded
  oracle: a synthetic client's 35 requests, sent through a local recording proxy on macOS 26.7 with
  Alamofire 5.12.2 and Moya 15.0.3 (`experiments/http-client-oracle`), all agree with the emitted
  templates, and a test replays the recording offline. The recording showed that
  `appendingPathComponent`, `appending(path:)` and `URLComponents.path` percent-encode `?`, `#` and
  `%` — a Moya `path` containing `?` is sent as `%3F`, not as a query — so those paths are encoded
  instead of cut at `?`. Router facts carry the enum case's USR (the target type for a struct target):
  the index records every reference to the case, so isthmus trace's reverse traversal reaches
  `provider.request(.x)` and the callers of functions that pass the case along. New gaps use the
  contract's client-side prefixes: unreadable routers and imports of unmodelled clients
  (`route-call-coverage:`), URL-rewriting Moya endpoint mappings and Alamofire adapters
  (`url-rewrite-interceptors:`), and OpenAPI generated-client runtimes (`generated-client-unscanned:`).
  `limitationScopes` are still not emitted, because none of these gaps bounds the paths it hides.
- `cartograph impact --format language-traversal` emits one multi-root traversal as an isthmus
  `language-traversal` v1 document. `change-impact` keeps one `via` per declaration, so with several
  roots isthmus could not tell which route reached which view (a logout route lost the screen `body`
  that called it), and running once per root was slow and bulky. The new document lists every root
  that reaches each declaration, computed in a single pass (a two-nearest-roots BFS plus per-tier
  root-set propagation, checked against per-root brute force and per-root `ImpactAnalyzer` runs), with
  ids equal to the `symbol.usr` of `routes`/`bridges` facts. Names carry the enclosing type
  (`ProfileView.body`) instead of only the module. Evidence tiers are per-root lower bounds: index
  edges are `direct`, override/protocol dispatch and automatic runtime connections are `candidate`,
  and a protocol dispatch is `bound` only when its single implementation is proven in a closed-world
  index. Framework- and runtime-invoked declarations such as SwiftUI `body` and `@main` are named in
  `runtime-invoked-entry-points` rather than given invented callers. `--direction dependencies` walks
  the inverse relation. `unresolvedCalls` and `dispatch` are not emitted because the Swift index does
  not record calls through closures in parameters or locals. `revision` comes from `--revision` or,
  only for a clean project tree, the git `HEAD`; `graphRevision` hashes the traversed graph, so isthmus
  can flag stale analyses instead of reporting `analysis-revision-unknown`. Roots with control
  characters are rejected up front. The `change-impact` output is unchanged.
- `cartograph impact --format language-traversal --roots-from <file|->` reads roots from a file or
  stdin, so isthmus capture can pass thousands of route-call symbols without hitting the argv limit or
  splitting the run. It accepts kartograph's `--roots-from` inputs (a JSON string array, or a
  bridge-facts document whose facts' `symbol.usr` become roots in document order) plus a line format
  (one root per line, LF or CRLF, blank lines and `#` comments skipped). File roots follow positional
  roots, exact duplicates are dropped, and input is capped at 16 MiB and 10000 combined roots. The
  list is checked before the index opens; unreadable or malformed input, empty roots and control
  characters are usage errors (64). The option is rejected outside `--format language-traversal`.
- The MCP server exposes `cartograph_affected`, the test-reachability answer `affected` gives on the
  command line. An agent that has just edited code can ask which tests reach the change from the
  session's prepared analysis instead of launching a process per question; it accepts `symbols` or
  `files` with `depth` and `limit`, like `cartograph_impact`.
- Layer rules accept optional `rationale` and `hint` fields that travel with every violation, as
  `details` lines in the `text` and `json` reports and under `rules --explain`. A bare violation
  invites the shortest edit that gets around the rule, especially from a coding agent; the team's
  reasoning now reaches whoever fixes it. Neither field is part of the baseline fingerprint.
- `affected --format xcodebuild` prints the reached tests as `-only-testing:` arguments so CI can run
  only them. A wrong identifier makes xcodebuild run zero tests and pass, so only identifiers the
  graph proves are narrowed — top-level XCTest classes without subclasses whose runtime name is their
  source name, and their parameterless `test…` methods (checked against real `xcodebuild test` runs:
  a base-class identifier skipped the subclass's inherited test, and an unknown class ran zero tests
  and passed). Swift Testing functions, nested or `@objc`-renamed classes and filtered graphs select
  their whole test module, and a truncated or unresolved answer prints no arguments and exits 2. The JSON
  document carries the proven identifier as `xcodebuildIdentifier`.
- `thresholds.max_efferent_coupling` warns when a node depends on more distinct nodes than the
  configured limit (`efferent-coupling`). Instability is a ratio, so a module depending on three
  others and one depending on thirty can both read 1.00; the absolute count catches a module that
  reaches into every layer.

### Fixed

- `routes` no longer collapses every leading slash of an `appendingPathComponent` argument:
  Foundation removes exactly one, so `//x` is sent as `//x`, and a bare path value appended to a URL
  is no longer guessed to be a single `{}` segment when it may contain slashes.

## [0.22.0] - 2026-09-24

### Added

- `cartograph schema` exports the database relations Swift code references as a
  `target: "persistence"` bridge-facts document, so isthmus can join them with the
  `relation-decl` facts schemagraph produces from the SQL catalog. The scanner is
  import-gated — sqlite3 call arguments, GRDB `sql:`/`Table`/`tableExists`/`databaseTableName`,
  SQLite.swift `Table`/`prepare`/`run`, Fluent `schema`/`query(_:)` — and also reads
  ungated uppercase SQL literals; Core Data, SwiftData, Realm and other frameworks are
  counted under `limitations` because entity names are not catalog relations.

## [0.21.0] - 2026-09-23

### Added

- Compiler-backed complete goldens for redundant public visibility, mechanical fix plans and
  affected tests, with agent guidance on using these reports within the requested editing scope.
- Opt-in reader-cache maintenance with age and disk-budget previews, last-use markers and
  reader locks, plus a bridge source-payload/peak-memory measurement harness. Source snapshots
  remain unchanged and no memory improvement is claimed.
- A GitHub workflow that exercises composite-action SARIF uploads with actual corpus findings.
- A GitLab CI/CD component, published separately as Catalog version `1.0.0`, that runs on a
  macOS runner and publishes Code Quality findings together with the native analysis report.
  The component keeps its verified CLI `0.20.0` and archive checksum pins.

### Fixed

- Reject unexpected action exit codes and missing SARIF reports; discard stale reports before
  running a gate. README examples now pass `--since` through the supported `args` input and pin
  the downloaded binary as well as the action revision.

## [0.20.0] - 2026-09-20

### Added

- Include indexed Clang declarations and references from Objective-C implementation files in the
  graph, enabling external bridge retentions by actual `c:` USR. RN implementation macros now carry
  their source language and uniquely matched compiler identity; remapped JS names are not used as
  selector guesses. Missing or ambiguous identities remain unresolved.
- Export direct Swift `RCTEventEmitter` emissions with `bridges --rn-events` in a separate
  `react-native-event` v2 document for isthmus JS subscriptions. Expo, Objective-C event emitters,
  wrappers and indirect inheritance are outside the scanner's scope.

## [0.19.0] - 2026-09-19

### Added

- `retain_equatable_properties` and `retain_hashable_properties` retention options (both on by
  default) keep the stored properties of `Equatable`/`Hashable` value types. The synthesized `==`
  and `hash(into:)` read those properties without leaving index evidence, so dead-code analysis
  could otherwise report them — matching Periphery's option parity, except Cartograph keeps the
  conservative default. `Hashable` implies `Equatable`, so the Equatable option alone also keeps
  Hashable types' properties; classes are excluded because synthesis does not apply to them.
- The repository ships an official composite GitHub Action (`action.yml`). It downloads a release
  binary (or uses the `binary` input), builds the index with `swift build` (or `build: none`), runs
  one gate (`check`, `dead`, `cycles` or `rules`) with SARIF output, uploads it to code scanning by
  default, and separates "findings" from "the tool could not run" through the documented exit
  codes. `fail-on-findings: false` turns it into a report-only run, and a non-macOS runner fails
  with a clear message because the tool loads `libIndexStore` from the Xcode toolchain.
- `cartograph affected` answers the CI question "which tests does this change touch": from a
  declaration, one or more files, or `--since <revision>`, it follows consumers until test
  declarations (XCTest or swift-testing) are found and reports each test's distance, the path that
  reached it, and the relationship (dependent, dispatch projection, or `changed` for a test the
  change itself touched). Selection, container expansion, dispatch projection and depth limits are
  the same machinery `impact` uses, so the two commands cannot disagree about the same change. An
  empty list says so explicitly and every response repeats that static reachability is not proof
  that existing tests cover the behavior.
- `cartograph fix` plans and applies the safe mechanical fixes for two warning classes:
  `unused-import` removes the import declaration, and `unused-parameter` drops the parameter's
  internal name while keeping its argument label. The default is a dry run that writes nothing;
  `--apply` edits the files, atomically per file. Every edit is re-located in the current source
  (the declaration at the recorded position must still match), an import line must not carry other
  code, and the rewritten file must re-parse before it is written — anything else is reported as
  skipped with a reason instead of guessed at. Baseline-suppressed findings and findings outside
  `--since` are left alone. Without `--apply`, `--strict` fails while the plan is non-empty; with
  `--apply` it fails only when an edit had to be skipped. `--format json` returns the
  `mechanical-fixes` document.
- `dead` reports public declarations whose references all come from their own module, as warnings
  under the `redundant-public` rule. The check asks two conservative questions: does any reference
  come from another module, and is the declaration mentioned in the interface of another public
  declaration? Syntax analysis classifies every reference as an interface mention or a body use —
  a type mention in a signature, superclass clause, generic constraint or default argument keeps
  the target public, while a use inside a function or accessor body does not, and a reference
  whose position cannot be determined counts as an interface mention. Overrides, protocol
  requirements and witnesses, enum cases, Objective-C/Interface-Builder/dynamic declarations, and
  declarations with no references at all are never reported (`unused-symbol` answers the unused
  question separately). With `retain_public` enabled the rule stays silent: that setting declares
  the public surface intentional, and a module reading its own public API would otherwise flood
  the report. Members are judged individually, so a public method only the module calls is
  reported even when its class is used across modules. Modules outside the index are invisible,
  so the finding is a question, not a verdict. Warnings do not count toward `--strict`.
- `dead` reports `cartograph:ignore` comments that suppress nothing, as warnings under the
  `superfluous-ignore` rule — the same judgement Periphery 3.7 added. The check is
  counterfactual: reachability is re-run with only that comment removed, and the comment is
  reported only when no new finding would appear — dead-code, test-only, assign-only-property,
  unused-import and redundant-public findings all count. Comments on genuinely dead declarations keep
  suppressing them, a comment covering a used declaration is flagged, and a file-level
  `cartograph:ignore:all` comment is judged once as a file-scope unit while per-declaration
  comments are judged independently even when every declaration in a file carries one. A
  declaration-level comment covers its whole member subtree — members it ignores are folded
  into that comment's judgement instead of being mistaken for comments of their own, while a
  member carrying its own comment is judged separately. Warnings do not count toward
  `--strict`.

### Fixed

- The persistent index-reader database no longer serves a file's occurrences from a deleted
  "ghost" unit. IndexStoreDB keeps unit entries after the unit file is removed, and
  `symbolOccurrences(inFilePath:)` could resolve to such a stale unit and return zero
  occurrences — silently dropping a whole file's edges (observed as `main.swift` losing all
  top-level references after `.build` was recreated). The unit-file set is now part of the
  database path, so a changed unit set opens a fresh reader database while an unchanged set
  keeps reusing the cache. Stale sibling databases and the unversioned legacy path are pruned
  on open, and an unreadable unit directory falls back to a dedicated `-unverified` path
  instead of reusing the legacy cache.
- `// cartograph:ignore` detection no longer treats a doc comment that merely mentions the
  directive as an ignore comment. The marker is now only recognized at the start of a comment
  line and must be followed by whitespace or end of line, so `/// Use // cartograph:ignore
  to …` documents the feature without marking the declaration ignored.

### Changed

- `serve` re-verifies the session input fingerprint at most once per second instead of
  on every tool call. Fingerprinting stats every source and index-unit file, so on
  consecutive calls it cost more than the bounded query itself — warm `query`/`status`
  latency dropped from ~9ms to ~0.1ms on this repository in measurement. Calls inside
  the one-second window are answered by the last verified generation, and a later call
  still re-reads inputs; `AnalysisSession` embedders keep the previous
  verify-every-request behavior unless they opt into `freshnessCheckInterval`. The
  window length is tunable via `serve --session-freshness-interval <seconds>`
  (`0` restores every-request verification, values outside `[0, 86400]` are rejected),
  and `cartograph_status` accepts `refresh: true` to bypass the window after an edit.

## [0.18.0] - 2026-09-18

### Added

- `bridges` recognizes Expo Modules. In files that `import ExpoModulesCore`, a `Module`
  subclass's `definition()` builder or an `@ExpoModule`/`@JS` macro pair produces
  `module-export`/`component-export` facts marked `mechanism: "expo"` plus `method-handle`
  facts for the module's JS-callable functions. The
  module name follows Expo's own rules — an explicit `Name(...)`/`@ExpoModule(...)` argument,
  otherwise the class name (`String(describing:)` default). A `View` definition emits
  `component-export` on the module name, matching `requireNativeViewManager(moduleName)`.
  A `Module` subclass whose `definition()` is not visible in the file keeps a `dynamic`
  name rather than guessing. Facts keep `target: "react-native"`; the field is omitted for
  core React Native and `method-handle` facts, which old consumers read unchanged.

### Changed

- `impact` expands type/extension selections through the graph's adjacency lists
  instead of scanning the whole edge array twice. Resolving a narrow selection on a
  large graph dropped from tens of milliseconds to sub-millisecond in measurement;
  the expanded set is unchanged — member children under reached non-container
  nodes (e.g. local declarations inside a changed method) are still followed.

## [0.17.0] - 2026-09-17

### Added

- `bridges` resolves three more source shapes. `+` string concatenation yields a literal when
  both sides resolve (a resolved head alone stays as the name's prefix), a property only ever
  assigned its initializer's parameter (`self.x = arg`) resolves through `Type(label:)` call
  sites when every site agrees on one channel, and a `FlutterMethodCall` handler that passes
  its `call` argument unchanged into one local method (`Task { await handleAsync(call, …) }`)
  attributes the forwarded method's arms to the registered channel. Conflicting call sites,
  rewritten arguments, overloaded names and cross-file values stay unproven.
- `impact --before` comparisons now carry a `scopeDiff` section that diffs the subgraph induced
  on the union of both change scopes. Impact traversal only walks consumers of the changed set,
  so an edge removed between two changed files was invisible — both endpoints sat in `changeScope`
  and neither appeared in `affected`. `scopeDiff.removedEdges`/`addedEdges` list edge triples that
  exist in only one graph, and `removedSymbols`/`addedSymbols` list declarations that exist in only
  one snapshot's scope. Edges whose kind the other graph's `edge_kinds` filter could not have
  contained are not reported, and a filter mismatch is noted in `limitations`.

### Changed

- Warm session queries re-check the input fingerprint without re-reading the filesystem.
  Encoded fingerprint contributions are replayed while file stamps hold, directory walks are
  reused while every observed directory stamp holds, and directory entries are built with native
  path strings instead of `appendingPathComponent` (whose NSString-backed results hashed ~40×
  slower inside sets and maps). A measured warm `cartograph_query` dropped from ~69 ms to ~12 ms.

### Fixed

- A warm session could keep serving a stale file list in two cases: a symbolic link dropped for
  visiting an already-seen target could be retargeted without invalidating the walk, and a
  directory whose enumeration failed was cached as a complete result, so a transient failure
  became permanent for the session. Both are now tracked — discarded links contribute their
  file stamps and a failed directory is never stored as a finished walk.

## [0.16.0] - 2026-09-16

### Changed

- The no-index-store error now reads the project root and tailors its build guidance to what
  it finds: a `Package.swift` gets the `swift build` line (plus a note when `.build` exists but
  holds no store), an `.xcodeproj`/`.xcworkspace` gets an `xcodebuild` command with the document
  and `-scheme` flags filled in, both get both, and a root with neither is told to check
  `--project` instead of being shown commands that cannot run there. The `indexStoreEmpty`
  remedies that end in build commands follow the same shape.

### Added

- `dead` now reports parameters that a reachable function's body never reads, under the
  `unused-parameter` rule at warning severity. The index does not record references to local
  symbols, so usage is proven by a SwiftSyntax body scan (scope-aware for nested functions,
  closures, and capture lists) joined to indexed parameter declarations by source position.
  Parameters of protocol requirements, dead functions, and unscanned files are never reported,
  and the warnings do not count toward `--strict` — the fix is a `_` name, not a deletion.
- `dead` now reports properties that are assigned but never read, under the `assign-only` rule
  at warning severity. The index records a read/write role on every property reference, so the
  facts come straight from `SymbolOccurrence.roles`: undirected memberwise-initializer argument
  labels count as writes, while implicit, dynamic, `addressOf`, or direction-less call accesses
  mark the property's evidence ambiguous and suppress the finding entirely. Protocol
  requirements and witnesses (whose reads record on the requirement symbol), overrides,
  runtime-managed and Objective-C/Interface Builder-exposed declarations, and stored properties
  of types with synthesized `Equatable`/`Hashable`/`Codable` conformances are excluded. The
  warnings do not count toward `--strict`.
- `dead` now reports `import` declarations a file's references never use, under the
  `unused-import` rule at warning severity. A Swift USR encodes its owning module
  (`s:<length><module>`), so each file's referenced-module set is recovered from the index;
  `import M` marker occurrences (`c:@M@M`) never count as usage. Reporting is suppressed
  whenever evidence is incomplete: files with unattributable references (clang/Objective-C
  USRs carry no module), files that reference modules they never imported (a re-export may
  supply them), conditional (`#if`) imports, re-exporting imports (`@_exported`, `public
  import`), and `cartograph:ignore`-marked imports are all excluded. The warnings do not
  count toward `--strict`.

## [0.15.1] - 2026-09-16

### Fixed

- `setMessageHandler` on receivers the scanner cannot bind — parameters, fields, opaque
  expressions — still yields a `message-handle` fact with a dynamic channel name and its handler
  scope, instead of dropping the handler and contaminating shared registration evidence.
- Single-channel inference for `FlutterMethodCall` handlers counts only method channels again,
  so a Basic-message or event channel declared in the same file no longer defeats the guess or
  lends its name to a method handler.
- Handler scopes start at the closure `in` keyword, so capture-list initializers such as
  `{ [s = make()] _, _ in … }` classify as registration evidence instead of per-message work.
- Ambiguous evidence is reported rather than guessed: equidistant same-label symbols no longer
  pick a USR by sort order, external requirements with in-project implementations mark the
  handler scope incomplete, and top-level registrations attach the file's virtual top-level
  symbol so every fact carries an enclosing symbol.
- Inferred enclosing-symbol and conformance references keep the index-reported `targetKind`
  even when the target is outside the graph, and snapshot reference ordering is fully
  deterministic down to `targetKind`.

## [0.15.0] - 2026-09-16

### Added

- `cartograph bridges --messages --target flutter` exports Flutter `BasicMessageChannel` and Pigeon
  handler facts in the bridge-facts v2 exchange format. Each `message-handle` fact keeps the
  enclosing setup symbol and adds the handler closure range plus the call/reference symbols the
  compiler index actually observed at those locations, split into `registration` and `handler`
  scopes. Verified override dispatch candidates are preserved transitively so a change to a
  sub-override still reaches the bridge boundary. The scope was checked against the public
  `url_launcher_macos@3.2.2` generated Swift source; it is not a compatibility promise for every
  Pigeon form.
- `IndexedReference` records the index-reported `targetKind`, letting consumers distinguish
  graph-excluded targets such as parameters instead of treating every reference target alike.
- Handler dependency evidence is bounded by a document-wide budget and classified once per
  declaration, so large shared registration functions no longer rescan or recopy scopes per fact.

### Fixed

- Handler scopes with missing, stale, ambiguous or budget-bounded evidence stay `complete: false`
  and are counted under `incomplete-message-handler-scopes` instead of looking fully analyzed.
  Scopes duplicated through path aliases are merged rather than conflicted.
- Method-channel handler closures no longer leak helper references into a sibling
  Basic-message-channel registration scope when both kinds share one setup function.
- References rebuilt while normalizing synthesized symbols, restoring local functions and rebasing
  snapshots keep their `targetKind` instead of resetting it.

## [0.14.0] - 2026-09-15

### Added

- Query neighbors now include bounded reference-site evidence with actual edge endpoints, minimum-depth
  intermediates, and explicit compiler/syntax/inferred/unknown provenance.
- Query responses identify unrefined local functions by name, location, owner, reason, and suggested
  action, including ambiguous and not-found results. Evidence and diagnostics expose omitted counts.
- Analysis snapshots preserve reference provenance and detailed local-function diagnostics across rebasing;
  older snapshots retain unknown provenance instead of being upgraded to compiler evidence.
- MCP query batches share optional-evidence budgets across the response, preserving all requested results
  and accurate omission counts without repeating large evidence lists for every symbol.
- The macOS release archive includes the query evidence contract linked from its README.

### Fixed

- Recover named local-function consumers from fresh, unambiguous source/index evidence, preserving
  actual transitive caller depth and existing nonlocal reachability and graph rollups. Report the
  observed unresolved local-function count when compiler projection must remain conservative.
- Preserve a used conformance typealias when the compiler supplies an implicit base relationship at
  the same source coordinate; avoid nearest-type guesses that could create false dependencies.
- Stop treating receiver types as callers in dependency and change-impact queries.
- Distinguish concrete witness use from protocol requirement use while preserving requirement
  refinement, default implementations, class overrides, and contracts outside the selected graph.
- Refine broad index dispatch roles only with exact, unambiguous source evidence. Explicit runtime
  dispatch and unknown macro/source contexts remain conservative.
- Preserve implicit public access on protocol requirements, explicit-access extension members,
  and enum cases so library APIs are not misreported under `--retain-public`.
- Report unused helpers in external-type extensions even when the extension itself is not a
  reportable type; keep grouping members under genuinely unused local types.
- Wait for Xcode path discovery through process termination notification instead of run-loop polling,
  preserving unsuccessful-exit handling while reducing repeated session preparation overhead.

## [0.13.0] - 2026-09-14

### Added

- Timed observation windows for macOS and iOS Simulator debug apps. `--duration` seals v2 evidence
  without requiring an application exit call, keeps scenario success unverified, and rejects missing
  acknowledgements, inconsistent counts/identity, lost events and changed inputs.
- Compiler-confirmed notification `sink`/`onReceive` dependencies, exact SDK notification identities,
  `NSWorkspace`'s shared center, and same-scope immutable local center/object matching. Fresh local
  registrations must precede posting. Immutable token aliases, same-branch removal, exited plain-`do`
  defers and direct `AnyCancellable.cancel()` suppress later compatible posts; mutable/reassigned tokens
  and uncertain branch merges remain potential relationships. Direct compiler-confirmed
  `NotificationCenter.notifications` `for await` loops are supported without treating bare sequences as
  subscriptions or registration as callback execution.
- Manual Core Data model-to-class relationships with `.xccurrentversion` selection, migration review,
  exact `category` class-name checks, snapshot/history/`--since` impact and model-driven session/trace
  invalidation. Generated classes, `customClass` fallback and unsupported `manual` values stay unresolved;
  CI checks these rules against `momc`, generated Swift and a loaded model instance.
- Opt-in `runtime prepare-coredata` build evidence binds exact generated source/module/USRs to a verified
  source model, main-bundle compiled model, container, main executable symbols and immutable local fetch
  chain. Current-build runtime/impact/snapshot and fixed-path MCP can use it; default query/dead stays
  unchanged, dynamic-framework-only classes and mutated request/entity/context state remain unresolved.
- Conservative direct-key KVC property dependencies and all-or-nothing 16-segment key paths, with final
  receivers, explicit Objective-C exposure, exact annotated intermediate types and accessor/override
  checks. Bounded inline or immutable-local `NSPredicate(format:)` paths require literal `%K`, typed-root,
  constructor and evaluation proof. Intermediate write targets are dependencies, not setter executions.
- Compiler-confirmed immutable `Swift.Dictionary` factory/router registries with literal string keys,
  named top-level functions and immutable aliases. This does not infer closure, mutable-map, custom-map or
  external dependency-injection registries.
- Automatic runtime discovery from compiler-anchored Swift calls and object-specific Interface
  Builder connections, including name construction, selector dispatch and notification joins.
  `impact` follows validated runtime links without a contract file; unresolved boundaries remain visible.
- Compiler-confirmed NotificationCenter publisher construction boundaries, while preserving existing
  closure-observer relationships and distinguishing publisher creation from subscription execution.
- Opt-in macOS debug runtime collection with source/index and executable identity checks. Lookup,
  invocation and registration evidence are distinct; injection, timeout and dropped-event failures
  remain partial results. Collected evidence can be inspected and used in change impact.
- iOS Simulator collection for installed debug scenario apps, with explicit device/bundle selection,
  installed-binary verification and independent application exit evidence. A successful simctl command
  does not conceal crashes, missing shutdown evidence or timeouts. UIKit nil-name lookup failures are
  preserved as valid failed lookup events.
- `cartograph_runtime_discover` MCP tool and snapshot v2 runtime evidence preservation, with explicit
  limitations when loading v1 snapshots.
- Added `impact`, historical `snapshot`/`--before` comparison, combined `check`, and an MCP stdio
  server so people and coding agents can inspect change effects before editing and reuse one analysis
  session. Runtime-only declarations remain explicit review inputs rather than silently becoming
  compiler graph edges or deletion decisions.
- Added runtime dependency contracts and executable-bound observations. Plans record source/index
  freshness, loaded graph/input fingerprints and the raw SHA-256 of the executable; stale or failed
  observations remain distinguishable from unobserved coverage.

### Fixed

- macOS runtime collection now builds a universal arm64/x86_64 collector with a macOS 14 minimum.
  Cross-architecture debug applications no longer fail injection because the host compiler selected
  only its native architecture. An actual x86_64 execution probe verifies preserved results and events.

### Changed

- Split automatic source bindings, runtime syntax-name recognition and notification lifecycle tracking
  into focused scanners without changing query/retention semantics.
- `Scripts/coverage.sh --skip-test` now rejects profiles older than source, tests, fixtures, skills, scripts,
  binaries or a refreshed unit profile instead of silently reusing stale integration coverage.
- `--since` remains a finding-location lens for diagnostic commands. `impact --since` uses modeled
  source changes as seeds; it is not described as incremental analysis.

## [0.12.0] - 2026-09-13

### Added

- `query` `notFound` answers now carry `candidates` — the closest names in the graph with their
  `qualifiedName`, USR and location — so a typo can be retried without another search. The single-query
  stderr message echoes the requested name and those suggestions; `dead`/`cycles`/`rules --explain`
  name the subject and offer the same suggestions instead of a bare "no match".

### Changed

- `cycles`, `rules` and `metrics` now carry the `limitations` list like `dead` does. They are CI
  gates; a gate that passes while the analysis was blind is the one thing a gate must never do. The
  metrics JSON document gained an optional `limitations` key (absent when there is nothing to report)
  and the metrics table prints `Limitation:` lines.
- Commands now reject flags they cannot honor with exit code 64 instead of silently ignoring them:
  `query` refuses `--report-format` and `--strict`, `graph` and `bridges` refuse `--report-format`
  and `--strict`, `dataflow` refuses `--strict`, `baseline` refuses `--report-format` and `--strict`
  (it writes a baseline file, it does not emit a report), and `dead --explain` refuses
  `--report-test-only`. (A previous release already made `dataflow` refuse `--report-format`.)
- `cartograph baseline` no longer writes to the path given by the `baseline_path` configuration key.
  The write destination is now `--write` or the project-root default; `baseline_path` names where
  suppression findings are read from. If `baseline_path` is set while `--write` is missing, the
  command exits 64 with guidance. A configuration key from the analyzed repository must not be able
  to point a write at an arbitrary path.

### Fixed

- The Xcode and Checkstyle reporters did not filter terminal control and format characters (the
  GitHub Actions reporter has since 0.11). A file name containing a newline could forge diagnostic
  lines in build logs, and a vertical tab in a path could invalidate the whole Checkstyle XML.
  The filter now lives in one place (`PrintableText` in `CartographCore`) and all machine reporters
  share it; the GitHub Actions reporter keeps encoding newlines as `%0A` exactly as before.
- `--since` git invocations now run with `-c core.fsmonitor=false` and `--no-optional-locks`, so a
  repository distributed with a crafted `.git` directory cannot execute a command of its choosing
  during an otherwise read-only lookup.

### Performance

- Relative-path rendering computes the base-path spelling variants once per run instead of per
  diagnostic; `retained_files` decisions are memoized per path and skipped entirely when no patterns
  are configured; layer-rule evaluation builds its assignment map once instead of twice;
  `baseline` reuses graphs of the same level instead of rebuilding them; batch queries hash the
  baseline fingerprints once instead of per answer; graph truncation for HTML/Mermaid precomputes
  node degrees instead of re-scanning edges inside the sort comparator; `dataflow` resolves
  field/closure relationships through indexes instead of linear scans.

## [0.11.0] - 2026-09-10

### Changed

- Objective-C bridge facts now keep their syntactic qualified name (e.g. `Plugin.handleMethodCall:result:`)
  as a name-only symbol when the index cannot uniquely identify the Clang declaration, mirroring how Swift facts
  carry one. `missing-handler-usrs` still counts Swift handlers only — Objective-C handlers
  with a name-only symbol remain under `objective-c-handlers` and outside `--external-retentions`, so
  preservation semantics are unchanged. Implements #75. Requires an isthmus build that accepts
  `sourceLanguage: "objective-c"` symbols without a USR (isthmus PR #53).

### Added

- `external-retentions` evidence can carry the full caller list (`callers`) plus `callersOmitted` for what
  the producer's cap left out. `dead --explain` lists every call site, truncating long lists with `+N more`;
  single-caller evidence renders exactly as before and older files decode unchanged. Negative
  `callersOmitted` is rejected like `omittedObjectiveCHandlers`. Implements #74.

## [0.10.1] - 2026-09-09

### Fixed

- Export bridge-facts `project` as POSIX `realpath` so `/tmp`, `/private/tmp`, and symlink aliases
  join with other producers without rewriting evidence. Unresolvable roots fail instead of emitting
  an ambiguous project identity; fact locations remain relative. Fixes #72.
- Embedded consumers providing a custom `FileSystem` must implement `realPath(at:)` to export
  bridge facts. Unsupported implementations receive an explicit implementation hint.
- Regenerate bridge-facts documents carrying old path spellings before joining them with newly
  exported documents; consumers continue to require exact `project` equality.

## [0.10.0] - 2026-09-09

### Added

- Added `dataflow <symbol>`, a JSON-only, budgeted interprocedural value analysis. It preserves the
  existing symbol graph semantics while exposing context summaries, argument/return, callback,
  `inout`, and field-alias effects; unsupported, stale, ambiguous, and truncated paths remain explicit.

- Bridge names can use compiler-bound interprocedural string results when every analyzed call context
  agrees. Different wrapper arguments remain dynamic in bridge-facts v1, and unverified literal
  conversions or source freshness never become confirmed names.

## [0.9.0] - 2026-09-08

### Added

- Optional structured `limitationScopes` in bridge-facts v1. Opaque Swift handlers supplied by
  external objects or factories are channel-scoped only when all affected channels are known.
- Bounded Objective-C Flutter bridge extraction: direct channel factories/initializers, inline
  blocks, same-file registrar delegates, immutable NSString constants and positive method-name
  comparisons. Facts carry `sourceLanguage: objective-c` without fabricated Swift identifiers.
  Actual Clang USRs are attached on unique declaration matches when available; ordinary analysis
  remains Swift-only. General Objective-C gaps remain unscoped; conditional/macro-dependent files stay deferred.
- External retention files can report `omittedObjectiveCHandlers` so graph-external matches remain
  visible in cartograph limitations. The consumer must support these extensions before the new
  producer is deployed; missing symbols on unmarked Swift handlers still fail closed.

### Fixed

- Bridge limitations count unresolved registration/handler facts without claiming that a literal
  method name is dynamic when only its channel is unresolved. Cross-function runtime probes now
  distinguish symbol reachability from unsupported argument/return value propagation.

- Resolve immutable Swift bridge-name aliases and parentheses in their declaration scope, with a
  bounded depth. Parameters, captures, patterns, computed properties and mutable strings no longer
  borrow a misleading outer constant. Accessors use their own scopes, and channel assignments
  merge at the existing lexical/member binding. Operators and cross-file values remain dynamic.

- The preserved flutter_local_notifications notes classify 19 of the reported 20 issues. The
  remaining one is now explicitly unclassified instead of presenting an inconsistent complete split.

## [0.8.2] - 2026-09-08

### Fixed

- Separated `**` segments (`**/a/**/a/.../missing`) no longer revisit the same matching states.
  A two-row dynamic program also removes recursive array copying. A 25-segment failing match
  with ten `**/a` groups measured 2.09 s before and 0.000041 s after in an optimized local harness.
- Batch name lookup now builds a name index once instead of sorting every graph node for each
  request. On a 20,000-node synthetic graph, 1,000 name lookups measured 8.48 s before;
  the new index builds in 14 ms and answers the batch in 0.42 ms (optimized local harness,
  excluding index-store I/O and JSON rendering). Name/USR precedence, ambiguity, and
  qualified-member matching are unchanged. Query edge names retain their prior lexical order,
  independently of the graph model's edge-kind ordering.
- Source permission and I/O failures keep affected declarations with an explicit `sourceUnavailable`
  reason and appear in `query`/`dead` limitations. Missing files are reported separately instead of
  being confused with unreadable files.
- Index freshness uses each source file's latest index unit, so building a different target cannot
  hide an edited file. Files without a known unit are counted separately. Older snapshot documents
  without per-file timestamps remain readable.
- Release tag input is passed through an environment variable and validated before writing workflow
  state. The Homebrew token is available only in the tap update step.

- Consecutive `**` segments in a glob pattern no longer multiply matching time. Each `**`
  branched the search, so `**/**/**` on a deep tree grew ~30x per pair of stars (8 stars on a
  25-segment path measured 17 s); they collapse to one `**`, which matches identically, and the
  same case now takes under a millisecond. The written pattern is untouched, only the segments
  used for matching.

### Changed

- Graph name lookup and neighborhood traversal live in `CartographAnalysis`; project limitation
  collection is separate from `CartographService`. The existing Kit `NodeLookup` name remains an alias.

## [0.8.1] - 2026-09-07

### Fixed

- `query --since <revision>` is now rejected as a usage error (exit 64) instead of being quietly
  ignored. `query` answers one declaration rather than a list of findings, so the revision lens has
  nothing to attach to; accepting it turned a comparison that cannot differ into evidence. The
  rejection happens during argument validation, before the index is opened, like the existing
  `baseline` + `--since` guard.
- The same silent `--since` is now rejected everywhere else it had nowhere to attach:
  `graph` (which renders the whole project — a scoped cut would mislead before it could narrow),
  `bridges` (a partial export would read as missing handlers in the downstream join), and
  `dead`/`cycles`/`rules --explain` (one-subject answers like `query`). Bare `dead`/`cycles`/`rules
  --since` over the finding list still works; only the `--explain` combination is refused.
- `--level` combinations that change nothing are rejected the same way. `dead --level module`
  printed byte-identical output to bare `dead` (both always run at symbol level), and `query`,
  `bridges` and `baseline` likewise never read the flag. Only `graph`, `cycles`, `metrics` and
  `rules` honor it. A `level:` key in the configuration file is untouched — this refuses only the
  explicit command-line flag, so existing configurations keep working.

## [0.8.0] - 2026-09-07

### Added

- `query --batch <requests.json>` answers many declarations from one index read. The requests file
  is a JSON array of 1 to 1000 names or USRs, at most 1 MiB, and the results come back in request
  order with duplicates kept so the caller can pair the two arrays by index. Sweeping a `dead`
  report one name at a time cost a process and an index read per name; on a 7,466-symbol app,
  asking about all 43 findings took 19.6 s that way and 0.47 s in one batch, and all 43 answers
  were identical to the one-at-a-time answers. An `ambiguous` name is a normal result. If any name
  is not found the exit code is 64, but every other result is still returned. A malformed requests
  file is rejected before the index is opened and exits 64 rather than 2, because it is an argument
  problem and not a failure to analyze; the names that were not found are listed on stderr so a
  failed sweep does not send you back to diff the JSON. A batch answers every request from one
  snapshot, so a sweep cannot straddle a rebuild the way one process per name can. The output is
  the `symbol-query-batch` v1 format that dartograph already writes, so an agent learns one
  response shape rather than one per language.
- An ambiguous name now returns candidates you can choose between. Each candidate carries its
  `kind`, `module`, declaration site and `container` alongside the USR, and `dead --explain` prints
  the same. `qualifiedName` is `Module.name` and leaves out the owning type, so asking a real app
  about `body` returned 127 candidates of which 122 printed as the identical string
  `HealthMap.body`; the same query now yields 127 distinct rows. The `container` is what makes the
  answer self-sufficient: typing `qualifiedName` back re-ambiguates at 122, so every candidate now
  also carries the `Container.member` spelling that resolves to exactly it. Candidates come in file
  and line order rather than USR order, because the column a reader scans is the location.
  `dead --explain` shows the first 20 and says how many it left out and where the full list is;
  printing all 127 filled 255 lines of terminal, which is not a list you can choose from either.
- `query` and `dead --explain` accept `Container.member`, so you can narrow an ambiguous name with
  a name you just read in the answer instead of copying a USR. Nesting works to any depth
  (`Outer.Inner.leaf`), the outermost part may be the module (`App.Outer.leaf`), and an
  intermediate container may be left out (`Outer.leaf`) because knowing only the outer type is the
  normal case; over-matching comes back as `ambiguous` rather than a guess. The container may be
  the type an extension extends, so a member declared in an extension answers to its type's name.
  This runs only when the plain lookup found nothing, so a declaration literally named
  `Detail.body` still wins.

### Fixed

- The CLI contract script no longer needs an index store to check `query --batch`. It ran the batch
  without `--project`, so it analyzed the working directory; in the release workflow, which re-runs
  the script against the unpacked binary in a checkout that was never built, that exits 2 and the
  check measured the presence of an index rather than the behaviour of the batch. It now uses the
  empty-index fixture with the escape hatch. This broke the first 0.8.0 release build, which is
  where a contract script is supposed to catch things.
- Three retention reasons made `dead --explain` ungrammatical. The sentence is "X is retained
  because it is <reason>", and three reasons began with a verb, producing "it is satisfies a
  protocol declared outside the analyzed code". They are now "required by a protocol declared
  outside the analyzed code", "an override of a declaration outside the analyzed code" and
  "matched by a retain rule in the configuration". A test now reads every reason through the
  sentence it will appear in.

### Changed

- References are no longer sorted on the way out of the index store. Every reference in the project
  was put through an `O(n log n)` sort whose comparator built a three-`String` tuple per comparison,
  and there are roughly ten references per symbol. The order was never read: `CodeGraph.init` folds
  edges by signature and sorts them again, the retention scan builds a `Set`, and the extension-target
  map is keyed by a USR that a Swift extension can only have once. On a 7,466-symbol app each command
  loses about 0.13 s of wall clock — `dead` 0.64 s to 0.48 s, `graph --level symbol` 0.66 s to 0.53 s,
  `cycles` 0.49 s to 0.36 s. Output is byte-identical across seven commands on four projects; the only
  difference found anywhere was the `generatedAt` field of `bridges`, which differs between two runs of
  the same binary. That the order does not reach the output was true by accident and is now a test.

  One place did depend on the order and is now closed. The extension-target map let the last
  `.extends` reference for a USR win, which was harmless while the input was sorted. A Swift
  extension USR can only name one extended type, and instrumenting the map found no duplicate on
  four apps, the corpus, and all four graph levels; but "last wins" with an unsorted input means
  the index decides, so the map now takes the smaller USR and cannot vary with order.

- The path filter is evaluated once per file rather than once per symbol. It is a property of the
  file, and a file carries dozens of symbols, so the same path was matched against every glob
  thousands of times; a sampled profile put that one call at about a third of every command. On a
  7,466-symbol app `graph --level symbol` drops from 0.71-0.75 s to 0.64-0.65 s and `dead` from
  0.64-0.68 s to 0.58-0.63 s, with byte-identical output. The wall-clock share is smaller than the
  profile share because reading the index store dominates.

### Documented

- Both READMEs now say that a property which is only ever assigned counts as used. The graph has
  one `reference` edge kind and does not carry the index's read/write distinction, so an assignment
  looks exactly like a read. Reproduced in a four-line package: `dead` reports nothing and `query`
  answers `reachable`. Telling the two apart needs read and write edge kinds, which is tracked, not
  started.

### Removed

- The known limitation "a retained member inside an unreachable type still answers retained" is
  gone from both READMEs and from the agent skill, where it was rule 6. The change below fixed it;
  the documents still described the old behaviour. Verified on a real app: `query` on the `body` of
  an unreachable `View` now reports `state: unreachable`, and `dead --explain` says "not reachable
  from any retained root" instead of naming the framework.

### Fixed

- A member is no longer reported as `retained` inside a type the same run calls `unreachable`.
  A `body` that satisfies `View`, or an `encode(to:)` that satisfies `Codable`, is kept because the
  framework calls it — and the framework calls it only if something constructs the type. Asking
  about the type said "never used" while asking about its member said "the framework calls this, do
  not delete it", in one answer. Witness retentions now wait for their owning type to become
  reachable, reusing the mechanism the reverse-override traversal already had, and a retention that
  never activates is dropped so the reason set stays a subset of what is reachable. A witness with
  no owning type — an extension of a type outside the analyzed code — stays unconditional, because
  there is nothing for it to wait for.

  On four real projects the reported findings and the test-only list are unchanged; only the
  reachable count falls, which is the point.

## [0.7.0] - 2026-09-06

### Changed

- Types are reported again. Two retention rules were keeping every type alive: a member that
  overrides or satisfies a declaration outside the analyzed code kept its owning type, and so did a
  compiler-synthesized member such as a memberwise initializer. Between them, a `View` nobody draws
  and a `struct NeverUsed: Equatable {}` were immortal, and the tool had never reported a single
  unused type on a real app. Both rules now keep the member and stop there. The same guard covers a
  conformance written as `extension X: View`, so the two spellings of one piece of code cannot give
  opposite answers.

  Measured on four projects, with every new finding checked by hand — each has exactly one
  occurrence, its own declaration:

  | project | findings | new | no longer reported |
  |---|---|---|---|
  | cartograph | 0 → 0 | 0 | 0 |
  | HealthMap (7,466 nodes) | 43 → 43 | 7 types | 7 members of those types |
  | AnbuRadar | 6 → 6 | 0 | 0 |
  | Gakjaba | 1 → 2 | 1 type | 0 |

  The HealthMap row is the point: the count did not move, but seven shell members left and the seven
  types that hold them arrived. Deleting the members, as the old output invited, left an empty type
  that could never be reported again.

  A member can still answer `retained` while the type that holds it is `unreachable` — a `body` is
  kept because the framework calls it, which is true only if something constructs the type. `dead`
  reports the type in that case, so a sweep is right; a single `query` on the member is not. Both
  READMEs and the agent skill now say so.

### Fixed

- A type used only as an enum case's associated value, as the right-hand side of a `typealias`, or
  as the witness of an `associatedtype` now has an edge to it in the graph. The index records those
  references, but with no relation to the declaration that holds them, and the adapter only built an
  edge when a relation was present — so those types had no incoming edge at all and were kept alive
  only by the retention rule for compiler-synthesized members. That is an accident, not an answer,
  and it is the reason narrowing the retention rules would have reported types whose deletion does
  not compile. The reference is attributed to the closest preceding declaration in the same file,
  which is all the index gives: it has locations, not ranges.

  The attribution is deliberately narrow. It applies only where the indexer is known to omit the
  relation — an enum case, a `typealias`, an `associatedtype` — and never to an implicit occurrence.
  A wider rule attaches macro-expanded code to whatever declaration precedes the attribute line,
  because `@Observable` records its expansion at the attribute rather than at the type: on one real
  project that invented two circular dependencies between types that do not reference each other.
  Measured on four projects, this version adds only the intended edges (`+4`, `+18`, `+6`, `0`) and
  changes no finding and no cycle.

## [0.6.0] - 2026-09-06

### Added

- A package that exports library products while `retain_public` is off now says so in
  `limitations`. Its callers live outside the repository, so the entire public surface comes back
  unreachable, and a consumer that turns that list into deletions breaks every dependent. Reproduced
  on a package with one library product: two public types reported with the default, none with
  `--retain-public`. The check reads the manifest and stays silent when any executable product is
  declared, because then the entry point is inside the repository and reachability means what it
  says.

- The limitations list reaches every report format a CI job reads, not only JSON. A gate that passes
  while the analysis was blind to twelve Objective-C files is the one thing a gate must never do,
  and until now the only way to see that was to ask for JSON. `text` counts them in the summary line
  and prints a `limitations:` block after it, `xcode` emits a location-less `note:`,
  `github-actions` emits a `::notice` with no file so it lands on the run summary, and `sarif` puts
  them in `runs[].invocations[].toolExecutionNotifications` rather than in `results`, so code
  scanning does not count them as alerts. Exit codes and finding counts are unchanged. `checkstyle`
  is left alone on purpose: its schema has no slot that is not a file's `<error>`, and adding one
  would raise the finding count its consumers display.

### Changed

- Two limitations that fired on every run are gone from the list. `single-configuration` counted
  nothing: it was a statement about index stores in general rather than about this project, which
  is the definition of copying the README into the answer. `configured-path-filter` fired even on a
  project with no `.cartograph.yml`, because `exclude` defaults to `defaultExcludes`; it now fires
  only when include is set or exclude narrows the analysis past those defaults. Measured on four
  real projects, both fired on all four. A warning that fires every time is not read, and this list
  is where the tool says what it cannot see. The `#if` sentence now lives in the Known limitations
  of both READMEs and in the agent skill, where it belongs. `dead --report-format json` omits the
  `limitations` key entirely when there is nothing to report, rather than emitting an empty array.

- `IndexStoreLocator.derivedDataCandidates` takes `projectNames: [String]` instead of a single
  `projectName`. Ownership has to be decided over the union of every name at once: with one call per
  name, a name whose owner is proven does not stop another name's group from falling back to
  unverified directories. `CartographError.indexStoreNotFound` also carries a `derivedData:`
  associated value, defaulted to nil so existing construction still compiles; code that pattern-matches
  that case has to be updated.

### Fixed

- The SwiftPM dependency line both READMEs advertise does not resolve. `from: "0.5.5"` fails with
  `package 'cartograph' is required using a stable-version but 'cartograph' depends on an
  unstable-version package 'indexstore-db'`, because indexstore-db publishes no semantic-version
  tags and is pinned to a release branch. `revision: "0.5.5"` resolves and builds, so that is what
  the instructions say now, with the reason next to it. Reproduced both forms in a throwaway package.

- Auto-detection finds the index store of an Xcode project that does not live in a directory of its
  own name. The candidate names came only from the last component of `--project`, so
  `ios/HealthMap.xcodeproj` was looked up as `ios-<hash>` and never found, and the "Searched:" list
  held no DerivedData path at all, so there was no way to tell it had even been considered. Every
  Flutter and React Native app has that shape. Names now come from each `.xcodeproj` and
  `.xcworkspace` directly inside the project root, plus the folder's own name, which a Swift package
  opened in Xcode still needs. Only the root is scanned: recursing would make `Pods/Pods.xcodeproj`
  a name and open another project's store. Verified on three real apps on the author's machine, all
  of the `ios/<Name>.xcodeproj` shape, which now analyse with no flags at all.
- A DerivedData directory whose `info.plist` names a different project is never used, and when two
  or more match by name while none of them names this project, the run fails and lists them instead
  of silently taking the most recent. Picking one there analyses another project's index with
  nothing in the output to say so.
- Ownership is decided by containment in either direction. A `WorkspacePath` pointing at the parent
  of `--project` means the analysis was scoped to a source directory inside the workspace, which is
  a common way to run it, and the previous one-directional test called that a foreign checkout.
- The flat layout that `xcodebuild -derivedDataPath <dir>` writes is a candidate too, so the
  `--derived-data` flag works for the CI recipe the README documents.
- The failure message says what it looked for in DerivedData: the root, the names tried, and which
  of the four situations it hit — no such root, no name matched, names matched but nothing was built
  there, or directories matched but none of them names this project.
- `index-staleness` is reported for a store found under DerivedData. The freshness check resolved the
  store a second time without the DerivedData path, so it silently found nothing there and said
  nothing. That silence covered exactly the projects this change now opens, and Xcode-built projects
  are where an index goes stale most often.
- An analysis whose index store knows none of the project's declarations now fails with exit code 2
  instead of reporting "no findings" and exiting 0. A green `--strict` gate over zero analysed
  declarations reads as "this code is clean", which is the one thing a gate must never say by
  accident. The error names the project, the store and how it was chosen, the `libIndexStore` it
  used, how many Swift files are under the project and how many survived include/exclude, and the
  unit count — the three counts are what separate a wrong `--project` from a filter that removed
  everything from a store built for another checkout. `--allow-empty-index` opts out for a run that
  is meant to analyse nothing, and then `limitations` carries `empty-index` so the answer still says
  it is a statement about nothing. `bridges` does not go through this guard: its scan is syntactic
  and `Scripts/scan-public-plugins.sh` runs it against an index that contributes nothing by design.
- Exclude globs no longer match the project root's *ancestor* directories. Matching them against the
  absolute path meant that a project living under a directory named `DerivedData`, `Pods`,
  `Generated`, `.build` or `Carthage` had every one of its files removed by the default excludes, so
  the graph was empty and `--strict` passed. The same happened to any user pattern whose name
  appeared above the project root. Excludes are now matched against the project-relative path;
  patterns written as absolute paths still apply to absolute paths, and includes are unchanged
  because narrowing those is the failure this filter exists to prevent. Reproduced with one package
  built in two directories that differed only in their parent's name: 7 nodes and 3 findings under
  one, 0 nodes and a clean exit under the other.
- `retained_files` globs no longer match the project root's ancestor directories either. The rule
  lived in a second place and only the exclude side had been fixed, which left the same false green
  by the opposite route: one pattern whose name appears above the project root retained every
  declaration, so `dead` reported nothing. Reproduced with `retained_files: ["**/repro/**"]` on a
  project under a directory of that name, turning 3 findings into 0 with exit 0. Both directions now
  go through one method on `PathFilter`, because a rule kept in two places gets fixed in one.
- A run that used `--allow-empty-index` says so in the text summary, not only in the JSON
  `limitations`: `dead: no findings (analysed nothing — --allow-empty-index) — …`. A CI log shows
  the summary line and nothing else, so an escape hatch that is invisible there disarms the guard
  completely.
- The error no longer advertises `--allow-empty-index` when it has already named the cause. On the
  wrong-path and everything-filtered branches the last and most prominent line used to be the flag
  that silences the check, which is the opposite of the next action. It now appears only when the
  tool genuinely cannot tell a misconfiguration from a deliberately empty run.
- A project with Objective-C sources and no Swift is told that, instead of being told its
  `--project` is wrong. A Flutter or React Native `ios/` directory is usually that shape, and the
  path is right.
- A project root given as a symbolic link is walked to the end. The URL-based directory enumeration
  fails with `ENOTDIR` on a link to a directory while `directoryExists` follows it, so the traversal
  found a directory it could not read and silently produced an empty tree. Pointing at this
  repository through a link reported 0 nodes where the real path reported 1,644.

## [0.5.5] - 2026-09-05

### Fixed

- `bridges` reads through a parenthesized switch subject, `switch (call.method)`. sensors_plus writes
  it that way and five of its handlers were invisible; the first real Dart-to-Swift join on
  plus_plugins is what showed it.
- The `bridges` document now carries `objective-c-sources: N` when the project has `.m` or `.mm`
  files. A Flutter handler written in Objective-C is not in the Swift facts, and without the
  limitation isthmus reports the Dart invocation as unhandled, which it is not — package_info_plus
  and share_plus are that case.

## [0.5.4] - 2026-09-05

### Added

- `docs/scans/2026-09-flutter-plugins.md` measures what `bridges` sees on fourteen public Flutter
  and React Native repositories, with `Scripts/scan-public-plugins.sh` to reproduce it. The
  headline: first-party Flutter plugins have moved to Pigeon (703 `BasicMessageChannel`
  constructors in `flutter/packages`, one `FlutterMethodChannel`), community plugins still use string
  channels in the `FlutterPlugin.handle(_:result:)` shape, and about half of the popular plugins
  implement iOS in Objective-C where this tool sees nothing.
- The repository is a Claude Code plugin: `/plugin marketplace add ictechgy/cartograph` then
  `/plugin install cartograph@cartograph` installs the same skill `cartograph skill` writes. The
  plugin points at `Skills/`, so there is no third copy of the file beyond the two the drift test
  already compares.
- `docs/demo/agent-deletes-native-handler/` is a draft reproduction of the failure this tool
  exists to prevent, awaiting a Flutter toolchain to be run end to end.

### Fixed

- `bridges` attributes a `FlutterPlugin.handle(_:result:)` to the channel named by
  `registrar.addMethodCallDelegate(instance, channel:)` instead of guessing from "the only channel in
  the file". On the scanned repositories this turned 52 of 110 handlers from inferred into
  attributed. Handlers passed as method references (`setMethodCallHandler(handleCall)`) are
  attributed to their channel, and `setMethodCallHandler(nil)` is no longer reported as a
  registration. All three shapes came from audioplayers and plus_plugins, not from the corpus.

## [0.5.3] - 2026-09-05

### Changed

- `bridges` now emits project-relative locations and UTC millisecond timestamps, and
  `--target flutter|react-native` can split a mixed project into a v1 document that isthmus can
  consume without guessing.

## [0.5.2] - 2026-09-04

A follow-up review of 0.5.1 at maximum effort found that the scoping introduced there stopped at
function declarations. This release finishes it.

### Fixed

- Channel variables are looked up the same way constants are: a `let channel = …` in one type
  never stands in for a same-named variable in another, a closure sees the locals of the function
  that encloses it but its own locals do not leak outward, and a nested function's locals are keyed
  the same way in both passes. Each of these was a path to a literal the scanner had not actually
  seen. `dead --explain` says when a retention matched by qualified name rather than by USR.

## [0.5.1] - 2026-09-04

A review round over 0.5.0 with four independent reviewers (GLM, Codex, Antigravity, Grok). Every
change here closes a path where `bridges` could emit a literal it had not actually seen, or where
`--external-retentions` could keep or drop a declaration without saying so.

### Fixed

- `bridges` no longer resolves an implicit member (`FlutterMethodChannel(name: .channelName)`) to a
  same-named constant in the file. The receiver of that expression is `String`, not any type the
  file declares, so the literal it produced could be wrong and would have joined in isthmus as if
  certain. It is now `dynamic`. Constants are looked up by their declaring type — `A.name` and
  `B.name` no longer share one slot — and are resolved after the whole file has been read, so a
  `static let` declared below the `init` that uses it is followed as documented.
- A `case "…"` is attributed to a handler only when the switch subject really is a method name:
  `call.method`, or a local that was assigned from it (`let m = call.method`). A bare `.method`
  enum case no longer counts. Cases wrapped in `#if` are found. `FlutterMethodCall?` and
  `Flutter.FlutterMethodCall` parameters put a function in handler context like the plain type.
- `@objc(Name) @objcMembers` classes export only what Objective-C can see: `private`, `fileprivate`
  and `@nonobjc` members are skipped, nested types do not inherit the exposure, and extensions of
  the class do.
- The Objective-C macro scanner ignores macros in trailing `//` comments, string literals and
  `#if 0` regions, keeps a block whose `@end` is missing when the next `@implementation` starts,
  and treats an empty `RCT_EXPORT_METHOD()` as a dynamic name rather than an empty one.
- `bridges` attaches a USR by the exact selector only; when that fails it falls back to the base
  name only if exactly one declaration carries it. Index paths and walked paths are compared after
  resolving symlinks, so `/private/tmp` and `/tmp` no longer split a file's symbols from its facts.
  The symbol table is built once per run instead of once per file.
- `target` is written as `null` when there are no facts, as the exchange format requires, instead
  of being omitted.
- `--external-retentions`: a retention that carries a USR no longer shadows a name-only retention
  for the same qualified name. When a name-only retention matches several declarations they are
  all kept, as the retention rules require, and the count is reported as
  `external-retentions-ambiguous`. The file is read before the index store, so a broken file fails
  even where there is no index. `generatedAt` with fractional seconds (which is what isthmus
  writes) is parsed, so the staleness check fires. Evidence strings are stripped of control
  characters before they reach the terminal.
- New limitation counters: `unscanned-message-channels` (Pigeon's `BasicMessageChannel`),
  `objective-c-handlers` (RN handlers in `.m` files, which carry no USR and so cannot be retained
  through a retentions file), and `objc-named-classes` now includes the method handles it implies.
  `mixed-targets` says when `target` was chosen on a tie.
- A local `let name = "…"` is visible only inside the function that declares it. Hoisting it to
  the file would have turned every bare `name` in the file into that literal, including references
  to a global declared elsewhere. `let m = call.method` aliases are likewise scoped to their
  function or handler closure, and a function nested inside a method body is neither an enclosing
  declaration nor an exported React Native method. Members of a `private extension` are not
  exported; an explicit `@objc private func` is; `static` and `class` methods are not.
- The agent skill no longer implies that a retentions file being present settles an `unreachable`
  handler, and names `retainedByMember` alongside `retained` as the states that carry
  `reason: externalBridge`. Reinstall it with `cartograph skill --force`; the copy written by 0.4.0
  or 0.5.0 keeps the old wording until then.
- Because the retentions file is now read before the index store, a broken file fails every
  analysis command, not only `dead`, which is the same treatment a broken baseline gets.

## [0.5.0] - 2026-09-04

### Added

- `cartograph bridges` exports what Swift declares at a language boundary, in the `bridge-facts`
  exchange format that isthmus joins with the Dart or JavaScript side. A Flutter method-call
  handler or a React Native module is called from another language, which the compiler index never
  sees, so until now it was reported unreachable with no way to say otherwise. The only link
  between the two sides is a string — `FlutterMethodChannel(name:)`, `case "takePhoto":`,
  `@objc(CalendarManager)`, `RCT_EXPORT_METHOD(addEvent:)` — and this command reads those literals
  with SwiftSyntax (and a text scan for the Objective-C macros), then attaches the USR the index
  holds for the enclosing declaration so the answer can come back as a retention.

  It states facts, not verdicts. A non-literal name is kept with its source expression and marked
  `dynamic` rather than dropped; one level of constant is followed, but only through `Self`, `self`
  or a type declared in the same file, so a same-named member on some other receiver never turns
  into a literal it is not. A `case "…"` outside a handler closure counts only inside a function
  that takes a `FlutterMethodCall`, and is attributed to the file's single channel (counted as
  inferred) or left `null`. `limitations` counts what could not be resolved. The Objective-C
  macro files are the first `.m` sources this tool reads at all; block comments are blanked first
  so a module someone commented out does not come back as a handler.

- `--external-retentions <path>` (or `external_retentions_path`) reads the retentions isthmus hands
  back and keeps each named declaration as a retained root with reason `externalBridge`. `dead
  --explain` quotes the evidence — which platform, file and line invoked which method on which
  channel — instead of pointing at the file. `query` lists the file's provenance and how many of its
  retentions name nothing in the index, so a stale file shows up as a limitation before it shows up
  as a wrong deletion, and a file generated before the index store was written is flagged as
  stale. A retention that carries a USR matches only that USR; the name is used only when isthmus
  had no USR to give, so a same-named declaration in another module cannot be kept by mistake. A
  configured path that does not exist is a tool failure, not a silent no-op: someone who supplied
  the file expects it to be applied.

- `dead --report-format json` now carries the same `limitations` list as `query`. An agent that
  starts from the unused list and walks it towards deletions had no way to learn that the project
  has Objective-C sources, that the index predates its edits, or that an external retentions file
  was (or was not) in effect. As with `query`, the list is never empty on `dead` — the
  single-configuration note always applies — and the key is absent from `cycles` and `rules`,
  which have no retention rules to be limited by.

### Fixed

- `dead --report-test-only` no longer reports a type as "reached only from tests" when the only
  thing keeping it alive is its compiler-synthesized memberwise initializer. No test had touched
  it; the synthesized root was excluded from the production traversal but the type it belonged to
  was not excluded from the candidates. The false-positive corpus caught this while a public struct
  stub was being added for the bridge fixture.

- The agent skill named retention reasons that do not exist (`objcExposed`, `codingKeys`,
  `caseIterable`). It now lists the values the tool actually emits.

### Changed

- The false-positive corpus gains an Objective-C target. Every iOS project available for
  dogfooding was pure Swift, so the `objective-c-sources` limitation had never been observed on a
  real `.m` file; `verify-fixtures.sh` now checks it is counted, and pins the `bridges` output
  against a real index so the syntax-to-USR attachment is verified by the compiler rather than by a
  hand-built snapshot.

## [0.4.0] - 2026-09-04

### Added

- `cartograph skill` installs `.claude/skills/cartograph/SKILL.md`, teaching a coding agent to ask
  this tool about a symbol instead of grepping for it. The same file is committed under `Skills/`
  and a test fails if the two drift, so the version a human reviews is the version an agent
  receives.

  Most of the skill is about what an answer does not prove. An agent turns a verdict into an edit
  without pausing, so a file that only taught the commands would make wrong deletions faster: it
  says that `unreachable` is a fact about the graph rather than permission to delete, that
  `limitations` must be read in the same breath, that `suppressedByBaseline` means the team already
  decided, and that loading the whole graph answers nothing `query` could not.

  It also states the one thing most likely to cause real damage: `retain_public` is off by default,
  so in a library or framework the entire public surface is reported unreachable, and an agent that
  acted on that would break every consumer outside the repository.

  Passing the rules is not treated as permission. A checklist an agent can complete becomes a
  licence to proceed, which would reproduce the exact failure the skill exists to prevent, so the
  file says what to do afterwards — delete only what was asked, report what was checked, and name
  the limitations that applied rather than deleting and hoping.

- `cartograph query <symbol>` answers three questions about one declaration as JSON: who uses it,
  what it uses, and whether it is reachable from a retained root. Every other command sweeps the
  project and reports findings; this one answers a question the caller already has, and reverse
  reachability ("who uses this?") was not answerable at all before.

  The output is deliberately not a verdict. `state` is a fact about the graph and the retention
  reason ships as a value rather than as prose, so the caller decides what it means. Every response
  carries `limitations` — counted from the Objective-C sources and Interface Builder documents
  actually present in the project, not copied from the README — so a consumer that never reads the
  documentation still learns why an `unreachable` answer might be wrong. A baseline the team already
  accepted is marked `suppressedByBaseline` instead of being re-litigated, and a name matching
  several declarations returns the candidates with their USRs instead of a guess.

  `--depth` and `--limit` bound the answer in each direction, with `truncated` flags so a capped
  answer is never mistaken for a complete one. Reachability is always computed on the symbol-level
  graph regardless of `--level`, which is why the response states its own level.

  Each neighbour carries every relation that reaches it rather than one of them — a subclass that
  both calls and overrides comes back as `["call", "overrides"]`, and reporting one of the two would
  let a consumer delete on half the picture. Containment is reported separately as `members` and
  `declaredIn`, because a type does not *use* its own methods, but omitting them entirely made
  `dependsOn` come back empty for every class on a symbol-level graph, which reads as "depends on
  nothing".

  `limitations` is counted from the project within the same include/exclude scope the graph uses,
  and ships on `notFound` too: asking about a name declared in Objective-C and being told only "no
  such thing" hides the difference between absent and invisible. Besides Objective-C sources and
  Interface Builder documents it reports sources edited since the index store was written — the most
  dangerous silence for a consumer deciding to delete — and a configured path or edge-kind filter
  that could be the reason `usedBy` is empty.

## [0.3.0] - 2026-09-03

### Added

- `Fixtures/FalsePositiveCorpus` collects the patterns that produced false positives in real code,
  as a package that actually compiles, and `Scripts/verify-fixtures.sh` compares the whole finding
  list in both directions — a new false positive and a lost detection fail equally. Unit tests run
  on hand-built snapshots, so they cannot check what the compiler writes into the index store, and
  every false positive found in this repository lived exactly there. CI runs it.

- `dead --report-test-only` reports production declarations reached only from tests or previews.
  They are not dead, so they are reported as `info` and never fail a build, but a team wants to know
  that tests are the sole caller. Declarations inside test targets are excluded — a module that
  contains test declarations is a test target — previews do not count, since a `#Preview` lives in
  the production module beside the view it previews. On a real project this cut the list from 408
  to 90.
- `cycles --explain <node>` lists the cycles one node takes part in, each with the edge to cut.
  `rules --explain <node>` shows which layer a node landed in, which pattern put it there, and
  which rules start from that layer. Reporting a tangle is accurate; naming the cut is actionable.
  Participation is judged by strongly connected component, not by the representative path, so a node
  in the same tangle is never told it is outside the cycle. `cycles --explain` counts its answer as
  a finding (being in a cycle is a bad state that `--strict` should catch); `rules --explain` does
  not, because a layer assignment is not a bad state. Neither is narrowed by `--since`: you asked
  about one node, so the answer is computed against the whole graph.
- `--since <git-revision>` reports only findings located in files changed since that revision —
  committed changes, uncommitted changes to tracked files, and new files. The graph is still built
  from the whole project, because reachability on a partial graph is simply wrong; only the report
  narrows. It answers "what did this change touch", not "what did this change cause", so `baseline`
  refuses to combine with it: a partial record would later make every out-of-scope finding look new.
- Syntax analysis results are cached per file, keyed by file content. A run that changes no source
  skips SwiftSyntax parsing entirely. The cache lives in the temporary directory, never in the
  repository, and is keyed by content rather than modification time so a checkout or a copy cannot
  serve a stale result. `CartographEnvironment.usesSyntaxCache` turns it off.

### Fixed

- A property used only through its projected value (`Child(text: $name)`) is no longer reported as
  unused. The index records the reference against `$name`, and nothing linked it back to `name`,
  so SwiftUI state that is plainly in use was reported as dead. Only the projected value is folded
  into the wrapped property — backing storage (`_name`) is referenced by the synthesized memberwise
  initializer, and folding that would hide genuinely unused properties.
- `@NSApplicationDelegateAdaptor`, `@UIApplicationDelegateAdaptor`, `@WKApplicationDelegateAdaptor`
  and `@WKExtensionDelegateAdaptor` properties are retained. SwiftUI owns the delegate; no code
  reads the property, but removing it breaks the app.
- Cases of a `CaseIterable` enum are retained. A case consumed only through `allCases` has no
  reference in the index, because the synthesized `allCases` body has no source range — the same
  mechanism as raw-representable enums.

### Performance

- Source discovery no longer calls `stat` twice per directory entry. It now reads each entry's type
  from the single enumeration that already knows it. On a 13,000-symbol project whose repository
  contains 210,000 entries, `dead` went from 33s to 2.2s — a profile showed the whole runtime was
  file-tree traversal, not analysis.

### Changed

- Layer-violation baseline fingerprints now include the rule name and the edge kind. Two rules
  denying the same edge used to share one fingerprint, so baselining one silently suppressed the
  other. Regenerate layer-rule baselines with `cartograph baseline`.
- `cartograph init` no longer writes an active `include:` key. An include that matches nothing
  reports "no findings" and exits 0 — a false all-clear in an Xcode project with no `Sources/`
  directory.

### Fixed

- A relative `--project` path (`--project .`) aborted the process. libIndexStore asserts on
  relative paths, so the run died with SIGABRT before the exit-code contract could apply. Project
  paths are now resolved to absolute before reaching the index layer.
- A glob with no separator now matches any path component, as gitignore does. `exclude: ["Pods"]`
  used to filter nothing under `Pods/`, and `retained_files: ["Generated"]` retained nothing at
  all — files the user asked to protect were reported as unused.
- Unknown keys inside `layers` and `rules` are now reported. A typo such as `denyed:` left the
  rule inert with no warning, so `rules` passed with no enforcement at all.
- `metrics` now fails when a configured threshold is exceeded, matching every other command. The
  same config file previously contained thresholds that gate CI and thresholds that do not.
- `metrics --report-format sarif` (and `checkstyle`, `xcode`, `github-actions`) now emits that
  format instead of the metrics JSON document, which code scanning rejected.
- `dead --explain` now applies the baseline, so `--strict` no longer reaches opposite verdicts for
  the same repository depending on the reporting flag.
- `dead --explain` on a name that matches nothing now exits 64 instead of 0, so a typo in a CI
  script is visible.
- Baseline write failures are reported as tool failures (exit 2) instead of findings (exit 1).
- Broken symlinks are no longer returned as source files, and two names for the same file are
  counted once.
- `SourceLocation.relative(to:)` handles the macOS `/tmp` ↔ `/private/tmp` duality, so report
  paths are relativized in both spellings.
- Mermaid labels escape `#` first, so a name containing an entity-like sequence is not eaten.
- Escaped identifiers (`` `default` ``) and failable initializers (`init?(rawValue:)`) now match
  their syntax declarations. Neither matched before, so a public declaration was analyzed as
  internal and reported unused.
- Declarations inside function bodies, accessors and closures are no longer recorded as syntax
  facts. A local sharing a member's name could be nearer to the index line and hijack the match,
  overwriting the member's accessibility or attaching a `cartograph:ignore` meant for the local.
- Operator declarations are recorded like every other declaration.
- DerivedData ownership matching tolerates case differences, symlinked checkouts and XML entities
  in `WorkspacePath`. Any of those made the check fall back to every same-named directory.

## [0.2.0] - 2026-09-02

### Changed

- Analysis results move with this release. The accessor and `main.swift` fixes add edges that were
  previously missing, so findings that were false positives disappear. Regenerate any baseline with
  `cartograph baseline`.
- `IndexStoreProvider.defaultDatabasePath(forStore:libraryPath:libraryModificationDate:)` no longer
  defaults its toolchain arguments. Callers must supply them, because a DerivedData store path is
  stable across Xcode upgrades and omitting the identity silently reopened a cache written by an
  older toolchain.

### Fixed

- Declarations referenced only from inside a computed property's getter or setter, or from a
  `willSet`/`didSet` observer, are no longer reported as unused. The index records such calls
  against the accessor, which is not a graph node, so those edges were dropped entirely. Accessor
  references now resolve to their property. This mattered most for code built around computed
  properties, such as RxSwift's `Reactive<Base>` extensions.
- Executables whose entry point is `main.swift` are no longer reported as entirely unused.
  Top-level statements have no enclosing declaration, so they produced no edges at all, and
  top-level declarations carry no `@main` marker. Each `main.swift` now gets a synthetic
  `top-level code` node that owns its statements, and its top-level declarations count as entry
  points.
- Generic type parameters are no longer graph nodes. The index records them as type aliases, so
  `Base` in `struct Reactive<Base>` was reported as unused.
- Syntax facts now match index symbols by name rather than by line alone. Two declarations on one
  line no longer swap accessibility and attributes, and a declaration whose attribute sits on the
  preceding line (`@discardableResult`, `@objc`) no longer loses its facts entirely — previously
  the name fallback never matched a function, because index names carry argument labels
  (`emit(_:options:)`) and syntax names do not.
- Conformances declared in an extension (`extension Money: Codable {}`) now reach the extended
  type, so its stored properties and enum cases are retained.
- `test`-prefixed methods in production code are no longer treated as XCTest cases. The full
  XCTest contract is checked: an instance method of a class or extension, taking no arguments and
  returning nothing.
- A trailing `// cartograph:ignore` on the same line as a declaration now applies to it. Trailing
  comments live in the declaration's trailing trivia, which was never read.
- Interface Builder documents are parsed by XML rules rather than an exact `customClass="` match,
  so `customClass = 'ThemedButton'` is found, values inside XML comments are skipped, attribute
  names no longer match as suffixes of longer names, and `.XIB` matches case-insensitively.
- A DerivedData directory belonging to a different checkout of a same-named project is no longer
  selected. Ownership is resolved from `info.plist`'s `WorkspacePath`.
- `.build/<triple>/debug/index/store` layouts are searched.
- `deinit` declarations now carry syntax facts.
- The index cache path now requires the toolchain identity from its caller, and the definition
  occurrence's location wins over a declaration-only one.

## [0.1.0] - 2026-09-02

First release.

### Added

- `graph` renders the dependency graph at module, file, type or symbol resolution, in Graphviz DOT,
  Mermaid, JSON or a self-contained HTML page with no external resources.
- `cycles` finds circular dependencies via Tarjan's algorithm, reports a representative shortest
  cycle per strongly connected component, and names the lowest-weight edge as the cheapest cut.
- `dead` finds declarations unreachable from retained roots, with retention rules covering entry
  points, XCTest, swift-testing, Objective-C exposure, Interface Builder, raw-value enum cases,
  `CodingKeys`, property-wrapper and result-builder requirements, `Codable` stored properties,
  external overrides and conformances, dynamic dispatch, and comment commands.
- `dead --explain` reports why a declaration survives — the retention reason, or the path from a
  retained root.
- `metrics` computes afferent and efferent coupling, instability, abstractness and distance from
  the main sequence, and classifies each node into the main sequence, the zone of pain or the zone
  of uselessness.
- `rules` enforces ArchUnit-style layering rules declared in `.cartograph.yml`, and reports nodes
  that no layer covers.
- `baseline` records current findings so only new ones fail the build. Fingerprints are USR-based
  and survive line moves.
- `init` writes a commented configuration template.
- Diagnostic output as text, JSON, Xcode, Checkstyle, GitHub Actions or SARIF.
- Index store auto-detection across SwiftPM layouts and Xcode DerivedData, preferring the most
  recently written store.
- `CartographKit` ships as a library product for embedding the pipeline directly. Its query API
  (`cycles(in:)`, `unusedCode(in:)`, `metrics(in:)`, `layerViolations(in:)`) returns values;
  baselines, thresholds and formatting live in a separate command API so an embedder never parses
  rendered text. `loadContext()` reads the index once and serves every resolution from it.

### Notes

- `retain_objc_accessible` defaults to on, unlike Periphery. Mixed-language UIKit projects were its
  largest source of false positives.
- Exit codes: `0` success, `1` findings with `--strict` or a threshold exceeded, `2` tool failure,
  `64` usage error.
- Supported toolchain: Swift 6.3 or later on macOS 14+, verified on 6.3.3 in CI and 6.4 in
  development. `indexstore-db` publishes no semantic version tags, so `Package.swift` pins the
  `release/6.4.1` branch. Each Swift release moves that pin and gets a changelog entry.
- macOS only in practice: the index store format and `libIndexStore` discovery are Apple-toolchain
  specific.

[Unreleased]: https://github.com/ictechgy/cartograph/compare/0.33.0...HEAD
[0.33.0]: https://github.com/ictechgy/cartograph/compare/0.32.0...0.33.0
[0.32.0]: https://github.com/ictechgy/cartograph/compare/0.31.1...0.32.0
[0.31.1]: https://github.com/ictechgy/cartograph/compare/0.31.0...0.31.1
[0.31.0]: https://github.com/ictechgy/cartograph/compare/0.30.0...0.31.0
[0.30.0]: https://github.com/ictechgy/cartograph/compare/0.29.0...0.30.0
[0.29.0]: https://github.com/ictechgy/cartograph/compare/0.28.0...0.29.0
[0.28.0]: https://github.com/ictechgy/cartograph/compare/0.27.1...0.28.0
[0.27.1]: https://github.com/ictechgy/cartograph/compare/0.27.0...0.27.1
[0.27.0]: https://github.com/ictechgy/cartograph/compare/0.26.0...0.27.0
[0.26.0]: https://github.com/ictechgy/cartograph/compare/0.25.0...0.26.0
[0.25.0]: https://github.com/ictechgy/cartograph/compare/0.24.0...0.25.0
[0.24.0]: https://github.com/ictechgy/cartograph/compare/0.23.1...0.24.0
[0.23.0]: https://github.com/ictechgy/cartograph/compare/0.22.0...0.23.0
[0.22.0]: https://github.com/ictechgy/cartograph/compare/0.21.0...0.22.0
[0.21.0]: https://github.com/ictechgy/cartograph/compare/0.20.0...0.21.0
[0.20.0]: https://github.com/ictechgy/cartograph/compare/0.19.0...0.20.0
[0.19.0]: https://github.com/ictechgy/cartograph/compare/0.18.0...0.19.0
[0.18.0]: https://github.com/ictechgy/cartograph/compare/0.17.0...0.18.0
[0.17.0]: https://github.com/ictechgy/cartograph/compare/0.16.0...0.17.0
[0.16.0]: https://github.com/ictechgy/cartograph/compare/0.15.1...0.16.0
[0.15.1]: https://github.com/ictechgy/cartograph/compare/0.15.0...0.15.1
[0.15.0]: https://github.com/ictechgy/cartograph/compare/0.14.0...0.15.0
[0.14.0]: https://github.com/ictechgy/cartograph/compare/0.13.0...0.14.0
[0.13.0]: https://github.com/ictechgy/cartograph/compare/0.12.0...0.13.0
[0.12.0]: https://github.com/ictechgy/cartograph/compare/0.11.0...0.12.0
[0.11.0]: https://github.com/ictechgy/cartograph/compare/0.10.1...0.11.0
[0.10.1]: https://github.com/ictechgy/cartograph/compare/0.10.0...0.10.1
[0.10.0]: https://github.com/ictechgy/cartograph/compare/0.9.0...0.10.0
[0.9.0]: https://github.com/ictechgy/cartograph/compare/0.8.2...0.9.0
[0.8.2]: https://github.com/ictechgy/cartograph/compare/0.8.1...0.8.2
[0.8.1]: https://github.com/ictechgy/cartograph/compare/0.8.0...0.8.1
[0.8.0]: https://github.com/ictechgy/cartograph/compare/0.7.0...0.8.0
[0.7.0]: https://github.com/ictechgy/cartograph/compare/0.6.0...0.7.0
[0.6.0]: https://github.com/ictechgy/cartograph/compare/0.5.5...0.6.0
[0.5.5]: https://github.com/ictechgy/cartograph/compare/0.5.4...0.5.5
[0.5.4]: https://github.com/ictechgy/cartograph/compare/0.5.3...0.5.4
[0.5.3]: https://github.com/ictechgy/cartograph/compare/0.5.2...0.5.3
[0.5.2]: https://github.com/ictechgy/cartograph/compare/0.5.1...0.5.2
[0.5.1]: https://github.com/ictechgy/cartograph/compare/0.5.0...0.5.1
[0.5.0]: https://github.com/ictechgy/cartograph/compare/0.4.0...0.5.0
[0.4.0]: https://github.com/ictechgy/cartograph/compare/0.3.0...0.4.0
[0.3.0]: https://github.com/ictechgy/cartograph/compare/0.2.0...0.3.0
[0.2.0]: https://github.com/ictechgy/cartograph/compare/0.1.0...0.2.0
[0.1.0]: https://github.com/ictechgy/cartograph/releases/tag/0.1.0
