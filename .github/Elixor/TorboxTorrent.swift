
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
    let files: [TorBoxFile]?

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
        min(max((progress ?? 0) * 100, 0), 100)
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
        case files
    }
}

struct TorBoxFile: Codable, Identifiable {
    let id: Int
    let name: String?
    let size: Int64?
    let hash: String?
    let md5: String?
    let zipped: Bool?
    let infected: Bool?
    let mimetype: String?
    let shortName: String?
    let absolutePath: String?
    let opensubtitlesHash: String?

    var displayName: String {
        name ?? shortName ?? "Unknown file"
    }

    var formattedSize: String {
        guard let size else { return "Unknown size" }

        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: size)
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case size
        case hash
        case md5
        case zipped
        case infected
        case mimetype
        case shortName = "short_name"
        case absolutePath = "absolute_path"
        case opensubtitlesHash = "opensubtitles_hash"
    }
}

struct TorBoxTorrentResponse: Codable {
    let success: Bool
    let error: String?
    let detail: String?
    let data: [TorBoxTorrent]?
}
