
import SwiftUI

struct TorBoxTorrentDetailView: View {
    let torrent: TorBoxTorrent

    private let accent = Color(red: 0.35, green: 0.55, blue: 1.0)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(torrent.displayName)
                        .font(.system(size: 24, weight: .bold))

                    Text(torrent.status.replacingOccurrences(
                        of: "_",
                        with: " "
                    ).capitalized)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(accent)

                    Text(torrent.formattedSize)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("FILES")
                            .font(.system(size: 12, weight: .bold))
                            .tracking(1.5)

                        Spacer()

                        Text("\(torrent.files?.count ?? 0) items")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }

                    if let files = torrent.files, !files.isEmpty {
                        ForEach(files) { file in
                            HStack(spacing: 12) {
                                Image(systemName: file.displayName
                                    .lowercased()
                                    .hasSuffix(".mkv") ||
                                    file.displayName.lowercased().hasSuffix(".mp4")
                                    ? "film"
                                    : "doc")
                                    .font(.system(size: 19))
                                    .foregroundStyle(accent)
                                    .frame(width: 42, height: 42)
                                    .background(accent.opacity(0.12))
                                    .clipShape(RoundedRectangle(cornerRadius: 10))

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(file.displayName)
                                        .font(.system(size: 13, weight: .medium))
                                        .lineLimit(2)

                                    Text(file.formattedSize)
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }

                                Spacer()
                            }
                            .padding(12)
                            .background(Color.white.opacity(0.055))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                    } else {
                        VStack(spacing: 10) {
                            Image(systemName: "folder")
                                .font(.system(size: 30))
                                .foregroundStyle(.secondary)

                            Text("No file information available")
                                .font(.system(size: 14, weight: .medium))

                            Text("TorBox didn't return any files for this torrent.")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 35)
                    }
                }
            }
            .padding(20)
        }
        .background(Color.black.ignoresSafeArea())
        .navigationTitle("Torrent Details")
        .navigationBarTitleDisplayMode(.inline)
        .preferredColorScheme(.dark)
    }
}
