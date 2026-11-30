import Foundation
@testable import NudgeCore
import Testing

@Suite struct OrcaRepoListTests {
    let json = Data("""
    {"id": "x", "ok": true, "result": {"repos": [
      {"path": "/src/notes", "displayName": "notes", "kind": "folder"},
      {"path": "/src/api", "displayName": "api",
       "gitRemoteIdentity": {"canonicalKey": "github.com/Acme/API", "remoteName": "origin"}}
    ]}}
    """.utf8)

    @Test func findsTheCheckoutByGitHubRemoteIgnoringCase() throws {
        #expect(try OrcaRepoList.checkout(of: "acme/api", in: json) == "/src/api")
    }

    @Test func returnsNilWhenOrcaDoesNotHaveTheRepo() throws {
        #expect(try OrcaRepoList.checkout(of: "acme/web", in: json) == nil)
    }

    @Test func throwsOnOutputThatIsNotARepoList() {
        #expect(throws: DecodingError.self) { try OrcaRepoList.checkout(of: "acme/api", in: Data("{}".utf8)) }
    }
}
