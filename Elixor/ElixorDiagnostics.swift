import Foundation
import SwiftUI
import UIKit

final class ElixorDiagnostics: ObservableObject {
    static let shared = ElixorDiagnostics()

    @Published private(set) var entries: [String] = []

    private let storageKey = "ElixorPlaybackDiagnostics"
    private let maximumEntries = 700
    private let maximumEntryCharacters = 1200
    private let compactMaximumLines = 110
    private let compactMaximumCharacters = 16000

    private init() {
        let storedEntries = UserDefaults.standard.stringArray(forKey: storageKey) ?? []
        entries = storedEntries.map(Self.redactSecrets)
        if entries != storedEntries {
            UserDefaults.standard.set(entries, forKey: storageKey)
        }
        refreshCompactReport()
    }

    private var deviceHeader: [String] {
        [
            "ELIXOR COMPACT PLAYBACK REPORT",
            "Generated: \(ISO8601DateFormatter().string(from: Date()))",
            "App version: \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Unknown")",
            "Build: \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "Unknown")",
            "iOS: \(UIDevice.current.systemVersion)",
            "Device: \(UIDevice.current.model)",
            "Stored log entries: \(entries.count)"
        ]
    }

    /// Kept as the complete, unfiltered log for the optional detailed ZIP.
    var exportText: String {
        (deviceHeader + ["----------------------------------------"] + entries).joined(separator: "\n")
    }

    /// Small, paste-friendly report. Full diagnostics remain stored on device.
    @Published private(set) var compactReportText = "Preparing playback report…"

    private let persistenceQueue = DispatchQueue(label: "com.elixor.diagnostics.persistence", qos: .utility)
    private let reportQueue = DispatchQueue(label: "com.elixor.diagnostics.report", qos: .utility)
    private var pendingPersistenceWorkItem: DispatchWorkItem?
    private var pendingReportWorkItem: DispatchWorkItem?

    private func refreshCompactReport() {
        let snapshot = entries
        let header = deviceHeader
        pendingReportWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let report = self.buildCompactReport(source: snapshot, header: header)
            DispatchQueue.main.async {
                guard self.entries == snapshot else { return }
                self.compactReportText = report
            }
        }
        pendingReportWorkItem = work
        reportQueue.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    private func buildCompactReport(source: [String], header: [String]) -> String {
        let timestampFormatter = ISO8601DateFormatter()

        guard !source.isEmpty else {
            return (header + ["", "No playback diagnostics have been recorded yet."]).joined(separator: "\n")
        }

        let failures = source.indices.filter { Self.isFailure(source[$0]) }
        var selected = Set<Int>()

        // Keep the key lifecycle/provider/track events across the whole session.
        for index in source.indices where Self.isHighValue(source[index]) {
            selected.insert(index)
        }

        // Preserve the 60 seconds before and 25 seconds after every failure/recovery point.
        // If a line has no parseable timestamp, retain a small neighboring index window.
        for failureIndex in failures {
            guard let failureDate = Self.timestamp(in: source[failureIndex], formatter: timestampFormatter) else {
                let lower = max(0, failureIndex - 12)
                let upper = min(source.count - 1, failureIndex + 8)
                if lower <= upper { for index in lower...upper { selected.insert(index) } }
                continue
            }
            for index in source.indices {
                guard let date = Self.timestamp(in: source[index], formatter: timestampFormatter) else { continue }
                let delta = date.timeIntervalSince(failureDate)
                if delta >= -60 && delta <= 25 { selected.insert(index) }
            }
        }

        // Deduplicate exact repeated messages while preserving their first occurrence.
        var seen = Set<String>()
        let filtered = selected.sorted().compactMap { index -> String? in
            let line = source[index]
            let message = Self.messageWithoutTimestamp(line)
            guard seen.insert(message).inserted else { return nil }
            return line
        }

        let summary = Self.makeSummary(from: source)
        var body = header + ["", "PLAYBACK SUMMARY"] + summary + ["", "RELEVANT EVENTS"]
        let availableLines = max(0, compactMaximumLines - body.count - 1)
        let limited = Array(filtered.suffix(availableLines))
        body.append(contentsOf: limited)

        if filtered.count > limited.count {
            body.append("[\(filtered.count - limited.count) earlier relevant lines omitted to keep this report short]")
        }

        var result = body.joined(separator: "\n")
        if result.count > compactMaximumCharacters {
            result = String(result.prefix(compactMaximumCharacters))
            result += "\n[Report truncated at \(compactMaximumCharacters) characters]"
        }
        return result
    
    }

    private func schedulePersistence() {
        pendingPersistenceWorkItem?.cancel()
        let snapshot = entries
        let key = storageKey
        let work = DispatchWorkItem {
            UserDefaults.standard.set(snapshot, forKey: key)
        }
        pendingPersistenceWorkItem = work
        persistenceQueue.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    func log(_ message: String) {
        let timestamp = ISO8601DateFormatter().string(from: Date())
        let boundedMessage = String(message.prefix(maximumEntryCharacters))
        let entry = "[\(timestamp)] \(Self.redactSecrets(boundedMessage))"
        DispatchQueue.main.async {
            self.entries.append(entry)
            if self.entries.count > self.maximumEntries {
                self.entries.removeFirst(self.entries.count - self.maximumEntries)
            }
            self.refreshCompactReport()
            self.schedulePersistence()
        }
    }

    func makeExportZip(completion: @escaping (URL?) -> Void) {
        let snapshot = entries
        let header = deviceHeader
        persistenceQueue.async {
            let compact = self.buildCompactReport(source: snapshot, header: header)
            let metadata = (header + [
                "Full log entries: \(snapshot.count)",
                "Privacy: API keys, bearer tokens, and common URL credentials are redacted."
            ]).joined(separator: "\n")
            let readme = "Elixor diagnostic export\nIncludes a compact paste-friendly summary and the complete recent playback log. The full log remains available only when you choose to share this detailed ZIP.\nNo video or audio media is included.\n"
            let full = (header + ["----------------------------------------"] + snapshot).joined(separator: "\n")
            let files: [(String, Data)] = [
                ("manifest.txt", Data(metadata.utf8)),
                ("compact-playback-report.txt", Data(compact.utf8)),
                ("playback-diagnostics-full.txt", Data(full.utf8)),
                ("README.txt", Data(readme.utf8))
            ]
            let url: URL?
            do {
                let zipData = Self.makeStoredZip(files: files)
                let filename = "Elixor-Detailed-Diagnostics-\(Int(Date().timeIntervalSince1970)).zip"
                let destination = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
                try zipData.write(to: destination, options: .atomic)
                url = destination
            } catch {
                url = nil
            }
            DispatchQueue.main.async { completion(url) }
        }
    }

    private static func makeSummary(from lines: [String]) -> [String] {
        func latest(_ terms: [String]) -> String? {
            lines.reversed().first { line in
                let lower = line.lowercased()
                return terms.contains { lower.contains($0) }
            }
        }
        func value(_ terms: [String]) -> String {
            guard let line = latest(terms) else { return "Not captured" }
            return messageWithoutTimestamp(line)
        }

        let request = value(["episode_request", "playback_request", "movie_request"])
        let selected = value(["episode_stream_selected", "stream_selected", "source_selected", "selected_source"])
        let video = value(["video format", "video track", "video codec", "video-params", "video:"])
        let audio = value(["auto audio selection", "audio track selected", "audio track:", "audio codec", "audio preferences applied"])
        let subtitles = value(["subtitle track selected", "subtitle track:", "subtitle tracks", "subtitles"])
        let recovery = latest(["recovery", "fallback", "retry succeeded", "playback recovered", "mpv file loaded", "playback started"])
        let failures = lines.filter(isFailure).count

        return [
            "Request: \(request)",
            "Selected source: \(selected)",
            "Video: \(video)",
            "Audio: \(audio)",
            "Subtitles: \(subtitles)",
            "Failure/error events: \(failures)",
            "Recovery/fallback: \(recovery.map(messageWithoutTimestamp) ?? "No recovery event captured")"
        ]
    }

    private static func isHighValue(_ line: String) -> Bool {
        let value = line.lowercased()
        let terms = [
            "episode_request", "playback_request", "movie_request",
            "provider_", "provider ", "purefire", "mediafusion", "torrentio",
            "episode_stream_selected", "stream_selected", "source_selected",
            "candidate_accepted", "candidate_rejected", "torrent", "cache",
            "mpv file loaded", "file loaded", "playback started", "playback stopped",
            "video format", "video track", "video codec", "audio track",
            "audio preferences", "auto audio selection", "subtitle track",
            "subtitle selected", "track selected", "next_episode_handoff",
            "seek", "stall", "buffer", "recovery", "fallback", "retry"
        ]
        guard terms.contains(where: value.contains) else { return isFailure(line) }
        // Routine renderer chatter and repetitive GPU capability probes add no diagnostic value.
        if value.contains("drawableSize") || value.contains("color property") ||
            value.contains("render tick") || value.contains("frame presented") {
            return false
        }
        return true
    }

    private static func isFailure(_ line: String) -> Bool {
        let value = line.lowercased()
        return [
            "fatal:", " error=", " error:", "failed", "failure", "timeout",
            "timed out", "unable to play", "no playable", "could not initialize",
            "stalled", "stall detected", "recovery", "fallback", "retry"
        ].contains(where: value.contains)
    }

    private static func timestamp(in line: String, formatter: ISO8601DateFormatter) -> Date? {
        guard let start = line.firstIndex(of: "["),
              let end = line[start...].firstIndex(of: "]") else { return nil }
        let raw = String(line[line.index(after: start)..<end])
        return formatter.date(from: raw)
    }

    private static func messageWithoutTimestamp(_ line: String) -> String {
        guard let end = line.firstIndex(of: "]"), line.first == "[" else { return line }
        return String(line[line.index(after: end)...]).trimmingCharacters(in: .whitespaces)
    }

    private static func redactSecrets(_ message: String) -> String {
        let patterns = [
            #"(?i)([?&](?:token|api[_-]?key|apikey|access[_-]?token)=)[^&#\s]+"#,
            #"(?i)(authorization:\s*bearer\s+)[A-Za-z0-9._~+/-]+=*"#,
            #"(?i)((?:api[_-]?key|access[_-]?token|refresh[_-]?token)\s*[:=]\s*)[^\s,;]+"#
        ]
        return patterns.reduce(message) { value, pattern in
            value.replacingOccurrences(of: pattern, with: "$1[REDACTED]", options: .regularExpression)
        }
    }

    private static func makeStoredZip(files: [(String, Data)]) -> Data {
        var output = Data()
        var centralDirectory = Data()
        for (name, contents) in files {
            let nameData = Data(name.utf8)
            let checksum = crc32(contents)
            let size = UInt32(contents.count)
            let localOffset = UInt32(output.count)

            output.appendLE(UInt32(0x04034b50))
            output.appendLE(UInt16(20))
            output.appendLE(UInt16(0))
            output.appendLE(UInt16(0))
            output.appendLE(UInt16(0))
            output.appendLE(UInt16(0))
            output.appendLE(checksum)
            output.appendLE(size)
            output.appendLE(size)
            output.appendLE(UInt16(nameData.count))
            output.appendLE(UInt16(0))
            output.append(nameData)
            output.append(contents)

            centralDirectory.appendLE(UInt32(0x02014b50))
            centralDirectory.appendLE(UInt16(20))
            centralDirectory.appendLE(UInt16(20))
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(checksum)
            centralDirectory.appendLE(size)
            centralDirectory.appendLE(size)
            centralDirectory.appendLE(UInt16(nameData.count))
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(UInt32(0))
            centralDirectory.appendLE(localOffset)
            centralDirectory.append(nameData)
        }

        let centralOffset = UInt32(output.count)
        output.append(centralDirectory)
        output.appendLE(UInt32(0x06054b50))
        output.appendLE(UInt16(0))
        output.appendLE(UInt16(0))
        output.appendLE(UInt16(files.count))
        output.appendLE(UInt16(files.count))
        output.appendLE(UInt32(centralDirectory.count))
        output.appendLE(centralOffset)
        output.appendLE(UInt16(0))
        return output
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xffffffff
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc & 1) == 1 ? (crc >> 1) ^ 0xedb88320 : (crc >> 1)
            }
        }
        return crc ^ 0xffffffff
    }

    func clear() {
        DispatchQueue.main.async {
            self.entries.removeAll()
            self.pendingPersistenceWorkItem?.cancel()
            self.pendingReportWorkItem?.cancel()
            self.refreshCompactReport()
            let key = self.storageKey
            self.persistenceQueue.async { UserDefaults.standard.removeObject(forKey: key) }
        }
    }
}

private extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        var littleEndian = value.littleEndian
        Swift.withUnsafeBytes(of: &littleEndian) { append(contentsOf: $0) }
    }
}

struct SupportAndDiagnosticsView: View {
    @StateObject private var diagnostics = ElixorDiagnostics.shared
    @State private var exportURL: URL?
    @State private var showExportError = false
    @State private var copiedReport = false
    @State private var showClearConfirmation = false

    private let accent = Color(red: 0.84, green: 0.70, blue: 0.43)

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            supportCard

            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Playback diagnostics")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                    Text("Tools to help identify and report playback issues")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }

                Text("Reproduce a playback issue, then copy the compact report or export the detailed logs. Your diagnostic history stays on this device unless you choose to share it.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    UIPasteboard.general.string = diagnostics.compactReportText
                    copiedReport = true
                } label: {
                    Label(
                        copiedReport ? "Compact Report Copied" : "Copy Compact Report",
                        systemImage: copiedReport ? "checkmark" : "doc.on.doc"
                    )
                    .font(.system(size: 14, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(15)
                    .background(
                        LinearGradient(
                            colors: [accent, Color(red: 0.72, green: 0.55, blue: 0.29)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .foregroundStyle(Color.black.opacity(0.9))
                    .clipShape(RoundedRectangle(cornerRadius: 13))
                }
                .buttonStyle(.plain)

                Button {
                    diagnostics.makeExportZip { url in
                        exportURL = url
                        if url == nil { showExportError = true }
                    }
                } label: {
                    Label("Export Detailed ZIP", systemImage: "archivebox")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(13)
                        .background(Color.white.opacity(0.075))
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 13))
                        .overlay(RoundedRectangle(cornerRadius: 13).stroke(.white.opacity(0.07), lineWidth: 1))
                }
                .buttonStyle(.plain)

                if let exportURL {
                    ShareLink(item: exportURL) {
                        Label("Share Detailed ZIP", systemImage: "square.and.arrow.up")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(13)
                            .background(Color.white.opacity(0.075))
                            .foregroundStyle(accent)
                            .clipShape(RoundedRectangle(cornerRadius: 13))
                    }
                }

                HStack {
                    Text("\(diagnostics.entries.count) recent entries saved on this device")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear logs", role: .destructive) {
                        showClearConfirmation = true
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .tint(accent)
                }
                .padding(.top, 2)

                Text("REPORT PREVIEW")
                    .font(.system(size: 9, weight: .heavy))
                    .tracking(1.5)
                    .foregroundStyle(accent)
                    .padding(.top, 3)

                ScrollView {
                    Text(diagnostics.compactReportText)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.82))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(13)
                }
                .frame(height: 190)
                .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 13))
                .overlay(RoundedRectangle(cornerRadius: 13).stroke(.white.opacity(0.06), lineWidth: 1))
            }
            .padding(17)
            .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.065), lineWidth: 1))
        }
        .alert("Couldn't create diagnostics ZIP", isPresented: $showExportError) {
            Button("OK", role: .cancel) {}
        }
        .confirmationDialog(
            "Clear all saved playback diagnostics?",
            isPresented: $showClearConfirmation,
            titleVisibility: .visible
        ) {
            Button("Clear Diagnostics", role: .destructive) {
                diagnostics.clear()
                exportURL = nil
                copiedReport = false
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This only removes diagnostic logs stored on this device.")
        }
    }

    private var supportCard: some View {
        VStack(alignment: .leading, spacing: 13) {
            VStack(alignment: .leading, spacing: 5) {
                Text("NEED A HAND?")
                    .font(.system(size: 10, weight: .heavy))
                    .tracking(1.7)
                    .foregroundStyle(accent)
                Text("We're here to help.")
                    .font(.system(size: 21, weight: .medium, design: .serif))
                    .foregroundStyle(Color(red: 0.97, green: 0.96, blue: 0.93))
                Text("Questions, playback trouble, or ideas for Elixor? Get in touch or join the community.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Link(destination: URL(string: "mailto:elixorcinema@gmail.com?subject=Elixor%20Support")!) {
                supportActionRow(
                    icon: "envelope.fill",
                    title: "Email support",
                    subtitle: "elixorcinema@gmail.com"
                )
            }
            .buttonStyle(.plain)

            Divider().overlay(.white.opacity(0.08))

            Link(destination: URL(string: "https://www.reddit.com/r/ElixorApp/s/68snKSzeG8")!) {
                supportActionRow(
                    icon: "bubble.left.and.bubble.right.fill",
                    title: "Elixor Community",
                    subtitle: "Join the discussion on Reddit"
                )
            }
            .buttonStyle(.plain)

            Divider().overlay(.white.opacity(0.08))

            Link(destination: URL(string: "https://buymeacoffee.com/Elixor")!) {
                supportActionRow(
                    icon: "heart.fill",
                    title: "Support Development",
                    subtitle: "Buy the developer a coffee"
                )
            }
            .buttonStyle(.plain)

            Divider().overlay(.white.opacity(0.08))

            Link(destination: URL(string: "https://www.reddit.com/user/ElixorDev/")!) {
                supportActionRow(
                    icon: "person.crop.circle",
                    title: "Follow the Developer",
                    subtitle: "u/ElixorDev"
                )
            }
            .buttonStyle(.plain)
        }
        .padding(17)
        .background(
            LinearGradient(
                colors: [Color(red: 0.16, green: 0.13, blue: 0.085), Color.white.opacity(0.025)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 18)
        )
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(accent.opacity(0.18), lineWidth: 1))
    }

    private func supportActionRow(icon: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 36, height: 36)
                .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "arrow.up.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(accent.opacity(0.8))
        }
        .contentShape(Rectangle())
    }
}
