
import SwiftUI
import UIKit
import VLCKit

struct ElixorPlayerView: View {
    let url: URL
    let title: String

    @Environment(\.dismiss) private var dismiss
    @State private var mediaPlayer = VLCMediaPlayer()
    @State private var isPlaying = true

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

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

                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    Spacer()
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
        .preferredColorScheme(.dark)
        .onAppear {
            mediaPlayer.media = VLCMedia(url: url)
            mediaPlayer.play()
            isPlaying = true
        }
        .onDisappear {
            mediaPlayer.stop()
            mediaPlayer.drawable = nil
        }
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
        if player.drawable !== uiView {
            player.drawable = uiView
        }
    }
}
