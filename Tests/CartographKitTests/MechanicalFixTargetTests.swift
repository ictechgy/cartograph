import CartographCore
import CartographTestSupport
@testable import CartographKit
import Foundation
import Testing

/// 링크와 권한은 메모리 파일 시스템이 모델링하지 않아 실제 임시 디렉터리로 확인한다.
@Suite("기계적 수정이 쓰는 파일의 경계")
struct MechanicalFixTargetTests {
    private static let source = """
        import Combine

        func caller(retry: Int) -> Int {
            return 1
        }
        """
    private static let fixed = """

        func caller(retry _: Int) -> Int {
            return 1
        }
        """

    /// 실제 경로로 푼 임시 루트 아래에 `project` 와 `outside` 를 만든다.
    private func fixture(_ body: (_ project: String, _ outside: String) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("fix-target-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["project/Sources", "project/Shared", "outside"] {
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let physical = try LocalFileSystem().realPath(at: root.path)
        try body(physical + "/project", physical + "/outside")
    }

    private func write(_ path: String, mode: Int = 0o644) throws {
        try Data(Self.source.utf8).write(to: URL(fileURLWithPath: path))
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: path)
    }

    private func text(_ path: String) throws -> String { try String(contentsOfFile: path, encoding: .utf8) }

    private func isLink(_ path: String) throws -> Bool {
        try FileManager.default.attributesOfItem(atPath: path)[.type] as? FileAttributeType == .typeSymbolicLink
    }

    /// 인덱스가 `sourcePath` 에 미사용 import 와 파라미터를 적은 프로젝트의 `fix`.
    private func fix(
        project: String, sourcePath: String, apply: Bool, afterAnalysis: (@Sendable () -> Void)? = nil
    ) throws -> MechanicalFixDocument {
        var builder = SnapshotBuilder(path: sourcePath)
        builder.symbol("App", kind: .structType, attributes: [.entryPoint])
        builder.symbol("caller", name: "caller()", kind: .function, path: sourcePath, line: 3, column: 6)
        builder.reference(from: "App", to: "caller", kind: .call, path: sourcePath)
        builder.parameter("param", name: "retry", functionUSR: "caller", path: sourcePath,
            line: 3, column: 13, isReferenced: false)
        builder.fileModuleUsage(path: sourcePath, owningModule: "App")
        var configuration = CartographConfiguration.default
        configuration.projectPath = project
        var environment = CartographEnvironment(
            fileSystem: LocalFileSystem(), indexProviderOverride: StaticIndexProvider(builder.build()),
            usesSyntaxCache: false)
        if let afterAnalysis {
            environment.queryPhaseObserver = { phase, _ in if phase == .syntaxContext { afterAnalysis() } }
        }
        let outcome = try CartographService(configuration: configuration, environment: environment)
            .mechanicalFixes(apply: apply, format: "json")
        return try JSONDecoder().decode(MechanicalFixDocument.self, from: Data(outcome.output.utf8))
    }

    @Test("프로젝트 안의 일반 파일은 고치고 원래 권한을 그대로 둔다", arguments: [0o751, 0o600])
    func appliesToRegularProjectFileKeepingItsMode(mode: Int) throws {
        try fixture { project, _ in
            let path = project + "/Sources/A.swift"
            try write(path, mode: mode)
            let document = try fix(project: project, sourcePath: path, apply: true)
            #expect(document.applied)
            #expect(document.editCount == 2)
            #expect(document.skipped.isEmpty)
            #expect(try text(path) == Self.fixed)
            #expect(try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int == mode)
        }
    }

    @Test("링크 철자로 색인된 소스는 링크를 일반 파일로 바꾸지 않고 건너뛴다", arguments: [false, true])
    func skipsSymbolicLinkWithoutReplacingIt(apply: Bool) throws {
        // 원자적 쓰기는 임시 파일을 rename 하므로 링크 자리에 고친 사본이 생기고 원본은 그대로 남는다.
        try fixture { project, _ in
            let original = project + "/Shared/A.swift"
            let link = project + "/Sources/A.swift"
            try write(original)
            try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: original)
            let document = try fix(project: project, sourcePath: link, apply: apply)
            #expect(document.editCount == 0)
            #expect(document.skipped.map(\.reason) == ["notRegularFile", "notRegularFile"])
            #expect(try isLink(link))
            #expect(try text(original) == Self.source)
        }
    }

    @Test("프로젝트 밖의 파일은 실제 경로로 색인됐든 링크 철자로 색인됐든 고치지 않는다", arguments: [false, true])
    func skipsFilesOutsideTheProject(indexedByLinkSpelling: Bool) throws {
        // 인덱스 리더는 `Sources/Link.swift -> /outside/Target.swift` 를 밖의 실제 경로로 적는다.
        try fixture { project, outside in
            let target = outside + "/Target.swift"
            let link = project + "/Sources/Link.swift"
            try write(target, mode: 0o600)
            try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: target)
            let document = try fix(project: project, sourcePath: indexedByLinkSpelling ? link : target, apply: true)
            #expect(document.editCount == 0)
            #expect(document.skipped.map(\.reason) == ["outsideProject", "outsideProject"])
            #expect(try text(target) == Self.source)
            #expect(try isLink(link))
            #expect(try FileManager.default.attributesOfItem(atPath: target)[.posixPermissions] as? Int == 0o600)
        }
    }

    @Test("분석한 뒤 같은 내용의 링크로 바뀐 파일에도 쓰지 않는다")
    func skipsFileReplacedByLinkAfterAnalysis() throws {
        // 내용만 다시 읽어 견주면 통과한다. 링크로 바뀐 자리에 쓰면 그 링크가 사라진다.
        try fixture { project, _ in
            let path = project + "/Sources/A.swift"
            let moved = project + "/Shared/A.swift"
            try write(path)
            let document = try fix(project: project, sourcePath: path, apply: true) {
                try? FileManager.default.moveItem(atPath: path, toPath: moved)
                try? FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: moved)
            }
            #expect(document.editCount == 0)
            #expect(document.skipped.map(\.reason) == ["notRegularFile", "notRegularFile"])
            #expect(try isLink(path))
            #expect(try text(moved) == Self.source)
        }
    }

    @Test("판정은 링크를 거친 철자·일반 파일이 아닌 것·프로젝트 밖을 가른다")
    func resolveClassifiesTargets() throws {
        try fixture { project, outside in
            let fileSystem = LocalFileSystem()
            func rejection(_ path: String) -> MechanicalFixTarget.Rejection? {
                guard case let .failure(rejection) = MechanicalFixTarget.resolve(
                    path: path, project: project, fileSystem: fileSystem) else { return nil }
                return rejection
            }
            try write(project + "/Shared/A.swift")
            try write(outside + "/B.swift")
            try FileManager.default.createSymbolicLink(
                atPath: project + "/Linked", withDestinationPath: project + "/Shared")
            try FileManager.default.createSymbolicLink(atPath: project + "/Out", withDestinationPath: outside)

            #expect(rejection(project + "/Shared/A.swift") == nil)
            // 조상 디렉터리가 링크여도 같은 파일을 두 철자로 고치지 않는다.
            #expect(rejection(project + "/Linked/A.swift") == .notRegularFile)
            #expect(rejection(project + "/Shared") == .notRegularFile)
            #expect(rejection(project + "/Out/B.swift") == .outsideProject)
            #expect(rejection(outside + "/B.swift") == .outsideProject)
            // 이름만 프로젝트로 시작하는 형제 디렉터리는 프로젝트가 아니다.
            #expect(rejection(project + "-copy/A.swift") != nil)
            #expect(rejection(project + "/Shared/Missing.swift") == .changed)
        }
    }

    @Test("파일 상태를 주지 않는 메모리 파일 시스템에서도 프로젝트 경계는 지킨다")
    func resolveKeepsTheBoundaryWithoutStamps() throws {
        let fileSystem = InMemoryFileSystem(files: ["/p/A.swift": "", "/q/B.swift": ""])
        let inside = try MechanicalFixTarget.resolve(path: "/p/A.swift", project: "/p", fileSystem: fileSystem).get()
        #expect(inside.stamp == nil)
        #expect(inside.holds(Data(), in: fileSystem))
        try inside.write(Data("x".utf8), to: fileSystem)
        #expect(fileSystem.text(at: "/p/A.swift") == "x")
        #expect(!inside.holds(Data(), in: fileSystem))
        #expect(throws: MechanicalFixTarget.Rejection.outsideProject) {
            try MechanicalFixTarget.resolve(path: "/q/B.swift", project: "/p", fileSystem: fileSystem).get()
        }
    }
}
