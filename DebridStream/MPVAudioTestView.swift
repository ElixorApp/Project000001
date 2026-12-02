
import SwiftUI
import Combine
import AVFoundation
import Libmpv
import Darwin

private struct MPVAudioTrack: Identifiable, Equatable {
    let id: Int
    let title: String
    let language: String
    let codec: String
    let decoder: String
    let channels: String
    let isSelected: Bool

    var displayName: String {
        var parts: [String] = []

        if !language.isEmpty {
            parts.append(language.uppercased())
        }

        if !title.isEmpty {
            parts.append(title)
        }

        return parts.isEmpty
            ? "Audio Track \(id)"
            : parts.joined(separator: " — ")
    }

    var detail: String {
        [
            codec,
            channels,
            decoder
        ]
        .filter { !$0.isEmpty }
        .joined(separator: " • ")
    }
}

@MainActor
private final class MPVAudioTestController: ObservableObject {
    @Published var tracks: [MPVAudioTrack] = []
    @Published var status = "Preparing MPV audio engine..."
    @Published var outputDetails = "Waiting for audio output..."
    @Published var selectedTrackID: Int?
    @Published var isReady = false
    @Published var errorMessage: String?

    private var mpv: OpaquePointer?
    private var monitorTask: Task<Void, Never>?
    private var hasLoggedOutput = false

    func start(url: URL) {
        stop()

        status = "Initializing MPV..."
        errorMessage = nil
        tracks = []
        selectedTrackID = nil
        outputDetails = "Waiting for audio output..."
        isReady = false
        hasLoggedOutput = false

        do {
            let session = AVAudioSession.sharedInstance()

            try session.setCategory(
                .playback,
                mode: .moviePlayback,
                options: []
            )

            try session.setActive(true)
        } catch {
            ElixorDiagnostics.shared.log(
                "MPV AUDIO TEST: Audio session setup warning: \(error.localizedDescription)"
            )
        }

        guard let context = mpv_create() else {
            fail("MPV could not create its playback engine.")
            return
        }

        mpv = context

        let options: [(String, String)] = [
            ("vo", "null"),
            ("ao", "audiounit"),
            ("audio-channels", "auto"),
            ("audio-fallback-to-null", "no"),
            ("hwdec", "no"),
            ("terminal", "no"),
            ("config", "no"),
            ("osc", "no"),
            ("idle", "yes")
        ]

        for (name, value) in options {
            let result = mpv_set_option_string(
                context,
                name,
                value
            )

            if result < 0 {
                ElixorDiagnostics.shared.log(
                    "MPV AUDIO TEST: Option warning \(name): \(errorDescription(result))"
                )
            }
        }

        let initializeResult = mpv_initialize(context)

        guard initializeResult >= 0 else {
            fail(
                "MPV initialization failed: \(errorDescription(initializeResult))"
            )
            return
        }

        _ = mpv_set_property_string(
            context,
            "vid",
            "no"
        )

        ElixorDiagnostics.shared.log(
            "MPV AUDIO TEST: Starting audio-only playback: \(url.absoluteString)"
        )

        let loadResult = runCommand([
            "loadfile",
            url.absoluteString,
            "replace"
        ])

        guard loadResult >= 0 else {
            fail(
                "MPV could not load this stream: \(errorDescription(loadResult))"
            )
            return
        }

        isReady = true
        status = "MPV is loading the stream..."

        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else {
                    return
                }

                self.refreshTrackInformation()

                try? await Task.sleep(
                    nanoseconds: 500_000_000
                )
            }
        }
    }

    func stop() {
        monitorTask?.cancel()
        monitorTask = nil

        if let context = mpv {
            mpv_terminate_destroy(context)
            mpv = nil
        }

        isReady = false
    }

    func selectTrack(_ track: MPVAudioTrack) {
        guard let context = mpv else {
            return
        }

        let result = mpv_set_property_string(
            context,
            "aid",
            String(track.id)
        )

        if result < 0 {
            ElixorDiagnostics.shared.log(
                "MPV AUDIO TEST: Failed selecting track \(track.id): \(errorDescription(result))"
            )
            return
        }

        selectedTrackID = track.id

        ElixorDiagnostics.shared.log(
            "MPV AUDIO TEST: Requested track \(track.id): \(track.displayName) | \(track.detail)"
        )

        status = "Switching audio track..."

        Task { [weak self] in
            try? await Task.sleep(
                nanoseconds: 1_000_000_000
            )

            guard let self else {
                return
            }

            self.refreshTrackInformation()
            self.refreshOutputInformation()
        }
    }

    private func refreshTrackInformation() {
        guard mpv != nil else {
            return
        }

        let count = max(
            0,
            min(getInt("track-list/count"), 100)
        )

        var updatedTracks: [MPVAudioTrack] = []

        for index in 0..<count {
            let prefix = "track-list/\(index)"

            guard getString("\(prefix)/type") == "audio" else {
                continue
            }

            let trackID = getInt("\(prefix)/id")

            let title = getString("\(prefix)/title") ?? ""
            let language = getString("\(prefix)/lang") ?? ""
            let codec = getString("\(prefix)/codec") ?? ""
            let decoder = getString("\(prefix)/decoder-desc") ?? ""
            let channels = getString("\(prefix)/demux-channels") ?? ""

            let selected = getFlag("\(prefix)/selected")

            let track = MPVAudioTrack(
                id: trackID,
                title: title,
                language: language,
                codec: codec,
                decoder: decoder,
                channels: channels,
                isSelected: selected
            )

            updatedTracks.append(track)

            if selected {
                selectedTrackID = trackID
            }
        }

        if updatedTracks != tracks {
            tracks = updatedTracks
        }

        if !tracks.isEmpty {
            status = "Found \(tracks.count) audio tracks."
        }

        refreshOutputInformation()
    }

    private func refreshOutputInformation() {
        guard mpv != nil else {
            return
        }

        let ao = getString("current-ao") ?? "Waiting"
        let codec = getString("audio-codec-name") ?? "Waiting"

        let channels =
            getString("audio-out-params/hr-channels")
            ?? getString("audio-params/hr-channels")
            ?? "Waiting"

        let channelCount = getInt(
            "audio-out-params/channel-count"
        )

        let sampleRate = getInt(
            "audio-out-params/samplerate"
        )

        let details = """
        Audio Output: \(ao)
        Codec: \(codec)
        Output Channels: \(channels)
        Channel Count: \(channelCount)
        Sample Rate: \(sampleRate) Hz
        """

        if details != outputDetails {
            outputDetails = details

            if ao != "Waiting" && !hasLoggedOutput {
                hasLoggedOutput = true

                ElixorDiagnostics.shared.log(
                    "MPV AUDIO OUTPUT: \(details.replacingOccurrences(of: "\n", with: " | "))"
                )
            }
        }
    }

    private func runCommand(_ arguments: [String]) -> CInt {
        guard let context = mpv else {
            return -1
        }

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

        return pointers.withUnsafeMutableBufferPointer {
            buffer in

            mpv_command(
                context,
                buffer.baseAddress
            )
        }
    }

    private func getString(_ name: String) -> String? {
        guard let context = mpv else {
            return nil
        }

        guard let pointer = mpv_get_property_string(
            context,
            name
        ) else {
            return nil
        }

        let value = String(cString: pointer)
        mpv_free(pointer)

        return value
    }

    private func getInt(_ name: String) -> Int {
        guard let context = mpv else {
            return 0
        }

        var value: Int64 = 0

        _ = mpv_get_property(
            context,
            name,
            MPV_FORMAT_INT64,
            &value
        )

        return Int(value)
    }

    private func getFlag(_ name: String) -> Bool {
        guard let context = mpv else {
            return false
        }

        var value: Int32 = 0

        _ = mpv_get_property(
            context,
            name,
            MPV_FORMAT_FLAG,
            &value
        )

        return value != 0
    }

    private func errorDescription(_ code: CInt) -> String {
        String(cString: mpv_error_string(code))
    }

    private func fail(_ message: String) {
        errorMessage = message
        status = "MPV test failed."

        ElixorDiagnostics.shared.log(
            "MPV AUDIO TEST ERROR: \(message)"
        )

        stop()
    }
}

struct MPVAudioTestView: View {
    let url: URL
    let title: String

    @Environment(\.dismiss) private var dismiss

    @StateObject private var controller =
        MPVAudioTestController()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header

                    outputCard

                    trackSection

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
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(.white)

            Text(controller.status)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.65))

            Text("This is an isolated audio-only MPV test. Your normal VLC playback remains separate.")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.white.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var outputCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(
                "Audio Output Information",
                systemImage: "hifispeaker"
            )
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(.white)

            Text(controller.outputDetails)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.white.opacity(0.8))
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

            if let error = controller.errorMessage {
                Text(error)
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            } else if controller.tracks.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                        .tint(.white)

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

    private var diagnosticNote: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(
                "Testing Notes",
                systemImage: "info.circle"
            )
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(.white)

            Text("Try the English TrueHD 7.1 track first. Listen for 15–20 seconds, then switch to an English AC-3 track. Compare whether both play, whether either stutters, and what output information MPV reports.")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.65))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.blue.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
