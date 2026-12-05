import Foundation
import ElixorSubtitleProbe

/// Bounded, read-only FFmpeg PGS packet inspection. It does not write sidecars or alter MPV.
enum ElixorSubtitleExtractionProbe {
    static func run(url: URL, completion: @escaping (String) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let report = url.absoluteString.withCString { pointer -> String in
                guard let result = elixor_subtitle_probe_run(pointer, 32 * 1024 * 1024, 20_000) else {
                    return "SUBTITLE PACKET CAPTURE: bridge returned no result."
                }
                defer { elixor_subtitle_probe_free(result) }
                return String(cString: result)
            }
            DispatchQueue.main.async { completion(report) }
        }
    }
}


/// Produces a short, timestamped PGS SUP sidecar around the current playback position.
enum ElixorPGSSidecarExtractor {
    static func extract(url: URL, streamIndex: Int, position: Double,
                        completion: @escaping (URL?, String) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let output = FileManager.default.temporaryDirectory
                .appendingPathComponent("elixor-pgs-\(UUID().uuidString).sup")
            let report = url.absoluteString.withCString { source in
                output.path.withCString { destination -> String in
                    guard let result = elixor_extract_pgs_window(
                        source, Int32(streamIndex), max(0, position - 3), 30,
                        destination, 48 * 1024 * 1024, 25_000
                    ) else { return "PGS EXTRACTION: bridge returned no result." }
                    defer { elixor_subtitle_probe_free(result) }
                    return String(cString: result)
                }
            }
            let usable = (try? output.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            DispatchQueue.main.async {
                completion(usable > 13 ? output : nil, report + "; file_bytes=\(usable)")
                if usable <= 13 { try? FileManager.default.removeItem(at: output) }
            }
        }
    }
}
