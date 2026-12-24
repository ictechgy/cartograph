import CartographCore
import CartographSyntax
import Foundation

/// `fix` 가 써도 되는 파일 하나 — 프로젝트 안에 있고, 링크를 거치지 않으며, 일반 파일이다.
///
/// 검증을 고른 실행(`MechanicalFixTransaction`)과 기본 `fix --apply` 가 같은 판정을 쓴다. 판정이 검증 경로에만
/// 있을 때 기본 경로는 인덱스가 준 경로에 곧바로 썼다. 프로젝트 안의 파일 링크가 밖을 가리키면 인덱스는 밖의
/// 실제 경로를 적으므로 그 파일이 고쳐졌고, 링크 철자로 들어온 경로는 원자적 쓰기(임시 파일 뒤 rename)가 링크를
/// 일반 파일로 바꿔 원본과 조용히 갈라졌다.
package struct MechanicalFixTarget {
    /// 쓰지 않는 이유.
    package enum Rejection: Error, Equatable {
        /// 프로젝트 루트 밖이거나, 링크를 풀면 밖이다.
        case outsideProject
        /// 경로에 링크가 끼어 있거나 일반 파일이 아니다.
        case notRegularFile
        /// 판정하는 사이에 사라졌다.
        case changed

        /// 계획 문서의 `skipped[].reason`.
        var skipReason: MechanicalFixSkipReason {
            switch self {
            case .outsideProject: .outsideProject
            case .notRegularFile: .notRegularFile
            case .changed: .sourceChanged
            }
        }
    }

    package let path: String
    /// 판정할 때의 파일 상태. 파일 상태를 주지 않는 메모리 파일 시스템에서는 nil 이다.
    package let stamp: FileFingerprintStamp?

    /// `path` 가 `project`(실제 경로로 푼 프로젝트 루트) 안의 링크 아닌 일반 파일인지 본다.
    package static func resolve(
        path: String, project: String, fileSystem: any FileSystem
    ) -> Result<MechanicalFixTarget, Rejection> {
        let isLocal = fileSystem is LocalFileSystem
        let boundary = project.hasSuffix("/") ? project : project + "/"
        guard let real = try? fileSystem.realPath(at: path) else {
            // 실제 경로를 주지 않는 구현은 링크도 모델링하지 않는다. 디스크에서는 파일이 사라진 것이다.
            guard !isLocal else { return .failure(.changed) }
            return path.hasPrefix(boundary) ? .success(.init(path: path, stamp: nil)) : .failure(.outsideProject)
        }
        guard real.hasPrefix(boundary), path.hasPrefix(boundary) else { return .failure(.outsideProject) }
        // 마지막 요소든 조상이든 링크를 거친 철자에는 쓰지 않는다. 링크를 교체하거나 다른 자리의 파일을 고치게 된다.
        guard real == path else { return .failure(.notRegularFile) }
        guard let stamp = fileSystem.fingerprintStamp(at: path) else {
            return isLocal ? .failure(.changed) : .success(.init(path: path, stamp: nil))
        }
        guard stamp.isRegularFile else { return .failure(.notRegularFile) }
        return .success(.init(path: path, stamp: stamp))
    }

    /// 내용이 `expected` 그대로이고 판정한 뒤로 같은 파일인지.
    package func holds(_ expected: Data, in fileSystem: any FileSystem) -> Bool {
        (try? fileSystem.readData(at: path)) == expected && fileSystem.fingerprintStamp(at: path) == stamp
    }

    /// 내용을 바꾸고 원래 권한을 되돌린다.
    ///
    /// 원자적 쓰기는 새 파일을 만들어 바꿔 끼우므로 실행 비트나 `0600` 같은 원래 모드가 보장되지 않는다.
    package func write(_ data: Data, to fileSystem: any FileSystem) throws {
        try fileSystem.write(data, to: path)
        guard let stamp, fileSystem is LocalFileSystem else { return }
        try FileManager.default.setAttributes([.posixPermissions: stamp.mode & 0o7777], ofItemAtPath: path)
    }
}
