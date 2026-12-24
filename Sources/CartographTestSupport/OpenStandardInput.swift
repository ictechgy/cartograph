import Darwin
import Foundation

/// 테스트 프로세스의 표준 입력을 "열려 있지만 아무것도 오지 않는" 파이프로 잠시 바꾼다.
///
/// 표준 입력을 물려받은 자식이 그것을 읽으면 끝나지 않는 상황 — 터미널 앞의 CLI, 요청을 기다리는 MCP 서버 — 을
/// 만든다. `swift test` 의 표준 입력은 실행 환경마다 달라(`/dev/null` 일 수도 있다) 그대로 두면 테스트가
/// 아무것도 확인하지 못한 채 통과한다.
public enum OpenStandardInput {
    private static let lock = NSLock()

    /// 표준 입력이 열린 파이프인 동안 `body` 를 실행한다. 끝나면 원래 표준 입력으로 되돌린다.
    public static func hold<Result>(_ body: () throws -> Result) rethrows -> Result {
        lock.lock()
        defer { lock.unlock() }
        var ends: [Int32] = [0, 0]
        let saved = dup(STDIN_FILENO)
        guard saved >= 0, pipe(&ends) == 0 else {
            preconditionFailure("could not replace standard input (errno \(errno))")
        }
        dup2(ends[0], STDIN_FILENO)
        close(ends[0])
        defer {
            dup2(saved, STDIN_FILENO)
            close(saved)
            // 쓰는 쪽은 끝까지 열어 둔다. 먼저 닫으면 읽는 쪽이 EOF 를 받아 멈추지 않는다.
            close(ends[1])
        }
        return try body()
    }
}
