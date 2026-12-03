import XCTest
@testable import Papyrus

extension Signature: KeyedResponse {
    static let responseKey = "signatureRequired"
}

typealias SignedStep<T: Decodable> = KeyedOr<Signature, T>

@API
protocol SignedService {
    @POST("/block")
    func block() async throws -> SignedStep<Intent>

    @POST("/dialog")
    func dialog() async throws -> SignedStep<Intent?>
}

final class KeyedOrTests: XCTestCase {
    private func api(_ status: Int, _ body: String?) -> SignedServiceAPI {
        SignedServiceAPI(provider: RuleFixture.provider(status, body))
    }

    func testKeyedOrKeyed() async throws {
        let step = try await api(202, #"{"signatureRequired":{"preparationId":"p"}}"#).block()
        guard case .keyed(let signature) = step else { return XCTFail("\(step)") }
        XCTAssertEqual(signature.preparationId, "p")
    }

    func testKeyedOrValue() async throws {
        let step = try await api(200, #"{"id":"i"}"#).block()
        guard case .value(let intent) = step else { return XCTFail("\(step)") }
        XCTAssertEqual(intent.id, "i")
    }

    func testKeyedOrOptionalValueEmptyBody() async throws {
        let step = try await api(200, "").dialog()
        guard case .value(let intent) = step else { return XCTFail("\(step)") }
        XCTAssertNil(intent)
    }

    func testKeyedOrNonOptionalEmptyBodyThrows() async {
        do {
            _ = try await api(200, "").block()
            XCTFail("expected a throw")
        } catch {}
    }
}
