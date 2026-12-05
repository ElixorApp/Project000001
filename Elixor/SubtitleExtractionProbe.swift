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
