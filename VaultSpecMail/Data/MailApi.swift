import Foundation
import VaultSpecAccount

/// The Mail API said no: its status, error code and the message to show.
struct MailError: Error, LocalizedError {
    let status: Int
    let code: String
    let message: String
    var errorDescription: String? { message }
}

/// The Mail API couldn't be reached.
struct MailOffline: Error, LocalizedError {
    var errorDescription: String? { "Can't reach VaultSpec Mail. Check your connection." }
}

/// Talks to the Mail API with the account's session, renewing it once when Cloud says it expired. The same as the
/// web's live/api.ts and Android's MailApi. Only ciphertext and public keys cross this line.
final class MailApi {
    private let base: URL
    private let session: () -> AccountSession
    private let renew: (AccountSession) async throws -> AccountSession
    private let http: URLSession

    init(baseURL: URL, session: @escaping () -> AccountSession, renew: @escaping (AccountSession) async throws -> AccountSession) {
        base = baseURL
        self.session = session
        self.renew = renew
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        config.urlCache = nil
        http = URLSession(configuration: config)
    }

    private func send(_ method: String, _ path: String, _ body: JSON?) async throws -> (Data, Int) {
        guard let url = URL(string: base.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path) else { throw MailOffline() }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(session().accessToken)", forHTTPHeaderField: "Authorization")
        // GET and DELETE carry no body (Fastify rejects an empty one labelled JSON); others send {} at least
        if method != "GET", method != "DELETE" {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = (body ?? .object([:])).data
        }
        do {
            let (data, response) = try await http.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch {
            throw MailOffline()
        }
    }

    private func go(_ method: String, _ path: String, _ body: JSON?) async throws -> Data {
        var (data, status) = try await send(method, path, body)
        if status == 401 {
            _ = try await renew(session())
            (data, status) = try await send(method, path, body)
        }
        guard (200..<300).contains(status) else {
            let e = (try? JSON.parse(data)) ?? .object([:])
            throw MailError(status: status, code: e["error"]?.string ?? "error", message: e["message"]?.string ?? "Mail returned \(status)")
        }
        return data
    }

    @discardableResult
    func json(_ method: String, _ path: String, _ body: JSON? = nil) async throws -> JSON {
        try JSON.parse(try await go(method, path, body))
    }

    func bytes(_ path: String) async throws -> Data { try await go("GET", path, nil) }
}
