@testable import cartograph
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
}
