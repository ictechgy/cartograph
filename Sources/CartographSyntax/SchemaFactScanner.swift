import CartographCore
import SwiftOperators
import SwiftParser
import SwiftSyntax

/// `schema` 스캔 한 파일의 계수들 — 사실로 만들지 못한 근거를 세어 limitation으로 올린다.
///
/// "없다"와 "못 봤다"를 구분하는 장부다. 지원 표면 밖 프레임워크의 import도
/// 사실이 아니라 관측 개수로 남긴다 — Core Data 엔티티명은 SQL 카탈로그의
/// 관계가 아니므로 사실로 만들면 없는 선언을 찾는 거짓 진단이 된다.
public struct SchemaScanCounts: Sendable, Equatable {
    /// 비리터럴 SQL 인자·미해석 피연산자 수 — 동적 사실로도 남는다.
    public var unjoinedDynamic = 0
    /// SQL 동사를 가졌지만 대문자 형태가 아니라 strict 게이트를 못 넘은 게이트 없는 리터럴 수.
    public var skippedSqlLiterals = 0
    /// `NSFetchRequest`·`NSEntityDescription`·`@FetchRequest`·`entityName:` 관측 수.
    public var coreDataReferences = 0
    /// `@Model`·`FetchDescriptor`·`#Predicate` 관측 수.
    public var swiftDataReferences = 0
    /// `realm.objects(`·Realm 객체 상속 선언의 관측 수.
    public var realmReferences = 0
    /// 지원 표면이 없는 DB 프레임워크의 이 파일 내 import 이름(정렬됨).
    public var unsupportedFrameworks: [String] = []

    public init() {}
}

/// `SchemaFactScanner`가 파일 하나를 읽은 결과다.
public struct SchemaScanResult: Sendable, Equatable {
    public let facts: [ScannedBridgeFact]
    public let counts: SchemaScanCounts

    public init(facts: [ScannedBridgeFact], counts: SchemaScanCounts) {
        self.facts = facts
        self.counts = counts
    }
}

/// Swift 소스에서 DB 관계 참조를 읽어 `relation-use` 사실을 만든다.
///
/// isthmus persistence 조인의 호출 측 생산자다 — 선언(`relation-decl`)은
/// schemagraph가 낸다. 증거가 있는 표면만 읽는다: sqlite3 C API 인자,
/// GRDB `sql:` 인자·`Table`·`databaseTableName`, SQLite.swift `Table`·
/// `prepare`/`run`, Fluent `schema`·`static let schema`·`query(T.self)`,
/// 그리고 게이트 없는 대문자 SQL 리터럴. Core Data·SwiftData·Realm과
/// 나머지 프레임워크는 관측 개수로만 남긴다.
///
/// 선언 수집이 사용 스캔보다 먼저다 — 타입→테이블 바인딩이 사용 지점보다
/// 아래에 선언돼도 해석돼야 한다.
public struct SchemaFactScanner: Sendable {
    public init() {}

    public func scan(source: String, path: String) -> SchemaScanResult {
        let parsed = Parser.parse(source: source)
        let tree = OperatorTable.standardOperators.foldAll(parsed) { _ in }.as(SourceFileSyntax.self) ?? parsed
        let converter = SourceLocationConverter(fileName: path, tree: tree)

        let imports = SchemaImportCollector()
        imports.walk(tree)
        let declarations = SchemaDeclCollector(imports: imports.modules)
        declarations.walk(tree)
        declarations.suppressReferencedLiterals()

        let collector = SchemaFactCollector(converter: converter, declarations: declarations, path: path)
        collector.walk(tree)
        var counts = collector.counts
        counts.unsupportedFrameworks = declarations.unsupportedFrameworks
        return SchemaScanResult(
            facts: collector.facts.sorted { $0.fact < $1.fact },
            counts: counts
        )
    }
}

// MARK: - 선언 수집 패스

/// import를 선언보다 먼저 모은다 — 테이블 선언의 관문이 파일 전체의 import를 본다.
private final class SchemaImportCollector: SyntaxVisitor {
    private(set) var modules: Set<String> = []

    init() { super.init(viewMode: .sourceAccurate) }

    override func visit(_ node: ImportDeclSyntax) -> SyntaxVisitorContinueKind {
        if let first = node.path.first { modules.insert(first.name.text) }
        return .skipChildren
    }
}

/// 이름 하나에 묶은 불변 값에서 읽은 것.
private enum SchemaConstant {
    /// `let sql = "…"`. `#if` 가지마다 같은 값을 적었으면 리터럴이 여럿이다.
    case text(String, literals: Set<SyntaxIdentifier>)
    /// `let users = Table("users")` — 이미 이스케이프한 채널 이름이다.
    case table(String)

    /// 값이 같은 재선언(`#if` 가지마다 적은 같은 이름)을 하나로 합친다. 값이 다르면 nil 이다.
    func merged(with other: SchemaConstant) -> SchemaConstant? {
        switch (self, other) {
        case let (.text(left, first), .text(right, second)) where left == right:
            .text(left, literals: first.union(second))
        case let (.table(left), .table(right)) where left == right: self
        default: nil
        }
    }
}

/// 이 파일이 적은 타입 선언들의 상속 절.
///
/// 상속한 멤버도 파일 최상위의 같은 이름을 가린다. 부모가 다른 파일에 있으면 그 이름을 선언했는지 알 수 없다.
private struct SchemaSupertypes {
    /// 부모를 따라 이름을 찾은 결과.
    enum Lookup {
        case found(SchemaConstant?)
        case absent
        case unknown
    }

    /// 순환하거나 깊은 상속을 끝까지 따라가지 않는다.
    private static let visitLimit = 64
    /// 문자열·테이블 상수를 물려주지 않는 표준 타입과 프로토콜. 이 밖의 모르는 부모는 이름을 선언했을 수 있다.
    private static let declaringNothing: Set<String> = [
        "Actor", "AnyObject", "Array", "Bool", "CaseIterable", "Character", "Codable", "CodingKey", "Comparable",
        "CustomDebugStringConvertible", "CustomStringConvertible", "Decodable", "Dictionary", "Double", "Encodable",
        "Equatable", "Error", "Float", "Hashable", "Identifiable", "Int", "Int32", "Int64", "LocalizedError",
        "NSCoding", "NSCopying", "NSObject", "NSObjectProtocol", "NSSecureCoding", "NSView", "NSViewController",
        "Observable", "ObservableObject", "OptionSet", "RawRepresentable", "Sendable", "Set", "String", "UIView",
        "UIViewController", "UInt", "View", "XCTestCase",
    ]

    /// 타입 사슬 → 선언과 익스텐션이 적은 부모들. 적은 순서다.
    private var parents: [String: [[String]]] = [:]
    /// 이 파일에 주 선언이 있는 타입 사슬. 익스텐션만 있으면 상속 절을 다 보지 못했다.
    private var declared: Set<String> = []

    mutating func record(_ chain: [String], inheriting clause: InheritanceClauseSyntax?, isExtension: Bool) {
        let key = chain.joined(separator: ".")
        if !isExtension { declared.insert(key) }
        // 이름으로 적지 않은 부모(`P & Q`)는 빈 이름으로 남겨 모르는 부모가 되게 한다.
        parents[key, default: []] += clause?.inheritedTypes.map { HTTPSyntax.typeComponents($0.type) ?? [] } ?? []
    }

    /// `chain` 이 물려받은 `name` 을 적은 순서대로 찾는다.
    func lookup(_ name: String, inheritedBy chain: [String], member: (String) -> SchemaConstant??) -> Lookup {
        var visited: Set<String> = [chain.joined(separator: ".")]
        return lookup(name, above: chain, member: member, visited: &visited)
    }

    private func lookup(
        _ name: String, above chain: [String], member: (String) -> SchemaConstant??, visited: inout Set<String>
    ) -> Lookup {
        let key = chain.joined(separator: ".")
        guard declared.contains(key) || Self.declaringNothing.contains(key) else { return .unknown }
        for parent in parents[key] ?? [] {
            guard let resolved = resolve(parent, from: chain) else {
                if parent.last.map(Self.declaringNothing.contains) == true { continue }
                return .unknown
            }
            guard visited.insert(resolved.joined(separator: ".")).inserted else { continue }
            guard visited.count <= Self.visitLimit else { return .unknown }
            if let found = member((resolved + [name]).joined(separator: ".")) { return .found(found) }
            switch lookup(name, above: resolved, member: member, visited: &visited) {
            case .absent: continue
            case let result: return result
            }
        }
        return .absent
    }

    /// 상속 절에 적은 이름이 가리키는 이 파일의 타입. 가장 안쪽 문맥부터 찾는다.
    private func resolve(_ name: [String], from chain: [String]) -> [String]? {
        guard !name.isEmpty else { return nil }
        for depth in stride(from: chain.count - 1, through: 0, by: -1) {
            let candidate = Array(chain.prefix(depth)) + name
            if declared.contains(candidate.joined(separator: ".")) { return candidate }
        }
        return nil
    }
}

/// import·리터럴 바인딩·타입→테이블 바인딩을 사용 지점보다 먼저 모은다.
final class SchemaDeclCollector: SyntaxVisitor {
    /// 이 파일이 import하는 모듈의 첫 경로 구성요소들(`import GRDB.Support`의 `GRDB`).
    let imports: Set<String>
    /// `타입 사슬.이름`(파일 최상위면 이름만) → 그 멤버나 모듈 값의 불변 상수. 바뀔 수 있거나 읽지 못한 값은 nil 이다.
    ///
    /// 지역 이름은 담지 않는다. 다른 함수의 `let sql`이 매개변수 `sql`의 값이 되지 않게 쓰는 자리에서 찾는다.
    private var members: [String: SchemaConstant?] = [:]
    /// `members` 가운데 `private` 이라 하위 타입에 보이지 않는 것.
    private var privateMembers: Set<String> = []
    private var supertypes = SchemaSupertypes()
    private(set) var localNames = HTTPFunctionNameScope()
    /// `static let/var databaseTableName`·`static let/var schema` — 타입이 가리키는 관계 이름.
    /// 그 이름을 쓰는 프레임워크를 import한 파일에서만 모은다.
    private(set) var typeTables: [String: String] = [:]
    /// 타입 선언의 중첩 스택 — `static let`이 어느 타입의 것인지 귀속한다.
    private var typeStack: [String] = []
    /// gated 호출의 SQL 인자로 적은 이름들. 선언을 다 모은 뒤에 어느 리터럴인지 푼다.
    private var sqlArgumentReferences: [DeclReferenceExprSyntax] = []
    /// gated 호출의 SQL 인자로 참조된 바인딩 리터럴 — 중복 발화 억제용.
    private(set) var suppressedLiteralIds: Set<SyntaxIdentifier> = []
    /// 테이블 이름이 다른 값으로 다시 묶인 타입 — 어느 쪽도 믿을 수 없어 귀속을 끊는다.
    private var poisonedTypes: Set<String> = []

    init(imports: Set<String>) {
        self.imports = imports
        super.init(viewMode: .sourceAccurate)
    }

    /// 이름을 쓴 자리에서 그 이름이 가리키는 SQL 문자열 상수.
    func text(of reference: DeclReferenceExprSyntax) -> String? {
        guard case let .text(value, _) = constant(of: reference) else { return nil }
        return value
    }

    /// 이름을 쓴 자리에서 그 이름이 가리키는 관계의 채널 이름 — `Table(…)` 상수이거나, 테이블을 선언한 타입이다.
    func table(of reference: DeclReferenceExprSyntax) -> String? {
        // 테이블 상수는 이 두 라이브러리에서만 읽는다. 다른 파일에서 모든 호출의 수신자를 조회하지 않는다.
        if grdb || sqliteSwift, case let .table(name) = constant(of: reference) { return name }
        let name = SyntaxIdentifiers.unescaped(reference.baseName.text)
        guard let table = typeTables[name],
              case .notLocal = localNames.localValue(of: name, at: reference, checksWrites: false) else { return nil }
        return table
    }

    /// 가장 가까운 지역 선언, 감싸는 타입과 그 부모(안쪽부터), 파일 최상위 순으로 찾는다. 앞 단계가 이름을 묶었거나
    /// 묶었을 수 있으면(부모가 다른 파일에 있으면) 값을 모르더라도 뒤 단계로 넘어가지 않는다 — 그 이름은 그 값이다.
    private func constant(of reference: DeclReferenceExprSyntax) -> SchemaConstant? {
        let name = SyntaxIdentifiers.unescaped(reference.baseName.text)
        switch localNames.localValue(of: name, at: reference, checksWrites: false) {
        case let .initialized(value, isVariable): return isVariable ? nil : readConstant(value)
        case .unknown, .mutated: return nil
        case .notLocal: break
        }
        let chain = Self.typeChain(of: reference)
        for depth in stride(from: chain.count, through: 0, by: -1) {
            let owner = Array(chain.prefix(depth))
            if let found = members[(owner + [name]).joined(separator: ".")] { return found }
            guard !owner.isEmpty else { break }
            switch supertypes.lookup(name, inheritedBy: owner, member: { privateMembers.contains($0) ? nil : members[$0] }) {
            case let .found(value): return value
            case .unknown: return nil
            case .absent: continue
            }
        }
        return nil
    }

    private func readConstant(_ value: ExprSyntax) -> SchemaConstant? {
        if let literal = value.as(StringLiteralExprSyntax.self) {
            return literal.representedLiteralValue.map { .text($0, literals: [literal.id]) }
        }
        guard grdb || sqliteSwift, let call = value.as(FunctionCallExprSyntax.self), isTableConstructorCall(call),
              let name = call.arguments.first?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue
        else { return nil }
        // 호출 인자 리터럴은 `.`가 한정자라 `escapeQualified`로 채널 형태를 만든다.
        return .table(escapeQualified(name))
    }

    /// 노드를 감싸는 타입 이름들. 익스텐션 `A.B`는 두 이름으로 펼친다. 프로토콜 요구도 그 프로토콜의 멤버다.
    private static func typeChain(of node: some SyntaxProtocol) -> [String] {
        let types = HTTPSyntax.surfaceTypes(of: node).flatMap { $0.split(separator: ".").map(String.init) }
        var current = node.parent
        while let syntax = current, HTTPSyntax.typeName(of: syntax) == nil {
            if let owner = syntax.as(ProtocolDeclSyntax.self) { return types + [SyntaxIdentifiers.unescaped(owner.name.text)] }
            current = syntax.parent
        }
        return types
    }

    private func recordType(_ node: some DeclGroupSyntax & NamedDeclSyntax) {
        supertypes.record(
            Self.typeChain(of: node) + [SyntaxIdentifiers.unescaped(node.name.text)],
            inheriting: node.inheritanceClause, isExtension: false
        )
    }

    /// gated 호출이 이름으로 가리킨 SQL 리터럴을 ungated 패스에서 뺀다. 실제로 그 상수로 풀린 것만이다.
    func suppressReferencedLiterals() {
        for reference in sqlArgumentReferences {
            if case let .text(_, literals) = constant(of: reference) { suppressedLiteralIds.formUnion(literals) }
        }
    }

    /// 지원 표면에 없는 DB 프레임워크 모듈 이름들.
    static let unsupportedDbModules: Set<String> = [
        "FMDB", "PostgresNIO", "PostgresClientKit", "MySQLNIO", "MySQLKit",
        "MongoSwift", "MongoDB", "Redis", "Supabase", "CassandraClient", "DuckDB",
    ]

    /// `static let x = "…"` 초기값이나 `static var x: T { "…" }` 단일 getter의 리터럴.
    static func tableNameLiteral(of binding: PatternBindingSyntax) -> String? {
        if let literal = binding.initializer?.value.as(StringLiteralExprSyntax.self)?.representedLiteralValue {
            return literal
        }
        guard case let .getter(getter) = binding.accessorBlock?.accessors,
              getter.count == 1,
              let literal = getter.first?.item.as(StringLiteralExprSyntax.self)?.representedLiteralValue
        else { return nil }
        return literal
    }

    /// 지원 표면에 없는 DB 프레임워크의 import 이름 — 파일당 한 번 센다.
    var unsupportedFrameworks: [String] {
        imports.intersection(Self.unsupportedDbModules).sorted()
    }

    private func pushType(_ node: some DeclGroupSyntax & NamedDeclSyntax) -> SyntaxVisitorContinueKind {
        recordType(node)
        typeStack.append(node.name.text)
        return .visitChildren
    }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind { pushType(node) }
    override func visitPost(_: ClassDeclSyntax) { typeStack.removeLast() }
    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind { pushType(node) }
    override func visitPost(_: StructDeclSyntax) { typeStack.removeLast() }
    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind { pushType(node) }
    override func visitPost(_: EnumDeclSyntax) { typeStack.removeLast() }
    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
        recordType(node)
        return .visitChildren
    }
    override func visit(_ node: ProtocolDeclSyntax) -> SyntaxVisitorContinueKind {
        recordType(node)
        return .visitChildren
    }
    /// `extension Player { static let databaseTableName = … }` — 준수를 extension으로
    /// 나누는 관용구가 흔해 타입→테이블 귀속에 반드시 필요하다.
    override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind {
        supertypes.record(
            Self.typeChain(of: node) + HTTPSyntax.extendedTypeName(node.extendedType).text.split(separator: ".").map(String.init),
            inheriting: node.inheritanceClause, isExtension: true
        )
        // 확장 대상은 한정형일 수 있다 — `typeTables` 조회는 단순 이름 기준이라 마지막
        // 구성요소만 취한다(중첩 타입의 단순 이름 한계는 조회 쪽과 같은 규약이다).
        typeStack.append(node.extendedType.trimmedDescription.components(separatedBy: ".").last
            ?? node.extendedType.trimmedDescription)
        return .visitChildren
    }
    override func visitPost(_: ExtensionDeclSyntax) { typeStack.removeLast() }

    /// 테이블 이름이 새 값으로 재바인딩되면 두 선언 중 어느 것도 믿을 수 없다 — 잘못된 관계명을
    /// 싣는 오귀속보다 사용 지점의 동적 근거가 낫다.
    private func bindTable(_ table: String, to type: String) {
        if poisonedTypes.contains(type) { return }
        if let existing = typeTables[type], existing != table {
            typeTables.removeValue(forKey: type)
            poisonedTypes.insert(type)
            return
        }
        typeTables[type] = table
    }

    /// 멤버나 파일 최상위 값 하나를 기록한다. `var`는 어디서든 바뀔 수 있어 상수가 아니지만, 바깥의 동명 상수를
    /// 가리므로 모르는 값으로 남긴다.
    private func bindMember(_ name: String, _ binding: PatternBindingSyntax, of declaration: VariableDeclSyntax) {
        let isConstant = declaration.bindingSpecifier.tokenKind == .keyword(.let) && binding.accessorBlock == nil
        let value = isConstant ? (binding.initializer?.value).flatMap(readConstant) : nil
        let key = (Self.typeChain(of: binding) + [name]).joined(separator: ".")
        if declaration.modifiers.contains(where: { $0.name.tokenKind == .keyword(.private) }) { privateMembers.insert(key) }
        guard let existing = members[key] else {
            members[key] = .some(value)
            return
        }
        members[key] = .some(value.flatMap { existing?.merged(with: $0) })
    }

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        let isStatic = node.modifiers.contains { $0.name.text == "static" || $0.name.text == "class" }
        for binding in node.bindings {
            guard let identifier = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text
            else { continue }
            if !DeclarationCollector.isInsideBody(node) {
                bindMember(SyntaxIdentifiers.unescaped(identifier), binding, of: node)
            }
            // 타입 안의 static 테이블명 선언 — `static let schema = "users"`나
            // `static var databaseTableName: String { "users" }` 둘 다다.
            if isStatic, let type = typeStack.last,
               SchemaSqlSurface.declaresTable(identifier, imports: imports),
               let literal = Self.tableNameLiteral(of: binding) {
                bindTable(escapeName(literal), to: type)
            }
        }
        return .visitChildren
    }

    /// gated 호출의 SQL 인자가 바인딩 상수를 가리키면 선언 자리의 리터럴을 억제한다 —
    /// 억제하지 않으면 같은 SQL이 선언 위치와 호출 위치에서 두 번 사실이 된다.
    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard let calleeName = sqlCallName(of: node) else { return .visitChildren }
        var sqlArg: ExprSyntax?
        if sqlite, SchemaSqlSurface.sqliteSqlFunctions.contains(calleeName),
           node.arguments.count > 1 {
            sqlArg = Array(node.arguments)[1].expression
        } else if sqliteSwift, SchemaSqlSurface.sqliteSwiftSqlMethods.contains(calleeName),
                  let first = node.arguments.first, first.label == nil {
            sqlArg = first.expression
        } else if (grdb || sqliteSwift || fluent),
                  let labeled = node.arguments.first(where: { $0.label?.text == "sql" }) {
            sqlArg = labeled.expression
        } else if (fluent || grdb), SchemaSqlSurface.sqlConstructors.contains(calleeName),
                  let first = node.arguments.first, first.label == nil {
            sqlArg = first.expression
        }
        if let reference = sqlArg?.as(DeclReferenceExprSyntax.self) { sqlArgumentReferences.append(reference) }
        return .visitChildren
    }

    private func importsAny(_ modules: [String]) -> Bool {
        modules.contains { imports.contains($0) }
    }
    private var sqlite: Bool { importsAny(["SQLite3", "SQLite3_ObjC"]) }
    private var grdb: Bool { importsAny(["GRDB"]) }
    private var sqliteSwift: Bool { importsAny(["SQLite"]) }
    private var fluent: Bool { importsAny(["Fluent", "FluentKit", "FluentSQL"]) }
}

// MARK: - 사실 수집 패스

final class SchemaFactCollector: SyntaxVisitor {
    private(set) var facts: [ScannedBridgeFact] = []
    private(set) var counts = SchemaScanCounts()

    private let converter: SourceLocationConverter
    private let declarations: SchemaDeclCollector
    private let path: String

    /// 심볼 귀속용 선언 스택 — 사실을 감싸는 가장 안쪽 선언이 USR을 받는다.
    private var declarationStack: [EnclosingDeclaration] = []
    private var typeNames: [String] = []
    /// 게이트가 있는 인자로 이미 읽은 문자열 리터럴 — 원시 리터럴 패스가 다시 읽지 않게 한다.
    private var consumedLiterals: Set<SyntaxIdentifier> = []

    init(converter: SourceLocationConverter, declarations: SchemaDeclCollector, path: String) {
        self.converter = converter
        self.declarations = declarations
        self.path = path
        super.init(viewMode: .sourceAccurate)
    }

    private func has(_ modules: String...) -> Bool {
        modules.contains { declarations.imports.contains($0) }
    }

    private var sqlite: Bool { has("SQLite3", "SQLite3_ObjC") }
    private var grdb: Bool { has("GRDB") }
    private var sqliteSwift: Bool { has("SQLite") }
    private var fluent: Bool { has("Fluent", "FluentKit", "FluentSQL") }
    private var coreData: Bool { has("CoreData") }
    private var swiftData: Bool { has("SwiftData") }
    private var realm: Bool { has("RealmSwift", "Realm") }

    // MARK: 선언 문맥

    private func pushType(_ name: String, node: some SyntaxProtocol) {
        typeNames.append(name)
        pushDeclaration(name: name, indexName: name, node: node)
    }

    private func popType() {
        typeNames.removeLast()
        declarationStack.removeLast()
    }

    private func pushDeclaration(name: String, indexName: String, node: some SyntaxProtocol) {
        let start = node.startLocation(converter: converter)
        let end = node.endLocation(converter: converter)
        declarationStack.append(EnclosingDeclaration(
            name: name, indexName: indexName,
            qualifiedName: (typeNames + [name]).joined(separator: "."),
            line: start.line,
            start: CartographCore.SourceLocation(path: path, line: start.line, column: start.column),
            end: CartographCore.SourceLocation(path: path, line: end.line, column: end.column)
        ))
    }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        pushType(node.name.text, node: node)
        // Realm 객체 선언 자체가 관측 근거다 — 관계 이름이 아니라 개수로 남긴다.
        if realm, node.inheritanceClause?.inheritedTypes.contains(where: {
            ["Object", "EmbeddedObject"].contains($0.type.trimmedDescription.components(separatedBy: ".").last)
        }) == true {
            counts.realmReferences += 1
        }
        return .visitChildren
    }
    override func visitPost(_: ClassDeclSyntax) { popType() }
    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        pushType(node.name.text, node: node)
        return .visitChildren
    }
    override func visitPost(_: StructDeclSyntax) { popType() }
    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
        pushType(node.name.text, node: node)
        return .visitChildren
    }
    override func visitPost(_: EnumDeclSyntax) { popType() }
    override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind {
        pushType(node.extendedType.trimmedDescription, node: node)
        return .visitChildren
    }
    override func visitPost(_: ExtensionDeclSyntax) { popType() }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        let base = node.name.text
        pushDeclaration(
            name: base,
            indexName: RuntimeSyntaxNames.indexName(base, parameters: node.signature.parameterClause.parameters),
            node: node
        )
        return .visitChildren
    }
    override func visitPost(_: FunctionDeclSyntax) { declarationStack.removeLast() }

    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        pushDeclaration(
            name: "init",
            indexName: RuntimeSyntaxNames.indexName("init", parameters: node.signature.parameterClause.parameters),
            node: node
        )
        return .visitChildren
    }
    override func visitPost(_: InitializerDeclSyntax) { declarationStack.removeLast() }

    // MARK: 타입 테이블 선언

    /// `static let databaseTableName = "users"`·`static let schema = "users"` 선언 자리도 사용 사실이다.
    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        let isStatic = node.modifiers.contains { $0.name.text == "static" || $0.name.text == "class" }
        guard isStatic, !typeNames.isEmpty else { return .visitChildren }
        for binding in node.bindings {
            guard let identifier = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
                  SchemaSqlSurface.declaresTable(identifier, imports: declarations.imports),
                  let literal = SchemaDeclCollector.tableNameLiteral(of: binding)
            else { continue }
            emit(channel: escapeName(literal), method: nil, dynamic: false, at: binding)
        }
        return .visitChildren
    }

    // MARK: 호출

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        let callee = node.calledExpression.as(MemberAccessExprSyntax.self)
        guard let calleeName = sqlCallName(of: node) else { return .visitChildren }
        let base = callee?.base
        let called = node.calledExpression.as(GenericSpecializationExprSyntax.self)?.expression
            ?? node.calledExpression
        let isConstructor = called.is(DeclReferenceExprSyntax.self)
        // `SQLite.Table("users")` 같은 한정 생성자 — 대문자 기본 식별자는 모듈·타입이다.
        let isQualifiedConstructor = callee != nil
            && calleeName == "Table"
            && base?.as(DeclReferenceExprSyntax.self)?.baseName.text.first?.isUppercase == true

        if sqlite && SchemaSqlSurface.sqliteSqlFunctions.contains(calleeName) {
            // sqlite3_prepare_v2(db, sql, …) — SQL은 두 번째 인자다.
            let args = Array(node.arguments)
            if args.count > 1 {
                if let literal = args[1].expression.as(StringLiteralExprSyntax.self) {
                    consumedLiterals.insert(literal.id)
                }
                emitSqlArgument(args[1].expression, at: args[1])
            }
        }
        // GRDB·SQLite.swift·Fluent의 `sql:` 라벨 인자 — 라벨 자체가 계약이다.
        if (grdb || sqliteSwift || fluent),
           let sqlArg = node.arguments.first(where: { $0.label?.text == "sql" }) {
            consumedLiterals.insert(sqlArg.expression.id)
            emitSqlArgument(sqlArg.expression, at: sqlArg)
        }
        // SQLite.swift `db.prepare("…")`·`db.run("…")` — 첫 인자가 SQL이다.
        if sqliteSwift && SchemaSqlSurface.sqliteSwiftSqlMethods.contains(calleeName),
           let first = node.arguments.first, first.label == nil {
            if let literal = first.expression.as(StringLiteralExprSyntax.self) {
                consumedLiterals.insert(literal.id)
            }
            // `db.run(users.insert(…))` — 표현식 빌더 인자는 안쪽 호출이 자기 사실을
            // 내므로 바깥에서 동적 근거를 중복 계수하지 않는다.
            if !resolvesToBoundTable(first.expression) {
                emitSqlArgument(first.expression, at: first)
            }
        }
        // `Table("users")` — GRDB·SQLite.swift 공용 타입 이름.
        if (grdb || sqliteSwift), calleeName == "Table", isConstructor || isQualifiedConstructor,
           let arg = node.arguments.first, arg.label == nil {
            emitNameArgument(arg.expression, at: arg)
        }
        // GRDB `db.create(table:)` 계열 — `table:` 라벨 인자가 관계명이다.
        if grdb, SchemaSqlSurface.grdbTableLabelMethods.contains(calleeName),
           let tableArg = node.arguments.first(where: { $0.label?.text == "table" }) {
            emitNameArgument(tableArg.expression, at: tableArg)
        }
        // GRDB `db.tableExists("users")` — 첫 인자가 관계명이다.
        if grdb, SchemaSqlSurface.grdbTableArgMethods.contains(calleeName),
           let arg = node.arguments.first, arg.label == nil {
            emitNameArgument(arg.expression, at: arg)
        }
        // Fluent `schema("users")`·`database.schema("users")`.
        if fluent, calleeName == "schema",
           let arg = node.arguments.first, arg.label == nil {
            emitNameArgument(arg.expression, at: arg)
        }
        // Fluent `db.query(User.self)` — 모델 타입의 schema 바인딩으로 해석한다.
        if fluent, calleeName == "query",
           let arg = node.arguments.first, arg.label == nil {
            emitModelArgument(arg.expression, at: arg)
        }
        // `SQLQueryString("SELECT …")`·`SQLLiteral("…")` — SQL을 담는 생성자.
        if (fluent || grdb), isConstructor, SchemaSqlSurface.sqlConstructors.contains(calleeName),
           let arg = node.arguments.first, arg.label == nil {
            consumedLiterals.insert(arg.expression.id)
            emitSqlArgument(arg.expression, at: arg)
        }
        // 테이블 바인딩된 수신자의 멤버 호출 — `users.filter(…)`, `User.select(…)` 등.
        if let table = base.flatMap(tableName(of:)) {
            emit(channel: table, method: nil, dynamic: false, at: node.calledExpression)
            // 호출 인자 안의 `Column("x")`는 그 테이블의 컬럼 참조다. 중첩된 바인딩
            // 수신자 호출은 건너뛴다 — 그쪽 방문이 자기 채널로 낸다.
            let columns = ColumnCollector(root: node) { [self] nested in
                guard let nestedBase = nested.calledExpression
                    .as(MemberAccessExprSyntax.self)?.base else { return false }
                return tableName(of: nestedBase) != nil
            }
            columns.walk(node)
            for found in columns.names {
                emit(channel: table, method: escapeName(found.name), dynamic: false, at: found.node)
            }
        }
        // Core Data·SwiftData·Realm 표면은 관계 사실이 아니라 관측 개수다.
        countUnsupportedSurface(calleeName: calleeName, node: node)
        return .visitChildren
    }

    /// SQLite.swift 표현식 빌더 인자가 바인딩된 테이블로 해석되는지 본다 —
    /// `users.insert(…)`의 안쪽 호출이 수신자 처리로 자기 사실을 낸다.
    private func resolvesToBoundTable(_ expression: ExprSyntax) -> Bool {
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            return declarations.table(of: reference) != nil
        }
        if let call = expression.as(FunctionCallExprSyntax.self),
           let base = call.calledExpression.as(MemberAccessExprSyntax.self)?.base {
            return tableName(of: base) != nil
        }
        return false
    }

    /// 수신자 식이 가리키는 관계의 채널 이름 — 바인딩값은 수집 때 이미 이스케이프됐다.
    private func tableName(of expression: ExprSyntax?) -> String? {
        guard let expression else { return nil }
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            return declarations.table(of: reference)
        }
        if let call = expression.as(FunctionCallExprSyntax.self),
           call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == "Table",
           let literal = call.arguments.first?.expression
            .as(StringLiteralExprSyntax.self)?.representedLiteralValue {
            return escapeQualified(literal)
        }
        return nil
    }

    /// 지원 표면 밖 프레임워크의 호출 관측을 센다.
    private func countUnsupportedSurface(calleeName: String, node: FunctionCallExprSyntax) {
        if coreData {
            if calleeName == "NSFetchRequest" || calleeName == "NSEntityDescription"
                || node.arguments.contains(where: { $0.label?.text == "entityName" }) {
                counts.coreDataReferences += 1
            }
        }
        if swiftData, calleeName == "FetchDescriptor" {
            counts.swiftDataReferences += 1
        }
        if realm, calleeName == "objects" {
            counts.realmReferences += 1
        }
    }

    // MARK: 매크로·속성 관측

    override func visit(_ node: AttributeSyntax) -> SyntaxVisitorContinueKind {
        let name = node.attributeName.trimmedDescription
        if coreData && name == "FetchRequest" { counts.coreDataReferences += 1 }
        if swiftData && ["Query", "Model"].contains(name) { counts.swiftDataReferences += 1 }
        return .visitChildren
    }

    override func visit(_ node: MacroExpansionExprSyntax) -> SyntaxVisitorContinueKind {
        if swiftData && node.macroName.text == "Predicate" { counts.swiftDataReferences += 1 }
        return .visitChildren
    }

    // MARK: 게이트 없는 문자열 리터럴

    /// 어느 게이트 인자로도 소비되지 않은 리터럴 — strict 모드로만 발화한다.
    override func visit(_ node: StringLiteralExprSyntax) -> SyntaxVisitorContinueKind {
        guard !consumedLiterals.contains(node.id),
              !declarations.suppressedLiteralIds.contains(node.id)
        else { return .visitChildren }
        if let value = node.representedLiteralValue {
            if looksLikeSql(value, strict: true) {
                emitSql(value, strict: true, at: node)
            } else if looksLikeSql(value) {
                // SQL 동사를 가졌지만 대문자 형태가 아니다 — 산문일 가능성이 커
                // 관계를 만들지 않되 버린 개수는 limitation으로 남긴다.
                counts.skippedSqlLiterals += 1
            }
        } else if let prefix = interpolatedPrefix(of: node) {
            if looksLikeSql(prefix, strict: true) {
                counts.unjoinedDynamic += 1
                emitDynamic(expression: node.trimmedDescription, channelPrefix: prefix, at: node)
            } else if looksLikeSql(prefix) {
                counts.skippedSqlLiterals += 1
            }
        }
        return .visitChildren
    }

    // MARK: 인자 방출

    /// SQL 인자 하나 — 리터럴·바인딩된 상수면 관계를 읽고, 아니면 동적 근거다.
    private func emitSqlArgument(_ expression: ExprSyntax, at node: some SyntaxProtocol) {
        if let literal = expression.as(StringLiteralExprSyntax.self) {
            if let value = literal.representedLiteralValue {
                emitSql(value, at: node)
                return
            }
            // 게이트가 확정한 SQL 자리다 — 보간 리터럴은 접두사와 함께 동적 근거로 남긴다.
            counts.unjoinedDynamic += 1
            emitDynamic(
                expression: literal.trimmedDescription,
                channelPrefix: interpolatedPrefix(of: literal),
                at: node
            )
            return
        }
        if let reference = expression.as(DeclReferenceExprSyntax.self),
           let value = declarations.text(of: reference) {
            emitSql(value, at: node)
            return
        }
        counts.unjoinedDynamic += 1
        emitDynamic(expression: expression.trimmedDescription, channelPrefix: nil, at: node)
    }

    /// 관계명 인자 하나(`Table(…)`, `schema(…)`, `table:`) — 비리터럴은 동적 근거다.
    /// 호출 인자 리터럴의 `.`는 한정자라 `escapeQualified`로 채널을 만든다.
    private func emitNameArgument(_ expression: ExprSyntax, at node: some SyntaxProtocol) {
        // 이름이 대문자 SQL 동사 형태여도 ungated 리터럴 패스가 다시 읽지 않게 한다.
        if let literalExpr = expression.as(StringLiteralExprSyntax.self) {
            consumedLiterals.insert(literalExpr.id)
        }
        if let literal = expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue {
            emit(channel: escapeQualified(literal), method: nil, dynamic: false, at: node)
            return
        }
        if let reference = expression.as(DeclReferenceExprSyntax.self),
           let value = declarations.text(of: reference) {
            emit(channel: escapeQualified(value), method: nil, dynamic: false, at: node)
            return
        }
        counts.unjoinedDynamic += 1
        emitDynamic(expression: expression.trimmedDescription, channelPrefix: nil, at: node)
    }

    /// `query(User.self)`의 모델 타입 인자 — 타입→테이블 바인딩으로 해석하고 못 찾으면 동적 근거다.
    private func emitModelArgument(_ expression: ExprSyntax, at node: some SyntaxProtocol) {
        if let member = expression.as(MemberAccessExprSyntax.self),
           member.declName.baseName.text == "self",
           let typeName = member.base?.trimmedDescription.components(separatedBy: ".").last,
           let table = declarations.typeTables[typeName] {
            emit(channel: table, method: nil, dynamic: false, at: node)
            return
        }
        counts.unjoinedDynamic += 1
        emitDynamic(expression: expression.trimmedDescription, channelPrefix: nil, at: node)
    }

    /// SQL 텍스트의 관계들을 사실로 낸다 — 미해석 피연산자는 개수로 남긴다.
    private func emitSql(_ sql: String, strict: Bool = false, at node: some SyntaxProtocol) {
        let (relations, unresolved) = sqlRelations(sql, strict: strict)
        for relation in relations {
            emit(channel: relation.name, method: nil, dynamic: false, at: node)
        }
        counts.unjoinedDynamic += unresolved
    }

    private func emitDynamic(expression: String, channelPrefix: String?, at node: some SyntaxProtocol) {
        let location = node.startLocation(converter: converter)
        facts.append(ScannedBridgeFact(
            fact: BridgeFact(
                kind: .relationUse, target: .persistence,
                channel: expression.isEmpty ? nil : String(expression.prefix(160)),
                isDynamic: true,
                channelPrefix: channelPrefix,
                location: CartographCore.SourceLocation(path: path, line: location.line, column: location.column)
            ),
            declaration: declarationStack.last
        ))
    }

    private func emit(channel: String, method: String?, dynamic: Bool, at node: some SyntaxProtocol) {
        let location = node.startLocation(converter: converter)
        facts.append(ScannedBridgeFact(
            fact: BridgeFact(
                kind: .relationUse, target: .persistence,
                channel: channel, method: method,
                isDynamic: dynamic,
                location: CartographCore.SourceLocation(path: path, line: location.line, column: location.column)
            ),
            declaration: declarationStack.last
        ))
    }
}

/// 호출 표현식 안의 `Column("name")` 생성자를 찾는다 — 수신자 테이블의 컬럼 참조다.
/// 바인딩된 수신자의 중첩 멤버 호출은 건너뛴다 — 그 컬럼은 그 호출 자신의 채널 소유다.
private final class ColumnCollector: SyntaxVisitor {
    struct Found {
        let name: String
        let node: FunctionCallExprSyntax
    }
    private(set) var names: [Found] = []
    private let root: FunctionCallExprSyntax
    private let isBoundReceiverCall: (FunctionCallExprSyntax) -> Bool

    init(root: FunctionCallExprSyntax,
         isBoundReceiverCall: @escaping (FunctionCallExprSyntax) -> Bool) {
        self.root = root
        self.isBoundReceiverCall = isBoundReceiverCall
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        if node.id != root.id, isBoundReceiverCall(node) { return .skipChildren }
        guard let callee = node.calledExpression.as(DeclReferenceExprSyntax.self),
              callee.baseName.text == "Column",
              let literal = node.arguments.first?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue
        else { return .visitChildren }
        names.append(Found(name: literal, node: node))
        return .visitChildren
    }
}

/// 보간 문자열의 첫 리터럴 세그먼트를 디코드한다 — 접두사가 SQL 모양일 때만
/// 동적 근거로 남기는 판정에 쓴다.
private func interpolatedPrefix(of literal: StringLiteralExprSyntax) -> String? {
    guard literal.segments.contains(where: { $0.as(ExpressionSegmentSyntax.self) != nil }) else { return nil }
    let leading = literal.segments.prefix { $0.as(StringSegmentSyntax.self) != nil }
    guard !leading.isEmpty else { return nil }
    let segments = StringLiteralSegmentListSyntax(Array(leading))
    let prefix = StringLiteralExprSyntax(
        openingPounds: literal.openingPounds,
        openingQuote: literal.openingQuote,
        segments: segments,
        closingQuote: literal.closingQuote,
        closingPounds: literal.closingPounds
    )
    return prefix.representedLiteralValue
}

/// 두 수집 패스가 함께 쓰는 지원 표면 상수 — Decl→Fact 방향 참조를 막기 위해
/// 어느 수집기의 멤버로도 두지 않는다.
enum SchemaSqlSurface {
    /// 타입의 static 멤버 이름이 테이블 선언인지 — 그 이름을 쓰는 프레임워크를 import했을 때만이다.
    /// `static let schema`는 어느 프로젝트에나 있을 수 있는 이름이다.
    static func declaresTable(_ member: String, imports: Set<String>) -> Bool {
        let modules: Set<String> = switch member {
        case "databaseTableName": ["GRDB"]
        case "schema": ["Fluent", "FluentKit", "FluentSQL"]
        case "tableName": ["GRDB", "SQLite"]
        default: []
        }
        return !imports.isDisjoint(with: modules)
    }

    /// sqlite3 C API의 SQL 인자를 가진 함수들 — 두 번째 인자가 SQL이다.
    static let sqliteSqlFunctions: Set<String> = [
        "sqlite3_prepare", "sqlite3_prepare_v2", "sqlite3_prepare_v3",
        "sqlite3_prepare16", "sqlite3_prepare16_v2", "sqlite3_prepare16_v3",
        "sqlite3_exec", "sqlite3_get_table",
    ]
    /// SQLite.swift의 첫 인자가 SQL인 메서드다 — `db.prepare("…")`·`db.run("…")`.
    static let sqliteSwiftSqlMethods: Set<String> = ["prepare", "run", "execute", "scalar"]
    /// SQL 텍스트를 담는 생성자 — `SQLQueryString("…")`·`SQLLiteral("…")`.
    static let sqlConstructors: Set<String> = ["SQLQueryString", "SQLLiteral", "SQL"]
    /// GRDB에서 `table:` 라벨 인자가 관계명인 메서드다.
    static let grdbTableLabelMethods: Set<String> = ["create", "drop", "alter", "rename"]
    /// GRDB에서 첫 번째 무표기 인자가 관계명인 메서드다 — `db.tableExists("users")`.
    static let grdbTableArgMethods: Set<String> = ["tableExists"]
}

/// 호출의 함수 이름 — `NSFetchRequest<Dog>(…)` 같은 제네릭 특수화 노드는 한 겹 벗긴다.
func sqlCallName(of node: FunctionCallExprSyntax) -> String? {
    if let member = node.calledExpression.as(MemberAccessExprSyntax.self) {
        return member.declName.baseName.text
    }
    let called = node.calledExpression.as(GenericSpecializationExprSyntax.self)?.expression
        ?? node.calledExpression
    return called.as(DeclReferenceExprSyntax.self)?.baseName.text
}

/// `Table("…")` 또는 `SQLite.Table("…")` 같은 관계 생성자 호출인지 본다 —
/// 한정 형태는 기본 식별자가 대문자(모듈·타입)일 때만 인정한다.
func isTableConstructorCall(_ call: FunctionCallExprSyntax) -> Bool {
    if let ref = call.calledExpression.as(DeclReferenceExprSyntax.self) {
        return ref.baseName.text == "Table"
    }
    if let member = call.calledExpression.as(MemberAccessExprSyntax.self) {
        return member.declName.baseName.text == "Table"
            && member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text.first?.isUppercase == true
    }
    return false
}
