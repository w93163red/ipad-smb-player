import Foundation

struct FolderRoute: Hashable {
    let path: String
}

struct LibraryNavigationState: Equatable {
    var path: [FolderRoute] = []
    var reloadToken = 0

    mutating func settingsDismissed() {
        reloadToken &+= 1
    }
}

struct FileBreadcrumb: Identifiable, Equatable {
    let title: String
    /// Number of folder routes to keep after selecting this item.
    let targetDepth: Int
    /// One-based visible level, with the library root at level one.
    let depth: Int
    let isCurrent: Bool

    var id: Int { depth }

    static func items(rootTitle: String = "资料库",
                      folderPath: [FolderRoute]) -> [FileBreadcrumb] {
        var result = [
            FileBreadcrumb(
                title: rootTitle,
                targetDepth: 0,
                depth: 1,
                isCurrent: folderPath.isEmpty
            ),
        ]
        for (index, route) in folderPath.enumerated() {
            result.append(
                FileBreadcrumb(
                    title: (route.path as NSString).lastPathComponent,
                    targetDepth: index + 1,
                    depth: index + 2,
                    isCurrent: index == folderPath.count - 1
                )
            )
        }
        return result
    }

    static func path(selecting item: FileBreadcrumb,
                     from folderPath: [FolderRoute]) -> [FolderRoute] {
        Array(folderPath.prefix(max(0, min(item.targetDepth, folderPath.count))))
    }
}
