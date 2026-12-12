import Foundation
import CryptoKit

// Interoperable with Web Crypto: 12-byte nonce, ciphertext, 16-byte tag.
enum SyncCipher {
    static func generateKey() -> String {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0).base64EncodedString() }
    }

    static func key(_ text: String) throws -> SymmetricKey {
        guard let bytes = Data(base64Encoded: text), bytes.count == 32 else {
            throw GitHubSyncTransportError.invalidKey
        }
        return SymmetricKey(data: bytes)
    }

    static func encrypt(_ document: SyncDocument, key: String) throws -> Data {
        let data = try JSONEncoder().encode(document)
        guard let combined = try AES.GCM.seal(data, using: self.key(key)).combined else {
            throw GitHubSyncTransportError.invalidData
        }
        return combined
    }

    static func decrypt(_ data: Data, key: String) throws -> SyncDocument {
        let plaintext: Data
        do {
            plaintext = try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: self.key(key))
        } catch { throw GitHubSyncTransportError.invalidKey }
        return try SyncDocument.decode(plaintext)
    }
}

enum GitHubSyncTransportError: LocalizedError {
    case invalidKey, missingFile
    case invalidRepository, privateRepositoryRequired, unauthorized, invalidData, tooLarge, revisionConflict, requestFailed(Int)
    var errorDescription: String? {
        switch self {
        case .invalidKey: return "同步密钥不正确或文件已损坏，请使用首次同步时生成的密钥。"
        case .missingFile: return "找不到之前的加密文件，请检查仓库和权限。没有覆盖本地记录。"
        case .invalidRepository: return "仓库名称无效"
        case .privateRepositoryRequired: return "只能同步到未归档的私有仓库"
        case .unauthorized: return "GitHub 令牌无效，或没有私有仓库读写权限"
        case .invalidData: return "云端记录格式无效，未更改本地数据"
        case .tooLarge: return "同步数据超出当前安全大小限制"
        case .revisionConflict: return "仓库内容刚刚发生变化，请重试"
        case .requestFailed(let status): return "GitHub 请求失败（HTTP \(status)）"
        }
    }
}

protocol SyncTransport {
    func read() async throws -> (document: SyncDocument, sha: String?)
    func write(_ document: SyncDocument, sha: String?) async throws -> String
}

struct GitHubSyncTransport: SyncTransport {
    let owner: String
    let repository: String
    let token: String
    let key: String
    private let limit = 8_000_000

    private var repoURL: URL? {
        guard !owner.isEmpty, !repository.isEmpty,
              owner.range(of: "^[A-Za-z0-9-]+$", options: .regularExpression) != nil,
              repository.range(of: "^[A-Za-z0-9_.-]+$", options: .regularExpression) != nil else { return nil }
        return URL(string: "https://api.github.com/repos/\(owner)/\(repository)")
    }

    private func request(_ url: URL, method: String = "GET", body: Data? = nil) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 35)
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        request.httpMethod = method
        request.httpBody = body
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw GitHubSyncTransportError.invalidData }
        guard response.url == url else { throw GitHubSyncTransportError.invalidRepository }
        if response.statusCode == 401 || response.statusCode == 403 { throw GitHubSyncTransportError.unauthorized }
        return (data, response)
    }

    private func checkPrivate() async throws -> URL {
        guard let url = repoURL else { throw GitHubSyncTransportError.invalidRepository }
        let (data, response) = try await request(url)
        guard (200..<300).contains(response.statusCode) else {
            if response.statusCode == 401 || response.statusCode == 403 || response.statusCode == 404 { throw GitHubSyncTransportError.unauthorized }
            throw GitHubSyncTransportError.requestFailed(response.statusCode)
        }
        struct Repository: Decodable { let `private`: Bool; let archived: Bool }
        guard let repo = try? JSONDecoder().decode(Repository.self, from: data), repo.private, !repo.archived else {
            throw GitHubSyncTransportError.privateRepositoryRequired
        }
        return url
    }

    func read() async throws -> (document: SyncDocument, sha: String?) {
        _ = try SyncCipher.key(key)
        let repo = try await checkPrivate()
        let url = repo.appendingPathComponent("contents/records.enc")
        let (data, response) = try await request(url)
        if response.statusCode == 404 { return (SyncDocument(), nil) }
        guard (200..<300).contains(response.statusCode) else { throw GitHubSyncTransportError.requestFailed(response.statusCode) }
        struct File: Decodable { let encoding: String; let content: String; let sha: String; let size: Int }
        var file = try JSONDecoder().decode(File.self, from: data)
        guard file.size <= limit else { throw GitHubSyncTransportError.tooLarge }
        if file.encoding == "none" {
            guard file.sha.range(of: "^[a-f0-9]{40}$", options: .regularExpression) != nil else { throw GitHubSyncTransportError.invalidData }
            let (blob, status) = try await request(repo.appendingPathComponent("git/blobs/" + file.sha))
            guard status.statusCode == 200 else { throw GitHubSyncTransportError.requestFailed(status.statusCode) }
            let full = try JSONDecoder().decode(File.self, from: blob)
            guard full.sha == file.sha else { throw GitHubSyncTransportError.invalidData }
            file = full
        }
        guard file.encoding == "base64", let decoded = Data(base64Encoded: file.content, options: .ignoreUnknownCharacters),
              decoded.count == file.size, decoded.count <= limit else { throw GitHubSyncTransportError.invalidData }
        return (try SyncCipher.decrypt(decoded, key: key), file.sha)
    }

    func write(_ document: SyncDocument, sha: String?) async throws -> String {
        let url = try await checkPrivate().appendingPathComponent("contents/records.enc")
        let bytes = try SyncCipher.encrypt(document, key: key)
        guard bytes.count <= limit else { throw GitHubSyncTransportError.tooLarge }
        struct Body: Encodable { let message: String; let content: String; let sha: String? }
        let body = try JSONEncoder().encode(Body(message: "Update CalorieCapture records", content: bytes.base64EncodedString(), sha: sha))
        let (data, response) = try await request(url, method: "PUT", body: body)
        if response.statusCode == 409 || response.statusCode == 422 { throw GitHubSyncTransportError.revisionConflict }
        guard (200..<300).contains(response.statusCode) else { throw GitHubSyncTransportError.requestFailed(response.statusCode) }
        struct Result: Decodable { struct Content: Decodable { let sha: String }; let content: Content }
        guard let result = try? JSONDecoder().decode(Result.self, from: data) else { throw GitHubSyncTransportError.invalidData }
        return result.content.sha
    }
}
