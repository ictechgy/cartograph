import Darwin
import Foundation

/// git 하나를 실행해 두 출력을 함께 비우고, 시한 안에 끝나지 않으면 멈춘다.
///
/// 표준 출력을 끝까지 읽은 뒤 표준 오류를 읽으면, git 이 표준 출력을 닫기 전에 오류 파이프(약 64 KiB)를
/// 채우는 순간 서로를 기다린다. 읽을 수 없는 디렉터리가 많은 저장소의 `ls-files --others` 가 실제로 그랬고,
/// `--since` 를 쓰는 CI 작업은 오류 없이 작업 제한 시간까지 멈췄다.
struct GitProcess {
    /// 끝난 git 의 종료 코드와 양쪽 출력. 종료 코드 해석은 호출자가 한다.
    struct Result {
        let status: Int32
        let standardOutput: Data
        let standardError: Data
    }

    /// git 이 결과를 내지 못한 이유.
    enum Failure: Error, Equatable {
        case notStarted(reason: String)
        case timedOut(seconds: Double)
        case unreadableOutput(errno: Int32)
    }

    /// 큰 저장소의 차가운 작업 트리 비교도 넉넉히 끝나는 시간. 멈춘 git 을 끝없이 기다리지 않는 것이 목적이다.
    static let defaultTimeoutSeconds: Double = 300
    /// 종료를 요청한 뒤 강제로 끝내기까지 기다리는 시간. git 은 이 사이에 임시 파일을 치운다.
    private static let terminationGraceSeconds: Double = 2

    var executablePath = "/usr/bin/git"
    let arguments: [String]
    let environment: [String: String]
    var timeoutSeconds = Self.defaultTimeoutSeconds

    func run() throws -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        process.environment = environment
        let output = Pipe()
        let errors = Pipe()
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
        var streams = [output, errors].map { Stream(descriptor: $0.fileHandleForReading.fileDescriptor) }
        do {
            // 출력을 닫고도 끝나지 않는 프로세스까지 같은 시한으로 센다.
            guard try Self.drain(&streams, until: deadline), exited.wait(timeout: deadline) == .success else {
                throw Failure.timedOut(seconds: timeoutSeconds)
            }
        } catch {
            Self.stop(process, exited: exited)
            throw error
        }
        return Result(status: process.terminationStatus, standardOutput: streams[0].data,
            standardError: streams[1].data)
    }

    /// 읽는 중인 파이프 하나.
    private struct Stream {
        let descriptor: Int32
        var data = Data()
        var isOpen = true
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
                    streams[index].data.append(contentsOf: buffer.prefix(count))
                } else if count == 0 {
                    streams[index].isOpen = false
                } else if errno != EINTR {
                    throw Failure.unreadableOutput(errno: errno)
                }
            }
        }
        return true
    }

    /// 시한을 넘긴 프로세스를 남겨 두지 않는다.
    private static func stop(_ process: Process, exited: DispatchSemaphore) {
        guard process.isRunning else { return }
        process.terminate()
        guard exited.wait(timeout: .now() + terminationGraceSeconds) == .timedOut, process.isRunning else { return }
        kill(process.processIdentifier, SIGKILL)
        _ = exited.wait(timeout: .now() + terminationGraceSeconds)
    }
}
