import BorcuhaCore
import Foundation
import os
import Testing
@testable import iBorcuha

@MainActor
struct LaunchSessionTests {
    @Test(.timeLimit(.minutes(1)))
    func foregroundAndRootTaskWaitForOneConfirmedAccount() async throws {
        let fixture = try Fixture(refresh: [.success], holdRefresh: true)
        #expect(fixture.model.sessionState == .starting)
        #expect(fixture.model.account == nil)

        let foreground = Task { await fixture.model.restoreOnLaunch() }
        await fixture.transport.waitForRefresh()
        #expect(fixture.model.sessionState == .restoring)
        #expect(fixture.model.account == nil)

        let rootTask = Task { await fixture.model.restoreOnLaunch() }
        await fixture.transport.releaseRefresh()
        await foreground.value
        await rootTask.value

        let account = try #require(fixture.model.account)
        #expect(account.id == fixture.savedAccountID)
        #expect(fixture.model.sessionState == .authenticated(account))
        #expect(fixture.model.role == .coach)

        await fixture.model.restoreOnLaunch()
        #expect(fixture.model.sessionState == .authenticated(account))
        #expect(await fixture.transport.refreshCount == 1)
    }

    @Test
    func firstLaunchWithoutCredentialReachesLoginWithoutNetwork() async throws {
        let fixture = try Fixture(refresh: [], savedToken: nil)
        #expect(fixture.model.sessionState == .starting)
        await fixture.model.restoreOnLaunch()
        #expect(fixture.model.sessionState == .signedOut)
        #expect(await fixture.transport.refreshCount == 0)
    }

    @Test
    func offlineRecoveryKeepsCredentialAndRequiresExplicitRetry() async throws {
        let fixture = try Fixture(refresh: [.offline, .success])
        await fixture.model.restoreOnLaunch()

        let recovery = fixture.model.sessionState
        guard case .retryRequired = recovery else {
            Issue.record("Expected session recovery when the network is unavailable")
            return
        }
        #expect(fixture.model.account == nil)
        #expect(fixture.store.read() == "saved-refresh")
        await fixture.model.restoreOnLaunch()
        #expect(fixture.model.sessionState == recovery)
        #expect(await fixture.transport.refreshCount == 1)

        await fixture.model.restore()
        #expect(fixture.model.account?.id == fixture.savedAccountID)
        #expect(fixture.store.read() == "rotated-refresh")
        #expect(await fixture.transport.refreshCount == 2)
    }

    @Test
    func revokedCredentialLeadsToLogin() async throws {
        let fixture = try Fixture(refresh: [.revoked])
        await fixture.model.restoreOnLaunch()
        #expect(fixture.model.sessionState == .signedOut)
        #expect(fixture.store.read() == nil)
        #expect(await fixture.transport.refreshCount == 1)
    }

    @Test(.timeLimit(.minutes(1)))
    func explicitLoginKeepsNewAccountWhenAbandonedRefreshFinishes() async throws {
        let fixture = try Fixture(refresh: [.success], holdRefresh: true)
        let opening = Task { await fixture.model.restoreOnLaunch() }
        await fixture.transport.waitForRefresh()

        fixture.model.beginAuthenticationInteraction()
        #expect(fixture.model.sessionState == .signedOut)
        let login = await Task {
            try await fixture.model.login(email: "new@example.test", password: "example-password")
        }.result
        await fixture.transport.releaseRefresh()
        await opening.value
        try login.get()

        #expect(fixture.model.account?.id == fixture.newAccountID)
        #expect(fixture.model.role == .athlete)
        #expect(fixture.store.read() == "new-refresh")
    }
}

private enum RefreshOutcome: Sendable { case success, offline, revoked }

@MainActor
private struct Fixture {
    let savedAccountID = UUID().uuidString
    let newAccountID = UUID().uuidString
    let model: AppModel
    let store: TokenStore
    let transport: SessionTransport

    init(refresh: [RefreshOutcome], savedToken: String? = "saved-refresh", holdRefresh: Bool = false) throws {
        let url = try #require(URL(string: "https://example.test/api/v1"))
        let defaults = try #require(UserDefaults(suiteName: "matori.launch-session.\(UUID())"))
        store = TokenStore(savedToken)
        transport = SessionTransport(
            outcomes: refresh, savedAccountID: savedAccountID, newAccountID: newAccountID, holdRefresh: holdRefresh
        )
        let client = BorcuhaClient(baseURL: url, transport: transport, tokenStore: store, registrationStore: TokenStore(nil))
        model = AppModel(apiURL: url, client: client, roundTimer: .init(storage: .init(defaults: defaults)))
    }
}

private final class TokenStore: RefreshTokenStore {
    private let token: OSAllocatedUnfairLock<String?>

    init(_ initialValue: String?) { token = OSAllocatedUnfairLock(initialState: initialValue) }
    func read() -> String? { token.withLock { $0 } }
    func save(_ value: String) { token.withLock { $0 = value } }
    func clear() { token.withLock { $0 = nil } }
}

private actor SessionTransport: BorcuhaTransport {
    private var outcomes: [RefreshOutcome]
    private let savedAccountID: String
    private let newAccountID: String
    private let holdRefresh: Bool
    private var refreshStarted: CheckedContinuation<Void, Never>?
    private var refreshRelease: CheckedContinuation<Void, Never>?
    private(set) var refreshCount = 0

    init(outcomes: [RefreshOutcome], savedAccountID: String, newAccountID: String, holdRefresh: Bool) {
        self.outcomes = outcomes
        self.savedAccountID = savedAccountID
        self.newAccountID = newAccountID
        self.holdRefresh = holdRefresh
    }

    func waitForRefresh() async {
        if refreshCount == 0 { await withCheckedContinuation { refreshStarted = $0 } }
    }

    func releaseRefresh() {
        refreshRelease?.resume()
        refreshRelease = nil
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let url = try #require(request.url)
        switch url.path {
        case "/api/v1/auth/refresh":
            refreshCount += 1
            if holdRefresh, refreshCount == 1 {
                await withCheckedContinuation {
                    refreshRelease = $0
                    refreshStarted?.resume()
                    refreshStarted = nil
                }
            }
            guard !outcomes.isEmpty else {
                Issue.record("Unexpected refresh request")
                throw URLError(.badURL)
            }
            switch outcomes.removeFirst() {
            case .success: return try session(url, id: savedAccountID, role: .coach, token: "rotated-refresh")
            case .offline: throw URLError(.notConnectedToInternet)
            case .revoked:
                return try response(url, status: 401, body: #"{"error":{"code":"UNAUTHORIZED","message":"Войдите снова"}}"#)
            }
        case "/api/v1/auth/login":
            return try session(url, id: newAccountID, role: .athlete, token: "new-refresh")
        default:
            Issue.record("Unexpected request to \(url.path)")
            throw URLError(.badURL)
        }
    }

    private func session(_ url: URL, id: String, role: Role, token: String) throws -> (Data, URLResponse) {
        try response(url, body: """
        {"accessToken":"access","refreshToken":"\(token)","user":{"id":"\(id)",
        "email":"test@example.test","name":"Test","isCoach":\(role == .coach),"isSuperadmin":false,
        "preferredRole":"\(role.rawValue)","createdAt":"2026-12-10T00:00:00Z"}}
        """)
    }

    private func response(_ url: URL, status: Int = 200, body: String) throws -> (Data, URLResponse) {
        let response = try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
        return (Data(body.utf8), response)
    }
}
