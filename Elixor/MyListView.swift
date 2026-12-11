import SwiftUI

struct MyListView: View {
    @ObservedObject private var store = MyListStore.shared
    @ObservedObject private var watchHistory = WatchHistoryStore.shared
    @State private var showingCreateList = false
    @State private var editingList: ElixorSavedList?
    @State private var listNameInput = ""
    @State private var listBeingDeleted: ElixorSavedList?
    @State private var statusMessage: String?
    @State private var showingTorBoxLibrary = false
    @State private var showingDownloads = false
    @State private var selectedTitle: TMDBTitle?
    @State private var selectedResumePosition: Double = 0
    @State private var selectedResumeEpisode: ElixorWatchHistoryEntry?
    @State private var showingClearWatchHistoryConfirmation = false

    private let accent = Color(red: 0.84, green: 0.70, blue: 0.43)

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 19) {
                    header
                    libraryPrelude
                    libraryOverview
                    Button {
                        showingDownloads = true
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "arrow.down.to.line")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(accent)
                                .frame(width: 42, height: 42)
                                .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Downloads")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.white)
                                Text("Your offline library · \(ElixorDownloadManager.shared.activeProfileItems.filter { $0.status == .completed }.count) saved")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.white.opacity(0.5))
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white.opacity(0.42))
                        }
                        .padding(13)
                        .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 15))
                        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(accent.opacity(0.18), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    if !watchHistory.continueWatching.isEmpty {
                        continueWatchingShelf
                    }
                    if !watchHistory.recentlyWatched.isEmpty {
                        recentlyWatchedSection
                    }
                    Button {
                        listNameInput = ""
                        showingCreateList = true
                    } label: {
                        Label("Create a new list", systemImage: "plus")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                            .background(accent.opacity(0.2), in: RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).stroke(accent.opacity(0.35), lineWidth: 1))
                    }
                    .buttonStyle(.plain)

                    VStack(alignment: .leading, spacing: 7) {
                        Text("YOUR COLLECTIONS")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(1.8)
                            .foregroundStyle(.white.opacity(0.48))
                        Text("A personal archive of the stories you want to keep.")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.42))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 5)

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 14) {
                        ForEach(store.lists) { list in
                            NavigationLink {
                                MyListCollectionView(listID: list.id)
                            } label: {
                                listCard(list)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button {
                                    editingList = list
                                    listNameInput = list.name
                                } label: {
                                    Label("Rename", systemImage: "pencil")
                                }
                                if store.lists.count > 1 {
                                    Button(role: .destructive) {
                                        listBeingDeleted = list
                                    } label: {
                                        Label("Delete List", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 15)
                .padding(.bottom, 28)
            }
            .background(Color(red: 0.027, green: 0.035, blue: 0.058).ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .alert("Create list", isPresented: $showingCreateList) {
                TextField("List name", text: $listNameInput)
                Button("Create") {
                    if !store.createList(named: listNameInput) {
                        statusMessage = "Choose a unique name with 1–32 characters."
                    }
                }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("Give this list a name. You can add movies and shows to it from their pages.")
            }
            .alert("Rename list", isPresented: Binding(
                get: { editingList != nil },
                set: { if !$0 { editingList = nil } }
            )) {
                TextField("List name", text: $listNameInput)
                Button("Save") {
                    if let editingList, !store.renameList(editingList.id, to: listNameInput) {
                        statusMessage = "Choose a unique name with 1–32 characters."
                    }
                    editingList = nil
                }
                Button("Cancel", role: .cancel) { editingList = nil }
            }
            .confirmationDialog(
                "Delete \(listBeingDeleted?.name ?? "this list")?",
                isPresented: Binding(get: { listBeingDeleted != nil }, set: { if !$0 { listBeingDeleted = nil } }),
                titleVisibility: .visible
            ) {
                Button("Delete List", role: .destructive) {
                    if let listBeingDeleted { store.deleteList(listBeingDeleted.id) }
                    listBeingDeleted = nil
                }
                Button("Cancel", role: .cancel) { listBeingDeleted = nil }
            } message: {
                Text("Titles in this list will be removed from the list, but will remain in any other lists.")
            }
            .confirmationDialog(
                "Clear your watch history?",
                isPresented: $showingClearWatchHistoryConfirmation,
                titleVisibility: .visible
            ) {
                Button("Clear Watch History", role: .destructive) {
                    watchHistory.clearHistory()
                }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("This removes previously watched and in-progress entries for the current profile. Your saved lists and downloads won't be affected.")
            }
            .alert("List not saved", isPresented: Binding(
                get: { statusMessage != nil },
                set: { if !$0 { statusMessage = nil } }
            )) {
                Button("OK", role: .cancel) { statusMessage = nil }
            } message: {
                Text(statusMessage ?? "")
            }
        }
        .sheet(isPresented: $showingTorBoxLibrary) {
            TorBoxLibraryView()
        }
        .sheet(isPresented: $showingDownloads) {
            ElixorDownloadsView()
        }
        .fullScreenCover(item: $selectedTitle) { title in
            ElixorTitleDetailView(title: title, resumePosition: selectedResumePosition, resumeEpisode: selectedResumeEpisode)
        }
        .preferredColorScheme(.dark)
    }

    private var libraryPrelude: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("YOUR COLLECTION")
                .font(.system(size: 9, weight: .bold)).tracking(2.6).foregroundStyle(accent)
            Text("Everything you want to return to.")
                .font(.system(size: 27, weight: .medium, design: .serif))
                .foregroundStyle(Color(red: 0.97, green: 0.96, blue: 0.93))
                .fixedSize(horizontal: false, vertical: true)
            Text("Saved titles, collections, and unfinished stories—all in one place.")
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.52))
        }.padding(.top, 5)
    }

    private var libraryOverview: some View {
        HStack(spacing: 10) {
            libraryStat(value: "\(store.titles.count)", label: "SAVED TITLES", icon: "bookmark.fill")
            libraryStat(value: "\(store.lists.count)", label: "COLLECTIONS", icon: "square.stack.3d.up.fill")
            libraryStat(value: "\(watchHistory.continueWatching.count)", label: "IN PROGRESS", icon: "play.circle.fill")
        }
    }

    private var continueWatchingShelf: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .firstTextBaseline) {
                Text("Continue Watching")
                    .font(.system(size: 22, weight: .medium, design: .serif))
                    .foregroundStyle(Color(red: 0.97, green: 0.96, blue: 0.93))
                Spacer()
                Text("RESUME")
                    .font(.system(size: 8, weight: .bold))
                    .tracking(1.5)
                    .foregroundStyle(accent)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 11) {
                    ForEach(watchHistory.continueWatching) { entry in
                        Button {
                            selectedResumePosition = entry.isEpisode ? 0 : entry.position
                            selectedResumeEpisode = entry.isEpisode ? entry : nil
                            selectedTitle = entry.title
                        } label: {
                            VStack(alignment: .leading, spacing: 7) {
                                ZStack(alignment: .bottomLeading) {
                                    Group {
                                        if let url = entry.title.backdropURL ?? entry.title.posterURL {
                                            AsyncImage(url: url) { phase in
                                                if let image = phase.image { image.resizable().scaledToFill() }
                                                else { Rectangle().fill(Color.white.opacity(0.07)) }
                                            }
                                        } else {
                                            Rectangle().fill(Color.white.opacity(0.07))
                                        }
                                    }
                                    .frame(width: 226, height: 116)
                                    .clipped()
                                    LinearGradient(colors: [.clear, .black.opacity(0.5)], startPoint: .center, endPoint: .bottom)
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(.white)
                                        .padding(9)
                                        .background(.black.opacity(0.5), in: Circle())
                                        .padding(9)
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                ProgressView(value: entry.progress)
                                    .tint(accent)
                                    .frame(width: 226)
                                Text(entry.isEpisode ? "\(entry.episodeCode ?? "") · \(entry.episodeName ?? entry.title.displayTitle)" : entry.title.displayTitle)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.78))
                                    .lineLimit(1)
                                    .frame(width: 226, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var recentlyWatchedSection: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Watch History")
                        .font(.system(size: 22, weight: .medium, design: .serif))
                        .foregroundStyle(Color(red: 0.97, green: 0.96, blue: 0.93))
                    Text("Titles you've watched on this profile")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.48))
                }
                Spacer()
                Button("Clear All") {
                    showingClearWatchHistoryConfirmation = true
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(accent)
                .buttonStyle(.plain)
            }

            VStack(spacing: 8) {
                ForEach(watchHistory.recentlyWatched) { entry in
                    HStack(spacing: 11) {
                        Group {
                            if let url = entry.title.posterURL {
                                AsyncImage(url: url) { phase in
                                    if let image = phase.image {
                                        image.resizable().scaledToFill()
                                    } else {
                                        Rectangle().fill(Color.white.opacity(0.07))
                                    }
                                }
                            } else {
                                Rectangle().fill(Color.white.opacity(0.07))
                            }
                        }
                        .frame(width: 43, height: 62)
                        .clipShape(RoundedRectangle(cornerRadius: 7))

                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.title.displayTitle)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            if entry.isEpisode {
                                Text("\(entry.episodeCode ?? "Episode") · \(entry.episodeName ?? entry.title.displayTitle)")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.white.opacity(0.58))
                                    .lineLimit(1)
                            }
                            Text(entry.lastPlayedAt, style: .date)
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(.white.opacity(0.4))
                        }
                        Spacer(minLength: 4)
                        Menu {
                            Button(role: .destructive) {
                                watchHistory.remove(entry)
                            } label: {
                                Label("Remove from Watch History", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(accent)
                                .frame(width: 34, height: 34)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("Watch history options for \(entry.title.displayTitle)")
                    }
                    .padding(10)
                    .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
    }

    private func libraryStat(value: String, label: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(accent)
            Text(value)
                .font(.system(size: 22, weight: .medium, design: .serif))
                .foregroundStyle(Color(red: 0.97, green: 0.96, blue: 0.93))
            Text(label)
                .font(.system(size: 8, weight: .bold))
                .tracking(1.1)
                .foregroundStyle(.white.opacity(0.44))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(.white.opacity(0.07), lineWidth: 1))
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("ELIXOR")
                    .font(.system(size: 9, weight: .bold))
                    .tracking(2.3)
                    .foregroundStyle(accent)
                Text("Library")
                    .font(.system(size: 28, weight: .medium, design: .serif))
                    .foregroundStyle(Color(red: 0.97, green: 0.96, blue: 0.93))
            }
            Spacer()
            Menu {
                Button {
                    showingTorBoxLibrary = true
                } label: {
                    Label("TorBox Cloud Library", systemImage: "externaldrive.fill")
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "externaldrive.fill")
                    Text("Cloud")
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(accent)
                .padding(.horizontal, 13)
                .padding(.vertical, 11)
                .background(accent.opacity(0.14), in: Capsule())
                .overlay(Capsule().stroke(accent.opacity(0.28), lineWidth: 1))
            }
            .accessibilityLabel("Open TorBox Library")
        }
    }

    private func listCard(_ list: ElixorSavedList) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 15)
                    .fill(LinearGradient(colors: [Color(red: 0.18, green: 0.20, blue: 0.34), Color(red: 0.07, green: 0.09, blue: 0.16)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(maxWidth: .infinity)
                    .frame(height: 142)
                if let first = list.titles.first, let url = first.posterURL {
                    AsyncImage(url: url) { phase in
                        if let image = phase.image { image.resizable().scaledToFill() }
                        else { Color.white.opacity(0.08) }
                    }
                    .frame(width: 76, height: 112).clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .rotationEffect(.degrees(-7)).offset(x: 13, y: -10)
                }
                Image(systemName: list.name == "My List" ? "bookmark.fill" : "rectangle.stack.fill")
                    .font(.system(size: 17, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
                    .padding(9).background(.black.opacity(0.55), in: Circle()).padding(9)
            }
            .clipShape(RoundedRectangle(cornerRadius: 15))
            VStack(alignment: .leading, spacing: 6) {
                Text(list.name.uppercased()).font(.system(size: 9, weight: .bold)).tracking(1.7).foregroundStyle(accent)
                Text(list.name == "My List" ? "Saved for later." : "A collection of your own.")
                    .font(.system(size: 15, weight: .medium, design: .serif))
                    .foregroundStyle(Color(red: 0.97, green: 0.96, blue: 0.93)).lineLimit(2)
                Text("\(list.titles.count) \(list.titles.count == 1 ? "title" : "titles")")
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.48))
                if !list.titles.isEmpty {
                    Text(list.titles.prefix(2).map(\.displayTitle).joined(separator: " · "))
                        .font(.system(size: 9)).foregroundStyle(.white.opacity(0.48)).lineLimit(1)
                }
                HStack {
                    Spacer()
                    Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.55))
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [Color.white.opacity(0.065), Color.white.opacity(0.025)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 19))
        .overlay(RoundedRectangle(cornerRadius: 19).stroke(.white.opacity(0.08), lineWidth: 1))
    }
}

private struct MyListCollectionView: View {
    @ObservedObject private var store = MyListStore.shared
    @Environment(\.dismiss) private var dismiss
    let listID: UUID
    @State private var selectedFilter = "All"

    private let accent = Color(red: 0.84, green: 0.70, blue: 0.43)
    private let filters = ["All", "Movies", "Shows"]

    private var list: ElixorSavedList? { store.lists.first { $0.id == listID } }
    private var filteredTitles: [TMDBTitle] {
        let titles = list?.titles ?? []
        switch selectedFilter {
        case "Movies": return titles.filter { !$0.isTV }
        case "Shows": return titles.filter { $0.isTV }
        default: return titles
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack(spacing: 12) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .background(.white.opacity(0.075), in: Circle())
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back to Library")

                VStack(alignment: .leading, spacing: 3) {
                    Text("YOUR COLLECTION")
                        .font(.system(size: 9, weight: .bold))
                        .tracking(1.7)
                        .foregroundStyle(accent)
                    Text(list?.name ?? "My List")
                        .font(.system(size: 25, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                Spacer()
            }
            .padding(.top, 14)

            HStack(spacing: 8) {
                ForEach(filters, id: \.self) { filter in
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { selectedFilter = filter }
                    } label: {
                        Text(filter)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(selectedFilter == filter ? .white : .white.opacity(0.62))
                            .padding(.horizontal, 17).padding(.vertical, 9)
                            .background(Capsule().fill(selectedFilter == filter ? accent : Color.white.opacity(0.07)))
                    }
                    .buttonStyle(.plain)
                }
            }

            if filteredTitles.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: "bookmark").font(.system(size: 40, weight: .light)).foregroundStyle(accent)
                    Text("Nothing saved here yet").font(.system(size: 18, weight: .bold)).foregroundStyle(.white)
                    Text("Add movies and shows to this list from their detail pages.")
                        .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 12) {
                        ForEach(filteredTitles) { title in savedTitleRow(title) }
                    }
                    .padding(.bottom, 25)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .background(Color.black.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

    private func savedTitleRow(_ title: TMDBTitle) -> some View {
        HStack(spacing: 12) {
            NavigationLink {
                ElixorTitleDetailView(title: title)
            } label: {
                HStack(spacing: 12) {
                    Group {
                        if let url = title.posterURL {
                            AsyncImage(url: url) { phase in
                                if let image = phase.image { image.resizable().scaledToFill() }
                                else { posterPlaceholder }
                            }
                        } else { posterPlaceholder }
                    }
                    .frame(width: 74, height: 106).clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                    VStack(alignment: .leading, spacing: 6) {
                        Text(title.displayTitle).font(.system(size: 14, weight: .bold)).foregroundStyle(.white).lineLimit(2)
                        Text([title.isTV ? "TV SHOW" : "MOVIE", title.releaseYear].filter { !$0.isEmpty }.joined(separator: "  •  "))
                            .font(.system(size: 10, weight: .semibold)).foregroundStyle(accent)
                        if let overview = title.overview, !overview.isEmpty {
                            Text(overview).font(.system(size: 11)).foregroundStyle(.white.opacity(0.62)).lineLimit(3)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .buttonStyle(.plain)
            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                    store.remove(title, from: listID)
                }
            } label: {
                Image(systemName: "minus.circle.fill").font(.system(size: 21))
                    .foregroundStyle(.white.opacity(0.65)).frame(width: 34, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(title.displayTitle) from this list")
        }
        .padding(11)
        .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 15))
    }

    private var posterPlaceholder: some View {
        RoundedRectangle(cornerRadius: 9)
            .fill(LinearGradient(colors: [Color(red: 0.16, green: 0.25, blue: 0.48), .black],
                                 startPoint: .topTrailing, endPoint: .bottomLeading))
    }
}
