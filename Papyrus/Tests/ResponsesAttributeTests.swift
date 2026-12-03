import XCTest
@testable import Papyrus

@API
@Mock
protocol RulesService {
    @POST("/intent")
    func createIntent() async throws -> IntentResult

    @GET("/screen")
    @Responses<Screen?>(.on(203, nil), .otherwise())
    func screen() async throws -> Screen?

    @POST("/intent/inline")
    @Responses<IntentResult>(
        .on(202, Processing.self) { .processing($0.paymentIntentId) },
        .on(409, .nothingToPay),
        .otherwise(Intent.self) { .created($0.id) }
    )
    func createIntentInline() async throws -> IntentResult

    @GET("/raw")
    func raw() async throws -> Data

    @GET("/raw/optional")
    func rawOptional() async throws -> Data?
}

final class ResponsesAttributeTests: XCTestCase {
    private func api(_ status: Int, _ body: String?) -> RulesServiceAPI {
        RulesServiceAPI(provider: RuleFixture.provider(status, body))
    }

    func testAttributeRules() async throws {
        let none = try await api(203, #"{"title":"t"}"#).screen()
        XCTAssertNil(none)
        let some = try await api(200, #"{"title":"t"}"#).screen()
        XCTAssertEqual(some, Screen(title: "t"))
    }

    func testAttributeRulesWithClosures() async throws {
        let processing = try await api(202, #"{"paymentIntentId":"p1"}"#).createIntentInline()
        XCTAssertEqual(processing, .processing("p1"))
        let nothing = try await api(409, nil).createIntentInline()
        XCTAssertEqual(nothing, .nothingToPay)
    }

    func testTypeRulesWithoutAttribute() async throws {
        let nothing = try await api(409, nil).createIntent()
        XCTAssertEqual(nothing, .nothingToPay)
        let created = try await api(200, #"{"id":"i1"}"#).createIntent()
        XCTAssertEqual(created, .created("i1"))
    }

    func testRawDataUntouched() async throws {
        let data = try await api(200, "plain text").raw()
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "plain text")
        let optional = try await api(200, "plain text").rawOptional()
        XCTAssertEqual(optional.map { String(decoding: $0, as: UTF8.self) }, "plain text")
    }

    func testMockReturnsDomainResult() async throws {
        let mock = RulesServiceMock()
        mock.mockCreateIntent { .nothingToPay }
        let result = try await mock.createIntent()
        XCTAssertEqual(result, .nothingToPay)
    }
}
