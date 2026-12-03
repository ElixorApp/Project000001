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
    @State private var showVLCFallback = false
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
        }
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
        .confirmationDialog("Subtitles", isPresented: $showSubtitles, titleVisibility: .visible) {
            Button("Off") {
                controller.selectSubtitle(nil)
                revealControls()
            }
            ForEach(subtitleTracks) { track in
                Button("\(track.name)\(track.selected ? " ✓" : "")") {
                    controller.selectSubtitle(track.id)
                    revealControls()
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $showVLCFallback) {
            VLCFallbackPlayerView(url: activeURL, title: title, streams: $streams)
        }
        .preferredColorScheme(.dark)
        .onAppear { revealControls() }
        .onDisappear {
            hideControlsTask?.cancel()
            controller.stop()
        }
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
                    Button("Try VLC fallback") {
                        controller.togglePause()
                        showVLCFallback = true
                    }
                    .buttonStyle(.borderedProminent)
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
                    option("captions.bubble", "Subtitles", "\(subtitleTracks.count) tracks") {
                        showSubtitles = true
                    }
                    Spacer(minLength: 2)
                    option("play.rectangle", "VLC fallback", "Backup") {
                        controller.togglePause()
                        showVLCFallback = true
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
                  !showSources, !showAudio, !showSubtitles, !showVLCFallback else { return }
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


import SwiftUI
import UIKit
import AVFoundation
import VLCKit

private struct VLCTrackOption: Identifiable {
    let id: Int
    let track: VLCMediaPlayer.Track
    let name: String
    let detail: String
    let isSelected: Bool
}

private struct VLCFallbackPlayerView: View {
    let url: URL
    let title: String

    @Binding var streams: [ElixorStreamCandidate]

    @Environment(\.dismiss) private var dismiss

    @State private var mediaPlayer = VLCMediaPlayer()
    @State private var isPlaying = true

    @State private var showSourcePicker = false
    @State private var showAudioPicker = false
    @State private var showSubtitlePicker = false
    @State private var showMPVAudioTest = false
    @State private var showMPVVideoTest = false

    @State private var activeURL: URL
    @State private var activeSourceLabel: String

    @State private var triedURLs = Set<String>()
    @State private var startupTask: Task<Void, Never>?

    @State private var isCheckingSource = true
    @State private var playbackMessage: String?

    @State private var currentTime: Double = 0
    @State private var duration: Double = 0
    @State private var isSeeking = false

    @State private var controlsVisible = true
    @State private var hideControlsTask: Task<Void, Never>?

    @State private var audioTracks: [VLCTrackOption] = []
    @State private var subtitleTracks: [VLCTrackOption] = []

    private let startupTimeout: UInt64 = 8_000_000_000
    private let minimumPlaybackTime = 3_000
    private let controlsHideDelay: UInt64 = 3_000_000_000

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

    // MARK: - Main View

    var body: some View {
        ZStack {
            Color.black
                .ignoresSafeArea()

            VLCVideoSurface(player: mediaPlayer)
                .ignoresSafeArea()

            Color.clear
                .contentShape(Rectangle())
                .ignoresSafeArea()
                .onTapGesture {
                    revealControls()
                }

            playerOverlay
        }
        .confirmationDialog(
            "Available Sources",
            isPresented: $showSourcePicker,
            titleVisibility: .visible
        ) {
            sourceMenu
        }
        .confirmationDialog(
            "Audio Tracks",
            isPresented: $showAudioPicker,
            titleVisibility: .visible
        ) {
            audioMenu
        }
        .confirmationDialog(
            "Subtitles",
            isPresented: $showSubtitlePicker,
            titleVisibility: .visible
        ) {
            subtitleMenu
        }
        .sheet(
            isPresented: $showMPVAudioTest,
            onDismiss: {
                mediaPlayer.play()
                isPlaying = true
                revealControls()
            }
        ) {
            MPVAudioTestView(
                url: activeURL,
                title: title
            )
        }
        .sheet(
            isPresented: $showMPVVideoTest,
            onDismiss: {
                mediaPlayer.play()
                isPlaying = true
                revealControls()
            }
        ) {
            MPVVideoTestView(
                url: activeURL,
                title: title
            )
        }
        .preferredColorScheme(.dark)
        .onAppear {
            startPlayback(url, label: activeSourceLabel)
            revealControls()
        }
        .task {
            await monitorPlayback()
        }
        .onDisappear {
            startupTask?.cancel()
            hideControlsTask?.cancel()
            mediaPlayer.stop()
            mediaPlayer.drawable = nil
        }
    }

    // MARK: - Player Overlay

    private var playerOverlay: some View {
        ZStack {
            playerGradients

            VStack(spacing: 0) {
                topBar

                Spacer()

                centerControls

                Spacer()

                if !isCheckingSource && playbackMessage == nil {
                    bottomControls
                }
            }
            .opacity(controlsVisible ? 1 : 0)
            .allowsHitTesting(controlsVisible)
            .animation(
                .easeInOut(duration: 0.25),
                value: controlsVisible
            )
        }
    }

    private var playerGradients: some View {
        VStack {
            LinearGradient(
                colors: [.black.opacity(0.75), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 150)

            Spacer()

            LinearGradient(
                colors: [.clear, .black.opacity(0.85)],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 210)
        }
        .ignoresSafeArea()
        .opacity(controlsVisible ? 1 : 0)
        .animation(
            .easeInOut(duration: 0.25),
            value: controlsVisible
        )
        .allowsHitTesting(false)
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 14) {
            Button {
                startupTask?.cancel()
                hideControlsTask?.cancel()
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
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
    }

    // MARK: - Center Controls

    @ViewBuilder
    private var centerControls: some View {
        if isCheckingSource {
            loadingIndicator
        } else if let playbackMessage {
            playbackError(playbackMessage)
        } else {
            playbackButtons
        }
    }

    private var loadingIndicator: some View {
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
    }

    private func playbackError(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 28))
                .foregroundStyle(.white)

            Text(message)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)

            if streams.count > 1 {
                Button("Choose another source") {
                    showSourcePicker = true
                    revealControls()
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
    }

    private var playbackButtons: some View {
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

    // MARK: - Bottom Controls

    private var bottomControls: some View {
        VStack(spacing: 12) {
            timelineSlider
            playbackTimeLabels
            bottomOptions
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 22)
    }

    private var timelineSlider: some View {
        Slider(
            value: $currentTime,
            in: 0...max(duration, 1),
            onEditingChanged: { editing in
                isSeeking = editing
                revealControls()

                if !editing {
                    seek(to: currentTime)
                }
            }
        )
        .tint(.white)
    }

    private var playbackTimeLabels: some View {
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

    private var bottomOptions: some View {
        HStack(spacing: 0) {
            bottomOption(
                icon: "arrow.left.arrow.right",
                title: "Sources",
                detail: "\(streams.count)"
            ) {
                showSourcePicker = true
            }

            Spacer(minLength: 4)

            bottomOption(
                icon: "waveform",
                title: "Audio",
                detail: audioTracks.count > 1
                    ? "\(audioTracks.count) tracks"
                    : "Track"
            ) {
                refreshTrackOptions()
                showAudioPicker = true
            }

            Spacer(minLength: 4)

            bottomOption(
                icon: "captions.bubble",
                title: "Subtitles",
                detail: subtitleTracks.isEmpty
                    ? "Options"
                    : "\(subtitleTracks.count) tracks"
            ) {
                refreshTrackOptions()
                showSubtitlePicker = true
            }

            Spacer(minLength: 4)

            bottomOption(
                icon: "waveform.badge.magnifyingglass",
                title: "MPV Audio",
                detail: "TrueHD"
            ) {
                mediaPlayer.pause()
                isPlaying = false
                showMPVAudioTest = true
            }

            Spacer(minLength: 4)

            bottomOption(
                icon: "play.rectangle",
                title: "MPV Video",
                detail: "New engine"
            ) {
                mediaPlayer.pause()
                isPlaying = false
                showMPVVideoTest = true
            }
        }
        .padding(.top, 4)
    }

    private func bottomOption(
        icon: String,
        title: String,
        detail: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            revealControls()
            action()
        } label: {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .semibold))

                Text(title)
                    .font(.system(size: 10, weight: .semibold))

                Text(detail)
                    .font(.system(size: 9))
                    .foregroundStyle(.white.opacity(0.65))
            }
            .foregroundStyle(.white)
            .frame(minWidth: 68)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Menus

    @ViewBuilder
    private var sourceMenu: some View {
        ForEach(streams) { stream in
            Button(
                "\(stream.providerName): \(stream.streamName)"
            ) {
                switchTo(stream)
            }
        }

        Button("Cancel", role: .cancel) {}
    }

    @ViewBuilder
    private var audioMenu: some View {
        if audioTracks.isEmpty {
            Button("No alternate audio tracks available") {}
        } else {
            ForEach(audioTracks) { option in
                Button {
                    selectAndVerifyAudioTrack(option)
                } label: {
                    if option.detail.isEmpty {
                        Text(
                            option.name + (option.isSelected ? " ✓" : "")
                        )
                    } else {
                        Text(
                            option.name
                            + " — "
                            + option.detail
                            + (option.isSelected ? " ✓" : "")
                        )
                    }
                }
            }
        }

        Button("Cancel", role: .cancel) {}
    }

    // MARK: - Audio Track Selection

    private func selectAndVerifyAudioTrack(_ option: VLCTrackOption) {
        let requestedTrackID = option.track.trackId

        ElixorDiagnostics.shared.log(
            "ELIXOR AUDIO: Requesting track \(option.id + 1): \(option.name) — \(option.detail) | VLC Track ID: \(requestedTrackID)"
        )

        // Keep the verified exclusive selection method.
        option.track.isSelectedExclusively = true

        revealControls()

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)

            let currentTracks = mediaPlayer.audioTracks

            let requestedTrack = currentTracks.first {
                $0.trackId == requestedTrackID
            }

            let selectedTracks = currentTracks.filter {
                $0.isSelected
            }

            let requestedIsSelected = requestedTrack?.isSelected ?? false

            if requestedIsSelected {
                ElixorDiagnostics.shared.log(
                    "ELIXOR AUDIO VERIFY: SUCCESS — Requested track \(option.id + 1) is selected. VLC Track ID: \(requestedTrackID)"
                )
            } else {
                ElixorDiagnostics.shared.log(
                    "ELIXOR AUDIO VERIFY: FAILURE — Requested track \(option.id + 1) was NOT selected. VLC Track ID: \(requestedTrackID)"
                )
            }

            if selectedTracks.isEmpty {
                ElixorDiagnostics.shared.log(
                    "ELIXOR AUDIO VERIFY: VLC reports ZERO selected audio tracks."
                )
            } else {
                for track in selectedTracks {
                    ElixorDiagnostics.shared.log(
                        "ELIXOR AUDIO VERIFY: Currently selected — \(track.trackName) | Codec: \(track.codecName()) | VLC Track ID: \(track.trackId)"
                    )
                }
            }

            refreshTrackOptions()

            logAudioPipelineSnapshot(
                reason: "One second after audio selection"
            )
        }
    }

    @ViewBuilder
    private var subtitleMenu: some View {
        Button("Off") {
            mediaPlayer.deselectAllTextTracks()
            refreshTrackOptions()
            revealControls()
        }

        if subtitleTracks.isEmpty {
            Button("No subtitle tracks available") {}
        } else {
            ForEach(subtitleTracks) { option in
                Button(
                    option.name + (option.isSelected ? " ✓" : "")
                ) {
                    option.track.isSelectedExclusively = true
                    refreshTrackOptions()
                    revealControls()
                }
            }
        }

        Button("Cancel", role: .cancel) {}
    }

    // MARK: - Auto-Hide Controls

    private func revealControls() {
        controlsVisible = true
        hideControlsTask?.cancel()

        guard isPlaying,
              !isCheckingSource,
              playbackMessage == nil else {
            return
        }

        hideControlsTask = Task { @MainActor in
            do {
                try await Task.sleep(
                    nanoseconds: controlsHideDelay
                )
            } catch {
                return
            }

            guard !Task.isCancelled,
                  isPlaying,
                  !showSourcePicker,
                  !showAudioPicker,
                  !showSubtitlePicker,
                  !showMPVAudioTest else {
                return
            }

            withAnimation(.easeInOut(duration: 0.25)) {
                controlsVisible = false
            }
        }
    }

    // MARK: - VLC Track Information

    private func refreshTrackOptions() {
        let availableAudioTracks = mediaPlayer.audioTracks

        audioTracks = availableAudioTracks.enumerated().map {
            index, track in

            let detail = audioTrackDetail(from: track)

            let option = VLCTrackOption(
                id: index,
                track: track,
                name: track.trackName,
                detail: detail,
                isSelected: track.isSelected
            )

            ElixorDiagnostics.shared.log(
                "ELIXOR AUDIO DIAGNOSTIC: Track \(index + 1) | \(option.name) | \(detail.isEmpty ? "Metadata unavailable" : detail) | Selected: \(option.isSelected)"
            )

            return option
        }

        let availableSubtitleTracks = mediaPlayer.textTracks

        subtitleTracks = availableSubtitleTracks.enumerated().map {
            index, track in

            VLCTrackOption(
                id: index,
                track: track,
                name: track.trackName,
                detail: "",
                isSelected: track.isSelected
            )
        }
    }

    private func audioTrackDetail(
        from track: VLCMediaPlayer.Track
    ) -> String {
        var details: [String] = []

        let codec = track.codecName()

        if !codec.isEmpty {
            details.append(codec)
        }

        if let audio = track.audio {
            let channels = audio.channelsNumber

            let channelDescription: String

            switch channels {
            case 1:
                channelDescription = "Mono"
            case 2:
                channelDescription = "Stereo"
            case 6:
                channelDescription = "5.1"
            case 8:
                channelDescription = "7.1"
            case 0:
                channelDescription = ""
            default:
                channelDescription = "\(channels) channels"
            }

            if !channelDescription.isEmpty {
                details.append(channelDescription)
            }

            let rate = audio.rate

            if rate > 0 {
                let sampleRate = Double(rate) / 1000.0

                details.append(
                    String(format: "%.1f kHz", sampleRate)
                )
            }
        }

        let bitrate = track.bitrate

        if bitrate > 0 {
            details.append("\(bitrate / 1000) kbps")
        }

        if let language = track.language,
           !language.isEmpty {
            details.append(language.uppercased())
        }

        return details.joined(separator: " • ")
    }

    // MARK: - Audio Diagnostics

    private func logAudioPipelineSnapshot(reason: String) {
        let session = AVAudioSession.sharedInstance()

        let route = session.currentRoute.outputs.map {
            "\($0.portName) [\($0.portType.rawValue)]"
        }.joined(separator: ", ")

        ElixorDiagnostics.shared.log(
            "ELIXOR AUDIO PIPELINE [\(reason)]"
        )

        ElixorDiagnostics.shared.log(
            "ELIXOR AUDIO OUTPUT: Route=\(route.isEmpty ? "No output route reported" : route) | SampleRate=\(session.sampleRate) Hz | OutputChannels=\(session.outputNumberOfChannels) | Category=\(session.category.rawValue) | Mode=\(session.mode.rawValue)"
        )

        ElixorDiagnostics.shared.log(
            "ELIXOR VLC STATE: Playing=\(mediaPlayer.isPlaying) | State=\(String(describing: mediaPlayer.state)) | Time=\(mediaPlayer.time.intValue)ms | HasVideoOutput=\(mediaPlayer.hasVideoOut)"
        )

        let tracks = mediaPlayer.audioTracks

        if tracks.isEmpty {
            ElixorDiagnostics.shared.log(
                "ELIXOR AUDIO TRACKS: VLC reports no audio tracks"
            )
            return
        }

        for (index, track) in tracks.enumerated() {
            let codec = track.codecName()
            let channels = track.audio?.channelsNumber ?? 0
            let sampleRate = track.audio?.rate ?? 0
            let bitrate = track.bitrate
            let language = track.language ?? "unknown"

            ElixorDiagnostics.shared.log(
                "ELIXOR AUDIO TRACK \(index + 1): Name=\(track.trackName) | Codec=\(codec) | Channels=\(channels) | SampleRate=\(sampleRate) Hz | Bitrate=\(bitrate) bps | Language=\(language) | Selected=\(track.isSelected)"
            )
        }
    }

    // MARK: - Playback Monitoring

    @MainActor
    private func monitorPlayback() async {
        var diagnosticTicks = 0

        while !Task.isCancelled {
            diagnosticTicks += 1

            if diagnosticTicks % 5 == 0,
               !isCheckingSource,
               playbackMessage == nil {
                logAudioPipelineSnapshot(
                    reason: "Playback monitor"
                )
            }

            if !isSeeking {
                currentTime = Double(mediaPlayer.time.intValue) / 1000

                let mediaLength = mediaPlayer.media?.length.intValue ?? 0

                if mediaLength > 0 {
                    duration = Double(mediaLength) / 1000
                }
            }

            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }

    // MARK: - Playback Controls

    private func togglePlayback() {
        if mediaPlayer.isPlaying {
            mediaPlayer.pause()
            isPlaying = false
            hideControlsTask?.cancel()
            controlsVisible = true
        } else {
            mediaPlayer.play()
            isPlaying = true
            revealControls()
        }
    }

    private func skip(by seconds: Double) {
        revealControls()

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

        mediaPlayer.position = target / duration
        currentTime = target

        revealControls()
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
        hideControlsTask?.cancel()

        activeURL = newURL
        activeSourceLabel = label

        isCheckingSource = true
        playbackMessage = nil
        isPlaying = true

        currentTime = 0
        duration = 0

        audioTracks = []
        subtitleTracks = []

        controlsVisible = true

        mediaPlayer.stop()
        mediaPlayer.media = VLCMedia(url: newURL)
        mediaPlayer.play()

        ElixorDiagnostics.shared.log(
            "ELIXOR PLAYER: Starting source: \(label)"
        )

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

            ElixorDiagnostics.shared.log(
                "ELIXOR PLAYER: Startup check — video: \(hasVideo), time: \(playbackTime)ms"
            )

            if hasVideo && playbackTime >= minimumPlaybackTime {
                ElixorDiagnostics.shared.log(
                    "ELIXOR PLAYER: Playback confirmed"
                )

                isCheckingSource = false
                playbackMessage = nil
                startupTask = nil

                refreshTrackOptions()
                logAudioPipelineSnapshot(
                    reason: "Startup confirmed"
                )
                revealControls()
                return
            }

            ElixorDiagnostics.shared.log(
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
            ElixorDiagnostics.shared.log(
                "ELIXOR PLAYER: No untried sources remain"
            )

            isCheckingSource = false
            playbackMessage = "This source didn't start. No other available sources could be started."

            mediaPlayer.stop()
            startupTask = nil
            return
        }

        triedURLs.insert(nextStream.url.absoluteString)

        ElixorDiagnostics.shared.log(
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
