import Foundation

/// Asks OUR backend for a short-lived provider token. HTTPS only (ATS default), access code in a
/// header. The permanent provider key stays on the server.
struct TokenService {
    struct RealtimeToken: Decodable { let apiKey: String; let token: String; let expiresAt: String; let model: String }
    enum TokenError: LocalizedError {
        case notConfigured, unauthorized, rateLimited, server(Int), network(String)
        var errorDescription: String? {
            switch self {
            case .notConfigured: return "Configurez l'adresse du serveur et le code d'accès dans Paramètres."
            case .unauthorized: return "Code d'accès refusé par le serveur."
            case .rateLimited: return "Trop de tentatives, réessayez dans une minute."
            case .server(let c): return "Erreur serveur (\(c))."
            case .network(let m): return "Réseau indisponible : \(m)"
            }
        }
    }

    let baseURL: String
    let accessCode: String

    func realtimeToken(model: String) async throws -> RealtimeToken {
        guard let base = URL(string: baseURL), !accessCode.isEmpty else { throw TokenError.notConfigured }
        var req = URLRequest(url: base.appendingPathComponent("v1/realtime/token"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(accessCode, forHTTPHeaderField: "X-RSAI-Access")
        req.httpBody = try JSONEncoder().encode(["model": model])
        req.timeoutInterval = 15
        let (data, resp): (Data, URLResponse)
        do { (data, resp) = try await URLSession.shared.data(for: req) } catch { throw TokenError.network(error.localizedDescription) }
        switch (resp as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: return try JSONDecoder().decode(RealtimeToken.self, from: data)
        case 401: throw TokenError.unauthorized
        case 429: throw TokenError.rateLimited
        case let c: throw TokenError.server(c)
        }
    }
}
