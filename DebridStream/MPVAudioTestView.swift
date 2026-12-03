
import SwiftUI
import Combine
import AVFoundation
import UIKit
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


private struct MPVAudioTrack: Identifiable, Equatable {
    let id: Int
    let title: String
    let language: String
    let codec: String
    let decoder: String
    let channels: String
    let channelCount: Int
    let isSelected: Bool

    var displayName: String {
        var parts: [String] = []
        if !language.isEmpty { parts.append(language.uppercased()) }
        if !title.isEmpty { parts.append(title) }
        return parts.isEmpty ? "Audio Track \(id)" : parts.joined(separator: " — ")
    }

    var detail: String {
        [codec, channels, channelCount > 0 ? "\(channelCount) channels" : "", decoder]
            .filter { !$0.isEmpty }
            .joined(separator: " • ")
    }
}

private final class MPVAudioTestController: ObservableObject {

    @Published var tracks: [MPVAudioTrack] = []
    @Published var status = "Preparing MPV audio engine..."
    @Published var outputDetails = "Waiting for audio output..."
    @Published var selectedTrackID: Int?
    @Published var isReady = false
    @Published var errorMessage: String?
    @Published var eventLog: [String] = []

    private var mpv: OpaquePointer?
    private let eventQueue = DispatchQueue(
        label: "com.elixor.mpv.audio.events",
        qos: .userInitiated
    )

    private var isStopping = false
    private var hasLoggedOutput = false
    private var lastTrackSignature = ""

    func start(url: URL) {
        stop()

        isStopping = false
        tracks = []
        selectedTrackID = nil
        errorMessage = nil
        eventLog = []
        status = "Creating MPV engine..."
        outputDetails = "Waiting for audio output..."
        isReady = false
        hasLoggedOutput = false
        lastTrackSignature = ""

        log("Starting isolated MPV audio test.")
        log("URL scheme: \(url.scheme ?? "unknown")")
        log("URL host: \(url.host ?? "unknown")")

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback, options: [])
            try session.setActive(true)
            log("AVAudioSession activated.")
            log("Audio route: \(session.currentRoute.outputs.map { $0.portType.rawValue }.joined(separator: ", "))")
        } catch {
            log("Audio session warning: \(error.localizedDescription)")
        }

        guard let context = mpv_create() else {
            fail("mpv_create returned nil.")
            return
        }

        mpv = context
        log("MPV engine created.")

        let logResult = mpv_request_log_messages(context, "debug")
        log("MPV logging request: \(errorDescription(logResult))")

        let options: [(String, String)] = [
            ("config", "no"),
            ("terminal", "no"),
            ("vo", "null"),
            ("ao", "audiounit"),
            ("audio-channels", "auto"),
            ("audio-fallback-to-null", "no"),
            ("hwdec", "no"),
            ("idle", "yes"),
            ("keep-open", "yes")
        ]

        for (name, value) in options {
            let result = mpv_set_option_string(context, name, value)
            if result < 0 {
                log("OPTION ERROR: \(name)=\(value): \(errorDescription(result))")
            } else {
                log("Option accepted: \(name)=\(value)")
            }
        }

        status = "Initializing MPV..."
        let initializeResult = mpv_initialize(context)

        guard initializeResult >= 0 else {
            fail("MPV initialization failed: \(errorDescription(initializeResult))")
            return
        }

        log("MPV initialization successful.")
        logLinkedFFmpegCapabilities()
        logBuildCapabilities(context)
        observeProperties(context)

        mpv_set_wakeup_callback(
            context,
            { callbackContext in
                guard let callbackContext else { return }
                let controller = Unmanaged<MPVAudioTestController>
                    .fromOpaque(callbackContext)
                    .takeUnretainedValue()
                controller.scheduleEventDrain()
            },
            UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        )

        log("MPV event callback registered.")

        let videoResult = mpv_set_property_string(context, "vid", "no")
        log("Video disabled for audio-only test: \(errorDescription(videoResult))")

        status = "Sending stream to MPV..."
        log("Loading stream with MPV loadfile command.")

        let loadResult = runCommand(["loadfile", url.absoluteString, "replace"])

        guard loadResult >= 0 else {
            fail("MPV loadfile failed: \(errorDescription(loadResult))")
            return
        }

        isReady = true
        status = "MPV accepted the stream. Waiting for file-loaded event..."
        log("Load command accepted: \(errorDescription(loadResult))")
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
            let normalized = protocols.lowercased()
            let httpsAvailable = normalized.contains("https")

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

    private func observeProperties(_ context: OpaquePointer) {
        let properties: [(String, mpv_format)] = [
            ("track-list", MPV_FORMAT_NODE),
            ("aid", MPV_FORMAT_INT64),
            ("current-ao", MPV_FORMAT_STRING),
            ("audio-codec-name", MPV_FORMAT_STRING),
            ("audio-out-params", MPV_FORMAT_NODE),
            ("audio-params", MPV_FORMAT_NODE),
            ("time-pos", MPV_FORMAT_DOUBLE),
            ("pause", MPV_FORMAT_FLAG),
            ("core-idle", MPV_FORMAT_FLAG),
            ("eof-reached", MPV_FORMAT_FLAG)
        ]

        for (name, format) in properties {
            let result = mpv_observe_property(context, 0, name, format)
            if result < 0 {
                log("PROPERTY OBSERVE ERROR: \(name): \(errorDescription(result))")
            } else {
                log("Observing MPV property: \(name)")
            }
        }
    }

    private func scheduleEventDrain() {
        eventQueue.async { [weak self] in
            self?.drainEvents()
        }
    }

    private func drainEvents() {
        guard !isStopping, let context = mpv else { return }

        while !isStopping {
            guard let event = mpv_wait_event(context, 0) else { break }
            let eventID = event.pointee.event_id
            if eventID == MPV_EVENT_NONE { break }

            switch eventID {
            case MPV_EVENT_FILE_LOADED:
                log("EVENT: MPV_EVENT_FILE_LOADED")
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.status = "File loaded. Detecting audio tracks..."
                    self.log("MPV successfully loaded the media file.")
                }
                refreshSnapshot(context)

            case MPV_EVENT_PLAYBACK_RESTART:
                log("EVENT: MPV_EVENT_PLAYBACK_RESTART")
                refreshSnapshot(context)
                DispatchQueue.main.async { [weak self] in
                    self?.status = "MPV playback started."
                }

            case MPV_EVENT_PROPERTY_CHANGE:
                if let data = event.pointee.data {
                    let property = data.assumingMemoryBound(to: mpv_event_property.self)
                    if let name = property.pointee.name {
                        log("PROPERTY CHANGED: \(String(cString: name))")
                    }
                }
                refreshSnapshot(context)

            case MPV_EVENT_END_FILE:
                log("EVENT: MPV_EVENT_END_FILE")
                if let data = event.pointee.data {
                    let endFile = UnsafePointer<mpv_event_end_file>(
                        OpaquePointer(data)
                    ).pointee

                    if endFile.reason == MPV_END_FILE_REASON_ERROR {
                        let message = errorDescription(endFile.error)
                        log("MPV END FILE ERROR: \(message)")
                        DispatchQueue.main.async { [weak self] in
                            self?.errorMessage = message
                            self?.status = "MPV encountered a playback error."
                        }
                    } else {
                        log("MPV ended file. Reason: \(endFile.reason.rawValue)")
                    }
                }

            case MPV_EVENT_LOG_MESSAGE:
                if let data = event.pointee.data {
                    let message = UnsafePointer<mpv_event_log_message>(
                        OpaquePointer(data)
                    ).pointee

                    if let prefix = message.prefix,
                       let level = message.level,
                       let text = message.text {
                        let prefixText = String(cString: prefix)
                        let levelText = String(cString: level)
                        let messageText = String(cString: text)
                            .trimmingCharacters(in: .whitespacesAndNewlines)

                        log("MPV [\(prefixText)] \(levelText): \(messageText)")

                        if levelText == "error" || levelText == "fatal" {
                            DispatchQueue.main.async { [weak self] in
                                self?.errorMessage = messageText
                            }
                        }
                    }
                }

            case MPV_EVENT_SHUTDOWN:
                log("EVENT: MPV_EVENT_SHUTDOWN")
                return

            default:
                log("MPV EVENT ID: \(eventID.rawValue)")
            }
        }
    }

    private func refreshSnapshot(_ context: OpaquePointer) {
        guard !isStopping else { return }

        let count = max(0, min(getInt(context, "track-list/count"), 100))
        var updatedTracks: [MPVAudioTrack] = []

        if count > 0 {
            for index in 0..<count {
                let prefix = "track-list/\(index)"
                guard getString(context, "\(prefix)/type") == "audio" else {
                    continue
                }

                updatedTracks.append(
                    MPVAudioTrack(
                        id: getInt(context, "\(prefix)/id"),
                        title: getString(context, "\(prefix)/title") ?? "",
                        language: getString(context, "\(prefix)/lang") ?? "",
                        codec: getString(context, "\(prefix)/codec") ?? "",
                        decoder: getString(context, "\(prefix)/decoder-desc") ?? "",
                        channels: getString(context, "\(prefix)/demux-channels") ?? "",
                        channelCount: getInt(context, "\(prefix)/demux-channel-count"),
                        isSelected: getFlag(context, "\(prefix)/selected")
                    )
                )
            }
        }

        let signature = updatedTracks.map {
            "\($0.id)|\($0.codec)|\($0.channels)|\($0.isSelected)"
        }.joined(separator: ";")

        let ao = getString(context, "current-ao") ?? "Waiting"
        let codec = getString(context, "audio-codec-name") ?? "Waiting"

        let outputChannels =
            getString(context, "audio-out-params/hr-channels")
            ?? getString(context, "audio-params/hr-channels")
            ?? "Waiting"

        let channelCount = getInt(context, "audio-out-params/channel-count")
        let sampleRate = getInt(context, "audio-out-params/samplerate")
        let position = getDouble(context, "time-pos")
        let paused = getFlag(context, "pause")
        let idle = getFlag(context, "core-idle")

        let details = """
        Audio Output: \(ao)
        Codec: \(codec)
        Output Channels: \(outputChannels)
        Channel Count: \(channelCount)
        Sample Rate: \(sampleRate) Hz
        Playback Position: \(String(format: "%.2f", position)) sec
        Paused: \(paused)
        Core Idle: \(idle)
        """

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }

            if signature != self.lastTrackSignature {
                self.lastTrackSignature = signature
                self.tracks = updatedTracks
                self.log("TRACK SCAN: Found \(updatedTracks.count) audio tracks.")

                for track in updatedTracks {
                    self.log(
                        "TRACK \(track.id): \(track.displayName) | \(track.detail) | Selected: \(track.isSelected)"
                    )
                }
            }

            if let selected = updatedTracks.first(where: { $0.isSelected }) {
                self.selectedTrackID = selected.id
            }

            self.outputDetails = details

            if !updatedTracks.isEmpty {
                self.status = "Found \(updatedTracks.count) audio tracks."
            }

            if ao != "Waiting" && !self.hasLoggedOutput {
                self.hasLoggedOutput = true
                self.log(
                    "AUDIO OUTPUT ACTIVE: \(details.replacingOccurrences(of: "\n", with: " | "))"
                )
            }
        }
    }

    func selectTrack(_ track: MPVAudioTrack) {
        guard let context = mpv, !isStopping else { return }

        log("REQUESTING AUDIO TRACK \(track.id): \(track.displayName)")

        let result = mpv_set_property_string(context, "aid", String(track.id))

        guard result >= 0 else {
            log("TRACK SELECTION FAILED: \(errorDescription(result))")
            return
        }

        status = "Requested track \(track.id). Verifying selection..."
        log("MPV accepted track selection request.")
        scheduleEventDrain()
    }

    func stop() {
        guard !isStopping || mpv != nil else { return }
        isStopping = true

        if let context = mpv {
            mpv_set_wakeup_callback(context, nil, nil)

            eventQueue.sync {
                // Wait for pending event processing to finish.
            }

            mpv = nil
            mpv_terminate_destroy(context)
            log("MPV engine stopped.")
        }

        isReady = false
    }

    private func runCommand(_ arguments: [String]) -> CInt {
        guard let context = mpv else { return -1 }

        var pointers: [UnsafePointer<CChar>?] = arguments.map {
            UnsafePointer(strdup($0))
        }
        pointers.append(nil)

        defer {
            for pointer in pointers {
                if let pointer {
                    free(UnsafeMutablePointer(mutating: pointer))
                }
            }
        }

        return pointers.withUnsafeMutableBufferPointer { buffer in
            mpv_command(context, buffer.baseAddress)
        }
    }

    private func getOSDString(_ context: OpaquePointer, _ name: String) -> String? {
        guard let pointer = mpv_get_property_osd_string(context, name) else {
            return nil
        }

        let value = String(cString: pointer)
        mpv_free(pointer)
        return value
    }

    private func getString(_ context: OpaquePointer, _ name: String) -> String? {
        guard let pointer = mpv_get_property_string(context, name) else {
            return nil
        }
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
        var value: Double = 0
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
        errorMessage = message
        status = "MPV test failed."
        log("FATAL: \(message)")
        stop()
    }

    private func log(_ message: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        let entry = "[\(formatter.string(from: Date()))] \(message)"

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }

            self.eventLog.append(entry)
            if self.eventLog.count > 100 {
                self.eventLog.removeFirst(self.eventLog.count - 100)
            }

            ElixorDiagnostics.shared.log("MPV AUDIO TEST: \(message)")
        }
    }
}

struct MPVAudioTestView: View {

    let url: URL
    let title: String

    @Environment(\.dismiss) private var dismiss
    @StateObject private var controller = MPVAudioTestController()
    @State private var copyStatus = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    outputCard
                    trackSection
                    diagnosticLogCard
                    diagnosticNote
                }
                .padding(18)
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("MPV Audio Test")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .foregroundStyle(.white)
                }
            }
            .toolbarBackground(.black, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
        }
        .preferredColorScheme(.dark)
        .onAppear {
            controller.start(url: url)
        }
        .onDisappear {
            controller.stop()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(.white)

            Text(controller.status)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.75))

            Text("Isolated MPV audio test. VLC remains separate.")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.45))

            if let error = controller.errorMessage {
                Text(error)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.white.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var outputCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Audio Output Information", systemImage: "hifispeaker")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)

            Text(controller.outputDetails)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.white.opacity(0.85))
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .padding(16)
        .background(Color.white.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var trackSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Available Audio Tracks")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)

                Spacer()

                Text("\(controller.tracks.count)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
            }

            if controller.tracks.isEmpty {
                HStack(spacing: 10) {
                    ProgressView().tint(.white)

                    Text("Waiting for MPV to detect audio tracks...")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.65))
                }
                .padding(14)
            } else {
                ForEach(controller.tracks) { track in
                    trackRow(track)
                }
            }
        }
    }

    private func trackRow(_ track: MPVAudioTrack) -> some View {
        Button {
            controller.selectTrack(track)
        } label: {
            HStack(spacing: 12) {
                Image(
                    systemName: controller.selectedTrackID == track.id
                        ? "checkmark.circle.fill"
                        : "circle"
                )
                .font(.system(size: 21))
                .foregroundStyle(
                    controller.selectedTrackID == track.id
                        ? Color.green
                        : Color.white.opacity(0.4)
                )

                VStack(alignment: .leading, spacing: 5) {
                    Text(track.displayName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if !track.detail.isEmpty {
                        Text(track.detail)
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.6))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    Text("MPV Track ID: \(track.id)")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.4))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if controller.selectedTrackID == track.id {
                    Text("SELECTED")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.green)
                }
            }
            .padding(13)
            .background(Color.white.opacity(0.07))
            .clipShape(RoundedRectangle(cornerRadius: 11))
        }
        .buttonStyle(.plain)
    }

    private var diagnosticLogCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("MPV Event Log", systemImage: "terminal")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)

                Spacer()

                Text("\(controller.eventLog.count) entries")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.45))
            }

            HStack(spacing: 10) {
                Button {
                    copyMPVLogs()
                } label: {
                    Label("Copy MPV Logs", systemImage: "doc.on.doc")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.blue)

                Button {
                    copyFullDiagnostics()
                } label: {
                    Label("Copy Full Diagnostics", systemImage: "doc.text")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.white)
            }
            .font(.system(size: 11, weight: .semibold))

            if !copyStatus.isEmpty {
                Text(copyStatus)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.green)
            }

            if controller.eventLog.isEmpty {
                Text("Waiting for MPV events...")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.5))
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(
                        Array(controller.eventLog.suffix(35).enumerated()),
                        id: \.offset
                    ) { _, entry in
                        Text(entry)
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.75))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .padding(14)
        .background(Color.white.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var diagnosticNote: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label("Testing Notes", systemImage: "info.circle")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)

            Text("This test checks MPV's compiled protocols and audio decoders before testing playback. If the stream loads, try English TrueHD 7.1, then English AC-3. Listen for 15–20 seconds on each.")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.65))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.blue.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func copyMPVLogs() {
        let contents = controller.eventLog.joined(separator: "\n")

        guard !contents.isEmpty else {
            copyStatus = "No MPV log entries to copy yet."
            return
        }

        UIPasteboard.general.string = contents
        copyStatus = "Complete MPV event log copied."
    }

    private func copyFullDiagnostics() {
        let trackDetails: String

        if controller.tracks.isEmpty {
            trackDetails = "No audio tracks detected."
        } else {
            trackDetails = controller.tracks.map { track in
                """
                Track ID: \(track.id)
                Name: \(track.displayName)
                Codec: \(track.codec)
                Decoder: \(track.decoder)
                Channels: \(track.channels)
                Channel Count: \(track.channelCount)
                Selected: \(track.isSelected)
                """
            }
            .joined(separator: "\n\n")
        }

        let logs = controller.eventLog.joined(separator: "\n")

        let report = """
        ELIXOR MPV AUDIO DIAGNOSTICS
        Generated: \(Date().formatted(date: .abbreviated, time: .standard))
        Title: \(title)
        Device: iPhone
        ----------------------------------------

        STATUS
        \(controller.status)

        ERROR
        \(controller.errorMessage ?? "None reported")

        AUDIO OUTPUT
        \(controller.outputDetails)

        SELECTED TRACK ID
        \(controller.selectedTrackID.map(String.init) ?? "None")

        AVAILABLE AUDIO TRACKS
        \(trackDetails)

        ----------------------------------------
        COMPLETE MPV EVENT LOG
        \(logs.isEmpty ? "No MPV log entries." : logs)
        """

        UIPasteboard.general.string = report
        copyStatus = "Full diagnostics copied."
    }
}
