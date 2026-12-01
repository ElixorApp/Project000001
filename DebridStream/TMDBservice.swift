
import Foundation
import Security

// MARK: - TMDB Models

struct TMDBResponse: Decodable {
    let results: [TMDBTitle]
}

struct TMDBTitle: Decodable, Identifiable {
    let id: Int
    let title: String?
    let name: String?
    let overview: String?
    let poster_path: String?
    let backdrop_path: String?
    let release_date: String?
    let first_air_date: String?
    let vote_average: Double?
    let media_type: String?

    var displayTitle: String {
        title ?? name ?? "Untitled"
    }

    var releaseYear: String {
        let date = release_date ?? first_air_date ?? ""
        return String(date.prefix(4))
    }

    var posterURL: URL? {
        guard let path = poster_path else { return nil }
        return URL(string: "https://image.tmdb.org/t/p/w500\(path)")
    }

    var backdropURL: URL? {
        guard let path = backdrop_path else { return nil }
        return URL(string: "https://image.tmdb.org/t/p/w1280\(path)")
    }

    var rating: String {
        guard let vote_average else { return "N/A" }
        return String(format: "%.1f", vote_average)
    }

    var isTV: Bool {
        media_type == "tv" || (title == nil && name != nil)
    }

    var mediaType: String {
        isTV ? "tv" : "movie"
    }
}

// MARK: - TMDB Service

final class TMDBService {
    static let shared = TMDBService()

    private let keychainService = "com.elixor.tmdb"
    private let baseURL = "https://api.themoviedb.org/3"

    private init() {}

    // MARK: Secure Token Storage

    func saveAccessToken(_ token: String) -> Bool {
        let cleanedToken = token.trimmingCharacters(
            in: .whitespacesAndNewlines
        )

        guard !cleanedToken.isEmpty else { return false }

        let data = Data(cleanedToken.utf8)

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecValueData as String: data
        ]

        SecItemDelete(query as CFDictionary)
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    func getAccessToken() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: AnyObject?

        guard SecItemCopyMatching(
            query as CFDictionary,
            &result
        ) == errSecSuccess,
        let data = result as? Data else {
            return nil
        }

        return String(data: data, encoding: .utf8)
    }

    func deleteAccessToken() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService
        ]

        SecItemDelete(query as CFDictionary)
    }

    // MARK: Connection Test

    func testConnection() async throws -> Bool {
        let _: TMDBConfiguration = try await request(
            path: "/configuration"
        )
        return true
    }

    // MARK: Movie & TV Discovery

    func fetchTrending() async throws -> [TMDBTitle] {
        let response: TMDBResponse = try await request(
            path: "/trending/all/week"
        )
        return response.results
    }

    func fetchPopularMovies() async throws -> [TMDBTitle] {
        let response: TMDBResponse = try await request(
            path: "/movie/popular"
        )
        return response.results
    }

    func fetchPopularTV() async throws -> [TMDBTitle] {
        let response: TMDBResponse = try await request(
            path: "/tv/popular"
        )
        return response.results
    }

    func searchTitles(_ query: String) async throws -> [TMDBTitle] {
        let cleaned = query.trimmingCharacters(
            in: .whitespacesAndNewlines
        )

        guard !cleaned.isEmpty else { return [] }

        let response: TMDBResponse = try await request(
            path: "/search/multi",
            queryItems: [
                URLQueryItem(name: "query", value: cleaned),
                URLQueryItem(name: "include_adult", value: "false")
            ]
        )

        return response.results.filter {
            $0.media_type == "movie" || $0.media_type == "tv"
        }
    }

    // MARK: Request Handler

    private func request<T: Decodable>(
        path: String,
        queryItems: [URLQueryItem] = []
    ) async throws -> T {
        guard let token = getAccessToken() else {
            throw TMDBError.missingToken
        }

        var components = URLComponents(
            string: baseURL + path
        )!

        components.queryItems = queryItems.isEmpty
            ? nil
            : queryItems

        guard let url = components.url else {
            throw TMDBError.invalidResponse
        }

        var request = URLRequest(url: url)
        request.setValue(
            "Bearer \(token)",
            forHTTPHeaderField: "Authorization"
        )
        request.setValue(
            "application/json",
            forHTTPHeaderField: "Accept"
        )

        let (data, response) = try await URLSession.shared.data(
            for: request
        )

        guard let httpResponse = response as? HTTPURLResponse else {
            throw TMDBError.invalidResponse
        }

        guard (200...299).contains(httpResponse.statusCode) else {
            throw TMDBError.requestFailed(
                "TMDB returned HTTP \(httpResponse.statusCode)"
            )
        }

        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw TMDBError.decodingFailed(error.localizedDescription)
        }
    }
}

// MARK: - Supporting Models

private struct TMDBConfiguration: Decodable {
    let images: TMDBImageConfiguration?
}

private struct TMDBImageConfiguration: Decodable {
    let secure_base_url: String?
}

enum TMDBError: LocalizedError {
    case missingToken
    case invalidResponse
    case requestFailed(String)
    case decodingFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingToken:
            return "Please enter your TMDB Read Access Token."
        case .invalidResponse:
            return "TMDB returned an invalid response."
        case .requestFailed(let message):
            return message
        case .decodingFailed(let message):
            return "Could not read TMDB data: \(message)"
        }
    }
}
