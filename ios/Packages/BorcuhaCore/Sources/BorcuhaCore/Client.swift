import Foundation
import os

struct Session: Decodable, Sendable {
    let accessToken: String
    let refreshToken: String
    var user: Account
}

struct Items<Item: Decodable>: Decodable {
    let items: [Item]
}

struct OK: Decodable {
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard try container.decode(Bool.self, forKey: .ok) else {
            throw DecodingError.dataCorruptedError(forKey: .ok, in: container, debugDescription: "Expected success")
        }
    }

    private enum CodingKeys: String, CodingKey { case ok }
}

struct NoBody: Encodable {}

private struct ErrorEnvelope: Decodable {
    struct Details: Decodable {
        let code: String
        let message: String
    }

    let error: Details
}

public actor BorcuhaClient {
    public final class LoginAttempt: Sendable {
        private enum State: Sendable {
            case pending, cancelled, committed(Account)
        }

        private let state = OSAllocatedUnfairLock(initialState: State.pending)

        public init() {}

        /// Cancels this attempt or returns the account if persistence already won the race.
        public func cancelUnlessCommitted() -> Account? {
            state.withLock {
                if case .committed(let account) = $0 { return account }
                $0 = .cancelled
                return nil
            }
        }

        fileprivate func commit(_ account: Account, save: () throws -> Void) throws {
            try state.withLockUnchecked {
                guard case .pending = $0 else { throw CancellationError() }
                try Task.checkCancellation()
                try save()
                $0 = .committed(account)
            }
        }
    }

    /// Signals that the server definitively rejected a session. Consume from the account owner.
    public nonisolated let sessionInvalidations: AsyncStream<UUID>

    private let baseURL: URL
    private let transport: any BorcuhaTransport
    private let tokenStore: any RefreshTokenStore
    private let registrationStore: any RefreshTokenStore
    private var session: Session?
    private var needsRefreshTokenSave = false
    private var generation = UUID()
    private var expiredGeneration: UUID?
    private let sessionInvalidationContinuation: AsyncStream<UUID>.Continuation
    private var suppressRestore = false
    private var pendingRefresh: (id: UUID, task: Task<Session, Error>)?

    public init(
        baseURL: URL,
        transport: any BorcuhaTransport = URLSessionTransport(),
        tokenStore: (any RefreshTokenStore)? = nil,
        registrationStore: (any RefreshTokenStore)? = nil
    ) {
        (sessionInvalidations, sessionInvalidationContinuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        self.baseURL = baseURL
        self.transport = transport
        self.tokenStore = tokenStore ?? KeychainRefreshTokenStore(account: baseURL.absoluteString)
        self.registrationStore = registrationStore ?? KeychainRefreshTokenStore(
            service: "ru.iborcuha.app.registration", account: Self.originIdentifier(for: baseURL)
        )
    }

    deinit { sessionInvalidationContinuation.finish() }

    public var currentSessionInvalidation: UUID? { session == nil ? expiredGeneration : nil }

    private static func originIdentifier(for url: URL) -> String {
        guard var origin = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url.absoluteString }
        let scheme = origin.scheme?.lowercased()
        let host = origin.host?.lowercased()
        origin.scheme = scheme
        origin.host = host
        origin.path = ""
        if (scheme == "https" && origin.port == 443) || (scheme == "http" && origin.port == 80) {
            origin.port = nil
        }
        return origin.string ?? url.absoluteString
    }

    public static func isSupportedBaseURL(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = components.host?.lowercased(), !host.isEmpty,
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil
        else { return false }
        if components.scheme?.lowercased() == "https" { return true }
        #if DEBUG
        return components.scheme?.lowercased() == "http" && ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
        #else
        return false
        #endif
    }

    public func register(
        email: String, password: String, name: String, isCoach: Bool = false
    ) async throws -> Registration {
        struct Input: Encodable { let email: String; let password: String; let name: String; let isCoach: Bool }
        let result: Registration = try await send("POST", ["auth", "register"], body: Input(
            email: email, password: password, name: name, isCoach: isCoach
        ))
        if let attempt = result.registrationAttempt, !attempt.isEmpty {
            let pending = PendingRegistration(email: result.email, registrationAttempt: attempt)
            let data = try JSONEncoder().encode(pending)
            try registrationStore.save(String(decoding: data, as: UTF8.self))
        }
        return result
    }

    public func pendingRegistration() throws -> PendingRegistration? {
        guard let value = try registrationStore.read() else { return nil }
        do {
            return try JSONDecoder().decode(PendingRegistration.self, from: Data(value.utf8))
        } catch {
            throw BorcuhaError.credentialsUnavailable
        }
    }

    public func verify(token: String, password: String? = nil) async throws {
        struct Input: Encodable {
            let token: String
            let registrationAttempt: String?
            let password: String?
        }
        struct Verification: Decodable { let ok: Bool; let email: String? }
        let pending = try? pendingRegistration()
        let input = Input(token: token, registrationAttempt: pending?.registrationAttempt, password: password)
        let result: Verification = try await send("POST", ["auth", "verify"], body: input)
        guard result.ok else { throw BorcuhaError.invalidResponse }
        if let email = result.email { clearPendingRegistration(for: email) }
    }

    private func clearPendingRegistration(for email: String) {
        if let pending = try? pendingRegistration(), pending.email.caseInsensitiveCompare(email) == .orderedSame {
            try? registrationStore.clear()
        }
    }

    public func login(email: String, password: String, attempt: LoginAttempt = .init()) async throws -> Account {
        let started = generation
        struct Input: Encodable { let email: String; let password: String }
        let result: Session = try await send("POST", ["auth", "login"], body: Input(email: email, password: password))
        // A successful explicit login can replace the prior session when its refresh expires.
        if expiredGeneration != started || session != nil { try checkGeneration(started) }
        try attempt.commit(result.user) {
            try tokenStore.save(result.refreshToken, accountID: result.user.id)
            generation = UUID()
            pendingRefresh = nil
            suppressRestore = false
            needsRefreshTokenSave = false
            session = result
        }
        clearPendingRegistration(for: result.user.email)
        return result.user
    }

    public func restoreSession() async throws -> Account? {
        try Task.checkCancellation()
        if let session {
            try persistRotatedTokenIfNeeded()
            return session.user
        }
        do {
            return try await refreshSession().user
        } catch BorcuhaError.unauthenticated {
            return nil
        }
    }

    public func refresh() async throws -> Account {
        try await refreshSession().user
    }

    public func logout() async throws {
        let localToken = Result { try session?.refreshToken ?? tokenStore.read() }
        var storageError: (any Error)?
        do { try clearSession() } catch { storageError = error }
        // The server revokes the entire session, including tokens rotated during this request.
        if let token = try? localToken.get() {
            let _: OK = try await send("POST", ["auth", "logout"], body: RefreshInput(refreshToken: token))
        }
        if let storageError { throw storageError }
        _ = try localToken.get()
    }

    private struct RefreshInput: Encodable, Sendable {
        let refreshToken: String
    }

    private func refreshSession() async throws -> Session {
        if needsRefreshTokenSave, let session {
            try persistRotatedTokenIfNeeded()
            return session
        }
        let started = generation
        let refresh: (id: UUID, task: Task<Session, Error>)
        if let pendingRefresh {
            refresh = pendingRefresh
        } else {
            guard !suppressRestore, let token = try session?.refreshToken ?? tokenStore.read() else {
                throw BorcuhaError.unauthenticated
            }
            let task = Task {
                let updated: Session = try await send("POST", ["auth", "refresh"], body: RefreshInput(refreshToken: token))
                return updated
            }
            refresh = (UUID(), task)
            pendingRefresh = refresh
        }
        let result = await refresh.task.result
        try checkGeneration(started)
        switch result {
        case .success(let updated):
            if pendingRefresh?.id == refresh.id {
                pendingRefresh = nil
                session = updated
                needsRefreshTokenSave = true
            }
            try persistRotatedTokenIfNeeded()
            try Task.checkCancellation()
            return session ?? updated
        case .failure(let error):
            if pendingRefresh?.id == refresh.id {
                pendingRefresh = nil
                if let failure = error as? BorcuhaError, case .server(let status, _, _) = failure,
                   status == 401 || status == 403 {
                    // The server already rejected this token. Keep the session invalid even
                    // if the device temporarily cannot delete its Keychain entry.
                    try? clearSession(expired: true)
                    throw BorcuhaError.unauthenticated
                }
            }
            throw error
        }
    }

    private func persistRotatedTokenIfNeeded() throws {
        guard needsRefreshTokenSave, let session else { return }
        // The server already rotated the credential. Retrying a failed Keychain write
        // must reuse the response, since replaying the old token revokes the session.
        try tokenStore.save(session.refreshToken, accountID: session.user.id)
        needsRefreshTokenSave = false
    }

    private func clearSession(expired: Bool = false) throws {
        expiredGeneration = expired ? generation : nil
        generation = UUID()
        pendingRefresh = nil
        suppressRestore = true
        needsRefreshTokenSave = false
        session = nil
        if let expiredGeneration { sessionInvalidationContinuation.yield(expiredGeneration) }
        try tokenStore.clear()
    }

    private func checkGeneration(_ started: UUID) throws {
        guard generation == started else {
            throw started == expiredGeneration ? BorcuhaError.unauthenticated : BorcuhaError.sessionChanged
        }
    }

    public func currentAccount() async throws -> Account {
        try await authorized("GET", ["me"])
    }

    public func updateAccount(_ input: AccountUpdate) async throws -> Account {
        let started = generation
        let updated: Account = try await authorized("PATCH", ["me"], body: input)
        try checkGeneration(started)
        session?.user = updated
        return updated
    }

    public func deleteAccount(password: String) async throws {
        let started = generation
        struct Input: Encodable { let password: String }
        let _: OK = try await authorized("DELETE", ["me"], body: Input(password: password))
        try checkGeneration(started)
        try clearSession()
    }

    func authorized<Response: Decodable>(
        _ method: String,
        _ path: [String],
        query: [URLQueryItem] = [],
        body: some Encodable = NoBody(),
        idempotencyKey: UUID? = nil
    ) async throws -> Response {
        let started = generation
        let initial: Session
        if let session {
            try persistRotatedTokenIfNeeded()
            initial = session
        } else {
            initial = try await refreshSession()
        }
        try checkGeneration(started)
        let response: Response
        do {
            response = try await send(method, path, query: query, body: body,
                                      token: initial.accessToken, idempotencyKey: idempotencyKey)
        } catch BorcuhaError.server(status: 401, code: _, message: _) {
            try checkGeneration(started)
            let updated: Session
            if let session, session.accessToken != initial.accessToken {
                updated = session
            } else {
                updated = try await refreshSession()
            }
            do {
                response = try await send(method, path, query: query, body: body,
                                          token: updated.accessToken, idempotencyKey: idempotencyKey)
            } catch BorcuhaError.server(status: 401, code: _, message: _) {
                try checkGeneration(started)
                if session?.accessToken == updated.accessToken { try clearSession(expired: true) }
                throw BorcuhaError.unauthenticated
            }
        }
        try checkGeneration(started)
        return response
    }

    func send<Response: Decodable>(
        _ method: String,
        _ path: [String],
        query: [URLQueryItem] = [],
        body: some Encodable = NoBody(),
        token: String? = nil,
        idempotencyKey: UUID? = nil
    ) async throws -> Response {
        try Task.checkCancellation()
        guard Self.isSupportedBaseURL(baseURL), var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        else { throw BorcuhaError.configuration }
        let segmentCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_~"))
        let segments = try path.map { segment in
            guard !segment.isEmpty, let escaped = segment.addingPercentEncoding(withAllowedCharacters: segmentCharacters)
            else { throw BorcuhaError.configuration }
            return escaped
        }
        let basePath = components.percentEncodedPath
        components.percentEncodedPath = basePath.hasSuffix("/")
            ? basePath + segments.joined(separator: "/")
            : basePath + "/" + segments.joined(separator: "/")
        if !query.isEmpty {
            components.queryItems = query
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = components.url else { throw BorcuhaError.configuration }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !(body is NoBody) {
            request.httpBody = try JSONEncoder().encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let idempotencyKey { request.setValue(idempotencyKey.uuidString, forHTTPHeaderField: "Idempotency-Key") }

        let data: Data
        let rawResponse: URLResponse
        do {
            (data, rawResponse) = try await transport.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError {
            if error.code == .cancelled, Task.isCancelled { throw CancellationError() }
            throw BorcuhaError.transport(error.code)
        } catch {
            throw BorcuhaError.transport(.unknown)
        }
        try Task.checkCancellation()
        guard let response = rawResponse as? HTTPURLResponse else { throw BorcuhaError.invalidResponse }
        let decoder = JSONDecoder()
        guard (200..<300).contains(response.statusCode) else {
            let error = try? decoder.decode(ErrorEnvelope.self, from: data).error
            throw BorcuhaError.server(
                status: response.statusCode,
                code: error?.code ?? "http_\(response.statusCode)",
                message: error?.message ?? "Сервер не смог выполнить запрос. Повторите попытку."
            )
        }
        do { return try decoder.decode(Response.self, from: data) }
        catch { throw BorcuhaError.invalidResponse }
    }
}
