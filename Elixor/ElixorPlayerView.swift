import SwiftUI
import AVFoundation
import UIKit
import MediaPlayer

private struct ElixorLanguageOption: Identifiable {
    let name: String
    let code: String
    var id: String { code }
}

struct ElixorPlayerView: View {
    let url: URL
    let title: String
    let historyTitle: TMDBTitle?
    let resumePosition: Double
    let historySeasonNumber: Int?
    let historyEpisodeNumber: Int?
    let historyEpisodeName: String?
    let startupStartedAt: Date?
    let onPlaybackStarted: (() -> Void)?
    @Binding var streams: [ElixorStreamCandidate]

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var watchHistory = WatchHistoryStore.shared
    @State private var didApplyResumePosition = false
    @State private var didLogStartupCompletion = false
    @State private var didSignalPlaybackStarted = false
    @State private var didRecordPlaybackActivity = false
    @State private var handoffLoadedFileCountBaseline = 0
    @StateObject private var controller = MPVVideoController()
    @State private var activeURL: URL
    @State private var activeSourceLabel: String
    @State private var attemptedSourceURLs: Set<String>
    @State private var waitingForAutomaticFallback = false
    @State private var automaticFallbackPendingLoad = false
    @State private var fallbackNotice: String?
    @State private var fallbackNoticeTask: Task<Void, Never>?
    @State private var showSources = false
    @State private var showAudioPanel = false
    @State private var showSubtitles = false
    @State private var showSubtitleSettings = false
    @State private var showSubtitleTracks = false
    @State private var showPlayerSettings = false
    @State private var subtitleStyle = SubtitlePreferences.shared.style
    @StateObject private var subtitlePreferences = SubtitlePreferences.shared
    @AppStorage("com.elixor.player.showTimeRemaining") private var showTimeRemaining = false
    @AppStorage("com.elixor.player.hideProviderName") private var hideProviderName = false
    @AppStorage("com.elixor.player.rewindAfterPause") private var rewindAfterPause = false
    @StateObject private var audioPreferences = AudioPreferences.shared
    @State private var isScrubbing = false
    @State private var scrubValue: Double = 0
    @State private var controlsVisible = false
    @State private var systemVolume = AVAudioSession.sharedInstance().outputVolume
    @State private var hideControlsTask: Task<Void, Never>?
    @State private var nextEpisodeCountdown = 60
    @State private var nextEpisodeTask: Task<Void, Never>?
    @State private var shouldShowNextEpisodeCard = false
    @State private var nextEpisodeWasCancelled = false
    @State private var didRequestNextEpisode = false
    @State private var isEpisodeHandoffLoading = false
    @State private var introSegment: IntroDBTimeSegment?
    @State private var creditsSegment: IntroDBTimeSegment?
    @State private var isIntroSkipVisible = false
    @State private var isCreditsSkipVisible = false
    @State private var didSkipCredits = false
    @State private var introLookupStarted = false
    @State private var introLookupTask: Task<Void, Never>?
    let nextEpisode: TMDBEpisode?
    let onPlayNextEpisode: ((TMDBEpisode) -> Void)?
    private let accent = Color(red: 0.84, green: 0.70, blue: 0.43)

    init(
        url: URL,
        title: String,
        streams: Binding<[ElixorStreamCandidate]>,
        historyTitle: TMDBTitle? = nil,
        resumePosition: Double = 0,
        historySeasonNumber: Int? = nil,
        historyEpisodeNumber: Int? = nil,
        historyEpisodeName: String? = nil,
        startupStartedAt: Date? = nil,
        onPlaybackStarted: (() -> Void)? = nil,
        nextEpisode: TMDBEpisode? = nil,
        onPlayNextEpisode: ((TMDBEpisode) -> Void)? = nil
    ) {
        self.url = url
        self.title = title
        self.historyTitle = historyTitle
        self.resumePosition = resumePosition
        self.historySeasonNumber = historySeasonNumber
        self.historyEpisodeNumber = historyEpisodeNumber
        self.historyEpisodeName = historyEpisodeName
        self.startupStartedAt = startupStartedAt
        self.onPlaybackStarted = onPlaybackStarted
        self.nextEpisode = nextEpisode
        self.onPlayNextEpisode = onPlayNextEpisode
        self._streams = streams
        let initial = streams.wrappedValue.first { $0.url == url }
        _activeURL = State(initialValue: url)
        _activeSourceLabel = State(initialValue: initial.map {
            "\($0.providerName) — \($0.streamName)"
        } ?? "Current stream")
        _attemptedSourceURLs = State(initialValue: [url.absoluteString])
    }

    private var playbackIdentity: String {
        "\(historyTitle?.id ?? 0):\(historySeasonNumber ?? 0):\(historyEpisodeNumber ?? 0):\(title)"
    }

    private var audioTracks: [MPVVideoTrack] {
        controller.tracks.filter { $0.type == "audio" }
    }

    /// Tracks exposed to the viewer for manual selection. Forced tracks remain
    /// available to MPV internally, but are hidden from both subtitle pickers
    /// while forced-track playback is under investigation.
    private var subtitleTracks: [MPVVideoTrack] {
        controller.tracks.filter { track in
            guard track.type == "sub" else { return false }
            let title = track.title.lowercased()
            return !track.forced && !title.contains("forced")
        }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            MPVMetalSurface(url: url, controller: controller)
                .ignoresSafeArea()

            Color.clear
                .contentShape(Rectangle())
                .ignoresSafeArea()
                .onTapGesture { toggleControls() }

            overlay

            if isIntroSkipVisible || isCreditsSkipVisible {
                Button {
                    if isCreditsSkipVisible {
                        didSkipCredits = true
                        ElixorDiagnostics.shared.log("CREDITS_SKIP_TAP current=\(String(format: "%.1f", controller.position)) duration=\(String(format: "%.1f", controller.duration)) next=\(nextEpisode?.displayCode ?? "none") requested=\(didRequestNextEpisode)")
                        if nextEpisode != nil {
                            // Credits skip is an explicit handoff, not a seek to the
                            // outro marker followed by a second end-of-file event.
                            requestNextEpisode()
                        } else {
                            // Always move to the end, even if the viewer has already
                            // scrubbed past IntroDB's outro marker. A target behind the
                            // playhead made the old button appear to do absolutely nothing.
                            let current = controller.position
                            let duration = controller.duration
                            let destination = duration > 1 ? max(0, duration - 0.5) : current
                            if duration > 1 && destination > current + 0.25 {
                                controller.seek(to: destination)
                                ElixorDiagnostics.shared.log("CREDITS_SKIP_SEEK target=\(String(format: "%.1f", destination)) current=\(String(format: "%.1f", current))")
                            } else {
                                ElixorDiagnostics.shared.log("CREDITS_SKIP_ALREADY_AT_END current=\(String(format: "%.1f", current)) duration=\(String(format: "%.1f", duration))")
                            }
                            withAnimation(.easeInOut(duration: 0.18)) {
                                isCreditsSkipVisible = false
                            }
                            revealControls()
                        }
                    } else {
                        if let target = introSegment?.endSeconds {
                            controller.seek(to: target + 0.25)
                        }
                        withAnimation(.easeInOut(duration: 0.18)) {
                            isIntroSkipVisible = false
                        }
                        revealControls()
                    }
                } label: {
                    Label(
                        isIntroSkipVisible ? "Skip Intro" : (nextEpisode == nil ? "Skip Credits" : "Skip Credits · Play Next"),
                        systemImage: "forward.end.fill"
                    )
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 17)
                        .padding(.vertical, 11)
                        .background(.black.opacity(0.82), in: Capsule())
                        .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 1))
                }
                .accessibilityLabel(isIntroSkipVisible ? "Skip intro" : (nextEpisode == nil ? "Skip credits" : "Skip credits and play next episode"))
                .padding(.trailing, 22)
                .padding(.bottom, 112)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .transition(.move(edge: .trailing).combined(with: .opacity))
                .zIndex(15)
            }

            GeometryReader { geometry in
                if showSources {
                    sourcePanel(in: geometry.size)
                        .zIndex(20)
                        .transition(.opacity.combined(with: .move(edge: .trailing)))
                } else if showSubtitles {
                    subtitlePanel(in: geometry.size)
                        .zIndex(20)
                        .transition(.opacity.combined(with: .move(edge: .trailing)))
                } else if showSubtitleSettings {
                    subtitleSettingsPanel(in: geometry.size)
                        .zIndex(20)
                        .transition(.opacity.combined(with: .move(edge: .trailing)))
                } else if showSubtitleTracks {
                    subtitleTracksPanel(in: geometry.size)
                        .zIndex(20)
                        .transition(.opacity.combined(with: .move(edge: .trailing)))
                } else if showPlayerSettings {
                    playerSettingsPanel(in: geometry.size)
                        .zIndex(20)
                        .transition(.opacity.combined(with: .move(edge: .trailing)))
                } else if showAudioPanel {
                    audioPanel(in: geometry.size)
                        .zIndex(20)
                        .transition(.opacity.combined(with: .move(edge: .trailing)))
                }
            }
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.88), value: showSources)
        .animation(.spring(response: 0.34, dampingFraction: 0.88), value: showSubtitles)
        .animation(.spring(response: 0.34, dampingFraction: 0.88), value: showSubtitleSettings)
        .animation(.spring(response: 0.34, dampingFraction: 0.88), value: showAudioPanel)
        .animation(.spring(response: 0.34, dampingFraction: 0.88), value: showSubtitleTracks)
        .animation(.spring(response: 0.34, dampingFraction: 0.88), value: showPlayerSettings)
        .preferredColorScheme(.dark)
        .onAppear {
            controlsVisible = false
            signalPlaybackStartedIfNeeded(position: controller.position)
            if controller.loadedFileCount > 0 {
                recordPlaybackActivityIfNeeded()
                startIntroLookupIfNeeded()
            }
        }
        .onChange(of: controller.didReachEnd) { reachedEnd in
            if reachedEnd && !nextEpisodeWasCancelled && !didRequestNextEpisode { beginNextEpisodeCountdownIfReady() }
        }
        .onChange(of: controller.error) { error in
            guard error != nil else { return }
            waitingForAutomaticFallback = true
            attemptAutomaticFallback()
        }
        .onChange(of: streams.map(\.id)) { _ in
            if waitingForAutomaticFallback {
                attemptAutomaticFallback()
            }
        }
        .onChange(of: controller.loadedFileCount) { count in
            if count > 0 {
                if let startupStartedAt {
                    ElixorDiagnostics.shared.log("PLAYBACK_STARTUP_FILE_LOADED elapsed=\(String(format: "%.1f", Date().timeIntervalSince(startupStartedAt)))s")
                }

                // A new file-loaded event after an episode identity change confirms
                // MPV has accepted the replacement media. Unlock the new timeline
                // even when it resumes beyond five seconds.
                if isEpisodeHandoffLoading && count > handoffLoadedFileCountBaseline {
                    isEpisodeHandoffLoading = false
                    didRequestNextEpisode = false
                    nextEpisodeWasCancelled = false
                    shouldShowNextEpisodeCard = false
                    ElixorDiagnostics.shared.log("PLAYER_HANDOFF_READY fileLoadedCount=\(count)")
                }

                recordPlaybackActivityIfNeeded()
                startIntroLookupIfNeeded()
            }
            guard automaticFallbackPendingLoad else { return }
            automaticFallbackPendingLoad = false
            showFallbackNotice("Source switched automatically")
        }
        .onChange(of: controller.position) { position in
            // The handoff is unlocked by the replacement file-loaded event,
            // not by the old episode's position resetting to zero. That prevents
            // a stale tail/end-of-file callback from reopening the previous card.
            guard !isEpisodeHandoffLoading else { return }

            // Count every real playback start, even when the viewer watches briefly.
            signalPlaybackStartedIfNeeded(position: position)
            if position >= 0.25, !didLogStartupCompletion, let startupStartedAt {
                didLogStartupCompletion = true
                ElixorDiagnostics.shared.log("PLAYBACK_STARTUP_FIRST_PROGRESS elapsed=\(String(format: "%.1f", Date().timeIntervalSince(startupStartedAt)))s position=\(String(format: "%.2f", position))")
            }
            updateSkipSegmentVisibility(for: position)
            guard resumePosition <= 15 || didApplyResumePosition else { return }
            if let historyTitle {
                watchHistory.recordProgress(
                    for: historyTitle,
                    position: position,
                    duration: controller.duration,
                    seasonNumber: historySeasonNumber,
                    episodeNumber: historyEpisodeNumber,
                    episodeName: historyEpisodeName
                )
            }
            let remaining = max(0, controller.duration - position)
            if remaining <= 60 && !controller.didReachEnd && !didRequestNextEpisode {
                beginNextEpisodeCountdownIfReady()
            }
        }
        .onChange(of: controller.duration) { duration in
            guard duration > 0, !didApplyResumePosition, resumePosition > 15 else { return }
            didApplyResumePosition = true
            let target = min(resumePosition, max(0, duration - 5))
            if target > 10 {
                controller.seek(to: target)
            }
        }
        .onChange(of: url) { newURL in
            // Episode handoff: keep the player mounted and replace its media in place.
            ElixorDiagnostics.shared.log("PLAYER_MEDIA_HANDOFF urlChanged=true")
            activeURL = newURL
            attemptedSourceURLs = [newURL.absoluteString]
            waitingForAutomaticFallback = false
            automaticFallbackPendingLoad = false
            didApplyResumePosition = false
            introLookupStarted = false
            introSegment = nil
            creditsSegment = nil
            isIntroSkipVisible = false
            isCreditsSkipVisible = false
            didSkipCredits = false
            nextEpisodeTask?.cancel()
            nextEpisodeTask = nil
            shouldShowNextEpisodeCard = false
            nextEpisodeCountdown = 60
            nextEpisodeWasCancelled = false
            didRequestNextEpisode = false
            // Keep the previous episode's autoplay state locked until MPV confirms
            // that the replacement media has loaded. This prevents stale end-of-file
            // state from reopening the old Play Next card during the handoff.
            isEpisodeHandoffLoading = true
            handoffLoadedFileCountBaseline = controller.loadedFileCount
            controller.load(url: newURL)
            startIntroLookupIfNeeded()
        }
        .onChange(of: playbackIdentity) { _ in
            // Lock the previous timeline as soon as a new episode is selected.
            // The new URL arrives later, so waiting for onChange(url) can let the
            // previous episode's credits state trigger another Play Next card.
            isEpisodeHandoffLoading = true
            handoffLoadedFileCountBaseline = controller.loadedFileCount
            didSignalPlaybackStarted = false
            didRecordPlaybackActivity = false
            didLogStartupCompletion = false
            nextEpisodeTask?.cancel()
            nextEpisodeTask = nil
            shouldShowNextEpisodeCard = false
            nextEpisodeCountdown = 60
            nextEpisodeWasCancelled = false
            didRequestNextEpisode = false
            isIntroSkipVisible = false
            isCreditsSkipVisible = false
            didSkipCredits = false
            introLookupTask?.cancel()
            introLookupTask = nil
            introLookupStarted = false
            introSegment = nil
            creditsSegment = nil
            ElixorDiagnostics.shared.log("PLAYER_EPISODE_IDENTITY_CHANGED identity=\(playbackIdentity)")
        }
        .onDisappear {
            hideControlsTask?.cancel()
            fallbackNoticeTask?.cancel()
            nextEpisodeTask?.cancel()
            introLookupTask?.cancel()
            if let historyTitle,
               resumePosition <= 15 || didApplyResumePosition {
                if controller.error == nil,
                   !controller.didReachEnd,
                   controller.duration > 0,
                   controller.position >= 30,
                   controller.position / controller.duration < 0.20 {
                    watchHistory.recordEarlyExit(for: historyTitle)
                }
                watchHistory.recordProgress(
                    for: historyTitle,
                    position: controller.position,
                    duration: controller.duration,
                    seasonNumber: historySeasonNumber,
                    episodeNumber: historyEpisodeNumber,
                    episodeName: historyEpisodeName,
                    force: true
                )
            }
            controller.stop()
        }
    }

    private func recordPlaybackActivityIfNeeded() {
        guard !didRecordPlaybackActivity else { return }
        didRecordPlaybackActivity = true

        // The file-loaded event is the playback-start event for recommendations.
        // It has no watch-time or completion threshold: a short session counts.
        if let historyTitle {
            if let seasonNumber = historySeasonNumber,
               let episodeNumber = historyEpisodeNumber {
                watchHistory.recordPlaybackStarted(
                    for: historyTitle,
                    seasonNumber: seasonNumber,
                    episodeNumber: episodeNumber,
                    episodeName: historyEpisodeName
                )
            } else {
                watchHistory.recordMoviePlaybackStarted(for: historyTitle)
            }
        }

        ElixorDiagnostics.shared.log("PLAYBACK_ACTIVITY_RECORDED title=\(historyTitle?.displayTitle ?? title) event=file_loaded")
    }

    private func signalPlaybackStartedIfNeeded(position: Double) {
        guard position >= 0.25, !didSignalPlaybackStarted else { return }
        didSignalPlaybackStarted = true
        ElixorDiagnostics.shared.log("NOW_PLAYING_DISMISSED reason=mpv_playback_progress position=\(String(format: "%.2f", position))")
        onPlaybackStarted?()
    }

    private func attemptAutomaticFallback() {
        guard waitingForAutomaticFallback else { return }

        let nextSource = streams
            .filter { !attemptedSourceURLs.contains($0.url.absoluteString) }
            .sorted { $0.qualityRank > $1.qualityRank }
            .first

        guard let nextSource else {
            // Provider discovery may still be running. Retry when new sources arrive.
            return
        }

        attemptedSourceURLs.insert(nextSource.url.absoluteString)
        waitingForAutomaticFallback = false
        automaticFallbackPendingLoad = true
        activeURL = nextSource.url
        activeSourceLabel = "\(nextSource.providerName) — \(nextSource.streamName)"
        showFallbackNotice("Source failed — trying another")
        controller.load(url: nextSource.url)
        revealControls()
    }

    private func showFallbackNotice(_ message: String) {
        fallbackNoticeTask?.cancel()
        fallbackNotice = message
        fallbackNoticeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_700_000_000)
            guard !Task.isCancelled else { return }
            fallbackNotice = nil
        }
    }

    private func sourcePanel(in size: CGSize) -> some View {
        floatingSettingsPanel(title: "Sources", subtitle: "\(streams.count) playable sources · Choose a stream", size: size) {
            VStack(spacing: 8) {
                ForEach(streams, id: \.id) { stream in
                    HStack(spacing: 8) {
                        sourceRow(stream)
                            .frame(maxWidth: .infinity)
                        Button {
                            ElixorDownloadManager.shared.enqueue(
                                url: stream.url,
                                title: historyTitle,
                                displayTitle: title,
                                seasonNumber: historySeasonNumber,
                                episodeNumber: historyEpisodeNumber,
                                episodeName: historyEpisodeName
                            )
                        } label: {
                            VStack(spacing: 5) {
                                Image(systemName: "arrow.down.to.line")
                                    .font(.system(size: 15, weight: .semibold))
                                Text("SAVE")
                                    .font(.system(size: 8, weight: .bold))
                                    .tracking(0.6)
                            }
                            .foregroundStyle(accent)
                            .frame(width: 58, height: 72)
                            .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(accent.opacity(0.28), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Download \(stream.streamName)")
                    }
                }
                if streams.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .font(.system(size: 18, weight: .light))
                            .foregroundStyle(accent)
                        Text("Finding more playable sources")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                        Text("Additional providers may still be checking availability.")
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.52))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.white.opacity(0.07), lineWidth: 1))
                }
            }
        }
    }

    private func subtitlePanel(in size: CGSize) -> some View {
        floatingSettingsPanel(title: "Subtitles", subtitle: "Your subtitle experience", size: size) {
            VStack(spacing: 12) {
                Button { showSubtitles = false; showSubtitleTracks = true } label: {
                    settingsDestination(icon: "captions.bubble", title: "Subtitle Tracks", detail: subtitleTracks.first(where: { $0.selected })?.name ?? "Off")
                }.buttonStyle(.plain)
                Button { showSubtitles = false; showSubtitleSettings = true } label: {
                    settingsDestination(icon: "slider.horizontal.3", title: "Subtitle Options", detail: "Appearance, position, delay and sync")
                }.buttonStyle(.plain)
            }
        }
    }

    private func settingsDestination(icon: String, title: String, detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 18, weight: .semibold)).frame(width: 40, height: 40).background(accent.opacity(0.18), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 4) { Text(title).font(.system(size: 14, weight: .semibold)); Text(detail).font(.system(size: 10)).foregroundStyle(.white.opacity(0.58)).lineLimit(1) }
            Spacer()
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(.white.opacity(0.5))
        }.foregroundStyle(.white).padding(13).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14)).contentShape(Rectangle())
    }

    private func subtitleTracksPanel(in size: CGSize) -> some View {
        floatingSettingsPanel(title: "Subtitle Tracks", subtitle: "Select a track for this stream", size: size) {
            VStack(spacing: 0) {
                subtitleTrackRow(title: "Off", detail: "Disable subtitles", selected: controller.selectedSubtitleID == nil) { controller.selectSubtitle(nil) }
                ForEach(subtitleTracks) { track in
                    Divider().overlay(.white.opacity(0.08))
                    subtitleTrackRow(title: track.name, detail: track.detail, selected: track.selected) { controller.selectSubtitle(track.id) }
                }
                if subtitleTracks.isEmpty { Text("No subtitle tracks were found in this video.").font(.system(size: 12)).foregroundStyle(.white.opacity(0.55)).frame(maxWidth: .infinity, alignment: .leading).padding(14) }
                Button { showSubtitleTracks = false; showSubtitles = true } label: { Label("Back to subtitles", systemImage: "chevron.left").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.78)).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 16) }.buttonStyle(.plain)
            }.background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private func playerSettingsPanel(in size: CGSize) -> some View {
        floatingSettingsPanel(title: "Player Settings", subtitle: "Playback, diagnostics and on-screen display", size: size) {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("VIDEO DISPLAY")
                        .font(.system(size: 9, weight: .semibold))
                        .tracking(1.6)
                        .foregroundStyle(.white.opacity(0.55))
                    HStack(spacing: 7) {
                        ForEach(["fit", "fill", "stretch"], id: \.self) { mode in
                            Button {
                                controller.setVideoDisplayMode(mode)
                            } label: {
                                Text(mode.capitalized)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(controller.videoDisplayMode == mode ? Color.black : .white.opacity(0.78))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(
                                        controller.videoDisplayMode == mode
                                            ? Color(red: 0.84, green: 0.70, blue: 0.43)
                                            : Color.white.opacity(0.07),
                                        in: RoundedRectangle(cornerRadius: 9)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Toggle("Show time remaining", isOn: $showTimeRemaining).tint(accent)
                Toggle("Hide provider name", isOn: $hideProviderName).tint(accent)
                Toggle("Rewind 5 seconds after pause", isOn: $rewindAfterPause).tint(accent)
            }
        }
    }

    private func subtitleSettingsPanel(in size: CGSize) -> some View {
        floatingSettingsPanel(title: "Subtitle Settings", subtitle: "Customize how subtitles appear", size: size) {
            VStack(alignment: .leading, spacing: 14) {
                Button {
                    showSubtitleSettings = false
                    showSubtitles = true
                } label: {
                    Label("Back to subtitle tracks", systemImage: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.78)).padding(.vertical, 5)
                }
                .buttonStyle(.plain)
                VStack(alignment: .leading, spacing: 16) {
                    Text("LANGUAGE & BEHAVIOR")
                        .font(.system(size: 10, weight: .bold)).tracking(1.2)
                        .foregroundStyle(.white.opacity(0.52))
                    Toggle("Keep subtitles enabled", isOn: Binding(
                        get: { subtitlePreferences.preferences.enabled },
                        set: { value in
                            updateSubtitlePreferences { $0.enabled = value }
                            controller.applySubtitlePreferences(subtitlePreferences.preferences)
                        }
                    )).tint(accent)
                    Text("When enabled, Elixor remembers these choices and applies them automatically to every stream.")
                        .font(.system(size: 10)).foregroundStyle(.white.opacity(0.52))
                    subtitleLanguagePicker(
                        title: "Preferred language",
                        selection: Binding(
                            get: { subtitlePreferences.preferences.primaryLanguage },
                            set: { value in
                                updateSubtitlePreferences { $0.primaryLanguage = value }
                                controller.applySubtitlePreferences(subtitlePreferences.preferences)
                            }
                        )
                    )
                    subtitleLanguagePicker(
                        title: "Fallback language",
                        selection: Binding(
                            get: { subtitlePreferences.preferences.secondaryLanguage },
                            set: { value in
                                updateSubtitlePreferences { $0.secondaryLanguage = value }
                                controller.applySubtitlePreferences(subtitlePreferences.preferences)
                            }
                        ),
                        includeNone: true
                    )
                    Toggle("Prefer full subtitles over forced", isOn: Binding(
                        get: { subtitlePreferences.preferences.preferFull },
                        set: { value in
                            updateSubtitlePreferences { $0.preferFull = value }
                            controller.applySubtitlePreferences(subtitlePreferences.preferences)
                        }
                    )).tint(accent)
                    Toggle("Allow forced-only fallback", isOn: Binding(
                        get: { subtitlePreferences.preferences.allowForcedFallback },
                        set: { value in
                            updateSubtitlePreferences { $0.allowForcedFallback = value }
                            controller.applySubtitlePreferences(subtitlePreferences.preferences)
                        }
                    )).tint(accent)
                    Divider().overlay(.white.opacity(0.1))
                    Text("APPEARANCE & SYNC")
                        .font(.system(size: 10, weight: .bold)).tracking(1.2)
                        .foregroundStyle(.white.opacity(0.52))
                    SubtitleSettingsPanel(style: $subtitleStyle, onChange: { value in
                        SubtitlePreferences.shared.style = value
                        controller.applySubtitleSettings(value)
                    })
                }
            }
        }
    }

    private func audioPanel(in size: CGSize) -> some View {
        floatingSettingsPanel(title: "Audio & Subtitles", subtitle: "Choose tracks, languages and subtitle appearance", size: size) {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("LANGUAGE PREFERENCES")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.2)
                        .foregroundStyle(.white.opacity(0.5))
                    audioLanguagePicker(title: "Primary language", selection: Binding(
                        get: { audioPreferences.preferences.primaryLanguage },
                        set: { newValue in updateAudioPreferences { $0.primaryLanguage = newValue } }
                    ))
                    audioLanguagePicker(title: "Secondary language", selection: Binding(
                        get: { audioPreferences.preferences.secondaryLanguage },
                        set: { newValue in updateAudioPreferences { $0.secondaryLanguage = newValue } }
                    ), includeNone: true)
                    Text("Elixor will try your primary language first, then your secondary language when the preferred language is unavailable.")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.52))
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("AUDIO PREFERENCES")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.2)
                        .foregroundStyle(.white.opacity(0.5))
                    Toggle(isOn: Binding(
                        get: { audioPreferences.preferences.preferSurround },
                        set: { newValue in updateAudioPreferences { $0.preferSurround = newValue } }
                    )) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Prefer surround sound").font(.system(size: 14, weight: .semibold))
                            Text("Favor 5.1 / 7.1 tracks when available.")
                                .font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                    }
                    .tint(accent)
                    Toggle(isOn: Binding(
                        get: { audioPreferences.preferences.preferLossless },
                        set: { newValue in updateAudioPreferences { $0.preferLossless = newValue } }
                    )) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Prefer lossless audio").font(.system(size: 14, weight: .semibold))
                            Text("Favor TrueHD, DTS-HD, FLAC, and PCM tracks.")
                                .font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                    }
                    .tint(accent)
                }

                VStack(alignment: .leading, spacing: 9) {
                    Text("AVAILABLE AUDIO TRACKS")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.2)
                        .foregroundStyle(.white.opacity(0.5))
                    VStack(spacing: 0) {
                        ForEach(audioTracks) { track in
                            audioTrackRow(track)
                            if track.id != audioTracks.last?.id {
                                Divider().overlay(.white.opacity(0.08))
                            }
                        }
                        if audioTracks.isEmpty {
                            Text("Waiting for MPV to detect audio tracks.")
                                .font(.system(size: 12))
                                .foregroundStyle(.white.opacity(0.55))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                        }
                    }
                    .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 14))
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("SUBTITLE TRACKS").font(.system(size: 10, weight: .bold)).tracking(1.2).foregroundStyle(.white.opacity(0.5))
                    VStack(spacing: 0) {
                        subtitleTrackRow(title: "Off", detail: "Disable subtitles", selected: controller.selectedSubtitleID == nil) { controller.selectSubtitle(nil) }
                        ForEach(subtitleTracks) { track in
                            Divider().overlay(.white.opacity(0.08))
                            subtitleTrackRow(title: track.name, detail: track.detail, selected: track.selected) { controller.selectSubtitle(track.id) }
                        }
                        if subtitleTracks.isEmpty { Text("No subtitle tracks found.").font(.system(size: 12)).foregroundStyle(.white.opacity(0.55)).padding(14) }
                    }.background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 14))
                    Button { showAudioPanel = false; showSubtitleSettings = true } label: {
                        settingsDestination(icon: "captions.bubble", title: "Subtitle Appearance", detail: "Position, size, delay and sync")
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    private func floatingSettingsPanel<Content: View>(
        title: String,
        subtitle: String,
        size: CGSize,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let landscape = size.width > size.height
        let panelWidth = landscape ? min(max(size.width * 0.42, 320), 440) : min(size.width - 36, 520)
        let panelHeight = landscape ? max(240, size.height - 28) : min(size.height * 0.78, 720)

        return ZStack(alignment: landscape ? .trailing : .center) {
            Color.black.opacity(landscape ? 0.035 : 0.62)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { closeSettingsPanels() }

            HStack(spacing: 0) {
                if landscape { Spacer(minLength: 0) }
                VStack(spacing: 0) {
                    Capsule()
                        .fill(Color.white.opacity(0.28))
                        .frame(width: 38, height: 5)
                        .padding(.top, 12)
                        .padding(.bottom, 15)

                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(title).font(.system(size: 22, weight: .bold))
                            Text(subtitle)
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.58))
                        }
                        Spacer()
                        Button { closeSettingsPanels() } label: {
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
                        content()
                            .padding(.horizontal, 20)
                            .padding(.bottom, 20)
                    }
                }
                .frame(width: panelWidth, height: panelHeight)
                .background {
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.085, green: 0.077, blue: 0.065).opacity(0.99),
                                    Color(red: 0.045, green: 0.052, blue: 0.072).opacity(0.99),
                                    Color.black.opacity(0.98)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 26, style: .continuous)
                                .strokeBorder(
                                    LinearGradient(
                                        colors: [accent.opacity(0.48), Color.white.opacity(0.12), accent.opacity(0.10)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    lineWidth: 1
                                )
                        }
                        .shadow(color: .black.opacity(0.52), radius: 32, y: 16)
                }
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                .onTapGesture {}
                if !landscape { EmptyView() }
            }
            .padding(.horizontal, landscape ? 14 : 18)
            .padding(.vertical, landscape ? 14 : 0)
        }
        .preferredColorScheme(.dark)
    }

    private var availableAudioLanguages: [ElixorLanguageOption] {
        var options: [ElixorLanguageOption] = [
            .init(name: "English", code: "en"), .init(name: "Spanish", code: "es"),
            .init(name: "French", code: "fr"), .init(name: "German", code: "de"),
            .init(name: "Japanese", code: "ja"), .init(name: "Italian", code: "it"),
            .init(name: "Portuguese", code: "pt"), .init(name: "Korean", code: "ko"),
            .init(name: "Chinese", code: "zh"), .init(name: "Russian", code: "ru"),
            .init(name: "Hindi", code: "hi"), .init(name: "Arabic", code: "ar")
        ]
        for track in audioTracks where !track.language.isEmpty {
            let code = track.language.lowercased().split(separator: "-").first.map(String.init) ?? track.language.lowercased()
            if !options.contains(where: { $0.code == code }) {
                options.append(.init(name: track.language.uppercased(), code: code))
            }
        }
        return options
    }

    private func audioLanguagePicker(
        title: String,
        selection: Binding<String>,
        includeNone: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 12, weight: .semibold))
            Menu {
                if includeNone {
                    Button("None") { selection.wrappedValue = "none" }
                }
                ForEach(availableAudioLanguages) { language in
                    Button(language.name) { selection.wrappedValue = language.code }
                }
            } label: {
                HStack {
                    Text(languageName(for: selection.wrappedValue))
                        .font(.system(size: 13, weight: .medium))
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
        }
    }

    private func subtitleLanguagePicker(
        title: String,
        selection: Binding<String>,
        includeNone: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 12, weight: .semibold))
            Menu {
                if includeNone { Button("None") { selection.wrappedValue = "none" } }
                ForEach(availableAudioLanguages) { language in
                    Button(language.name) { selection.wrappedValue = language.code }
                }
            } label: {
                HStack {
                    Text(selection.wrappedValue == "none" ? "None" : languageName(for: selection.wrappedValue))
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.55))
                }
                .font(.system(size: 13, weight: .medium))
                .padding(.horizontal, 12).padding(.vertical, 11)
                .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
            }.buttonStyle(.plain)
        }
    }

    private func updateSubtitlePreferences(_ update: (inout ElixorSubtitlePreferences) -> Void) {
        var value = subtitlePreferences.preferences
        update(&value)
        subtitlePreferences.preferences = value
    }

    private func languageName(for code: String) -> String {
        if code == "none" { return "None" }
        return availableAudioLanguages.first(where: { $0.code == code })?.name ?? code.uppercased()
    }

    private func updateAudioPreferences(_ update: (inout ElixorAudioPreferences) -> Void) {
        var value = audioPreferences.preferences
        update(&value)
        audioPreferences.preferences = value
        controller.applyAudioPreferences(value)
    }

    private func audioTrackRow(_ track: MPVVideoTrack) -> some View {
        Button {
            controller.selectAudio(track.id)
            revealControls()
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(track.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                    if !track.detail.isEmpty {
                        Text(track.detail).font(.system(size: 10)).foregroundStyle(.white.opacity(0.55))
                    }
                }
                Spacer()
                if track.id == controller.selectedAudioID {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(accent)
                }
            }
            .padding(13)
            .contentShape(Rectangle())
            .background(
                track.id == controller.selectedAudioID ? accent.opacity(0.13) : Color.white.opacity(0.035),
                in: RoundedRectangle(cornerRadius: 13, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(
                        track.id == controller.selectedAudioID ? accent.opacity(0.48) : Color.white.opacity(0.075),
                        lineWidth: 1
                    )
            }
        }
        .buttonStyle(.plain)
    }

    private func closeSettingsPanels() {
        showSources = false
        showSubtitles = false
        showSubtitleSettings = false
        showAudioPanel = false
        showSubtitleTracks = false
        showPlayerSettings = false
    }

    private var overlay: some View {
        ZStack {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Button {
                        hideControlsTask?.cancel()
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.down").font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white).frame(width: 40, height: 40)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay(Circle().stroke(.white.opacity(0.18), lineWidth: 1))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.system(size: 14, weight: .semibold, design: .serif)).lineLimit(1)
                        if !hideProviderName { Text(activeSourceLabel).font(.system(size: 9, weight: .medium)).foregroundStyle(.white.opacity(0.58)).lineLimit(1) }
                    }
                    .frame(maxWidth: 400, alignment: .leading)
                    .padding(.leading, 14)
                    Spacer(minLength: 8)
                    Button { revealControls(); showSources = true } label: {
                        Label("Sources", systemImage: "arrow.left.arrow.right").font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white).padding(.horizontal, 12).frame(height: 36)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().stroke(.white.opacity(0.16), lineWidth: 1))
                    }.buttonStyle(.plain)
                    Button { revealControls(); showPlayerSettings = true } label: {
                        Image(systemName: "gearshape").font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.white).frame(width: 36, height: 36)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay(Circle().stroke(.white.opacity(0.16), lineWidth: 1))
                    }.buttonStyle(.plain)
                }
                .padding(.horizontal, 16).padding(.top, 12)

                if let fallbackNotice {
                    Text(fallbackNotice)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.72), in: Capsule())
                        .padding(.top, 14)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                Spacer(minLength: 0)

                VStack(spacing: 5) {
                    CinematicTimeline(
                        value: isScrubbing ? scrubValue : controller.position,
                        duration: max(controller.duration, 1),
                        isScrubbing: $isScrubbing,
                        onPreview: { scrubValue = $0 },
                        onSeek: { target in
                            scrubValue = target
                            controller.seek(to: target)
                            revealControls()
                        }
                    )
                    .frame(height: 22)

                    HStack {
                        Text(time(controller.position))
                        Spacer()
                        Text(showTimeRemaining ? "-" + time(max(0, controller.duration - controller.position)) : time(controller.duration))
                    }
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.78))

                    HStack(spacing: 12) {
                        HStack(spacing: 7) {
                            Image(systemName: systemVolume <= 0.001 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Color(red: 0.88, green: 0.75, blue: 0.51))
                            SystemVolumeSlider(value: $systemVolume)
                                .frame(width: 104, height: 22)
                                .accessibilityLabel("iPhone volume")
                        }
                        Spacer(minLength: 4)
                        Button { revealControls(); showAudioPanel = true } label: {
                            Label("Audio & Subs", systemImage: "waveform").font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white).padding(.horizontal, 12).frame(height: 36)
                                .background(.ultraThinMaterial, in: Capsule())
                                .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 1))
                        }.buttonStyle(.plain)
                        Button {
                            let nextMode: String
                            switch controller.videoDisplayMode {
                            case "fit": nextMode = "fill"
                            case "fill": nextMode = "stretch"
                            default: nextMode = "fit"
                            }
                            controller.setVideoDisplayMode(nextMode)
                            revealControls()
                        } label: {
                            Label(controller.videoDisplayMode.capitalized, systemImage: "aspectratio")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 11)
                                .frame(height: 36)
                                .background(.ultraThinMaterial, in: Capsule())
                                .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Aspect ratio: \(controller.videoDisplayMode). Tap to cycle Fit, Fill, Stretch")
                        Button {
                            ElixorOrientation.set(
                                ElixorOrientation.currentMask == .landscape ? .portrait : .landscape
                            )
                            revealControls()
                        } label: {
                            Image(systemName: ElixorOrientation.currentMask == .landscape
                                  ? "iphone.landscape"
                                  : "iphone")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 36)
                                .background(.ultraThinMaterial, in: Circle())
                                .overlay(Circle().stroke(.white.opacity(0.18), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(
                            ElixorOrientation.currentMask == .landscape
                                ? "Switch to Portrait"
                                : "Switch to Landscape"
                        )
                    }                    .padding(.top, 3)
                }
                .padding(.horizontal, 18).padding(.bottom, 14)
                .background(.black.opacity(0.16), in: RoundedRectangle(cornerRadius: 18))
            }

            if shouldShowNextEpisodeCard, let nextEpisode, !isCreditsSkipVisible {
                nextEpisodeCard(nextEpisode)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, 18)
                    .padding(.bottom, 26)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                    .zIndex(10)
            } else if let error = controller.error {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle").font(.title2)
                    Text("MPV couldn't play this source").font(.headline)
                    Text(error).font(.caption).multilineTextAlignment(.center)
                }
                .padding(20).background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 16))
                .padding(.horizontal, 28)
            } else {
                HStack(spacing: 38) {
                    Button { controller.seek(to: max(0, controller.position - 10)); revealControls() } label: {
                        Image(systemName: "gobackward.10").font(.system(size: 26, weight: .medium)).frame(width: 48, height: 48)
                    }
                    Button {
                        let wasPaused = controller.paused
                        controller.togglePause()
                        if wasPaused && rewindAfterPause { controller.seek(to: max(0, controller.position - 5)) }
                        revealControls()
                    } label: {
                        Image(systemName: controller.paused ? "play.fill" : "pause.fill")
                            .font(.system(size: 23, weight: .bold)).frame(width: 58, height: 58)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay(Circle().stroke(.white.opacity(0.30), lineWidth: 1))
                            .shadow(color: Color(red: 0.84, green: 0.70, blue: 0.43).opacity(0.16), radius: 20, x: 0, y: 0)
                    }
                    Button {
                        controller.seek(to: controller.position + 10)
                        if let historyTitle { watchHistory.recordForwardSkip(for: historyTitle) }
                        revealControls()
                    } label: {
                        Image(systemName: "goforward.10").font(.system(size: 26, weight: .medium)).frame(width: 48, height: 48)
                    }
                }
                .foregroundStyle(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
        .opacity((controller.error != nil || (controlsVisible && controller.loadedFileCount > 0)) && !showSources && !showSubtitles && !showSubtitleSettings && !showSubtitleTracks && !showPlayerSettings && !showAudioPanel ? 1 : 0)
        .allowsHitTesting((controller.error != nil || (controlsVisible && controller.loadedFileCount > 0)) && !showSources && !showSubtitles && !showSubtitleSettings && !showSubtitleTracks && !showPlayerSettings && !showAudioPanel)
        .background {
            VStack {
                LinearGradient(colors: [.black.opacity(0.62), .clear], startPoint: .top, endPoint: .bottom).frame(height: 118)
                Spacer()
                LinearGradient(colors: [.clear, .black.opacity(0.78)], startPoint: .top, endPoint: .bottom).frame(height: 165)
            }
            .ignoresSafeArea().opacity(controlsVisible ? 1 : 0)
        }
        .animation(.easeInOut(duration: 0.2), value: controlsVisible)
    }

    private func startIntroLookupIfNeeded() {
        guard !introLookupStarted,
              historyTitle?.isTV == true,
              historySeasonNumber != nil,
              historyEpisodeNumber != nil else { return }
        introLookupStarted = true
        introLookupTask?.cancel()
        introLookupTask = Task { @MainActor in
            // Let the stream establish playback before making timestamp requests.
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            await loadIntroSegment()
        }
    }

    private func loadIntroSegment() async {
        guard let historyTitle,
              historyTitle.isTV,
              let season = historySeasonNumber,
              let episode = historyEpisodeNumber else { return }

        do {
            guard let imdbID = try await TMDBService.shared.fetchIMDbID(for: historyTitle) else { return }
            let segments = try await TMDBService.shared.fetchIntroDBSegments(
                imdbID: imdbID,
                season: season,
                episode: episode
            )
            guard !Task.isCancelled else { return }
            introSegment = segments.intro
            creditsSegment = segments.outro
            print("ELIXOR INTRO: S\(season)E\(episode) intro=\(String(describing: segments.intro?.startSeconds))...\(String(describing: segments.intro?.endSeconds)) credits=\(String(describing: segments.outro?.startSeconds))...\(String(describing: segments.outro?.endSeconds))")
            updateSkipSegmentVisibility(for: controller.position)
        } catch {
            // Intro timestamps are optional community data. Playback continues normally
            // when a title or episode has not been indexed or the service is unavailable.
        }
    }

    private func updateSkipSegmentVisibility(for position: Double) {
        func contains(_ segment: IntroDBTimeSegment?, minimumDuration: Double = 0) -> Bool {
            guard let start = segment?.startSeconds,
                  let end = segment?.endSeconds,
                  end > start,
                  end - start >= minimumDuration else { return false }
            // Position updates are not frame-perfect; a wider early window prevents late prompts.
            return position >= max(0, start - 8) && position < end
        }

        // Tiny community timestamp matches are usually false positives, not useful intros.
        let showIntro = contains(introSegment, minimumDuration: 30)
        let showCredits = !showIntro && !didSkipCredits && !didRequestNextEpisode && contains(creditsSegment)
        if showIntro || showCredits {
            print("ELIXOR SKIP: position=\(String(format: "%.1f", position)) intro=\(showIntro) credits=\(showCredits)")
        }
        guard showIntro != isIntroSkipVisible || showCredits != isCreditsSkipVisible else { return }
        withAnimation(.easeInOut(duration: 0.18)) {
            isIntroSkipVisible = showIntro
            isCreditsSkipVisible = showCredits
        }
    }

    private func beginNextEpisodeCountdownIfReady() {
        guard nextEpisode != nil,
              controller.duration > 0,
              !didRequestNextEpisode,
              !isEpisodeHandoffLoading,
              nextEpisodeTask == nil,
              !shouldShowNextEpisodeCard,
              !nextEpisodeWasCancelled else { return }
        shouldShowNextEpisodeCard = true
        hideControlsTask?.cancel()
        controlsVisible = true
        nextEpisodeCountdown = max(0, Int(ceil(controller.duration - controller.position)))
        nextEpisodeTask = Task { @MainActor in
            while !Task.isCancelled && !controller.didReachEnd {
                if !controller.paused {
                    let remaining = max(0, controller.duration - controller.position)
                    nextEpisodeCountdown = Int(ceil(remaining))
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            guard !Task.isCancelled, !nextEpisodeWasCancelled else { return }
            requestNextEpisode()
        }
    }

    private func requestNextEpisode() {
        guard !didRequestNextEpisode, let targetEpisode = nextEpisode else { return }
        didRequestNextEpisode = true
        ElixorDiagnostics.shared.log("NEXT_EPISODE_HANDOFF target=\(targetEpisode.displayCode)")
        nextEpisodeTask?.cancel()
        nextEpisodeTask = nil
        shouldShowNextEpisodeCard = false
        isCreditsSkipVisible = false
        isIntroSkipVisible = false
        onPlayNextEpisode?(targetEpisode)
    }

    private func nextEpisodeCard(_ episode: TMDBEpisode) -> some View {
        HStack(spacing: 10) {
            Group {
                if let url = episode.stillURL {
                    AsyncImage(url: url) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else {
                            RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.1))
                        }
                    }
                } else {
                    RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.1))
                }
            }
            .frame(width: 82, height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 3) {
                Text("UP NEXT")
                    .font(.system(size: 8, weight: .heavy)).tracking(1.2)
                    .foregroundStyle(.white.opacity(0.62))
                Text(episode.displayCode)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.68))
                Text(episode.name)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                Text(nextEpisodeWasCancelled ? "Autoplay canceled" : "Starting in \(nextEpisodeCountdown)s")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(spacing: 6) {
                Button {
                    requestNextEpisode()
                } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(width: 30, height: 27)
                        .background(.white, in: Capsule())
                }
                .accessibilityLabel("Play next episode now")

                Button {
                    nextEpisodeTask?.cancel()
                    nextEpisodeTask = nil
                    nextEpisodeWasCancelled = true
                    shouldShowNextEpisodeCard = false
                    revealControls()
                } label: {
                    Text("Cancel")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.78))
                }
                .accessibilityLabel("Cancel autoplay")
            }
        }
        .padding(10)
        .frame(width: 292)
        .background(.black.opacity(0.86), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.14), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 16, x: 0, y: 6)
    }

    private func sourceRow(_ stream: ElixorStreamCandidate) -> some View {
        let selected = stream.url == activeURL
        let qualityLabel: String = {
            switch stream.qualityRank {
            case 5: return "4K"
            case 4: return "1080P"
            case 3: return "720P"
            case 1: return "480P"
            default: return ""
            }
        }()

        return Button {
            showSources = false
            guard stream.url != activeURL else {
                revealControls()
                return
            }
            attemptedSourceURLs.insert(stream.url.absoluteString)
            waitingForAutomaticFallback = false
            automaticFallbackPendingLoad = false
            activeURL = stream.url
            activeSourceLabel = "\(stream.providerName) — \(stream.streamName)"
            controller.load(url: stream.url)
            revealControls()
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 7) {
                        Text(stream.providerName.uppercased())
                            .font(.system(size: 9, weight: .bold))
                            .tracking(0.8)
                            .foregroundStyle(.white.opacity(0.62))
                        if !qualityLabel.isEmpty {
                            Text(qualityLabel)
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.white.opacity(0.9))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(accent.opacity(0.22), in: Capsule())
                        }
                        if selected {
                            Text("PLAYING")
                                .font(.system(size: 8, weight: .heavy))
                                .tracking(0.7)
                                .foregroundStyle(accent.opacity(0.98))
                        }
                    }
                    Text(stream.streamName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                    if let host = stream.url.host {
                        Text(host)
                            .font(.system(size: 9))
                            .foregroundStyle(.white.opacity(0.42))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 19))
                        .foregroundStyle(accent)
                } else {
                    Image(systemName: "play.circle")
                        .font(.system(size: 19))
                        .foregroundStyle(.white.opacity(0.38))
                }
            }
            .padding(14)
            .contentShape(Rectangle())
            .background(
                selected ? accent.opacity(0.13) : Color.white.opacity(0.035),
                in: RoundedRectangle(cornerRadius: 13, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(selected ? accent.opacity(0.48) : Color.white.opacity(0.075), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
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
                        .foregroundStyle(accent)
                }
            }
            .padding(14)
            .contentShape(Rectangle())
            .background(
                selected ? accent.opacity(0.13) : Color.white.opacity(0.035),
                in: RoundedRectangle(cornerRadius: 13, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(selected ? accent.opacity(0.48) : Color.white.opacity(0.075), lineWidth: 1)
            }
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
            .frame(minWidth: 58)
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
    }

    private func toggleControls() {
        guard controller.loadedFileCount > 0 else { return }
        if controlsVisible {
            hideControlsTask?.cancel()
            withAnimation(.easeInOut(duration: 0.18)) { controlsVisible = false }
        } else {
            revealControls()
        }
    }

    private func revealControls() {
        hideControlsTask?.cancel()
        guard controller.loadedFileCount > 0 else {
            controlsVisible = false
            return
        }
        withAnimation(.easeInOut(duration: 0.18)) { controlsVisible = true }
        guard !controller.paused, controller.error == nil else { return }
        hideControlsTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            guard !Task.isCancelled, !controller.paused,
                  !showSources, !showAudioPanel, !showSubtitles, !showSubtitleSettings, !showSubtitleTracks, !showPlayerSettings else { return }
            withAnimation(.easeInOut(duration: 0.28)) { controlsVisible = false }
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


private struct CinematicTimeline: View {
    let value: Double
    let duration: Double
    @Binding var isScrubbing: Bool
    let onPreview: (Double) -> Void
    let onSeek: (Double) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shimmerPhase: CGFloat = -1.2

    private var progress: CGFloat { CGFloat(min(1, max(0, value / max(duration, 1)))) }

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.22)).frame(height: 3)
                Capsule().fill(LinearGradient(
                    colors: [Color(red: 0.62, green: 0.45, blue: 0.23), Color(red: 0.94, green: 0.80, blue: 0.54)],
                    startPoint: .leading, endPoint: .trailing
                )).frame(width: max(0, width * progress), height: 3)
                if !reduceMotion && !isScrubbing && progress > 0.025 {
                    Capsule()
                        .fill(LinearGradient(colors: [.clear, .white.opacity(0.85), .clear], startPoint: .leading, endPoint: .trailing))
                        .frame(width: 30, height: 3)
                        .offset(x: (width * progress + 30) * shimmerPhase - 30)
                        .mask(alignment: .leading) { Capsule().frame(width: width * progress, height: 5) }
                }
                Circle().fill(Color(red: 0.96, green: 0.84, blue: 0.61))
                    .frame(width: isScrubbing ? 11 : 8, height: isScrubbing ? 11 : 8)
                    .shadow(color: Color(red: 0.84, green: 0.70, blue: 0.43).opacity(0.55), radius: 5)
                    .offset(x: min(width - 4, max(0, width * progress - 4)))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { gesture in
                    isScrubbing = true
                    onPreview(min(1, max(0, gesture.location.x / width)) * duration)
                }
                .onEnded { gesture in
                    let target = min(1, max(0, gesture.location.x / width)) * duration
                    isScrubbing = false
                    onSeek(target)
                })
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 1.7).repeatForever(autoreverses: false)) { shimmerPhase = 1.2 }
        }
        .onChange(of: reduceMotion) { reduced in
            shimmerPhase = -1.2
            if !reduced {
                withAnimation(.linear(duration: 1.7).repeatForever(autoreverses: false)) { shimmerPhase = 1.2 }
            }
        }
    }
}

private struct SystemVolumeSlider: UIViewRepresentable {
    @Binding var value: Float
    func makeCoordinator() -> Coordinator { Coordinator(value: $value) }

    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.showsRouteButton = false
        DispatchQueue.main.async {
            guard let slider = view.subviews.compactMap({ $0 as? UISlider }).first else { return }
            slider.minimumTrackTintColor = UIColor(red: 0.84, green: 0.70, blue: 0.43, alpha: 1)
            slider.maximumTrackTintColor = UIColor.white.withAlphaComponent(0.24)
            slider.thumbTintColor = UIColor(red: 0.96, green: 0.84, blue: 0.61, alpha: 1)
            let thumbSize = CGSize(width: 14, height: 14)
            let renderer = UIGraphicsImageRenderer(size: thumbSize)
            let thumb = renderer.image { context in
                UIColor(red: 0.96, green: 0.84, blue: 0.61, alpha: 1).setFill()
                context.cgContext.fillEllipse(in: CGRect(origin: .zero, size: thumbSize))
            }
            view.setVolumeThumbImage(thumb, for: .normal)
            view.setVolumeThumbImage(thumb, for: .highlighted)
            slider.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
            slider.value = value
        }
        return view
    }

    func updateUIView(_ view: MPVolumeView, context: Context) {
        if let slider = view.subviews.compactMap({ $0 as? UISlider }).first, abs(slider.value - value) > 0.015 {
            slider.value = value
        }
    }

    final class Coordinator: NSObject {
        @Binding var value: Float
        private var observation: NSKeyValueObservation?
        init(value: Binding<Float>) {
            _value = value
            super.init()
            observation = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.initial, .new]) { [weak self] session, _ in
                DispatchQueue.main.async { self?.value = session.outputVolume }
            }
        }
        @objc func changed(_ sender: UISlider) { value = sender.value }
    }
}


// MARK: - Elixor Now Playing

private struct ElixorNowPlayingView: View {
    let title: String
    let backdropURL: URL?
    let statusText: String
    let onSkip: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hasRevealed = false
    @State private var titleRuleRevealed = false
        
    private let gold = Color(red: 0.84, green: 0.70, blue: 0.43)
    private let ivory = Color(red: 0.96, green: 0.94, blue: 0.88)

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black

                if let backdropURL {
                    AsyncImage(url: backdropURL) { phase in
                        if let image = phase.image {
                            image
                                .resizable()
                                .scaledToFill()
                                .scaleEffect(hasRevealed || reduceMotion ? 1.0 : 1.055)
                                .overlay(Color.black.opacity(0.48))
                                .transition(.opacity)
                                .opacity(1)
                                .animation(.easeInOut(duration: 0.5), value: phase.image != nil)
                        } else {
                            Color.black
                        }
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .clipped()
                }

                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.58), location: 0),
                        .init(color: .black.opacity(0.12), location: 0.42),
                        .init(color: .black.opacity(0.42), location: 0.72),
                        .init(color: .black.opacity(0.88), location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .center, spacing: 9) {
                        Image("ElixorWordmark")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 142, height: 34)
                            .blendMode(.screen)
                            .accessibilityLabel("Elixor")
                        Spacer()
                        Button(action: onSkip) {
                            Text("SKIP")
                                .font(.system(size: 9, weight: .semibold))
                                .tracking(1.5)
                                .foregroundStyle(ivory.opacity(0.76))
                                .padding(.horizontal, 13)
                                .padding(.vertical, 9)
                                .background(.black.opacity(0.24), in: Capsule())
                                .overlay(Capsule().stroke(.white.opacity(0.20), lineWidth: 0.7))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Skip animation")
                    }
                    .padding(.top, max(geometry.safeAreaInsets.top + 14, 30))

                    Spacer()

                    VStack(alignment: .leading, spacing: 13) {
                        Text("NOW PLAYING")
                            .font(.system(size: 9, weight: .semibold))
                            .tracking(3.1)
                            .foregroundStyle(gold)
                            .opacity(hasRevealed || reduceMotion ? 1 : 0)

                        Rectangle()
                            .fill(gold.opacity(0.9))
                            .frame(width: titleRuleRevealed || reduceMotion ? 54 : 0, height: 1)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        Text(title)
                            .font(.system(size: 34, weight: .regular, design: .serif))
                            .foregroundStyle(ivory)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                            .minimumScaleFactor(0.72)
                            .fixedSize(horizontal: false, vertical: true)
                            .opacity(hasRevealed || reduceMotion ? 1 : 0)
                            .offset(y: hasRevealed || reduceMotion ? 0 : 12)

                        HStack(spacing: 9) {
                            Circle()
                                .fill(gold)
                                .frame(width: 5, height: 5)
                                .shadow(color: gold.opacity(0.65), radius: 5)
                            Text(statusText)
                                .font(.system(size: 10, weight: .medium))
                                .tracking(0.8)
                                .foregroundStyle(ivory.opacity(0.72))
                                .contentTransition(.opacity)
                        }
                        .opacity(hasRevealed || reduceMotion ? 1 : 0)
                        .padding(.top, 2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 54)
                    // Keep the Now Playing title inside the central safe column.
                    // This view intentionally ignores the system safe area for its
                    // full-screen artwork, so GeometryReader insets can be zero in
                    // landscape even when the Dynamic Island occupies the edge.
                    .padding(.horizontal, 110)

                    Spacer(minLength: max(geometry.safeAreaInsets.bottom + 18, 34))
                }
                .padding(.leading, max(geometry.safeAreaInsets.leading, 27) + 14)
                .padding(.trailing, max(geometry.safeAreaInsets.trailing, 27) + 14)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture(perform: onSkip)
            .onAppear {
                if reduceMotion {
                    hasRevealed = true
                    titleRuleRevealed = true
                } else {
                    withAnimation(.easeOut(duration: 1.15)) {
                        hasRevealed = true
                    }
                    withAnimation(.easeOut(duration: 0.7).delay(0.28)) {
                        titleRuleRevealed = true
                    }
                }
            }
        }
        .ignoresSafeArea()
        .accessibilityElement(children: .contain)
    }
}


// Presents the Now Playing opening immediately, then hands off to the MPV player.
struct ElixorPlaybackLaunchView: View {
    let url: URL?
    let title: String
    let historyTitle: TMDBTitle?
    let resumePosition: Double
    let historySeasonNumber: Int?
    let historyEpisodeNumber: Int?
    let historyEpisodeName: String?
    let startupStartedAt: Date?
    var openingArtworkURL: URL? = nil
    let nextEpisode: TMDBEpisode?
    let onPlayNextEpisode: ((TMDBEpisode) -> Void)?
    @Binding var streams: [ElixorStreamCandidate]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var openingVisible = true
    @State private var orientationReady = false

    /// Offline playback waits for the landscape transition, then gets a full
    /// uninterrupted opening before MPV takes over.
    var minimumOpeningDuration: TimeInterval = 0

    var body: some View {
        ZStack {
            if let url {
                ElixorPlayerView(
                    url: url,
                    title: title,
                    streams: $streams,
                    historyTitle: historyTitle,
                    resumePosition: resumePosition,
                    historySeasonNumber: historySeasonNumber,
                    historyEpisodeNumber: historyEpisodeNumber,
                    historyEpisodeName: historyEpisodeName,
                    startupStartedAt: startupStartedAt,
                    onPlaybackStarted: { finishOpening() },
                    nextEpisode: nextEpisode,
                    onPlayNextEpisode: onPlayNextEpisode
                )
            } else {
                Color.black.ignoresSafeArea()
            }

            if openingVisible && (minimumOpeningDuration <= 0 || orientationReady) {
                ElixorNowPlayingView(
                    title: title,
                    backdropURL: historyTitle?.backdropURL ?? openingArtworkURL,
                    statusText: url == nil ? "Finding your stream" : "Connecting to your stream",
                    onSkip: { finishOpening(force: true) }
                )
                .transition(.opacity)
                .zIndex(40)
            } else if url == nil {
                VStack(spacing: 12) {
                    ProgressView()
                        .tint(Color(red: 0.84, green: 0.70, blue: 0.43))
                    Text("PREPARING YOUR STREAM")
                        .font(.system(size: 9, weight: .semibold))
                        .tracking(2.2)
                        .foregroundStyle(.white.opacity(0.68))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black.ignoresSafeArea())
                .transition(.opacity)
                .zIndex(30)
            }
        }
        .task {
            // Wait for the device itself to finish rotating before revealing
            // the offline Now Playing animation. This prevents its opening
            // from being consumed by the portrait-to-landscape transition.
            await ElixorOrientation.setAndWait(.landscape)
            orientationReady = true

            if minimumOpeningDuration > 0 {
                try? await Task.sleep(nanoseconds: UInt64(minimumOpeningDuration * 1_000_000_000))
                guard !Task.isCancelled else { return }
                finishOpening(force: true)
            }
        }
        .onDisappear {
            // Give the full-screen cover time to dismiss before restoring the app orientation.
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 250_000_000)
                ElixorOrientation.set(.portrait)
            }
        }
        .statusBarHidden(true)
    }

    private func finishOpening(force: Bool = false) {
        // MPV can report its file-loaded event before the 3.5-second offline
        // opening has finished. Only the timer or an explicit Skip may end it.
        guard force || minimumOpeningDuration <= 0 else { return }
        withAnimation(.easeOut(duration: reduceMotion ? 0.12 : 0.55)) {
            openingVisible = false
        }
    }
}

enum ElixorOrientation {
    case portrait
    case landscape

    // The app is portrait-locked outside playback. Playback switches this
    // policy to landscape so device rotation cannot dismiss the player layout.
    static private(set) var currentMask: UIInterfaceOrientationMask = .portrait

    @MainActor
    static func setAndWait(_ orientation: ElixorOrientation) async {
        set(orientation)
        guard orientation == .landscape else { return }

        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard !scenes.isEmpty else {
            try? await Task.sleep(nanoseconds: 300_000_000)
            return
        }

        // Geometry updates are asynchronous. Wait until UIKit reports the
        // requested orientation so the SwiftUI full-screen cover is first
        // laid out at its final landscape size rather than rotating mid-transition.
        for _ in 0..<24 {
            if scenes.contains(where: { $0.interfaceOrientation.isLandscape }) {
                return
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        ElixorDiagnostics.shared.log("ORIENTATION_WAIT_TIMEOUT requested=landscape")
    }

    static func set(_ orientation: ElixorOrientation) {
        let mask: UIInterfaceOrientationMask = orientation == .landscape
            ? .landscape
            : .portrait
        // Ignore duplicate policy requests during a single handoff. Multiple
        // geometry updates while SwiftUI is presenting the full-screen player
        // can make the rotation visibly stutter.
        guard currentMask != mask else { return }
        currentMask = mask
        // On iOS 16+, request the geometry from the active scene. Merely setting
        // UIDevice.orientation is not sufficient for every SwiftUI presentation.
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { error in
                print("ELIXOR ORIENTATION: request failed: \\(error.localizedDescription)")
            }
            for window in scene.windows {
                window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            }
        }

        // Avoid issuing a second, legacy device-orientation mutation here.
        // Competing scene-geometry and UIDevice requests can produce a visibly
        // jerky double-rotation during full-screen presentation.
    }
}
