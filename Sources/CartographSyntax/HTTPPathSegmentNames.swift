/// 인자·속성 이름이 경로 조각을 뜻하는지 단어로 가른다.
///
/// 선언에 없는 인자를 모두 경로로 의심하면 `body: String`·`token: String` 을 넘기는 정상 호출이 확정 경로를 잃고,
/// 아무것도 의심하지 않으면 앞부분만 읽은 경로가 확정 경로로 나간다. 이름이 경로 조각이라고 말하는 것만 의심한다.
struct HTTPPathSegmentNames {
    private static let segmentWords: Set<String> = [
        "path", "paths", "subpath", "subpaths", "suffix", "suffixes", "segment", "segments", "component", "components",
    ]
    /// 경로의 앞에 붙는 조각. 이때는 이미 읽은 부분도 경로의 접두사가 아니다.
    private static let leadingWords: Set<String> = ["prefix", "base", "root", "parent"]
    /// `keyPath`·`filePath`·`indexPath` 처럼 요청 경로가 아닌 path.
    private static let unrelatedWords: Set<String> = [
        "key", "file", "json", "coding", "index", "local", "cache", "download", "destination",
    ]
    /// 메인 경로 뒤에 붙는다고 이름이 말하는 조각.
    private static let trailingWords = segmentWords.subtracting(["path", "paths"])

    private let words: Set<String>

    init(_ name: String) { words = Set(Self.words(of: name)) }

    var isSegment: Bool { !words.isDisjoint(with: Self.segmentWords) && words.isDisjoint(with: Self.unrelatedWords) }
    var isLeading: Bool { !words.isDisjoint(with: Self.leadingWords) }
    var isTrailing: Bool { !words.isDisjoint(with: Self.trailingWords) && !isLeading }

    /// `pathSuffixes`·`path_suffixes`·`URLPath` 를 소문자 단어로 나눈다.
    static func words(of name: String) -> [String] {
        var result: [String] = []
        var word = ""
        let characters = Array(name)
        for (index, character) in characters.enumerated() {
            guard character.isLetter else {
                result.append(word)
                word = ""
                continue
            }
            let startsWord = character.isUppercase && !word.isEmpty
                && (characters[index - 1].isLowercase || (index + 1 < characters.count && characters[index + 1].isLowercase))
            if startsWord {
                result.append(word)
                word = ""
            }
            word.append(character)
        }
        return (result + [word]).filter { !$0.isEmpty }.map { $0.lowercased() }
    }
}
