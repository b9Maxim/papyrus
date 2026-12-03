import Foundation

/// A body type recognised by one top-level key of the response object, e.g. a challenge
/// (`{"signatureRequired": {…}}`) that comes instead of the final result.
public protocol KeyedResponse: RuleDecodable {
    static var responseKey: String { get }
}

/// A 2xx body that is either the object under `Keyed.responseKey` or the final `Value`.
/// An optional `Value` is nil for an empty body.
public enum KeyedOr<Keyed: KeyedResponse, Value: RuleDecodable>: ResponseDecodable {
    case keyed(Keyed)
    case value(Value)

    public static var responses: [ResponseRule<Self>] {
        // Closures, not `Self.keyed`: generic case constructors are not `@Sendable`.
        [
            .key(Keyed.responseKey, Keyed.self) { .keyed($0) },
            .otherwise(Value.self) { .value($0) },
        ]
    }
}

extension KeyedOr: Sendable where Keyed: Sendable, Value: Sendable {}
