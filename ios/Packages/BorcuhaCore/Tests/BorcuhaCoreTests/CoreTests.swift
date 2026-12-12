import Foundation
import os
import Testing
import BorcuhaCore

@Suite
struct FormattingTests {
    @Test
    func dateOnlyAndTimestamps() throws {
        let response = """
        {"id":"p","kind":"weight","value":"75.50","occurredOn":"2026-12-05",
         "note":"","createdAt":"2026-12-05T00:00:00.000Z","extra":true}
        """
        let entry = try JSONDecoder().decode(ProgressEntry.self, from: Data(response.utf8))
        #expect(entry.occurredOn == "2026-12-05")
        #expect(entry.sport == nil)
        let utc = try #require(TimeZone(secondsFromGMT: 0))
        let losAngeles = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let moscow = try #require(TimeZone(identifier: "Europe/Moscow"))
        let date = try #require(APIDate.parse(entry.occurredOn, timeZone: utc))
        #expect(date == APIDate.parse(entry.createdAt))
        #expect(APIDate.parse(entry.createdAt, timeZone: losAngeles) == date)
        #expect(APIDate.parse("2026-12-05T03:00:00+03:00", timeZone: moscow) == date)
        #expect(APIDate.parse(APIDate.timestamp(date)) == date)
        #expect(APIDate.dateOnly(date, timeZone: losAngeles) == "2026-12-04")
        for timeZone in [losAngeles, moscow] {
            let localDate = try #require(APIDate.parse("2026-12-06", timeZone: timeZone))
            #expect(APIDate.dateOnly(localDate, timeZone: timeZone) == "2026-12-06")
        }
        #expect(APIDate.parse("2026-02-30", timeZone: moscow) == nil)
        #expect(APIDate.parse("not a date") == nil)
    }

    @Test
    func moneyUsesExactMinorUnits() {
        #expect(Money.minorUnits(from: " 1234,09 ") == 123409)
        #expect(Money.minorUnits(from: "3.01", locale: Locale(identifier: "en_US")) == 301)
        #expect(Money.minorUnits(from: "10,001") == nil)
        #expect(Money.minorUnits(from: "12abc") == nil)
        #expect(Money.minorUnits(from: "99999999999999999999999999999999999999999999999999") == nil)
        #expect(Money.formatted(109, currency: "USD", locale: Locale(identifier: "en_US")) == "$1.09")
    }
}

@Suite
struct ClientTests {
    @Test
    func materialReadAndDailyPracticeUseAuthorizedRoutes() async throws {
        let url = try #require(URL(string: "https://example.test/api/v1"))
        let transport = MockTransport(staleRequests: 1, rejectRefresh: false, rejectLogin: false, holdRefresh: false)
        let client = BorcuhaClient(baseURL: url, transport: transport, tokenStore: MemoryTokenStore(), registrationStore: MemoryTokenStore())
        _ = try await client.login(email: "coach@example.com", password: "password02")

        let material = try await client.material(id: "visible", role: .athlete)
        #expect(material.id == "visible")
        #expect(material.categoryId == nil)
        await #expect(throws: BorcuhaError.server(status: 404, code: "NOT_FOUND", message: "Недоступно")) {
            try await client.material(id: "restricted", role: .athlete)
        }
        let practice = try await client.practice(role: .athlete)
        #expect(practice.first?.date == "2026-12-12")
        #expect(practice.first?.materials == [material])
        let result = try await client.setPractice(groupId: "gi", date: "2026-12-12", materialIds: ["visible", "second"])
        #expect(result.groupId == "gi")
        #expect(result.materials.map(\.id) == ["visible"])
        try await client.reorderMaterialCategories(.init(parentId: nil, categoryIds: ["third", "first"]))
    }

    @Test
    func materialCategoryUpdateDistinguishesOmittedAssignmentFromClear() throws {
        let encoder = JSONEncoder()
        let unchanged = try encoder.encode(MaterialUpdate(title: "Изменённый заголовок"))
        let cleared = try encoder.encode(MaterialUpdate(clearCategory: true))
        let assigned = try encoder.encode(MaterialUpdate(categoryId: "parent"))
        #expect(String(decoding: unchanged, as: UTF8.self) == #"{"title":"Изменённый заголовок"}"#)
        #expect(String(decoding: cleared, as: UTF8.self) == #"{"categoryId":null}"#)
        #expect(String(decoding: assigned, as: UTF8.self) == #"{"categoryId":"parent"}"#)
        #expect(try JSONDecoder().decode(MaterialUpdate.self, from: cleared).clearCategory)
    }

    @Test
    func pendingAttemptsAreRestoredReplacedAndUsedForResend() async throws {
        let url = try #require(URL(string: "https://example.test/api/v1"))
        let transport = MockTransport(staleRequests: 1, rejectRefresh: false, rejectLogin: false, holdRefresh: false)
        let registrationStore = MemoryTokenStore()
        let tokens = MemoryTokenStore()
        let client = BorcuhaClient(baseURL: url, transport: transport, tokenStore: tokens, registrationStore: registrationStore)
        let first = try await client.register(email: "Athlete@Example.com", password: "password01", name: "Атлет", isCoach: false)
        #expect(first.registrationAttempt == "attempt-1")
        #expect(tokens.read() == nil)
        let relaunched = BorcuhaClient(baseURL: url, transport: transport, tokenStore: tokens, registrationStore: registrationStore)
        let pending = try await relaunched.pendingRegistration()
        #expect(pending == PendingRegistration(email: "athlete@example.com", registrationAttempt: "attempt-1"))
        let second = try await relaunched.register(email: "coach@example.com", password: "password02", name: "Тренер", isCoach: true)
        #expect(await transport.registrationRoles == [false, true])
        let replaced = try await relaunched.pendingRegistration()
        #expect(replaced == PendingRegistration(email: "coach@example.com", registrationAttempt: "attempt-2"))
        try await relaunched.resendVerification(email: second.email, registrationAttempt: second.registrationAttempt)
        try await relaunched.resendVerification(email: "unrelated@example.com")
        #expect(await transport.resendBodies == [
            ["email": "coach@example.com", "registrationAttempt": "attempt-2"],
            ["email": "unrelated@example.com"],
        ])
    }

    @Test
    func loginAndVerificationClearOnlyMatchingPendingEmail() async throws {
        let url = try #require(URL(string: "https://example.test/api/v1"))
        let transport = MockTransport(staleRequests: 1, rejectRefresh: false, rejectLogin: false, holdRefresh: false)
        let tokens = MemoryTokenStore()
        let client = BorcuhaClient(baseURL: url, transport: transport, tokenStore: tokens, registrationStore: MemoryTokenStore())
        _ = try await client.register(email: "coach@example.com", password: "password02", name: "Тренер", isCoach: true)
        let athlete = try await client.login(email: "athlete@example.com", password: "password01")
        #expect(!athlete.isCoach)
        #expect(athlete.preferredRole == .athlete)
        try await client.verify(token: "athlete@example.com")
        let unrelated = try await client.pendingRegistration()
        #expect(unrelated?.email == "coach@example.com")
        try await client.verify(token: "COACH@example.com")
        let afterVerification = try await client.pendingRegistration()
        #expect(afterVerification == nil)
        #expect(tokens.read() == "refresh-1")
        #expect(await transport.verifyBodies == [
            ["token": "athlete@example.com", "registrationAttempt": "attempt-1"],
            ["token": "COACH@example.com", "registrationAttempt": "attempt-1"],
        ])
        _ = try await client.register(email: "coach@example.com", password: "password02", name: "Тренер", isCoach: true)
        let coach = try await client.login(email: "coach@example.com", password: "password02")
        #expect(coach.isCoach)
        #expect(coach.preferredRole == .coach)
        let afterLogin = try await client.pendingRegistration()
        #expect(afterLogin == nil)
        #expect(tokens.read() == "refresh-3")
    }

    @Test
    func verificationSendsOnlyExplicitPasswordAndKeepsPendingProofOnFailure() async throws {
        let url = try #require(URL(string: "https://example.test/api/v1"))
        let transport = MockTransport(staleRequests: 1, rejectRefresh: false, rejectLogin: false, holdRefresh: false)
        let tokens = MemoryTokenStore()
        let client = BorcuhaClient(baseURL: url, transport: transport, tokenStore: tokens, registrationStore: MemoryTokenStore())
        await #expect(throws: BorcuhaError.server(
            status: 428, code: "VERIFICATION_PROOF_REQUIRED", message: "Введите пароль регистрации."
        )) {
            try await client.verify(token: "proof-required")
        }
        try await client.verify(token: "athlete@example.com", password: "example password ")
        _ = try await client.register(email: "coach@example.com", password: "password01", name: "Тренер", isCoach: true)
        await #expect(throws: BorcuhaError.server(
            status: 403, code: "VERIFICATION_ATTEMPT_MISMATCH", message: "Введите пароль регистрации."
        )) {
            try await client.verify(token: "wrong-attempt")
        }
        let pending = try await client.pendingRegistration()
        #expect(pending?.registrationAttempt == "attempt-1")
        try await client.verify(token: "coach@example.com", password: "explicit password")
        #expect(await transport.verifyBodies == [
            ["token": "proof-required"],
            ["token": "athlete@example.com", "password": "example password "],
            ["token": "wrong-attempt", "registrationAttempt": "attempt-1"],
            ["token": "coach@example.com", "registrationAttempt": "attempt-1", "password": "explicit password"],
        ])
        #expect(tokens.read() == nil)
    }

    @Test
    func multipleUnauthorizedRequestsRotateOnce() async throws {
        let (client, transport, store) = try makeClient(staleRequests: 2)
        _ = try await client.login(email: "athlete@example.com", password: "password01")
        async let first = client.currentAccount()
        async let second = client.currentAccount()
        let accounts = try await [first, second]
        #expect(accounts.map(\.name) == ["Атлет", "Атлет"])
        #expect(await transport.refreshCount == 1)
        #expect(store.read() == "refresh-2")
    }

    @Test
    func legacyRefreshTokenRestoresAndAcquiresLocalOwnershipMetadata() async throws {
        let (client, transport, store) = try makeClient()
        store.save("legacy-token")
        #expect(store.accountID == nil)
        let restored = try await client.restoreSession()
        let account = try #require(restored)
        #expect(store.accountID == account.id)
        #expect(store.read() == "refresh-2")
        #expect(await transport.refreshCount == 1)
    }

    @Test
    func missingOrRevokedCredentialsAreDefinitiveButOfflineFailureKeepsOwnership() async throws {
        let (missing, missingTransport, missingStore) = try makeClient()
        #expect(try await missing.restoreSession() == nil)
        #expect(await missingTransport.refreshCount == 0)
        #expect(missingStore.readCount == 1)

        let (revoked, _, revokedStore) = try makeClient(rejectRefresh: true)
        revokedStore.save("revoked-token", accountID: "previous-owner")
        #expect(try await revoked.restoreSession() == nil)
        #expect(revokedStore.read() == nil)
        #expect(revokedStore.accountID == nil)

        let (offline, offlineTransport, offlineStore) = try makeClient(offlineRefresh: true)
        offlineStore.save("offline-token", accountID: "local-owner")
        await #expect(throws: BorcuhaError.transport(.notConnectedToInternet)) {
            try await offline.restoreSession()
        }
        #expect(offlineStore.read() == "offline-token")
        #expect(offlineStore.accountID == "local-owner")
        #expect(await offline.currentSessionInvalidation == nil)
        await offlineTransport.recoverConnection()
        #expect(try await offline.restoreSession()?.id == "athlete")
        #expect(await offlineTransport.refreshCount == 2)
    }

    @Test(arguments: [401, 403])
    func upstreamDenialWithoutSessionErrorDoesNotDiscardSavedCredential(status: Int) async throws {
        let (client, transport, store) = try makeClient()
        store.save("saved-token", accountID: "previous-owner")
        await transport.setRefreshGatewayStatus(status)

        await #expect(throws: BorcuhaError.server(
            status: status, code: "http_\(status)", message: "Сервер не смог выполнить запрос. Повторите попытку."
        )) {
            try await client.restoreSession()
        }
        #expect(store.read() == "saved-token")
        #expect(store.accountID == "previous-owner")
        #expect(await client.currentSessionInvalidation == nil)

        await transport.setRefreshGatewayStatus(nil)
        #expect(try await client.restoreSession()?.id == "athlete")
        #expect(await transport.refreshCount == 2)
    }

    @Test
    func lockedCredentialsCanBeRestoredAfterUnlockWithoutAnEarlierRequest() async throws {
        let url = try #require(URL(string: "https://example.test/api/v1"))
        let transport = MockTransport(staleRequests: 1, rejectRefresh: false, rejectLogin: false, holdRefresh: false)
        let store = UnavailableTokenStore()
        try store.save("saved-token", accountID: "athlete")
        store.readsUnavailable.withLock { $0 = true }
        let client = BorcuhaClient(baseURL: url, transport: transport, tokenStore: store)

        await #expect(throws: BorcuhaError.credentialsUnavailable) { try await client.restoreSession() }
        #expect(await transport.refreshCount == 0)
        #expect(await client.currentSessionInvalidation == nil)

        store.readsUnavailable.withLock { $0 = false }
        #expect(try store.read() == "saved-token")
        #expect(try await client.restoreSession()?.id == "athlete")
        #expect(await transport.refreshCount == 1)
    }

    @Test
    func retryPersistsAlreadyRotatedCredentialsAfterKeychainWriteFailure() async throws {
        let url = try #require(URL(string: "https://example.test/api/v1"))
        let transport = MockTransport(staleRequests: 1, rejectRefresh: false, rejectLogin: false, holdRefresh: false)
        let store = UnavailableTokenStore()
        try store.save("saved-token", accountID: "athlete")
        store.writesUnavailable.withLock { $0 = true }
        let client = BorcuhaClient(baseURL: url, transport: transport, tokenStore: store)

        await #expect(throws: BorcuhaError.credentialsUnavailable) { try await client.restoreSession() }
        #expect(try store.read() == "saved-token")
        #expect(await client.currentSessionInvalidation == nil)

        store.writesUnavailable.withLock { $0 = false }
        #expect(try await client.restoreSession()?.id == "athlete")
        #expect(try store.read() == "refresh-2")
        #expect(await transport.refreshCount == 1)
    }

    @Test(.timeLimit(.minutes(1)))
    func concurrentColdRestoresReadAndRotateCredentialsOnce() async throws {
        let (client, transport, store) = try makeClient(holdRefresh: true)
        store.save("legacy-token")
        let first = Task { try await client.restoreSession() }
        await transport.waitForRefresh()
        let second = Task { try await client.restoreSession() }
        await transport.releaseRefresh()

        let accounts = try await [first.value, second.value]
        #expect(accounts.map { $0?.id } == ["athlete", "athlete"])
        #expect(store.readCount == 1)
        #expect(await transport.refreshCount == 1)
    }

    @Test(.timeLimit(.minutes(1)))
    func cancellingColdRestoreStillPersistsAnInFlightTokenRotation() async throws {
        let (client, transport, store) = try makeClient(holdRefresh: true)
        store.save("saved-token", accountID: "athlete")
        let restoring = Task { try await client.restoreSession() }
        await transport.waitForRefresh()
        restoring.cancel()
        await transport.releaseRefresh()

        await #expect(throws: CancellationError.self) { try await restoring.value }
        #expect(store.read() == "refresh-2")
        #expect(store.accountID == "athlete")
        #expect(try await client.login(email: "coach@example.com", password: "password02").email == "coach@example.com")
        #expect(store.read() == "refresh-3")
    }

    @Test(.timeLimit(.minutes(1)))
    func cancellingAnExplicitLoginAttemptPreventsCredentialCommit() async throws {
        let (client, transport, store) = try makeClient(holdLogin: true)
        store.save("saved-token", accountID: "previous-owner")
        let attempt = BorcuhaClient.LoginAttempt()
        let loggingIn = Task {
            try await client.login(email: "coach@example.com", password: "password02", attempt: attempt)
        }
        await transport.waitForLogin()
        #expect(attempt.cancelUnlessCommitted() == nil)
        await transport.releaseLogin()

        await #expect(throws: CancellationError.self) { try await loggingIn.value }
        #expect(store.read() == "saved-token")
        #expect(store.accountID == "previous-owner")
    }

    @Test
    func cancellingAfterCommitFindsTheAlreadyAcceptedAccount() async throws {
        let (client, _, store) = try makeClient()
        let attempt = BorcuhaClient.LoginAttempt()
        let account = try await client.login(email: "coach@example.com", password: "password02", attempt: attempt)

        #expect(attempt.cancelUnlessCommitted() == account)
        #expect(store.read() == "refresh-3")
    }

    @Test(.timeLimit(.minutes(1)))
    func explicitlyLoggingInCanReplaceAnExpiringColdSession() async throws {
        let (client, transport, store) = try makeClient(rejectRefresh: true, holdRefresh: true, holdLogin: true)
        store.save("revoked-token", accountID: "previous-owner")
        let restoring = Task { try await client.restoreSession() }
        await transport.waitForRefresh()
        let loggingIn = Task { try await client.login(email: "coach@example.com", password: "password02") }
        await transport.waitForLogin()
        await transport.releaseRefresh()
        #expect(try await restoring.value == nil)
        await transport.releaseLogin()

        let account = try await loggingIn.value
        #expect(account.email == "coach@example.com")
        #expect(store.read() == "refresh-3")
        #expect(await client.currentSessionInvalidation == nil)
    }

    @Test(.timeLimit(.minutes(1)))
    func failedRefreshClearsLocalCredentialsAndSignalsCurrentSessionInvalidation() async throws {
        let (client, transport, store) = try makeClient(rejectRefresh: true)
        var invalidations = client.sessionInvalidations.makeAsyncIterator()
        _ = try await client.login(email: "athlete@example.com", password: "password01")
        await #expect(throws: BorcuhaError.unauthenticated) { try await client.currentAccount() }
        #expect(store.read() == nil)
        let restored = try await client.restoreSession()
        #expect(restored == nil)
        #expect(await transport.refreshCount == 1)

        let invalidation = try #require(await invalidations.next())
        #expect(await client.currentSessionInvalidation == invalidation)
        _ = try await client.login(email: "athlete@example.com", password: "password01")
        #expect(await client.currentSessionInvalidation == nil)
    }

    @Test(arguments: [false, true])
    func logoutRevokesSessionAndPreventsLateRefreshFromRestoringIt(coldRestore: Bool) async throws {
        let (client, transport, store) = try makeClient(holdRefresh: true)
        let token = coldRestore ? "saved-token" : "refresh-1"
        if coldRestore {
            store.save(token, accountID: "previous-owner")
        } else {
            _ = try await client.login(email: "athlete@example.com", password: "password01")
        }
        let currentAccount = Task {
            if coldRestore { return try await client.restoreSession() }
            return try await client.currentAccount()
        }
        await transport.waitForRefresh()
        try await client.logout()
        #expect(store.read() == nil)
        await transport.releaseRefresh()
        await #expect(throws: BorcuhaError.sessionChanged) { try await currentAccount.value }
        #expect(store.read() == nil)
        #expect(await transport.revokedToken == token)
    }

    @Test(arguments: [false, true])
    func aNewLoginCannotBeOverwrittenByAnEarlierRefresh(rejectRefresh: Bool) async throws {
        let (client, transport, store) = try makeClient(rejectRefresh: rejectRefresh, holdRefresh: true)
        _ = try await client.login(email: "athlete@example.com", password: "password01")
        let pendingAccount = Task { try await client.currentAccount() }
        await transport.waitForRefresh()
        let newAccount = try await client.login(email: "coach@example.com", password: "password02")
        await transport.releaseRefresh()
        await #expect(throws: BorcuhaError.sessionChanged) { try await pendingAccount.value }
        let restored = try await client.restoreSession()
        #expect(restored?.email == newAccount.email)
        #expect(newAccount.email == "coach@example.com")
        #expect(store.read() == "refresh-3")
        #expect(await client.currentSessionInvalidation == nil)
    }

    @Test
    func serverErrorRetainsActionableCodeAndMessage() async throws {
        let (client, _, store) = try makeClient(rejectLogin: true)
        await #expect(throws: BorcuhaError.server(
            status: 403, code: "EMAIL_UNVERIFIED", message: "Подтвердите почту."
        )) {
            try await client.login(email: "athlete@example.com", password: "password01")
        }
        #expect(store.read() == nil)
    }

    @Test
    func refreshRetryPreservesFinanceIdempotencyKey() async throws {
        let (client, transport, _) = try makeClient()
        _ = try await client.login(email: "athlete@example.com", password: "password01")
        let key = UUID()
        let payment = try await client.createPayment(
            PaymentCreate(membershipId: "membership", amountMinor: 1200, paidAt: "2026-12-06T12:00:00Z", note: ""),
            idempotencyKey: key
        )
        #expect(payment.amountMinor == 1200)
        #expect(await transport.paymentKeys == [key.uuidString, key.uuidString])
    }

    @Test
    func cleartextConfigurationIsRestrictedToDebugLoopback() throws {
        let loopback = try #require(URL(string: "http://localhost:3100/api/v1"))
        let ipv6 = try #require(URL(string: "http://[::1]:3100/api/v1"))
        let remote = try #require(URL(string: "http://localhost.example.com:3100/api/v1"))
        let misleading = try #require(URL(string: "http://infra@localhost:3100/api/v1"))
        #if DEBUG
        #expect(BorcuhaClient.isSupportedBaseURL(loopback))
        #expect(BorcuhaClient.isSupportedBaseURL(ipv6))
        #else
        #expect(!BorcuhaClient.isSupportedBaseURL(loopback))
        #expect(!BorcuhaClient.isSupportedBaseURL(ipv6))
        #endif
        #expect(!BorcuhaClient.isSupportedBaseURL(remote))
        #expect(!BorcuhaClient.isSupportedBaseURL(misleading))
    }

    private func makeClient(
        staleRequests: Int = 1,
        rejectRefresh: Bool = false,
        rejectLogin: Bool = false,
        holdRefresh: Bool = false,
        offlineRefresh: Bool = false,
        holdLogin: Bool = false
    ) throws -> (BorcuhaClient, MockTransport, MemoryTokenStore) {
        let url = try #require(URL(string: "https://example.test/api/v1"))
        let transport = MockTransport(
            staleRequests: staleRequests, rejectRefresh: rejectRefresh, rejectLogin: rejectLogin,
            holdRefresh: holdRefresh, offlineRefresh: offlineRefresh, holdLogin: holdLogin
        )
        let store = MemoryTokenStore()
        return (BorcuhaClient(baseURL: url, transport: transport, tokenStore: store), transport, store)
    }
}

private final class MemoryTokenStore: RefreshTokenStore {
    private let storage = OSAllocatedUnfairLock<(token: String, accountID: String?)?>(initialState: nil)
    private let reads = OSAllocatedUnfairLock(initialState: 0)

    var accountID: String? { storage.withLock { $0?.accountID } }
    var readCount: Int { reads.withLock { $0 } }
    func read() -> String? {
        reads.withLock { $0 += 1 }
        return storage.withLock { $0?.token }
    }
    func save(_ token: String) { storage.withLock { $0 = (token, nil) } }
    func save(_ token: String, accountID: String) { storage.withLock { $0 = (token, accountID) } }
    func clear() { storage.withLock { $0 = nil } }
}

private final class UnavailableTokenStore: RefreshTokenStore {
    let readsUnavailable = OSAllocatedUnfairLock(initialState: false)
    let writesUnavailable = OSAllocatedUnfairLock(initialState: false)
    private let store = MemoryTokenStore()

    func read() throws -> String? {
        guard !readsUnavailable.withLock({ $0 }) else { throw BorcuhaError.credentialsUnavailable }
        return store.read()
    }
    func save(_ token: String) throws { try save(token, accountID: "") }
    func clear() { store.clear() }

    func save(_ token: String, accountID: String) throws {
        guard !writesUnavailable.withLock({ $0 }) else { throw BorcuhaError.credentialsUnavailable }
        store.save(token, accountID: accountID)
    }
}

private actor MockTransport: BorcuhaTransport {
    private let staleRequests: Int
    private let rejectRefresh: Bool
    private let rejectLogin: Bool
    private let holdRefresh: Bool
    private let holdLogin: Bool
    private var offlineRefresh: Bool
    private var refreshGatewayStatus: Int?
    private var staleCount = 0
    private var staleWaiters: [CheckedContinuation<Void, Never>] = []
    private var refreshWaiter: CheckedContinuation<Void, Never>?
    private var releaseWaiter: CheckedContinuation<Void, Never>?
    private var loginWaiter: CheckedContinuation<Void, Never>?
    private var releaseLoginWaiter: CheckedContinuation<Void, Never>?
    private(set) var refreshCount = 0
    private(set) var revokedToken: String?
    private(set) var paymentKeys: [String?] = []
    private(set) var registrationRoles: [Bool] = []
    private(set) var resendBodies: [[String: String]] = []
    private(set) var verifyBodies: [[String: String]] = []

    init(staleRequests: Int, rejectRefresh: Bool, rejectLogin: Bool, holdRefresh: Bool,
         offlineRefresh: Bool = false, holdLogin: Bool = false) {
        self.staleRequests = staleRequests
        self.rejectRefresh = rejectRefresh
        self.rejectLogin = rejectLogin
        self.holdRefresh = holdRefresh
        self.offlineRefresh = offlineRefresh
        self.holdLogin = holdLogin
    }

    func setRefreshGatewayStatus(_ status: Int?) { refreshGatewayStatus = status }

    func waitForRefresh() async {
        guard refreshCount == 0 else { return }
        await withCheckedContinuation { refreshWaiter = $0 }
    }

    func releaseRefresh() {
        releaseWaiter?.resume()
        releaseWaiter = nil
    }

    func recoverConnection() { offlineRefresh = false }

    func waitForLogin() async {
        guard releaseLoginWaiter == nil else { return }
        await withCheckedContinuation { loginWaiter = $0 }
    }

    func releaseLogin() {
        releaseLoginWaiter?.resume()
        releaseLoginWaiter = nil
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let url = try #require(request.url)
        switch url.path {
        case "/api/v1/auth/register":
            struct Input: Decodable { let email: String; let isCoach: Bool }
            let body = try #require(request.httpBody)
            let input = try JSONDecoder().decode(Input.self, from: body)
            registrationRoles.append(input.isCoach)
            let result = Registration(verificationRequired: true, email: input.email.lowercased(),
                                      registrationAttempt: "attempt-\(registrationRoles.count)")
            let data = try JSONEncoder().encode(result)
            return try response(url, body: String(decoding: data, as: UTF8.self))
        case "/api/v1/auth/resend-verification":
            let body = try #require(request.httpBody)
            resendBodies.append(try JSONDecoder().decode([String: String].self, from: body))
            return try response(url, body: #"{"ok":true}"#)
        case "/api/v1/auth/verify":
            let body = try #require(request.httpBody)
            let input = try JSONDecoder().decode([String: String].self, from: body)
            verifyBodies.append(input)
            let email = try #require(input["token"])
            if email == "proof-required" {
                return try response(url, code: 428, body: #"{"error":{"code":"VERIFICATION_PROOF_REQUIRED","message":"Введите пароль регистрации."}}"#)
            }
            if email == "wrong-attempt" {
                return try response(url, code: 403, body: #"{"error":{"code":"VERIFICATION_ATTEMPT_MISMATCH","message":"Введите пароль регистрации."}}"#)
            }
            return try response(url, body: """
            {"ok":true,"email":"\(email)"}
            """)
        case "/api/v1/auth/login":
            if holdLogin {
                await withCheckedContinuation {
                    releaseLoginWaiter = $0
                    loginWaiter?.resume()
                    loginWaiter = nil
                }
            }
            if rejectLogin {
                return try response(url, code: 403, body: #"{"error":{"code":"EMAIL_UNVERIFIED","message":"Подтвердите почту."}}"#)
            }
            let body = try #require(request.httpBody)
            let email = try JSONDecoder().decode([String: String].self, from: body)["email"]
            if email == "coach@example.com" {
                return try response(url, body: session(3, role: .coach))
            }
            return try response(url, body: session(1))
        case "/api/v1/auth/refresh":
            refreshCount += 1
            refreshWaiter?.resume()
            refreshWaiter = nil
            if holdRefresh { await withCheckedContinuation { releaseWaiter = $0 } }
            if let refreshGatewayStatus { return try response(url, code: refreshGatewayStatus, body: "") }
            if rejectRefresh { return try unauthorized(url) }
            if offlineRefresh { throw URLError(.notConnectedToInternet) }
            return try response(url, body: session(2))
        case "/api/v1/auth/logout":
            let body = try #require(request.httpBody)
            revokedToken = try JSONDecoder().decode([String: String].self, from: body)["refreshToken"]
            return try response(url, body: #"{"ok":true}"#)
        case "/api/v1/materials/visible", "/api/v1/materials/restricted":
            #expect(request.httpMethod == "GET")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer access-3")
            #expect(url.query == "role=athlete")
            if url.path.hasSuffix("/restricted") {
                return try response(url, code: 404, body: #"{"error":{"code":"NOT_FOUND","message":"Недоступно"}}"#)
            }
            return try response(url, body: Self.material)
        case "/api/v1/practice":
            #expect(request.httpMethod == "GET")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer access-3")
            #expect(url.query == "role=athlete")
            return try response(url, body: "{\"items\":[\(Self.practice)]}")
        case "/api/v1/groups/gi/practice/2026-12-12":
            #expect(request.httpMethod == "PUT")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer access-3")
            let body = try #require(request.httpBody)
            #expect(try JSONDecoder().decode([String: [String]].self, from: body) == ["materialIds": ["visible", "second"]])
            return try response(url, body: Self.practice)
        case "/api/v1/material-categories/order":
            #expect(request.httpMethod == "PUT")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer access-3")
            let body = try #require(request.httpBody)
            let payload = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
            #expect(payload["parentId"] is NSNull)
            #expect(payload["categoryIds"] as? [String] == ["third", "first"])
            return try response(url, body: #"{"ok":true}"#)
        case "/api/v1/me", "/api/v1/payments":
            if url.path.hasSuffix("/payments") {
                paymentKeys.append(request.value(forHTTPHeaderField: "Idempotency-Key"))
            }
            if request.value(forHTTPHeaderField: "Authorization") == "Bearer access-1" {
                staleCount += 1
                if staleCount < staleRequests {
                    await withCheckedContinuation { staleWaiters.append($0) }
                } else {
                    staleWaiters.forEach { $0.resume() }
                    staleWaiters = []
                }
                return try unauthorized(url)
            }
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer access-2")
            if url.path.hasSuffix("/payments") {
                return try response(url, body: """
                {"id":"payment","membershipId":"membership","athleteId":"athlete","athleteName":"Атлет",
                 "amountMinor":1200,"currency":"RUB","paidAt":"2026-12-06T12:00:00Z","note":""}
                """)
            }
            return try response(url, body: account(.athlete))
        default:
            Issue.record("Unexpected request: \(request)")
            throw URLError(.badURL)
        }
    }

    private func account(_ role: Role) -> String {
        let id = role.rawValue
        let isCoach = role == .coach
        let name = isCoach ? "Тренер" : "Атлет"
        return """
        {"id":"\(id)","email":"\(id)@example.com","name":"\(name)","isCoach":\(isCoach),"isSuperadmin":false,
         "preferredRole":"\(id)","createdAt":"2026-12-05T00:00:00.000Z"}
        """
    }

    private func session(_ generation: Int, role: Role = .athlete) -> String {
        """
        {"accessToken":"access-\(generation)","refreshToken":"refresh-\(generation)","user":\(account(role))}
        """
    }

    private func unauthorized(_ url: URL) throws -> (Data, URLResponse) {
        try response(url, code: 401, body: #"{"error":{"code":"UNAUTHORIZED","message":"Войдите снова."}}"#)
    }

    private func response(_ url: URL, code: Int = 200, body: String) throws -> (Data, URLResponse) {
        let response = try #require(HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil))
        return (Data(body.utf8), response)
    }

    private static let material = """
    {"id":"visible","coachId":"coach","coachName":"Анна","title":"Отработка","url":"https://youtu.be/M7lc1UVf-VE",
     "category":"Гард","groupIds":["gi"],"createdAt":"2026-12-12T00:00:00Z"}
    """

    private static let practice = """
    {"groupId":"gi","groupName":"Gi","coachId":"coach","coachName":"Анна","date":"2026-12-12","materials":[\(material)]}
    """
}
