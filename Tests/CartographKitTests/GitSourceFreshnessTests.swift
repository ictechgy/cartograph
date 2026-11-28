import CartographCore
@testable import CartographKit
import CartographTestSupport
import Foundation
import Testing

@Suite("Git 선택 입력 신선도")
struct GitSourceFreshnessTests {
    @Test("소스 내용이 그대로여도 ignore·info exclude·tracked 전환이 세션과 snapshot 지문을 갱신한다")
    func selectionChangesInvalidateBothFingerprints() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cartograph-git-freshness-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            do { try FileManager.default.removeItem(at: root) }
            catch { Issue.record("임시 Git 프로젝트 정리 실패: \(error)") }
        }
        let fs = LocalFileSystem()
        let physical = try fs.realPath(at: root.path)
        try git(root: physical, ["init", "-q"])
        try fs.write(text: "struct App {}", to: physical + "/App.swift")
        try fs.write(text: "struct Ignored {}", to: physical + "/Ignored.swift")
        try fs.write(text: "struct Info {}", to: physical + "/Info.swift")
        try fs.write(text: "Ignored.swift\n", to: physical + "/.gitignore")
        try fs.write(text: "Info.swift\n", to: physical + "/.git/info/exclude")
        var builder = SnapshotBuilder(path: physical + "/App.swift")
        builder.symbol("App", kind: .structType)
        let service = CartographService(configuration: .init(indexStorePath: physical + "/index", projectPath: physical),
            environment: .init(fileSystem: fs, indexProviderOverride: StaticIndexProvider(builder.build()), usesSyntaxCache: false))
        let session = try AnalysisSession(service: service)
        let first = try session.status()
        let firstSnapshot = try service.sessionInputFingerprint()
        let sourceStamp = fs.fingerprintStamp(at: physical + "/Ignored.swift")

        try fs.write(text: "# a comment only\nIgnored.swift\n", to: physical + "/.gitignore")
        #expect(try session.status().generation == first.generation)
        #expect(try service.sessionInputFingerprint() == firstSnapshot)

        try fs.write(text: "", to: physical + "/.gitignore")
        let unignored = try session.status()
        #expect(unignored.generation == first.generation + 1)
        #expect(unignored.fingerprint != first.fingerprint)
        #expect(try service.sessionInputFingerprint() != firstSnapshot)

        try fs.write(text: "Ignored.swift\n", to: physical + "/.gitignore")
        let ignoredAgain = try session.status()
        let ignoredSnapshot = try service.sessionInputFingerprint()
        try git(root: physical, ["add", "-f", "Ignored.swift"])
        let tracked = try session.status()
        #expect(tracked.generation == ignoredAgain.generation + 1)
        #expect(tracked.fingerprint != ignoredAgain.fingerprint)
        #expect(try service.sessionInputFingerprint() != ignoredSnapshot)

        let trackedSnapshot = try service.sessionInputFingerprint()
        try fs.write(text: "", to: physical + "/.git/info/exclude")
        let infoIncluded = try session.status()
        #expect(infoIncluded.generation == tracked.generation + 1)
        #expect(infoIncluded.fingerprint != tracked.fingerprint)
        #expect(try service.sessionInputFingerprint() != trackedSnapshot)
        #expect(fs.fingerprintStamp(at: physical + "/Ignored.swift") == sourceStamp)
    }

    @Test("include/exclude 밖 무시 소스의 생성·삭제·추적 해제가 세대와 한계를 갱신하고 범위 밖 추적 파일은 그대로 둔다")
    func ignoredSourcesOutsideScopeRefreshSessionLimitations() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cartograph-git-outside-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            do { try FileManager.default.removeItem(at: root) }
            catch { Issue.record("임시 Git 프로젝트 정리 실패: \(error)") }
        }
        let fs = LocalFileSystem()
        let physical = try fs.realPath(at: root.path)
        try git(root: physical, ["init", "-q"])
        try fs.write(text: "struct App {}", to: physical + "/App.swift")
        // 기본 제외 `**/*.generated.swift` 에 걸리는 R.swift 출력이다. 분석 범위 밖이라 지문의 소스 목록에 없다.
        try fs.write(text: "R.generated.swift\n", to: physical + "/.gitignore")
        var builder = SnapshotBuilder(path: physical + "/App.swift")
        builder.symbol("App", kind: .structType)
        let service = CartographService(
            configuration: .init(indexStorePath: physical + "/index", projectPath: physical),
            environment: .init(
                fileSystem: fs, indexProviderOverride: StaticIndexProvider(builder.build()), usesSyntaxCache: false
            )
        )
        let session = try AnalysisSession(service: service)
        let first = try session.status()
        #expect(outsideScopeSentence(in: first) == nil)

        try fs.write(text: "enum R {}", to: physical + "/R.generated.swift")
        let created = try session.status()
        #expect(created.generation == first.generation + 1)
        #expect(outsideScopeSentence(in: created)?.contains(" 1 ignored source file(s) are outside") == true)
        #expect(created.limitations == (try freshLimitations(service)))

        // 작업 트리는 그대로 두고 Git 상태만 바꾼다. 디렉터리 지문이 그대로라 탐색 캐시를 다시 쓰는 단계다 —
        // Git 목록과의 대조를 탐색 결과와 함께 캐시하면 여기서 세대가 그대로 남는다.
        try git(root: physical, ["add", "-f", "R.generated.swift"])
        let forced = try session.status()
        #expect(forced.generation == created.generation + 1)
        #expect(outsideScopeSentence(in: forced) == nil)
        #expect(forced.limitations == (try freshLimitations(service)))
        try git(root: physical, ["rm", "-q", "--cached", "R.generated.swift"])
        let ignoredAgain = try session.status()
        #expect(ignoredAgain.generation == forced.generation + 1)
        #expect(ignoredAgain.limitations == created.limitations)

        try fs.removeItem(at: physical + "/R.generated.swift")
        let removed = try session.status()
        #expect(removed.generation == ignoredAgain.generation + 1)
        #expect(removed.limitations == first.limitations)

        // 범위 밖이어도 Git 이 고른 파일은 한계에 들어가지 않으므로 세션을 다시 준비시키지 않는다.
        try fs.write(text: "enum Tracked {}", to: physical + "/Tracked.generated.swift")
        try git(root: physical, ["add", "Tracked.generated.swift"])
        let tracked = try session.status()
        #expect(tracked.generation == removed.generation)
        #expect(tracked.limitations == (try freshLimitations(service)))

        try fs.write(text: "R.generated.swift\nTracked.generated.swift\n", to: physical + "/.gitignore")
        try git(root: physical, ["rm", "-q", "--cached", "Tracked.generated.swift"])
        let untracked = try session.status()
        #expect(untracked.generation == tracked.generation + 1)
        #expect(outsideScopeSentence(in: untracked)?.contains(" 1 ignored source file(s) are outside") == true)
        #expect(untracked.limitations == (try freshLimitations(service)))
    }

    @Test("범위 밖 무시 링크가 같은 파일을 가리켜도 범위 안 원본의 편집은 새 세대를 만든다")
    func ignoredLinkOutsideScopeKeepsTargetContentInFingerprint() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cartograph-git-link-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            do { try FileManager.default.removeItem(at: root) }
            catch { Issue.record("임시 Git 프로젝트 정리 실패: \(error)") }
        }
        let fs = LocalFileSystem()
        let physical = try fs.realPath(at: root.path)
        try git(root: physical, ["init", "-q"])
        try fs.write(text: "struct Zone {}", to: physical + "/Zone.swift")
        try fs.write(text: "Alias.generated.swift\n", to: physical + "/.gitignore")
        // 탐색은 같은 파일의 두 이름 중 먼저 걸은 것만 남긴다. 링크 이름이 원본보다 앞서 정렬되게 한다.
        try FileManager.default.createSymbolicLink(
            atPath: physical + "/Alias.generated.swift", withDestinationPath: "Zone.swift")
        var builder = SnapshotBuilder(path: physical + "/Zone.swift")
        builder.symbol("Zone", kind: .structType)
        let service = CartographService(
            configuration: .init(indexStorePath: physical + "/index", projectPath: physical),
            environment: .init(
                fileSystem: fs, indexProviderOverride: StaticIndexProvider(builder.build()), usesSyntaxCache: false
            )
        )
        let session = try AnalysisSession(service: service)
        let first = try session.status()
        // 링크는 Git 이 고르지 않은 경로로 세지만, Git 이 고른 소스를 가리키므로 범위 밖 무시 소스 문장에는 들지 않는다.
        #expect(first.limitations.contains { $0.hasPrefix("source-discovery-exclusions: 1 ") })
        #expect(outsideScopeSentence(in: first) == nil)

        try fs.write(text: "struct Zone { let edited = 1 }", to: physical + "/Zone.swift")
        #expect(try session.status().generation == first.generation + 1)
    }

    @Test("범위 밖 무시 링크의 대상을 바꾸거나 대상이 사라지면 세대가 바뀌고 한계가 새 세션과 같다")
    func retargetedIgnoredLinkOutsideScopeRefreshesSession() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cartograph-git-retarget-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            do { try FileManager.default.removeItem(at: root) }
            catch { Issue.record("임시 Git 프로젝트 정리 실패: \(error)") }
        }
        let fs = LocalFileSystem()
        let physical = try fs.realPath(at: root.path)
        try git(root: physical, ["init", "-q"])
        try fs.write(text: "struct Zone {}", to: physical + "/Zone.swift")
        try fs.write(text: "enum Other {}", to: physical + "/Other.generated.swift")
        // `.build` 는 탐색이 걷지 않는다. 그 안의 생성 파일을 가리키는 링크의 대상이 사라져도 루트 목록은 그대로다.
        try fs.write(text: "enum Plugin {}", to: physical + "/.build/Plugin.swift")
        try fs.write(text: "*.generated.swift\n.build/\n", to: physical + "/.gitignore")
        let alias = physical + "/Alias.generated.swift"
        try FileManager.default.createSymbolicLink(atPath: alias, withDestinationPath: "Zone.swift")
        try FileManager.default.createSymbolicLink(
            atPath: physical + "/Build.generated.swift", withDestinationPath: ".build/Plugin.swift")
        var builder = SnapshotBuilder(path: physical + "/Zone.swift")
        builder.symbol("Zone", kind: .structType)
        let service = CartographService(
            configuration: .init(indexStorePath: physical + "/index", projectPath: physical),
            environment: .init(
                fileSystem: fs, indexProviderOverride: StaticIndexProvider(builder.build()), usesSyntaxCache: false
            )
        )
        let session = try AnalysisSession(service: service)
        let first = try session.status()
        // Git 이 고른 Zone.swift 를 가리키는 링크는 세지 않는다. Other 와 .build 를 가리키는 링크만 센다.
        #expect(outsideScopeSentence(in: first)?.contains(" 2 ignored source file(s) are outside") == true)

        // 링크 경로 집합은 그대로이고 대상만 무시 파일로 바뀐다.
        try fs.removeItem(at: alias)
        try FileManager.default.createSymbolicLink(atPath: alias, withDestinationPath: "Other.generated.swift")
        let retargeted = try session.status()
        #expect(retargeted.generation == first.generation + 1)
        #expect(outsideScopeSentence(in: retargeted)?.contains(" 3 ignored source file(s) are outside") == true)
        #expect(retargeted.limitations == (try freshLimitations(service)))

        try fs.removeItem(at: physical + "/.build/Plugin.swift")
        let dangling = try session.status()
        #expect(dangling.generation == retargeted.generation + 1)
        #expect(dangling.limitations == (try freshLimitations(service)))

        try fs.write(text: "enum Plugin {}", to: physical + "/.build/Plugin.swift")
        let restored = try session.status()
        #expect(restored.generation == dangling.generation + 1)
        #expect(restored.limitations == retargeted.limitations)
    }

    @Test("범위 밖 중첩 저장소와 worktree 안의 파일 편집은 세대를 바꾸지 않고 범위 밖 무시 파일은 바꾼다")
    func nestedRepositoriesOutsideScopeDoNotRefreshSession() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cartograph-git-nested-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            do { try FileManager.default.removeItem(at: root) }
            catch { Issue.record("임시 Git 프로젝트 정리 실패: \(error)") }
        }
        let fs = LocalFileSystem()
        let physical = try fs.realPath(at: root.path)
        try git(root: physical, ["init", "-q"])
        try fs.write(text: "struct App {}", to: physical + "/Sources/App.swift")
        try fs.write(text: "Scratch.swift\n", to: physical + "/.gitignore")
        try git(root: physical, ["add", "-A"])
        try git(root: physical, ["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "base"])
        // Git 목록은 worktree·중첩 저장소를 디렉터리 하나로만 내고 그 안의 파일은 내지 않는다.
        try git(root: physical, ["worktree", "add", "-q", ".claude/worktrees/w1"])
        try fs.write(text: "struct Lib {}", to: physical + "/Vendor/Lib/Lib.swift")
        try git(root: physical + "/Vendor/Lib", ["init", "-q"])
        var builder = SnapshotBuilder(path: physical + "/Sources/App.swift")
        builder.symbol("App", kind: .structType)
        let service = CartographService(
            configuration: .init(indexStorePath: physical + "/index", projectPath: physical, include: ["Sources/**"]),
            environment: .init(
                fileSystem: fs, indexProviderOverride: StaticIndexProvider(builder.build()), usesSyntaxCache: false
            )
        )
        let session = try AnalysisSession(service: service)
        let first = try session.status()

        try fs.write(text: "struct New {}", to: physical + "/.claude/worktrees/w1/Sources/New.swift")
        try fs.write(text: "struct More {}", to: physical + "/Vendor/Lib/More.swift")
        let edited = try session.status()
        #expect(edited.generation == first.generation)
        #expect(edited.limitations == (try freshLimitations(service)))
        try fs.removeItem(at: physical + "/.claude/worktrees/w1/Sources/App.swift")
        #expect(try session.status().generation == first.generation)

        // 대조군: 같은 범위 밖이라도 이 저장소가 무시한 파일은 한계가 세므로 새 세대를 만든다.
        try fs.write(text: "struct Scratch {}", to: physical + "/Tools/Scratch.swift")
        let ignored = try session.status()
        #expect(ignored.generation == first.generation + 1)
        #expect(outsideScopeSentence(in: ignored)?.contains(" 1 ignored source file(s) are outside") == true)
        #expect(ignored.limitations == (try freshLimitations(service)))
    }

    @Test("중첩 저장소 안을 가리키는 루트 안 디렉터리 링크로 걸은 범위 밖 파일은 소스 발견처럼 지문에 남는다")
    func directoryLinkIntoNestedRepositoryKeepsCountedFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cartograph-git-nested-link-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            do { try FileManager.default.removeItem(at: root) }
            catch { Issue.record("임시 Git 프로젝트 정리 실패: \(error)") }
        }
        let fs = LocalFileSystem()
        let physical = try fs.realPath(at: root.path)
        try git(root: physical, ["init", "-q"])
        try fs.write(text: "struct Main {}", to: physical + "/App/Main.swift")
        try fs.write(text: "struct X {}", to: physical + "/Vendor/Lib/Sources/X.swift")
        try fs.write(text: "struct Other {}", to: physical + "/Vendor/Lib/Other.swift")
        try git(root: physical + "/Vendor/Lib", ["init", "-q"])
        // 소스 발견은 `Vendor/Lib` 로는 내려가지 않지만 이 링크로는 내려간다(`App/Lib/.git` 이 없다). 자식은 실제 경로
        // `Vendor/Lib/Sources/X.swift` 로 적히고 바깥 Git 목록에 없으므로 범위 밖 무시 소스로 센다.
        try FileManager.default.createSymbolicLink(
            atPath: physical + "/App/Lib", withDestinationPath: "../Vendor/Lib/Sources")
        var builder = SnapshotBuilder(path: physical + "/App/Main.swift")
        builder.symbol("Main", kind: .structType)
        let service = CartographService(
            configuration: .init(indexStorePath: physical + "/index", projectPath: physical, include: ["App/**"]),
            environment: .init(
                fileSystem: fs, indexProviderOverride: StaticIndexProvider(builder.build()), usesSyntaxCache: false
            )
        )
        let session = try AnalysisSession(service: service)
        let first = try session.status()
        #expect(outsideScopeSentence(in: first)?.contains(" 1 ignored source file(s) are outside") == true)

        try fs.write(text: "struct Y {}", to: physical + "/Vendor/Lib/Sources/Y.swift")
        let added = try session.status()
        #expect(added.generation == first.generation + 1)
        #expect(outsideScopeSentence(in: added)?.contains(" 2 ignored source file(s) are outside") == true)
        #expect(added.limitations == (try freshLimitations(service)))

        try fs.removeItem(at: physical + "/Vendor/Lib/Sources/Y.swift")
        let removed = try session.status()
        #expect(removed.generation == added.generation + 1)
        #expect(removed.limitations == first.limitations)

        // 링크로 닿지 않는 중첩 저장소 안 파일은 발견이 세지 않으므로 세대를 바꾸지 않는다.
        try fs.write(text: "struct More {}", to: physical + "/Vendor/Lib/More.swift")
        #expect(try session.status().generation == removed.generation)
    }

    @Test("저장소 루트를 가리키는 새 링크와 루트 밖 링크 대상의 .git 변화가 세대를 바꾸고 한계가 새 세션과 같다")
    func linksToRepositoryRootsRefreshSession() throws {
        let temporary = FileManager.default.temporaryDirectory
        let root = temporary.appendingPathComponent("cartograph-git-root-link-\(UUID())")
        let outside = temporary.appendingPathComponent("cartograph-git-outside-repository-\(UUID())")
        let gitDirectories = temporary.appendingPathComponent("cartograph-git-directories-\(UUID())")
        for directory in [root, outside, gitDirectories] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        defer {
            for directory in [root, outside, gitDirectories] {
                do { try FileManager.default.removeItem(at: directory) }
                catch { Issue.record("임시 Git 프로젝트 정리 실패: \(error)") }
            }
        }
        let fs = LocalFileSystem()
        let physical = try fs.realPath(at: root.path)
        let external = try fs.realPath(at: outside.path)
        let gitDirectory = try fs.realPath(at: gitDirectories.path) + "/ext"
        try git(root: physical, ["init", "-q"])
        try fs.write(text: "struct Main {}", to: physical + "/App/Main.swift")
        try fs.write(text: "struct Lib {}", to: physical + "/Vendor/Lib/Lib.swift")
        try git(root: physical + "/Vendor/Lib", ["init", "-q"])
        // 소스 발견은 `.git` 파일도 저장소 표시로 본다(worktree·서브모듈의 형태).
        try fs.write(text: "struct Ext {}", to: external + "/Ext.swift")
        try fs.write(text: "gitdir: elsewhere\n", to: external + "/.git")
        var builder = SnapshotBuilder(path: physical + "/App/Main.swift")
        builder.symbol("Main", kind: .structType)
        let service = CartographService(
            configuration: .init(indexStorePath: physical + "/index", projectPath: physical),
            environment: .init(
                fileSystem: fs, indexProviderOverride: StaticIndexProvider(builder.build()), usesSyntaxCache: false
            )
        )
        let session = try AnalysisSession(service: service)
        let first = try session.status()
        #expect(first.limitations.contains { $0.hasPrefix("source-discovery-exclusions: 1 ") })

        // 탐색은 `Vendor` 를 `App` 보다 먼저 걷는다. 링크 대상은 이미 걸은 디렉터리라 탐색은 링크로 다시 걷지 않지만,
        // 소스 발견은 링크 경로의 `.git` 을 보고 저장소 하나로 더 센다.
        try FileManager.default.createSymbolicLink(
            atPath: physical + "/App/LibLink", withDestinationPath: "../Vendor/Lib")
        let linked = try session.status()
        #expect(linked.generation == first.generation + 1)
        #expect(linked.limitations.contains { $0.hasPrefix("source-discovery-exclusions: 2 ") })
        #expect(linked.limitations == (try freshLimitations(service)))

        // 루트 밖 저장소를 가리키는 링크는 루트 밖 링크가 아니라 저장소로 센다. 대상의 `.git` 이 사라지면 루트 밖
        // 링크로 바뀌는데, 링크 경로와 부모 디렉터리 목록은 그대로다.
        try FileManager.default.createSymbolicLink(atPath: physical + "/App/Ext", withDestinationPath: external)
        let externalRepository = try session.status()
        #expect(externalRepository.generation == linked.generation + 1)
        #expect(externalRepository.limitations == (try freshLimitations(service)))
        try fs.removeItem(at: external + "/.git")
        let externalDirectory = try session.status()
        #expect(externalDirectory.generation == externalRepository.generation + 1)
        #expect(externalDirectory.limitations.contains { $0.hasPrefix("source-discovery-exclusions: 2 ") })
        #expect(externalDirectory.limitations == (try freshLimitations(service)))
        try fs.write(text: "gitdir: elsewhere\n", to: external + "/.git")
        let remarked = try session.status()
        #expect(remarked.generation == externalDirectory.generation + 1)
        #expect(remarked.limitations == externalRepository.limitations)

        // 끊어진 `.git` 링크는 저장소 표시가 아니다. 대상이 다른 디렉터리에 생기면 링크 대상 디렉터리의 지문은 그대로인데
        // 소스 발견은 다시 저장소로 센다.
        try fs.removeItem(at: external + "/.git")
        try FileManager.default.createSymbolicLink(atPath: external + "/.git", withDestinationPath: gitDirectory)
        let brokenMarker = try session.status()
        #expect(brokenMarker.generation == remarked.generation + 1)
        #expect(brokenMarker.limitations == externalDirectory.limitations)
        try fs.write(text: "gitdir: elsewhere\n", to: gitDirectory)
        let resolvedMarker = try session.status()
        #expect(resolvedMarker.generation == brokenMarker.generation + 1)
        #expect(resolvedMarker.limitations == externalRepository.limitations)

        try fs.removeItem(at: physical + "/App/LibLink")
        let unlinked = try session.status()
        #expect(unlinked.generation == resolvedMarker.generation + 1)
        #expect(unlinked.limitations == (try freshLimitations(service)))

        // 이 링크는 `Vendor` 보다 먼저 걷는다. 링크로 걸은 디렉터리의 목록은 항목을 실제 경로(`Vendor/Lib/.git`)로 적으므로,
        // 경계를 항목 철자로 적으면 링크를 만들어도 경계 목록이 그대로다.
        try FileManager.default.createSymbolicLink(atPath: physical + "/Zlink", withDestinationPath: "Vendor/Lib")
        let walkedFirst = try session.status()
        #expect(walkedFirst.generation == unlinked.generation + 1)
        #expect(walkedFirst.limitations == (try freshLimitations(service)))
        try fs.removeItem(at: physical + "/Zlink")
        let walkedFirstRemoved = try session.status()
        #expect(walkedFirstRemoved.generation == walkedFirst.generation + 1)
        #expect(walkedFirstRemoved.limitations == unlinked.limitations)
    }

    @Test("목록을 읽을 때 끊어져 있던 링크의 대상이 생기면 범위 안팎 모두 새 세션과 같은 지문과 한계를 낸다")
    func linksBrokenWhenListedRefreshSessionWhenTargetsAppear() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cartograph-git-broken-link-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            do { try FileManager.default.removeItem(at: root) }
            catch { Issue.record("임시 Git 프로젝트 정리 실패: \(error)") }
        }
        let fs = LocalFileSystem()
        let physical = try fs.realPath(at: root.path)
        try git(root: physical, ["init", "-q"])
        try fs.write(text: "struct App {}", to: physical + "/Sources/App.swift")
        try fs.write(text: "*.generated.swift\n.build/\n", to: physical + "/.gitignore")
        // 대상은 탐색이 걷지 않는 `.build` 아래에 생긴다. `.build` 를 미리 만들어 두면 걸은 디렉터리의 목록과 지문은
        // 대상이 생겨도 그대로다.
        try fs.write(text: "", to: physical + "/.build/gen/.keep")
        try FileManager.default.createSymbolicLink(
            atPath: physical + "/Alias.generated.swift", withDestinationPath: ".build/Plugin.swift")
        try FileManager.default.createSymbolicLink(
            atPath: physical + "/Sources/Linked.swift", withDestinationPath: "../.build/gen/Linked.swift")
        var builder = SnapshotBuilder(path: physical + "/Sources/App.swift")
        builder.symbol("App", kind: .structType)
        let service = CartographService(
            configuration: .init(indexStorePath: physical + "/index", projectPath: physical),
            environment: .init(
                fileSystem: fs, indexProviderOverride: StaticIndexProvider(builder.build()), usesSyntaxCache: false
            )
        )
        let session = try AnalysisSession(service: service)
        let first = try session.status()
        #expect(outsideScopeSentence(in: first) == nil)

        // 범위 밖 무시 링크: 대상이 생기면 범위 밖 무시 소스로 센다.
        try fs.write(text: "enum Plugin {}", to: physical + "/.build/Plugin.swift")
        let outsideResolved = try session.status()
        let freshOutside = try AnalysisSession(service: service).status()
        #expect(outsideResolved.generation == first.generation + 1)
        #expect(outsideScopeSentence(in: outsideResolved)?.contains(" 1 ignored source file(s) are outside") == true)
        #expect(outsideResolved.limitations == freshOutside.limitations)
        #expect(outsideResolved.fingerprint == freshOutside.fingerprint)

        // 범위 안 링크: 대상이 생기면 소스 목록에 들어가고 내용이 지문에 실린다.
        try fs.write(text: "struct Linked {}", to: physical + "/.build/gen/Linked.swift")
        let insideResolved = try session.status()
        let freshInside = try AnalysisSession(service: service).status()
        #expect(insideResolved.generation == outsideResolved.generation + 1)
        #expect(insideResolved.fingerprint == freshInside.fingerprint)
        #expect(insideResolved.limitations == freshInside.limitations)

        // 대상이 다시 사라지면 링크의 종류가 바뀌므로 다시 걸어 소스 목록에서 뺀다. 목록에 남겨 내용 대신 없음을 실으면
        // 세대는 바뀌어도 새 세션과 지문이 다르다.
        try fs.removeItem(at: physical + "/.build/gen/Linked.swift")
        let insideLost = try session.status()
        #expect(insideLost.generation == insideResolved.generation + 1)
        #expect(insideLost.fingerprint == (try AnalysisSession(service: service).status().fingerprint))
    }

    /// `source-discovery-exclusions` 한계에서 범위 밖 무시 소스 문장이 있으면 그 한계 전체를 돌려준다.
    private func outsideScopeSentence(in metadata: AnalysisSession.Metadata) -> String? {
        metadata.limitations.first {
            $0.hasPrefix("source-discovery-exclusions:") && $0.contains("outside the include/exclude scope")
        }
    }

    /// 같은 서비스로 새로 준비한 세션의 한계. 오래 산 세션이 내야 할 답의 기준이다.
    private func freshLimitations(_ service: CartographService) throws -> [String] {
        try AnalysisSession(service: service).status().limitations
    }

    private func git(root: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-c", "core.hooksPath=/dev/null", "-c", "core.fsmonitor=false", "-C", root] + arguments
        var environment = ProcessInfo.processInfo.environment
        for key in environment.keys where key.hasPrefix("GIT_") { environment.removeValue(forKey: key) }
        environment["GIT_TERMINAL_PROMPT"] = "0"
        process.environment = environment
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }
}
