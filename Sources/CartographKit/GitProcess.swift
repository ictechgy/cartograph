import Darwin
import Foundation

/// git 하나를 실행해 두 출력을 함께 비우고, 시한이나 출력 상한을 넘기면 멈춘다.
///
/// CLI 의 `--since` 조회와 Kit 의 소스 선택이 함께 쓰는 유일한 git 실행기다. 실행기가 계층마다 따로 있을 때는
/// 격리 목록이 서로 달라졌다 — 한쪽에는 출력 상한이, 다른 쪽에는 강제 종료가 없었고, 둘 다 표준 입력을 물려줬다.
///
/// 표준 출력을 끝까지 읽은 뒤 표준 오류를 읽으면, git 이 표준 출력을 닫기 전에 오류 파이프(약 64 KiB)를
/// 채우는 순간 서로를 기다린다. 읽을 수 없는 디렉터리가 많은 저장소의 `ls-files --others` 가 실제로 그랬고,
/// `--since` 를 쓰는 CI 작업은 오류 없이 작업 제한 시간까지 멈췄다.
package struct GitProcess {
    /// 끝난 git 의 종료 코드와 양쪽 출력. 종료 코드 해석은 호출자가 한다.
    package struct Result {
        package let status: Int32
        /// 신호로 끝났는지. 이때 `status` 는 종료 코드가 아니라 신호 번호다.
        package let wasSignaled: Bool
        package let standardOutput: Data
        /// 진단용이라 앞의 `maximumRetainedErrorBytes` 까지만 담는다. 나머지도 끝까지 읽어 버린다.
        package let standardError: Data
    }

    /// git 이 결과를 내지 못한 이유.
    package enum Failure: Error, Equatable {
        case notStarted(reason: String)
        case timedOut(seconds: Double)
        case unreadableOutput(errno: Int32)
        /// 표준 출력이 상한을 넘었다. 잘린 목록을 온전한 결과처럼 돌려주지 않는다.
        case outputExceeded(maximumBytes: Int)
    }

    /// 큰 저장소의 차가운 작업 트리 비교도 넉넉히 끝나는 시간. 멈춘 git 을 끝없이 기다리지 않는 것이 목적이다.
    package static let defaultTimeoutSeconds: Double = 300
    /// 표준 출력 상한의 기본값. 수십만 경로의 목록과 `-U0` patch 는 넉넉히 담고, 끝없이 쓰는 git 이 메모리를
    /// 다 쓰기 전에 멈춘다.
    package static let defaultMaximumOutputBytes = 256 * 1024 * 1024
    /// 보관하는 표준 오류의 양. git 이 말한 이유를 전하기에 충분하다.
    package static let maximumRetainedErrorBytes = 1024 * 1024
    /// 종료를 요청한 뒤 강제로 끝내기까지 기다리는 시간. git 은 이 사이에 임시 파일을 치운다.
    private static let terminationGraceSeconds: Double = 2

    package var executablePath = "/usr/bin/git"
    package let arguments: [String]
    package let environment: [String: String]
    package var timeoutSeconds = Self.defaultTimeoutSeconds
    package var maximumOutputBytes = Self.defaultMaximumOutputBytes

    package init(
        executablePath: String = "/usr/bin/git", arguments: [String], environment: [String: String],
        timeoutSeconds: Double = Self.defaultTimeoutSeconds,
        maximumOutputBytes: Int = Self.defaultMaximumOutputBytes
    ) {
        self.executablePath = executablePath
        self.arguments = arguments
        self.environment = environment
        self.timeoutSeconds = timeoutSeconds
        self.maximumOutputBytes = maximumOutputBytes
    }

    /// 분석용 git 의 환경. 물려받은 `GIT_*` 를 모두 지우고 원격 접근 차단만 더한다.
    ///
    /// `GIT_DIR`·`GIT_WORK_TREE`·`GIT_INDEX_FILE` 은 `-C` 보다 우선한다. git 훅이나 `git rebase --exec` 안에서
    /// 실행하면 이 값들이 이미 있어, 그대로 넘기면 분석 대상이 아닌 저장소를 본다. `GIT_CONFIG_*` 는 호출자의
    /// 무력화 인자를 되돌릴 수 있다.
    ///
    /// partial clone 은 빠진 객체를 promisor 원격에서 그때그때 받아 온다(lazy fetch). 그 fetch 는 분석 대상
    /// 저장소 설정이 고른 원격 명령(`remote.<이름>.uploadpack`, `core.sshCommand`, `ext::` URL 등)을 실행한다.
    /// `GIT_NO_LAZY_FETCH=1` 은 git 2.45 와 2024년 5월 보안 릴리스(2.39.4 등)부터 그 fetch 를 거부한다.
    /// 그보다 오래된 git 은 이 변수를 모른 채 무시하므로, 허용할 프로토콜이 하나도 없다는 뜻의 빈
    /// `GIT_ALLOW_PROTOCOL` 을 함께 준다.
    package static func isolatedEnvironment(
        inheriting inherited: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String: String] {
        var environment = inherited.filter { !$0.key.hasPrefix("GIT_") }
        environment["GIT_NO_LAZY_FETCH"] = "1"
        environment["GIT_ALLOW_PROTOCOL"] = ""
        return environment
    }

    package func run() throws -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        process.environment = environment
        let output = Pipe()
        let errors = Pipe()
        // 정하지 않으면 부모의 표준 입력을 물려준다. 저장소 설정이 `/dev/stdin` 을 읽게 하면
        // (`include.path`, `core.excludesFile`) git 은 터미널 입력을 기다리며 멈추고, `cartograph mcp` 에서는
        // 클라이언트가 보낸 JSON-RPC 바이트를 가져간다.
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = errors
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        do {
            try process.run()
        } catch {
            throw Failure.notStarted(reason: "\(error)")
        }

        let deadline = DispatchTime.now() + timeoutSeconds
        var streams = [
            Stream(descriptor: output.fileHandleForReading.fileDescriptor, limit: .failing(maximumOutputBytes)),
            Stream(descriptor: errors.fileHandleForReading.fileDescriptor,
                limit: .discarding(Self.maximumRetainedErrorBytes)),
        ]
        do {
            // 출력을 닫고도 끝나지 않는 프로세스까지 같은 시한으로 센다.
            guard try Self.drain(&streams, until: deadline), exited.wait(timeout: deadline) == .success else {
                throw Failure.timedOut(seconds: timeoutSeconds)
            }
        } catch {
            // 읽는 쪽을 먼저 닫는다. 파이프가 가득 차 쓰기에서 멈춘 자식은 닫힌 파이프에 쓰다 끝나고,
            // 파이프를 물려받은 손자가 남아도 이쪽은 더 기다리지 않는다.
            try? output.fileHandleForReading.close()
            try? errors.fileHandleForReading.close()
            Self.stop(process, exited: exited)
            throw error
        }
        return Result(status: process.terminationStatus, wasSignaled: process.terminationReason == .uncaughtSignal,
            standardOutput: streams[0].data, standardError: streams[1].data)
    }

    /// 한 파이프에서 보관할 양과 그것을 넘었을 때 할 일.
    private enum Limit {
        /// 넘으면 실행 전체가 실패한다.
        case failing(Int)
        /// 넘는 부분은 읽고 버린다.
        case discarding(Int)
    }

    /// 읽는 중인 파이프 하나.
    private struct Stream {
        let descriptor: Int32
        let limit: Limit
        var data = Data()
        var isOpen = true

        /// 방금 읽은 바이트를 상한 안에서 보관한다.
        mutating func append(_ bytes: ArraySlice<UInt8>) throws {
            switch limit {
            case let .failing(maximum):
                guard bytes.count <= maximum - data.count else { throw Failure.outputExceeded(maximumBytes: maximum) }
                data.append(contentsOf: bytes)
            case let .discarding(maximum):
                data.append(contentsOf: bytes.prefix(max(0, maximum - data.count)))
            }
        }
    }

    /// 먼저 준비된 쪽부터 읽어 모든 파이프를 끝까지 비운다. 시한을 넘기면 거짓이다.
    private static func drain(_ streams: inout [Stream], until deadline: DispatchTime) throws -> Bool {
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while streams.contains(where: \.isOpen) {
            let now = DispatchTime.now()
            guard now < deadline else { return false }
            let remaining = (deadline.uptimeNanoseconds - now.uptimeNanoseconds) / 1_000_000 + 1
            // 음수 디스크립터는 poll 이 건너뛴다.
            var polled = streams.map { pollfd(fd: $0.isOpen ? $0.descriptor : -1, events: Int16(POLLIN), revents: 0) }
            guard poll(&polled, nfds_t(polled.count), Int32(min(remaining, 60_000))) >= 0 else {
                if errno == EINTR { continue }
                throw Failure.unreadableOutput(errno: errno)
            }
            for index in streams.indices where polled[index].revents != 0 {
                let count = read(streams[index].descriptor, &buffer, buffer.count)
                if count > 0 {
                    try streams[index].append(buffer.prefix(count))
                } else if count == 0 {
                    streams[index].isOpen = false
                } else if errno != EINTR {
                    throw Failure.unreadableOutput(errno: errno)
                }
            }
        }
        return true
    }

    /// 시한이나 상한을 넘긴 프로세스를 남겨 두지 않는다.
    private static func stop(_ process: Process, exited: DispatchSemaphore) {
        guard process.isRunning else { return }
        process.terminate()
        guard exited.wait(timeout: .now() + terminationGraceSeconds) == .timedOut, process.isRunning else { return }
        kill(process.processIdentifier, SIGKILL)
        _ = exited.wait(timeout: .now() + terminationGraceSeconds)
    }
}
