import Foundation
import Security

public protocol BorcuhaTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

public struct URLSessionTransport: BorcuhaTransport {
    private let session: URLSession

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        session = URLSession(configuration: configuration)
    }

    public init(session: URLSession) {
        self.session = session
    }

    public func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await session.data(for: request, delegate: RedirectPolicy())
    }

    private final class RedirectPolicy: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }
}

public enum BorcuhaError: LocalizedError, Sendable, Equatable {
    case configuration
    case unauthenticated
    case sessionChanged
    case credentialsUnavailable
    case transport(URLError.Code)
    case invalidResponse
    case server(status: Int, code: String, message: String)

    public var code: String? {
        guard case let .server(_, code, _) = self else { return nil }
        return code
    }

    public var isOffline: Bool {
        guard case let .transport(code) = self else { return false }
        switch code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed: return true
        default: return false
        }
    }

    public var requiresLogin: Bool {
        if case .unauthenticated = self { return true }
        return false
    }

    public var errorDescription: String? {
        switch self {
        case .configuration: return "Адрес сервера не настроен. Обратитесь в поддержку."
        case .unauthenticated: return "Войдите снова, чтобы продолжить."
        case .sessionChanged: return "Сеанс изменился. Откройте раздел снова."
        case .credentialsUnavailable: return "Не удалось получить доступ к защищённому хранилищу. Разблокируйте устройство и повторите."
        case .transport(let code) where code == .timedOut: return "Сервер не ответил вовремя. Повторите попытку."
        case .transport where isOffline: return "Нет подключения к интернету. Проверьте сеть и повторите."
        case .transport: return "Не удалось связаться с сервером. Повторите попытку."
        case .invalidResponse: return "Не удалось прочитать ответ сервера. Повторите попытку."
        case let .server(_, _, message): return message
        }
    }
}

public protocol RefreshTokenStore: Sendable {
    func read() throws -> String?
    func save(_ token: String) throws
    func clear() throws
}

public struct KeychainRefreshTokenStore: RefreshTokenStore {
    private let service: String
    private let account: String

    public init(service: String = "ru.iborcuha.app.session", account: String) {
        self.service = service
        self.account = account
    }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    public func read() throws -> String? {
        var query = query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data,
              let token = String(data: data, encoding: .utf8), !token.isEmpty
        else { throw BorcuhaError.credentialsUnavailable }
        return token
    }

    public func save(_ token: String) throws {
        let data = Data(token.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw BorcuhaError.credentialsUnavailable }
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
        else { throw BorcuhaError.credentialsUnavailable }
    }

    public func clear() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound
        else { throw BorcuhaError.credentialsUnavailable }
    }
}
