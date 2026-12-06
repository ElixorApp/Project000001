import SwiftUI
import Combine
import AVFoundation
import UIKit
import Metal
import QuartzCore
import Libmpv
import Darwin

// Direct FFmpeg C entry points. These calls both probe and explicitly reference
// the FFmpeg libraries shipped in the custom MPVKit package.
@_silgen_name("avcodec_version")
private func elixorAVCodecVersion() -> UInt32

@_silgen_name("avformat_version")
private func elixorAVFormatVersion() -> UInt32

@_silgen_name("avcodec_find_decoder_by_name")
private func elixorAVCodecFindDecoderByName(_ name: UnsafePointer<CChar>) -> UnsafeRawPointer?

@_silgen_name("avio_find_protocol_name")
private func elixorAVIOFindProtocolName(_ url: UnsafePointer<CChar>) -> UnsafePointer<CChar>?


struct MPVVideoTrack: Identifiable, Equatable {
    let id: Int
    /// FFmpeg demuxer stream index exposed by MPV track-list/<n>/ff-index.
    /// This is the stable bridge needed to extract the matching embedded stream
    /// without assuming MPV track IDs equal FFmpeg stream indices.
    let ffIndex: Int?
    let type: String
    let title: String
    let language: String
    let codec: String
    let channels: String
    let selected: Bool

    var name: String {
        let parts = [language.uppercased(), title].filter { !$0.isEmpty }
        return parts.isEmpty ? "\(type.capitalized) Track \(id)" : parts.joined(separator: " — ")
    }

    var detail: String {
        [codec, channels].filter { !$0.isEmpty }.joined(separator: " • ")
    }
}

struct ElixorAudioPreferences: Codable, Equatable {
    var primaryLanguage = "en"
    var secondaryLanguage = "none"
    var preferSurround = false
    var preferLossless = false

    var mpvLanguageList: String {
        [primaryLanguage, secondaryLanguage]
            .filter { !$0.isEmpty && $0 != "none" }
            .joined(separator: ",")
    }
}

final class AudioPreferences: ObservableObject {
    static let shared = AudioPreferences()
    private let storageKey = "com.elixor.audio.preferences.v1"

    @Published var preferences: ElixorAudioPreferences {
        didSet { save() }
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let saved = try? JSONDecoder().decode(ElixorAudioPreferences.self, from: data) {
            preferences = saved
        } else {
            preferences = ElixorAudioPreferences()
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(preferences) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }
}

struct ElixorSubtitlePreferences: Codable, Equatable {
    var enabled = true
    var primaryLanguage = "en"
    var secondaryLanguage = "none"
    var preferFull = true
    var allowForcedFallback = true
}

final class MPVVideoController: ObservableObject {
    @Published var status = "Preparing MPV video engine..."
    @Published var error: String?
    @Published var position: Double = 0
    @Published var duration: Double = 0
    @Published var paused = false
    @Published var tracks: [MPVVideoTrack] = []
    @Published var selectedAudioID: Int?
    @Published var selectedSubtitleID: Int?
    @Published var logLines: [String] = []
    @Published private(set) var loadedFileCount = 0
    @Published private(set) var didReachEnd = false

    private var mpv: OpaquePointer?
    private weak var outputLayer: CAMetalLayer?
    private let eventQueue = DispatchQueue(label: "com.elixor.mpv.video.events", qos: .userInitiated)
    private var isStopping = false
    private var lastAudioPreferenceSignature = ""
    private var lastSubtitlePreferenceSignature = ""
    private var lastObservedAudioTrackID: Int?
    private var lastObservedSubtitleTrackID: Int?
    private var pendingAudioSwitch: (trackID: Int, startedAt: CFTimeInterval, reason: String)?
    private var pendingSubtitleSwitch: (trackID: Int?, startedAt: CFTimeInterval, reason: String)?
    private struct PendingSubtitleWarmSwitch {
        let trackID: Int
        let slot: String
        let requestedAt: CFTimeInterval
        var stableCacheSamples: Int
    }
    private var pendingSubtitleWarmSwitch: PendingSubtitleWarmSwitch?
    private var subtitleTelemetryUntil: CFTimeInterval = 0
    private var lastSubtitleTelemetryAt: CFTimeInterval = 0
    private var subtitleFrameProbeTimer: DispatchSourceTimer?
    private var subtitleFrameProbeStartedAt: CFTimeInterval = 0
    private var subtitleFrameProbeLastAt: CFTimeInterval = 0
    private var subtitleFrameProbeLastPosition: Double = .nan
    private var manualSubtitleOverrideForCurrentFile = false
    private var subtitleWarmStandbyConfiguredForCurrentFile = false
    private var subtitleRangeProbe: SubtitleRangeProbe?
    private var activeStreamURL: URL?
    private var pgsExtractionInProgress = false
    private var externalPGSByTrackID: [Int: URL] = [:]
    @Published private(set) var isSubtitleProbeRunning = false
    @Published private(set) var subtitleProbeReport = ""
    private var videoFitMode = false

    func start(url: URL, layer: CAMetalLayer) {
        guard mpv == nil else { return }
        isStopping = false
        didReachEnd = false
        activeStreamURL = url
        outputLayer = layer
        status = "Creating MPV engine..."
        error = nil
        log("Starting MPV video playback for \(url.host ?? "stream").")

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback, options: [])
            try session.setActive(true)
            log("AVAudioSession activated.")
        } catch {
            log("Audio session warning: \(error.localizedDescription)")
        }

        guard let context = mpv_create() else {
            fail("mpv_create returned nil.")
            return
        }
        mpv = context
        _ = mpv_request_log_messages(context, "info")

        let options: [(String, String)] = [
            ("config", "no"),
            ("terminal", "no"),
            ("vo", "gpu-next"),
            ("gpu-api", "vulkan"),
            ("gpu-context", "moltenvk"),
            // MoltenVK is Vulkan, where mpv's "auto" mode does not enable
            // swapchain colorspace hints. The EDR context supplies scRGB.
            ("target-colorspace-hint", "yes"),
            ("ao", "audiounit"),
            ("audio-channels", "auto"),
            ("hwdec", "auto-safe"),
            ("force-window", "yes"),
            ("keep-open", "yes"),
            ("idle", "yes"),
            ("osd-level", "0"),
            ("sub-auto", "fuzzy"),
            // Keep a second embedded subtitle stream selected but invisible. This
            // lets MPV switch between the active and standby tracks without
            // flushing and refetching the newly selected track's packets.
            ("secondary-sub-visibility", "no"),
            ("alang", AudioPreferences.shared.preferences.mpvLanguageList),
            ("embeddedfonts", "yes")
        ]

        for (name, value) in options {
            let result = mpv_set_option_string(context, name, value)
            guard result >= 0 else {
                fail("MPV option \(name)=\(value) failed: \(errorDescription(result))")
                return
            }
        }

        // Nuvio's iOS MoltenVK context receives the CAMetalLayer through mpv's wid option.
        var windowID = Int64(Int(bitPattern: Unmanaged.passUnretained(layer).toOpaque()))
        let windowResult = mpv_set_option(context, "wid", MPV_FORMAT_INT64, &windowID)
        guard windowResult >= 0 else {
            fail("Could not attach the Metal video surface: \(errorDescription(windowResult))")
            return
        }

        let initialized = mpv_initialize(context)
        guard initialized >= 0 else {
            fail("MPV initialization failed: \(errorDescription(initialized))")
            return
        }

        logLinkedFFmpegCapabilities()
        logBuildCapabilities(context)
        observe(context)
        mpv_set_wakeup_callback(
            context,
            { opaque in
                guard let opaque else { return }
                Unmanaged<MPVVideoController>.fromOpaque(opaque)
                    .takeUnretainedValue().scheduleDrain()
            },
            UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        )

        status = "MPV initialized. Loading video..."
        log("MPV initialized with gpu-next / Vulkan / MoltenVK.")
        log("Metal drawable size: \(Int(layer.drawableSize.width)) × \(Int(layer.drawableSize.height)).")

        applySubtitleSettings(SubtitlePreferences.shared.style)
        applyAudioPreferences(AudioPreferences.shared.preferences)

        let result = command(["loadfile", url.absoluteString, "replace"])
        guard result >= 0 else {
            fail("MPV loadfile failed: \(errorDescription(result))")
            return
        }
        log("MPV accepted the stream.")
        startSubtitleRangeProbe(for: url)
    }

    private func logLinkedFFmpegCapabilities() {
        let codecVersion = elixorAVCodecVersion()
        let formatVersion = elixorAVFormatVersion()
        let trueHDAvailable = "truehd".withCString {
            elixorAVCodecFindDecoderByName($0) != nil
        }
        let httpsProtocol = "https://example.com/".withCString {
            elixorAVIOFindProtocolName($0)
        }.map { String(cString: $0) } ?? "unavailable"

        log(
            "LINKED FFMPEG RUNTIME: libavcodec=\(codecVersion >> 16).\((codecVersion >> 8) & 0xff).\(codecVersion & 0xff) | " +
            "libavformat=\(formatVersion >> 16).\((formatVersion >> 8) & 0xff).\(formatVersion & 0xff)"
        )
        log("LINKED FFMPEG FEATURE CHECK: HTTPS=\(httpsProtocol) | TrueHD decoder=\(trueHDAvailable)")
    }

    private func logBuildCapabilities(_ context: OpaquePointer) {
        log("========== MPV BUILD CAPABILITIES ==========")

        if let protocols = getOSDString(context, "protocol-list") {
            let httpsAvailable = protocols.lowercased().contains("https")
            log("MPV PROTOCOL LIST: \(protocols)")
            log("MPV HTTPS PREFIX: \(httpsAvailable ? "PRESENT" : "MISSING")")
        } else {
            log("MPV PROTOCOL LIST: unavailable through libmpv.")
        }

        if let decoders = getOSDString(context, "decoder-list") {
            let normalized = decoders.lowercased()
            log("MPV DECODER LIST: \(decoders)")
            log(
                "MPV DECODER CHECK: TrueHD=\(normalized.contains("truehd")) | " +
                "AC3=\(normalized.contains("ac3")) | " +
                "EAC3=\(normalized.contains("eac3")) | " +
                "DTS=\(normalized.contains("dca"))"
            )
        } else {
            log("MPV DECODER LIST: unavailable through libmpv.")
        }

        log("========== END BUILD CAPABILITIES ==========")
    }

    private func observe(_ context: OpaquePointer) {
        let properties: [(String, mpv_format)] = [
            ("time-pos", MPV_FORMAT_DOUBLE),
            ("duration", MPV_FORMAT_DOUBLE),
            ("pause", MPV_FORMAT_FLAG),
            ("paused-for-cache", MPV_FORMAT_FLAG),
            ("cache-buffering-state", MPV_FORMAT_DOUBLE),
            ("cache-speed", MPV_FORMAT_INT64),
            ("demuxer-cache-duration", MPV_FORMAT_DOUBLE),
            ("demuxer-cache-time", MPV_FORMAT_DOUBLE),
            ("demuxer-cache-idle", MPV_FORMAT_FLAG),
            ("demuxer-via-network", MPV_FORMAT_FLAG),
            ("core-idle", MPV_FORMAT_FLAG),
            ("seeking", MPV_FORMAT_FLAG),
            ("decoder-frame-drop-count", MPV_FORMAT_INT64),
            ("frame-drop-count", MPV_FORMAT_INT64),
            ("vo-delayed-frame-count", MPV_FORMAT_INT64),
            // With keep-open=yes, MPV holds the final frame instead of
            // unloading the file, so END_FILE may not be emitted. Observe
            // eof-reached to detect the completed playback state directly.
            ("eof-reached", MPV_FORMAT_FLAG),
            ("track-list", MPV_FORMAT_NODE),
            ("video-codec", MPV_FORMAT_STRING),
            ("audio-codec-name", MPV_FORMAT_STRING),
            ("current-ao", MPV_FORMAT_STRING),
            ("current-vo", MPV_FORMAT_STRING)
        ]
        for (name, format) in properties {
            let result = mpv_observe_property(context, 0, name, format)
            if result < 0 { log("Observe \(name) failed: \(errorDescription(result))") }
        }
    }

    private func logColorPipelineSnapshot(_ context: OpaquePointer) {
        log("========== VIDEO COLOR PIPELINE ==========")
        let properties = [
            "video-params/primaries",
            "video-params/gamma",
            "video-params/sig-peak",
            "video-params/colormatrix",
            "video-params/format",
            "video-params/levels",
            "video-params/rotate",
            "video-params/colormatrix-input-range",
            "video-params/colormatrix-output-range",
            "video-out-params/primaries",
            "video-out-params/gamma",
            "video-out-params/colormatrix",
            "video-out-params/levels",
            "video-out-params/sig-peak",
            "video-out-params/colormatrix-input-range",
            "video-out-params/colormatrix-output-range",
            "video-out-params/pixelformat",
            "video-out-params/hw-pixelformat",
            "target-prim",
            "target-trc",
            "target-peak",
            "target-contrast",
            "icc-profile-auto",
            "icc-profile",
            "gpu-api",
            "gpu-context",
            "current-gpu-context",
            "current-vo",
            "hwdec-current",
            "display-fps",
            "tone-mapping",
            "target-colorspace-hint",
            "hdr-compute-peak"
        ]
        for name in properties {
            let value = getString(context, name) ?? "unavailable"
            log("COLOR PROPERTY: \(name)=\(value)")
        }
        log("========== END VIDEO COLOR PIPELINE ==========")
    }

    // Read-only diagnostics for the actual Core Animation / Metal presentation
    // surface. Do not change the layer's color configuration during diagnosis.
    private func logMetalOutputSnapshot(_ context: String) {
        log("========== METAL / DISPLAY OUTPUT [\(context)] ==========")
        guard let layer = outputLayer else {
            log("METAL OUTPUT: layer unavailable")
            log("========== END METAL / DISPLAY OUTPUT ==========")
            return
        }

        log("METAL LAYER: pixelFormat=\(layer.pixelFormat.rawValue) (\(layer.pixelFormat))")
        log("METAL LAYER: colorspace=\(String(describing: layer.colorspace?.name))")
        log("METAL LAYER: wantsExtendedDynamicRangeContent=\(layer.wantsExtendedDynamicRangeContent)")
        log("METAL LAYER: framebufferOnly=\(layer.framebufferOnly)")
        log("METAL LAYER: contentsScale=\(layer.contentsScale)")
        log("METAL LAYER: drawableSize=\(Int(layer.drawableSize.width))x\(Int(layer.drawableSize.height))")
        log("METAL LAYER: opaque=\(layer.isOpaque)")

        if let device = layer.device {
            log("METAL DEVICE: name=\(device.name)")
        } else {
            log("METAL DEVICE: unavailable")
        }

        let screen = (layer.delegate as? UIView)?.window?.screen ?? UIScreen.main
        log("DISPLAY: gamut=\(screen.traitCollection.displayGamut.rawValue)")
        log("DISPLAY: nativeBounds=\(Int(screen.nativeBounds.width))x\(Int(screen.nativeBounds.height))")
        log("DISPLAY: scale=\(screen.scale) maxFPS=\(screen.maximumFramesPerSecond)")
        if #available(iOS 16.0, *) {
            log("DISPLAY EDR: currentHeadroom=\(screen.currentEDRHeadroom)")
            log("DISPLAY EDR: potentialHeadroom=\(screen.potentialEDRHeadroom)")
        } else {
            log("DISPLAY EDR: unavailable (requires iOS 16+)")
        }
        log("========== END METAL / DISPLAY OUTPUT ==========")
    }

    private func scheduleDrain() {
        eventQueue.async { [weak self] in self?.drainEvents() }
    }

    private func drainEvents() {
        guard !isStopping, let context = mpv else { return }
        while !isStopping {
            guard let event = mpv_wait_event(context, 0) else { break }
            let id = event.pointee.event_id
            if id == MPV_EVENT_NONE { break }

            switch id {
            case MPV_EVENT_FILE_LOADED:
                log("EVENT: FILE_LOADED")
                lastAudioPreferenceSignature = ""
                lastObservedAudioTrackID = nil
                pendingAudioSwitch = nil
                lastSubtitlePreferenceSignature = ""
                lastObservedSubtitleTrackID = nil
                pendingSubtitleSwitch = nil
                pendingSubtitleWarmSwitch = nil
                subtitleFrameProbeTimer?.cancel()
                subtitleFrameProbeTimer = nil
                manualSubtitleOverrideForCurrentFile = false
                subtitleWarmStandbyConfiguredForCurrentFile = false
                log("SUBTITLE STATE RESET: new file loaded; automatic preferences re-enabled.")
                refresh(context)
                logColorPipelineSnapshot(context)
                logMetalOutputSnapshot("FILE_LOADED")
                DispatchQueue.main.async {
                    self.loadedFileCount += 1
                    self.status = "Video loaded."
                }
            case MPV_EVENT_PLAYBACK_RESTART:
                log("EVENT: PLAYBACK_RESTART")
                refresh(context)
                logColorPipelineSnapshot(context)
                logMetalOutputSnapshot("PLAYBACK_RESTART")
                logSubtitleRenderSnapshot("PLAYBACK_RESTART")
                DispatchQueue.main.async { self.status = "Playing with MPV." }
            case MPV_EVENT_PROPERTY_CHANGE:
                refresh(context)
            case MPV_EVENT_LOG_MESSAGE:
                if let data = event.pointee.data {
                    let message = UnsafePointer<mpv_event_log_message>(OpaquePointer(data)).pointee
                    if let prefix = message.prefix, let level = message.level, let text = message.text {
                        let line = "MPV [\(String(cString: prefix))] \(String(cString: level)): \(String(cString: text).trimmingCharacters(in: .whitespacesAndNewlines))"
                        log(line)
                    }
                }
            case MPV_EVENT_END_FILE:
                if let data = event.pointee.data {
                    let end = UnsafePointer<mpv_event_end_file>(OpaquePointer(data)).pointee
                    if end.reason == MPV_END_FILE_REASON_ERROR {
                        let message = errorDescription(end.error)
                        DispatchQueue.main.async { self.error = message; self.status = "Playback error." }
                        log("END_FILE ERROR: \(message)")
                    } else if end.reason == MPV_END_FILE_REASON_EOF {
                        log("EVENT: END_FILE reached natural EOF.")
                        DispatchQueue.main.async {
                            self.didReachEnd = true
                            self.status = "Episode finished."
                        }
                    } else {
                        log("EVENT: END_FILE reason=\(end.reason) (not natural EOF).")
                    }
                }
            case MPV_EVENT_SHUTDOWN:
                return
            default:
                break
            }
        }
    }

    private func refresh(_ context: OpaquePointer) {
        let time = getDouble(context, "time-pos")
        let length = getDouble(context, "duration")
        let isPaused = getFlag(context, "pause")
        let eofReached = getFlag(context, "eof-reached")
        logSubtitlePlaybackTelemetryIfNeeded(context, position: time, paused: isPaused)
        advancePendingSubtitleWarmSwitch(context)

        // The visible subtitle can live in either MPV subtitle slot. Keep the
        // other slot selected but hidden as a warm standby.
        let primarySubtitleID = getString(context, "sid").flatMap(Int.init)
        let secondarySubtitleID = getString(context, "secondary-sid").flatMap(Int.init)
        let primarySubtitleVisible = getFlag(context, "sub-visibility")
        let secondarySubtitleVisible = getFlag(context, "secondary-sub-visibility")
        let activeSubtitleID = primarySubtitleVisible
            ? primarySubtitleID
            : (secondarySubtitleVisible ? secondarySubtitleID : nil)

        let count = max(0, min(getInt(context, "track-list/count"), 100))
        var found: [MPVVideoTrack] = []
        if count > 0 {
            for index in 0..<count {
                let prefix = "track-list/\(index)"
                guard let type = getString(context, "\(prefix)/type") else { continue }
                guard type == "audio" || type == "sub" else { continue }
                let trackID = getInt(context, "\(prefix)/id")
                let trackSelected = type == "sub"
                    ? activeSubtitleID == trackID
                    : getFlag(context, "\(prefix)/selected")
                found.append(MPVVideoTrack(
                    id: trackID,
                    ffIndex: getString(context, "\(prefix)/ff-index").flatMap(Int.init),
                    type: type,
                    title: getString(context, "\(prefix)/title") ?? "",
                    language: getString(context, "\(prefix)/lang") ?? "",
                    codec: getString(context, "\(prefix)/codec") ?? "",
                    channels: getString(context, "\(prefix)/demux-channels") ?? "",
                    selected: trackSelected
                ))
            }
        }
        let audio = found.first(where: { $0.type == "audio" && $0.selected })?.id
        if let audio, audio != lastObservedAudioTrackID {
            let activeTrack = found.first(where: { $0.type == "audio" && $0.id == audio })
            if let pending = pendingAudioSwitch, pending.trackID == audio {
                let elapsed = max(0, (CACurrentMediaTime() - pending.startedAt) * 1000)
                log("AUDIO TRACK SWITCH CONFIRMED: track=\(audio), reason=\(pending.reason), codec=\(activeTrack?.codec ?? "unknown"), channels=\(activeTrack?.channels ?? "unknown"), elapsed_ms=\(String(format: "%.1f", elapsed))")
                pendingAudioSwitch = nil
            } else {
                log("AUDIO TRACK ACTIVE: track=\(audio), codec=\(activeTrack?.codec ?? "unknown"), channels=\(activeTrack?.channels ?? "unknown")")
            }
            lastObservedAudioTrackID = audio
        }
        let subtitle = found.first(where: { $0.type == "sub" && $0.selected })?.id
        if subtitle != lastObservedSubtitleTrackID {
            if let pending = pendingSubtitleSwitch, pending.trackID == subtitle {
                let elapsed = max(0, (CACurrentMediaTime() - pending.startedAt) * 1000)
                log("SUBTITLE TRACK SWITCH CONFIRMED: sid=\(subtitle.map(String.init) ?? "none"), reason=\(pending.reason), elapsed_ms=\(String(format: "%.1f", elapsed))")
                pendingSubtitleSwitch = nil
            }
            lastObservedSubtitleTrackID = subtitle
            if let subtitle, let activeTrack = found.first(where: { $0.type == "sub" && $0.id == subtitle }) {
                log("SUBTITLE TRACK ACTIVE: sid=\(subtitle), codec=\(activeTrack.codec), language=\(activeTrack.language), title=\(activeTrack.title.isEmpty ? "untitled" : activeTrack.title)")
            } else {
                log("SUBTITLE TRACK ACTIVE: none")
            }
            logSubtitleRenderSnapshot("TRACK_CHANGE")
        }
        let subtitleCandidates = found.filter { $0.type == "sub" }
        let subtitlePrefs = SubtitlePreferences.shared.preferences
        let subtitleTrackSignature = subtitleCandidates
            .map { String($0.id) + ":" + $0.language + ":" + $0.title }
            .joined(separator: ";")
        let subtitleSignature = [
            String(subtitlePrefs.enabled),
            subtitlePrefs.primaryLanguage,
            subtitlePrefs.secondaryLanguage,
            String(subtitlePrefs.preferFull),
            String(subtitlePrefs.allowForcedFallback),
            subtitleTrackSignature
        ].joined(separator: "|")
        if !subtitleCandidates.isEmpty && subtitleSignature != lastSubtitlePreferenceSignature {
            lastSubtitlePreferenceSignature = subtitleSignature
            if manualSubtitleOverrideForCurrentFile {
                log("AUTO SUBTITLE SELECTION SKIPPED: manual track choice is locked for this file.")
            } else {
                log("AUTO SUBTITLE EVALUATION: enabled=\(subtitlePrefs.enabled), primary=\(subtitlePrefs.primaryLanguage), secondary=\(subtitlePrefs.secondaryLanguage), preferFull=\(subtitlePrefs.preferFull), forcedFallback=\(subtitlePrefs.allowForcedFallback), current=\(subtitle.map(String.init) ?? "none"), candidates=\(subtitleCandidates.map { "\($0.id):\($0.language):\($0.title)" }.joined(separator: ","))")
                selectPreferredSubtitleTrack(subtitleCandidates, preferences: subtitlePrefs, currentID: subtitle)
            }
        } else if !subtitlePrefs.enabled && subtitle != nil && !manualSubtitleOverrideForCurrentFile {
            selectSubtitle(nil, source: "automatic-preferences")
        }
        if !subtitleWarmStandbyConfiguredForCurrentFile && !subtitleCandidates.isEmpty {
            configureSubtitleWarmStandby(subtitleCandidates, context: context)
        }
        let audioCandidates = found.filter { $0.type == "audio" }
        let preferences = AudioPreferences.shared.preferences
        let signature = preferences.mpvLanguageList + "|" +
            String(preferences.preferSurround) + "|" + String(preferences.preferLossless) + "|" +
            audioCandidates.map { "\($0.id):\($0.language):\($0.codec):\($0.channels)" }.joined(separator: ";")
        if !audioCandidates.isEmpty && signature != lastAudioPreferenceSignature {
            lastAudioPreferenceSignature = signature
            selectPreferredAudioTrack(audioCandidates, preferences: preferences, currentID: audio)
        }
        DispatchQueue.main.async {
            self.position = time.isFinite ? max(0, time) : 0
            self.duration = length.isFinite ? max(0, length) : 0
            self.paused = isPaused
            self.tracks = found
            self.selectedAudioID = audio
            self.selectedSubtitleID = subtitle
            if eofReached && !self.didReachEnd {
                self.didReachEnd = true
                self.status = "Episode finished."
                self.log("PROPERTY: eof-reached=true; natural playback completion detected.")
            }
        }
    }

    func load(url: URL) {
        guard mpv != nil else { return }
        activeStreamURL = url
        didReachEnd = false
        lastObservedAudioTrackID = nil
        pendingAudioSwitch = nil
        lastAudioPreferenceSignature = ""
        lastSubtitlePreferenceSignature = ""
        lastObservedSubtitleTrackID = nil
        pendingSubtitleSwitch = nil
        pendingSubtitleWarmSwitch = nil
        manualSubtitleOverrideForCurrentFile = false
        subtitleWarmStandbyConfiguredForCurrentFile = false
        error = nil
        status = "Loading selected source..."
        log("Loading replacement source: \(url.host ?? "stream").")
        let result = command(["loadfile", url.absoluteString, "replace"])
        if result < 0 {
            let message = errorDescription(result)
            DispatchQueue.main.async { self.error = message; self.status = "Playback error." }
            log("Source load failed: \(message)")
        } else {
            startSubtitleRangeProbe(for: url)
        }
    }

    private func startSubtitleRangeProbe(for url: URL) {
        subtitleRangeProbe?.cancel()
        log("SUBTITLE SOURCE PROBE: checking byte-range support with a one-byte request; response body will be cancelled at headers.")
        let probe = SubtitleRangeProbe(url: url) { [weak self] message in
            self?.log(message)
            self?.subtitleRangeProbe = nil
        }
        subtitleRangeProbe = probe
        probe.start()
    }

    func runSubtitleExtractionProbe() {
        guard let url = activeStreamURL, !isSubtitleProbeRunning else {
            log("SUBTITLE FFMPEG PROBE: skipped; no active source or probe already running.")
            return
        }
        isSubtitleProbeRunning = true
        subtitleProbeReport = "Probe running…"
        log("SUBTITLE FFMPEG PROBE: starting read-only benchmark for active source host=\(url.host ?? "stream"); hard limits are 8 MiB AVIO bytes and 12 seconds.")
        ElixorSubtitleExtractionProbe.run(url: url) { [weak self] report in
            guard let self else { return }
            self.isSubtitleProbeRunning = false
            self.subtitleProbeReport = report
            self.log(report)
        }
    }

    /// Experimental, opt-in test: extract a short PGS SUP sidecar from the
    /// currently selected embedded track, then ask MPV to load it as an
    /// external subtitle. The normal embedded selection path remains untouched.
    func runPGSSidecarPlaybackTest() {
        guard let url = activeStreamURL, let mpv,
              !pgsExtractionInProgress else {
            log("PGS SIDECAR TEST: skipped; no active source or extraction already running.")
            return
        }
        guard let selected = tracks.first(where: {
            $0.type == "sub" && $0.selected
        }), selected.codec.lowercased().contains("pgs"),
           let ffIndex = selected.ffIndex else {
            log("PGS SIDECAR TEST: select an embedded PGS subtitle first; FFmpeg stream index is unavailable.")
            return
        }

        pgsExtractionInProgress = true
        isSubtitleProbeRunning = true
        subtitleProbeReport = "Extracting PGS sidecar…"
        let position = getDouble(mpv, "time-pos")
        log("PGS SIDECAR TEST BEGIN: sid=\(selected.id), ff_index=\(ffIndex), position=\(String(format: "%.3f", position)); embedded selection is not being changed.")

        ElixorPGSSidecarExtractor.extract(
            url: url, streamIndex: ffIndex, position: position
        ) { [weak self] sidecar, report in
            guard let self else {
                if let sidecar { try? FileManager.default.removeItem(at: sidecar) }
                return
            }
            self.pgsExtractionInProgress = false
            self.isSubtitleProbeRunning = false
            self.subtitleProbeReport = report
            self.log(report)

            guard let sidecar else {
                self.log("PGS SIDECAR TEST STOPPED: extraction did not produce a validated complete window.")
                return
            }

            // Keep the file for this playback session. A subsequent test can
            // replace it; stop() cleans up all retained sidecars.
            if let old = self.externalPGSByTrackID.removeValue(forKey: selected.id) {
                try? FileManager.default.removeItem(at: old)
            }
            self.externalPGSByTrackID[selected.id] = sidecar
            let result = self.command(["sub-add", sidecar.path, "select", "Elixor PGS sidecar", selected.language])
            self.log("PGS SIDECAR MPV LOAD: result=\(self.errorDescription(result)); path=\(sidecar.lastPathComponent). Video demuxer/cache telemetry will determine whether this avoids the embedded-track flush.")
        }
    }

    func pause() {
        guard let mpv else { return }
        var value: Int32 = 1
        _ = mpv_set_property(mpv, "pause", MPV_FORMAT_FLAG, &value)
        paused = true
    }

    func togglePause() {
        guard let mpv else { return }
        let next = !paused
        var value: Int32 = next ? 1 : 0
        _ = mpv_set_property(mpv, "pause", MPV_FORMAT_FLAG, &value)
        paused = next
    }

    func cycleVideoFitMode() {
        videoFitMode.toggle()
        setStringProperty("panscan", videoFitMode ? "1" : "0")
        log("VIDEO FIT MODE: " + (videoFitMode ? "Fill" : "Fit"))
    }

    func seek(to seconds: Double) {
        _ = command(["seek", String(max(0, seconds)), "absolute+exact"])
    }

    func selectAudio(_ id: Int) {
        requestAudioTrack(id, reason: "manual")
    }

    private func requestAudioTrack(_ id: Int, reason: String) {
        guard let mpv else { return }
        if selectedAudioID == id {
            log("AUDIO TRACK SWITCH SKIPPED: track=\(id) is already selected.")
            return
        }
        pendingAudioSwitch = (trackID: id, startedAt: CACurrentMediaTime(), reason: reason)
        log("AUDIO TRACK SWITCH REQUESTED: track=\(id), reason=\(reason)")
        let result = mpv_set_property_string(mpv, "aid", String(id))
        if result < 0 {
            pendingAudioSwitch = nil
            log("AUDIO TRACK SWITCH FAILED: track=\(id), reason=\(reason), error=\(errorDescription(result))")
        }
    }

    func applyAudioPreferences(_ preferences: ElixorAudioPreferences) {
        guard mpv != nil else { return }
        lastAudioPreferenceSignature = ""
        if !preferences.mpvLanguageList.isEmpty {
            setStringProperty("alang", preferences.mpvLanguageList)
        }
        selectPreferredAudioTrack(
            tracks.filter { $0.type == "audio" },
            preferences: preferences,
            currentID: selectedAudioID
        )
        log("AUDIO PREFERENCES APPLIED: primary=\(preferences.primaryLanguage), secondary=\(preferences.secondaryLanguage), surround=\(preferences.preferSurround), lossless=\(preferences.preferLossless)")
    }

    private func selectPreferredAudioTrack(
        _ candidates: [MPVVideoTrack],
        preferences: ElixorAudioPreferences,
        currentID: Int?
    ) {
        guard !candidates.isEmpty else { return }
        let primary = normalizedLanguage(preferences.primaryLanguage)
        let secondary = normalizedLanguage(preferences.secondaryLanguage)
        let primaryMatches = candidates.filter { normalizedLanguage($0.language) == primary && primary != "none" }
        let secondaryMatches = candidates.filter { normalizedLanguage($0.language) == secondary && secondary != "none" }
        let preferredPool = !primaryMatches.isEmpty ? primaryMatches : (!secondaryMatches.isEmpty ? secondaryMatches : [])
        let pool = preferredPool.isEmpty
            ? (currentID.flatMap { id in candidates.first(where: { $0.id == id }) }.map { [$0] } ?? [candidates[0]])
            : preferredPool

        let selected = pool.max { lhs, rhs in
            audioPreferenceScore(lhs, preferences: preferences) < audioPreferenceScore(rhs, preferences: preferences)
        }
        guard let selected, selected.id != currentID else { return }
        requestAudioTrack(selected.id, reason: "automatic-preference")
        log("AUTO AUDIO SELECTION: track=\(selected.id), language=\(selected.language), codec=\(selected.codec), channels=\(selected.channels)")
    }

    private func normalizedLanguage(_ value: String) -> String {
        let code = value.lowercased().split(separator: "-").first.map(String.init) ?? value.lowercased()
        let aliases = [
            "eng": "en", "spa": "es", "fra": "fr", "fre": "fr", "deu": "de",
            "ger": "de", "jpn": "ja", "ita": "it", "por": "pt", "kor": "ko",
            "zho": "zh", "chi": "zh", "rus": "ru", "hin": "hi", "ara": "ar"
        ]
        return aliases[code] ?? code
    }

    private func audioPreferenceScore(_ track: MPVVideoTrack, preferences: ElixorAudioPreferences) -> Int {
        var score = 0
        let channels = track.channels.lowercased()
        let codec = track.codec.lowercased()
        if preferences.preferSurround &&
            ["5.1", "7.1", "6.1", "5.0", "7.0"].contains(where: { channels.contains($0) }) {
            score += 100
        }
        if preferences.preferLossless &&
            ["truehd", "dts-hd", "dts_hd", "flac", "alac", "pcm", "mlp"].contains(where: { codec.contains($0) }) {
            score += 50
        }
        return score
    }

    func applySubtitlePreferences(_ preferences: ElixorSubtitlePreferences) {
        lastSubtitlePreferenceSignature = ""
        manualSubtitleOverrideForCurrentFile = false
        log("SUBTITLE PREFERENCES REAPPLIED: automatic selection unlocked for current file.")
        guard mpv != nil else { return }
        if !preferences.enabled {
            selectSubtitle(nil, source: "automatic-preferences")
        } else {
            let candidates = tracks.filter { $0.type == "sub" }
            selectPreferredSubtitleTrack(candidates, preferences: preferences, currentID: selectedSubtitleID)
        }
        log("SUBTITLE PREFERENCES: enabled=\(preferences.enabled), primary=\(preferences.primaryLanguage), secondary=\(preferences.secondaryLanguage), full=\(preferences.preferFull), forcedFallback=\(preferences.allowForcedFallback)")
    }

    private func selectPreferredSubtitleTrack(
        _ candidates: [MPVVideoTrack],
        preferences: ElixorSubtitlePreferences,
        currentID: Int?
    ) {
        guard preferences.enabled else {
            if currentID != nil { selectSubtitle(nil, source: "automatic-preferences") }
            return
        }
        guard !candidates.isEmpty else { return }

        func languageCode(_ value: String) -> String {
            let text = value.lowercased()
            let aliases = [
                "english": "en", "eng": "en", "en": "en",
                "spanish": "es", "spa": "es", "es": "es",
                "french": "fr", "fra": "fr", "fre": "fr", "fr": "fr",
                "german": "de", "deu": "de", "ger": "de", "de": "de",
                "japanese": "ja", "jpn": "ja", "ja": "ja",
                "italian": "it", "ita": "it", "it": "it",
                "portuguese": "pt", "por": "pt", "pt": "pt",
                "korean": "ko", "kor": "ko", "ko": "ko",
                "chinese": "zh", "zho": "zh", "chi": "zh", "zh": "zh",
                "russian": "ru", "rus": "ru", "ru": "ru",
                "hindi": "hi", "hin": "hi", "hi": "hi",
                "arabic": "ar", "ara": "ar", "ar": "ar"
            ]
            let tokens = text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
            for token in tokens {
                if let code = aliases[token] { return code }
            }
            return ""
        }

        let primary = languageCode(preferences.primaryLanguage)
        let secondary = languageCode(preferences.secondaryLanguage)
        // Prefer an explicit language in the track title (for example "EN-full")
        // over conflicting or unreliable container language metadata.
        func matches(_ track: MPVVideoTrack, language: String) -> Bool {
            let titleLanguage = languageCode(track.title)
            let metadataLanguage = languageCode(track.language)
            return titleLanguage == language ||
                (titleLanguage.isEmpty && metadataLanguage == language)
        }
        let primaryTracks = candidates.filter { matches($0, language: primary) }
        let secondaryTracks = candidates.filter {
            secondary != "none" && matches($0, language: secondary)
        }
        let languageTracks = !primaryTracks.isEmpty ? primaryTracks : secondaryTracks

        guard !languageTracks.isEmpty else {
            if currentID != nil { selectSubtitle(nil, source: "automatic-preferences") }
            return
        }

        func rank(_ track: MPVVideoTrack) -> Int {
            let label = (track.title + " " + track.language).lowercased()
            let forced = label.contains("forced") || label.contains("signs") || label.contains("songs")
            let full = label.contains("full") || label.contains("complete")
            var score = 0
            if preferences.preferFull && full { score += 100 }
            if forced { score -= 50 }
            if !preferences.allowForcedFallback && forced { score -= 1000 }
            return score
        }

        let eligible = preferences.allowForcedFallback
            ? languageTracks
            : languageTracks.filter {
                let label = ($0.title + " " + $0.language).lowercased()
                return !(label.contains("forced") || label.contains("signs") || label.contains("songs"))
            }
        guard !eligible.isEmpty else {
            if currentID != nil { selectSubtitle(nil, source: "automatic-preferences") }
            return
        }
        let chosen = eligible.max { rank($0) < rank($1) } ?? eligible[0]
        if chosen.id != currentID {
            selectSubtitle(chosen.id, source: "automatic-preferences")
            log("AUTO SUBTITLE SELECTION: track=\(chosen.id), language=\(chosen.language), title=\(chosen.title)")
        }
    }

    func applySubtitleSettings(_ style: ElixorSubtitleStyle) {
        guard mpv != nil else { return }
        let properties: [(String, String)] = [
            ("sub-font-size", String(format: "%.1f", style.fontSize)),
            ("sub-pos", String(format: "%.1f", style.verticalPosition)),
            ("sub-color", style.textColor),
            ("sub-border-color", "#000000"),
            ("sub-border-size", String(format: "%.1f", style.outlineSize)),
            ("sub-delay", String(format: "%.2f", style.delay)),
            ("sub-fix-timing", style.autoSync ? "yes" : "no")
        ]
        for (name, value) in properties {
            setStringProperty(name, value)
        }
        log("SUBTITLE SETTINGS APPLIED: size=\(style.fontSize), position=\(style.verticalPosition), color=\(style.textColor), outline=\(style.outlineSize), delay=\(style.delay)s, autoSync=\(style.autoSync)")
    }

    func selectSubtitle(_ id: Int?, source: String = "manual-user") {
        guard let mpv else { return }
        let value = id.map(String.init) ?? "no"
        let currentPrimaryID = getString(mpv, "sid").flatMap(Int.init)
        let currentSecondaryID = getString(mpv, "secondary-sid").flatMap(Int.init)
        let primaryVisible = getFlag(mpv, "sub-visibility")
        let secondaryVisible = getFlag(mpv, "secondary-sub-visibility")
        let currentActiveID = primaryVisible
            ? currentPrimaryID
            : (secondaryVisible ? currentSecondaryID : nil)
        let started = CACurrentMediaTime()
        let requestedTrack = id.flatMap { requestedID in
            tracks.first(where: { $0.type == "sub" && $0.id == requestedID })
        }

        // Keep manual selection on MPV's known-good embedded-track path for now.
        // The experimental SUP sidecar loader is not yet proven to update MPV's
        // selected-track state reliably; do not intercept the user's tap until
        // the external-track lifecycle and selection confirmation are complete.

        if id == currentActiveID {
            log("SUBTITLE SELECT SKIPPED: sid=\(value) is already visible.")
            return
        }
        if source == "manual-user" {
            manualSubtitleOverrideForCurrentFile = true
            log("MANUAL SUBTITLE OVERRIDE: sid=\(value); automatic preference selection locked until next file or preference change.")
        }

        pendingSubtitleSwitch = (trackID: id, startedAt: started, reason: source)
        pendingSubtitleWarmSwitch = nil
        subtitleTelemetryUntil = started + 8.0
        lastSubtitleTelemetryAt = 0
        log("SUBTITLE SELECT BEGIN: sid=\(value), language=\(requestedTrack?.language ?? "unknown"), title=\(requestedTrack?.title ?? "unknown"), codec=\(requestedTrack?.codec ?? "unknown"), source=\(source), primary_slot=\(currentPrimaryID.map(String.init) ?? "none"), secondary_slot=\(currentSecondaryID.map(String.init) ?? "none"), visible_slot=\(primaryVisible ? "primary" : (secondaryVisible ? "secondary" : "off"))")
        log("SUBTITLE PLAYBACK TELEMETRY WINDOW: 8000ms; sampling cache, seek, A/V clock, and frame-drop state.")
        startSubtitleFrameTimelineProbe()

        var result: CInt = 0
        if let id {
            if id == currentPrimaryID {
                _ = mpv_set_property_string(mpv, "secondary-sub-visibility", "no")
                result = mpv_set_property_string(mpv, "sub-visibility", "yes")
                log("SUBTITLE WARM SWITCH: visible primary sid=\(id)")
            } else if id == currentSecondaryID {
                _ = mpv_set_property_string(mpv, "sub-visibility", "no")
                result = mpv_set_property_string(mpv, "secondary-sub-visibility", "yes")
                log("SUBTITLE WARM SWITCH: visible secondary sid=\(id)")
            } else {
                // Load into the hidden slot first. The currently visible track
                // remains visible until MPV confirms slot assignment and cache stability.
                let targetSlot: String
                if primaryVisible { targetSlot = "secondary" }
                else if secondaryVisible { targetSlot = "primary" }
                else if currentPrimaryID != nil { targetSlot = "secondary" }
                else { targetSlot = "primary" }

                let property = targetSlot == "secondary" ? "secondary-sid" : "sid"
                result = mpv_set_property_string(mpv, property, String(id))
                if result >= 0 {
                    pendingSubtitleWarmSwitch = PendingSubtitleWarmSwitch(
                        trackID: id, slot: targetSlot,
                        requestedAt: started, stableCacheSamples: 0
                    )
                    log("SUBTITLE WARM STANDBY STAGED: sid=\(id), language=\(requestedTrack?.language ?? "unknown"), slot=\(targetSlot), old_visible_slot=\(primaryVisible ? "primary" : (secondaryVisible ? "secondary" : "off")); visibility unchanged until MPV/cache readiness.")
                }
            }
        } else {
            pendingSubtitleWarmSwitch = nil
            _ = mpv_set_property_string(mpv, "sub-visibility", "no")
            result = mpv_set_property_string(mpv, "secondary-sub-visibility", "no")
            log("SUBTITLE VISIBILITY REQUESTED: off; both warm tracks retained.")
        }

        let elapsed = (CACurrentMediaTime() - started) * 1000
        if result < 0 {
            pendingSubtitleSwitch = nil
            pendingSubtitleWarmSwitch = nil
            log("SUBTITLE SELECT FAILED after \(String(format: "%.1f", elapsed)) ms: \(errorDescription(result))")
        } else {
            log("SUBTITLE SELECT RETURNED after \(String(format: "%.1f", elapsed)) ms; waiting for MPV selection/cache readiness.")
            logSubtitleRenderSnapshot("SELECT_RETURN")
        }
    }

    private func advancePendingSubtitleWarmSwitch(_ context: OpaquePointer) {
        guard var pending = pendingSubtitleWarmSwitch else { return }
        let now = CACurrentMediaTime()
        let elapsed = now - pending.requestedAt
        let slotProperty = pending.slot == "secondary" ? "secondary-sid" : "sid"
        let assignedID = getString(context, slotProperty).flatMap(Int.init)
        let trackCount = max(0, min(getInt(context, "track-list/count"), 100))
        var selectionOrder: String?
        if trackCount > 0 {
            for index in 0..<trackCount {
                let prefix = "track-list/\(index)"
                guard getString(context, "\(prefix)/type") == "sub",
                      getInt(context, "\(prefix)/id") == pending.trackID else { continue }
                selectionOrder = getString(context, "\(prefix)/main-selection")
                break
            }
        }
        let expectedOrder = pending.slot == "secondary" ? "1" : "0"
        let slotConfirmed = assignedID == pending.trackID &&
            (selectionOrder == nil || selectionOrder == expectedOrder)
        let viaNetwork = getFlag(context, "demuxer-via-network")
        let pausedForCache = getFlag(context, "paused-for-cache")
        let seeking = getFlag(context, "seeking")
        let coreIdle = getFlag(context, "core-idle")
        let cachePercent = getDouble(context, "cache-buffering-state")
        let cacheDuration = getDouble(context, "demuxer-cache-duration")
        let cacheReady = !viaNetwork || (cachePercent >= 99.0 && cacheDuration > 0.05)
        let ready = slotConfirmed && !pausedForCache && !seeking && !coreIdle && cacheReady

        if ready {
            pending.stableCacheSamples += 1
            pendingSubtitleWarmSwitch = pending
            if pending.stableCacheSamples >= 2 && elapsed >= 0.30 {
                let result: CInt
                if pending.slot == "secondary" {
                    _ = mpv_set_property_string(context, "sub-visibility", "no")
                    result = mpv_set_property_string(context, "secondary-sub-visibility", "yes")
                } else {
                    _ = mpv_set_property_string(context, "secondary-sub-visibility", "no")
                    result = mpv_set_property_string(context, "sub-visibility", "yes")
                }
                pendingSubtitleWarmSwitch = nil
                if result >= 0 {
                    log("SUBTITLE WARM STANDBY COMMITTED: sid=\(pending.trackID), slot=\(pending.slot), stable_cache_samples=\(pending.stableCacheSamples), ready_after_ms=\(String(format: "%.0f", elapsed * 1000)).")
                } else {
                    pendingSubtitleSwitch = nil
                    log("SUBTITLE WARM STANDBY COMMIT FAILED: sid=\(pending.trackID), error=\(errorDescription(result)); previous visibility was preserved where possible.")
                }
            }
        } else {
            if pending.stableCacheSamples > 0 { pending.stableCacheSamples = 0 }
            pendingSubtitleWarmSwitch = pending
            if elapsed < 0.25 || Int(elapsed * 4) != Int((elapsed - 0.20) * 4) {
                log("SUBTITLE WARM STANDBY WAITING: sid=\(pending.trackID), slot=\(pending.slot), assigned=\(assignedID.map(String.init) ?? "none"), main_selection=\(selectionOrder ?? "unavailable"), cache_pct=\(String(format: "%.1f", cachePercent)), cache_duration=\(String(format: "%.3f", cacheDuration)), paused_for_cache=\(pausedForCache), seeking=\(seeking), core_idle=\(coreIdle).")
            }
        }

        if elapsed > 8.0, pendingSubtitleWarmSwitch != nil {
            pendingSubtitleWarmSwitch = nil
            pendingSubtitleSwitch = nil
            log("SUBTITLE WARM STANDBY TIMEOUT: sid=\(pending.trackID) was not ready after 8000ms; keeping the previously visible subtitle.")
        }
    }

    private func configureSubtitleWarmStandby(
        _ candidates: [MPVVideoTrack],
        context: OpaquePointer
    ) {
        let primaryID = getString(context, "sid").flatMap(Int.init)
        let primaryTrack = primaryID.flatMap { id in candidates.first(where: { $0.id == id }) }
        let primaryLanguage = normalizedLanguage(primaryTrack?.language ?? SubtitlePreferences.shared.preferences.primaryLanguage)

        let bitmapTracks = candidates.filter {
            $0.id != primaryID && $0.codec.lowercased().contains("pgs")
        }
        let alternatives = bitmapTracks.isEmpty
            ? candidates.filter { $0.id != primaryID }
            : bitmapTracks
        guard let standby = alternatives.first(where: {
            normalizedLanguage($0.language) == primaryLanguage && primaryLanguage != "none"
        }) ?? alternatives.first else {
            subtitleWarmStandbyConfiguredForCurrentFile = true
            log("SUBTITLE WARM STANDBY: no alternate subtitle track available.")
            return
        }

        let result = mpv_set_property_string(context, "secondary-sid", String(standby.id))
        if result < 0 {
            log("SUBTITLE WARM STANDBY FAILED: sid=\(standby.id), error=\(errorDescription(result))")
            return
        }

        _ = mpv_set_property_string(context, "secondary-sub-visibility", "no")
        subtitleWarmStandbyConfiguredForCurrentFile = true
        log("SUBTITLE WARM STANDBY READY: primary=\(primaryID.map(String.init) ?? "none"), secondary=\(standby.id), codec=\(standby.codec), language=\(standby.language), visible=false")
    }


    // Independent event-queue sampler: MPV property-change events can become sparse
    // during a stall, so sampling only from refresh() can miss the interruption.
    private func startSubtitleFrameTimelineProbe() {
        eventQueue.async { [weak self] in
            guard let self, let context = self.mpv, !self.isStopping else { return }
            self.subtitleFrameProbeTimer?.cancel()
            let started = CACurrentMediaTime()
            self.subtitleFrameProbeStartedAt = started
            self.subtitleFrameProbeLastAt = started
            self.subtitleFrameProbeLastPosition = self.getDouble(context, "time-pos")
            let timer = DispatchSource.makeTimerSource(queue: self.eventQueue)
            self.subtitleFrameProbeTimer = timer
            timer.schedule(deadline: .now(), repeating: .milliseconds(100), leeway: .milliseconds(10))
            timer.setEventHandler { [weak self] in
                guard let self, let context = self.mpv, !self.isStopping else {
                    self?.subtitleFrameProbeTimer?.cancel()
                    self?.subtitleFrameProbeTimer = nil
                    return
                }
                let now = CACurrentMediaTime()
                let elapsed = now - self.subtitleFrameProbeStartedAt
                if elapsed > 8.0 {
                    self.subtitleFrameProbeTimer?.cancel()
                    self.subtitleFrameProbeTimer = nil
                    self.log("SUBTITLE FRAME TIMELINE END: duration_ms=8000")
                    return
                }
                let position = self.getDouble(context, "time-pos")
                let delta = self.subtitleFrameProbeLastPosition.isFinite && position.isFinite
                    ? (position - self.subtitleFrameProbeLastPosition) * 1000 : .nan
                let interval = (now - self.subtitleFrameProbeLastAt) * 1000
                self.subtitleFrameProbeLastAt = now
                self.subtitleFrameProbeLastPosition = position
                self.log("SUBTITLE FRAME TIMELINE: elapsed_ms=\(String(format: "%.0f", elapsed * 1000)), sample_interval_ms=\(String(format: "%.0f", interval)), time_pos=\(String(format: "%.3f", position)), position_delta_ms=\(String(format: "%.1f", delta)), pause=\(self.getFlag(context, "pause")), paused_for_cache=\(self.getFlag(context, "paused-for-cache")), seeking=\(self.getFlag(context, "seeking")), core_idle=\(self.getFlag(context, "core-idle")), sid=\(self.getString(context, "sid") ?? "none"), secondary_sid=\(self.getString(context, "secondary-sid") ?? "none"), sub_visible=\(self.getFlag(context, "sub-visibility")), secondary_visible=\(self.getFlag(context, "secondary-sub-visibility")), decoder_drops=\(self.getInt(context, "decoder-frame-drop-count")), vo_drops=\(self.getInt(context, "frame-drop-count")), vo_delayed=\(self.getInt(context, "vo-delayed-frame-count")), current_vo=\(self.getString(context, "current-vo") ?? "unknown"))")
            }
            timer.resume()
            self.log("SUBTITLE FRAME TIMELINE BEGIN: independent 100ms sampler started on MPV event queue.")
        }
    }

    // Sample the playback pipeline briefly after a subtitle change. Track selection
    // confirmation is not the same as the first video frame being presented again.
    // These read-only samples distinguish cache stalls, seeks, decoder drops, and VO delays.
    private func logSubtitlePlaybackTelemetryIfNeeded(
        _ context: OpaquePointer,
        position: Double,
        paused: Bool
    ) {
        let now = CACurrentMediaTime()
        guard now <= subtitleTelemetryUntil, now - lastSubtitleTelemetryAt >= 0.20 else { return }
        lastSubtitleTelemetryAt = now

        let elapsedMS = max(0, (now - (subtitleTelemetryUntil - 8.0)) * 1000)
        let audioPTS = getDouble(context, "audio-pts")
        let avSync = getDouble(context, "avsync")
        let cachePercent = getDouble(context, "cache-buffering-state")
        let pausedForCache = getFlag(context, "paused-for-cache")
        let cacheSpeed = getInt(context, "cache-speed")
        let cacheDuration = getDouble(context, "demuxer-cache-duration")
        let cacheTime = getDouble(context, "demuxer-cache-time")
        let cacheIdle = getFlag(context, "demuxer-cache-idle")
        let viaNetwork = getFlag(context, "demuxer-via-network")
        let coreIdle = getFlag(context, "core-idle")
        let seeking = getFlag(context, "seeking")
        let decoderDrops = getInt(context, "decoder-frame-drop-count")
        let outputDrops = getInt(context, "frame-drop-count")
        let delayedFrames = getInt(context, "vo-delayed-frame-count")

        log(
            "SUBTITLE PLAYBACK TELEMETRY: elapsed_ms=\(String(format: "%.0f", elapsedMS)), " +
            "time_pos=\(String(format: "%.3f", position)), audio_pts=\(String(format: "%.3f", audioPTS)), " +
            "pause=\(paused), core_idle=\(coreIdle), paused_for_cache=\(pausedForCache), cache_pct=\(String(format: "%.1f", cachePercent)), " +
            "cache_speed_Bps=\(cacheSpeed), cache_duration=\(String(format: "%.3f", cacheDuration)), cache_time=\(String(format: "%.3f", cacheTime)), " +
            "cache_idle=\(cacheIdle), via_network=\(viaNetwork), seeking=\(seeking), avsync=\(String(format: "%.3f", avSync)), " +
            "decoder_drops=\(decoderDrops), vo_drops=\(outputDrops), vo_delayed=\(delayedFrames)"
        )
    }

    private func logSubtitleRenderSnapshot(_ context: String) {
        guard let mpv else { return }
        log("========== SUBTITLE RENDER STATE [\(context)] ==========")
        for name in [
            "sid", "secondary-sid", "sub-visibility", "secondary-sub-visibility", "sub-text", "sub-start", "sub-end",
            "sub-delay", "sub-pos", "sub-scale", "sub-ass-override",
            "sub-use-margins", "sub-forced-only", "current-vo"
        ] {
            let value = getString(mpv, name) ?? "unavailable"
            log("SUBTITLE PROPERTY: \(name)=\(value)")
        }
        log("========== END SUBTITLE RENDER STATE ==========")
    }

    private func setStringProperty(_ name: String, _ value: String) {
        guard let mpv else { return }
        let result = mpv_set_property_string(mpv, name, value)
        if result < 0 { log("\(name) update failed: \(errorDescription(result))") }
    }

    private func command(_ arguments: [String]) -> CInt {
        guard let mpv else { return -1 }
        var pointers: [UnsafePointer<CChar>?] = arguments.map { UnsafePointer(strdup($0)) }
        pointers.append(nil)
        defer {
            for pointer in pointers {
                if let pointer { free(UnsafeMutablePointer(mutating: pointer)) }
            }
        }
        return pointers.withUnsafeMutableBufferPointer { mpv_command(mpv, $0.baseAddress) }
    }

    func stop() {
        guard mpv != nil else { return }
        subtitleRangeProbe?.cancel()
        subtitleRangeProbe = nil
        subtitleFrameProbeTimer?.cancel()
        subtitleFrameProbeTimer = nil
        for (_, sidecar) in externalPGSByTrackID {
            try? FileManager.default.removeItem(at: sidecar)
        }
        externalPGSByTrackID.removeAll()
        isStopping = true
        if let context = mpv {
            mpv_set_wakeup_callback(context, nil, nil)
            eventQueue.sync {}
            mpv = nil
            mpv_terminate_destroy(context)
        }
        DispatchQueue.main.async { self.status = "MPV stopped." }
        log("MPV engine stopped.")
    }

    private func getOSDString(_ context: OpaquePointer, _ name: String) -> String? {
        guard let pointer = mpv_get_property_osd_string(context, name) else { return nil }
        let value = String(cString: pointer)
        mpv_free(pointer)
        return value
    }

    private func getString(_ context: OpaquePointer, _ name: String) -> String? {
        guard let pointer = mpv_get_property_string(context, name) else { return nil }
        let value = String(cString: pointer)
        mpv_free(pointer)
        return value
    }

    private func getInt(_ context: OpaquePointer, _ name: String) -> Int {
        var value: Int64 = 0
        _ = mpv_get_property(context, name, MPV_FORMAT_INT64, &value)
        return Int(value)
    }

    private func getDouble(_ context: OpaquePointer, _ name: String) -> Double {
        var value = 0.0
        _ = mpv_get_property(context, name, MPV_FORMAT_DOUBLE, &value)
        return value
    }

    private func getFlag(_ context: OpaquePointer, _ name: String) -> Bool {
        var value: Int32 = 0
        _ = mpv_get_property(context, name, MPV_FORMAT_FLAG, &value)
        return value != 0
    }

    private func errorDescription(_ code: CInt) -> String {
        String(cString: mpv_error_string(code))
    }

    private func fail(_ message: String) {
        DispatchQueue.main.async { self.error = message; self.status = "MPV failed." }
        log("FATAL: \(message)")
        stop()
    }

    private func log(_ message: String) {
        let entry = "[\(Date().formatted(date: .omitted, time: .standard))] \(message)"
        DispatchQueue.main.async {
            self.logLines.append(entry)
            if self.logLines.count > 120 { self.logLines.removeFirst(self.logLines.count - 120) }
            ElixorDiagnostics.shared.log("MPV VIDEO TEST: \(message)")
        }
    }
}

final class MPVMetalSurfaceView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }
    var metalLayer: CAMetalLayer { layer as! CAMetalLayer }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        configureLayer()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        configureLayer()
    }

    private func configureLayer() {
        // MoltenVK owns the drawable format and framebuffer configuration.
        // Reapplying BGRA8 here from layoutSubviews can overwrite the
        // RGBA16Float/EDR format selected when the Vulkan surface is created.
        // Only maintain the device and drawable dimensions from SwiftUI.
        metalLayer.device = metalLayer.device ?? MTLCreateSystemDefaultDevice()
        metalLayer.contentsScale = UIScreen.main.scale
        metalLayer.drawableSize = CGSize(
            width: bounds.width * metalLayer.contentsScale,
            height: bounds.height * metalLayer.contentsScale
        )
    }
}

struct MPVMetalSurface: UIViewRepresentable {
    let url: URL
    let controller: MPVVideoController

    func makeUIView(context: Context) -> MPVMetalSurfaceView {
        let view = MPVMetalSurfaceView()
        view.backgroundColor = .black
        DispatchQueue.main.async {
            controller.start(url: url, layer: view.metalLayer)
        }
        return view
    }

    func updateUIView(_ uiView: MPVMetalSurfaceView, context: Context) {}

    static func dismantleUIView(_ uiView: MPVMetalSurfaceView, coordinator: ()) {
        // The owning screen stops the engine when it disappears.
    }
}

struct MPVVideoTestView: View {
    let url: URL
    let title: String

    @Environment(\.dismiss) private var dismiss
    @StateObject private var controller = MPVVideoController()
    @State private var showAudio = false
    @State private var showSubtitles = false
    @State private var scrubValue: Double = 0
    @State private var isScrubbing = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 0) {
                MPVMetalSurface(url: url, controller: controller)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .topLeading) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(title).font(.headline).lineLimit(1)
                            Text(controller.status).font(.caption).foregroundStyle(.white.opacity(0.7))
                            if let error = controller.error {
                                Text(error).font(.caption2).foregroundStyle(.red).textSelection(.enabled)
                            }
                        }
                        .padding(12)
                        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
                        .padding(12)
                    }
                controls
            }
        }
        .preferredColorScheme(.dark)
        .confirmationDialog("Audio Tracks", isPresented: $showAudio, titleVisibility: .visible) {
            ForEach(controller.tracks.filter { $0.type == "audio" }) { track in
                Button("\(track.name)\(track.detail.isEmpty ? "" : " — " + track.detail)\(track.id == controller.selectedAudioID ? " ✓" : "")") {
                    controller.selectAudio(track.id)
                }
            }
        }
        .confirmationDialog("Subtitles", isPresented: $showSubtitles, titleVisibility: .visible) {
            Button("Off") { controller.selectSubtitle(nil) }
            ForEach(controller.tracks.filter { $0.type == "sub" }) { track in
                Button("\(track.name)\(track.id == controller.selectedSubtitleID ? " ✓" : "")") {
                    controller.selectSubtitle(track.id)
                }
            }
        }
        .onDisappear { controller.stop() }
    }

    private var controls: some View {
        VStack(spacing: 12) {
            HStack {
                Button("Close") { dismiss() }
                Spacer()
                Button("Audio") { showAudio = true }
                Button("Subtitles") { showSubtitles = true }
            }
            Slider(
                value: Binding(
                    get: { isScrubbing ? scrubValue : controller.position },
                    set: { scrubValue = $0 }
                ),
                in: 0...max(controller.duration, 1),
                onEditingChanged: { editing in
                    isScrubbing = editing
                    if !editing { controller.seek(to: scrubValue) }
                }
            )
            HStack {
                Text(time(controller.position))
                Spacer()
                Text(time(controller.duration))
            }
            HStack(spacing: 32) {
                Button { controller.seek(to: max(0, controller.position - 10)) } label: {
                    Image(systemName: "gobackward.10").font(.title2)
                }
                Button { controller.togglePause() } label: {
                    Image(systemName: controller.paused ? "play.fill" : "pause.fill").font(.title)
                        .frame(width: 54, height: 54)
                        .background(.white.opacity(0.18), in: Circle())
                }
                Button { controller.seek(to: controller.position + 10) } label: {
                    Image(systemName: "goforward.10").font(.title2)
                }
            }
            Button {
                controller.runSubtitleExtractionProbe()
            } label: {
                Label(
                    controller.isSubtitleProbeRunning ? "Probing subtitle streams…" : "Run bounded subtitle probe",
                    systemImage: "waveform.path"
                )
                .font(.caption)
            }
            .disabled(controller.isSubtitleProbeRunning)
            Button {
                controller.runPGSSidecarPlaybackTest()
            } label: {
                Label("Test extracted PGS sidecar", systemImage: "captions.bubble")
                    .font(.caption)
            }
            .disabled(controller.isSubtitleProbeRunning)
            if !controller.logLines.isEmpty {
                Text(controller.logLines.suffix(3).joined(separator: "\n"))
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(3)
                    .textSelection(.enabled)
            }
        }
        .buttonStyle(.bordered)
        .padding(16)
        .background(Color.black)
    }

    private func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
