import Foundation

// MARK: Status errors

/// An error that knows the HTTP status it came from. A status-only rule can turn
/// such an error into a result, for statuses an interceptor already turned into errors.
public protocol HTTPStatusError: Error {
    var httpStatusCode: Int? { get }
}

extension PapyrusError: HTTPStatusError {
    public var httpStatusCode: Int? { response?.statusCode }
}

// MARK: Rules

#if compiler(>=6.2)
/// A body a rule decodes. Its metatype is sendable, since rule closures capture it.
public typealias RuleDecodable = Decodable & SendableMetatype
#else
public typealias RuleDecodable = Decodable
#endif

/// What a rule sees of a response. A status that arrived as an error has no body and no headers.
public struct ResponseContext {
    public let statusCode: Int
    public let headers: [String: String]
    public let body: Data?
    let decoder: any HTTPBodyDecoder

    /// The value of the header `name`, matched case-insensitively.
    public func header(_ name: String) -> String? {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    var isSuccess: Bool { (200..<300).contains(statusCode) }

    func decode<B: Decodable>(_ type: B.Type) throws -> B {
        // An optional keeps Papyrus' own rule: an empty body is nil.
        if body?.isEmpty ?? true, let absent = (B.self as? any AbsentDecodable.Type)?.absent as? B {
            return absent
        }
        // Any other empty body still goes to the decoder, so a provider's error mapping applies.
        return try decoder.decode(type, from: body ?? Data())
    }

    /// The value under the top-level `key`, decoded from the original bytes so numbers keep their digits.
    func decode<B: Decodable>(_ type: B.Type, at key: String) throws -> B {
        try KeyedValueKey.$key.withValue(key) {
            try decoder.decode(KeyedValue<B>.self, from: body ?? Data()).value
        }
    }

    /// The top-level JSON object of the body, nil when the body is not one.
    var jsonObject: [String: Any]? {
        body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
}

/// One way a response becomes an `Output`. Rules are tried in order; the first match wins.
public struct ResponseRule<Output>: Sendable {
    let matches: @Sendable (ResponseContext) -> Bool
    let make: @Sendable (ResponseContext) throws -> Output
    /// True when the rule needs only the status, so it may also match a status carried by an error.
    let statusOnly: Bool
}

extension ResponseRule {
    static func value(
        statusOnly: Bool,
        _ matches: @escaping @Sendable (ResponseContext) -> Bool,
        _ value: @escaping @Sendable () -> Output
    ) -> Self {
        Self(matches: matches, make: { _ in value() }, statusOnly: statusOnly)
    }

    static func decoded<B: RuleDecodable>(
        _ matches: @escaping @Sendable (ResponseContext) -> Bool,
        _ map: @escaping @Sendable (B) throws -> Output
    ) -> Self {
        Self(matches: matches, make: { try map($0.decode(B.self)) }, statusOnly: false)
    }
}

// MARK: Status codes

public extension ResponseRule {
    /// `code` gives `value`, whether it arrives as a response or as an `HTTPStatusError`.
    static func on(_ code: Int, _ value: @autoclosure @escaping @Sendable () -> Output) -> Self {
        .value(statusOnly: true, { $0.statusCode == code }, value)
    }

    /// `code` with a body decoded as `B`, then mapped.
    static func on<B: RuleDecodable>(_ code: Int, _ type: B.Type, _ map: @escaping @Sendable (B) throws -> Output) -> Self {
        .decoded({ $0.statusCode == code }, map)
    }

    /// Any of `codes` gives `value`, whether it arrives as a response or as an `HTTPStatusError`.
    static func on(_ codes: [Int], _ value: @autoclosure @escaping @Sendable () -> Output) -> Self {
        .value(statusOnly: true, { codes.contains($0.statusCode) }, value)
    }

    /// Any of `codes` with a body decoded as `B`, then mapped.
    static func on<B: RuleDecodable>(_ codes: [Int], _ type: B.Type, _ map: @escaping @Sendable (B) throws -> Output) -> Self {
        .decoded({ codes.contains($0.statusCode) }, map)
    }

    /// A code in `codes` gives `value`, whether it arrives as a response or as an `HTTPStatusError`.
    static func on(_ codes: Range<Int>, _ value: @autoclosure @escaping @Sendable () -> Output) -> Self {
        .value(statusOnly: true, { codes.contains($0.statusCode) }, value)
    }

    /// A code in `codes` with a body decoded as `B`, then mapped.
    static func on<B: RuleDecodable>(_ codes: Range<Int>, _ type: B.Type, _ map: @escaping @Sendable (B) throws -> Output) -> Self {
        .decoded({ codes.contains($0.statusCode) }, map)
    }

    /// A code in `codes` gives `value`, whether it arrives as a response or as an `HTTPStatusError`.
    static func on(_ codes: ClosedRange<Int>, _ value: @autoclosure @escaping @Sendable () -> Output) -> Self {
        .value(statusOnly: true, { codes.contains($0.statusCode) }, value)
    }

    /// A code in `codes` with a body decoded as `B`, then mapped.
    static func on<B: RuleDecodable>(
        _ codes: ClosedRange<Int>,
        _ type: B.Type,
        _ map: @escaping @Sendable (B) throws -> Output
    ) -> Self {
        .decoded({ codes.contains($0.statusCode) }, map)
    }
}

// MARK: Headers, predicates, field values, empty bodies

public extension ResponseRule {
    /// The response carries the header `name` (case-insensitive), or carries it with exactly `equals`.
    /// Matches any status that reaches the rules.
    static func header(
        _ name: String,
        equals expected: String? = nil,
        _ value: @autoclosure @escaping @Sendable () -> Output
    ) -> Self {
        .value(statusOnly: false, { Self.hasHeader($0, name, expected) }, value)
    }

    /// As `header(_:equals:_:)`, with the body decoded as `B`, then mapped.
    static func header<B: RuleDecodable>(
        _ name: String,
        equals expected: String? = nil,
        _ type: B.Type,
        _ map: @escaping @Sendable (B) throws -> Output
    ) -> Self {
        .decoded({ Self.hasHeader($0, name, expected) }, map)
    }

    /// Any condition over status, headers and body. Never matches a status carried by an error.
    static func when(
        _ predicate: @escaping @Sendable (ResponseContext) -> Bool,
        _ value: @autoclosure @escaping @Sendable () -> Output
    ) -> Self {
        .value(statusOnly: false, predicate, value)
    }

    /// As `when(_:_:)`, with the body decoded as `B`, then mapped.
    static func when<B: RuleDecodable>(
        _ predicate: @escaping @Sendable (ResponseContext) -> Bool,
        _ type: B.Type,
        _ map: @escaping @Sendable (B) throws -> Output
    ) -> Self {
        .decoded(predicate, map)
    }

    /// A 2xx JSON object whose top-level `key` holds the string `expected`; the whole body is decoded as `B`.
    static func field<B: RuleDecodable>(
        _ key: String,
        equals expected: String,
        _ type: B.Type,
        _ map: @escaping @Sendable (B) throws -> Output
    ) -> Self {
        .decoded({ $0.isSuccess && $0.jsonObject?[key] as? String == expected }, map)
    }

    /// A 2xx with an empty or absent body gives `value`.
    static func empty(_ value: @autoclosure @escaping @Sendable () -> Output) -> Self {
        .value(statusOnly: false, { $0.isSuccess && $0.body?.isEmpty ?? true }, value)
    }

    private static func hasHeader(_ context: ResponseContext, _ name: String, _ expected: String?) -> Bool {
        guard let actual = context.header(name) else { return false }
        return expected.map { $0 == actual } ?? true
    }
}

// MARK: Keys and defaults

public extension ResponseRule {
    /// A 2xx body that is a JSON object holding `key`; the value under it is decoded as `B`, then mapped.
    static func key<B: RuleDecodable>(
        _ key: String,
        _ type: B.Type,
        _ map: @escaping @Sendable (B) throws -> Output
    ) -> Self {
        Self(
            matches: { ctx in
                (200..<300).contains(ctx.statusCode) && ctx.jsonObject?[key] != nil
            },
            make: { try map($0.decode(B.self, at: key)) },
            statusOnly: false
        )
    }

    /// Any 2xx body decoded as `B`, then mapped.
    static func otherwise<B: RuleDecodable>(_ type: B.Type, _ map: @escaping @Sendable (B) throws -> Output) -> Self {
        Self(
            matches: { (200..<300).contains($0.statusCode) },
            make: { try map($0.decode(B.self)) },
            statusOnly: false
        )
    }
}

public extension ResponseRule where Output: RuleDecodable {
    /// Any 2xx body decoded as the output itself; an optional output is nil for an empty body.
    static func otherwise() -> Self {
        otherwise(Output.self) { $0 }
    }
}

/// A result type that declares how a response becomes it. An endpoint returning it needs no `@Responses`.
public protocol ResponseDecodable {
    static var responses: [ResponseRule<Self>] { get }
}

/// Decodes one top-level key of an object. The key rides in a task local: `Decodable` takes no arguments.
struct KeyedValue<B: Decodable>: Decodable {
    let value: B

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: AnyCodingKey.self)
        value = try container.decode(B.self, forKey: AnyCodingKey(KeyedValueKey.key))
    }
}

enum KeyedValueKey {
    @TaskLocal static var key = ""
}

struct AnyCodingKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init(_ string: String) { stringValue = string }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

protocol AbsentDecodable {
    static var absent: Self { get }
}

extension Optional: AbsentDecodable {
    static var absent: Self { nil }
}

// MARK: Provider

public extension Provider {
    /// A raw body, as `PapyrusResponse.decode(Data.self, using:)`.
    func response(_ req: inout RequestBuilder, as type: Data.Type) async throws -> Data {
        try await request(&req).decode(Data.self, using: req.responseBodyDecoder)
    }

    /// A raw body or nil, as `PapyrusResponse.decode(Data?.self, using:)`.
    func response(_ req: inout RequestBuilder, as type: Data?.Type) async throws -> Data? {
        try await request(&req).decode(Data?.self, using: req.responseBodyDecoder)
    }

    func response<T: Decodable>(_ req: inout RequestBuilder, as type: T.Type) async throws -> T {
        let res = try await request(&req)
        try res.validate()
        return try res.decode(T.self, using: req.responseBodyDecoder)
    }

    /// Keeps the optional overload of `decode`: an empty body is nil.
    func response<T: Decodable>(_ req: inout RequestBuilder, as type: T?.Type) async throws -> T? {
        let res = try await request(&req)
        try res.validate()
        return try res.decode(T?.self, using: req.responseBodyDecoder)
    }

    func response<T: ResponseDecodable>(_ req: inout RequestBuilder, as type: T.Type) async throws -> T {
        try await response(&req, rules: T.responses)
    }

    /// A type that is both decodable and rule-described follows its rules.
    func response<T: Decodable & ResponseDecodable>(_ req: inout RequestBuilder, as type: T.Type) async throws -> T {
        try await response(&req, rules: T.responses)
    }

    /// Runs the request and returns the first matching rule's output.
    /// A thrown `HTTPStatusError` is matched against status-only rules and rethrown when none matches.
    /// A response no rule matches throws: through `validate()` for a non-2xx status, else a `PapyrusError`.
    func response<T>(_ req: inout RequestBuilder, rules: [ResponseRule<T>]) async throws -> T {
        let res: any PapyrusResponse
        do {
            res = try await request(&req)
        } catch let error as any HTTPStatusError {
            guard let code = error.httpStatusCode else { throw error }
            let context = ResponseContext(statusCode: code, headers: [:], body: nil, decoder: req.responseBodyDecoder)
            guard let rule = rules.first(where: { $0.statusOnly && $0.matches(context) }) else { throw error }
            return try rule.make(context)
        }
        if let error = res.error { throw error }
        // Read after `request`: provider modifiers run inside it and may replace the decoder.
        let context = ResponseContext(
            statusCode: res.statusCode ?? 0,
            headers: res.headers ?? [:],
            body: res.body,
            decoder: req.responseBodyDecoder
        )
        guard let rule = rules.first(where: { $0.matches(context) }) else {
            try res.validate()
            throw PapyrusError("No response rule matched status \(context.statusCode).", res.request, res)
        }
        return try rule.make(context)
    }
}
