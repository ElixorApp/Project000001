import Foundation
import SwiftUI
import UIKit

final class ElixorDiagnostics: ObservableObject {
    static let shared = ElixorDiagnostics()

    @Published private(set) var entries: [String] = []

    private let storageKey = "ElixorPlaybackDiagnostics"
    private let maximumEntries = 700
    private let maximumEntryCharacters = 1200

    private init() {
        let storedEntries = UserDefaults.standard.stringArray(forKey: storageKey) ?? []
        entries = storedEntries.map(Self.redactSecrets)
        if entries != storedEntries {
            UserDefaults.standard.set(entries, forKey: storageKey)
        }
    }

    var exportText: String {
        ([
            "ELIXOR PLAYBACK DIAGNOSTICS",
            "Generated: \(ISO8601DateFormatter().string(from: Date()))",
            "App version: \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Unknown")",
            "Build: \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "Unknown")",
            "iOS: \(UIDevice.current.systemVersion)",
            "Device: \(UIDevice.current.model)",
            "----------------------------------------"
        ] + entries).joined(separator: "\n")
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
            UserDefaults.standard.set(self.entries, forKey: self.storageKey)
        }
    }

    func makeExportZip() -> URL? {
        let metadata = [
            "Elixor Diagnostics",
            "Generated: \(ISO8601DateFormatter().string(from: Date()))",
            "App version: \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Unknown")",
            "Build: \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "Unknown")",
            "iOS: \(UIDevice.current.systemVersion)",
            "Device: \(UIDevice.current.model)",
            "Log entries: \(entries.count)",
            "Privacy: API keys, bearer tokens, and common URL credentials are redacted."
        ].joined(separator: "\n")
        let logText = exportText
        let readme = "Elixor diagnostic export\nContains recent app-generated playback and stream-selection events.\nNo video, audio, account password, or provider API key is intentionally included.\n"
        let files: [(String, Data)] = [
            ("manifest.txt", Data(metadata.utf8)),
            ("playback-diagnostics.txt", Data(logText.utf8)),
            ("README.txt", Data(readme.utf8))
        ]
        do {
            let zipData = Self.makeStoredZip(files: files)
            let filename = "Elixor-Diagnostics-\(Int(Date().timeIntervalSince1970)).zip"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
            try zipData.write(to: url, options: .atomic)
            return url
        } catch {
            log("DIAGNOSTICS_ZIP_EXPORT_FAILED error=\(error.localizedDescription)")
            return nil
        }
    }

    private static func redactSecrets(_ message: String) -> String {
        let patterns = [
            #"(?i)([?&](?:token|api[_-]?key|apikey|access[_-]?token)=)[^&#\s]+"#,
            #"(?i)(authorization:\\s*bearer\\s+)[A-Za-z0-9._~+/-]+=*"#,
            #"(?i)((?:api[_-]?key|access[_-]?token|refresh[_-]?token)\\s*[:=]\\s*)[^\\s,;]+"#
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
                crc = (crc & 1) == 1 ? (crc >> 1) ^ 0xedb88320 : crc >> 1
            }
        }
        return crc ^ 0xffffffff
    }

    func clear() {
        DispatchQueue.main.async {
            self.entries.removeAll()
            UserDefaults.standard.removeObject(forKey: self.storageKey)
        }
    }
}

private extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        var littleEndian = value.littleEndian
        Swift.withUnsafeBytes(of: &littleEndian) { append(contentsOf: $0) }
    }
}

struct PlaybackDiagnosticsView: View {
    @StateObject private var diagnostics = ElixorDiagnostics.shared
    @State private var exportURL: URL?
    @State private var showExportError = false

    private let accent = Color(red: 0.35, green: 0.55, blue: 1.0)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Playback Diagnostics").font(.system(size: 19, weight: .bold))
                Text("Compact troubleshooting bundle").font(.system(size: 12)).foregroundStyle(accent)
            }
            Text("Reproduce a playback issue, then export one ZIP containing recent playback events and device/build information.")
                .font(.system(size: 13)).foregroundStyle(.secondary)

            HStack(spacing: 10) {
                Button {
                    exportURL = diagnostics.makeExportZip()
                    if exportURL == nil { showExportError = true }
                } label: {
                    Label("Create Diagnostics ZIP", systemImage: "archivebox")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(14)
                        .background(accent)
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                Button {
                    UIPasteboard.general.string = diagnostics.exportText
                } label: {
                    Label("Copy Log", systemImage: "doc.on.doc")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(14)
                        .background(Color.white.opacity(0.10))
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
            if let exportURL {
                ShareLink(item: exportURL) {
                    Label("Share Diagnostics ZIP", systemImage: "square.and.arrow.up")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(14)
                        .background(Color.white.opacity(0.10))
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
            Button {
                diagnostics.clear()
                exportURL = nil
            } label: {
                Label("Clear Diagnostics", systemImage: "trash")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            Text("\(diagnostics.entries.count) recent entries saved (maximum 700)")
                .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            ScrollView {
                Text(diagnostics.entries.isEmpty ? "No diagnostics yet. Start playing a movie or episode." : diagnostics.entries.joined(separator: "\n"))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(12)
            }
            .frame(height: 190)
            .background(Color.black.opacity(0.35))
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .alert("Couldn't create diagnostics ZIP", isPresented: $showExportError) {
            Button("OK", role: .cancel) {}
        }
    }
}
