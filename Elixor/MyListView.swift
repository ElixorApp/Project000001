import SwiftUI

struct MyListView: View {
    @ObservedObject private var store = MyListStore.shared
    @ObservedObject private var watchHistory = WatchHistoryStore.shared
    @State private var showingCreateList = false
    @State private var editingList: ElixorSavedList?
    @State private var listNameInput = ""
    @State private var listBeingDeleted: ElixorSavedList?
    @State private var statusMessage: String?

    private let accent = Color(red: 0.35, green: 0.55, blue: 1.0)

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 19) {
                    header
                    recentlyWatchedSection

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

                    LazyVStack(spacing: 12) {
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
            .background(Color.black.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .onAppear { watchHistory.syncProfile() }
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
            .alert("List not saved", isPresented: Binding(
                get: { statusMessage != nil },
                set: { if !$0 { statusMessage = nil } }
            )) {
                Button("OK", role: .cancel) { statusMessage = nil }
            } message: {
                Text(statusMessage ?? "")
            }
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private var recentlyWatchedSection: some View {
        if !watchHistory.recentlyWatched.isEmpty {
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Text("Recently Watched")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                    Spacer()
                    Text("\(watchHistory.recentlyWatched.count)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                ForEach(watchHistory.recentlyWatched.prefix(6)) { entry in
                    HStack(spacing: 10) {
                        NavigationLink {
                            ElixorTitleDetailView(
                                title: entry.title,
                                resumePosition: entry.isEpisode ? 0 : entry.resumePosition,
                                resumeEpisode: entry.isEpisode ? entry : nil
                            )
                        } label: {
                            HStack(spacing: 11) {
                                Group {
                                    if let url = entry.title.posterURL {
                                        AsyncImage(url: url) { phase in
                                            if let image = phase.image { image.resizable().scaledToFill() }
                                            else { RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.08)) }
                                        }
                                    } else {
                                        RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.08))
                                    }
                                }
                                .frame(width: 48, height: 68)
                                .clipped()
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(entry.title.displayTitle)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(2)
                                    Text(entry.isCompleted ? "Watched" : "\(Int(entry.progress * 100))% watched")
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(accent)
                                    if !entry.isCompleted {
                                        ProgressView(value: entry.progress)
                                            .tint(accent)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Button {
                            watchHistory.remove(entry)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white.opacity(0.55))
                                .frame(width: 34, height: 42)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(entry.title.displayTitle) from watch history")
                    }
                    .padding(9)
                    .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 5) {
                Text("My Lists")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(.white)
                Text("\(store.lists.count) personal \(store.lists.count == 1 ? "list" : "lists")")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "rectangle.stack.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 43, height: 43)
                .background(accent.opacity(0.13), in: Circle())
        }
    }

    private func listCard(_ list: ElixorSavedList) -> some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(LinearGradient(colors: [accent.opacity(0.34), Color.white.opacity(0.06)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 64, height: 78)
                Image(systemName: list.name == "My List" ? "bookmark.fill" : "rectangle.stack.fill")
                    .font(.system(size: 23, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(list.name)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                Text("\(list.titles.count) \(list.titles.count == 1 ? "title" : "titles")")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                if !list.titles.isEmpty {
                    Text(list.titles.prefix(3).map(\.displayTitle).joined(separator: " · "))
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.48))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white.opacity(0.4))
        }
        .padding(13)
        .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 16))
    }
}

private struct MyListCollectionView: View {
    @ObservedObject private var store = MyListStore.shared
    let listID: UUID
    @State private var selectedFilter = "All"

    private let accent = Color(red: 0.35, green: 0.55, blue: 1.0)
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
            Text(list?.name ?? "My List")
                .font(.system(size: 27, weight: .bold))
                .foregroundStyle(.white)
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
