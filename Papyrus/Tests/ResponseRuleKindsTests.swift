import XCTest
@testable import Papyrus

final class ResponseRuleKindsTests: XCTestCase {

    // MARK: Code lists and ranges

    func testOnCodeList() async throws {
        let rules: [ResponseRule<String>] = [.on([202, 203], "pending"), .otherwise(Intent.self) { $0.id }]
        let result = try await RuleFixture.respond(203, #"{"id":"i"}"#, rules: rules)
        XCTAssertEqual(result, "pending")
    }

    func testOnRangeFromError() async throws {
        let rules: [ResponseRule<String>] = [.on(400..<500, "client"), .otherwise(Intent.self) { $0.id }]
        let result = try await RuleFixture.respond(404, nil, rules: rules)
        XCTAssertEqual(result, "client")
    }

    func testOnClosedRange() async throws {
        let rules: [ResponseRule<String>] = [.on(200...299, Intent.self) { "ok \($0.id)" }]
        let result = try await RuleFixture.respond(201, #"{"id":"i"}"#, rules: rules)
        XCTAssertEqual(result, "ok i")
    }

    // MARK: Headers

    func testHeaderPresent() async throws {
        let rules: [ResponseRule<String>] = [.header("X-Deprecated", "old"), .otherwise(Intent.self) { $0.id }]
        let result = try await RuleFixture.respond(200, #"{"id":"i"}"#, rules: rules, headers: ["X-Deprecated": "1"])
        XCTAssertEqual(result, "old")
    }

    func testHeaderEqualsIsCaseInsensitiveName() async throws {
        let rules: [ResponseRule<String>] = [.header("X-Mode", equals: "async", "queued"), .otherwise(Intent.self) { $0.id }]
        let result = try await RuleFixture.respond(200, #"{"id":"i"}"#, rules: rules, headers: ["x-mode": "async"])
        XCTAssertEqual(result, "queued")
    }

    func testHeaderValueMismatchFallsThrough() async throws {
        let rules: [ResponseRule<String>] = [.header("X-Mode", equals: "async", "queued"), .otherwise(Intent.self) { $0.id }]
        let result = try await RuleFixture.respond(200, #"{"id":"i"}"#, rules: rules, headers: ["X-Mode": "sync"])
        XCTAssertEqual(result, "i")
    }

    func testHeaderWithBody() async throws {
        let rules: [ResponseRule<String>] = [
            .header("X-Mode", equals: "async", Processing.self) { "queued \($0.paymentIntentId)" },
            .otherwise(Intent.self) { $0.id },
        ]
        let result = try await RuleFixture.respond(200, #"{"paymentIntentId":"p"}"#, rules: rules, headers: ["X-Mode": "async"])
        XCTAssertEqual(result, "queued p")
    }

    // MARK: Predicates

    func testWhenPredicate() async throws {
        let rules: [ResponseRule<String>] = [
            .when({ $0.statusCode == 200 && $0.header("X-Cache") == "HIT" }, "cached"),
            .otherwise(Intent.self) { $0.id },
        ]
        let hit = try await RuleFixture.respond(200, #"{"id":"i"}"#, rules: rules, headers: ["X-Cache": "HIT"])
        XCTAssertEqual(hit, "cached")
        let miss = try await RuleFixture.respond(200, #"{"id":"i"}"#, rules: rules, headers: ["X-Cache": "MISS"])
        XCTAssertEqual(miss, "i")
    }

    func testWhenWithBody() async throws {
        let rules: [ResponseRule<String>] = [.when({ $0.statusCode == 201 }, Intent.self) { "new \($0.id)" }]
        let result = try await RuleFixture.respond(201, #"{"id":"i"}"#, rules: rules)
        XCTAssertEqual(result, "new i")
    }

    func testWhenIgnoresThrownStatus() async {
        let rules: [ResponseRule<String>] = [.when({ $0.statusCode == 409 }, "conflict")]
        do {
            _ = try await RuleFixture.respond(409, nil, rules: rules)
            XCTFail("expected a throw")
        } catch {
            XCTAssertEqual((error as? RuleStatusError)?.httpStatusCode, 409)
        }
    }

    // MARK: Field values

    func testFieldEquals() async throws {
        let rules: [ResponseRule<String>] = [
            .field("type", equals: "card", Card.self) { "card \($0.last4)" },
            .otherwise(Intent.self) { $0.id },
        ]
        let result = try await RuleFixture.respond(200, #"{"type":"card","last4":"1234"}"#, rules: rules)
        XCTAssertEqual(result, "card 1234")
    }

    func testFieldOtherValueFallsThrough() async throws {
        let rules: [ResponseRule<String>] = [
            .field("type", equals: "card", Card.self) { "card \($0.last4)" },
            .otherwise(Intent.self) { $0.id },
        ]
        let result = try await RuleFixture.respond(200, #"{"type":"bank","id":"b"}"#, rules: rules)
        XCTAssertEqual(result, "b")
    }

    // MARK: Empty bodies

    func testEmptyBody() async throws {
        let rules: [ResponseRule<String>] = [.empty("none"), .otherwise(Intent.self) { $0.id }]
        let result = try await RuleFixture.respond(200, "", rules: rules)
        XCTAssertEqual(result, "none")
    }

    func testEmptyIgnoresNonEmpty() async throws {
        let rules: [ResponseRule<String>] = [.empty("none"), .otherwise(Intent.self) { $0.id }]
        let result = try await RuleFixture.respond(200, #"{"id":"i"}"#, rules: rules)
        XCTAssertEqual(result, "i")
    }
}

struct Card: Decodable, Sendable { let last4: String }
