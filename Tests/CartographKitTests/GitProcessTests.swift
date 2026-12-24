@testable import CartographKit
import CartographTestSupport
import Foundation
import Testing

/// 파이프와 프로세스 종료는 가짜로 흉내 낼 수 없어 실제 자식 프로세스로 확인한다.
@Suite("git 프로세스 실행")
struct GitProcessTests {
    private func shell(_ script: String, timeoutSeconds: Double = 30) -> GitProcess {
        GitProcess(executablePath: "/bin/sh", arguments: ["-c", script], environment: [:],
            timeoutSeconds: timeoutSeconds)
    }

    @Test("표준 오류가 파이프 용량을 넘어도 멈추지 않고 두 출력을 모두 돌려준다")
    func drainsLargeStandardErrorBesideSmallOutput() throws {
        // 파이프는 약 64 KiB 에서 막힌다. 표준 출력을 먼저 끝까지 읽으면 자식은 오류를 쓰다 멈추고,
        // 이쪽은 닫히지 않는 표준 출력을 기다린다.
        let result = try shell(
            "/usr/bin/yes warning | /usr/bin/head -c 1048576 >&2; printf done; exit 3").run()
        #expect(result.status == 3)
        #expect(result.standardError.count == 1_048_576)
        #expect(String(decoding: result.standardOutput, as: UTF8.self) == "done")
    }

    @Test("두 출력이 함께 커도 바이트를 잃지 않는다")
    func drainsBothLargeStreams() throws {
        let result = try shell(
            "/usr/bin/yes a | /usr/bin/head -c 700000 & /usr/bin/yes b | /usr/bin/head -c 900000 >&2; wait").run()
        #expect(result.status == 0)
        #expect(result.standardOutput.count == 700_000)
        #expect(result.standardError.count == 900_000)
    }

    @Test("시한을 넘기면 프로세스를 끝내고 시간 초과로 실패한다", arguments: [
        "sleep 30",
        // 출력을 닫고도 끝나지 않는다. 파이프만 보고 끝났다고 여기면 종료를 끝없이 기다린다.
        "exec >&- 2>&-; exec sleep 30",
        // 종료 요청을 무시한다.
        "trap '' TERM; while :; do :; done",
    ])
    func stopsProcessesThatOutliveTheDeadline(script: String) throws {
        let started = Date()
        #expect(throws: GitProcess.Failure.timedOut(seconds: 0.3)) {
            try shell(script, timeoutSeconds: 0.3).run()
        }
        #expect(Date().timeIntervalSince(started) < 15)
    }

    @Test("실행할 수 없는 명령은 시작 실패로 알린다")
    func reportsLaunchFailure() {
        let missing = GitProcess(executablePath: "/nonexistent/git", arguments: [], environment: [:])
        #expect { try missing.run() } throws: { error in
            guard case .notStarted = error as? GitProcess.Failure else { return false }
            return true
        }
    }

    @Test("자식은 부모의 표준 입력을 물려받지 않는다")
    func childDoesNotInheritStandardInput() throws {
        // 표준 입력을 읽는 자식은 물려받은 파이프가 닫힐 때까지 끝나지 않는다. 빈 입력을 받으면 곧바로 끝난다.
        let started = Date()
        let result = try OpenStandardInput.hold { try shell("/bin/cat; printf done", timeoutSeconds: 5).run() }
        #expect(result.status == 0)
        #expect(String(decoding: result.standardOutput, as: UTF8.self) == "done")
        #expect(Date().timeIntervalSince(started) < 4)
    }

    @Test("저장소 설정이 /dev/stdin 을 읽게 해도 열린 표준 입력을 기다리지 않는다")
    func repositoryConfigReadingStandardInputDoesNotHang() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cartograph-stdin-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func git(_ arguments: [String]) throws -> GitProcess.Result {
            try GitProcess(arguments: ["-C", root.path] + arguments, environment: GitProcess.isolatedEnvironment(),
                timeoutSeconds: 10).run()
        }
        #expect(try git(["init", "-q", "."]).status == 0)
        let config = root.appendingPathComponent(".git/config")
        try (String(contentsOf: config, encoding: .utf8) + "[include]\n\tpath = /dev/stdin\n")
            .write(to: config, atomically: true, encoding: .utf8)

        let started = Date()
        let result = try OpenStandardInput.hold { try git(["config", "--list", "--includes"]) }
        #expect(result.status == 0)
        #expect(String(decoding: result.standardOutput, as: UTF8.self).contains("include.path=/dev/stdin"))
        #expect(Date().timeIntervalSince(started) < 8)
    }

    @Test("표준 출력이 상한을 넘으면 잘린 결과 대신 실패하고 프로세스를 끝낸다", arguments: [
        "/usr/bin/yes line",
        // 종료 요청을 무시해도 읽는 쪽을 닫고 강제로 끝낸다.
        "trap '' TERM; /usr/bin/yes line",
    ])
    func failsWhenStandardOutputExceedsTheLimit(script: String) throws {
        let started = Date()
        let limited = GitProcess(executablePath: "/bin/sh", arguments: ["-c", script], environment: [:],
            timeoutSeconds: 30, maximumOutputBytes: 100_000)
        #expect(throws: GitProcess.Failure.outputExceeded(maximumBytes: 100_000)) { try limited.run() }
        #expect(Date().timeIntervalSince(started) < 15)
    }

    @Test("상한과 같은 크기의 표준 출력은 그대로 돌려준다")
    func acceptsStandardOutputAtTheLimit() throws {
        let limited = GitProcess(executablePath: "/bin/sh",
            arguments: ["-c", "/usr/bin/yes a | /usr/bin/head -c 100000"], environment: [:],
            maximumOutputBytes: 100_000)
        #expect(try limited.run().standardOutput.count == 100_000)
    }

    @Test("표준 오류는 진단에 쓸 앞부분만 보관하고 나머지도 끝까지 비운다")
    func keepsOnlyTheHeadOfStandardError() throws {
        let result = try shell(
            "/usr/bin/yes warning | /usr/bin/head -c 3000000 >&2; printf done").run()
        #expect(result.status == 0)
        #expect(result.standardError.count == GitProcess.maximumRetainedErrorBytes)
        #expect(String(decoding: result.standardOutput, as: UTF8.self) == "done")
    }

    @Test("신호로 끝난 프로세스는 종료 코드와 구분해 알린다")
    func reportsSignalTermination() throws {
        #expect(try shell("kill -KILL $$").run().wasSignaled)
        #expect(try !shell("exit 9").run().wasSignaled)
    }
}
