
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
    @State private var triedURLs = Set<String>()
    @State private var startupTask: Task<Void, Never>?
    @State private var isCheckingSource = true
    @State private var playbackMessage: String?

    @State private var currentTime: Double = 0
    @State private var duration: Double = 0
    @State private var isSeeking = false

    private let startupTimeout: UInt64 = 8_000_000_000
    private let minimumPlaybackTime = 3_000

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
        _triedURLs = State(initialValue: [url.absoluteString])
    }

    var body: some View {
        ZStack {
            Color.black
                .ignoresSafeArea()

            VLCVideoSurface(player: mediaPlayer)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                // MARK: Top Bar

                HStack(spacing: 14) {
                    Button {
                        startupTask?.cancel()
                        mediaPlayer.pause()
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 19, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 42, height: 42)
                            .background(.black.opacity(0.55))
                            .clipShape(Circle())
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(title)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)

                        Text(activeSourceLabel)
                            .font(.system(size: 11))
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
                                .frame(width: 42, height: 42)
                                .background(.black.opacity(0.55))
                                .clipShape(Circle())
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)

                Spacer()

                // MARK: Center Playback Controls

                if isCheckingSource {
                    VStack(spacing: 12) {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(1.3)

                        Text(playbackMessage ?? "Connecting to stream...")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white)
                    }
                    .padding(22)
                    .background(.black.opacity(0.7))
                    .clipShape(RoundedRectangle(cornerRadius: 16))

                } else if let playbackMessage {
                    VStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 28))
                            .foregroundStyle(.white)

                        Text(playbackMessage)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)

                        if streams.count > 1 {
                            Button("Choose another source") {
                                showSourcePicker = true
                            }
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 11)
                            .background(.white)
                            .clipShape(Capsule())
                        }
                    }
                    .padding(22)
                    .background(.black.opacity(0.75))
                    .clipShape(RoundedRectangle(cornerRadius: 16))

                } else {
                    HStack(spacing: 48) {
                        Button {
                            skip(by: -10)
                        } label: {
                            VStack(spacing: 5) {
                                Image(systemName: "gobackward.10")
                                    .font(.system(size: 34))

                                Text("10 sec")
                                    .font(.system(size: 10, weight: .medium))
                            }
                            .foregroundStyle(.white)
                        }

                        Button {
                            togglePlayback()
                        } label: {
                            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 30, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 76, height: 76)
                                .background(.white.opacity(0.2))
                                .clipShape(Circle())
                        }

                        Button {
                            skip(by: 10)
                        } label: {
                            VStack(spacing: 5) {
                                Image(systemName: "goforward.10")
                                    .font(.system(size: 34))

                                Text("10 sec")
                                    .font(.system(size: 10, weight: .medium))
                            }
                            .foregroundStyle(.white)
                        }
                    }
                }

                Spacer()

                // MARK: Timeline

                if !isCheckingSource && playbackMessage == nil {
                    VStack(spacing: 8) {
                        Slider(
                            value: $currentTime,
                            in: 0...max(duration, 1),
                            onEditingChanged: { editing in
                                isSeeking = editing

                                if !editing {
                                    seek(to: currentTime)
                                }
                            }
                        )
                        .tint(.white)

                        HStack {
                            Text(formatTime(currentTime))

                            Spacer()

                            Text("-\(formatTime(max(duration - currentTime, 0)))")

                            Text(formatTime(duration))
                                .foregroundStyle(.white.opacity(0.65))
                        }
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 22)
                    .padding(.bottom, 22)
                }
            }
            .background {
                VStack {
                    LinearGradient(
                        colors: [.black.opacity(0.75), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 150)

                    Spacer()

                    LinearGradient(
                        colors: [.clear, .black.opacity(0.8)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 150)
                }
                .ignoresSafeArea()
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
            startPlayback(url, label: activeSourceLabel)
        }
        .task {
            await monitorPlayback()
        }
        .onDisappear {
            startupTask?.cancel()
            mediaPlayer.stop()
            mediaPlayer.drawable = nil
        }
    }

    // MARK: - Playback Monitoring

    @MainActor
    private func monitorPlayback() async {
        while !Task.isCancelled {
            if !isSeeking {
                currentTime = Double(mediaPlayer.time.intValue) / 1000

                let mediaLength = mediaPlayer.media?.length.intValue ?? 0
                if mediaLength > 0 {
                    duration = Double(mediaLength) / 1000
                }
            }

            try? await Task.sleep(nanoseconds: 500_000_000)
        }
    }

    // MARK: - Playback Controls

    private func togglePlayback() {
        if mediaPlayer.isPlaying {
            mediaPlayer.pause()
            isPlaying = false
        } else {
            mediaPlayer.play()
            isPlaying = true
        }
    }

    private func skip(by seconds: Double) {
        guard duration > 0 else {
            return
        }

        seek(to: currentTime + seconds)
    }

    private func seek(to seconds: Double) {
        guard duration > 0 else {
            return
        }

        let target = min(max(seconds, 0), duration)
        mediaPlayer.position = Float(target / duration)
        currentTime = target
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite else {
            return "0:00"
        }

        let total = max(Int(seconds), 0)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let remainingSeconds = total % 60

        if hours > 0 {
            return String(
                format: "%d:%02d:%02d",
                hours,
                minutes,
                remainingSeconds
            )
        }

        return String(
            format: "%d:%02d",
            minutes,
            remainingSeconds
        )
    }

    // MARK: - Start Playback

    private func startPlayback(_ newURL: URL, label: String) {
        startupTask?.cancel()

        activeURL = newURL
        activeSourceLabel = label
        isCheckingSource = true
        playbackMessage = nil
        isPlaying = true
        currentTime = 0
        duration = 0

        mediaPlayer.stop()
        mediaPlayer.media = VLCMedia(url: newURL)
        mediaPlayer.play()

        print("ELIXOR PLAYER: Starting source: \(label)")

        startupTask = Task { @MainActor in
            do {
                try await Task.sleep(
                    nanoseconds: startupTimeout
                )
            } catch {
                return
            }

            guard !Task.isCancelled,
                  activeURL == newURL else {
                return
            }

            let playbackTime = mediaPlayer.time.intValue
            let hasVideo = mediaPlayer.hasVideoOut

            print(
                "ELIXOR PLAYER: Startup check — video: \(hasVideo), time: \(playbackTime)ms"
            )

            if hasVideo && playbackTime >= minimumPlaybackTime {
                print("ELIXOR PLAYER: Playback confirmed")
                isCheckingSource = false
                playbackMessage = nil
                startupTask = nil
                return
            }

            print(
                "ELIXOR PLAYER: Source failed startup validation. Trying next source."
            )

            tryNextSource(after: newURL)
        }
    }

    // MARK: - Automatic Fallback

    private func tryNextSource(after failedURL: URL) {
        guard activeURL == failedURL else {
            return
        }

        let nextStream = streams.first {
            !triedURLs.contains($0.url.absoluteString)
        }

        guard let nextStream else {
            print("ELIXOR PLAYER: No untried sources remain")

            isCheckingSource = false
            playbackMessage = "This source didn't start. No other available sources could be started."

            mediaPlayer.stop()
            startupTask = nil
            return
        }

        triedURLs.insert(nextStream.url.absoluteString)

        print(
            "ELIXOR PLAYER: Automatically trying \(nextStream.providerName): \(nextStream.streamName)"
        )

        startPlayback(
            nextStream.url,
            label: "\(nextStream.providerName) — \(nextStream.streamName)"
        )
    }

    // MARK: - Manual Source Switching

    private func switchTo(_ stream: ElixorStreamCandidate) {
        guard stream.url != activeURL else {
            return
        }

        triedURLs.insert(stream.url.absoluteString)

        startPlayback(
            stream.url,
            label: "\(stream.providerName) — \(stream.streamName)"
        )
    }
}

// MARK: - VLC Video Surface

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
