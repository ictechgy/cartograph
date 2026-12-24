# Ignored-source corpus

Teams often keep generated code (R.swift, SwiftGen, Sourcery) in `.gitignore` and generate it during
the build. Source discovery drops Git-ignored files, so declarations used only by that code lost their
callers and were reported as unreachable. Cartograph now reads the ignored files that the compiler
indexed separately and retains the declarations they use as `ignoredSourceReference`. Unit tests check
this on hand-built snapshots. This corpus checks it on a real compiler index, in both directions.

An ignored file cannot be committed, and adding one to `FalsePositiveCorpus` would change the
`limitations` in its frozen JSON expectations. So this package lives on its own. The files it needs
are in `Templates/` as `.txt` files. `Scripts/verify-ignored-sources.py` copies the package, writes the
templates and an ignored link into the copy, runs `git init`, and checks that Git really ignores
exactly those paths. It also checks that every other `.swift` file, including `Package.swift`, stays
selected. Then it builds a fresh index with `swift build --scratch-path` and runs the CLI.
`Scripts/verify-fixtures.sh` runs it after the false-positive corpus.

Two things in the caller's environment could change the result, so the verifier removes them first:

- It removes every `GIT_*` variable from its own environment and its children. Git hooks export
  `GIT_DIR`, and with it set, `git -C <copy> init` reinitialised the outer repository instead of the copy.
- It sets `core.excludesFile=/dev/null` in the copy, so a developer's global gitignore cannot hide or
  add files. The product's `git ls-files` reads the same local setting.

The package does not compile without the generated file. `Screen.title` reads
`GeneratedAccessors.screenTitle`, as app code reads `R`.

## Cases

| Source | Ignored file that uses it | Expected |
|---|---|---|
| `Helper.usedByGenerated()` | `GeneratedAccessors.swift`, compiled | retained, `ignoredSourceReference` |
| `Screen.fallbackTitle`, `Screen` | `GeneratedAccessors.swift` reads it by name | retained; `Screen.title`, which nobody reads, is reported |
| `AdoptedByGenerated` | `GeneratedConformer` conforms to it | retained, `ignoredSourceReference` |
| `GeneratedMode` (raw values), `GeneratedFlag` (`CaseIterable`) | an extension in `GeneratedAccessors.swift` names one case of each | the named case is retained as `ignoredSourceReference` and keeps its enum; the other cases keep their own reason |
| `ExtendedOnly`, `ExtendedOnlyMode` (raw values) | only extended (`extends` is not a use) | reported |
| `Helper.usedOnlyByUncompiledCopy()` | `.claude/worktrees/copy/...`, not compiled, so no index records | reported |
| `Helper.usedOnlyByExcludedGenerated()` | `R.generated.swift`, compiled, but the default exclude `**/*.generated.swift` filters it | reported |
| `deadCaller()` → `DeadCallee.run()` | ignored link `Links/DeadChain.swift` to the tracked file | both reported; the link is not read again as an ignored source |
| `Helper.neverCalled()` | none | reported |
| `PublicAdder.dynamicallyCall(withArguments:)`, public | `GeneratedAccessors.swift` calls it by name; `Client/main.swift` calls `PublicAdder()(1, 4)`, which leaves no reference to the method | retained, `ignoredSourceReference`; no `redundant-public` |
| `PublicAdder.usedByIgnoredClient()`, public | `Client/GeneratedClient.swift`, compiled in another module | no `redundant-public` |
| `PublicAdder.usedOnlyInsideModule()`, public | none | `redundant-public` |
| `Command.Named.dynamicallyCall(withKeywordArguments:)`, public, added by a subclass of the `@dynamicCallable` class | none; `Client/main.swift` calls `Command.Named()(one: 1, two: 2)`, which leaves no reference to the method | retained, `dynamicCallableRequirement`; no `redundant-public` |
| `Command.Named.localOnly()`, public | none | `redundant-public` |
| `Lending`, its extension's `dynamicallyCall(withArguments:)`, and `lentTotal(_:)` which that method calls | none; `lentCall()` calls `Sum()(2, 3)`, and `Sum` conforms in `extension Sum: Lending {}` | `Lending` and `lentTotal(_:)` reachable through the conformance extension; the method retained, `dynamicCallableRequirement` |
| `IdleLending`, `IdleSum`, the same shape | none; nobody makes an `IdleSum` | both reported |

[`expected-unused.txt`](expected-unused.txt) is the complete `unused-symbol` list, written from the
source and not from Cartograph output. [`expected-redundant-public.txt`](expected-redundant-public.txt)
is the complete `redundant-public` list, written the same way. Making either of the first two
`PublicAdder` methods or the keyword method of `Command.Named` `internal` stops the `Client` module from
compiling. `Command` has nothing to do with ignored files. It is here because this is the corpus with two
modules and a complete `redundant-public` list. `Lending` is here for the same reason as `Command`: the
call `Sum()(2, 3)` leaves only a reference to `Sum`, and the only relation from `Sum` to `Lending` leaves
from the conformance extension, which no code refers to. `Lending` and `lentTotal(_:)` were reported as
unused although removing them stops `lentCall()` from compiling. The verifier also checks these things:

- No finding and no graph node comes from an ignored file.
- There is no cycle at type or symbol level. The real code has one, `Screen` ↔ `GeneratedAccessors`.
- The `source-discovery-exclusions` limitation lists exactly the five ignored paths and says three
  things:
  - ignored sources are followed;
  - one ignored file is outside the include/exclude scope, matched by the exclude pattern
    `**/*.generated.swift`;
  - build directories such as `.build` and `DerivedData` are not examined.
- `query` gives the state and reason above for each declaration, and `dead --explain` names the
  ignored source.
- Control: on the same index, un-ignoring `GeneratedAccessors.swift` makes the type cycle and that
  file's own unused types (`GeneratedAccessors`, `GeneratedConformer`) appear. So the checks above are
  not empty.

## Provenance

The fixture copies no project's code. Its files follow how real generators lay out their output
when a team keeps it out of Git:

- R.swift's documented build-phase setup writes `$SRCROOT/R.generated.swift`, and teams add that file to
  `.gitignore`. `Templates/R.generated.swift.txt` uses that name. The default exclude
  `**/*.generated.swift` matches it.
- Sourcery names a template's output `<Template>.generated.swift` when the output is a directory.
  This is the same default-exclude case.
- SwiftGen writes to configured paths, and a `Generated/` folder is a common choice; `**/Generated/**`
  matches it. `GeneratedAccessors.swift` stands for a generated file at a path that no default
  pattern matches, which is the case that is followed.
- Agent and editor worktrees under `.claude/worktrees/` hold Git-ignored copies of the whole project
  that are not compiled. `WorktreeCaller.swift` mirrors such a copy.

The 2026-11-03 family review found the missing callers as a class of false positives, and the fix
shipped in PR #237. In the third review, a one-off Linux build confirmed it end to end: a helper called
only from a Git-ignored `Generated.swift` was retained, and an uncalled helper was still reported. That
check was not frozen. The default-exclude boundary is new here. Under the default `exclude`, the uses
in `R.generated.swift` were not followed, while the limitation said ignored sources were followed.

Generated sources that build-tool plugins (the R.swift, SwiftGen and Sourcery plugins) write under
`.build` or `DerivedData` are out of this corpus. Discovery never walks those directories, so such files
are neither followed nor counted.

## Run

```sh
swift build
python3 Scripts/verify-ignored-sources.py --cartograph .build/debug/cartograph
```

`--output-dir` must name a new or empty directory. `SWIFTPM_FLAGS` or `--swiftpm-flags` passes
environment-specific SwiftPM paths, as in `verify-recursive-calls.py`.

To see the verifier fail, make one of these changes, rebuild, and rerun:

- Make `IgnoredSourceReferences.targets(in:)` return an empty set. `Helper`, `Screen` and
  `AdoptedByGenerated` appear in the list (members of an unused type are folded into it).
- Return every ignored path from `untrackedSources`. `DeadCallee` disappears from the list.
- Drop the `pathFilter` from `ignoredSourceFiles`. `usedOnlyByExcludedGenerated()` disappears from
  the list.
- Count `extends` as a use. `ExtendedOnly` and `ExtendedOnlyMode` disappear from the list.
- Return the reason that needs a reachable owner before the ignored-source mark in
  `RetentionPolicy.reason`. `GeneratedMode` and `GeneratedFlag` appear in the list.
- Drop the ignored-source mark from `RedundantPublicAnalyzer.isExcluded`. `dynamicallyCall(withArguments:)`
  and `usedByIgnoredClient()` appear in the `redundant-public` list.
- Return only the types that carry the attribute from `RetentionPolicy.dynamicCallOwners`.
  `dynamicallyCall(withKeywordArguments:)` appears in the `redundant-public` list.
- Drop the outside-scope sentence from the limitation. The limitation check fails. A binary built from
  the commit before this corpus fails there and nowhere else.
