import Foundation
@_spi(Internal) @testable import RevenueCat
import XCTest

class BackendWorkflowPreviewTests: BaseBackendTests {

    override func createClient() -> MockHTTPClient {
        let client = self.createClient(#file)
        client.disableSnapshotTesting()
        return client
    }

    func testFetchesSelectedVariantWithPreviewToken() async throws {
        let selection = ["variants": "exp=b;second=a", "version": "draft"]
        let path = HTTPRequest.Path.workflowPreview(appUserID: "user", workflowID: "wf", selection: selection)
        self.httpClient.mock(requestPath: path, response: .init(statusCode: .success, response: [
            "action": "inline",
            "data": ["id": "wf", "display_name": "QA", "initial_step_id": "B", "steps": [:], "screens": [:]]
        ]))

        let workflow = try await self.backend.workflowPreview(appUserID: "user", workflowID: "wf",
                                                              token: "token", selection: selection)
        XCTAssertEqual(workflow.initialStepId, "B")

        let call = try XCTUnwrap(self.httpClient.calls.onlyElement)
        XCTAssertEqual(call.headers["X-RC-Workflow-Preview-Token"], "token")
        let url = try XCTUnwrap(call.request.path.url(preferIAMPath: false))
        XCTAssertEqual(url.path, "/v1/subscribers/user/workflows/wf")
        let query = URLComponents(url: url, resolvingAgainstBaseURL: true)?.queryItems
        XCTAssertEqual(query, [URLQueryItem(name: "variants", value: "exp=b;second=a"),
                               URLQueryItem(name: "version", value: "draft")])
        XCTAssertEqual(call.request.path.url(preferIAMPath: true)?.path, "/v1/customer/workflows/wf")
    }

}
