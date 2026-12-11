import SwiftUI
import Foundation

private enum ElixorDownloadPaths {
    static let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("ElixorDownloads", isDirectory: true)
}

enum ElixorDownloadStatus: String, Codable {
    case queued, downloading, paused, completed, failed
}

struct ElixorDownloadItem: Codable, Identifiable {
    var id: UUID
    var title: String
    var posterPath: String?
    var mediaType: String
    var tmdbID: Int?
    var seasonNumber: Int?
    var episodeNumber: Int?
    var episodeName: String?
    var profileID: UUID
    var fileName: String?
    var status: ElixorDownloadStatus
    var totalBytes: Int64
    var writtenBytes: Int64
    var errorMessage: String?
    var resumeData: Data?
    var createdAt: Date

    var isEpisode: Bool { seasonNumber != nil && episodeNumber != nil }
    var displayTitle: String {
        if let seasonNumber, let episodeNumber {
            return "\(title) · S\(String(format: "%02d", seasonNumber))E\(String(format: "%02d", episodeNumber))"
        }
        return title
    }
    var progress: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1, Double(writtenBytes) / Double(totalBytes))
    }
    var formattedSize: String {
        let bytes = totalBytes > 0 ? totalBytes : writtenBytes
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
    var localURL: URL? {
        guard let fileName else { return nil }
        return ElixorDownloadPaths.directory.appendingPathComponent(fileName)
    }
    var tmdbTitle: TMDBTitle? {
        guard let tmdbID else { return nil }
        return TMDBTitle(
            id: tmdbID,
            title: mediaType == "movie" ? title : nil,
            name: mediaType == "tv" ? title : nil,
            overview: nil,
            poster_path: posterPath,
            backdrop_path: nil,
            release_date: nil,
            first_air_date: nil,
            vote_average: nil,
            popularity: nil,
            media_type: mediaType,
            genre_ids: nil
        )
    }
}

@MainActor
final class ElixorDownloadManager: NSObject, ObservableObject, URLSessionDownloadDelegate {
    static let shared = ElixorDownloadManager()
    static var downloadsDirectory: URL { ElixorDownloadPaths.directory }

    @Published private(set) var items: [ElixorDownloadItem] = []
    @Published private(set) var lastError: String?
    private let storageKey = "com.elixor.downloads.v1"
    private var session: URLSession!
    private var tasks: [UUID: URLSessionDownloadTask] = [:]
    private var pendingURLs: [UUID: URL] = [:]
    private let maximumConcurrentDownloads = 2
    private var backgroundCompletionHandler: (() -> Void)?

    private override init() {
        super.init()
        try? FileManager.default.createDirectory(at: Self.downloadsDirectory, withIntermediateDirectories: true)
        let configuration = URLSessionConfiguration.background(withIdentifier: "com.elixor.ios.downloads")
        configuration.isDiscretionary = false
        configuration.sessionSendsLaunchEvents = true
        configuration.waitsForConnectivity = true
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: OperationQueue.main)
        loadItems()
        session.getAllTasks { [weak self] tasks in
            Task { @MainActor in
                guard let self else { return }
                for task in tasks {
                    guard let id = task.taskDescription.flatMap(UUID.init(uuidString:)) else {
                        task.cancel()
                        continue
                    }
                    if let downloadTask = task as? URLSessionDownloadTask {
                        self.tasks[id] = downloadTask
                        self.update(id) { $0.status = .downloading }
                    }
                }
            }
        }
    }

    var activeProfileItems: [ElixorDownloadItem] {
        items.filter { $0.profileID == ProfileManager.shared.activeProfileID }
            .sorted { $0.createdAt > $1.createdAt }
    }

    var completedBytes: Int64 {
        activeProfileItems.filter { $0.status == .completed }.reduce(0) { $0 + $1.writtenBytes }
    }

    var totalStorageBytes: Int64 {
        activeProfileItems.filter { $0.status == .completed }.reduce(0) { total, item in
            guard let url = item.localURL,
                  let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
                  let size = values.fileSize else { return total }
            return total + Int64(size)
        }
    }

    func enqueue(
        url: URL,
        title: TMDBTitle?,
        displayTitle: String,
        seasonNumber: Int? = nil,
        episodeNumber: Int? = nil,
        episodeName: String? = nil
    ) {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.host != nil else {
            lastError = "This source cannot be downloaded."
            return
        }
        let profileID = ProfileManager.shared.activeProfileID
        let item = ElixorDownloadItem(
            id: UUID(),
            title: title?.displayTitle ?? displayTitle,
            posterPath: title?.poster_path,
            mediaType: title?.mediaType ?? "movie",
            tmdbID: title?.id,
            seasonNumber: seasonNumber,
            episodeNumber: episodeNumber,
            episodeName: episodeName,
            profileID: profileID,
            fileName: nil,
            status: .queued,
            totalBytes: 0,
            writtenBytes: 0,
            errorMessage: nil,
            resumeData: nil,
            createdAt: Date()
        )
        items.insert(item, at: 0)
        pendingURLs[item.id] = url
        persist()
        startNextDownloads()
    }

    func pause(_ item: ElixorDownloadItem) {
        guard let task = tasks[item.id] else { return }
        task.cancel { [weak self] data in
            Task { @MainActor in
                guard let self else { return }
                self.tasks[item.id] = nil
                self.update(item.id) {
                    $0.resumeData = data
                    $0.status = data == nil ? .failed : .paused
                    if data == nil { $0.errorMessage = "The server did not provide resume data. Remove it and start again from the source." }
                }
                self.startNextDownloads()
            }
        }
    }

    func resume(_ item: ElixorDownloadItem) {
        guard item.status == .paused else { return }
        startNextDownloads()
    }

    func cancel(_ item: ElixorDownloadItem) {
        pendingURLs[item.id] = nil
        tasks[item.id]?.cancel()
        tasks[item.id] = nil
        if let url = item.localURL { try? FileManager.default.removeItem(at: url) }
        items.removeAll { $0.id == item.id }
        persist()
        startNextDownloads()
    }

    func delete(_ item: ElixorDownloadItem) {
        cancel(item)
    }

    func removeCompletedDownloads() {
        let completed = items.filter { $0.profileID == ProfileManager.shared.activeProfileID && $0.status == .completed }
        for item in completed {
            if let url = item.localURL { try? FileManager.default.removeItem(at: url) }
        }
        let ids = Set(completed.map(\.id))
        items.removeAll { ids.contains($0.id) }
        persist()
    }

    func setBackgroundCompletionHandler(_ handler: @escaping () -> Void) {
        backgroundCompletionHandler = handler
    }

    private func startNextDownloads() {
        while tasks.count < maximumConcurrentDownloads {
            if let next = items.first(where: { $0.status == .queued && pendingURLs[$0.id] != nil }),
               let url = pendingURLs.removeValue(forKey: next.id) {
                start(itemID: next.id, url: url)
                continue
            }
            if let paused = items.first(where: { $0.status == .paused && $0.resumeData != nil }),
               let data = paused.resumeData {
                let task = session.downloadTask(withResumeData: data)
                launch(task, id: paused.id)
                update(paused.id) { $0.resumeData = nil; $0.status = .downloading; $0.errorMessage = nil }
                continue
            }
            break
        }
    }

    private func start(itemID: UUID, url: URL) {
        let task = session.downloadTask(with: url)
        launch(task, id: itemID)
        update(itemID) { $0.status = .downloading }
    }

    private func launch(_ task: URLSessionDownloadTask, id: UUID) {
        task.taskDescription = id.uuidString
        tasks[id] = task
        task.resume()
    }

    private func update(_ id: UUID, _ change: (inout ElixorDownloadItem) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index])
        persist()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }

    private func loadItems() {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([ElixorDownloadItem].self, from: data) else { return }
        items = decoded.filter { item in
            guard item.status == .completed, let url = item.localURL else { return true }
            return FileManager.default.fileExists(atPath: url.path)
        }
        for index in items.indices where items[index].status == .queued {
            items[index].status = .failed
            items[index].errorMessage = "Download interrupted before it started. Start it again from the source."
        }
        persist()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let id = downloadTask.taskDescription.flatMap(UUID.init(uuidString:)) else { return }
        update(id) {
            $0.writtenBytes = totalBytesWritten
            if totalBytesExpectedToWrite > 0 { $0.totalBytes = totalBytesExpectedToWrite }
            $0.status = .downloading
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = downloadTask.taskDescription.flatMap(UUID.init(uuidString:)),
              let item = items.first(where: { $0.id == id }) else { return }
        guard let response = downloadTask.response as? HTTPURLResponse,
              (200...299).contains(response.statusCode) else {
            update(id) { $0.status = .failed; $0.errorMessage = "The source rejected the download request." }
            tasks[id] = nil
            startNextDownloads()
            return
        }
        let suggested = response.suggestedFilename
        let ext = URL(fileURLWithPath: suggested ?? downloadTask.originalRequest?.url?.lastPathComponent ?? "video.mp4").pathExtension.lowercased()
        let mime = (response.mimeType ?? "").lowercased()
        let isPlaylist = ["m3u8", "mpd"].contains(ext) || mime.contains("mpegurl") || mime.contains("dash+xml")
        guard !isPlaylist else {
            update(id) { $0.status = .failed; $0.errorMessage = "This source is a streaming playlist, not a single offline video file. Choose a direct-download source." }
            tasks[id] = nil
            startNextDownloads()
            return
        }
        let safeTitle = item.displayTitle.replacingOccurrences(of: "[^A-Za-z0-9._-]+", with: "-", options: .regularExpression)
        let fileName = "\(safeTitle)-\(id.uuidString.prefix(8)).\(ext.isEmpty ? "mp4" : ext)"
        let destination = Self.downloadsDirectory.appendingPathComponent(fileName)
        do {
            if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
            try FileManager.default.moveItem(at: location, to: destination)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: destination.path)
            let size = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            update(id) {
                $0.fileName = fileName
                $0.status = .completed
                $0.writtenBytes = size
                $0.totalBytes = size
                $0.resumeData = nil
                $0.errorMessage = nil
            }
        } catch {
            update(id) { $0.status = .failed; $0.errorMessage = error.localizedDescription }
        }
        tasks[id] = nil
        startNextDownloads()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let id = task.taskDescription.flatMap(UUID.init(uuidString:)) else { return }
        tasks[id] = nil
        guard let error else { return }
        let nsError = error as NSError
        if nsError.code == NSURLErrorCancelled { return }
        update(id) {
            $0.status = .failed
            $0.errorMessage = error.localizedDescription
        }
        startNextDownloads()
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async {
            self.backgroundCompletionHandler?()
            self.backgroundCompletionHandler = nil
        }
    }
}

struct ElixorDownloadsView: View {
    @ObservedObject private var manager = ElixorDownloadManager.shared
    @State private var selectedDownload: ElixorDownloadItem?
    @State private var showingClearConfirmation = false
    private let accent = Color(red: 0.84, green: 0.70, blue: 0.43)

    var body: some View {
        NavigationStack {
            ZStack {
                Color(red: 0.027, green: 0.035, blue: 0.058).ignoresSafeArea()
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack(alignment: .lastTextBaseline) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("YOUR OFFLINE LIBRARY")
                                    .font(.system(size: 9, weight: .bold)).tracking(2).foregroundStyle(accent)
                                Text("Downloads")
                                    .font(.system(size: 29, weight: .medium, design: .serif)).foregroundStyle(.white)
                            }
                            Spacer()
                            Text(ByteCountFormatter.string(fromByteCount: manager.totalStorageBytes, countStyle: .file))
                                .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                        }
                        HStack(spacing: 10) {
                            Image(systemName: "internaldrive.fill").foregroundStyle(accent)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("On this device").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                                Text("\(manager.activeProfileItems.filter { $0.status == .completed }.count) saved videos")
                                    .font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
                            }
                            Spacer()
                            Button("Clear completed", role: .destructive) { showingClearConfirmation = true }
                                .font(.system(size: 10, weight: .semibold))
                                .disabled(!manager.activeProfileItems.contains { $0.status == .completed })
                        }
                        .padding(14)
                        .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 14))
                        if manager.activeProfileItems.isEmpty {
                            VStack(spacing: 12) {
                                Image(systemName: "arrow.down.to.line").font(.system(size: 34, weight: .light)).foregroundStyle(accent)
                                Text("No downloads yet").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                                Text("Open a title, choose a playable source, and tap Download.")
                                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.5)).multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 65)
                        } else {
                            ForEach(manager.activeProfileItems) { item in
                                downloadRow(item)
                            }
                        }
                    }
                    .padding(18)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .confirmationDialog("Remove all completed downloads?", isPresented: $showingClearConfirmation, titleVisibility: .visible) {
                Button("Remove completed downloads", role: .destructive) { manager.removeCompletedDownloads() }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("This deletes the downloaded video files from this device.")
            }
            .fullScreenCover(item: $selectedDownload) { item in
                if let url = item.localURL {
                    ElixorPlaybackLaunchView(
                        url: url,
                        title: item.displayTitle,
                        historyTitle: item.tmdbTitle,
                        resumePosition: 0,
                        historySeasonNumber: item.seasonNumber,
                        historyEpisodeNumber: item.episodeNumber,
                        historyEpisodeName: item.episodeName,
                        startupStartedAt: Date(),
                        openingArtworkURL: item.posterPath.flatMap { URL(string: "https://image.tmdb.org/t/p/w500\($0)") },
                        nextEpisode: nil,
                        onPlayNextEpisode: nil,
                        streams: .constant([]),
                        minimumOpeningDuration: 3.5
                    )
                }
            }
        }
    }

    private func downloadRow(_ item: ElixorDownloadItem) -> some View {
        HStack(spacing: 12) {
            Group {
                if let path = item.posterPath, let url = URL(string: "https://image.tmdb.org/t/p/w185\(path)") {
                    AsyncImage(url: url) { phase in
                        if let image = phase.image { image.resizable().scaledToFill() }
                        else { Color.white.opacity(0.06) }
                    }
                } else { Color.white.opacity(0.06) }
            }
            .frame(width: 68, height: 96).clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 7) {
                Text(item.displayTitle).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(2)
                HStack(spacing: 5) {
                    Circle().fill(statusColor(item.status)).frame(width: 6, height: 6)
                    Text(statusLabel(item)).font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.62))
                }
                if item.status == .downloading || item.status == .paused {
                    ProgressView(value: item.progress).tint(accent)
                    Text("\(Int(item.progress * 100))% · \(item.formattedSize)")
                        .font(.system(size: 9)).foregroundStyle(.white.opacity(0.45))
                } else if let error = item.errorMessage {
                    Text(error).font(.system(size: 9)).foregroundStyle(.red.opacity(0.85)).lineLimit(2)
                } else if item.status == .completed {
                    Text(item.formattedSize).font(.system(size: 9)).foregroundStyle(.white.opacity(0.45))
                }
                HStack(spacing: 14) {
                    if item.status == .completed {
                        Button { selectedDownload = item } label: { Label("Play", systemImage: "play.fill") }
                    } else if item.status == .downloading {
                        Button { manager.pause(item) } label: { Label("Pause", systemImage: "pause.fill") }
                    } else if item.status == .paused {
                        Button { manager.resume(item) } label: { Label("Resume", systemImage: "play.fill") }
                    } else if item.status == .failed {
                        Button(role: .destructive) { manager.delete(item) } label: { Label("Remove", systemImage: "trash") }
                    }
                    Button(role: .destructive) { manager.delete(item) } label: { Image(systemName: "trash") }
                }
                .font(.system(size: 10, weight: .semibold)).tint(accent)
            }
            Spacer(minLength: 0)
        }
        .padding(11)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
    }

    private func statusLabel(_ item: ElixorDownloadItem) -> String {
        switch item.status {
        case .queued: return "Queued"
        case .downloading: return "Downloading"
        case .paused: return "Paused"
        case .completed: return "Available offline"
        case .failed: return "Download failed"
        }
    }

    private func statusColor(_ status: ElixorDownloadStatus) -> Color {
        switch status {
        case .completed: return accent
        case .downloading: return .green
        case .failed: return .red
        case .paused, .queued: return .orange
        }
    }
}
