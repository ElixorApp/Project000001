import Foundation
import SwiftUI
import UIKit

final class ElixorDiagnostics: ObservableObject {
    static let shared = ElixorDiagnostics()

    @Published private(set) var entries: [String] = []

    private let storageKey = "ElixorPlaybackDiagnostics"
    private let maximumEntries = 700

    private init() {
        let storedEntries = UserDefaults.standard.stringArray(
            forKey: storageKey
        ) ?? []
        entries = storedEntries.map(Self.redactSecrets)
        if entries != storedEntries {
            UserDefaults.standard.set(entries, forKey: storageKey)
        }
    }

    var exportText: String {
        ([
            "ELIXOR PLAYBACK DIAGNOSTICS",
            "Generated: \(Date())",
            "iOS: \(UIDevice.current.systemVersion)",
            "Device: \(UIDevice.current.model)",
            "----------------------------------------"
        ] + entries).joined(separator: "\n")
    }

    func log(_ message: String) {
        let timestamp = ISO8601DateFormatter().string(from: Date())
        let entry = "[\(timestamp)] \(Self.redactSecrets(message))"

        DispatchQueue.main.async {
            self.entries.append(entry)

            if self.entries.count > self.maximumEntries {
                self.entries.removeFirst(
                    self.entries.count - self.maximumEntries
                )
            }

            UserDefaults.standard.set(
                self.entries,
                forKey: self.storageKey
            )
        }
    }

    private static func redactSecrets(_ message: String) -> String {
        let patterns = [
            #"(?i)([?&](?:token|api[_-]?key|apikey|access[_-]?token)=)[^&#\\s]+"#,
            #"(?i)(authorization:\\s*bearer\\s+)[A-Za-z0-9._~+/-]+=*"#
        ]

        return patterns.reduce(message) { value, pattern in
            value.replacingOccurrences(
                of: pattern,
                with: "$1[REDACTED]",
                options: .regularExpression
            )
        }
    }

    func clear() {
        DispatchQueue.main.async {
            self.entries.removeAll()
            UserDefaults.standard.removeObject(
                forKey: self.storageKey
            )
        }
    }
}

struct PlaybackDiagnosticsView: View {
    @StateObject private var diagnostics = ElixorDiagnostics.shared

    private let accent = Color(
        red: 0.35,
        green: 0.55,
        blue: 1.0
    )

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Playback Diagnostics")
                    .font(.system(size: 19, weight: .bold))

                Text("Audio engine and track troubleshooting")
                    .font(.system(size: 12))
                    .foregroundStyle(accent)
            }

            Text("Play a movie, reproduce an audio problem, then return here to inspect or copy the playback log.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                Button {
                    UIPasteboard.general.string =
                        diagnostics.exportText
                } label: {
                    Label(
                        "Copy Diagnostics",
                        systemImage: "doc.on.doc"
                    )
                    .font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(14)
                    .background(accent)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                Button {
                    diagnostics.clear()
                } label: {
                    Label("Clear", systemImage: "trash")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(14)
                        .background(Color.white.opacity(0.10))
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }

            Text("\(diagnostics.entries.count) entries saved")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)

            ScrollView {
                Text(
                    diagnostics.entries.isEmpty
                    ? "No diagnostics yet. Start playing a movie."
                    : diagnostics.entries.joined(separator: "\n")
                )
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.white.opacity(0.85))
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .padding(12)
            }
            .frame(height: 230)
            .background(Color.black.opacity(0.35))
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }
}
