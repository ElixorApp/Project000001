import SwiftUI
import AVFoundation
import UIKit

struct ElixorPlayerView: View {
    let url: URL
    let title: String
    @Binding var streams: [ElixorStreamCandidate]

    @Environment(\.dismiss) private var dismiss
    @StateObject private var controller = MPVVideoController()
    @State private var activeURL: URL
    @State private var activeSourceLabel: String
    @State private var showSources = false
    @State private var showAudio = false
    @State private var showSubtitles = false
    @State private var subtitleStyle = SubtitlePreferences.shared.style
    @State private var isScrubbing = false
    @State private var scrubValue: Double = 0
    @State private var controlsVisible = true
    @State private var hideControlsTask: Task<Void, Never>?

    init(url: URL, title: String, streams: Binding<[ElixorStreamCandidate]>) {
        self.url = url
        self.title = title
        self._streams = streams
        let initial = streams.wrappedValue.first { $0.url == url }
        _activeURL = State(initialValue: url)
        _activeSourceLabel = State(initialValue: initial.map {
            "\($0.providerName) — \($0.streamName)"
        } ?? "Current stream")
    }

    private var audioTracks: [MPVVideoTrack] {
        controller.tracks.filter { $0.type == "audio" }
    }

    private var subtitleTracks: [MPVVideoTrack] {
        controller.tracks.filter { $0.type == "sub" }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            MPVMetalSurface(url: url, controller: controller)
                .ignoresSafeArea()

            Color.clear
                .contentShape(Rectangle())
                .ignoresSafeArea()
                .onTapGesture { revealControls() }

            overlay
            if showSubtitles {
                subtitlePanel
                    .zIndex(20)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.88), value: showSubtitles)
        .confirmationDialog("Available Sources", isPresented: $showSources, titleVisibility: .visible) {
            ForEach(streams) { stream in
                Button("\(stream.providerName): \(stream.streamName)") {
                    guard stream.url != activeURL else { return }
                    activeURL = stream.url
                    activeSourceLabel = "\(stream.providerName) — \(stream.streamName)"
                    controller.load(url: stream.url)
                    revealControls()
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Audio Tracks", isPresented: $showAudio, titleVisibility: .visible) {
            ForEach(audioTracks) { track in
                Button("\(track.name)\(track.detail.isEmpty ? "" : " — " + track.detail)\(track.selected ? " ✓" : "")") {
                    controller.selectAudio(track.id)
                    revealControls()
                }
            }
            if audioTracks.isEmpty { Button("No audio tracks reported") {} }
            Button("Cancel", role: .cancel) {}
        }
        .preferredColorScheme(.dark)
        }
        .preferredColorScheme(.dark)
        .onAppear { revealControls() }
        .onDisappear {
            hideControlsTask?.cancel()
            controller.stop()
        }
    }

    private var subtitlePanel: some View {
        ZStack {
            Color.black.opacity(0.62)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { showSubtitles = false }

            VStack(spacing: 0) {
                Capsule()
                    .fill(Color.white.opacity(0.28))
                    .frame(width: 38, height: 5)
                    .padding(.top, 12)
                    .padding(.bottom, 15)

                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Subtitles")
                            .font(.system(size: 22, weight: .bold))
                        Text("Choose a track and customize how it looks")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.58))
                    }
                    Spacer()
                    Button { showSubtitles = false } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white.opacity(0.85))
                            .frame(width: 32, height: 32)
                            .background(.white.opacity(0.1), in: Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 16)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        VStack(alignment: .leading, spacing: 9) {
                            Text("SUBTITLE TRACK")
                                .font(.system(size: 10, weight: .bold))
                                .tracking(1.2)
                                .foregroundStyle(.white.opacity(0.5))

                            VStack(spacing: 0) {
                                subtitleTrackRow(title: "Off", detail: "Disable subtitles", selected: !subtitleTracks.contains(where: { $0.selected })) {
                                    controller.selectSubtitle(nil)
                                }
                                ForEach(subtitleTracks) { track in
                                    Divider().overlay(.white.opacity(0.08))
                                    subtitleTrackRow(title: track.name, detail: track.detail, selected: track.selected) {
                                        controller.selectSubtitle(track.id)
                                    }
                                }
                                if subtitleTracks.isEmpty {
                                    Text("No subtitle tracks were found in this video.")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.white.opacity(0.55))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(14)
                                }
                            }
                            .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 14))
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            Text("SUBTITLE OPTIONS")
                                .font(.system(size: 10, weight: .bold))
                                .tracking(1.2)
                                .foregroundStyle(.white.opacity(0.5))
                            SubtitleSettingsPanel(
                                style: $subtitleStyle,
                                onChange: { controller.applySubtitleSettings($0) }
                            )
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 20)
                }
            }
            .frame(maxWidth: 520)
            .frame(maxHeight: min(UIScreen.main.bounds.height * 0.78, 720))
            .background {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(Color(red: 0.055, green: 0.065, blue: 0.085).opacity(0.98))
                    .overlay {
                        RoundedRectangle(cornerRadius: 26, style: .continuous)
                            .stroke(.white.opacity(0.12), lineWidth: 1)
                    }
                    .shadow(color: .black.opacity(0.5), radius: 32, y: 16)
            }
            .padding(.horizontal, 18)
            .onTapGesture {}
        }
        .preferredColorScheme(.dark)
    }

    private var overlay: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button {
                    hideControlsTask?.cancel()
                    dismiss()
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 42, height: 42)
                        .background(.black.opacity(0.55), in: Circle())
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 16, weight: .bold)).lineLimit(1)
                    Text(activeSourceLabel).font(.system(size: 11)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                    Text(controller.status).font(.system(size: 9)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                }
                Spacer()
                Text("MPV").font(.system(size: 10, weight: .bold))
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(.white.opacity(0.16), in: Capsule())
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)

            Spacer()

            if let error = controller.error {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle").font(.title2)
                    Text("MPV couldn't play this source").font(.headline)
                    Text(error).font(.caption).multilineTextAlignment(.center)
                }
                .padding(20)
                .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 16))
                .padding(.horizontal, 28)
            } else {
                HStack(spacing: 48) {
                    Button { controller.seek(to: max(0, controller.position - 10)); revealControls() } label: {
                        VStack(spacing: 5) {
                            Image(systemName: "gobackward.10").font(.system(size: 32))
                            Text("10 sec").font(.system(size: 10))
                        }
                    }
                    Button {
                        controller.togglePause()
                        revealControls()
                    } label: {
                        Image(systemName: controller.paused ? "play.fill" : "pause.fill")
                            .font(.system(size: 29, weight: .bold))
                            .frame(width: 74, height: 74)
                            .background(.white.opacity(0.2), in: Circle())
                    }
                    Button { controller.seek(to: controller.position + 10); revealControls() } label: {
                        VStack(spacing: 5) {
                            Image(systemName: "goforward.10").font(.system(size: 32))
                            Text("10 sec").font(.system(size: 10))
                        }
                    }
                }
                .foregroundStyle(.white)
            }

            Spacer()

            VStack(spacing: 10) {
                Slider(
                    value: Binding(
                        get: { isScrubbing ? scrubValue : controller.position },
                        set: { scrubValue = $0 }
                    ),
                    in: 0...max(controller.duration, 1),
                    onEditingChanged: { editing in
                        isScrubbing = editing
                        if !editing {
                            controller.seek(to: scrubValue)
                            revealControls()
                        }
                    }
                )
                .tint(.white)

                HStack {
                    Text(time(controller.position))
                    Spacer()
                    Text(time(controller.duration))
                }
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(.white)

                HStack(spacing: 0) {
                    option("arrow.left.arrow.right", "Sources", "\(streams.count)") {
                        showSources = true
                    }
                    Spacer(minLength: 2)
                    option("waveform", "Audio", "\(audioTracks.count) tracks") {
                        showAudio = true
                    }
                    Spacer(minLength: 2)
                    option("captions.bubble", "Subtitles", subtitleTracks.first(where: { $0.selected })?.name ?? "Off") {
                        showSubtitles = true
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 22)
        }
        .foregroundStyle(.white)
        .opacity(controlsVisible ? 1 : 0)
        .allowsHitTesting(controlsVisible)
        .background {
            VStack {
                LinearGradient(colors: [.black.opacity(0.72), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 145)
                Spacer()
                LinearGradient(colors: [.clear, .black.opacity(0.82)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 210)
            }
            .ignoresSafeArea()
            .opacity(controlsVisible ? 1 : 0)
        }
        .animation(.easeInOut(duration: 0.22), value: controlsVisible)
    }

    private func subtitleTrackRow(title: String, detail: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            action()
            revealControls()
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                    if !detail.isEmpty {
                        Text(detail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                    }
                }
                Spacer()
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(.blue)
                }
            }
            .padding(14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func option(_ icon: String, _ label: String, _ detail: String, action: @escaping () -> Void) -> some View {
        Button {
            revealControls()
            action()
        } label: {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 18, weight: .semibold))
                Text(label).font(.system(size: 9, weight: .semibold))
                Text(detail).font(.system(size: 8)).foregroundStyle(.white.opacity(0.65))
            }
            .foregroundStyle(.white)
            .frame(minWidth: 66)
            .padding(.vertical, 7)
        }
        .buttonStyle(.plain)
    }

    private func revealControls() {
        controlsVisible = true
        hideControlsTask?.cancel()
        guard !controller.paused, controller.error == nil else { return }
        hideControlsTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard !Task.isCancelled, !controller.paused,
                  !showSources, !showAudio, !showSubtitles else { return }
            withAnimation(.easeInOut(duration: 0.22)) { controlsVisible = false }
        }
    }

    private func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
