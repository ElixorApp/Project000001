
import SwiftUI

struct TorBoxLibraryView: View {
    @State private var torrents: [TorBoxTorrent] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    private let accent = Color(red: 0.84, green: 0.70, blue: 0.43)

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("TorBox Library")
                            .font(.system(size: 28, weight: .bold))

                        Text("\(torrents.count) items in your TorBox library")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button {
                        Task {
                            await loadTorrents()
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(12)
                            .background(Color.white.opacity(0.10))
                            .clipShape(Circle())
                    }
                    .disabled(isLoading)
                }

                if isLoading && torrents.isEmpty {
                    Spacer()

                    ProgressView("Loading your library...")
                        .frame(maxWidth: .infinity)

                    Spacer()
                } else if let errorMessage {
                    Spacer()

                    VStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 34))
                            .foregroundStyle(.orange)

                        Text("Couldn't load library")
                            .font(.system(size: 18, weight: .semibold))

                        Text(errorMessage)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)

                        Button("Try Again") {
                            Task {
                                await loadTorrents()
                            }
                        }
                        .fontWeight(.semibold)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 12)
                        .background(accent)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .frame(maxWidth: .infinity)

                    Spacer()
                } else if torrents.isEmpty {
                    Spacer()

                    VStack(spacing: 12) {
                        Image(systemName: "tray")
                            .font(.system(size: 38))
                            .foregroundStyle(.secondary)

                        Text("Your library is empty")
                            .font(.system(size: 18, weight: .semibold))

                        Text("Your TorBox torrents will appear here.")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)

                    Spacer()
                } else {
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            ForEach(torrents) { torrent in
                                NavigationLink {
                                    TorBoxTorrentDetailView(torrent: torrent)
                                } label: {
                                    torrentCard(torrent)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .refreshable {
                        await loadTorrents()
                    }
                }
            }
            .padding(22)
            .task {
                await loadTorrents()
            }
            .background(Color.black.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
        .preferredColorScheme(.dark)
    }

    private func torrentCard(_ torrent: TorBoxTorrent) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "film")
                    .font(.system(size: 20))
                    .foregroundStyle(accent)
                    .frame(width: 44, height: 44)
                    .background(accent.opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                VStack(alignment: .leading, spacing: 5) {
                    Text(torrent.displayName)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(2)

                    Text(torrent.status.replacingOccurrences(
                        of: "_",
                        with: " "
                    ).capitalized)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
            }

            ProgressView(value: torrent.formattedProgress, total: 100)
                .tint(accent)

            HStack {
                Text("\(Int(torrent.formattedProgress))%")
                    .foregroundStyle(accent)

                Spacer()

                Text(torrent.formattedSize)
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: 11, weight: .medium))
        }
        .padding(15)
        .background(Color.white.opacity(0.055))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    @MainActor
    private func loadTorrents() async {
        isLoading = true
        errorMessage = nil

        defer {
            isLoading = false
        }

        do {
            torrents = try await TorBoxService.shared.getTorrents()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
