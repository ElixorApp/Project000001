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


/// Produces a timestamped Matroska PGS sidecar with enough forward coverage to survive extraction latency.
enum ElixorPGSSidecarExtractor {
    private static func reportValue(_ key: String, in report: String) -> Double? {
        guard let tail = report.components(separatedBy: "\(key)=").dropFirst().first,
              let token = tail.split(separator: ";", maxSplits: 1).first else {
            return nil
        }
        return Double(token.trimmingCharacters(in: .whitespaces))
    }

    static func extract(url: URL, streamIndex: Int, position: Double,
                        completion: @escaping (URL?, String) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let output = FileManager.default.temporaryDirectory
                .appendingPathComponent("elixor-pgs-\(UUID().uuidString).mkv")
            let report = url.absoluteString.withCString { source in
                output.path.withCString { destination -> String in
                    guard let result = elixor_extract_pgs_window(
                        source, Int32(streamIndex), max(0, position - 3), 20,
                        destination, 96 * 1024 * 1024, 30_000
                    ) else { return "PGS EXTRACTION: bridge returned no result." }
                    defer { elixor_subtitle_probe_free(result) }
                    return String(cString: result)
                }
            }
            let usable = (try? output.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0

            // A non-empty file is not proof of a complete sidecar. In particular,
            // byte/time-budget exits can leave a valid-looking but truncated SUP.
            // Only hand a sidecar to the player when FFmpeg reached the end of the
            // requested validation window (or EOF near the file tail).
            let completedWindow = report.contains("reason=window_complete")
            let reachedEOF = report.contains("reason=eof")
            let requestedEnd = reportValue("requested_end_seconds", in: report)
            let duration = reportValue("duration_seconds", in: report)
            // EOF is only a valid completion when the requested window actually
            // reaches the media's tail. An unexpected early EOF must be rejected.
            let eofAtMediaTail = reachedEOF &&
                requestedEnd != nil && duration != nil &&
                duration! > 0 && requestedEnd! >= duration! - 1.0
            let packetCount = report
                .components(separatedBy: "packets_written=")
                .dropFirst()
                .first
                .map { String($0.prefix { $0.isNumber }) }
                .flatMap { Int($0) } ?? 0
            let validSUP = report.contains("sup_valid=1")
            let successful = usable > 13 && packetCount > 0 && validSUP &&
                (completedWindow || eofAtMediaTail)

            DispatchQueue.main.async {
                completion(successful ? output : nil,
                           report + "; file_bytes=\(usable); sidecar_accepted=\(successful)")
                if !successful { try? FileManager.default.removeItem(at: output) }
            }
        }
    }
}
