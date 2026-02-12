import AppKit
import Combine
import Foundation
import OSLog
import UniformTypeIdentifiers
import WebKit

struct NodeMeta: Codable {
    var type: String
    var filePath: String?
    var fileModifiedAt: TimeInterval?
}

enum AgentAccessLevel: String, Codable, CaseIterable, Identifiable {
    case readOnly
    case workspaceWrite
    case fullAccess

    var id: String { rawValue }

    var title: String {
        switch self {
        case .readOnly: return "Read-only"
        case .workspaceWrite: return "Workspace write"
        case .fullAccess: return "Full access"
        }
    }
}

struct AgentHistoryItem: Identifiable, Hashable {
    let id: String
    let timestamp: String
    let promptPreview: String
    let status: AgentTaskStatus
    let nodeIds: [String]
}

enum AgentTaskStatus: String, Codable, Hashable {
    case complete
    case running
    case failed
}

struct ProjectTreeItem: Identifiable, Hashable {
    let id: String
    let name: String
    let relativePath: String
    let isDirectory: Bool
    var children: [ProjectTreeItem]?
    var isTruncatedDepth: Bool = false
}

struct RecentProject: Codable, Identifiable, Hashable {
    var name: String
    var path: String
    var lastOpened: Date
    var nodeCount: Int?
    var id: String { path }
}

private struct ProjectWindowFrame: Codable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double
}

private struct ProjectViewState: Codable {
    var lastOpenedFiles: [String]
    var lastActiveTab: String
    var windowFrame: ProjectWindowFrame?
    var sidebarWidth: Double
    var agentPanelWidth: Double
    var agentPanelVisible: Bool
    var sidebarVisible: Bool?
    var terminalVisible: Bool?
}

private struct WorkspaceFileLink: Codable {
    let nodeId: String
    let path: String
    let relation: String
}

private struct AgentTaskRecord: Codable {
    let id: String
    let prompt: String
    let inputNodeIds: [String]
    let outputNodeId: String?
    let outputNodeIds: [String]?
    let timestamp: String
    let exitCode: Int
}

private struct Workspace: Codable {
    var format: String?
    var version: Int?
    var workspaceName: String?
    var savedAt: String?
    var canvasSnapshot: JSONValue?
    var nodeMeta: [String: NodeMeta]
    var agentTasks: [AgentTaskRecord]?
    var fileLinks: [WorkspaceFileLink]?
    var projectRootPath: String?
    var agentAccessLevel: AgentAccessLevel?
}

private struct LegacyWorkspace: Codable {
    var nodes: [LegacyCanvasNode]
}

private struct LegacyCanvasNode: Codable {
    let id: String
    let type: String
    let label: String
    let filePath: String
    var content: String
    var x: Double
    var y: Double
}

private struct FileNodeState {
    let label: String
    let content: String?
    let filePath: String
    let extensionHint: String
    let lineCount: Int?
    let status: String
    let subtitle: String?
    let notice: String?
    let modifiedAt: TimeInterval?
}

private struct OutboundNode {
    let id: String
    let type: String
    let label: String
    let content: String
    let filePath: String?
    let timestamp: String?
    let fileState: FileNodeState?
    let x: Double
    let y: Double
    let noteColor: String?
    let taskMissingDependencies: Int?

    init(
        id: String,
        type: String,
        label: String,
        content: String,
        filePath: String?,
        timestamp: String?,
        fileState: FileNodeState?,
        x: Double,
        y: Double,
        noteColor: String? = nil,
        taskMissingDependencies: Int? = nil
    ) {
        self.id = id
        self.type = type
        self.label = label
        self.content = content
        self.filePath = filePath
        self.timestamp = timestamp
        self.fileState = fileState
        self.x = x
        self.y = y
        self.noteColor = noteColor
        self.taskMissingDependencies = taskMissingDependencies
    }
}

private struct SelectedNodeContext: Codable {
    let id: String
    let type: String
    let label: String?
    let content: String?
    let filePath: String?
    let x: Double?
    let y: Double?
    let w: Double?
    let h: Double?
}

private struct ActiveAgentTask {
    let id: String
    let prompt: String
    let agentType: String
    let inputNodeIds: [String]
    let selectedNodes: [SelectedNodeContext]
    let fileSnapshots: [TrackedFileSnapshot]
    let taskFileRelativePath: String?
    let taskInputFiles: [String]
    let baselineProjectFiles: Set<String>
}

private struct TrackedFileSnapshot {
    let nodeId: String
    let path: String
    let content: String
    let lineCount: Int
}

private struct CanvasLayoutNode: Codable {
    var x: Double
    var y: Double
    var width: Double?
    var collapsed: Bool?
}

private struct CanvasLayoutGroup: Codable {
    var name: String
    var files: [String]
    var color: String?
    var bounds: [String: Double]?
}

private struct CanvasLayoutState: Codable {
    var version: Int?
    var camera: CanvasLayoutCamera?
    var nodes: [String: CanvasLayoutNode]
    var groups: [CanvasLayoutGroup]
    var pinnedContext: [String]
    var instructions: [[String: JSONValue]]?

    init(
        version: Int? = 1,
        camera: CanvasLayoutCamera? = nil,
        nodes: [String: CanvasLayoutNode] = [:],
        groups: [CanvasLayoutGroup] = [],
        pinnedContext: [String] = [],
        instructions: [[String: JSONValue]]? = nil
    ) {
        self.version = version
        self.camera = camera
        self.nodes = nodes
        self.groups = groups
        self.pinnedContext = pinnedContext
        self.instructions = instructions
    }
}

private struct CanvasLayoutCamera: Codable {
    var x: Double
    var y: Double
    var z: Double
}

private struct QueuedLayoutInstruction {
    let payload: [String: JSONValue]
    let queuedAt: Date
}

private enum JSONValue: Codable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else if container.decodeNil() {
            self = .null
        } else {
            throw DecodingError.dataCorruptedError(
                in: container, debugDescription: "Unsupported JSON value")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }

    init?(any: Any) {
        switch any {
        case let value as String:
            self = .string(value)
        case let value as NSNumber:
            if CFGetTypeID(value) == CFBooleanGetTypeID() {
                self = .bool(value.boolValue)
            } else {
                self = .number(value.doubleValue)
            }
        case let value as [String: Any]:
            var mapped: [String: JSONValue] = [:]
            for (k, v) in value {
                guard let item = JSONValue(any: v) else { return nil }
                mapped[k] = item
            }
            self = .object(mapped)
        case let value as [Any]:
            var mapped: [JSONValue] = []
            for item in value {
                guard let cast = JSONValue(any: item) else { return nil }
                mapped.append(cast)
            }
            self = .array(mapped)
        case is NSNull:
            self = .null
        default:
            return nil
        }
    }

    var any: Any {
        switch self {
        case .string(let value): return value
        case .number(let value): return value
        case .bool(let value): return value
        case .object(let value): return value.mapValues { $0.any }
        case .array(let value): return value.map { $0.any }
        case .null: return NSNull()
        }
    }

    var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    var doubleValue: Double? {
        if case .number(let value) = self { return value }
        return nil
    }

    var arrayValue: [JSONValue]? {
        if case .array(let value) = self { return value }
        return nil
    }

    var stringArrayValue: [String]? {
        guard let values = arrayValue else { return nil }
        return values.compactMap { $0.stringValue }
    }
}

@MainActor
final class BridgeController: NSObject, WKScriptMessageHandler, ObservableObject {
    private static let logger = Logger(subsystem: "ContextCanvas", category: "Bridge")
    private static let workspaceFormat = "context-canvas-agent-workspace"
    private static let workspaceVersion = 1
    private static let currentProjectDefaultsKey = "currentProject"
    private static let recentProjectsDefaultsKey = "recentProjects"
    static let editorFileDidChangeNotification = Notification.Name(
        "ContextCanvasEditorFileDidChange")
    weak var webView: WKWebView?
    var persistentCanvasWebView: WKWebView?

    @Published private(set) var selectedNodeCount = 0
    @Published private(set) var nodeCount = 0
    @Published private(set) var agentStatus = "Idle"
    @Published var isAgentPanelVisible = true
    @Published var isShortcutOverlayVisible = false
    @Published private(set) var taskHistory: [AgentHistoryItem] = []
    @Published private(set) var workspaceDisplayName = "Untitled Canvas"
    @Published private(set) var canvasLoadError: String?
    @Published private(set) var searchFocusNonce = 0
    @Published private(set) var agentAccessLevel: AgentAccessLevel = .workspaceWrite
    @Published private(set) var projectRootPath: String?
    @Published private(set) var hasOpenProject = false
    @Published var isProjectSwitcherPresented = false
    @Published private(set) var recentProjects: [RecentProject] = []
    @Published var isFileTreeVisible = true
    @Published var isBottomTerminalVisible = false
    @Published private(set) var isFileNodesVisible = true
    @Published private(set) var isNoteNodesVisible = false
    @Published private(set) var isAgentOutputNodesVisible = false
    @Published private(set) var selectedFileNodeCount = 0
    @Published private(set) var pinnedContextFiles: [String] = []
    @Published private(set) var projectFileTree: [ProjectTreeItem] = []
    @Published private(set) var projectFileCount = 0
    @Published private(set) var highlightedProjectFiles: Set<String> = []
    @Published private(set) var movedProjectWarning = false

    let terminalController = TerminalController()
    var onOpenFileRequest: ((String) -> Void)?
    var onPinnedContextChanged: (([String]) -> Void)?
    var onOpenDirectoryRequest: ((String) -> Void)?
    var projectTabStateProvider: (() -> (files: [String], active: String))?

    private var nodeMeta: [String: NodeMeta] = [:]
    private var canvasSnapshot: JSONValue?
    private var agentTasks: [AgentTaskRecord] = []
    private var selectedNodeIds: [String] = []
    private var legacyNodes: [LegacyCanvasNode] = []
    private var queuedNodes: [OutboundNode] = []
    private var isReady = false
    private var isHydrating = false
    private var pendingSave: DispatchWorkItem?
    private var hasUnsavedChanges = false
    private var currentWorkspaceURL: URL?
    private var canvasReadyWatchdog: DispatchWorkItem?
    private var activeTask: ActiveAgentTask?
    private var terminateObserver: NSObjectProtocol?
    private var knownProjectFiles: Set<String> = []
    private var expandedTreeDepthPaths: Set<String> = []
    private var layoutState = CanvasLayoutState()
    private var pendingLayoutSave: DispatchWorkItem?
    private var pendingProjectStateSave: DispatchWorkItem?
    private var pendingNoteWrites: [String: DispatchWorkItem] = [:]
    private var queuedLayoutInstructions: [QueuedLayoutInstruction] = []
    private var shouldRunInitialAutoLayout = false
    private var pendingSelectionPublish: DispatchWorkItem?
    private var pendingSelectionNodeIDs: [String]?
    private var pendingNodesUpdatedPublish: DispatchWorkItem?
    private var pendingNodesUpdatedPayload: [String: Any]?
    private var standaloneAgentProcess: Process?
    private let tempContextDirectory = URL(
        fileURLWithPath: "/tmp/context-canvas", isDirectory: true)
    private let folderNodePrefix = "__folder__/"
    private var directoryLabelsPayload: [[String: Any]] = []
    private lazy var fileWatcher = FileWatcher { [weak self] nodeId, event in
        Task { @MainActor in
            self?.handleFileWatcherEvent(nodeId: nodeId, event: event)
        }
    }
    private lazy var projectWatcher = ProjectDirectoryWatcher(
        shouldWatchDirectory: { [weak self] relative in
            self?.shouldWatchDirectory(relativePath: relative) ?? true
        },
        onBatchEvents: { [weak self] changedPaths in
            Task { @MainActor in
                self?.handleProjectDirectoryEvents(changedPaths)
            }
        }
    )

    private static func storedCurrentProjectPath() -> String? {
        let raw = UserDefaults.standard.string(forKey: currentProjectDefaultsKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let raw, !raw.isEmpty else { return nil }
        return raw
    }

    private static func loadRecentProjects() -> [RecentProject] {
        guard
            let data = UserDefaults.standard.data(forKey: recentProjectsDefaultsKey),
            let decoded = try? JSONDecoder().decode([RecentProject].self, from: data)
        else { return [] }
        return decoded.sorted(by: { $0.lastOpened > $1.lastOpened })
    }

    var projectRootURL: URL? {
        guard let path = validatedProjectRootPath() else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    var projectDirectoryButtonTitle: String {
        guard let path = validatedProjectRootPath() else { return "Project Dir..." }
        return "Project: \(URL(fileURLWithPath: path).lastPathComponent)"
    }

    var projectRootBadgeTitle: String {
        guard let path = validatedProjectRootPath() else { return "(unset)" }
        return URL(fileURLWithPath: path).lastPathComponent
    }

    var windowTitle: String {
        guard let path = validatedProjectRootPath() else { return "Context Canvas" }
        let project = URL(fileURLWithPath: path).lastPathComponent
        return "\(project) — Context Canvas"
    }

    var recentProjectsPreview: [RecentProject] {
        Array(recentProjects.prefix(10))
    }

    var toolbarNodeSummary: String {
        let taskCount = nodeMeta.values.filter { $0.type == "task" }.count
        let runningCount = taskHistory.filter { $0.status == .running }.count
        if taskCount > 0 {
            return "\(nodeCount) nodes · \(taskCount) tasks · \(runningCount) running"
        }
        return "\(nodeCount) nodes · \(selectedNodeCount) selected"
    }

    override init() {
        super.init()
        currentWorkspaceURL = defaultWorkspaceURL()
        ensureWorkspaceDirectoryExists()
        recentProjects = Self.loadRecentProjects()
        projectRootPath = Self.storedCurrentProjectPath()
        if validatedProjectRootPath() == nil {
            projectRootPath = nil
            UserDefaults.standard.removeObject(forKey: Self.currentProjectDefaultsKey)
        }
        configureProjectRoot()
        hasOpenProject = validatedProjectRootPath() != nil
        isProjectSwitcherPresented = !hasOpenProject
        if let rootPath = validatedProjectRootPath() {
            touchRecentProject(path: rootPath, nodeCount: nil)
            restoreProjectViewState(rootPath: rootPath)
        }
        nodeCount = nodeMeta.count
        rebuildTaskHistory()
        updateWorkspaceDisplayName()
        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.saveProjectStateNow()
                self?.cleanupTempContextFiles()
            }
        }
    }

    deinit {
        canvasReadyWatchdog?.cancel()
        if let terminateObserver {
            NotificationCenter.default.removeObserver(terminateObserver)
        }
    }

    func addFiles(_ urls: [URL], at point: CGPoint?) {
        let origin = point ?? centerPoint()
        let validURLs = urls.compactMap { normalizedInputURL(for: $0) }
        if validURLs.isEmpty {
            if let directory = urls.first(where: isDirectoryURL) {
                _ = openProject(at: directory)
            }
            return
        }
        if projectRootPath == nil, let first = validURLs.first {
            let rootURL =
                (try? first.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                ? first : first.deletingLastPathComponent()
            _ = openProject(at: rootURL)
        }
        for (index, url) in validURLs.enumerated() {
            let y = origin.y + CGFloat(index) * 20
            if let relativePath = relativePath(forAbsolutePath: url.path) {
                addOrRevealProjectFileNode(
                    relativePath: relativePath,
                    explicitPosition: CGPoint(x: origin.x, y: y)
                )
                highlightedProjectFiles.remove(relativePath)
            } else {
                let node = makeFileNode(url: url, x: origin.x, y: y)
                nodeMeta[node.id] = NodeMeta(
                    type: "file",
                    filePath: url.path,
                    fileModifiedAt: node.fileState?.modifiedAt
                )
                fileWatcher.watch(nodeId: node.id, path: url.path)
                if isReady {
                    sendAddNode(node)
                } else {
                    queuedNodes.append(node)
                }
            }
        }
        nodeCount = nodeMeta.count
        scheduleSave()
        scheduleLayoutSave()
    }

    private func isDirectoryURL(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    func refreshFiles(onlyChanged: Bool) {
        if !isReady {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.refreshFiles(onlyChanged: onlyChanged)
            }
            return
        }

        var didRefresh = false
        for id in nodeMeta.keys.sorted() {
            if refreshFileNode(id: id, onlyIfChanged: onlyChanged, animate: false) {
                didRefresh = true
            }
        }
        if didRefresh { scheduleSave() }
    }

    func filterNodes(query: String) {
        send([
            "type": "filterNodes",
            "payload": ["query": query],
        ])
    }

    func toggleAgentPanel() {
        isAgentPanelVisible.toggle()
        scheduleProjectStateSave()
    }

    func toggleFileTree() {
        isFileTreeVisible.toggle()
        scheduleProjectStateSave()
    }

    func toggleBottomTerminal() {
        isBottomTerminalVisible.toggle()
        scheduleProjectStateSave()
    }

    func toggleCanvasSolo() {
        let shouldHideChrome = isFileTreeVisible || isAgentPanelVisible
        isFileTreeVisible = !shouldHideChrome
        isAgentPanelVisible = !shouldHideChrome
        scheduleProjectStateSave()
    }

    func zoomCanvasIn() {
        guard let webView else { return }
        webView.setMagnification(min(3, webView.magnification + 0.1), centeredAt: .zero)
    }

    func zoomCanvasOut() {
        guard let webView else { return }
        webView.setMagnification(max(0.5, webView.magnification - 0.1), centeredAt: .zero)
    }

    func zoomCanvasReset() {
        webView?.setMagnification(1, centeredAt: .zero)
    }

    func presentProjectSwitcher() {
        isProjectSwitcherPresented = true
    }

    func dismissProjectSwitcher() {
        guard hasOpenProject else { return }
        isProjectSwitcherPresented = false
    }

    func relinkProjectDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "Relink"
        if panel.runModal() == .OK, let selected = panel.url {
            _ = openProject(at: selected)
        }
    }

    func closeProjectRoot() {
        closeProject()
    }

    func closeProject() {
        guard hasOpenProject else { return }
        if activeTask != nil {
            let alert = NSAlert()
            alert.messageText = "An agent is still running."
            alert.informativeText = "Close this project anyway?"
            alert.addButton(withTitle: "Wait")
            alert.addButton(withTitle: "Close")
            if alert.runModal() != .alertSecondButtonReturn {
                return
            }
        }
        saveLayoutState()
        saveProjectStateNow()
        clearWorkspaceState()
        send(["type": "clearCanvas", "payload": [:]])
        setProjectRoot(nil)
        hasOpenProject = false
        isProjectSwitcherPresented = true
        UserDefaults.standard.removeObject(forKey: Self.currentProjectDefaultsKey)
    }

    @discardableResult
    func openProject(at url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        let path = url.standardizedFileURL.path
        guard
            FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
            isDirectory.boolValue
        else { return false }

        let previousPath = validatedProjectRootPath()
        if hasOpenProject {
            saveLayoutState()
            saveProjectStateNow()
        }
        if previousPath != path {
            clearWorkspaceState()
            send(["type": "clearCanvas", "payload": [:]])
        }
        setProjectRoot(path)
        UserDefaults.standard.set(path, forKey: Self.currentProjectDefaultsKey)
        hasOpenProject = true
        isProjectSwitcherPresented = false
        touchRecentProject(path: path, nodeCount: nodeCount)
        restoreProjectViewState(rootPath: path)
        return true
    }

    func openRecentProject(_ project: RecentProject) {
        let url = URL(fileURLWithPath: project.path, isDirectory: true)
        if !openProject(at: url) {
            removeRecentProject(path: project.path)
        }
    }

    func removeRecentProject(path: String) {
        recentProjects.removeAll { $0.path == path }
        persistRecentProjects()
    }

    func clearRecentProjects() {
        recentProjects = []
        UserDefaults.standard.removeObject(forKey: Self.recentProjectsDefaultsKey)
    }

    func revealProjectInFinder(path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    func saveCurrentProjectNow() {
        saveWorkspaceNow()
        saveLayoutState()
        saveProjectStateNow()
    }

    func projectStateChanged() {
        scheduleProjectStateSave()
    }

    func createProjectDirectory() {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "New Project"
        panel.prompt = "Create Project"
        guard panel.runModal() == .OK, let target = panel.url else { return }
        do {
            try FileManager.default.createDirectory(
                at: target,
                withIntermediateDirectories: true,
                attributes: nil
            )
        } catch {
            return
        }
        _ = openProject(at: target)
    }

    func isFileOnCanvas(relativePath: String) -> Bool {
        nodeMeta[relativePath] != nil
    }

    func fileURLForRelativePath(_ relativePath: String) -> URL? {
        guard
            let root = validatedProjectRootPath(),
            !relativePath.isEmpty
        else { return nil }
        return URL(fileURLWithPath: root, isDirectory: true).appendingPathComponent(relativePath)
    }

    func openFileFromTree(relativePath: String) {
        guard !relativePath.isEmpty else { return }
        if isFileOnCanvas(relativePath: relativePath) {
            send(["type": "highlightNodes", "payload": ["nodeIds": [relativePath]]])
            return
        }
        guard let url = fileURLForRelativePath(relativePath) else { return }
        addFiles([url], at: nil)
    }

    func openFileInEditor(relativePath: String) {
        guard let url = fileURLForRelativePath(relativePath) else { return }
        NSWorkspace.shared.open(url)
    }

    func relativePathForURL(_ url: URL) -> String? {
        relativePath(forAbsolutePath: url.standardizedFileURL.path)
    }

    func copyRelativePath(_ relativePath: String) {
        copyToPasteboard(relativePath)
    }

    func selectedCanvasFileRelativePaths() -> [String] {
        selectedFilePaths(from: selectedNodeIds)
    }

    func setPinnedContextFiles(_ files: [String]) {
        let unique = Array(Set(files.filter { !$0.isEmpty })).sorted()
        guard unique != pinnedContextFiles else { return }
        pinnedContextFiles = unique
        layoutState.pinnedContext = unique
        scheduleLayoutSave()
        send([
            "type": "setPinnedContext",
            "payload": ["files": unique],
        ])
        refreshPinnedBadges()
    }

    func expandTruncatedDirectory(relativePath: String) {
        guard !relativePath.isEmpty else { return }
        guard expandedTreeDepthPaths.insert(relativePath).inserted else { return }
        rescanProjectTreeAndFiles()
    }

    @discardableResult
    func runSelectedTaskIfAny() -> Bool {
        guard let taskNodeID = selectedNodeIds.first(where: { nodeMeta[$0]?.type == "task" }) else {
            return false
        }
        runTaskNode(nodeId: taskNodeID)
        return true
    }

    func showShortcutOverlay() {
        isShortcutOverlayVisible = true
    }

    func hideShortcutOverlay() {
        isShortcutOverlayVisible = false
    }

    func requestSearchFocus() {
        searchFocusNonce += 1
    }

    func setFileNodesVisible(_ visible: Bool) {
        guard isFileNodesVisible != visible else { return }
        isFileNodesVisible = visible
        sendCanvasVisibility()
    }

    func setNoteNodesVisible(_ visible: Bool) {
        guard isNoteNodesVisible != visible else { return }
        isNoteNodesVisible = visible
        sendCanvasVisibility()
    }

    func setAgentOutputNodesVisible(_ visible: Bool) {
        guard isAgentOutputNodesVisible != visible else { return }
        isAgentOutputNodesVisible = visible
        sendCanvasVisibility()
    }

    func undoCanvas() {
        send(["type": "undo", "payload": [:]])
    }

    func redoCanvas() {
        send(["type": "redo", "payload": [:]])
    }

    func spaceSelectionHorizontally() {
        send(["type": "spaceSelection", "payload": ["axis": "horizontal"]])
    }

    func spaceSelectionVertically() {
        send(["type": "spaceSelection", "payload": ["axis": "vertical"]])
    }

    func arrangeSelectionGrid() {
        send(["type": "arrangeSelection", "payload": ["layout": "grid"]])
    }

    func arrangeByFileType() {
        send(["type": "arrangeByFileType", "payload": [:]])
    }

    func autoLayoutSmart() {
        send(["type": "autoLayoutSmart", "payload": [:]])
    }

    func groupSelectedNodes() {
        let alert = NSAlert()
        alert.messageText = "Group Selected Nodes"
        alert.informativeText = "Enter a group name."
        let textField = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        textField.stringValue = "Group"
        alert.accessoryView = textField
        alert.addButton(withTitle: "Group")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = textField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let files = selectedNodeIds
        layoutState.groups.removeAll { $0.name == name }
        layoutState.groups.append(
            CanvasLayoutGroup(name: name, files: files, color: "#BBDEFB", bounds: nil)
        )
        scheduleLayoutSave()
        send([
            "type": "groupSelected",
            "payload": ["name": name, "color": "#BBDEFB"],
        ])
    }

    func saveWorkspaceNow() {
        pendingSave?.cancel()
        saveWorkspace()
    }

    func openWorkspace() {
        guard confirmDiscardOrSaveForNewWorkspace() else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [UTType.json]
        panel.prompt = "Open Workspace"
        panel.directoryURL = currentWorkspaceURL?.deletingLastPathComponent()
        guard panel.runModal() == .OK, let selectedURL = panel.url else { return }
        _ = loadWorkspace(from: selectedURL)
        restoreWorkspaceAfterLoad()
    }

    func newWorkspace() {
        guard confirmDiscardOrSaveForNewWorkspace() else { return }
        clearWorkspaceState()
        let base = defaultWorkspaceDirectoryURL()
        let fileName = "Untitled-\(timestampForFileName()).contextcanvas.json"
        currentWorkspaceURL = base.appendingPathComponent(fileName)
        updateWorkspaceDisplayName()
        seedOnboardingIfNeeded()
        restoreWorkspaceAfterLoad()
        scheduleSave()
    }

    func highlightTask(taskId: String) {
        guard let item = taskHistory.first(where: { $0.id == taskId }) else { return }
        send(["type": "highlightNodes", "payload": ["nodeIds": item.nodeIds]])
    }

    func requestTaskDispatch(prompt: String, accessLevel: AgentAccessLevel? = nil) {
        let cleanPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanPrompt.isEmpty else { return }
        guard isReady else {
            agentStatus = "Canvas not ready"
            Self.logger.error("requestTaskDispatch aborted: canvas not ready")
            return
        }
        let resolvedAccess = accessLevel ?? agentAccessLevel
        Self.logger.debug(
            "requestTaskDispatch promptLength=\(cleanPrompt.count, privacy: .public), selected=\(self.selectedNodeIds.count, privacy: .public), access=\(resolvedAccess.rawValue, privacy: .public)"
        )
        let selectedNodes = selectedNodesFromSnapshot(nodeIds: selectedNodeIds)
        dispatchTask(
            prompt: cleanPrompt,
            inputNodeIds: selectedNodeIds,
            selectedNodes: selectedNodes,
            accessLevel: resolvedAccess,
            agentType: inferredAgentType(for: cleanPrompt)
        )
    }

    func runStandaloneAgentPrompt(
        prompt: String,
        contextRelativeFiles: [String],
        agentType: String,
        completion: @escaping (Int, String) -> Void
    ) {
        guard validatedProjectRootPath() != nil else {
            completion(1, "No project open")
            return
        }
        let contextFiles = contextRelativeFiles.compactMap { relative -> String? in
            fileURLForRelativePath(relative)?.path
        }
        let command = buildCodexCommand(
            prompt: prompt,
            files: contextFiles,
            accessLevel: agentAccessLevel,
            agentType: agentType
        )
        let rootPath = validatedProjectRootPath()
        let env = ProcessInfo.processInfo.environment
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-lc", command]
            process.environment = env
            if let rootPath {
                process.currentDirectoryURL = URL(fileURLWithPath: rootPath, isDirectory: true)
            }
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            do {
                try process.run()
                Task { @MainActor [weak self] in
                    self?.standaloneAgentProcess = process
                }
                let timeoutAt = Date().addingTimeInterval(300)
                var timedOut = false
                while process.isRunning {
                    if Date() >= timeoutAt {
                        timedOut = true
                        process.terminate()
                        break
                    }
                    Thread.sleep(forTimeInterval: 0.2)
                }
                process.waitUntilExit()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                let raw =
                    String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
                let code = timedOut ? 124 : Int(process.terminationStatus)
                let finalRaw: String
                if timedOut {
                    finalRaw =
                        raw
                        + "\n\nAgent may be stuck. [Cancel]"
                } else {
                    finalRaw = raw
                }
                Task { @MainActor in
                    self.standaloneAgentProcess = nil
                    completion(code, finalRaw.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            } catch {
                Task { @MainActor in
                    self.standaloneAgentProcess = nil
                    completion(1, "Failed to run Codex: \(error.localizedDescription)")
                }
            }
        }
    }

    func cancelStandaloneAgentRun() {
        guard let process = standaloneAgentProcess, process.isRunning else { return }
        process.terminate()
    }

    func sendTerminalInput(_ value: String) {
        guard !value.isEmpty else { return }
        Self.logger.debug("sendTerminalInput count=\(value.count, privacy: .public)")
        terminalController.sendUserInput(value)
    }

    func setAgentAccessLevel(_ level: AgentAccessLevel) {
        guard agentAccessLevel != level else { return }
        agentAccessLevel = level
        scheduleSave()
    }

    func pickProjectDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Open Project"
        panel.directoryURL = projectRootURL
        guard panel.runModal() == .OK, let selectedURL = panel.url else { return }
        _ = openProject(at: selectedURL)
    }

    func pickProjectFile() -> String? {
        guard let rootURL = projectRootURL else { return nil }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = rootURL
        panel.prompt = "Open File"
        guard panel.runModal() == .OK, let selectedURL = panel.url else { return nil }
        return relativePathForURL(selectedURL)
    }

    func createProjectFile(relativeDirectory: String? = nil) -> String? {
        guard let rootURL = projectRootURL else { return nil }
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "untitled.txt"
        panel.prompt = "Create File"
        if let relativeDirectory,
            !relativeDirectory.isEmpty
        {
            let dir = rootURL.appendingPathComponent(relativeDirectory, isDirectory: true)
            panel.directoryURL = dir
        } else {
            panel.directoryURL = rootURL
        }
        guard panel.runModal() == .OK, let target = panel.url else { return nil }
        let targetPath = target.standardizedFileURL.path
        let rootPath = rootURL.standardizedFileURL.path
        guard targetPath.hasPrefix(rootPath + "/") else { return nil }
        do {
            try FileManager.default.createDirectory(
                at: target.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if !FileManager.default.fileExists(atPath: target.path) {
                try Data().write(to: target, options: .atomic)
            }
        } catch {
            Self.logger.error(
                "Failed to create file: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        guard let relative = relativePathForURL(target) else { return nil }
        highlightedProjectFiles.insert(relative)
        rescanProjectTreeAndFiles()
        DispatchQueue.main.async { [weak self] in
            self?.onOpenFileRequest?(relative)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.highlightedProjectFiles.remove(relative)
        }
        return relative
    }

    func notifyCanvasLoadStarted() {
        canvasLoadError = nil
        isReady = false
        canvasReadyWatchdog?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isReady else { return }
            self.canvasLoadError = "Cannot load canvas. Check your internet connection."
        }
        canvasReadyWatchdog = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: work)
    }

    func notifyCanvasLoadFailed() {
        canvasLoadError = "Cannot load canvas. Check your internet connection."
    }

    func userContentController(
        _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
    ) {
        _ = userContentController
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else {
            Self.logger.warning("Unexpected bridge message payload; ignoring")
            return
        }
        let payload = body["payload"] as? [String: Any] ?? [:]
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            switch type {
            case "ready":
                Self.logger.debug("web bridge ready")
                isReady = true
                canvasLoadError = nil
                canvasReadyWatchdog?.cancel()
                isHydrating = true
                restoreWorkspaceToCanvas()
                sendCanvasVisibility()
                send([
                    "type": "setPinnedContext",
                    "payload": ["files": pinnedContextFiles],
                ])
                if !directoryLabelsPayload.isEmpty {
                    send([
                        "type": "setDirectoryLabels",
                        "payload": ["labels": directoryLabelsPayload],
                    ])
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                    self?.isHydrating = false
                    self?.refreshFiles(onlyChanged: true)
                }
            case "canvasSelectionChanged":
                enqueueSelectionChanged((payload["files"] as? [String] ?? []).sorted())
            case "selectionChanged":
                enqueueSelectionChanged((payload["nodeIds"] as? [String] ?? []).sorted())
            case "nodesUpdated":
                enqueueNodesUpdated(payload)
            case "contextAction":
                handleContextAction(payload)
            case "dispatchTask":
                handleDispatchTask(payload)
            case "deleteSelected":
                let ids = (payload["nodeIds"] as? [String] ?? []).filter { !$0.isEmpty }
                removeNodeIDs(ids)
            default:
                Self.logger.warning("Unhandled bridge message type=\(type, privacy: .public)")
                break
            }
        }
    }

    func send(_ message: [String: Any]) {
        guard
            let data = try? JSONSerialization.data(withJSONObject: message),
            let json = String(data: data, encoding: .utf8)
        else { return }

        webView?.evaluateJavaScript("window.bridge && window.bridge.receive(\(json));")
    }

    private func sendCanvasVisibility() {
        send([
            "type": "setVisibility",
            "payload": [
                "files": isFileNodesVisible,
                "notes": false,
                "agentOutputs": false,
            ],
        ])
    }

    private func enqueueSelectionChanged(_ ids: [String]) {
        pendingSelectionNodeIDs = ids
        pendingSelectionPublish?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let next = self.pendingSelectionNodeIDs else { return }
            self.pendingSelectionNodeIDs = nil
            guard next != self.selectedNodeIds else { return }
            self.selectedNodeIds = next
            if self.selectedNodeCount != next.count {
                self.selectedNodeCount = next.count
            }
            self.recomputeSelectedFileNodeCount()
            Self.logger.debug("selectionChanged count=\(next.count, privacy: .public)")
        }
        pendingSelectionPublish = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01, execute: work)
    }

    private func enqueueNodesUpdated(_ payload: [String: Any]) {
        pendingNodesUpdatedPayload = payload
        pendingNodesUpdatedPublish?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let latest = self.pendingNodesUpdatedPayload else { return }
            self.pendingNodesUpdatedPayload = nil
            self.applyNodesUpdated(latest)
        }
        pendingNodesUpdatedPublish = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03, execute: work)
    }

    private func applyNodesUpdated(_ payload: [String: Any]) {
        if isHydrating { return }

        if let snapshotAny = payload["canvasSnapshot"], let snapshot = JSONValue(any: snapshotAny) {
            canvasSnapshot = snapshot
        }

        if let rawMeta = payload["nodeMeta"] as? [String: Any] {
            let decoded = decodeNodeMeta(rawMeta)
            let merged = mergeNodeMeta(decoded, previous: nodeMeta)
            syncFileWatchers(previous: nodeMeta, next: merged)
            nodeMeta = merged
            if nodeCount != merged.count {
                nodeCount = merged.count
            }
            recomputeSelectedFileNodeCount()
        }

        if let rawCamera = payload["camera"] as? [String: Any],
            let x = asDouble(rawCamera["x"]),
            let y = asDouble(rawCamera["y"]),
            let z = asDouble(rawCamera["z"])
        {
            layoutState.camera = CanvasLayoutCamera(x: x, y: y, z: z)
        }

        if let rawNodes = payload["nodes"] as? [[String: Any]] {
            for raw in rawNodes {
                guard
                    let id = raw["id"] as? String,
                    let x = asDouble(raw["x"]),
                    let y = asDouble(raw["y"])
                else { continue }
                var entry =
                    layoutState.nodes[id]
                    ?? CanvasLayoutNode(x: x, y: y, width: nil, collapsed: nil)
                entry.x = x
                entry.y = y
                layoutState.nodes[id] = entry
            }
            scheduleLayoutSave()
        }

        legacyNodes.removeAll()
        scheduleSave()
    }

    private func handleContextAction(_ payload: [String: Any]) {
        guard let action = payload["action"] as? String else { return }
        switch action {
        case "openFile":
            guard let id = payload["id"] as? String,
                let path = pathForNode(id: id, payload: payload)
            else { return }
            if let relative = relativePath(forAbsolutePath: path) {
                onOpenFileRequest?(relative)
                return
            }
            if knownProjectFiles.contains(id) {
                onOpenFileRequest?(id)
                return
            }
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
        case "copyFilePath":
            guard let id = payload["id"] as? String,
                let path = pathForNode(id: id, payload: payload)
            else { return }
            copyToPasteboard(path)
        case "copyContent":
            guard let content = payload["content"] as? String else { return }
            copyToPasteboard(content)
        case "refreshFile":
            guard let id = payload["id"] as? String else { return }
            _ = refreshFileNode(id: id, onlyIfChanged: false, animate: false)
            scheduleSave()
        case "relinkFile":
            guard let id = payload["id"] as? String else { return }
            relinkFileNode(id: id)
        case "pinToContext":
            guard let id = payload["id"] as? String else { return }
            togglePinnedContext(relativePath: id, isPinned: true)
        case "unpinFromContext":
            guard let id = payload["id"] as? String else { return }
            togglePinnedContext(relativePath: id, isPinned: false)
        case "openFolderInSidebar":
            guard let path = payload["relativePath"] as? String else { return }
            isFileTreeVisible = true
            onOpenDirectoryRequest?(path)
        case "ungroup":
            guard let name = payload["name"] as? String else { return }
            layoutState.groups.removeAll { $0.name == name }
            send([
                "type": "removeVisualGroup",
                "payload": ["name": name],
            ])
            scheduleLayoutSave()
        default:
            break
        }
    }

    private func relinkFileNode(id: String) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let selectedURL = panel.url else { return }
        guard let url = normalizedInputURL(for: selectedURL) else { return }

        let state = loadFileState(url: url, keepExistingOnMissing: false)
        applyFileState(id: id, state: state, animate: false)

        var meta = nodeMeta[id] ?? NodeMeta(type: "file", filePath: nil, fileModifiedAt: nil)
        meta.type = "file"
        meta.filePath = url.path
        meta.fileModifiedAt = state.modifiedAt
        nodeMeta[id] = meta
        fileWatcher.watch(nodeId: id, path: url.path)
        scheduleSave()
    }

    private func pathForNode(id: String, payload: [String: Any]) -> String? {
        if let explicit = payload["filePath"] as? String, !explicit.isEmpty { return explicit }
        return nodeMeta[id]?.filePath
    }

    private func setNoteColor(nodeId: String, color: String) {
        guard let meta = nodeMeta[nodeId], meta.type == "note", let path = meta.filePath else {
            return
        }
        let url = URL(fileURLWithPath: path)
        let raw = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let updated = rewriteNoteMarkdownColor(raw, color: color, fileURL: url)
        do {
            try updated.write(to: url, atomically: true, encoding: .utf8)
            send([
                "type": "updateNodeContent",
                "payload": [
                    "id": nodeId,
                    "content": markdownBodyExcludingFrontMatter(updated),
                    "noteColor": color,
                ],
            ])
            scheduleSave()
        } catch {
            Self.logger.error(
                "Failed to set note color: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func removeNodeIDs(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        for id in ids {
            fileWatcher.unwatch(nodeId: id)
            nodeMeta.removeValue(forKey: id)
            layoutState.nodes.removeValue(forKey: id)
            send(["type": "removeNode", "payload": ["id": id]])
        }
        nodeCount = nodeMeta.count
        selectedNodeIds.removeAll(where: { ids.contains($0) })
        selectedNodeCount = selectedNodeIds.count
        scheduleSave()
        scheduleLayoutSave()
    }

    @discardableResult
    private func refreshFileNode(id: String, onlyIfChanged: Bool, animate: Bool) -> Bool {
        guard var meta = nodeMeta[id], meta.type == "file", let path = meta.filePath else {
            return false
        }

        let fileURL = URL(fileURLWithPath: path)
        let state = loadFileState(url: fileURL, keepExistingOnMissing: true)
        if onlyIfChanged && meta.fileModifiedAt != nil && meta.fileModifiedAt == state.modifiedAt {
            return false
        }

        applyFileState(id: id, state: state, animate: animate)
        meta.fileModifiedAt = state.modifiedAt
        nodeMeta[id] = meta

        if state.status == "missing" || !isRegularFile(url: fileURL) {
            fileWatcher.unwatch(nodeId: id)
        } else {
            fileWatcher.watch(nodeId: id, path: path)
        }
        return true
    }

    private func applyFileState(id: String, state: FileNodeState, animate: Bool) {
        var payload: [String: Any] = [
            "id": id,
            "label": state.label,
            "filePath": state.filePath,
            "extensionHint": state.extensionHint,
            "status": state.status,
            "subtitle": state.subtitle ?? "",
            "notice": state.notice ?? "",
            "pinned": pinnedContextFiles.contains(id),
        ]
        if let content = state.content {
            payload["content"] = content
        }
        if let lineCount = state.lineCount {
            payload["lineCount"] = lineCount
        }
        send([
            "type": "updateNodeContent",
            "payload": payload,
        ])
        if animate {
            send([
                "type": "animateNode",
                "payload": ["id": id],
            ])
        }
    }

    private func togglePinnedContext(relativePath: String, isPinned: Bool) {
        guard !relativePath.isEmpty else { return }
        var updated = Set(pinnedContextFiles)
        if isPinned {
            updated.insert(relativePath)
        } else {
            updated.remove(relativePath)
        }
        let sorted = Array(updated).sorted()
        guard sorted != pinnedContextFiles else { return }
        pinnedContextFiles = sorted
        layoutState.pinnedContext = sorted
        scheduleLayoutSave()
        onPinnedContextChanged?(sorted)
        send([
            "type": "setPinnedContext",
            "payload": ["files": sorted],
        ])
        refreshPinnedBadges()
    }

    private func refreshPinnedBadges() {
        for (id, meta) in nodeMeta where meta.type == "file" || meta.type == "folder" {
            send([
                "type": "updateNodeContent",
                "payload": [
                    "id": id,
                    "pinned": pinnedContextFiles.contains(id),
                ],
            ])
        }
    }

    private func handleFileWatcherEvent(nodeId: String, event: FileWatcher.Event) {
        guard let meta = nodeMeta[nodeId] else { return }
        switch event {
        case .write:
            if meta.type == "file" {
                if refreshFileNode(id: nodeId, onlyIfChanged: false, animate: true) {
                    scheduleSave()
                }
                publishEditorFileUpdate(nodeId: nodeId)
                return
            }
            guard let path = meta.filePath else { return }
            let url = URL(fileURLWithPath: path)
            guard FileManager.default.fileExists(atPath: path) else {
                removeNodeIDs([nodeId])
                return
            }
            let raw = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            let content = meta.type == "note" ? markdownBodyExcludingFrontMatter(raw) : raw
            var payload: [String: Any] = ["id": nodeId, "content": content]
            if meta.type == "note" {
                payload["noteColor"] = noteColorFromFrontMatter(raw)
            } else if meta.type == "task" {
                let task = parseTaskMarkdown(raw)
                payload["missingDependencies"] = missingTaskDependencies(for: task)
            }
            send([
                "type": "updateNodeContent",
                "payload": payload,
            ])
            if var next = nodeMeta[nodeId] {
                next.fileModifiedAt = fileModifiedAt(url: url)
                nodeMeta[nodeId] = next
            }
            send(["type": "animateNode", "payload": ["id": nodeId]])
            scheduleSave()
            publishEditorFileUpdate(nodeId: nodeId)
        case .rename, .delete:
            guard let path = meta.filePath else { return }
            let fileURL = URL(fileURLWithPath: path)
            guard FileManager.default.fileExists(atPath: path) else {
                removeNodeIDs([nodeId])
                return
            }
            if meta.type == "file", isRegularFile(url: fileURL) {
                fileWatcher.watch(nodeId: nodeId, path: path)
                if refreshFileNode(id: nodeId, onlyIfChanged: false, animate: true) {
                    scheduleSave()
                }
                return
            }
            if meta.type != "file" {
                fileWatcher.watch(nodeId: nodeId, path: path)
                send(["type": "animateNode", "payload": ["id": nodeId]])
                scheduleSave()
            }
        }
    }

    private func publishEditorFileUpdate(nodeId: String) {
        guard let meta = nodeMeta[nodeId], meta.type == "file", let absolutePath = meta.filePath
        else {
            return
        }
        guard
            let relativePath = knownProjectFiles.contains(nodeId)
                ? nodeId
                : relativePath(forAbsolutePath: absolutePath)
        else { return }
        let content = readTextFromDisk(path: absolutePath) ?? ""
        NotificationCenter.default.post(
            name: Self.editorFileDidChangeNotification,
            object: self,
            userInfo: [
                "relativePath": relativePath,
                "content": content,
            ])
    }

    private func handleDispatchTask(_ payload: [String: Any]) {
        let prompt = (payload["prompt"] as? String ?? "").trimmingCharacters(
            in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }

        let selectedNodes = decodeSelectedNodes(payload["selectedNodes"])
        let inputNodeIds =
            (payload["selectedNodeIds"] as? [String] ?? selectedNodes.map(\.id)).filter {
                !$0.isEmpty
            }
        Self.logger.debug(
            "handleDispatchTask promptLength=\(prompt.count, privacy: .public), selected=\(inputNodeIds.count, privacy: .public)"
        )
        let accessLevel =
            AgentAccessLevel(rawValue: payload["accessLevel"] as? String ?? "") ?? agentAccessLevel
        dispatchTask(
            prompt: prompt,
            inputNodeIds: inputNodeIds,
            selectedNodes: selectedNodes,
            accessLevel: accessLevel,
            agentType: inferredAgentType(for: prompt)
        )
    }

    private func handleCreateNoteAt(_ payload: [String: Any]) {
        guard let rootPath = validatedProjectRootPath() else { return }
        ensureCanvasDirectoryStructure(rootPath: rootPath)
        let x = asDouble(payload["x"]) ?? Double(centerPoint().x)
        let y = asDouble(payload["y"]) ?? Double(centerPoint().y)
        let shortId = String(UUID().uuidString.prefix(8)).lowercased()
        let relativePath = ".canvas/notes/\(shortId).md"
        guard let url = fileURLForRelativePath(relativePath) else { return }
        let body = """
            ---
            title: \(shortId)
            color: yellow
            ---
            New note
            """
        do {
            try body.write(to: url, atomically: true, encoding: .utf8)
            addOrRevealProjectFileNode(
                relativePath: relativePath,
                explicitPosition: CGPoint(x: x, y: y)
            )
            rescanProjectTreeAndFiles()
        } catch {
            Self.logger.error(
                "Failed to create note file: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func handleUpdateNoteFile(_ payload: [String: Any]) {
        guard
            let id = payload["id"] as? String,
            let content = payload["content"] as? String,
            let meta = nodeMeta[id],
            meta.type == "note",
            let path = meta.filePath
        else { return }

        pendingNoteWrites[id]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingNoteWrites[id] = nil
            let url = URL(fileURLWithPath: path)
            let existing = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            let frontMatter =
                self.extractFrontMatter(from: existing)
                    ?? """
                    ---
                    title: \(url.deletingPathExtension().lastPathComponent)
                    color: yellow
                    ---
                    """
            let merged = "\(frontMatter)\n\(content)"
            do {
                try merged.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                Self.logger.error(
                    "Failed to write note file: \(error.localizedDescription, privacy: .public)")
            }
        }
        pendingNoteWrites[id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private func extractFrontMatter(from markdown: String) -> String? {
        let lines = markdown.split(separator: "\n", omittingEmptySubsequences: false).map(
            String.init)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else { return nil }
        var index = 1
        while index < lines.count, lines[index].trimmingCharacters(in: .whitespaces) != "---" {
            index += 1
        }
        guard index < lines.count else { return nil }
        return lines[0...index].joined(separator: "\n")
    }

    private struct ParsedTaskFile {
        var status: String
        var agent: String
        var inputFiles: [String]
        var outputFiles: [String]
        var dependsOn: [String]
        var body: String
    }

    private func parseTaskMarkdown(_ text: String) -> ParsedTaskFile {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else {
            return ParsedTaskFile(
                status: "pending",
                agent: "coder",
                inputFiles: [],
                outputFiles: [],
                dependsOn: [],
                body: text
            )
        }

        var idx = 1
        var status = "pending"
        var agent = "coder"
        var inputFiles: [String] = []
        var outputFiles: [String] = []
        var dependsOn: [String] = []
        var activeList: String?
        while idx < lines.count {
            let raw = lines[idx]
            if raw.trimmingCharacters(in: .whitespaces) == "---" {
                idx += 1
                break
            }
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("- "), let active = activeList {
                let value = String(trimmed.dropFirst(2))
                if active == "input_files" { inputFiles.append(value) }
                if active == "output_files" { outputFiles.append(value) }
                if active == "depends_on" { dependsOn.append(value) }
                idx += 1
                continue
            }
            let parts = trimmed.split(separator: ":", maxSplits: 1).map(String.init)
            if parts.count == 2 {
                let key = parts[0].trimmingCharacters(in: .whitespaces)
                let value = parts[1].trimmingCharacters(in: .whitespaces)
                activeList = nil
                if value.isEmpty {
                    activeList = key
                } else {
                    let normalized = value.replacingOccurrences(of: "\"", with: "")
                    if key == "status" { status = normalized }
                    if key == "agent" { agent = normalized }
                }
            }
            idx += 1
        }
        let body = idx < lines.count ? lines[idx...].joined(separator: "\n") : ""
        return ParsedTaskFile(
            status: status,
            agent: agent,
            inputFiles: inputFiles,
            outputFiles: outputFiles,
            dependsOn: dependsOn,
            body: body
        )
    }

    private func buildTaskMarkdown(_ task: ParsedTaskFile) -> String {
        let inputFiles = task.inputFiles.map { "  - \($0)" }.joined(separator: "\n")
        let outputFiles = task.outputFiles.map { "  - \($0)" }.joined(separator: "\n")
        let depends = task.dependsOn.map { "  - \($0)" }.joined(separator: "\n")
        return """
            ---
            status: \(task.status)
            agent: \(task.agent)
            input_files:
            \(inputFiles)
            output_files:
            \(outputFiles)
            depends_on:
            \(depends)
            ---
            \(task.body)
            """
    }

    private func inferredAgentType(for prompt: String) -> String {
        let lower = prompt.lowercased()
        if lower.contains("test") || lower.contains("spec") { return "tester" }
        if lower.contains("review") || lower.contains("audit") || lower.contains("bug") {
            return "reviewer"
        }
        return "coder"
    }

    private func handleCreateTaskAt(_ payload: [String: Any]) {
        guard let rootPath = validatedProjectRootPath() else { return }
        ensureCanvasDirectoryStructure(rootPath: rootPath)
        let x = asDouble(payload["x"]) ?? Double(centerPoint().x)
        let y = asDouble(payload["y"]) ?? Double(centerPoint().y)
        let shortId = String(UUID().uuidString.prefix(8)).lowercased()
        let relativePath = ".canvas/tasks/\(shortId).md"
        guard let url = fileURLForRelativePath(relativePath) else { return }
        let task = ParsedTaskFile(
            status: "pending",
            agent: "coder",
            inputFiles: [],
            outputFiles: [],
            dependsOn: [],
            body: "Describe the task..."
        )
        do {
            try buildTaskMarkdown(task).write(to: url, atomically: true, encoding: .utf8)
            addOrRevealProjectFileNode(
                relativePath: relativePath,
                explicitPosition: CGPoint(x: x, y: y)
            )
            rescanProjectTreeAndFiles()
        } catch {
            Self.logger.error(
                "Failed to create task file: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func createFollowUpTask(fromNodeID nodeId: String) {
        guard let rootPath = validatedProjectRootPath() else { return }
        ensureCanvasDirectoryStructure(rootPath: rootPath)
        let sourceRelative =
            knownProjectFiles.contains(nodeId)
            ? nodeId
            : nodeMeta[nodeId].flatMap { meta in
                guard let path = meta.filePath else { return nil }
                return relativePath(forAbsolutePath: path)
            }
        guard let sourceRelative else { return }

        let shortId = String(UUID().uuidString.prefix(8)).lowercased()
        let taskRelative = ".canvas/tasks/\(shortId).md"
        guard let url = fileURLForRelativePath(taskRelative) else { return }
        let title = URL(fileURLWithPath: sourceRelative).lastPathComponent
        let task = ParsedTaskFile(
            status: "pending",
            agent: "coder",
            inputFiles: [sourceRelative],
            outputFiles: [],
            dependsOn: [],
            body: "Using the results from \(title), "
        )
        do {
            try buildTaskMarkdown(task).write(to: url, atomically: true, encoding: .utf8)
            let sourcePos = layoutState.nodes[nodeId]
            let x = (sourcePos?.x ?? Double(centerPoint().x)) + 340
            let y = sourcePos?.y ?? Double(centerPoint().y)
            addOrRevealProjectFileNode(
                relativePath: taskRelative,
                explicitPosition: CGPoint(x: x, y: y)
            )
            rescanProjectTreeAndFiles()
        } catch {
            Self.logger.error(
                "Failed to create follow-up task: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func runTaskNode(nodeId: String) {
        guard let meta = nodeMeta[nodeId], meta.type == "task", let path = meta.filePath else {
            return
        }
        let url = URL(fileURLWithPath: path)
        guard let body = try? String(contentsOf: url, encoding: .utf8) else { return }
        var task = parseTaskMarkdown(body)
        let selectedFromCanvas = selectedNodesFromSnapshot(nodeIds: selectedNodeIds)

        var taskInputFiles = task.inputFiles
        if taskInputFiles.isEmpty {
            taskInputFiles = selectedFromCanvas.compactMap { node -> String? in
                guard
                    let path = node.filePath,
                    let rel = relativePath(forAbsolutePath: path)
                else { return nil }
                return rel
            }
        }
        let selectedNodes: [SelectedNodeContext] = taskInputFiles.compactMap { rel in
            guard let url = fileURLForRelativePath(rel) else { return nil }
            return SelectedNodeContext(
                id: rel,
                type: "file",
                label: url.lastPathComponent,
                content: nil,
                filePath: url.path,
                x: nil,
                y: nil,
                w: nil,
                h: nil
            )
        }
        task.status = "running"
        task.inputFiles = taskInputFiles
        try? buildTaskMarkdown(task).write(to: url, atomically: true, encoding: .utf8)
        send([
            "type": "updateNodeContent",
            "payload": ["id": nodeId, "content": buildTaskMarkdown(task)],
        ])
        dispatchTask(
            prompt: task.body.trimmingCharacters(in: .whitespacesAndNewlines),
            inputNodeIds: taskInputFiles,
            selectedNodes: selectedNodes,
            accessLevel: agentAccessLevel,
            agentType: task.agent,
            taskFileRelativePath: nodeId,
            taskInputFiles: taskInputFiles
        )
    }

    private func updateTaskFileAfterRun(
        taskFileRelativePath: String?,
        exitCode: Int,
        outputFiles: [String],
        failureNote: String?
    ) {
        guard
            let taskFileRelativePath,
            let url = fileURLForRelativePath(taskFileRelativePath),
            let raw = try? String(contentsOf: url, encoding: .utf8)
        else { return }
        var task = parseTaskMarkdown(raw)
        task.status = exitCode == 0 ? "complete" : "failed"
        task.outputFiles = outputFiles
        if let failureNote, !failureNote.isEmpty, exitCode != 0, !task.body.contains(failureNote) {
            task.body = "\(failureNote)\n\n\(task.body)"
        }
        let markdown = buildTaskMarkdown(task)
        try? markdown.write(to: url, atomically: true, encoding: .utf8)
        send([
            "type": "updateNodeContent",
            "payload": [
                "id": taskFileRelativePath,
                "content": markdown,
                "missingDependencies": missingTaskDependencies(for: task),
            ],
        ])
    }

    @discardableResult
    func savePromptAsTask(_ prompt: String) -> Bool {
        let clean = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        guard let rootPath = validatedProjectRootPath() else { return false }
        ensureCanvasDirectoryStructure(rootPath: rootPath)
        let selectedNodes = selectedNodesFromSnapshot(nodeIds: selectedNodeIds)
        let inputFiles = selectedNodes.compactMap { node -> String? in
            guard let path = node.filePath else { return nil }
            return relativePath(forAbsolutePath: path)
        }
        let shortId = String(UUID().uuidString.prefix(8)).lowercased()
        let taskRelative = ".canvas/tasks/\(shortId).md"
        guard let url = fileURLForRelativePath(taskRelative) else { return false }
        let task = ParsedTaskFile(
            status: "pending",
            agent: inferredAgentType(for: clean),
            inputFiles: inputFiles,
            outputFiles: [],
            dependsOn: [],
            body: clean
        )
        do {
            try buildTaskMarkdown(task).write(to: url, atomically: true, encoding: .utf8)
            addOrRevealProjectFileNode(relativePath: taskRelative, explicitPosition: nil)
            rescanProjectTreeAndFiles()
            return true
        } catch {
            Self.logger.error(
                "Failed to save task from prompt: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    private func dispatchTask(
        prompt: String,
        inputNodeIds: [String],
        selectedNodes: [SelectedNodeContext],
        accessLevel: AgentAccessLevel,
        agentType: String = "coder",
        taskFileRelativePath: String? = nil,
        taskInputFiles: [String] = []
    ) {
        guard activeTask == nil else {
            Self.logger.error("dispatchTask ignored: task already active")
            return
        }
        let fileSnapshots = captureFileSnapshots(from: selectedNodes)
        let contextFiles = prepareContextFiles(for: selectedNodes)
        let command = buildCodexCommand(
            prompt: prompt,
            files: contextFiles,
            accessLevel: accessLevel,
            agentType: agentType
        )
        let taskId = UUID().uuidString

        activeTask = ActiveAgentTask(
            id: taskId,
            prompt: prompt,
            agentType: agentType,
            inputNodeIds: inputNodeIds,
            selectedNodes: selectedNodes,
            fileSnapshots: fileSnapshots,
            taskFileRelativePath: taskFileRelativePath,
            taskInputFiles: taskInputFiles,
            baselineProjectFiles: knownProjectFiles
        )
        rebuildTaskHistory()
        agentStatus = "Running..."
        Self.logger.debug(
            "dispatchTask started taskId=\(taskId, privacy: .public), files=\(contextFiles.count, privacy: .public)"
        )
        send(["type": "taskStarted", "payload": ["taskId": taskId]])

        let started = terminalController.runCommand(command, taskId: taskId) {
            [weak self] exitCode, chunk in
            Task { @MainActor in
                self?.completeActiveTask(exitCode: exitCode, rawTerminalChunk: chunk)
            }
        }
        if !started {
            agentStatus = "Failed (exit 1)"
            activeTask = nil
            Self.logger.error("dispatchTask failed to start terminal command")
        }
    }

    private func completeActiveTask(exitCode: Int, rawTerminalChunk: String) {
        guard let task = activeTask else { return }
        let codexMissing =
            exitCode == 127
            && rawTerminalChunk.localizedCaseInsensitiveContains("command not found")
            && rawTerminalChunk.localizedCaseInsensitiveContains("codex")
        let wasCancelled = exitCode == 130
        if codexMissing {
            terminalController.appendSystemMessage(
                "Codex CLI not found. Run: npm install -g @openai/codex"
            )
        }

        let stdoutText = extractReasoningText(from: rawTerminalChunk)
        let diffSummaryNodes = collectFileChangeSummaries(for: task.fileSnapshots)
        let stdoutNodeText = stdoutText.trimmingCharacters(in: .whitespacesAndNewlines)
        var outputContents: [String] = []
        if !wasCancelled {
            if !stdoutNodeText.isEmpty {
                outputContents.append(stdoutNodeText)
            }
            outputContents.append(contentsOf: diffSummaryNodes)
            if outputContents.isEmpty {
                outputContents.append("(No conversational output captured)")
            }
        }
        let changedFiles = producedFiles(for: task)
        let outputNodeIds = addAgentOutputNodes(
            contents: outputContents,
            selectedNodes: task.selectedNodes,
            inputNodeIds: task.inputNodeIds,
            prompt: task.prompt,
            taskId: task.id,
            exitCode: exitCode,
            outputFiles: changedFiles,
            agentType: task.agentType
        )
        updateTaskFileAfterRun(
            taskFileRelativePath: task.taskFileRelativePath,
            exitCode: exitCode,
            outputFiles: changedFiles,
            failureNote: codexMissing ? "(failed: Codex CLI not installed)" : nil
        )

        let record = AgentTaskRecord(
            id: task.id,
            prompt: task.prompt,
            inputNodeIds: task.inputNodeIds,
            outputNodeId: outputNodeIds.first,
            outputNodeIds: outputNodeIds,
            timestamp: ISO8601DateFormatter().string(from: Date()),
            exitCode: exitCode
        )
        agentTasks.append(record)
        rebuildTaskHistory()
        if wasCancelled {
            agentStatus = "Cancelled"
        } else if codexMissing {
            agentStatus = "Failed (Codex missing)"
        } else {
            agentStatus = exitCode == 0 ? "Complete ✓" : "Failed (exit \(exitCode))"
        }
        Self.logger.debug(
            "task completed id=\(task.id, privacy: .public) exit=\(exitCode, privacy: .public)"
        )
        send([
            "type": "taskCompleted",
            "payload": [
                "taskId": task.id,
                "outputNodeId": outputNodeIds.first ?? "",
            ],
        ])
        activeTask = nil
        rebuildTaskHistory()
        scheduleSave()
    }

    private func addAgentOutputNodes(
        contents: [String],
        selectedNodes: [SelectedNodeContext],
        inputNodeIds: [String],
        prompt: String,
        taskId: String,
        exitCode: Int,
        outputFiles: [String],
        agentType: String
    ) -> [String] {
        guard !contents.isEmpty else { return [] }
        guard let rootPath = validatedProjectRootPath() else { return [] }
        ensureCanvasDirectoryStructure(rootPath: rootPath)

        let center = centerPoint()
        let rightmost = selectedNodes.compactMap { node -> Double? in
            guard let x = node.x else { return nil }
            return x + (node.w ?? 240)
        }.max()
        let firstNode = selectedNodes.first { $0.id == inputNodeIds.first } ?? selectedNodes.first
        let x = (rightmost ?? Double(center.x)) + 120
        let y = firstNode?.y ?? Double(center.y)
        let shortTaskID = String(taskId.prefix(8)).lowercased()
        let fileName = "task-\(shortTaskID)-output.md"
        let outputRelativePath = ".canvas/outputs/\(fileName)"
        guard let outputURL = fileURLForRelativePath(outputRelativePath) else { return [] }

        let selectedFiles = selectedNodes.compactMap { node -> String? in
            guard let path = node.filePath, let relative = relativePath(forAbsolutePath: path)
            else {
                return nil
            }
            return relative
        }
        let status = exitCode == 0 ? "complete" : "failed"
        let frontMatter = """
            ---
            task: "\(prompt.replacingOccurrences(of: "\"", with: "\\\""))"
            agent: \(agentType)
            timestamp: \(ISO8601DateFormatter().string(from: Date()))
            status: \(status)
            exit_code: \(exitCode)
            input_files:
            \(selectedFiles.map { "  - \($0)" }.joined(separator: "\n"))
            output_files:
            \(outputFiles.map { "  - \($0)" }.joined(separator: "\n"))
            ---

            """
        let body = contents.joined(separator: "\n\n")
        do {
            try "\(frontMatter)\(body)".write(to: outputURL, atomically: true, encoding: .utf8)
            addOrRevealProjectFileNode(
                relativePath: outputRelativePath,
                explicitPosition: CGPoint(x: x, y: y)
            )
            rescanProjectTreeAndFiles()
            return [outputRelativePath]
        } catch {
            Self.logger.error(
                "Failed to write output markdown: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    private func prepareContextFiles(for selectedNodes: [SelectedNodeContext]) -> [String] {
        var files: [String] = []
        var seen: Set<String> = []

        func appendIfUnique(_ path: String) {
            guard !path.isEmpty, !seen.contains(path) else { return }
            seen.insert(path)
            files.append(path)
        }

        for node in selectedNodes {
            if node.type == "file" {
                let explicitPath =
                    node.filePath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let path = explicitPath.isEmpty ? nodeMeta[node.id]?.filePath ?? "" : explicitPath
                appendIfUnique(path)
                continue
            }
            let content = node.content ?? ""
            if let tempPath = writeTempContextFile(node: node, content: content) {
                appendIfUnique(tempPath)
            }
        }
        return files
    }

    private func writeTempContextFile(node: SelectedNodeContext, content: String) -> String? {
        let manager = FileManager.default
        do {
            try manager.createDirectory(
                at: tempContextDirectory,
                withIntermediateDirectories: true,
                attributes: nil
            )
            let title = sanitizeFileToken(node.label ?? node.type)
            let shortId = String(node.id.prefix(8))
            let fileName = "\(node.type)-\(title)-\(shortId).txt"
            let fileURL = tempContextDirectory.appendingPathComponent(fileName)
            let body = content.isEmpty ? "(empty)" : content
            try body.write(to: fileURL, atomically: true, encoding: .utf8)
            return fileURL.path
        } catch {
            return nil
        }
    }

    private func sanitizeFileToken(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let mapped = value.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let clean = String(mapped).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return clean.isEmpty ? "context" : clean
    }

    private func decodeSelectedNodes(_ raw: Any?) -> [SelectedNodeContext] {
        guard let rawArray = raw as? [Any], JSONSerialization.isValidJSONObject(rawArray) else {
            return []
        }
        guard
            let data = try? JSONSerialization.data(withJSONObject: rawArray),
            let decoded = try? JSONDecoder().decode([SelectedNodeContext].self, from: data)
        else { return [] }
        return decoded
    }

    private func selectedNodesFromSnapshot(nodeIds: [String]) -> [SelectedNodeContext] {
        guard
            let snapshot = canvasSnapshot?.any as? [String: Any],
            let store = snapshot["store"] as? [String: Any]
        else { return [] }

        var byNodeId: [String: SelectedNodeContext] = [:]
        for raw in store.values {
            guard
                let shape = raw as? [String: Any],
                let shapeType = shape["type"] as? String,
                let props = shape["props"] as? [String: Any],
                let nodeId = props["nodeId"] as? String,
                !nodeId.isEmpty
            else { continue }

            let nodeType: String
            switch shapeType {
            case "file-node": nodeType = "file"
            case "snippet-node": nodeType = "snippet"
            case "note-node": nodeType = "note"
            case "agent-output-node": nodeType = "agent"
            case "task-node": nodeType = "task"
            default: continue
            }

            byNodeId[nodeId] = SelectedNodeContext(
                id: nodeId,
                type: nodeType,
                label: props["label"] as? String,
                content: props["content"] as? String,
                filePath: props["filePath"] as? String,
                x: asDouble(shape["x"]),
                y: asDouble(shape["y"]),
                w: asDouble(props["w"]),
                h: asDouble(props["h"])
            )
        }

        if nodeIds.isEmpty { return [] }
        return nodeIds.compactMap { byNodeId[$0] }
    }

    private func asDouble(_ raw: Any?) -> Double? {
        switch raw {
        case let value as Double:
            return value
        case let value as CGFloat:
            return Double(value)
        case let value as NSNumber:
            return value.doubleValue
        case let value as String:
            return Double(value)
        default:
            return nil
        }
    }

    private func captureFileSnapshots(from selectedNodes: [SelectedNodeContext])
        -> [TrackedFileSnapshot]
    {
        var snapshots: [TrackedFileSnapshot] = []
        for node in selectedNodes where node.type == "file" {
            let explicitPath =
                node.filePath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let path = explicitPath.isEmpty ? nodeMeta[node.id]?.filePath ?? "" : explicitPath
            guard !path.isEmpty else { continue }
            let text = readTextFromDisk(path: path) ?? ""
            snapshots.append(
                TrackedFileSnapshot(
                    nodeId: node.id,
                    path: path,
                    content: text,
                    lineCount: lineCount(for: text)
                ))
        }
        return snapshots
    }

    private func collectFileChangeSummaries(for snapshots: [TrackedFileSnapshot]) -> [String] {
        var summaries: [String] = []
        for snapshot in snapshots {
            let current = readTextFromDisk(path: snapshot.path) ?? ""
            if current == snapshot.content { continue }
            _ = refreshFileNode(id: snapshot.nodeId, onlyIfChanged: false, animate: true)
            let newLineCount = lineCount(for: current)
            let plus = max(0, newLineCount - snapshot.lineCount)
            let minus = max(0, snapshot.lineCount - newLineCount)
            let name = URL(fileURLWithPath: snapshot.path).lastPathComponent
            summaries.append("Modified: \(name)\n+\(plus) lines, -\(minus) lines")
        }
        return summaries
    }

    private func readTextFromDisk(path: String) -> String? {
        guard FileManager.default.fileExists(atPath: path) else { return "" }
        let url = URL(fileURLWithPath: path)
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]) else { return nil }
        if data.prefix(512).contains(0) { return "" }
        return String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
    }

    private func truncatedPrompt(_ value: String, maxLength: Int) -> String {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count > maxLength else { return clean }
        let end = clean.index(clean.startIndex, offsetBy: maxLength)
        return "\(clean[..<end])…"
    }

    private func estimatedNodeHeight(for text: String) -> Double {
        let lines = max(1, min(12, lineCount(for: text)))
        return Double(46 + (lines * 16))
    }

    private func buildCodexCommand(
        prompt: String,
        files: [String],
        accessLevel: AgentAccessLevel,
        agentType: String
    ) -> String {
        let canvasIntegration = """
            Project Integration:
            - Read AGENTS.md at project root first when it exists.
            - Apply code and file changes directly in the project working tree.
            - Do not create .canvas/tasks, .canvas/outputs, or .canvas/notes files.
            """
        let cleanAgent = agentType.trimmingCharacters(in: .whitespacesAndNewlines)
        var taskPrompt =
            cleanAgent.isEmpty
            ? "\(canvasIntegration)\n\n\(prompt)"
            : "Agent role: \(cleanAgent)\n\n\(canvasIntegration)\n\n\(prompt)"
        if !files.isEmpty {
            let fileList =
                files
                .map { path in
                    let safePath = path.replacingOccurrences(of: "\n", with: "\\n")
                    return "- \(safePath)"
                }
                .joined(separator: "\n")
            taskPrompt +=
                """

                Context files to read first:
                \(fileList)
                """
        }

        var command = "codex exec --skip-git-repo-check"
        if let rootPath = validatedProjectRootPath() {
            command += " -C \(shellQuote(rootPath))"
        }

        switch accessLevel {
        case .readOnly:
            command += " --sandbox read-only"
        case .workspaceWrite:
            command += " --sandbox workspace-write"
        case .fullAccess:
            command += " --dangerously-bypass-approvals-and-sandbox"
        }

        command += " \(shellQuote(taskPrompt))"
        return command
    }

    private func shellQuote(_ value: String) -> String {
        if value.isEmpty { return "''" }
        let escaped = value.replacingOccurrences(of: "'", with: "'\"'\"'")
        return "'" + escaped + "'"
    }

    private func extractReasoningText(from rawTerminalChunk: String) -> String {
        var text = rawTerminalChunk
        text = text.replacingOccurrences(
            of: #"```[\s\S]*?```"#,
            with: "",
            options: .regularExpression
        )
        let filtered =
            text
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("diff --git") { return false }
                if trimmed.hasPrefix("+++ ") || trimmed.hasPrefix("--- ") { return false }
                if trimmed.hasPrefix("@@") { return false }
                return true
            }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return filtered
    }

    private func cleanupTempContextFiles() {
        try? FileManager.default.removeItem(at: tempContextDirectory)
    }

    private func setProjectRoot(_ path: String?) {
        let clean = path?.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean == projectRootPath { return }
        projectRootPath = clean?.isEmpty == true ? nil : clean
        expandedTreeDepthPaths = []
        configureProjectRoot()
        hasOpenProject = validatedProjectRootPath() != nil
        scheduleSave()
        if hasOpenProject {
            scheduleProjectStateSave()
        }
    }

    private func validatedProjectRootPath() -> String? {
        guard let path = projectRootPath?.trimmingCharacters(in: .whitespacesAndNewlines),
            !path.isEmpty
        else { return nil }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue
        else {
            return nil
        }
        return path
    }

    private func configureProjectRoot() {
        guard let rootPath = validatedProjectRootPath() else {
            hasOpenProject = false
            projectWatcher.stop()
            projectFileTree = []
            knownProjectFiles = []
            expandedTreeDepthPaths = []
            highlightedProjectFiles.removeAll()
            movedProjectWarning = false
            isBottomTerminalVisible = false
            return
        }
        hasOpenProject = true
        movedProjectWarning = false
        ensureCanvasDirectoryStructure(rootPath: rootPath)
        resetInterruptedTasks(rootPath: rootPath)
        loadLayoutState(rootPath: rootPath)
        onPinnedContextChanged?(pinnedContextFiles)
        processLayoutInstructions()
        maybeShowGitignoreHint(rootPath: rootPath)
        rescanProjectTreeAndFiles()
        projectWatcher.watch(rootPath: rootPath)
    }

    private func ensureCanvasDirectoryStructure(rootPath: String) {
        let rootURL = URL(fileURLWithPath: rootPath, isDirectory: true)
        let canvasURL = rootURL.appendingPathComponent(".canvas", isDirectory: true)
        let notesURL = canvasURL.appendingPathComponent("notes", isDirectory: true)
        let outputsURL = canvasURL.appendingPathComponent("outputs", isDirectory: true)
        let tasksURL = canvasURL.appendingPathComponent("tasks", isDirectory: true)
        let configURL = canvasURL.appendingPathComponent("config.json")

        try? FileManager.default.createDirectory(
            at: notesURL, withIntermediateDirectories: true, attributes: nil)
        try? FileManager.default.createDirectory(
            at: outputsURL, withIntermediateDirectories: true, attributes: nil)
        try? FileManager.default.createDirectory(
            at: tasksURL, withIntermediateDirectories: true, attributes: nil)

        if !FileManager.default.fileExists(atPath: configURL.path) {
            let payload: [String: Any] = [
                "ignore": [
                    ".git", "node_modules", ".DS_Store", "__pycache__", ".next", "dist", "build",
                    ".canvas", "*.pyc", "*.o", "*.class", ".env",
                ]
            ]
            if let data = try? JSONSerialization.data(
                withJSONObject: payload, options: [.prettyPrinted])
            {
                try? data.write(to: configURL, options: .atomic)
            }
        }
    }

    private func maybeShowGitignoreHint(rootPath: String) {
        let key = "gitignore_hint_shown_\(rootPath)"
        if UserDefaults.standard.bool(forKey: key) { return }
        let gitignoreURL = URL(fileURLWithPath: rootPath, isDirectory: true).appendingPathComponent(
            ".gitignore")
        guard let body = try? String(contentsOf: gitignoreURL, encoding: .utf8) else { return }
        guard !body.contains(".canvas/") else {
            UserDefaults.standard.set(true, forKey: key)
            return
        }
        agentStatus = "Tip: add .canvas/ to .gitignore"
        UserDefaults.standard.set(true, forKey: key)
    }

    private func touchRecentProject(path: String, nodeCount: Int?) {
        let standardized = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.path
        recentProjects.removeAll { $0.path == standardized }
        recentProjects.insert(
            RecentProject(
                name: URL(fileURLWithPath: standardized).lastPathComponent,
                path: standardized,
                lastOpened: Date(),
                nodeCount: nodeCount
            ),
            at: 0
        )
        recentProjects.sort { $0.lastOpened > $1.lastOpened }
        persistRecentProjects()
    }

    private func persistRecentProjects() {
        guard let data = try? JSONEncoder().encode(recentProjects) else { return }
        UserDefaults.standard.set(data, forKey: Self.recentProjectsDefaultsKey)
    }

    func saveProjectStateNow() {
        pendingProjectStateSave?.cancel()
        saveProjectViewState()
    }

    private func scheduleProjectStateSave() {
        pendingProjectStateSave?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.saveProjectViewState()
        }
        pendingProjectStateSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private func projectStateURL(rootPath: String) -> URL {
        URL(fileURLWithPath: rootPath, isDirectory: true)
            .appendingPathComponent(".canvas", isDirectory: true)
            .appendingPathComponent("project.json")
    }

    private func saveProjectViewState() {
        guard let rootPath = validatedProjectRootPath() else { return }
        let frame = NSApp.keyWindow?.frame ?? NSApp.windows.first?.frame
        let storedFrame = frame.map {
            ProjectWindowFrame(
                x: $0.origin.x,
                y: $0.origin.y,
                width: $0.size.width,
                height: $0.size.height
            )
        }
        let tabState = projectTabStateProvider?() ?? (files: [], active: "canvas")
        let state = ProjectViewState(
            lastOpenedFiles: tabState.files,
            lastActiveTab: tabState.active,
            windowFrame: storedFrame,
            sidebarWidth: 220,
            agentPanelWidth: 350,
            agentPanelVisible: isAgentPanelVisible,
            sidebarVisible: isFileTreeVisible,
            terminalVisible: isBottomTerminalVisible
        )
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: projectStateURL(rootPath: rootPath), options: .atomic)
    }

    private func restoreProjectViewState(rootPath: String) {
        let url = projectStateURL(rootPath: rootPath)
        guard
            let data = try? Data(contentsOf: url),
            let state = try? JSONDecoder().decode(ProjectViewState.self, from: data)
        else { return }
        isAgentPanelVisible = state.agentPanelVisible
        if let sidebarVisible = state.sidebarVisible {
            isFileTreeVisible = sidebarVisible
        }
        if let terminalVisible = state.terminalVisible {
            isBottomTerminalVisible = terminalVisible
        }
        if let frame = state.windowFrame {
            DispatchQueue.main.async {
                guard let window = NSApp.keyWindow ?? NSApp.windows.first else { return }
                window.setFrame(
                    CGRect(
                        x: frame.x,
                        y: frame.y,
                        width: max(980, frame.width),
                        height: max(620, frame.height)
                    ),
                    display: true
                )
            }
        }
    }

    private func resetInterruptedTasks(rootPath: String) {
        let tasksURL = URL(fileURLWithPath: rootPath, isDirectory: true)
            .appendingPathComponent(".canvas/tasks", isDirectory: true)
        guard
            let files = try? FileManager.default.contentsOfDirectory(
                at: tasksURL,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )
        else { return }
        for file in files where file.pathExtension.lowercased() == "md" {
            guard let raw = try? String(contentsOf: file, encoding: .utf8) else { continue }
            var task = parseTaskMarkdown(raw)
            guard task.status == "running" else { continue }
            task.status = "pending"
            if !task.body.contains("(was interrupted)") {
                task.body = "(was interrupted)\n\n" + task.body
            }
            try? buildTaskMarkdown(task).write(to: file, atomically: true, encoding: .utf8)
        }
    }

    private func handleProjectDirectoryEvents(_ changedPaths: Set<String>) {
        _ = changedPaths
        guard let rootPath = validatedProjectRootPath() else { return }
        if !FileManager.default.fileExists(atPath: rootPath) {
            movedProjectWarning = true
            agentStatus = "Project directory moved"
            return
        }
        movedProjectWarning = false
        ensureCanvasDirectoryStructure(rootPath: rootPath)
        loadLayoutState(rootPath: rootPath)
        processLayoutInstructions()
        rescanProjectTreeAndFiles()
    }

    private func rescanProjectTreeAndFiles() {
        guard let rootPath = validatedProjectRootPath() else { return }
        let expandedPaths = expandedTreeDepthPaths
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let scan = self.scanProjectTree(rootPath: rootPath, expandedPaths: expandedPaths)
            Task { @MainActor in
                self.applyProjectScan(scan.files, tree: scan.tree)
            }
        }
    }

    private func applyProjectScan(_ files: Set<String>, tree: [ProjectTreeItem]) {
        let previous = knownProjectFiles
        knownProjectFiles = files
        if projectFileCount != files.count {
            projectFileCount = files.count
        }
        if projectFileTree != tree {
            projectFileTree = tree
        }
        let added = files.subtracting(previous)
        let removed = previous.subtracting(files)

        for relativePath in removed.sorted() {
            if nodeMeta[relativePath] != nil {
                removeNodeIDs([relativePath])
            }
            layoutState.nodes.removeValue(forKey: relativePath)
        }
        if !removed.isEmpty {
            scheduleLayoutSave()
        }

        for relativePath in added.sorted() {
            if !highlightedProjectFiles.contains(relativePath) {
                highlightedProjectFiles.insert(relativePath)
            }
            guard shouldAutoCreateCanvasNode(relativePath: relativePath) else { continue }
            guard nodeMeta[relativePath] == nil else { continue }
            let point = nextAutoCreatedNodePoint()
            addOrRevealProjectFileNode(relativePath: relativePath, explicitPosition: point)
            send(["type": "animateNode", "payload": ["id": relativePath]])
        }
        if !added.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
                self?.highlightedProjectFiles.subtract(added)
            }
        }

        if shouldRunInitialAutoLayout {
            performInitialCanvasAutoLayout(files: files)
            shouldRunInitialAutoLayout = false
            return
        }

        for relativePath in layoutState.nodes.keys.sorted() {
            if relativePath.hasPrefix(folderNodePrefix) {
                let folder = String(relativePath.dropFirst(folderNodePrefix.count))
                let count = files.filter { $0.hasPrefix(folder + "/") }.count
                if count > 20 {
                    addOrRevealFolderNode(
                        relativePath: folder, fileCount: count, explicitPosition: nil)
                }
                continue
            }
            guard files.contains(relativePath) else { continue }
            if nodeMeta[relativePath] == nil, !shouldIgnoreFromCanvas(relativePath: relativePath) {
                addOrRevealProjectFileNode(relativePath: relativePath, explicitPosition: nil)
            }
        }
        for nodeId in layoutState.nodes.keys.sorted() where nodeId.hasPrefix(folderNodePrefix) {
            let folder = String(nodeId.dropFirst(folderNodePrefix.count))
            let count = files.filter { $0.hasPrefix(folder + "/") }.count
            if count <= 20 {
                layoutState.nodes.removeValue(forKey: nodeId)
                if nodeMeta[nodeId] != nil {
                    removeNodeIDs([nodeId])
                }
            }
        }
        for group in layoutState.groups {
            send([
                "type": "upsertVisualGroup",
                "payload": [
                    "name": group.name,
                    "files": group.files,
                    "color": group.color ?? "#BBDEFB",
                ],
            ])
        }
    }

    private struct InitialCanvasEntry {
        let nodeId: String
        let relativePath: String?
        let folderPath: String?
        let fileCount: Int?
        let topLevel: String
        let isEntryPoint: Bool
    }

    private func performInitialCanvasAutoLayout(files: Set<String>) {
        guard !files.isEmpty else { return }

        let usableFiles = Array(files.filter { !shouldIgnoreFromCanvas(relativePath: $0) })
        guard !usableFiles.isEmpty else { return }

        var dirCounts: [String: Int] = [:]
        for path in usableFiles {
            dirCounts[directoryPath(for: path), default: 0] += 1
        }

        let largeDirs = Set(dirCounts.compactMap { dir, count in count > 20 ? dir : nil })
        var entries: [InitialCanvasEntry] = []

        let sortedLargeDirs = largeDirs.sorted()
        for dir in sortedLargeDirs {
            let count = dirCounts[dir] ?? 0
            let top = topLevelDirectory(for: dir)
            entries.append(
                InitialCanvasEntry(
                    nodeId: folderNodePrefix + dir,
                    relativePath: nil,
                    folderPath: dir,
                    fileCount: count,
                    topLevel: top,
                    isEntryPoint: false
                ))
        }
        if entries.count > 30 {
            entries = Array(
                entries
                    .sorted { ($0.fileCount ?? 0) > ($1.fileCount ?? 0) }
                    .prefix(30)
            )
        }

        let prioritizedFiles = prioritizedInitialFiles(
            usableFiles, dirCounts: dirCounts, largeDirs: largeDirs)
        let fileSlots = max(0, 30 - entries.count)
        for relativePath in prioritizedFiles.prefix(fileSlots) {
            entries.append(
                InitialCanvasEntry(
                    nodeId: relativePath,
                    relativePath: relativePath,
                    folderPath: nil,
                    fileCount: nil,
                    topLevel: topLevelDirectory(for: relativePath),
                    isEntryPoint: isEntryPoint(path: relativePath)
                ))
        }

        let groups = Dictionary(grouping: entries) { $0.topLevel }
        let columnOrder = groups.keys.sorted()
        let columnStartX = 120.0
        let columnStartY = 180.0
        var labels: [[String: Any]] = []

        for (columnIndex, key) in columnOrder.enumerated() {
            let x = columnStartX + Double(columnIndex) * 300
            let labelText = key == "." ? "root/" : "\(key)/"
            labels.append([
                "id": "dir:\(key)",
                "text": labelText,
                "x": x,
                "y": 120.0,
            ])
            var y = columnStartY
            let sortedEntries = (groups[key] ?? []).sorted {
                if $0.isEntryPoint != $1.isEntryPoint { return $0.isEntryPoint && !$1.isEntryPoint }
                return $0.nodeId.localizedCaseInsensitiveCompare($1.nodeId) == .orderedAscending
            }
            for entry in sortedEntries {
                let nodePosition = CanvasLayoutNode(x: x, y: y, width: nil, collapsed: nil)
                layoutState.nodes[entry.nodeId] = nodePosition
                if let relativePath = entry.relativePath {
                    addOrRevealProjectFileNode(
                        relativePath: relativePath,
                        explicitPosition: CGPoint(x: x, y: y)
                    )
                    if let state = nodeMeta[relativePath], state.type == "file",
                        let path = state.filePath
                    {
                        let fileState = loadFileState(
                            url: URL(fileURLWithPath: path), keepExistingOnMissing: false)
                        y += estimatedNodeHeight(for: fileState.content ?? "") + 20
                    } else {
                        y += 180
                    }
                } else if let folder = entry.folderPath {
                    addOrRevealFolderNode(
                        relativePath: folder,
                        fileCount: entry.fileCount ?? 0,
                        explicitPosition: CGPoint(x: x, y: y)
                    )
                    y += 120
                }
            }
        }

        directoryLabelsPayload = labels
        if isReady {
            send([
                "type": "setDirectoryLabels",
                "payload": ["labels": labels],
            ])
        }
        scheduleLayoutSave()
    }

    private func prioritizedInitialFiles(
        _ files: [String],
        dirCounts: [String: Int],
        largeDirs: Set<String>
    ) -> [String] {
        files
            .filter { path in
                let dir = directoryPath(for: path)
                if largeDirs.contains(dir) { return false }
                let depth = path.split(separator: "/").count
                let dirCount = dirCounts[dir] ?? 0
                return depth <= 2 || dirCount <= 20
            }
            .sorted { lhs, rhs in
                let leftRank = filePriorityRank(path: lhs)
                let rightRank = filePriorityRank(path: rhs)
                if leftRank != rightRank { return leftRank < rightRank }
                let leftDirCount = dirCounts[directoryPath(for: lhs)] ?? 0
                let rightDirCount = dirCounts[directoryPath(for: rhs)] ?? 0
                if leftDirCount != rightDirCount { return leftDirCount < rightDirCount }
                return lhs.localizedCaseInsensitiveCompare(rhs) == .orderedAscending
            }
    }

    private func filePriorityRank(path: String) -> Int {
        let name = URL(fileURLWithPath: path).lastPathComponent.lowercased()
        if isEntryPoint(path: path) { return 0 }
        if isConfigFile(path: path) { return 1 }
        if name == "readme.md" || name == "changelog.md" { return 2 }
        return 3
    }

    private func isConfigFile(path: String) -> Bool {
        let name = URL(fileURLWithPath: path).lastPathComponent.lowercased()
        return name == "cargo.toml"
            || name == "package.json"
            || name == "dockerfile"
            || name.hasPrefix("docker-compose.")
            || name.hasSuffix(".json")
            || name.hasSuffix(".yaml")
            || name.hasSuffix(".yml")
            || name.hasSuffix(".toml")
    }

    private func isEntryPoint(path: String) -> Bool {
        let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent.lowercased()
        return name == "main" || name == "index" || name == "app" || name == "server"
    }

    private func topLevelDirectory(for relativePath: String) -> String {
        let comps = relativePath.split(separator: "/")
        if comps.count <= 1 { return "." }
        return String(comps[0])
    }

    private func directoryPath(for relativePath: String) -> String {
        let url = URL(fileURLWithPath: relativePath)
        let dir = url.deletingLastPathComponent().path
        return dir == "." ? "." : dir
    }

    private func shouldIgnoreFromCanvas(relativePath: String) -> Bool {
        let lowered = relativePath.lowercased()
        let name = URL(fileURLWithPath: lowered).lastPathComponent
        let excluded: Set<String> = [
            "license", "license.md", ".gitignore", ".gitattributes", ".ds_store",
        ]
        if excluded.contains(name) { return true }
        if lowered.hasPrefix(".canvas/agents/") { return true }
        if lowered.hasPrefix(".canvas/tasks/") || lowered.hasPrefix(".canvas/outputs/") {
            return true
        }
        if lowered.hasPrefix(".canvas/layout.json") { return true }
        if lowered.hasPrefix(".canvas/project.json") { return true }
        return false
    }

    private nonisolated func scanProjectTree(
        rootPath: String,
        expandedPaths: Set<String>
    ) -> (files: Set<String>, tree: [ProjectTreeItem]) {
        let rootURL = URL(fileURLWithPath: rootPath, isDirectory: true)
        var files: Set<String> = []
        let tree = scanTreeChildren(
            at: rootURL,
            rootPath: rootPath,
            depth: 0,
            expandedPaths: expandedPaths,
            files: &files
        )
        return (files, tree)
    }

    private nonisolated func scanTreeChildren(
        at directoryURL: URL,
        rootPath: String,
        depth: Int,
        expandedPaths: Set<String>,
        files: inout Set<String>
    ) -> [ProjectTreeItem] {
        guard
            let items = try? FileManager.default.contentsOfDirectory(
                at: directoryURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsPackageDescendants]
            )
        else { return [] }

        let sorted = items.sorted {
            $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent)
                == .orderedAscending
        }
        var result: [ProjectTreeItem] = []

        for itemURL in sorted {
            let relativePath = itemURL.path.replacingOccurrences(of: rootPath + "/", with: "")
            let name = itemURL.lastPathComponent
            guard !shouldIgnorePath(relativePath: relativePath) else { continue }
            let isDir =
                (try? itemURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true

            if isDir {
                if depth >= 5
                    && !isDepthExpanded(relativePath: relativePath, expandedPaths: expandedPaths)
                {
                    result.append(
                        ProjectTreeItem(
                            id: "\(relativePath)/...",
                            name: "...",
                            relativePath: relativePath,
                            isDirectory: true,
                            children: nil,
                            isTruncatedDepth: true
                        ))
                    continue
                }
                let children = scanTreeChildren(
                    at: itemURL,
                    rootPath: rootPath,
                    depth: depth + 1,
                    expandedPaths: expandedPaths,
                    files: &files
                )
                result.append(
                    ProjectTreeItem(
                        id: relativePath,
                        name: name,
                        relativePath: relativePath,
                        isDirectory: true,
                        children: children
                    ))
            } else {
                files.insert(relativePath)
                result.append(
                    ProjectTreeItem(
                        id: relativePath,
                        name: name,
                        relativePath: relativePath,
                        isDirectory: false,
                        children: nil
                    ))
            }
        }
        return result
    }

    private nonisolated func isDepthExpanded(relativePath: String, expandedPaths: Set<String>)
        -> Bool
    {
        expandedPaths.contains { relativePath == $0 || relativePath.hasPrefix($0 + "/") }
    }

    private nonisolated func shouldIgnorePath(relativePath: String) -> Bool {
        let parts = relativePath.split(separator: "/").map(String.init)
        guard !parts.isEmpty else { return false }

        if parts[0] == ".canvas" {
            if parts.count == 1 { return false }
            if parts[1] == "notes" || parts[1] == "outputs" || parts[1] == "tasks" {
                return false
            }
            return true
        }

        let blockedDirectories: Set<String> = [
            ".git", "node_modules", "__pycache__", ".next", "dist", "build",
        ]
        if parts.contains(where: { blockedDirectories.contains($0) }) {
            return true
        }

        let file = parts.last ?? relativePath
        if file == ".DS_Store" || file == ".env" { return true }
        if file.hasSuffix(".pyc") || file.hasSuffix(".o") || file.hasSuffix(".class") {
            return true
        }
        return false
    }

    private nonisolated func shouldWatchDirectory(relativePath: String) -> Bool {
        !shouldIgnorePath(relativePath: relativePath)
    }

    private func shouldAutoCreateCanvasNode(relativePath: String) -> Bool {
        guard !shouldIgnoreFromCanvas(relativePath: relativePath) else { return false }
        guard !relativePath.hasPrefix(folderNodePrefix) else { return false }
        guard !shouldRunInitialAutoLayout else { return false }
        return !layoutState.nodes.isEmpty
    }

    private func nextAutoCreatedNodePoint() -> CGPoint {
        let center = centerPoint()
        let maxX = layoutState.nodes.values.map(\.x).max() ?? Double(center.x)
        return CGPoint(x: maxX + 300, y: Double(center.y))
    }

    private func relativePath(forAbsolutePath path: String) -> String? {
        guard let root = validatedProjectRootPath() else { return nil }
        guard path.hasPrefix(root + "/") else { return nil }
        return String(path.dropFirst(root.count + 1))
    }

    private func addOrRevealProjectFileNode(relativePath: String, explicitPosition: CGPoint?) {
        guard !relativePath.hasPrefix(folderNodePrefix) else { return }
        guard let url = fileURLForRelativePath(relativePath) else { return }
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        if nodeMeta[relativePath] != nil {
            send(["type": "highlightNodes", "payload": ["nodeIds": [relativePath]]])
            return
        }

        let point: CGPoint
        if let explicitPosition {
            point = explicitPosition
        } else if let saved = layoutState.nodes[relativePath] {
            point = CGPoint(x: saved.x, y: saved.y)
        } else {
            point = centerPoint()
        }
        layoutState.nodes[relativePath] = CanvasLayoutNode(
            x: point.x, y: point.y, width: nil, collapsed: nil)
        scheduleLayoutSave()

        let state = loadFileState(url: url, keepExistingOnMissing: false)
        let node = OutboundNode(
            id: relativePath,
            type: "file",
            label: state.label,
            content: state.content ?? "",
            filePath: url.path,
            timestamp: nil,
            fileState: state,
            x: point.x,
            y: point.y
        )
        nodeMeta[relativePath] = NodeMeta(
            type: "file", filePath: url.path, fileModifiedAt: state.modifiedAt)
        fileWatcher.watch(nodeId: relativePath, path: url.path)
        if isReady { sendAddNode(node) } else { queuedNodes.append(node) }
        nodeCount = nodeMeta.count
    }

    private func addOrRevealFolderNode(
        relativePath: String, fileCount: Int, explicitPosition: CGPoint?
    ) {
        let nodeId = folderNodePrefix + relativePath
        if nodeMeta[nodeId] != nil {
            send(["type": "highlightNodes", "payload": ["nodeIds": [nodeId]]])
            return
        }

        let point: CGPoint
        if let explicitPosition {
            point = explicitPosition
        } else if let saved = layoutState.nodes[nodeId] {
            point = CGPoint(x: saved.x, y: saved.y)
        } else {
            point = centerPoint()
        }
        layoutState.nodes[nodeId] = CanvasLayoutNode(
            x: point.x, y: point.y, width: nil, collapsed: true)

        let fileState = FileNodeState(
            label: "📁 \(relativePath) · \(fileCount) files",
            content: "Click to expand in sidebar",
            filePath: relativePath,
            extensionHint: "",
            lineCount: nil,
            status: "folder",
            subtitle: "",
            notice: "",
            modifiedAt: nil
        )
        let node = OutboundNode(
            id: nodeId,
            type: "file",
            label: fileState.label,
            content: fileState.content ?? "",
            filePath: relativePath,
            timestamp: nil,
            fileState: fileState,
            x: point.x,
            y: point.y
        )
        nodeMeta[nodeId] = NodeMeta(type: "folder", filePath: relativePath, fileModifiedAt: nil)
        if isReady { sendAddNode(node) } else { queuedNodes.append(node) }
        nodeCount = nodeMeta.count
    }

    private func markdownBodyExcludingFrontMatter(_ text: String) -> String {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else { return text }
        var index = 1
        while index < lines.count, lines[index].trimmingCharacters(in: .whitespaces) != "---" {
            index += 1
        }
        guard index + 1 < lines.count else { return text }
        return lines[(index + 1)...].joined(separator: "\n")
    }

    private func noteColorFromFrontMatter(_ markdown: String) -> String {
        let lines = markdown.split(separator: "\n", omittingEmptySubsequences: false).map(
            String.init)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else { return "yellow" }
        var index = 1
        while index < lines.count, lines[index].trimmingCharacters(in: .whitespaces) != "---" {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            if line.lowercased().hasPrefix("color:") {
                let value = line.split(separator: ":", maxSplits: 1).last?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "\"", with: "")
                if let value, !value.isEmpty { return value }
            }
            index += 1
        }
        return "yellow"
    }

    private func rewriteNoteMarkdownColor(_ markdown: String, color: String, fileURL: URL) -> String
    {
        let lines = markdown.split(separator: "\n", omittingEmptySubsequences: false).map(
            String.init)
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---" {
            var mutable = lines
            var close = 1
            while close < mutable.count,
                mutable[close].trimmingCharacters(in: .whitespaces) != "---"
            {
                close += 1
            }
            if close < mutable.count {
                var replaced = false
                for index in 1..<close {
                    let trimmed = mutable[index].trimmingCharacters(in: .whitespaces)
                    if trimmed.lowercased().hasPrefix("color:") {
                        mutable[index] = "color: \(color)"
                        replaced = true
                        break
                    }
                }
                if !replaced {
                    mutable.insert("color: \(color)", at: close)
                }
                return mutable.joined(separator: "\n")
            }
        }

        let title = fileURL.deletingPathExtension().lastPathComponent
        return """
            ---
            title: \(title)
            color: \(color)
            ---
            \(markdown)
            """
    }

    private func missingTaskDependencies(for task: ParsedTaskFile) -> Int {
        guard !task.dependsOn.isEmpty else { return 0 }
        return task.dependsOn.reduce(0) { count, dependency in
            dependencyExists(dependency) ? count : (count + 1)
        }
    }

    private func dependencyExists(_ dependency: String) -> Bool {
        let trimmed = dependency.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let candidates: [String]
        if trimmed.hasPrefix(".canvas/tasks/") {
            candidates = [trimmed]
        } else if trimmed.hasSuffix(".md") {
            candidates = [".canvas/tasks/\(trimmed)"]
        } else {
            candidates = [".canvas/tasks/\(trimmed)", ".canvas/tasks/\(trimmed).md"]
        }
        return candidates.contains(where: { knownProjectFiles.contains($0) })
    }

    private func agentOutputNodeIDsProducing(file relativePath: String) -> [String] {
        guard !relativePath.isEmpty else { return [] }
        var outputIDs: [String] = []
        for (nodeId, meta) in nodeMeta where meta.type == "agent" {
            guard let path = meta.filePath else { continue }
            guard let raw = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            let parsed = parseTaskMarkdown(raw)
            if parsed.outputFiles.contains(relativePath) {
                outputIDs.append(nodeId)
            }
        }
        return outputIDs
    }

    private func producedFiles(for task: ActiveAgentTask) -> [String] {
        var ordered: [String] = []
        var seen: Set<String> = []
        func append(_ value: String) {
            guard !value.isEmpty, !seen.contains(value) else { return }
            seen.insert(value)
            ordered.append(value)
        }

        for snapshot in task.fileSnapshots {
            let current = readTextFromDisk(path: snapshot.path) ?? ""
            guard current != snapshot.content else { continue }
            if let relative = relativePath(forAbsolutePath: snapshot.path) {
                append(relative)
            }
        }

        if let rootPath = validatedProjectRootPath() {
            let latestFiles = scanProjectTree(
                rootPath: rootPath,
                expandedPaths: expandedTreeDepthPaths
            ).files
            let created = latestFiles.subtracting(task.baselineProjectFiles).sorted()
            for relative in created {
                if relative.hasPrefix(".canvas/outputs/") { continue }
                append(relative)
            }
        }
        return ordered
    }

    private func layoutFileURL(rootPath: String) -> URL {
        URL(fileURLWithPath: rootPath, isDirectory: true)
            .appendingPathComponent(".canvas", isDirectory: true)
            .appendingPathComponent("layout.json")
    }

    private func loadLayoutState(rootPath: String) {
        let url = layoutFileURL(rootPath: rootPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            layoutState = CanvasLayoutState()
            pinnedContextFiles = []
            shouldRunInitialAutoLayout = true
            saveLayoutState()
            return
        }
        guard let data = try? Data(contentsOf: url) else {
            Self.logger.warning("layout.json unreadable; resetting layout state")
            resetInvalidLayoutState(layoutFileURL: url)
            return
        }
        if let decoded = try? JSONDecoder().decode(CanvasLayoutState.self, from: data) {
            layoutState = decoded
            pinnedContextFiles = Array(Set(decoded.pinnedContext)).sorted()
            shouldRunInitialAutoLayout = decoded.nodes.isEmpty
            return
        }
        Self.logger.warning("layout.json parse failed; resetting layout state")
        resetInvalidLayoutState(layoutFileURL: url)
    }

    private func resetInvalidLayoutState(layoutFileURL url: URL) {
        backupInvalidLayoutFile(url)
        layoutState = CanvasLayoutState()
        pinnedContextFiles = []
        shouldRunInitialAutoLayout = true
        saveLayoutState()
    }

    private func backupInvalidLayoutFile(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let backupURL = url.deletingLastPathComponent()
            .appendingPathComponent("layout.corrupt-\(timestampForFileName()).json")
        do {
            try FileManager.default.moveItem(at: url, to: backupURL)
            Self.logger.warning(
                "Backed up invalid layout file to \(backupURL.path, privacy: .public)")
        } catch {
            Self.logger.error(
                "Failed to back up invalid layout file: \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    private func scheduleLayoutSave() {
        pendingLayoutSave?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.saveLayoutState()
        }
        pendingLayoutSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    private func saveLayoutState() {
        guard let rootPath = validatedProjectRootPath() else { return }
        let url = layoutFileURL(rootPath: rootPath)
        layoutState.version = 1
        layoutState.pinnedContext = pinnedContextFiles
        guard let data = try? JSONEncoder().encode(layoutState) else { return }
        try? data.write(to: url, options: .atomic)
    }

    private func snapshotNodePositions() -> [String: CanvasLayoutNode] {
        guard
            let snapshot = canvasSnapshot?.any as? [String: Any],
            let store = snapshot["store"] as? [String: Any]
        else { return [:] }
        var positions: [String: CanvasLayoutNode] = [:]
        for raw in store.values {
            guard
                let shape = raw as? [String: Any],
                let props = shape["props"] as? [String: Any],
                let nodeId = props["nodeId"] as? String,
                let x = asDouble(shape["x"]),
                let y = asDouble(shape["y"])
            else { continue }
            positions[nodeId] = CanvasLayoutNode(x: x, y: y, width: nil, collapsed: nil)
        }
        return positions
    }

    private func processLayoutInstructions() {
        let incoming = layoutState.instructions ?? []
        guard !incoming.isEmpty || !queuedLayoutInstructions.isEmpty else { return }
        let now = Date()
        let freshQueued = queuedLayoutInstructions.filter {
            now.timeIntervalSince($0.queuedAt) <= 10
        }
        var pending = incoming.map { QueuedLayoutInstruction(payload: $0, queuedAt: now) }
        pending.append(contentsOf: freshQueued)
        queuedLayoutInstructions = []

        for item in pending {
            if !applyLayoutInstruction(item.payload) {
                queuedLayoutInstructions.append(item)
            }
        }
        layoutState.instructions = []
        saveLayoutState()
    }

    private func layoutInstructionWarning(_ message: String) {
        Self.logger.warning("layout instruction skipped: \(message, privacy: .public)")
    }

    private func applyLayoutInstruction(_ payload: [String: JSONValue]) -> Bool {
        guard let action = payload["action"]?.stringValue else {
            layoutInstructionWarning("missing action")
            return true
        }
        switch action {
        case "add_node":
            guard
                let file = payload["file"]?.stringValue,
                let x = payload["x"]?.doubleValue,
                let y = payload["y"]?.doubleValue
            else {
                layoutInstructionWarning("add_node missing file/x/y")
                return true
            }
            guard knownProjectFiles.contains(file) else { return false }
            addOrRevealProjectFileNode(
                relativePath: file,
                explicitPosition: CGPoint(x: x, y: y)
            )
            return true
        case "remove_node":
            guard let file = payload["file"]?.stringValue else {
                layoutInstructionWarning("remove_node missing file")
                return true
            }
            if nodeMeta[file] != nil {
                removeNodeIDs([file])
            }
            return true
        case "move_node":
            guard
                let file = payload["file"]?.stringValue,
                let x = payload["x"]?.doubleValue,
                let y = payload["y"]?.doubleValue
            else {
                layoutInstructionWarning("move_node missing file/x/y")
                return true
            }
            layoutState.nodes[file] = CanvasLayoutNode(x: x, y: y, width: nil, collapsed: nil)
            send([
                "type": "moveNode",
                "payload": ["id": file, "x": x, "y": y],
            ])
            return true
        case "arrange":
            guard
                let files = payload["files"]?.stringArrayValue,
                let layout = payload["layout"]?.stringValue
            else {
                layoutInstructionWarning("arrange missing files/layout")
                return true
            }
            let (startX, startY) = resolveArrangeStart(files: files, payload: payload)
            applyArrangeInstruction(
                files: files,
                layout: layout,
                startX: startX,
                startY: startY,
                gap: payload["gap"]?.doubleValue
            )
            return true
        case "add_note":
            guard
                let title = payload["title"]?.stringValue,
                let content = payload["content"]?.stringValue,
                let x = payload["x"]?.doubleValue,
                let y = payload["y"]?.doubleValue
            else {
                layoutInstructionWarning("add_note missing title/content/x/y")
                return true
            }
            let color = payload["color"]?.stringValue ?? "yellow"
            createNoteFile(
                title: title,
                content: content,
                color: color,
                position: CGPoint(x: x, y: y)
            )
            return true
        case "group":
            let group = CanvasLayoutGroup(
                name: payload["name"]?.stringValue ?? "Group",
                files: payload["files"]?.stringArrayValue ?? [],
                color: payload["color"]?.stringValue,
                bounds: nil
            )
            layoutState.groups.append(group)
            send([
                "type": "upsertVisualGroup",
                "payload": [
                    "name": group.name,
                    "files": group.files,
                    "color": group.color ?? "#BBDEFB",
                ],
            ])
            return true
        default:
            layoutInstructionWarning("unknown action \(action)")
            return true
        }
    }

    private func applyArrangeInstruction(
        files: [String],
        layout: String,
        startX: Double,
        startY: Double,
        gap: Double?
    ) {
        let existing = files.filter { nodeMeta[$0] != nil || knownProjectFiles.contains($0) }
        guard !existing.isEmpty else { return }
        let step = gap ?? (layout == "vertical" ? 200 : 260)
        let columns = max(1, Int(sqrt(Double(existing.count)).rounded(.up)))
        for (index, file) in existing.enumerated() {
            let point: CGPoint
            switch layout {
            case "vertical":
                point = CGPoint(x: startX, y: startY + Double(index) * step)
            case "grid":
                let col = index % columns
                let row = index / columns
                point = CGPoint(x: startX + Double(col) * 260, y: startY + Double(row) * 200)
            case "radial":
                let radius = max(120, step)
                let angle = (Double(index) / Double(existing.count)) * (.pi * 2)
                point = CGPoint(
                    x: startX + cos(angle) * radius,
                    y: startY + sin(angle) * radius
                )
            default:
                point = CGPoint(x: startX + Double(index) * step, y: startY)
            }
            addOrRevealProjectFileNode(relativePath: file, explicitPosition: point)
            send([
                "type": "moveNode",
                "payload": ["id": file, "x": point.x, "y": point.y],
            ])
        }
        scheduleLayoutSave()
    }

    private func resolveArrangeStart(
        files: [String],
        payload: [String: JSONValue]
    ) -> (Double, Double) {
        if let x = payload["start_x"]?.doubleValue,
            let y = payload["start_y"]?.doubleValue
        {
            return (x, y)
        }
        for file in files {
            if let point = layoutState.nodes[file] {
                return (point.x, point.y)
            }
        }
        return (120, 120)
    }

    private func createNoteFile(title: String, content: String, color: String, position: CGPoint) {
        guard let rootPath = validatedProjectRootPath() else { return }
        ensureCanvasDirectoryStructure(rootPath: rootPath)
        let shortId = String(UUID().uuidString.prefix(8)).lowercased()
        let relativePath = ".canvas/notes/\(shortId).md"
        guard let url = fileURLForRelativePath(relativePath) else { return }
        let body = """
            ---
            title: \(title)
            color: \(color)
            ---
            \(content)
            """
        try? body.write(to: url, atomically: true, encoding: .utf8)
        addOrRevealProjectFileNode(relativePath: relativePath, explicitPosition: position)
    }

    private func sendAddNode(_ node: OutboundNode) {
        var payload: [String: Any] = [
            "id": node.id,
            "type": node.type,
            "label": node.label,
            "content": node.content,
            "x": node.x,
            "y": node.y,
            "pinned": pinnedContextFiles.contains(node.id),
        ]
        if let filePath = node.filePath { payload["filePath"] = filePath }
        if let timestamp = node.timestamp { payload["timestamp"] = timestamp }
        if let noteColor = node.noteColor { payload["noteColor"] = noteColor }
        if let missing = node.taskMissingDependencies { payload["missingDependencies"] = missing }
        if let fileState = node.fileState {
            payload["extensionHint"] = fileState.extensionHint
            if let lineCount = fileState.lineCount { payload["lineCount"] = lineCount }
            payload["status"] = fileState.status
            payload["subtitle"] = fileState.subtitle ?? ""
            payload["notice"] = fileState.notice ?? ""
        }

        send(["type": "addNode", "payload": payload])
    }

    private func restoreWorkspaceToCanvas() {
        if let snapshot = canvasSnapshot?.any {
            send([
                "type": "loadWorkspace",
                "payload": [
                    "canvasSnapshot": snapshot,
                    "nodeMeta": encodeNodeMeta(),
                ],
            ])
            for node in queuedNodes { sendAddNode(node) }
            queuedNodes.removeAll()
            return
        }

        for node in legacyNodes {
            sendAddNode(
                OutboundNode(
                    id: node.id,
                    type: node.type,
                    label: node.label,
                    content: node.content,
                    filePath: node.filePath,
                    timestamp: nil,
                    fileState: nil,
                    x: node.x,
                    y: node.y
                )
            )
        }
        for node in queuedNodes { sendAddNode(node) }
        queuedNodes.removeAll()
    }

    private func centerPoint() -> CGPoint {
        guard let webView else { return CGPoint(x: 220, y: 140) }
        return CGPoint(x: webView.bounds.midX - 120, y: webView.bounds.midY - 80)
    }

    private func makeFileNode(url: URL, x: CGFloat, y: CGFloat) -> OutboundNode {
        let state = loadFileState(url: url, keepExistingOnMissing: false)
        return OutboundNode(
            id: UUID().uuidString,
            type: "file",
            label: state.label,
            content: state.content ?? "",
            filePath: url.path,
            timestamp: nil,
            fileState: state,
            x: x,
            y: y
        )
    }

    private func loadFileState(url: URL, keepExistingOnMissing: Bool) -> FileNodeState {
        let path = url.path
        let label = url.lastPathComponent
        let ext = extensionHint(for: path)
        if !isRegularFile(url: url) {
            return FileNodeState(
                label: label,
                content: "",
                filePath: path,
                extensionHint: ext,
                lineCount: 0,
                status: "unsupported",
                subtitle: "",
                notice: "Package/folder — cannot preview",
                modifiedAt: fileModifiedAt(url: url)
            )
        }
        guard FileManager.default.fileExists(atPath: path) else {
            return FileNodeState(
                label: label,
                content: keepExistingOnMissing ? nil : "",
                filePath: path,
                extensionHint: ext,
                lineCount: keepExistingOnMissing ? nil : 0,
                status: "missing",
                subtitle: "(file deleted)",
                notice: "",
                modifiedAt: nil
            )
        }

        let data: Data
        do {
            data = try Data(contentsOf: url, options: [.mappedIfSafe])
        } catch {
            let denied = (error as NSError).code == NSFileReadNoPermissionError
            return FileNodeState(
                label: label,
                content: keepExistingOnMissing ? nil : "Cannot read: permission denied",
                filePath: path,
                extensionHint: ext,
                lineCount: keepExistingOnMissing ? nil : 1,
                status: denied ? "missing" : "unsupported",
                subtitle: denied ? "(permission denied)" : "(cannot read file)",
                notice: denied ? "Cannot read: permission denied" : error.localizedDescription,
                modifiedAt: nil
            )
        }

        let modifiedAt = fileModifiedAt(url: url)
        if data.prefix(512).contains(0) {
            return FileNodeState(
                label: label,
                content: "",
                filePath: path,
                extensionHint: ext,
                lineCount: 0,
                status: "binary",
                subtitle: "",
                notice: "Binary file — cannot preview",
                modifiedAt: modifiedAt
            )
        }

        let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        let totalLines = lineCount(for: text)
        if data.count > 100 * 1024 {
            return FileNodeState(
                label: label,
                content: firstLines(of: text, maxLines: 12),
                filePath: path,
                extensionHint: ext,
                lineCount: totalLines,
                status: "large",
                subtitle: "",
                notice: "Large file",
                modifiedAt: modifiedAt
            )
        }

        return FileNodeState(
            label: label,
            content: firstLines(of: text, maxLines: 12),
            filePath: path,
            extensionHint: ext,
            lineCount: totalLines,
            status: "normal",
            subtitle: "",
            notice: "",
            modifiedAt: modifiedAt
        )
    }

    private func firstLines(of text: String, maxLines: Int) -> String {
        text
            .split(separator: "\n", omittingEmptySubsequences: false)
            .prefix(maxLines)
            .joined(separator: "\n")
    }

    private func lineCount(for text: String) -> Int {
        if text.isEmpty { return 0 }
        return text.split(separator: "\n", omittingEmptySubsequences: false).count
    }

    private func extensionHint(for path: String) -> String {
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        return ext.isEmpty ? "" : ".\(ext)"
    }

    private func normalizedInputURL(for url: URL) -> URL? {
        if isRegularFile(url: url) { return url }
        if url.pathExtension.lowercased() == "xcodeproj" {
            let pbxproj = url.appendingPathComponent("project.pbxproj")
            if isRegularFile(url: pbxproj) { return pbxproj }
        }
        return nil
    }

    private func isRegularFile(url: URL) -> Bool {
        guard
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey]),
            values.isRegularFile == true
        else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    private func registerAllFileWatchers() {
        for (id, meta) in nodeMeta where meta.type == "file" && meta.filePath != nil {
            if let path = meta.filePath, !path.isEmpty {
                fileWatcher.watch(nodeId: id, path: path)
            }
        }
        warnIfWatcherCountHigh()
    }

    private func syncFileWatchers(previous: [String: NodeMeta], next: [String: NodeMeta]) {
        for (id, meta) in previous where meta.type == "file" && meta.filePath != nil {
            let nextMeta = next[id]
            if nextMeta?.filePath?.isEmpty != false {
                fileWatcher.unwatch(nodeId: id)
            }
        }
        for (id, meta) in next where meta.type == "file" && meta.filePath != nil {
            guard let path = meta.filePath, !path.isEmpty else {
                fileWatcher.unwatch(nodeId: id)
                continue
            }
            let oldPath = previous[id]?.filePath
            if oldPath != path || previous[id]?.filePath == nil {
                fileWatcher.watch(nodeId: id, path: path)
            }
        }
        warnIfWatcherCountHigh()
    }

    private func warnIfWatcherCountHigh() {
        let count = fileWatcher.watchCount()
        if count > 50 {
            Self.logger.warning("File watcher count is high (\(count, privacy: .public))")
        }
    }

    private func mergeNodeMeta(_ latest: [String: NodeMeta], previous: [String: NodeMeta])
        -> [String: NodeMeta]
    {
        var merged: [String: NodeMeta] = [:]
        for (id, var item) in latest {
            if let old = previous[id] {
                if old.type == "folder", item.type == "file", item.filePath == nil {
                    item.type = "folder"
                    item.filePath = old.filePath
                }
                if item.filePath == nil || item.filePath?.isEmpty == true {
                    item.filePath = old.filePath
                }
                if item.type == "file", old.filePath == item.filePath {
                    item.fileModifiedAt = old.fileModifiedAt
                } else if item.fileModifiedAt == nil {
                    item.fileModifiedAt = old.fileModifiedAt
                }
            }
            merged[id] = item
        }
        return merged
    }

    private func copyToPasteboard(_ value: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(value, forType: .string)
    }

    private func scheduleSave() {
        hasUnsavedChanges = true
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveWorkspace() }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    private func saveWorkspace() {
        let workspaceURL = currentWorkspaceURL ?? defaultWorkspaceURL()
        currentWorkspaceURL = workspaceURL
        let workspace = Workspace(
            format: Self.workspaceFormat,
            version: Self.workspaceVersion,
            workspaceName: workspaceName(from: workspaceURL),
            savedAt: ISO8601DateFormatter().string(from: Date()),
            canvasSnapshot: canvasSnapshot,
            nodeMeta: nodeMeta,
            agentTasks: agentTasks,
            fileLinks: buildWorkspaceFileLinks(),
            projectRootPath: projectRootPath,
            agentAccessLevel: agentAccessLevel
        )
        guard let data = try? JSONEncoder().encode(workspace) else { return }
        if data.count > 1_000_000 {
            Self.logger.warning(
                "Workspace JSON larger than 1MB (\(data.count, privacy: .public) bytes)")
        }

        try? FileManager.default.createDirectory(
            at: workspaceURL.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: nil
        )
        do {
            try data.write(to: workspaceURL, options: .atomic)
            hasUnsavedChanges = false
            updateWorkspaceDisplayName()
        } catch {
            Self.logger.error(
                "Failed to save workspace: \(error.localizedDescription, privacy: .public)")
        }
    }

    @discardableResult
    private func loadWorkspace() -> Bool {
        loadWorkspace(from: currentWorkspaceURL ?? defaultWorkspaceURL())
    }

    @discardableResult
    private func loadWorkspace(from url: URL) -> Bool {
        currentWorkspaceURL = url
        let previousMeta = nodeMeta
        guard let data = try? Data(contentsOf: url) else {
            updateWorkspaceDisplayName()
            return false
        }

        if let workspace = try? JSONDecoder().decode(Workspace.self, from: data) {
            canvasSnapshot = workspace.canvasSnapshot
            nodeMeta = workspace.nodeMeta
            agentTasks = workspace.agentTasks ?? []
            projectRootPath = workspace.projectRootPath
            agentAccessLevel = workspace.agentAccessLevel ?? .workspaceWrite
            legacyNodes = []
            syncFileWatchers(previous: previousMeta, next: nodeMeta)
            nodeCount = nodeMeta.count
            hasUnsavedChanges = false
            rebuildTaskHistory()
            updateWorkspaceDisplayName()
            return true
        }

        if let legacy = try? JSONDecoder().decode(LegacyWorkspace.self, from: data) {
            legacyNodes = legacy.nodes
            agentTasks = []
            nodeMeta = Dictionary(
                uniqueKeysWithValues: legacy.nodes.map {
                    let path = $0.filePath.isEmpty ? nil : $0.filePath
                    let modifiedAt: TimeInterval?
                    if let path {
                        modifiedAt = fileModifiedAt(url: URL(fileURLWithPath: path))
                    } else {
                        modifiedAt = nil
                    }
                    return (
                        $0.id, NodeMeta(type: $0.type, filePath: path, fileModifiedAt: modifiedAt)
                    )
                }
            )
            syncFileWatchers(previous: previousMeta, next: nodeMeta)
            nodeCount = nodeMeta.count
            hasUnsavedChanges = true
            rebuildTaskHistory()
            updateWorkspaceDisplayName()
            return true
        }

        backupCorruptWorkspace(url: url)
        clearWorkspaceState()
        syncFileWatchers(previous: previousMeta, next: nodeMeta)
        updateWorkspaceDisplayName()
        return false
    }

    private func defaultWorkspaceDirectoryURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first!
        return
            base
            .appendingPathComponent("ContextCanvas/workspaces", isDirectory: true)
    }

    private func defaultWorkspaceURL() -> URL {
        defaultWorkspaceDirectoryURL()
            .appendingPathComponent("default.contextcanvas.json")
    }

    private func ensureWorkspaceDirectoryExists() {
        try? FileManager.default.createDirectory(
            at: defaultWorkspaceDirectoryURL(),
            withIntermediateDirectories: true,
            attributes: nil
        )
    }

    private func clearWorkspaceState() {
        pendingSelectionPublish?.cancel()
        pendingSelectionPublish = nil
        pendingSelectionNodeIDs = nil
        pendingNodesUpdatedPublish?.cancel()
        pendingNodesUpdatedPublish = nil
        pendingNodesUpdatedPayload = nil
        canvasSnapshot = nil
        nodeMeta = [:]
        nodeCount = 0
        selectedNodeIds = []
        selectedNodeCount = 0
        selectedFileNodeCount = 0
        pinnedContextFiles = []
        projectFileTree = []
        projectFileCount = 0
        highlightedProjectFiles = []
        legacyNodes = []
        queuedNodes = []
        agentTasks = []
        layoutState = CanvasLayoutState()
        directoryLabelsPayload = []
        hasUnsavedChanges = false
        shouldRunInitialAutoLayout = false
        rebuildTaskHistory()
        for id in fileWatcher.watchedNodeIDs() {
            fileWatcher.unwatch(nodeId: id)
        }
    }

    private func recomputeSelectedFileNodeCount() {
        let count = selectedFilePaths(from: selectedNodeIds).count
        if selectedFileNodeCount != count {
            selectedFileNodeCount = count
        }
    }

    private func selectedFilePaths(from nodeIDs: [String]) -> [String] {
        var seen = Set<String>()
        var files: [String] = []
        for id in nodeIDs {
            guard let meta = nodeMeta[id], meta.type == "file" else { continue }
            if knownProjectFiles.contains(id) {
                if seen.insert(id).inserted {
                    files.append(id)
                }
                continue
            }
            guard let absolutePath = meta.filePath else { continue }
            guard let relative = relativePath(forAbsolutePath: absolutePath) else { continue }
            if seen.insert(relative).inserted {
                files.append(relative)
            }
        }
        return files.sorted()
    }

    private func restoreWorkspaceAfterLoad() {
        isHydrating = true
        send(["type": "clearCanvas", "payload": [:]])
        if let snapshot = canvasSnapshot?.any {
            send([
                "type": "loadWorkspace",
                "payload": [
                    "canvasSnapshot": snapshot,
                    "nodeMeta": encodeNodeMeta(),
                ],
            ])
        } else {
            for node in queuedNodes {
                sendAddNode(node)
            }
            queuedNodes.removeAll()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            self?.isHydrating = false
            self?.refreshFiles(onlyChanged: true)
        }
    }

    private func backupCorruptWorkspace(url: URL) {
        let backupURL = url.appendingPathExtension("backup")
        do {
            if FileManager.default.fileExists(atPath: backupURL.path) {
                try FileManager.default.removeItem(at: backupURL)
            }
            try FileManager.default.moveItem(at: url, to: backupURL)
            Self.logger.warning("Moved corrupt workspace to \(backupURL.path, privacy: .public)")
        } catch {
            Self.logger.error(
                "Failed to backup corrupt workspace: \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    private func updateWorkspaceDisplayName() {
        if let url = currentWorkspaceURL {
            workspaceDisplayName = workspaceName(from: url)
        } else {
            workspaceDisplayName = "Untitled Canvas"
        }
    }

    private func rebuildTaskHistory() {
        var items = agentTasks.suffix(10).reversed().map { task in
            let nodes =
                task.inputNodeIds + (task.outputNodeIds ?? [task.outputNodeId].compactMap { $0 })
            let status: AgentTaskStatus = task.exitCode == 0 ? .complete : .failed
            return AgentHistoryItem(
                id: task.id,
                timestamp: historyTimestampLabel(task.timestamp),
                promptPreview: String(task.prompt.prefix(40)),
                status: status,
                nodeIds: Array(Set(nodes))
            )
        }

        if let task = activeTask {
            items.insert(
                AgentHistoryItem(
                    id: task.id,
                    timestamp: "now",
                    promptPreview: String(task.prompt.prefix(40)),
                    status: .running,
                    nodeIds: task.inputNodeIds
                ),
                at: 0
            )
        }
        taskHistory = items
    }

    private func historyTimestampLabel(_ isoDate: String) -> String {
        let parser = ISO8601DateFormatter()
        guard let date = parser.date(from: isoDate) else { return isoDate }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        let relative = formatter.localizedString(for: date, relativeTo: Date())
        if relative.isEmpty { return "now" }
        return relative
    }

    private func buildWorkspaceFileLinks() -> [WorkspaceFileLink] {
        let root = validatedProjectRootPath()
        return nodeMeta.compactMap { id, meta in
            guard meta.type == "file", let path = meta.filePath, !path.isEmpty else { return nil }
            let relation: String
            if let root, path.hasPrefix(root + "/") || path == root {
                relation = "internal"
            } else {
                relation = "external"
            }
            return WorkspaceFileLink(nodeId: id, path: path, relation: relation)
        }.sorted { $0.nodeId < $1.nodeId }
    }

    private func timestampForFileName() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }

    private func workspaceName(from url: URL) -> String {
        var value = url.deletingPathExtension().lastPathComponent
        if value.hasSuffix(".contextcanvas") {
            value.removeLast(".contextcanvas".count)
        }
        return value.isEmpty ? "Untitled Canvas" : value
    }

    private func confirmDiscardOrSaveForNewWorkspace() -> Bool {
        guard hasUnsavedChanges else { return true }
        let alert = NSAlert()
        alert.messageText = "Save changes before creating a new workspace?"
        alert.informativeText = "Your current canvas has unsaved changes."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Don't Save")
        alert.addButton(withTitle: "Cancel")
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            saveWorkspaceNow()
            return true
        }
        if response == .alertSecondButtonReturn {
            return true
        }
        return false
    }

    private func seedOnboardingIfNeeded() {
        let key = "hasSeenOnboarding"
        if UserDefaults.standard.bool(forKey: key) { return }
        let center = centerPoint()
        let seedNodes: [OutboundNode] = [
            OutboundNode(
                id: UUID().uuidString,
                type: "note",
                label: "",
                content:
                    "👋 Welcome to Context Canvas\nSelect context, run a Codex task, and keep outputs linked to inputs.",
                filePath: nil,
                timestamp: nil,
                fileState: nil,
                x: center.x,
                y: center.y
            ),
            OutboundNode(
                id: UUID().uuidString,
                type: "note",
                label: "",
                content:
                    "Drop files here\nDrag files from Finder or click Add File in the toolbar.",
                filePath: nil,
                timestamp: nil,
                fileState: nil,
                x: center.x - 280,
                y: center.y + 40
            ),
            OutboundNode(
                id: UUID().uuidString,
                type: "note",
                label: "",
                content: "Select → Dispatch\nSelect nodes, write a task, press Cmd+Enter.",
                filePath: nil,
                timestamp: nil,
                fileState: nil,
                x: center.x + 280,
                y: center.y + 40
            ),
        ]
        for node in seedNodes {
            nodeMeta[node.id] = NodeMeta(type: "note", filePath: nil, fileModifiedAt: nil)
            queuedNodes.append(node)
        }
        nodeCount = nodeMeta.count
        hasUnsavedChanges = true
        UserDefaults.standard.set(true, forKey: key)
    }

    private func decodeNodeMeta(_ raw: [String: Any]) -> [String: NodeMeta] {
        guard
            JSONSerialization.isValidJSONObject(raw),
            let data = try? JSONSerialization.data(withJSONObject: raw),
            let decoded = try? JSONDecoder().decode([String: NodeMeta].self, from: data)
        else { return [:] }

        return decoded
    }

    private func encodeNodeMeta() -> [String: Any] {
        guard
            let data = try? JSONEncoder().encode(nodeMeta),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [:] }

        return object
    }

    private func fileModifiedAt(url: URL) -> TimeInterval? {
        guard
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
            let date = values.contentModificationDate
        else { return nil }

        return date.timeIntervalSince1970
    }
}
