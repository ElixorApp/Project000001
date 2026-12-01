
import SwiftUI
import AVKit

struct ElixorPlayerView: View {
    let player: AVPlayer
    let title: String

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .top) {
            Color.black
                .ignoresSafeArea()

            VideoPlayer(player: player)
                .ignoresSafeArea()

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
            player.play()
        }
        .onDisappear {
            player.pause()
        }
    }
}
