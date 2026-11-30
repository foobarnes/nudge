import Foundation

/// Reads `orca repo list --json`, so a terminal action can open in Orca's checkout of the PR's repo.
public enum OrcaRepoList {
    private struct Reply: Decodable {
        struct Result: Decodable { let repos: [Repo] }
        struct Repo: Decodable {
            let path: String
            let gitRemoteIdentity: Remote?
        }
        struct Remote: Decodable { let canonicalKey: String }
        let result: Result
    }

    /// The local path of the Orca repo whose remote is `github.com/<repo>`, or nil when Orca doesn't have it.
    /// Throws when the output isn't a repo list.
    public static func checkout(of repo: String, in json: Data) throws -> String? {
        let key = "github.com/" + repo.lowercased()
        return try JSONDecoder().decode(Reply.self, from: json).result.repos
            .first { $0.gitRemoteIdentity?.canonicalKey.lowercased() == key }?.path
    }
}
