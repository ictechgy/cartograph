import ArgumentParser
@testable import cartograph
import Foundation
import Testing

@Suite("impact 인자 검증")
struct ImpactCommandTests {
    @Test("스냅샷 파일 예산은 과거 비교에만 쓰고 캡처와 같은 범위를 검증한다")
    func boundedHistoricalSnapshotSizeOption() throws {
        let command = try ImpactCommand.parse(["Thing", "--before", "before.json", "--snapshot-max-mib", "512"])
        try command.validate()
        #expect(command.snapshotMaxMiB == 512)
        #expect(try ImpactCommand.parse(["Thing", "--before", "before.json"]).snapshotMaxMiB == nil)
        for extra in [["--snapshot-max-mib", "1"], ["--before", "before.json", "--snapshot-max-mib", "0"],
                      ["--before", "before.json", "--snapshot-max-mib", "1025"],
                      ["--before", "before.json", "--snapshot-max-mib", String(Int.max)]] {
            #expect(throws: (any Error).self) { try ImpactCommand.parse(["Thing"] + extra).validate() }
        }
    }

    @Test("명시적 파일 배열은 빈 patch를 보존하고 크기와 선택 모드를 제한한다")
    func exactFileListInput() throws {
        let command = try ImpactCommand.parse(["--files-from", "changed.json", "--before", "before.json"])
        try command.validate()
        #expect(command.filesFrom == "changed.json")
        #expect(try ImpactCommand.parseSelectedFiles(Data("[]".utf8)).isEmpty)
        #expect(try ImpactCommand.parseSelectedFiles(Data(#"["Old.swift","New.swift","Old.swift"]"#.utf8))
                == ["New.swift", "Old.swift"])
        for data in [Data("{}".utf8), Data(#"[""]"#.utf8), Data(#"["\u0000"]"#.utf8),
                     Data(repeating: 32, count: ImpactCommand.maximumFilesInputBytes + 1),
                     try JSONEncoder().encode(Array(repeating: "A.swift", count: 10_001)),
                     try JSONEncoder().encode([String(repeating: "a", count: 4097)])] {
            #expect(throws: (any Error).self) { try ImpactCommand.parseSelectedFiles(data) }
        }
        for extra in [["--file", "A.swift"], ["A"], ["--since", "HEAD"], ["--format", "language-traversal"]] {
            #expect(throws: (any Error).self) {
                try ImpactCommand.parse(["--files-from", "changed.json"] + extra).validate()
            }
        }
    }

    @Test("Core Data 내용과 버전 선택 변경도 since 영향 분석의 입력이다")
    func includesCoreDataChangesInImpactSeeds() {
        #expect(ChangedSelectionSupport.isModeledChange("Sources/Store.xcdatamodel/contents"))
        #expect(ChangedSelectionSupport.isModeledChange("Sources/Store.xcdatamodeld/.xccurrentversion"))
        #expect(!ChangedSelectionSupport.isModeledChange("Documentation/contents"))
        #expect(!ChangedSelectionSupport.isModeledChange("Documentation/.xccurrentversion"))
    }

    @Test("심볼 선택 모드와 기본값을 파싱한다")
    func parsesSymbolSelectorAndDefaults() throws {
        let command = try ImpactCommand.parse(["HomeView", "UserService"])
        try command.validate()
        #expect(command.symbols == ["HomeView", "UserService"])
        #expect(command.files.isEmpty)
        #expect(command.options.since == nil)
        #expect(command.depth == nil)
        #expect(command.limit == nil)
        #expect(command.resolvedLimit == 200)
        #expect(command.format == .text)
    }

    @Test("language-traversal 은 선언 root 만 받고 형식별 기본 한도와 방향을 쓴다")
    func parsesLanguageTraversal() throws {
        let command = try ImpactCommand.parse([
            "s:A", "s:B", "--format", "language-traversal", "--direction", "dependencies",
            "--generated-at", "2026-01-01T00:00:00Z",
        ])
        try command.validate()
        #expect(command.format == .languageTraversal)
        #expect(command.resolvedLimit == 100_000)
        #expect(command.direction == .dependencies)
        #expect(command.revision == nil)
        let pinned = try ImpactCommand.parse(["s:A", "--format", "language-traversal", "--revision", "rev-1"])
        try pinned.validate()
        #expect(pinned.revision == "rev-1")
        #expect(ImpactCommand.parseTimestamp("2026-01-01T00:00:00.250Z") != nil)
        #expect(ImpactCommand.parseTimestamp("yesterday") == nil)
    }

    @Test("agent 는 순회 root 를 받고 기본 20줄이며, 안내하는 형식은 같은 인자를 받는다")
    func parsesAgentFormat() throws {
        let command = try ImpactCommand.parse(["s:A", "--format", "agent"])
        try command.validate()
        #expect(command.format == .agent)
        #expect(command.resolvedLimit == 20)
        #expect(command.agentDetailFormat == .json)
        for extra in [["--direction", "dependencies"], ["--roots-from", "roots.txt"]] {
            let forwarded = try ImpactCommand.parse(["s:A", "--format", "agent", "--limit", "10000"] + extra)
            try forwarded.validate()
            #expect(forwarded.resolvedLimit == 10_000)
            #expect(forwarded.agentDetailFormat == .languageTraversal)
            try ImpactCommand.parse(["s:A", "--format", forwarded.agentDetailFormat.rawValue] + extra).validate()
        }
    }

    @Test("agent 는 파일 선택, 과거 스냅샷, 교환 문서 전용 옵션과 범위 밖 줄 수를 거부한다")
    func rejectsAgentMisuse() {
        for arguments in [
            ["--file", "A.swift"], ["--since", "HEAD"], ["s:A", "--before", "before.json"],
            ["s:A", "--limit", "0"], ["s:A", "--limit", "10001"], ["s:A", "--revision", "abc"],
            ["s:A", "--generated-at", "2026-01-01T00:00:00Z"],
        ] {
            #expect(throws: (any Error).self, "\(arguments)") {
                try ImpactCommand.parse(arguments + ["--format", "agent"]).validate()
            }
        }
    }

    @Test("--roots-from 은 위치 인자 root 없이도 language-traversal 의 선언 선택이 된다")
    func parsesRootsFrom() throws {
        let fromFile = try ImpactCommand.parse(["--format", "language-traversal", "--roots-from", "roots.txt"])
        try fromFile.validate()
        #expect(fromFile.rootsFrom == "roots.txt")
        #expect(fromFile.symbols.isEmpty)
        let combined = try ImpactCommand.parse(["s:A", "--format", "language-traversal", "--roots-from", "-"])
        try combined.validate()
        #expect(combined.rootsFrom == "-")
        #expect(combined.symbols == ["s:A"])
    }

    @Test("--roots-from 은 language-traversal 전용이고 파일·since 선택과 섞지 않으며 비어 있을 수 없다")
    func rejectsRootsFromMisuse() {
        for arguments in [
            ["--roots-from", "roots.txt"],
            ["s:A", "--roots-from", "roots.txt"],
            ["--roots-from", "roots.txt", "--format", "json"],
            ["--roots-from", "roots.txt", "--file", "A.swift", "--format", "language-traversal"],
            ["--roots-from", "roots.txt", "--since", "HEAD", "--format", "language-traversal"],
            ["--roots-from", "", "--format", "language-traversal"],
            ["--roots-from", "  ", "--format", "language-traversal"],
        ] {
            do {
                let command = try ImpactCommand.parse(arguments)
                try command.validate()
                Issue.record("오류가 발생해야 한다: \(arguments)")
            } catch {
                #expect(!"\(error)".isEmpty)
            }
        }
    }

    @Test("language-traversal 과 섞을 수 없는 입력과 그 형식 전용 옵션의 오용을 거부한다")
    func rejectsLanguageTraversalMisuse() {
        for arguments in [
            ["--file", "A.swift", "--format", "language-traversal"],
            ["--since", "HEAD", "--format", "language-traversal"],
            ["s:A", "--format", "language-traversal", "--before", "before.json"],
            ["s:A", "--format", "language-traversal", "--runtime-contracts", "contracts.json"],
            ["s:A", "--format", "language-traversal", "--trace", "t.json", "--executable", "App"],
            ["s:A", "--format", "language-traversal", "--coredata-build-evidence", "e.json"],
            ["s:A", "--format", "language-traversal", "--limit", "100001"],
            ["s:A", "--format", "language-traversal", "--generated-at", "yesterday"],
            ["s:A", "--direction", "dependents"],
            ["s:A", "--format", "json", "--generated-at", "2026-01-01T00:00:00Z"],
            ["s:A", "--format", "json", "--limit", "10001"],
            ["s:A", "--revision", "abc"],
            ["s:A", "--format", "language-traversal", "--revision", ""],
            ["s:A", "--format", "language-traversal", "--revision", "abc\u{7}"],
            ["Missing\u{1}", "--format", "language-traversal"],
            ["Missing\u{85}", "--format", "language-traversal"],
            ["Missing\u{2028}", "--format", "language-traversal"],
            // 선언과 파일·since 를 함께 주면 선택 모드 검사가 먼저 거부한다(순회 문서가 파일을 조용히 버리지 않는다).
            ["s:A", "--file", "A.swift", "--format", "language-traversal"],
            ["s:A", "--since", "HEAD", "--format", "language-traversal"],
            ["s:A", "--format", "language-traversal", "--direction", "sideways"],
        ] {
            do {
                let command = try ImpactCommand.parse(arguments)
                try command.validate()
                Issue.record("오류가 발생해야 한다: \(arguments)")
            } catch {
                #expect(!"\(error)".isEmpty)
            }
        }
    }

    @Test("Core Data 빌드 근거는 현재 영향 분석에서만 선택하고 trace와 섞지 않는다")
    func parsesCoreDataBuildEvidence() throws {
        let command = try ImpactCommand.parse([
            "--file", "Store.xcdatamodel/contents",
            "--coredata-build-evidence", "coredata.json",
        ])
        try command.validate()
        #expect(command.coreDataBuildEvidence == "coredata.json")
        #expect(throws: (any Error).self) {
            let mixed = try ImpactCommand.parse([
                "Record", "--trace", "trace.json", "--executable", "App",
                "--coredata-build-evidence", "coredata.json",
            ])
            try mixed.validate()
        }
    }

    @Test("파일 선택을 반복하고 git 기준점을 선택한다")
    func parsesFileAndSinceSelectors() throws {
        let fileCommand = try ImpactCommand.parse([
            "--file", "Sources/App.swift", "--file", "Sources/Feature.swift",
            "--format", "json", "--depth", "8", "--limit", "1000",
        ])
        try fileCommand.validate()
        #expect(fileCommand.files == ["Sources/App.swift", "Sources/Feature.swift"])
        #expect(fileCommand.format == .json)
        #expect(fileCommand.depth == 8)
        #expect(fileCommand.limit == 1000)

        let sinceCommand = try ImpactCommand.parse(["--since", "origin/main"])
        try sinceCommand.validate()
        #expect(sinceCommand.options.since == "origin/main")
    }

    @Test("선택 모드를 비우거나 둘 이상 고르면 거부한다")
    func rejectsMissingOrMixedSelectors() {
        for arguments in [
            [],
            ["HomeView", "--file", "Sources/App.swift"],
            ["--file", "Sources/App.swift", "--since", "HEAD"],
            ["HomeView", "--since", "HEAD"],
            ["--since", ""],
            ["--file", ""],
        ] {
            do {
                let command = try ImpactCommand.parse(arguments)
                try command.validate()
                Issue.record("오류가 발생해야 한다: \(arguments)")
            } catch {
                #expect(!"\(error)".isEmpty)
            }
        }
    }

    @Test("깊이와 결과 수 제한은 계약 범위 안에서만 허용한다")
    func rejectsOutOfRangeLimits() {
        for arguments in [
            ["HomeView", "--depth", "0"],
            ["HomeView", "--depth", "129"],
            ["HomeView", "--limit", "0"],
            ["HomeView", "--limit", "10001"],
        ] {
            do {
                let command = try ImpactCommand.parse(arguments)
                try command.validate()
                Issue.record("오류가 발생해야 한다: \(arguments)")
            } catch {
                #expect(!"\(error)".isEmpty)
            }
        }
    }

    @Test("사실 보고서에 의미 없는 전역 옵션을 거부한다")
    func rejectsIgnoredGlobalOptions() {
        for arguments in [
            ["HomeView", "--level", "symbol"],
            ["HomeView", "--report-format", "json"],
            ["HomeView", "--strict"],
        ] {
            do {
                let command = try ImpactCommand.parse(arguments)
                try command.validate()
                Issue.record("오류가 발생해야 한다: \(arguments)")
            } catch {
                #expect(!"\(error)".isEmpty)
            }
        }
    }
}
