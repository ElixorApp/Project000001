
import Foundation

struct TorBoxTorrent: Codable, Identifiable {
    let id: Int
    let name: String?
    let hash: String?
    let size: Int64?
    let progress: Double?
    let downloadState: String?
    let seeds: Int?
    let peers: Int?
    let downloadSpeed: Int64?
    let uploadSpeed: Int64?
    let eta: Int?
    let createdAt: String?

    var displayName: String {
        name ?? "Unknown Torrent"
    }

    var status: String {
        downloadState ?? "Unknown"
    }

    var formattedSize: String {
        guard let size else { return "Unknown size" }

        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: size)
    }

    var formattedProgress: Double {
        min(max(progress ?? 0, 0), 100)
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case hash
        case size
        case progress
        case downloadState = "download_state"
        case seeds
        case peers
        case downloadSpeed = "download_speed"
        case uploadSpeed = "upload_speed"
        case eta
        case createdAt = "created_at"
    }
}

struct TorBoxTorrentResponse: Codable {
    let success: Bool
    let error: String?
    let detail: String?
    let data: [TorBoxTorrent]?
}
