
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
            Color.black.ignoresSafeArea()

            VideoPlayer(player: player)
                .ignoresSafeArea()

            if let errorMessage = playbackError {
                VStack(spacing: 14) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.largeTitle)
                        .foregroundColor(.orange)

                    Text("Playback Failed")
                        .font(.title2.bold())

                    Text(errorMessage)
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .textSelection(.enabled)

                    Button {
                        playbackError = nil
                        player.seek(to: .zero)
                        player.play()
                    } label: {
                        Label("Try Again", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(24)
                .frame(maxWidth: .infinity)
                .background(.black.opacity(0.9))
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .padding(24)
            }

            HStack {
                Button {
                    player.pause()
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.headline)
                        .foregroundColor(.white)
                        .padding(12)
                        .background(.black.opacity(0.6))
                        .clipShape(Circle())
                }

                Text(title)
                    .font(.headline)
                    .foregroundColor(.white)
                    .lineLimit(1)

                Spacer()
            }
            .padding()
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
        ) { observedItem, _ in
            if observedItem.status == .failed {
                DispatchQueue.main.async {
                    let error = observedItem.error as NSError?
                    let description = error?.localizedDescription
                        ?? "Unknown playback error."

                    playbackError = """
                    \(description)

                    Error domain: \(error?.domain ?? "Unknown")
                    Error code: \(error?.code ?? 0)
                    """
                }
            }
        }
    }
}
