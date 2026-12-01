
import SwiftUI
import AVKit
import AVFoundation

struct ElixorPlayerView: View {
    let player: AVPlayer
    let title: String

    @Environment(\.dismiss) private var dismiss

    @State private var playbackError: String?
    @State private var statusObservation: NSKeyValueObservation?

    var body: some View {
        ZStack(alignment: .top) {
            Color.black
                .ignoresSafeArea()

            VideoPlayer(player: player)
                .ignoresSafeArea()

            if let playbackError {
                VStack(spacing: 14) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 34))
                        .foregroundStyle(.orange)

                    Text("Playback Failed")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.white)

                    Text(playbackError)
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.8))
                        .multilineTextAlignment(.center)
                        .textSelection(.enabled)

                    Button {
                        playbackError = nil
                        player.seek(to: .zero)
                        player.play()
                    } label: {
                        Label("Try Again", systemImage: "arrow.clockwise")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .padding(.top, 6)
                }
                .padding(24)
                .frame(maxWidth: .infinity)
                .background(.black.opacity(0.85))
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .padding(24)
            }

            HStack(spacing: 12) {
                Button {
                    player.pause()
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(.black.opacity(0.55))
                        .clipShape(Circle())
                }

                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
        }
        .preferredColorScheme(.dark)
        .onAppear {
            observePlayback()
            player.play()
        }
        .onDisappear {
            statusObservation = nil
            player.pause()
        }
    }

    private func observePlayback() {
        guard let item = player.currentItem else {
            playbackError = "No video item was loaded."
            return
        }

        statusObservation = item.observe(
            \.status,
            options: [.initial, .new]
        ) { item, _ in
            if item.status == .failed {
                DispatchQueue.main.async {
                    let error = item.error as NSError?

                    let description = error?.localizedDescription
                        ?? "Unknown playback error."

                    let details = """
                    \(description)

                    Error domain: \(error?.domain ?? "Unknown")
                    Error code: \(error?.code ?? 0)
                    """

                    playbackError = details
                }
            }
        }
    }
}
