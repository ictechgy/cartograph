import CartographCore
import Foundation

/// 테스트용 메모리 파일 시스템.
///
/// 경로 문자열을 그대로 키로 쓰며, 디렉터리는 "어떤 파일의 접두사인 경로"로 유추한다.
/// 실제 파일 시스템의 모든 의미를 흉내 내지 않고, 도구가 실제로 쓰는 연산만 지원한다.
public final class InMemoryFileSystem: FileSystem, @unchecked Sendable {
    private let lock = NSLock()
    private var files: [String: Data] = [:]
    private var readErrors: [String: CocoaError.Code] = [:]
    private var savesAfterNextRead: [String: Data] = [:]
    public let currentDirectoryPath: String

    /// 메모리 파일 시스템은 링크를 모델링하지 않으며 절대 경로를 키로 사용한다.
    /// 존재 여부·점 경로 정규화도 모델링하지 않는다. 실제 경로 실패 검증에는 LocalFileSystem을 쓴다.
    public func realPath(at path: String) throws -> String {
        path.hasPrefix("/") ? path : currentDirectoryPath + "/" + path
    }

    public init(currentDirectoryPath: String = "/project", files: [String: String] = [:]) {
        self.currentDirectoryPath = currentDirectoryPath
        for (path, contents) in files {
            self.files[path] = Data(contents.utf8)
        }
    }

    /// 기록된 파일 목록(정렬됨). 출력 검증에 쓴다.
    public var writtenPaths: [String] {
        lock.withLock { files.keys.sorted() }
    }

    /// 파일 내용을 문자열로 꺼낸다.
    public func text(at path: String) -> String? {
        lock.withLock { files[path].map { String(decoding: $0, as: UTF8.self) } }
    }

    public func fileExists(at path: String) -> Bool {
        lock.withLock { files[path] != nil }
    }

    public func directoryExists(at path: String) -> Bool {
        let prefix = path.hasSuffix("/") ? path : path + "/"
        return lock.withLock { files.keys.contains { $0.hasPrefix(prefix) } }
    }

    public func readData(at path: String) throws -> Data {
        try lock.withLock {
            if let code = readErrors[path] { throw CocoaError(code) }
            guard let data = files[path] else { throw CocoaError(.fileNoSuchFile) }
            if let saved = savesAfterNextRead.removeValue(forKey: path) { files[path] = saved }
            return data
        }
    }

    /// 다음 읽기가 끝나자마자 이 내용으로 저장한다. 읽기와 쓰기 사이에 편집기가 저장하는 경쟁을 시간에 기대지 않고
    /// 재현한다.
    public func saveAfterNextRead(of path: String, contents: String) {
        lock.withLock { savesAfterNextRead[path] = Data(contents.utf8) }
    }

    /// 파일의 존재와 독립적으로 읽기 실패를 주입해 권한 오류를 삭제로 오인하는 경로를 검증한다.
    public func setReadError(_ code: CocoaError.Code?, for path: String) {
        lock.withLock { readErrors[path] = code }
    }

    public func write(_ data: Data, to path: String) throws {
        lock.withLock { files[path] = data }
    }

    public func removeItem(at path: String) throws {
        try lock.withLock {
            let prefix = path + "/"
            let children = files.keys.filter { $0.hasPrefix(prefix) }
            guard files.removeValue(forKey: path) != nil || !children.isEmpty else {
                throw CocoaError(.fileNoSuchFile)
            }
            for child in children { files.removeValue(forKey: child) }
        }
    }

    /// 테스트에서 지정할 수 있는 경로별 수정 시각.
    ///
    /// 저장소 전체가 잠금 뒤에 있어야 하므로 외부에서는 메서드로만 설정한다.
    private var modificationDates: [String: Date] = [:]

    public func setModificationDate(_ date: Date, for path: String) {
        lock.withLock { modificationDates[path] = date }
    }

    public func modificationDate(at path: String) -> Date? {
        lock.withLock { modificationDates[path] }
    }

    public func contentsOfDirectory(at path: String) throws -> [String] {
        let prefix = path.hasSuffix("/") ? path : path + "/"
        return lock.withLock {
            var entries: Set<String> = []
            for filePath in files.keys where filePath.hasPrefix(prefix) {
                let remainder = filePath.dropFirst(prefix.count)
                guard let firstComponent = remainder.split(separator: "/").first else { continue }
                entries.insert(prefix + firstComponent)
            }
            return entries.sorted()
        }
    }

    /// 제한 없는 배열 API를 경유하지 않아 소비자 상한 검사를 실제로 검증한다.
    public func directoryEntries(at path: String, maximumEntries: Int) throws -> [DirectoryEntry] {
        let prefix = path.hasSuffix("/") ? path : path + "/"
        return try lock.withLock {
            guard maximumEntries >= 0 else { throw CocoaError(.fileReadUnknown) }
            var entries: [String: DirectoryEntry] = [:]
            for filePath in files.keys where filePath.hasPrefix(prefix) {
                let remainder = filePath.dropFirst(prefix.count)
                guard let first = remainder.split(separator: "/").first else { continue }
                let child = prefix + first
                if entries[child] == nil {
                    guard entries.count < maximumEntries else { throw CocoaError(.fileReadTooLarge) }
                    entries[child] = .init(path: child, isDirectory: child != filePath,
                        isRegularFile: child == filePath, isSymbolicLink: false)
                }
            }
            return entries.values.sorted { $0.path < $1.path }
        }
    }
}
