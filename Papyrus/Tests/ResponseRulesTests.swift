import XCTest
@testable import Papyrus

final class ResponseRulesTests: XCTestCase {

    // MARK: Status rules

    func testOnStatusWithBody() async throws {
        let result = try await RuleFixture.respond(202, #"{"paymentIntentId":"p1"}"#, rules: IntentResult.rules)
        XCTAssertEqual(result, .processing("p1"))
    }

    func testOnStatusValue() async throws {
        let result = try await RuleFixture.respond(409, nil, rules: IntentResult.rules)
        XCTAssertEqual(result, .nothingToPay)
    }

    func testOtherwise() async throws {
        let result = try await RuleFixture.respond(200, #"{"id":"i1"}"#, rules: IntentResult.rules)
        XCTAssertEqual(result, .created("i1"))
    }

    // MARK: Errors

    func testUnmatchedStatusErrorRethrows() async {
        do {
            _ = try await RuleFixture.respond(500, nil, rules: IntentResult.rules)
            XCTFail("expected a throw")
        } catch {
            XCTAssertEqual((error as? RuleStatusError)?.httpStatusCode, 500)
        }
    }

    func testNonStatusErrorRethrows() async {
        do {
            _ = try await RuleFixture.respond(200, #"{"id":"i1"}"#, rules: IntentResult.rules, failure: URLError(.notConnectedToInternet))
            XCTFail("expected a throw")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet)
        }
    }

    func testUnmatched2xxThrows() async {
        let rules: [ResponseRule<IntentResult>] = [.on(202, .nothingToPay)]
        do {
            _ = try await RuleFixture.respond(200, #"{"id":"i1"}"#, rules: rules)
            XCTFail("expected a throw")
        } catch {
            XCTAssertTrue(error is PapyrusError, "\(error)")
        }
    }

    // MARK: Key rules

    func testKeyMatches() async throws {
        let result = try await RuleFixture.respond(202, #"{"signatureRequired":{"preparationId":"p"}}"#, rules: Challenge.rules)
        XCTAssertEqual(result, .challenge("p"))
    }

    func testKeyOnNonObjectFallsThrough() async throws {
        let rules: [ResponseRule<[Int]>] = [.key("signatureRequired", [Int].self) { _ in [] }, .otherwise()]
        let result = try await RuleFixture.respond(200, "[1]", rules: rules)
        XCTAssertEqual(result, [1])
    }

    func testKeyKeepsNumberDigits() async throws {
        let rules: [ResponseRule<Decimal>] = [.key("signatureRequired", Amount.self) { $0.amount }]
        let result = try await RuleFixture.respond(202, #"{"signatureRequired":{"amount":19.99}}"#, rules: rules)
        XCTAssertEqual(result, Decimal(string: "19.99"))
    }

    // MARK: Empty bodies

    func testEmptyBodyGoesThroughModifierDecoder() async {
        let provider = RuleFixture.provider(200, "")
            .modifyRequests { $0.responseBodyDecoder = RejectingDecoder() }
        var req = provider.newBuilder(method: "GET", path: "/x")
        do {
            _ = try await provider.response(&req, rules: [ResponseRule<Screen>.otherwise()])
            XCTFail("expected a throw")
        } catch {
            XCTAssertTrue(error is RejectingDecoder.Rejected, "\(error)")
        }
    }

    func testOptionalOutputEmptyBodyIsNil() async throws {
        let rules: [ResponseRule<Screen?>] = [.otherwise()]
        let result = try await RuleFixture.respond(200, "", rules: rules)
        XCTAssertNil(result)
    }

    func testNonOptionalEmptyBodyThrows() async {
        let rules: [ResponseRule<Screen>] = [.otherwise()]
        do {
            _ = try await RuleFixture.respond(200, "", rules: rules)
            XCTFail("expected a throw")
        } catch {}
    }

    // MARK: Decoder

    func testRulesUseModifierDecoder() async {
        let provider = RuleFixture.provider(200, #"{"id":"i1"}"#)
            .modifyRequests { $0.responseBodyDecoder = RejectingDecoder() }
        var req = provider.newBuilder(method: "GET", path: "/x")
        do {
            _ = try await provider.response(&req, rules: IntentResult.rules)
            XCTFail("expected a throw")
        } catch {
            XCTAssertTrue(error is RejectingDecoder.Rejected, "\(error)")
        }
    }

    // MARK: Endpoints without rules

    func testPlainOverloadsUnchanged() async throws {
        let provider = RuleFixture.provider(200, #"{"id":"i1"}"#)
        var req = provider.newBuilder(method: "GET", path: "/x")
        let intent = try await provider.response(&req, as: Intent.self)
        XCTAssertEqual(intent.id, "i1")

        let empty = RuleFixture.provider(204, nil)
        var optionalReq = empty.newBuilder(method: "GET", path: "/x")
        let none = try await empty.response(&optionalReq, as: Intent?.self)
        XCTAssertNil(none)

        let raw = RuleFixture.provider(200, "plain text")
        var rawReq = raw.newBuilder(method: "GET", path: "/x")
        let data = try await raw.response(&rawReq, as: Data.self)
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "plain text")
    }

    func testResponseDecodableUsesTypeRules() async throws {
        let provider = RuleFixture.provider(202, #"{"paymentIntentId":"p1"}"#)
        var req = provider.newBuilder(method: "POST", path: "/x")
        let result = try await provider.response(&req, as: IntentResult.self)
        XCTAssertEqual(result, .processing("p1"))
    }

    func testDecodableResponseDecodableUsesTypeRules() async throws {
        let provider = RuleFixture.provider(202, #""created""#)
        var req = provider.newBuilder(method: "POST", path: "/x")
        let result = try await provider.response(&req, as: Phase.self)
        XCTAssertEqual(result, .pending)
    }
}

struct Amount: Decodable, Sendable { let amount: Decimal }

/// Decodable as well as rule-described: the rules win.
enum Phase: String, Decodable, ResponseDecodable, Equatable {
    case created, pending

    static var responses: [ResponseRule<Phase>] { [.on(202, .pending), .otherwise()] }
}

// MARK: - Fixtures shared by the response-rule tests

struct Intent: Decodable, Sendable { let id: String }
struct Processing: Decodable, Sendable { let paymentIntentId: String }
struct Screen: Decodable, Sendable, Equatable { let title: String }
struct Signature: Decodable, Sendable { let preparationId: String }

enum IntentResult: ResponseDecodable, Sendable, Equatable {
    case created(String), processing(String), nothingToPay

    static let rules: [ResponseRule<IntentResult>] = [
        .on(202, Processing.self) { .processing($0.paymentIntentId) },
        .on(409, .nothingToPay),
        .otherwise(Intent.self) { .created($0.id) },
    ]

    static var responses: [ResponseRule<IntentResult>] { rules }
}

enum Challenge: Sendable, Equatable {
    case challenge(String), done(String)

    static let rules: [ResponseRule<Challenge>] = [
        .key("signatureRequired", Signature.self) { .challenge($0.preparationId) },
        .otherwise(Intent.self) { .done($0.id) },
    ]
}

struct RuleStatusError: HTTPStatusError { let httpStatusCode: Int? }

struct RejectingDecoder: HTTPBodyDecoder {
    struct Rejected: Error {}
    func decode<D: Decodable>(_ type: D.Type, from: Data) throws -> D { throw Rejected() }
    func with(keyMapping: KeyMapping) -> RejectingDecoder { self }
}

enum RuleFixture {
    /// A provider whose service answers `status` with `body`; an interceptor throws a status error for non-2xx,
    /// as an app's error interceptor does, or `failure` when given.
    static func provider(
        _ status: Int,
        _ body: String?,
        headers: [String: String] = [:],
        failure: (any Error & Sendable)? = nil
    ) -> Provider {
        Provider(
            baseURL: "https://example.com",
            http: RuleService(status: status, body: body, headers: headers),
            interceptors: [RuleInterceptor(failure: failure)]
        )
    }

    static func respond<T>(
        _ status: Int,
        _ body: String?,
        rules: [ResponseRule<T>],
        headers: [String: String] = [:],
        failure: (any Error & Sendable)? = nil
    ) async throws -> T {
        let provider = provider(status, body, headers: headers, failure: failure)
        var req = provider.newBuilder(method: "GET", path: "/x")
        return try await provider.response(&req, rules: rules)
    }
}

struct RuleService: HTTPService {
    let status: Int
    let body: String?
    var headers: [String: String] = [:]

    func build(method: String, url: URL, headers: [String: String], body: Data?) -> any PapyrusRequest {
        RuleRequest(url: url, method: method, headers: headers, body: body)
    }

    func request(_ req: any PapyrusRequest) async -> any PapyrusResponse {
        RuleResponse(request: req, body: body.map { Data($0.utf8) }, headers: headers, statusCode: status)
    }
}

struct RuleRequest: PapyrusRequest {
    var url: URL?
    var method: String
    var headers: [String: String]
    var body: Data?
}

struct RuleResponse: PapyrusResponse {
    var request: (any PapyrusRequest)?
    var body: Data?
    var headers: [String: String]?
    var statusCode: Int?
    var error: (any Error)?
}

struct RuleInterceptor: Interceptor {
    let failure: (any Error & Sendable)?

    func intercept(req: any PapyrusRequest, next: Next) async throws -> any PapyrusResponse {
        if let failure { throw failure }
        let res = try await next(req)
        if let code = res.statusCode, !(200..<300).contains(code) {
            throw RuleStatusError(httpStatusCode: code)
        }
        return res
    }
}
