
import SwiftUI
import UIKit
import VLCKit

struct ElixorPlayerView: View {
    let url: URL
    let title: String

    @Binding var streams: [ElixorStreamCandidate]

    @Environment(\.dismiss) private var dismiss

    @State private var mediaPlayer = VLCMediaPlayer()
    @State private var isPlaying = true
    @State private var showSourcePicker = false
    @State private var activeURL: URL
    @State private var activeSourceLabel: String

    init(
        url: URL,
        title: String,
        streams: Binding<[ElixorStreamCandidate]>
    ) {
        self.url = url
        self.title = title
        self._streams = streams

        let initialStream = streams.wrappedValue.first {
            $0.url == url
        }

        _activeURL = State(initialValue: url)
        _activeSourceLabel = State(
            initialValue: initialStream.map {
                "\($0.providerName) — \($0.streamName)"
            } ?? "Current stream"
        )
    }

    var body: some View {
        ZStack {
            Color.black
                .ignoresSafeArea()

            VLCVideoSurface(player: mediaPlayer)
                .ignoresSafeArea()

            VStack {
                HStack(spacing: 14) {
                    Button {
                        mediaPlayer.pause()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .padding(12)
                            .background(.black.opacity(0.65))
                            .clipShape(Circle())
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(title)
                            .font(.headline)
                            .foregroundStyle(.white)
                            .lineLimit(1)

                        Text(activeSourceLabel)
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.65))
                            .lineLimit(1)
                    }

                    Spacer()

                    if streams.count > 1 {
                        Button {
                            showSourcePicker = true
                        } label: {
                            Image(systemName: "arrow.left.arrow.right")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(12)
                                .background(.black.opacity(0.65))
                                .clipShape(Circle())
                        }
                    }
                }
                .padding()

                Spacer()

                Button {
                    if mediaPlayer.isPlaying {
                        mediaPlayer.pause()
                        isPlaying = false
                    } else {
                        mediaPlayer.play()
                        isPlaying = true
                    }
                } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(18)
                        .background(.black.opacity(0.65))
                        .clipShape(Circle())
                }
                .padding(.bottom, 35)
            }
        }
        .confirmationDialog(
            "Available streams",
            isPresented: $showSourcePicker,
            titleVisibility: .visible
        ) {
            ForEach(streams) { stream in
                Button(
                    "\(stream.providerName): \(stream.streamName)"
                ) {
                    switchTo(stream)
                }
            }

            Button("Cancel", role: .cancel) {}
        }
        .preferredColorScheme(.dark)
        .onAppear {
            mediaPlayer.media = VLCMedia(url: activeURL)
            mediaPlayer.play()
            isPlaying = true
        }
        .onDisappear {
            mediaPlayer.stop()
            mediaPlayer.drawable = nil
        }
    }

    private func switchTo(_ stream: ElixorStreamCandidate) {
        guard stream.url != activeURL else {
            return
        }

        activeURL = stream.url
        activeSourceLabel = "\(stream.providerName) — \(stream.streamName)"

        mediaPlayer.stop()
        mediaPlayer.media = VLCMedia(url: stream.url)
        mediaPlayer.play()

        isPlaying = true
    }
}

private struct VLCVideoSurface: UIViewRepresentable {
    let player: VLCMediaPlayer

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .black
        player.drawable = view
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        player.drawable = uiView
    }
}
