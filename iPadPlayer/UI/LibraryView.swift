import SwiftUI

struct LibraryView: View {
    @Environment(AppState.self) private var app
    @State private var showSettings = false
    @State private var navigation = LibraryNavigationState()

    var body: some View {
        NavigationStack(path: $navigation.path) {
            FolderScreen(
                path: app.settings.smb.rootPath,
                reloadToken: navigation.reloadToken,
                breadcrumbs: breadcrumbs,
                onSelectBreadcrumb: selectBreadcrumb,
                onSettings: { showSettings = true }
            )
            .navigationDestination(for: FolderRoute.self) { route in
                FolderScreen(
                    path: route.path,
                    reloadToken: navigation.reloadToken,
                    breadcrumbs: breadcrumbs,
                    onSelectBreadcrumb: selectBreadcrumb,
                    onSettings: { showSettings = true }
                )
            }
        }
        .sheet(isPresented: $showSettings, onDismiss: {
            navigation.settingsDismissed()
        }) {
            SettingsView()
        }
    }

    private var breadcrumbs: [FileBreadcrumb] {
        FileBreadcrumb.items(folderPath: navigation.path)
    }

    private func selectBreadcrumb(_ item: FileBreadcrumb) {
        let path = FileBreadcrumb.path(selecting: item, from: navigation.path)
        if path != navigation.path {
            navigation.path = path
        }
    }
}

struct FolderScreen: View {
    let path: String
    let reloadToken: Int
    let breadcrumbs: [FileBreadcrumb]
    let onSelectBreadcrumb: (FileBreadcrumb) -> Void
    let onSettings: () -> Void

    @Environment(AppState.self) private var app
    @State private var entries: [LibraryEntry] = []
    @State private var error: String?
    @State private var isLoading = false
    @State private var searchText = ""
    @State private var sortField: VideoSortField = .name
    @State private var sortAscending = true

    private let gridColumns = [GridItem(.adaptive(minimum: 240), spacing: 16)]

    var body: some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                breadcrumbBar
            }
            .navigationTitle(path == app.settings.smb.rootPath ? "资料库" : (path as NSString).lastPathComponent)
            .searchable(
                text: $searchText,
                placement: .toolbar,
                prompt: "搜索视频"
            )
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    sortMenu
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: onSettings) {
                        Label("设置", systemImage: "gearshape")
                    }
                }
            }
            .refreshable { await load() }
            .task(id: "\(path)\u{1F}\(reloadToken)") {
                loadSortPreference()
                await load()
            }
            .onChange(of: sortField) { _, _ in saveSortPreference() }
            .onChange(of: sortAscending) { _, _ in saveSortPreference() }
    }

    private var breadcrumbBar: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal) {
                HStack(spacing: 2) {
                    ForEach(breadcrumbs) { item in
                        if item.isCurrent {
                            Text(item.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .frame(minHeight: 44)
                                .accessibilityLabel("\(item.title)，第 \(item.depth) 层，当前位置")
                                .accessibilityAddTraits(.isSelected)
                        } else {
                            Button {
                                onSelectBreadcrumb(item)
                            } label: {
                                Text(item.title)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .padding(.horizontal, 8)
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(item.title)，第 \(item.depth) 层")
                            .accessibilityHint("返回第 \(item.depth) 层")
                        }
                        if item.id != breadcrumbs.last?.id {
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
            .defaultScrollAnchor(.trailing)

            Text("第 \(breadcrumbs.last?.depth ?? 1) 层")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 2)
        .background(.bar)
    }

    @ViewBuilder
    private var content: some View {
        if entries.isEmpty {
            ScrollView {
                Group {
                    if isLoading {
                        ProgressView("正在加载…")
                            .frame(maxWidth: .infinity)
                    } else {
                        ContentUnavailableView {
                            Label(
                                error == nil ? "还没有视频" : "无法读取文件夹",
                                systemImage: error == nil ? "film" : "exclamationmark.triangle"
                            )
                        } description: {
                            Text(emptyDescription)
                        } actions: {
                            Button("刷新") { Task { await load() } }
                                .buttonStyle(.glass)
                            if !app.settings.isConfigured {
                                Button("设置", action: onSettings)
                                    .buttonStyle(.glass)
                            }
                        }
                    }
                }
                .containerRelativeFrame(.vertical)
            }
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if !folders.isEmpty {
                        LazyVStack(spacing: 0) {
                            ForEach(folders, id: \.self) { name in
                                folderRow(name)
                                if name != folders.last {
                                    Divider().padding(.leading, 52)
                                }
                            }
                        }
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    }

                    if !videos.isEmpty {
                        LazyVGrid(columns: gridColumns, spacing: 16) {
                            ForEach(videos) { item in
                                VideoCard(item: item, thumbnailProvider: app.thumbnailProvider) {
                                    Task { await app.open(item) }
                                }
                            }
                        }
                    } else if !searchText.isEmpty {
                        ContentUnavailableView {
                            Label("没有匹配的视频", systemImage: "magnifyingglass")
                        } description: {
                            Text("请尝试其他搜索词")
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 32)
                    }
                }
                .padding(16)
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if let error {
                    Text(error)
                        .font(.footnote)
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .glassEffect(.regular.tint(.red.opacity(0.35)), in: .capsule)
                        .padding(.horizontal, 16).padding(.vertical, 8)
                }
            }
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            entries = try await app.list(path: path)
            error = nil
        } catch LibraryError.notConfigured {
            error = app.settings.isConfigured ? "SMB 服务器地址无效" : "请先在设置里选择共享"
        } catch {
            self.error = "读取 SMB 失败：\(error)"
        }
    }

    private var sortPreferenceKey: String { "sortPref.\(path)" }

    private func loadSortPreference() {
        guard let stored = UserDefaults.standard.dictionary(forKey: sortPreferenceKey),
              let field = stored["field"] as? String,
              let value = VideoSortField(rawValue: field) else {
            sortField = .name
            sortAscending = true
            return
        }
        sortField = value
        sortAscending = (stored["ascending"] as? Bool) ?? true
    }

    private func saveSortPreference() {
        UserDefaults.standard.set(["field": sortField.rawValue, "ascending": sortAscending],
                                  forKey: sortPreferenceKey)
    }

    private var sortMenu: some View {
        Menu {
            Picker("排序方式", selection: $sortField) {
                Text("名称").tag(VideoSortField.name)
                Text("大小").tag(VideoSortField.size)
                Text("修改时间").tag(VideoSortField.modifiedAt)
            }
            Divider()
            Button {
                sortAscending.toggle()
            } label: {
                Label(
                    sortAscending ? "升序" : "降序",
                    systemImage: sortAscending ? "arrow.up" : "arrow.down"
                )
            }
        } label: {
            Label("排序", systemImage: "arrow.up.arrow.down")
        }
    }

    private func folderRow(_ name: String) -> some View {
        NavigationLink(value: FolderRoute(path: childPath(named: name))) {
            HStack(spacing: 14) {
                Image(systemName: "folder.fill")
                    .font(.title2)
                    .foregroundStyle(.tint)
                Text(name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func childPath(named name: String) -> String {
        if path.isEmpty { return name }
        return path.hasSuffix("/") ? path + name : path + "/" + name
    }

    private var folders: [String] {
        entries.compactMap { entry in
            if case .folder(let name) = entry { return name }
            return nil
        }
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private var videos: [VideoItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return entries.compactMap { entry in
            if case .video(let item) = entry { return item }
            return nil
        }
        .filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        .sorted(by: videosAreSorted)
    }

    private func videosAreSorted(_ lhs: VideoItem, _ rhs: VideoItem) -> Bool {
        let result: ComparisonResult
        switch sortField {
        case .name:
            result = lhs.name.localizedStandardCompare(rhs.name)
        case .size:
            if lhs.sizeBytes == nil || rhs.sizeBytes == nil {
                if lhs.sizeBytes != rhs.sizeBytes { return lhs.sizeBytes != nil }
                result = .orderedSame
            } else {
                result = lhs.sizeBytes! < rhs.sizeBytes! ? .orderedAscending :
                    lhs.sizeBytes! > rhs.sizeBytes! ? .orderedDescending : .orderedSame
            }
        case .modifiedAt:
            if lhs.modifiedAt == nil || rhs.modifiedAt == nil {
                if lhs.modifiedAt != rhs.modifiedAt { return lhs.modifiedAt != nil }
                result = .orderedSame
            } else {
                result = lhs.modifiedAt! < rhs.modifiedAt! ? .orderedAscending :
                    lhs.modifiedAt! > rhs.modifiedAt! ? .orderedDescending : .orderedSame
            }
        }

        if result == .orderedSame {
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        return sortAscending ? result == .orderedAscending : result == .orderedDescending
    }

    private var emptyDescription: String {
        if let error { return error }
        return app.settings.isConfigured ? "点按刷新，或下拉重新读取资料库" : "先到设置里填写 SMB 服务器和共享"
    }
}

private enum VideoSortField: String, Hashable {
    case name
    case size
    case modifiedAt
}

private struct VideoCard: View {
    let item: VideoItem
    let thumbnailProvider: ThumbnailProvider
    let open: () -> Void
    @State private var thumbnail: UIImage?

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 8) {
                Color(uiColor: .secondarySystemFill)
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .overlay {
                        if let thumbnail {
                            Image(uiImage: thumbnail)
                                .resizable()
                                .scaledToFill()
                                .accessibilityHidden(true)
                        } else {
                            Image(systemName: "film")
                                .font(.largeTitle)
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                Text(item.name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if !caption.isEmpty {
                    Text(caption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            .contentShape(RoundedRectangle(cornerRadius: 14))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(item.name)
            .accessibilityValue(caption)
        }
        .buttonStyle(.plain)
        .task(id: item) {
            thumbnail = await thumbnailProvider.thumbnail(for: item)
        }
    }

    private var caption: String {
        let size = item.sizeBytes.map {
            ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
        }
        let date = item.modifiedAt?.formatted(date: .abbreviated, time: .shortened)
        return [size, date].compactMap { $0 }.joined(separator: "，")
    }
}
