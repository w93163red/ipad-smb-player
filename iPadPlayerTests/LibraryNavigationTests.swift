import Testing
@testable import iPadPlayer

@Suite("Library navigation and breadcrumbs")
struct LibraryNavigationTests {
    @Test("dismissing settings keeps the folder path and reloads in place")
    func settingsDismissPreservesPath() {
        var state = LibraryNavigationState()
        state.path = [FolderRoute(path: "Movies"), FolderRoute(path: "Movies/SciFi")]
        let token = state.reloadToken
        state.settingsDismissed()
        #expect(state.path.map(\.path) == ["Movies", "Movies/SciFi"])
        #expect(state.reloadToken == token + 1)
    }

    @Test("breadcrumbs expose every level with root as level one")
    func breadcrumbDepth() {
        let path = [
            FolderRoute(path: "Movies"),
            FolderRoute(path: "Movies/SciFi"),
            FolderRoute(path: "Movies/SciFi/2026"),
        ]
        let items = FileBreadcrumb.items(rootTitle: "资料库", folderPath: path)
        #expect(items.map(\.title) == ["资料库", "Movies", "SciFi", "2026"])
        #expect(items.map(\.depth) == [1, 2, 3, 4])
        #expect(items.map(\.isCurrent) == [false, false, false, true])
    }

    @Test("selecting an ancestor truncates the navigation path")
    func selectingAncestor() {
        let path = [
            FolderRoute(path: "Movies"),
            FolderRoute(path: "Movies/SciFi"),
            FolderRoute(path: "Movies/SciFi/2026"),
        ]
        let items = FileBreadcrumb.items(folderPath: path)
        #expect(FileBreadcrumb.path(selecting: items[0], from: path).isEmpty)
        #expect(FileBreadcrumb.path(selecting: items[2], from: path).map(\.path) ==
                ["Movies", "Movies/SciFi"])
        #expect(FileBreadcrumb.path(selecting: items[3], from: path).map(\.path) ==
                path.map(\.path))
    }
}
