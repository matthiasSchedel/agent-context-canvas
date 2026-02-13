import AppKit
import OSLog
import SwiftUI
import UniformTypeIdentifiers
import WebKit

private enum WorkspaceSplitOrientation {
    case horizontal
    case vertical
}

private enum AgentPanelTab: String, CaseIterable, Identifiable {
    case agents = "Agents"
    case history = "History"
    var id: String { rawValue }
}

private enum TabContent: Equatable {
    case canvas
    case canvasProxy
    case terminal
    case file(path: String)
    case agent(conversationId: String)
}

private struct EditorTab: Identifiable, Equatable {
    let id: UUID
    var content: TabContent
    var isPreview: Bool
    var isModified: Bool
    var title: String
    var pendingLine: Int?
}

private struct TabGroup: Identifiable {
    let id: UUID
    var tabs: [EditorTab]
    var activeTabId: UUID?
}

private struct AgentChatMessage: Codable, Identifiable, Hashable {
    let id: String
    var role: String
    var content: String
    var timestamp: Date
}

private struct AgentConversation: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var agentType: String
    var contextFiles: [String]
    var messages: [AgentChatMessage]
    var status: String
    var createdAt: Date?
    var updatedAt: Date?
    var changedFiles: [String]?
}

private let agentCancelCurrentToken = "[Cancel current]"

private func splitAgentCancelToken(in text: String) -> (before: String, after: String)? {
    guard let range = text.range(of: agentCancelCurrentToken) else { return nil }
    let before = text[..<range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
    let after = text[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
    return (String(before), String(after))
}

private struct StoredProjectTabState: Codable {
    var lastOpenedFiles: [String]?
    var lastActiveTab: String?
}

@MainActor
private final class WorkspaceTabsController: ObservableObject {
    @Published var groups: [TabGroup]
    @Published var splitOrientation: WorkspaceSplitOrientation?
    @Published var splitRatio: CGFloat = 0.5
    @Published var activeGroupId: UUID
    @Published private(set) var conversations: [AgentConversation] = []
    @Published var activeConversationId: String?
    @Published var activeAgentPanelTab: AgentPanelTab = .agents

    weak var bridge: BridgeController?
    private var saveHandlers: [UUID: () -> Void] = [:]
    private var lastProjectRootPath: String?
    private var pendingAgentPlaceholderIDs: [String: String] = [:]
    private var pendingAgentTimeouts: [String: DispatchWorkItem] = [:]
    private var pendingPinnedContextFiles: [String] = []
    private var cancelledConversationIDs: Set<String> = []

    init() {
        let group = TabGroup(
            id: UUID(),
            tabs: [Self.canvasTab()],
            activeTabId: nil
        )
        var seeded = group
        seeded.activeTabId = seeded.tabs.first?.id
        groups = [seeded]
        activeGroupId = seeded.id
    }

    func attachBridge(_ bridge: BridgeController) {
        if self.bridge !== bridge {
            self.bridge = bridge
            bridge.projectTabStateProvider = { [weak self] in
                guard let self else {
                    return (files: [], active: "canvas")
                }
                return self.currentProjectTabState()
            }
            bridge.onOpenFileRequest = { [weak self] relativePath in
                Task { @MainActor in
                    self?.openFile(relativePath: relativePath, preview: false, line: nil)
                }
            }
            bridge.onPinnedContextChanged = { [weak self] files in
                Task { @MainActor in
                    self?.applyPinnedContext(files)
                }
            }
            bridge.onOpenDirectoryRequest = { [weak self] relativePath in
                Task { @MainActor in
                    self?.bridge?.expandTruncatedDirectory(relativePath: relativePath)
                }
            }
        }
        refreshForCurrentProject(force: false)
    }

    func refreshForCurrentProject(force: Bool) {
        let current = bridge?.projectRootPath
        guard force || current != lastProjectRootPath else { return }
        lastProjectRootPath = current
        groups = [TabGroup(id: UUID(), tabs: [Self.canvasTab()], activeTabId: nil)]
        groups[0].activeTabId = groups[0].tabs.first?.id
        activeGroupId = groups[0].id
        splitOrientation = nil
        splitRatio = 0.5
        pendingAgentPlaceholderIDs = [:]
        pendingAgentTimeouts.values.forEach { $0.cancel() }
        pendingAgentTimeouts.removeAll()
        pendingPinnedContextFiles = bridge?.pinnedContextFiles ?? []
        loadConversations()
        activeConversationId = conversations.first?.id
        activeAgentPanelTab = .agents
        restoreTabsFromProjectStateIfAvailable()
    }

    func group(for id: UUID) -> TabGroup? {
        groups.first(where: { $0.id == id })
    }

    func activeTab(in groupId: UUID) -> EditorTab? {
        guard
            let group = group(for: groupId),
            let activeTabId = group.activeTabId
        else { return nil }
        return group.tabs.first(where: { $0.id == activeTabId })
    }

    func activeTab() -> EditorTab? {
        activeTab(in: activeGroupId)
    }

    func selectGroup(_ groupId: UUID) {
        if groups.contains(where: { $0.id == groupId }) {
            activeGroupId = groupId
        } else if let first = groups.first {
            activeGroupId = first.id
        }
        persistProjectStateSoon()
    }

    func selectTab(_ tabId: UUID, in groupId: UUID) {
        let idx = resolvedGroupIndex(preferredGroupId: groupId)
        groups[idx].activeTabId = tabId
        activeGroupId = groups[idx].id
        if let tab = groups[idx].tabs.first(where: { $0.id == tabId }),
            case .agent(let conversationId) = tab.content,
            let conv = conversation(id: conversationId)
        {
            pendingPinnedContextFiles = conv.contextFiles
            bridge?.setPinnedContextFiles(conv.contextFiles)
        }
        persistProjectStateSoon()
    }

    func closeActiveTab() {
        guard let active = activeTab() else { return }
        closeTab(active.id, in: activeGroupId)
    }

    func closeTab(_ tabId: UUID, in groupId: UUID) {
        guard let groupIndex = groups.firstIndex(where: { $0.id == groupId }) else { return }
        guard let tabIndex = groups[groupIndex].tabs.firstIndex(where: { $0.id == tabId }) else {
            return
        }
        if case .canvas = groups[groupIndex].tabs[tabIndex].content {
            return
        }
        groups[groupIndex].tabs.remove(at: tabIndex)
        saveHandlers.removeValue(forKey: tabId)
        if groups[groupIndex].tabs.isEmpty {
            if groups.count > 1 {
                groups.remove(at: groupIndex)
                if groups.count <= 1 {
                    splitOrientation = nil
                    splitRatio = 0.5
                }
                activeGroupId = groups.first?.id ?? activeGroupId
                persistProjectStateSoon()
            } else {
                groups[groupIndex].tabs = [Self.canvasTab()]
                groups[groupIndex].activeTabId = groups[groupIndex].tabs.first?.id
                persistProjectStateSoon()
            }
            return
        }
        let newIndex = max(0, min(tabIndex, groups[groupIndex].tabs.count - 1))
        groups[groupIndex].activeTabId = groups[groupIndex].tabs[newIndex].id
        persistProjectStateSoon()
    }

    func cycleTabsForward() {
        let groupIndex = resolvedGroupIndex()
        let tabs = groups[groupIndex].tabs
        guard tabs.count > 1 else { return }
        let current = tabs.firstIndex(where: { $0.id == groups[groupIndex].activeTabId }) ?? 0
        let next = (current + 1) % tabs.count
        groups[groupIndex].activeTabId = tabs[next].id
        persistProjectStateSoon()
    }

    func splitActivePane(_ orientation: WorkspaceSplitOrientation) {
        guard let active = activeTab() else { return }
        guard groups.count < 4 else { return }
        let sourceGroupIndex = resolvedGroupIndex()
        if groups.count == 1 {
            splitOrientation = orientation
        }
        var tabToInsert: EditorTab
        switch active.content {
        case .canvas:
            tabToInsert = EditorTab(
                id: UUID(),
                content: .canvasProxy,
                isPreview: false,
                isModified: false,
                title: "Canvas (Focus)",
                pendingLine: nil
            )
        default:
            guard
                let activeTabIndex = groups[sourceGroupIndex].tabs.firstIndex(where: {
                    $0.id == active.id
                })
            else { return }
            tabToInsert = groups[sourceGroupIndex].tabs.remove(at: activeTabIndex)
            if groups[sourceGroupIndex].tabs.isEmpty {
                let replacement = Self.canvasTab()
                groups[sourceGroupIndex].tabs = [replacement]
                groups[sourceGroupIndex].activeTabId = replacement.id
            } else {
                let nextIndex = max(
                    0,
                    min(activeTabIndex, groups[sourceGroupIndex].tabs.count - 1)
                )
                groups[sourceGroupIndex].activeTabId = groups[sourceGroupIndex].tabs[nextIndex].id
            }
        }
        let newGroup = TabGroup(id: UUID(), tabs: [tabToInsert], activeTabId: tabToInsert.id)
        groups.append(newGroup)
        activeGroupId = newGroup.id
        persistProjectStateSoon()
    }

    func moveTab(tabId: UUID, from sourceGroupId: UUID, to destinationGroupId: UUID) {
        guard sourceGroupId != destinationGroupId else { return }
        guard let sourceIndex = groups.firstIndex(where: { $0.id == sourceGroupId }) else {
            return
        }
        guard let tabIndex = groups[sourceIndex].tabs.firstIndex(where: { $0.id == tabId }) else {
            return
        }
        let moving = groups[sourceIndex].tabs[tabIndex]
        if case .canvas = moving.content {
            return
        }

        groups[sourceIndex].tabs.remove(at: tabIndex)
        normalizeGroupAfterTabRemoval(groupIndex: sourceIndex, removedTabIndex: tabIndex)

        guard let destinationIndex = groups.firstIndex(where: { $0.id == destinationGroupId })
        else {
            persistProjectStateSoon()
            return
        }
        if let existing = groups[destinationIndex].tabs.first(where: {
            $0.content == moving.content
        }) {
            groups[destinationIndex].activeTabId = existing.id
            activeGroupId = groups[destinationIndex].id
            persistProjectStateSoon()
            return
        }
        groups[destinationIndex].tabs.append(moving)
        groups[destinationIndex].activeTabId = moving.id
        activeGroupId = groups[destinationIndex].id
        persistProjectStateSoon()
    }

    func focusCanvasTab() {
        for groupIndex in groups.indices {
            if let idx = groups[groupIndex].tabs.firstIndex(where: {
                if case .canvas = $0.content { return true }
                return false
            }) {
                groups[groupIndex].activeTabId = groups[groupIndex].tabs[idx].id
                activeGroupId = groups[groupIndex].id
                persistProjectStateSoon()
                return
            }
        }
    }

    func makeTabPermanent(_ tabId: UUID) {
        mutateTab(tabId) { tab in
            tab.isPreview = false
        }
        persistProjectStateSoon()
    }

    func markTabModified(_ tabId: UUID, modified: Bool) {
        mutateTab(tabId) { tab in
            guard tab.isModified != modified || (modified && tab.isPreview) else {
                return
            }
            tab.isModified = modified
            if modified { tab.isPreview = false }
        }
    }

    func saveActiveFileNow() {
        guard let active = activeTab() else { return }
        if case .file = active.content {
            saveHandlers[active.id]?()
        }
    }

    func registerSaveHandler(tabId: UUID, handler: @escaping () -> Void) {
        saveHandlers[tabId] = handler
    }

    func unregisterSaveHandler(tabId: UUID) {
        saveHandlers.removeValue(forKey: tabId)
    }

    func consumePendingLine(for tabId: UUID) {
        mutateTab(tabId) { tab in
            tab.pendingLine = nil
        }
    }

    func openFile(relativePath: String, preview: Bool, line: Int?) {
        let clean = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }

        if !preview {
            for groupIndex in groups.indices {
                if let tabIndex = groups[groupIndex].tabs.firstIndex(where: { tab in
                    if case .file(let path) = tab.content { return path == clean }
                    return false
                }) {
                    groups[groupIndex].activeTabId = groups[groupIndex].tabs[tabIndex].id
                    activeGroupId = groups[groupIndex].id
                    if let line {
                        groups[groupIndex].tabs[tabIndex].pendingLine = line
                    }
                    groups[groupIndex].tabs[tabIndex].isPreview = false
                    persistProjectStateSoon()
                    return
                }
            }
        }

        let groupIndex = resolvedGroupIndex()
        if let existingIndex = groups[groupIndex].tabs.firstIndex(where: { tab in
            if case .file(let path) = tab.content { return path == clean }
            return false
        }) {
            groups[groupIndex].activeTabId = groups[groupIndex].tabs[existingIndex].id
            if let line {
                groups[groupIndex].tabs[existingIndex].pendingLine = line
            }
            if !preview {
                groups[groupIndex].tabs[existingIndex].isPreview = false
            }
            persistProjectStateSoon()
            return
        }
        let title = URL(fileURLWithPath: clean).lastPathComponent
        let nextTab = EditorTab(
            id: UUID(),
            content: .file(path: clean),
            isPreview: preview,
            isModified: false,
            title: title,
            pendingLine: line
        )
        if preview,
            let previewIndex = groups[groupIndex].tabs.firstIndex(where: { tab in
                tab.isPreview
                    && {
                        if case .file = tab.content { return true }
                        return false
                    }()
            })
        {
            groups[groupIndex].tabs[previewIndex] = nextTab
        } else {
            groups[groupIndex].tabs.append(nextTab)
        }
        groups[groupIndex].activeTabId = nextTab.id
        persistProjectStateSoon()
    }

    func newAgentChat(contextFiles: [String] = [], title: String? = nil, in groupId: UUID? = nil) {
        _ = groupId
        guard bridge?.hasOpenProject == true else { return }
        let conversationId = UUID().uuidString
        let seededContext = Array(Set(contextFiles + pendingPinnedContextFiles)).sorted()
        let now = Date()
        let conversation = AgentConversation(
            id: conversationId,
            title: title ?? "New Conversation",
            agentType: "coder",
            contextFiles: seededContext,
            messages: [],
            status: "idle",
            createdAt: now,
            updatedAt: now,
            changedFiles: []
        )
        upsertConversation(conversation)
        activeConversationId = conversationId
        activeAgentPanelTab = .agents
        bridge?.isAgentPanelVisible = true
        bridge?.setPinnedContextFiles(conversation.contextFiles)
        persistProjectStateSoon()
    }

    func openTerminalTab(in groupId: UUID? = nil) {
        _ = groupId
    }

    func openAgentConversation(conversationId: String, in groupId: UUID? = nil) {
        _ = groupId
        guard let conv = conversations.first(where: { $0.id == conversationId }) else { return }
        activeConversationId = conv.id
        activeAgentPanelTab = .agents
        bridge?.isAgentPanelVisible = true
        pendingPinnedContextFiles = conv.contextFiles
        bridge?.setPinnedContextFiles(conv.contextFiles)
        persistProjectStateSoon()
    }

    func cancelRunningConversation() {
        guard let runningId = conversations.first(where: { $0.status == "running" })?.id else {
            return
        }
        cancelledConversationIDs.insert(runningId)
        bridge?.cancelStandaloneAgentRun()
    }

    func conversation(id: String) -> AgentConversation? {
        conversations.first(where: { $0.id == id })
    }

    func addContextFiles(conversationId: String, files: [String]) {
        guard !files.isEmpty else { return }
        guard var conv = conversation(id: conversationId) else { return }
        var merged = Set(conv.contextFiles)
        for file in files where !file.isEmpty { merged.insert(file) }
        conv.contextFiles = merged.sorted()
        conv.updatedAt = Date()
        upsertConversation(conv)
        pendingPinnedContextFiles = conv.contextFiles
        bridge?.setPinnedContextFiles(conv.contextFiles)
    }

    func removeContextFile(conversationId: String, file: String) {
        guard !file.isEmpty else { return }
        guard var conv = conversation(id: conversationId) else { return }
        conv.contextFiles.removeAll { $0 == file }
        conv.updatedAt = Date()
        upsertConversation(conv)
        pendingPinnedContextFiles = conv.contextFiles
        bridge?.setPinnedContextFiles(conv.contextFiles)
    }

    func sendAgentMessage(conversationId: String, content: String) {
        let clean = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        guard var conv = conversation(id: conversationId) else { return }
        if conv.status == "running" {
            conv.messages.append(
                AgentChatMessage(
                    id: UUID().uuidString,
                    role: "agent",
                    content: "Agent is busy. \(agentCancelCurrentToken) or wait.",
                    timestamp: Date()
                )
            )
            conv.updatedAt = Date()
            upsertConversation(conv)
            return
        }
        if conversations.contains(where: { $0.status == "running" && $0.id != conversationId }) {
            conv.messages.append(
                AgentChatMessage(
                    id: UUID().uuidString,
                    role: "agent",
                    content: "Agent is busy. \(agentCancelCurrentToken) or wait.",
                    timestamp: Date()
                )
            )
            conv.updatedAt = Date()
            upsertConversation(conv)
            return
        }
        if conv.messages.first(where: { $0.role == "user" }) == nil {
            conv.title = String(clean.prefix(30))
        }
        let autoReferences = detectReferencedProjectFiles(in: clean)
        if !autoReferences.isEmpty {
            var merged = Set(conv.contextFiles)
            autoReferences.forEach { merged.insert($0) }
            conv.contextFiles = merged.sorted()
        }

        conv.messages.append(
            AgentChatMessage(
                id: UUID().uuidString,
                role: "user",
                content: clean,
                timestamp: Date()
            )
        )
        let placeholder = AgentChatMessage(
            id: UUID().uuidString,
            role: "agent",
            content: "Running command...",
            timestamp: Date()
        )
        conv.messages.append(placeholder)
        pendingAgentPlaceholderIDs[conversationId] = placeholder.id
        conv.status = "running"
        conv.updatedAt = Date()
        upsertConversation(conv)
        scheduleAgentTimeout(for: conversationId)

        let contextFiles = effectiveContextFiles(for: conv)
        let prompt = conversationPrompt(for: conv, effectiveContextFiles: contextFiles)
        activeConversationId = conversationId
        activeAgentPanelTab = .agents
        bridge?.runStandaloneAgentPrompt(
            prompt: prompt,
            contextRelativeFiles: contextFiles,
            agentType: conv.agentType
        ) { [weak self] exitCode, reply in
            guard let self else { return }
            self.finalizeAgentConversation(
                conversationId: conversationId,
                exitCode: exitCode,
                reply: reply
            )
        }
    }

    private func conversationPrompt(
        for conversation: AgentConversation,
        effectiveContextFiles: [String]
    ) -> String {
        let agentPrompt = agentDefinition(for: conversation.agentType)
        let serialized = conversation.messages.filter { item in
            item.content != "Running command..."
        }.map { item in
            "\(item.role.capitalized): \(item.content)"
        }.joined(separator: "\n\n")
        return """
            Agent definition:
            \(agentPrompt)

            Continue this chat conversation. Be concise and actionable.
            Always end with a short plain-text summary of what changed.

            Context files:
            \(effectiveContextFiles.map { "- \($0)" }.joined(separator: "\n"))

            Conversation:
            \(serialized)
            """
    }

    private func mutateTab(_ tabId: UUID, _ mutate: (inout EditorTab) -> Void) {
        for groupIndex in groups.indices {
            guard let tabIndex = groups[groupIndex].tabs.firstIndex(where: { $0.id == tabId })
            else {
                continue
            }
            mutate(&groups[groupIndex].tabs[tabIndex])
            return
        }
    }

    private func normalizeGroupAfterTabRemoval(groupIndex: Int, removedTabIndex: Int) {
        guard groups.indices.contains(groupIndex) else { return }
        if groups[groupIndex].tabs.isEmpty {
            if groups.count > 1 {
                let removedGroupId = groups[groupIndex].id
                groups.remove(at: groupIndex)
                if groups.count <= 1 {
                    splitOrientation = nil
                    splitRatio = 0.5
                }
                if activeGroupId == removedGroupId {
                    activeGroupId = groups.first?.id ?? activeGroupId
                }
            } else {
                let fallback = Self.canvasTab()
                groups[groupIndex].tabs = [fallback]
                groups[groupIndex].activeTabId = fallback.id
            }
            return
        }
        let nextIndex = max(0, min(removedTabIndex, groups[groupIndex].tabs.count - 1))
        groups[groupIndex].activeTabId = groups[groupIndex].tabs[nextIndex].id
    }

    private func findTab(content: TabContent) -> (groupId: UUID, tabId: UUID)? {
        for group in groups {
            if let tab = group.tabs.first(where: { $0.content == content }) {
                return (group.id, tab.id)
            }
        }
        return nil
    }

    func selectedCanvasFileCount() -> Int {
        bridge?.selectedFileNodeCount ?? 0
    }

    var runningConversationCount: Int {
        conversations.filter { $0.status == "running" }.count
    }

    func availableAgentTypes() -> [String] {
        var ordered = ["coder", "reviewer", "planner", "tester"]
        guard let root = bridge?.projectRootURL else { return ordered }
        let agentsDir = root.appendingPathComponent("agents", isDirectory: true)
        guard
            let urls = try? FileManager.default.contentsOfDirectory(
                at: agentsDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
            )
        else { return ordered }
        for url in urls where url.pathExtension.lowercased() == "md" {
            let name = url.deletingPathExtension().lastPathComponent.lowercased()
            guard !name.isEmpty else { continue }
            if !ordered.contains(name) { ordered.append(name) }
        }
        return ordered
    }

    func setAgentType(conversationId: String, agentType: String) {
        let clean = agentType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !clean.isEmpty else { return }
        guard var conv = conversation(id: conversationId) else { return }
        guard conv.agentType != clean else { return }
        conv.agentType = clean
        conv.updatedAt = Date()
        upsertConversation(conv)
    }

    func effectiveContextFiles(for conversation: AgentConversation) -> [String] {
        var merged = Set(conversation.contextFiles)
        for path in bridge?.pinnedContextFiles ?? [] {
            if !path.isEmpty {
                merged.insert(path)
            }
        }
        for path in bridge?.selectedCanvasFileRelativePaths() ?? [] {
            if !path.isEmpty {
                merged.insert(path)
            }
        }
        return merged.sorted()
    }

    private func applyPinnedContext(_ files: [String]) {
        pendingPinnedContextFiles = files
        if let conversationId = activeConversationId, var conv = conversation(id: conversationId) {
            conv.contextFiles = files
            conv.updatedAt = Date()
            upsertConversation(conv)
        }
    }

    private func resolvedGroupIndex(preferredGroupId: UUID? = nil) -> Int {
        if groups.isEmpty {
            let fallback = TabGroup(id: UUID(), tabs: [Self.canvasTab()], activeTabId: nil)
            groups = [fallback]
            groups[0].activeTabId = groups[0].tabs.first?.id
            activeGroupId = groups[0].id
            return 0
        }
        if let preferredGroupId,
            let preferredIndex = groups.firstIndex(where: { $0.id == preferredGroupId })
        {
            activeGroupId = groups[preferredIndex].id
            return preferredIndex
        }
        if let activeIndex = groups.firstIndex(where: { $0.id == activeGroupId }) {
            return activeIndex
        }
        activeGroupId = groups[0].id
        return 0
    }

    private func finalizeAgentConversation(conversationId: String, exitCode: Int, reply: String) {
        pendingAgentTimeouts[conversationId]?.cancel()
        pendingAgentTimeouts.removeValue(forKey: conversationId)
        guard var refreshed = conversation(id: conversationId) else { return }
        let trimmed = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        let codexMissing =
            exitCode == 127 && lower.contains("command not found") && lower.contains("codex")
        let wasCancelled =
            cancelledConversationIDs.remove(conversationId) != nil
            || exitCode == 130
            || exitCode == 143
            || exitCode == 15
        let finalContent: String
        if wasCancelled {
            finalContent = "Cancelled."
        } else if codexMissing {
            finalContent = "Codex CLI not found. Run: npm install -g @openai/codex"
        } else if !trimmed.isEmpty {
            finalContent = trimmed
        } else if exitCode == 0 {
            finalContent = "Completed. Changes were applied, but no text response was returned."
        } else {
            finalContent = "Failed (exit \(exitCode)). No response text was returned."
        }
        let placeholderId = pendingAgentPlaceholderIDs.removeValue(forKey: conversationId)
        if let placeholderId,
            let idx = refreshed.messages.firstIndex(where: { $0.id == placeholderId })
        {
            refreshed.messages[idx].content = finalContent
            refreshed.messages[idx].timestamp = Date()
        } else {
            refreshed.messages.append(
                AgentChatMessage(
                    id: UUID().uuidString,
                    role: "agent",
                    content: finalContent,
                    timestamp: Date()
                )
            )
        }
        refreshed.status = exitCode == 0 && !wasCancelled ? "complete" : "failed"
        refreshed.updatedAt = Date()
        refreshed.changedFiles = []
        upsertConversation(refreshed)
    }

    private func scheduleAgentTimeout(for conversationId: String) {
        pendingAgentTimeouts[conversationId]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard var conversation = self.conversation(id: conversationId) else { return }
            guard conversation.status == "running" else { return }
            let placeholderId = self.pendingAgentPlaceholderIDs.removeValue(forKey: conversationId)
            let timeoutMessage = "Agent may be stuck. [Cancel]"
            if let placeholderId,
                let idx = conversation.messages.firstIndex(where: { $0.id == placeholderId })
            {
                conversation.messages[idx].content = timeoutMessage
                conversation.messages[idx].timestamp = Date()
            } else {
                conversation.messages.append(
                    AgentChatMessage(
                        id: UUID().uuidString,
                        role: "agent",
                        content: timeoutMessage,
                        timestamp: Date()
                    )
                )
            }
            conversation.status = "failed"
            conversation.updatedAt = Date()
            self.upsertConversation(conversation)
            self.pendingAgentTimeouts.removeValue(forKey: conversationId)
        }
        pendingAgentTimeouts[conversationId] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 300, execute: work)
    }

    private func upsertConversation(_ conversation: AgentConversation) {
        var conversation = conversation
        if conversation.createdAt == nil {
            conversation.createdAt = conversation.messages.first?.timestamp ?? Date()
        }
        conversation.updatedAt =
            conversation.messages.last?.timestamp ?? conversation.updatedAt ?? Date()
        if let idx = conversations.firstIndex(where: { $0.id == conversation.id }) {
            conversations[idx] = conversation
        } else {
            conversations.insert(conversation, at: 0)
        }
        conversations.sort { lhs, rhs in
            (lhs.updatedAt ?? lhs.messages.last?.timestamp ?? lhs.createdAt ?? .distantPast)
                > (rhs.updatedAt ?? rhs.messages.last?.timestamp ?? rhs.createdAt ?? .distantPast)
        }
        saveConversation(conversation)
        for groupIndex in groups.indices {
            for tabIndex in groups[groupIndex].tabs.indices {
                guard case .agent(let id) = groups[groupIndex].tabs[tabIndex].content,
                    id == conversation.id
                else { continue }
                groups[groupIndex].tabs[tabIndex].title = agentTabTitle(for: conversation)
            }
        }
    }

    private func agentTabTitle(for conversation: AgentConversation) -> String {
        switch conversation.status {
        case "running":
            return "Agent: \(conversation.title) · Running..."
        case "complete":
            return "Agent: \(conversation.title) · ✓"
        case "failed":
            return "Agent: \(conversation.title) · Failed"
        default:
            return "Agent: \(conversation.title)"
        }
    }

    private func loadConversations() {
        conversations = []
        guard let dir = agentsDirectoryURL() else { return }
        guard
            let files = try? FileManager.default.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
            )
        else { return }
        for file in files where file.pathExtension.lowercased() == "json" {
            guard
                let data = try? Data(contentsOf: file),
                let decoded = decodeConversation(data: data)
            else { continue }
            conversations.append(decoded)
        }
        conversations.sort { lhs, rhs in
            (lhs.updatedAt ?? lhs.messages.last?.timestamp ?? lhs.createdAt ?? .distantPast)
                > (rhs.updatedAt ?? rhs.messages.last?.timestamp ?? rhs.createdAt ?? .distantPast)
        }
    }

    private func saveConversation(_ conversation: AgentConversation) {
        guard let dir = agentsDirectoryURL() else { return }
        let url = dir.appendingPathComponent("\(conversation.id).json")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted]
        guard let data = try? encoder.encode(conversation) else { return }
        try? data.write(to: url, options: .atomic)
    }

    private func agentsDirectoryURL() -> URL? {
        guard let root = bridge?.projectRootURL else { return nil }
        let dir = root.appendingPathComponent(".canvas/agents", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func decodeConversation(data: Data) -> AgentConversation? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode(AgentConversation.self, from: data) {
            return decoded
        }
        return try? JSONDecoder().decode(AgentConversation.self, from: data)
    }

    private func agentDefinition(for agentType: String) -> String {
        let clean = agentType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let root = bridge?.projectRootURL {
            let custom =
                root
                .appendingPathComponent("agents", isDirectory: true)
                .appendingPathComponent("\(clean).md")
            if let body = try? String(contentsOf: custom, encoding: .utf8),
                !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            {
                return body
            }
        }
        switch clean {
        case "reviewer":
            return
                "You are a code reviewer. Prioritize correctness, regressions, and missing tests."
        case "planner":
            return
                "You are a planning agent. Break work into concrete, ordered implementation steps."
        case "tester":
            return
                "You are a testing agent. Focus on reproducible validation and failure isolation."
        default:
            return "You are a coding agent. Make concrete, minimal, correct code changes."
        }
    }

    private func detectReferencedProjectFiles(in message: String) -> [String] {
        guard let bridge else { return [] }
        let files = flattenProjectFiles(bridge.projectFileTree)
        guard !files.isEmpty else { return [] }
        let exactLookup = Dictionary(uniqueKeysWithValues: files.map { ($0.lowercased(), $0) })
        var basenameLookup: [String: [String]] = [:]
        for path in files {
            basenameLookup[URL(fileURLWithPath: path).lastPathComponent.lowercased(), default: []]
                .append(path)
        }

        let pattern = #"[A-Za-z0-9_./-]+\.[A-Za-z0-9]+"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = message as NSString
        let matches = regex.matches(in: message, range: NSRange(location: 0, length: ns.length))
        var resolved = Set<String>()
        for match in matches {
            let token = ns.substring(with: match.range).trimmingCharacters(
                in: CharacterSet(charactersIn: ".,:;()[]{}<>\"'")
            )
            if token.isEmpty { continue }
            if let exact = exactLookup[token.lowercased()] {
                resolved.insert(exact)
                continue
            }
            let base = URL(fileURLWithPath: token).lastPathComponent.lowercased()
            if let candidates = basenameLookup[base], candidates.count == 1,
                let single = candidates.first
            {
                resolved.insert(single)
            }
        }
        return resolved.sorted()
    }

    private func flattenProjectFiles(_ items: [ProjectTreeItem]) -> [String] {
        var result: [String] = []
        for item in items {
            if item.isDirectory {
                result.append(contentsOf: flattenProjectFiles(item.children ?? []))
            } else {
                result.append(item.relativePath)
            }
        }
        return result
    }

    private static func canvasTab() -> EditorTab {
        EditorTab(
            id: UUID(),
            content: .canvas,
            isPreview: false,
            isModified: false,
            title: "Canvas",
            pendingLine: nil
        )
    }

    private func persistProjectStateSoon() {
        bridge?.projectStateChanged()
    }

    private func projectStateURL() -> URL? {
        bridge?.projectRootURL?
            .appendingPathComponent(".canvas", isDirectory: true)
            .appendingPathComponent("project.json")
    }

    private func currentProjectTabState() -> (files: [String], active: String) {
        var files: [String] = []
        var seen = Set<String>()
        for group in groups {
            for tab in group.tabs {
                guard case .file(let path) = tab.content else { continue }
                guard seen.insert(path).inserted else { continue }
                files.append(path)
            }
        }
        let active: String
        if let tab = activeTab() {
            switch tab.content {
            case .file(let path):
                active = "file:\(path)"
            default:
                active = "canvas"
            }
        } else {
            active = "canvas"
        }
        return (files, active)
    }

    private func restoreTabsFromProjectStateIfAvailable() {
        guard let url = projectStateURL() else { return }
        guard
            let data = try? Data(contentsOf: url),
            let state = try? JSONDecoder().decode(StoredProjectTabState.self, from: data)
        else { return }

        let filePaths = state.lastOpenedFiles ?? []
        var tabs: [EditorTab] = [Self.canvasTab()]
        for path in filePaths {
            guard !path.isEmpty else { continue }
            guard let fileURL = bridge?.fileURLForRelativePath(path) else { continue }
            guard FileManager.default.fileExists(atPath: fileURL.path) else { continue }
            if tabs.contains(where: {
                if case .file(let existing) = $0.content { return existing == path }
                return false
            }) {
                continue
            }
            tabs.append(
                EditorTab(
                    id: UUID(),
                    content: .file(path: path),
                    isPreview: false,
                    isModified: false,
                    title: fileURL.lastPathComponent,
                    pendingLine: nil
                ))
        }

        groups = [TabGroup(id: UUID(), tabs: tabs, activeTabId: nil)]
        splitOrientation = nil
        splitRatio = 0.5
        activeGroupId = groups[0].id

        let target = state.lastActiveTab ?? "canvas"
        let activeId: UUID?
        if target.hasPrefix("file:") {
            let path = String(target.dropFirst("file:".count))
            activeId =
                groups[0].tabs.first(where: {
                    if case .file(let existing) = $0.content { return existing == path }
                    return false
                })?.id
        } else if target != "canvas" && !target.hasPrefix("agent:") {
            activeId =
                groups[0].tabs.first(where: {
                    if case .file(let existing) = $0.content { return existing == target }
                    return false
                })?.id
        } else {
            activeId =
                groups[0].tabs.first(where: {
                    if case .canvas = $0.content { return true }
                    return false
                })?.id
        }
        groups[0].activeTabId = activeId ?? groups[0].tabs.first?.id

    }
}

@main
struct ContextCanvasApp: App {
    @StateObject private var bridge = BridgeController()
    @StateObject private var workspace = WorkspaceTabsController()

    init() {
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    var body: some Scene {
        WindowGroup("Context Canvas") {
            RootContentView(bridge: bridge, workspace: workspace)
                .frame(minWidth: 980, minHeight: 620)
        }
        .defaultSize(width: 1120, height: 700)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {
                if bridge.hasOpenProject {
                    Button("New File...") {
                        guard let path = bridge.createProjectFile() else { return }
                        workspace.openFile(relativePath: path, preview: false, line: nil)
                    }
                    .keyboardShortcut("n", modifiers: [.command])
                    Button("Open File...") {
                        guard let path = bridge.pickProjectFile() else { return }
                        workspace.openFile(relativePath: path, preview: false, line: nil)
                    }
                    .keyboardShortcut("o", modifiers: [.command])
                } else {
                    Button("New Project...") { bridge.createProjectDirectory() }
                        .keyboardShortcut("n", modifiers: [.command])
                    Button("Open Project...") { bridge.pickProjectDirectory() }
                        .keyboardShortcut("o", modifiers: [.command])
                }
                Button("Switch Project...") { bridge.presentProjectSwitcher() }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                    .disabled(!bridge.hasOpenProject)
                Menu("Recent Projects") {
                    ForEach(bridge.recentProjectsPreview) { project in
                        Button(project.name) {
                            bridge.openRecentProject(project)
                        }
                    }
                    Divider()
                    Button("Clear Recent") { bridge.clearRecentProjects() }
                }
                Button("Close Project") { bridge.closeProject() }
                    .keyboardShortcut("w", modifiers: [.command, .shift])
                    .disabled(!bridge.hasOpenProject)
            }
            CommandMenu("Agents") {
                Button("New Conversation") { workspace.newAgentChat() }
                    .keyboardShortcut("a", modifiers: [.command, .shift])
                    .disabled(!bridge.hasOpenProject)
            }
            CommandGroup(after: .newItem) {
                Button("Close Tab") {
                    workspace.closeActiveTab()
                }
                .keyboardShortcut("w", modifiers: [.command])
                .disabled(!bridge.hasOpenProject)
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save") {
                    workspace.saveActiveFileNow()
                    bridge.saveCurrentProjectNow()
                }
                .keyboardShortcut("s", modifiers: [.command])
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { bridge.undoCanvas() }
                    .keyboardShortcut("z", modifiers: [.command])
                Button("Redo") { bridge.redoCanvas() }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
            }
            CommandMenu("View") {
                Button(bridge.isFileTreeVisible ? "Hide File Tree" : "Show File Tree") {
                    bridge.toggleFileTree()
                }
                .keyboardShortcut("1", modifiers: [.command])
                Button(
                    bridge.isBottomTerminalVisible ? "Hide Bottom Terminal" : "Show Bottom Terminal"
                ) {
                    bridge.toggleBottomTerminal()
                }
                .keyboardShortcut("j", modifiers: [.command])
                Button(
                    bridge.isAgentPanelVisible ? "Hide Agent Panel" : "Show Agent Panel"
                ) {
                    bridge.toggleAgentPanel()
                }
                .keyboardShortcut("e", modifiers: [.command])
                Button("Focus Canvas") { workspace.focusCanvasTab() }
                    .keyboardShortcut("2", modifiers: [.command])
                Divider()
                Button("Split Right") { workspace.splitActivePane(.horizontal) }
                    .keyboardShortcut("\\", modifiers: [.command])
                    .disabled(!bridge.hasOpenProject)
                Button("Split Down") { workspace.splitActivePane(.vertical) }
                    .keyboardShortcut("\\", modifiers: [.command, .shift])
                    .disabled(!bridge.hasOpenProject)
                Button("Next Tab") { workspace.cycleTabsForward() }
                    .keyboardShortcut(.tab, modifiers: [.control])
                    .disabled(!bridge.hasOpenProject)
                Divider()
                Button("Zoom In") { bridge.zoomCanvasIn() }
                    .keyboardShortcut("+", modifiers: [.command])
                Button("Zoom Out") { bridge.zoomCanvasOut() }
                    .keyboardShortcut("-", modifiers: [.command])
                Button("Reset Zoom") { bridge.zoomCanvasReset() }
            }
        }
    }
}

private struct RootContentView: View {
    @ObservedObject var bridge: BridgeController
    @ObservedObject var workspace: WorkspaceTabsController

    var body: some View {
        ZStack {
            if bridge.hasOpenProject {
                CanvasRootView(bridge: bridge, workspace: workspace)
                    .disabled(bridge.isProjectSwitcherPresented)
            }
            if !bridge.hasOpenProject || bridge.isProjectSwitcherPresented {
                StartupView(
                    recentProjects: bridge.recentProjects,
                    isOverlay: bridge.hasOpenProject,
                    onOpenProject: bridge.pickProjectDirectory,
                    onNewProject: bridge.createProjectDirectory,
                    onOpenRecent: bridge.openRecentProject,
                    onRemoveRecent: { bridge.removeRecentProject(path: $0) },
                    onRevealInFinder: { bridge.revealProjectInFinder(path: $0) },
                    onCancel: bridge.dismissProjectSwitcher
                )
            }
        }
        .onAppear {
            DispatchQueue.main.async {
                workspace.attachBridge(bridge)
            }
        }
        .onChange(of: bridge.projectRootPath) { _, _ in
            DispatchQueue.main.async {
                workspace.refreshForCurrentProject(force: true)
            }
        }
        .onChange(of: bridge.hasOpenProject) { _, open in
            if !open {
                DispatchQueue.main.async {
                    workspace.refreshForCurrentProject(force: true)
                }
            }
        }
    }
}

private struct StartupView: View {
    let recentProjects: [RecentProject]
    let isOverlay: Bool
    let onOpenProject: () -> Void
    let onNewProject: () -> Void
    let onOpenRecent: (RecentProject) -> Void
    let onRemoveRecent: (String) -> Void
    let onRevealInFinder: (String) -> Void
    let onCancel: () -> Void

    @State private var searchText = ""
    @State private var selectedPath: String?
    @State private var keyboardMonitor: Any?
    @State private var showAllRecent = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        ZStack {
            Color(red: 30 / 255, green: 30 / 255, blue: 30 / 255)
                .ignoresSafeArea()
            VStack(spacing: 24) {
                VStack(spacing: 8) {
                    Image(systemName: "rectangle.3.group.bubble.left")
                        .font(.system(size: 38, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.95))
                    Text("Context Canvas")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.95))
                }
                HStack(spacing: 16) {
                    startupAction("Open Project", icon: "folder") { onOpenProject() }
                        .keyboardShortcut("o", modifiers: [.command])
                    startupAction("New Project", icon: "folder.badge.plus") { onNewProject() }
                        .keyboardShortcut("n", modifiers: [.command])
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Recent Projects")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.9))
                        Spacer()
                        Button("View All") { showAllRecent = true }
                            .buttonStyle(.plain)
                            .foregroundStyle(.white.opacity(0.72))
                    }
                    TextField("Search recent projects", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                        .focused($searchFocused)
                        .onChange(of: searchText) { _, _ in
                            if selectedProject == nil {
                                selectedPath = previewProjects.first?.path
                            }
                        }
                    VStack(spacing: 2) {
                        ForEach(previewProjects) { project in
                            let exists = FileManager.default.fileExists(atPath: project.path)
                            HStack {
                                Text(project.name)
                                    .foregroundStyle(exists ? .white : .white.opacity(0.45))
                                    .font(.system(size: 13, weight: .medium))
                                Spacer()
                                Text(NSString(string: project.path).abbreviatingWithTildeInPath)
                                    .foregroundStyle(
                                        exists ? .white.opacity(0.58) : .white.opacity(0.4)
                                    )
                                    .font(.system(size: 11, weight: .regular))
                                    .lineLimit(1)
                                if !exists {
                                    Text("(not found)")
                                        .foregroundStyle(.white.opacity(0.4))
                                        .font(.system(size: 11, weight: .regular))
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 7)
                                    .fill(
                                        selectedPath == project.path
                                            ? Color.white.opacity(0.12) : Color.clear
                                    )
                            )
                            .contentShape(Rectangle())
                            .onTapGesture {
                                selectedPath = project.path
                                open(project)
                            }
                            .contextMenu {
                                Button("Remove from Recent") { onRemoveRecent(project.path) }
                                Button("Open in Finder") { onRevealInFinder(project.path) }
                            }
                        }
                        if previewProjects.isEmpty {
                            Text("No recent projects")
                                .font(.system(size: 12, weight: .regular))
                                .foregroundStyle(.white.opacity(0.52))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                        }
                    }
                }
                .frame(width: 760)
                Text("v0.1.0")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .padding(32)
            .background(
                RoundedRectangle(cornerRadius: 16)
                    .fill(Color.black.opacity(isOverlay ? 0.3 : 0))
            )
            .frame(maxWidth: 860)
        }
        .sheet(isPresented: $showAllRecent) {
            RecentProjectsSheet(
                projects: recentProjects,
                onOpenRecent: onOpenRecent,
                onRemoveRecent: onRemoveRecent,
                onRevealInFinder: onRevealInFinder
            )
        }
        .onAppear {
            selectedPath = previewProjects.first?.path
            searchFocused = true
            installKeyboardMonitor()
        }
        .onDisappear {
            if let monitor = keyboardMonitor {
                NSEvent.removeMonitor(monitor)
                keyboardMonitor = nil
            }
        }
    }

    private var filteredProjects: [RecentProject] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return recentProjects }
        return recentProjects.filter {
            $0.name.localizedCaseInsensitiveContains(query)
                || $0.path.localizedCaseInsensitiveContains(query)
        }
    }

    private var previewProjects: [RecentProject] {
        Array(filteredProjects.prefix(10))
    }

    private var selectedProject: RecentProject? {
        if let path = selectedPath {
            return previewProjects.first(where: { $0.path == path })
        }
        return previewProjects.first
    }

    private func startupAction(_ title: String, icon: String, action: @escaping () -> Void)
        -> some View
    {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .medium))
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
            }
            .foregroundStyle(.white.opacity(0.92))
            .frame(width: 210, height: 98, alignment: .leading)
            .padding(.horizontal, 14)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.white.opacity(0.22), lineWidth: 1)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.04)))
            )
        }
        .buttonStyle(.plain)
    }

    private func open(_ project: RecentProject) {
        if FileManager.default.fileExists(atPath: project.path) {
            onOpenRecent(project)
        } else {
            onRemoveRecent(project.path)
            selectedPath = previewProjects.first?.path
        }
    }

    private func installKeyboardMonitor() {
        guard keyboardMonitor == nil else { return }
        keyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.command) {
                return event
            }
            switch event.keyCode {
            case 36:
                if let project = selectedProject { open(project) }
                return nil
            case 125:
                moveSelection(offset: 1)
                return nil
            case 126:
                moveSelection(offset: -1)
                return nil
            case 53:
                if isOverlay {
                    onCancel()
                    return nil
                }
                return event
            default:
                return event
            }
        }
    }

    private func moveSelection(offset: Int) {
        guard !previewProjects.isEmpty else { return }
        let currentIndex =
            selectedProject.flatMap { current in
                previewProjects.firstIndex(where: { $0.path == current.path })
            } ?? 0
        let next = max(0, min(previewProjects.count - 1, currentIndex + offset))
        selectedPath = previewProjects[next].path
    }
}

private struct RecentProjectsSheet: View {
    let projects: [RecentProject]
    let onOpenRecent: (RecentProject) -> Void
    let onRemoveRecent: (String) -> Void
    let onRevealInFinder: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""

    var body: some View {
        VStack(spacing: 10) {
            TextField("Search projects", text: $searchText)
                .textFieldStyle(.roundedBorder)
            List(filteredProjects) { project in
                HStack {
                    Text(project.name)
                    Spacer()
                    Text(NSString(string: project.path).abbreviatingWithTildeInPath)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    onOpenRecent(project)
                    dismiss()
                }
                .contextMenu {
                    Button("Remove from Recent") { onRemoveRecent(project.path) }
                    Button("Open in Finder") { onRevealInFinder(project.path) }
                }
            }
        }
        .padding(12)
        .frame(minWidth: 640, minHeight: 420)
    }

    private var filteredProjects: [RecentProject] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return projects }
        return projects.filter {
            $0.name.localizedCaseInsensitiveContains(query)
                || $0.path.localizedCaseInsensitiveContains(query)
        }
    }
}

private struct CanvasRootView: View {
    @ObservedObject var bridge: BridgeController
    @ObservedObject var workspace: WorkspaceTabsController

    @State private var searchQuery = ""
    @State private var shortcutKeyMonitor: Any?
    @State private var tabKeyMonitor: Any?
    @State private var terminalHeight: CGFloat = 210

    var body: some View {
        ZStack {
            GeometryReader { proxy in
                let minTerminalHeight: CGFloat = 140
                let maxTerminalHeight = max(minTerminalHeight, proxy.size.height * 0.55)
                let clampedTerminalHeight = min(
                    max(terminalHeight, minTerminalHeight), maxTerminalHeight)
                let sidebarWidth =
                    bridge.isFileTreeVisible
                    ? min(300, max(220, proxy.size.width * 0.24))
                    : 0
                let agentPanelWidth =
                    bridge.isAgentPanelVisible
                    ? min(420, max(320, proxy.size.width * 0.3))
                    : 0
                let dividerCount =
                    (bridge.isFileTreeVisible ? 1 : 0)
                    + (bridge.isAgentPanelVisible ? 1 : 0)
                let rightPaneWidth = max(
                    420,
                    proxy.size.width - sidebarWidth - agentPanelWidth - CGFloat(dividerCount)
                )
                let mainHeight =
                    bridge.isBottomTerminalVisible
                    ? max(260, proxy.size.height - clampedTerminalHeight - 4)
                    : proxy.size.height

                HStack(spacing: 0) {
                    if bridge.isFileTreeVisible {
                        FileTreeSidebarView(bridge: bridge, workspace: workspace)
                            .frame(width: sidebarWidth)
                            .frame(maxHeight: .infinity)
                        Divider()
                    }

                    VStack(spacing: 0) {
                        WorkspaceSplitView(bridge: bridge, workspace: workspace)
                            .frame(height: mainHeight)
                            .frame(maxWidth: .infinity)

                        if bridge.isBottomTerminalVisible {
                            Rectangle()
                                .fill(Color(nsColor: .separatorColor))
                                .frame(height: 4)
                                .contentShape(Rectangle())
                                .gesture(
                                    DragGesture(minimumDistance: 1)
                                        .onChanged { value in
                                            terminalHeight = min(
                                                max(
                                                    clampedTerminalHeight
                                                        - value.translation.height,
                                                    minTerminalHeight),
                                                maxTerminalHeight
                                            )
                                        }
                                )
                            TerminalDockView(terminal: bridge.terminalController)
                                .frame(height: clampedTerminalHeight)
                        }
                    }
                    .frame(width: rightPaneWidth)

                    if bridge.isAgentPanelVisible {
                        Divider()
                        AgentSidebarView(bridge: bridge, workspace: workspace)
                            .frame(width: agentPanelWidth)
                            .frame(maxHeight: .infinity)
                    }
                }
            }
            if let error = bridge.canvasLoadError {
                ErrorOverlay(message: error)
            }
            if bridge.isShortcutOverlayVisible {
                ShortcutsOverlay()
                    .onTapGesture { bridge.hideShortcutOverlay() }
            }
            if bridge.movedProjectWarning {
                VStack {
                    ProjectWarningBar(
                        relink: bridge.relinkProjectDirectory,
                        close: bridge.closeProjectRoot
                    )
                    Spacer()
                }
                .padding(.top, 8)
            }
        }
        .onAppear {
            bridge.filterNodes(query: searchQuery)
            setWindowTitle()
            installTabShortcutMonitor()
        }
        .onDisappear {
            removeShortcutDismissMonitor()
            removeTabShortcutMonitor()
        }
        .onChange(of: bridge.windowTitle) { _, _ in
            setWindowTitle()
        }
        .onChange(of: bridge.hasOpenProject) { _, _ in
            setWindowTitle()
        }
        .onChange(of: activeTabTitleToken) { _, _ in
            setWindowTitle()
        }
        .onChange(of: bridge.isShortcutOverlayVisible) { _, visible in
            if visible {
                installShortcutDismissMonitor()
            } else {
                removeShortcutDismissMonitor()
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button(action: bridge.undoCanvas) {
                    Image(systemName: "arrow.uturn.backward")
                }
                .help("Undo (Cmd+Z)")

                Button(action: bridge.redoCanvas) {
                    Image(systemName: "arrow.uturn.forward")
                }
                .help("Redo (Cmd+Shift+Z)")

                ToolbarSeparator()

                Menu {
                    Button("Space Horizontally") { bridge.spaceSelectionHorizontally() }
                    Button("Space Vertically") { bridge.spaceSelectionVertically() }
                    Button("Arrange in Grid") { bridge.arrangeSelectionGrid() }
                    Button("Arrange by File Type") { bridge.arrangeByFileType() }
                    Divider()
                    Button("Auto-Layout (Smart)") { bridge.autoLayoutSmart() }
                } label: {
                    Image(systemName: "ruler")
                }
                .help("Layout actions")

                ToolbarSeparator()

                Menu {
                    visibilityMenuAction("Files", enabled: bridge.isFileNodesVisible) {
                        bridge.setFileNodesVisible(!bridge.isFileNodesVisible)
                    }
                } label: {
                    Image(systemName: "eye")
                }
                .help("Show or hide canvas elements")

            }

            ToolbarItemGroup(placement: .principal) {
                RootToolbarProjectLabel(title: bridge.projectRootBadgeTitle)
                    .help("Current project root")
                ToolbarSearchField(text: $searchQuery, focusNonce: bridge.searchFocusNonce) {
                    value in
                    bridge.filterNodes(query: value)
                }
                .frame(width: 220)
                .help("Search nodes (Cmd+F)")
            }

            ToolbarItemGroup(placement: .primaryAction) {
                Button(action: bridge.toggleFileTree) {
                    Image(systemName: "sidebar.left")
                        .foregroundStyle(
                            bridge.isFileTreeVisible
                                ? Color.accentColor : Color.primary
                        )
                }
                .help("Toggle file tree (Cmd+1)")

                Button(action: bridge.toggleBottomTerminal) {
                    Image(systemName: "rectangle.bottomthird.inset.filled")
                        .foregroundStyle(
                            bridge.isBottomTerminalVisible
                                ? Color.accentColor : Color.primary
                        )
                }
                .help("Toggle terminal (Cmd+J)")

                ToolbarSeparator()

                Button(action: { bridge.refreshFiles(onlyChanged: false) }) {
                    Image(systemName: "arrow.clockwise")
                }
                .help("Refresh all file nodes")

                ToolbarSeparator()

                Button(action: {
                    workspace.newAgentChat()
                }) {
                    Image(systemName: "bubble.left.and.bubble.right")
                }
                .help("New agent chat (Cmd+Shift+A)")
            }

            ToolbarItem(placement: .status) {
                Text(
                    "\(bridge.projectFileCount) files · \(workspace.conversations.count) conversations · \(workspace.runningConversationCount) running"
                )
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            }
        }
    }

    private func setWindowTitle() {
        var title = bridge.windowTitle
        if let active = workspace.activeTab() {
            switch active.content {
            case .file(let path):
                title = "\(URL(fileURLWithPath: path).lastPathComponent) — \(title)"
            default:
                break
            }
        }
        if let window = NSApp.keyWindow ?? NSApp.windows.first {
            window.title = title
        }
    }

    private var activeTabTitleToken: String {
        guard let active = workspace.activeTab() else { return "none" }
        return "\(workspace.activeGroupId.uuidString)|\(active.id.uuidString)|\(active.title)"
    }

    private func installShortcutDismissMonitor() {
        guard shortcutKeyMonitor == nil else { return }
        shortcutKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            bridge.hideShortcutOverlay()
            return nil
        }
    }

    private func removeShortcutDismissMonitor() {
        if let monitor = shortcutKeyMonitor {
            NSEvent.removeMonitor(monitor)
            shortcutKeyMonitor = nil
        }
    }

    private func installTabShortcutMonitor() {
        guard tabKeyMonitor == nil else { return }
        tabKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let commandOnly =
                flags.contains(.command) && !flags.contains(.shift) && !flags.contains(.option)
                && !flags.contains(.control)
            let controlOnly =
                flags.contains(.control) && !flags.contains(.command) && !flags.contains(.shift)
                && !flags.contains(.option)
            let noModifiers = flags.isEmpty

            if commandOnly, event.keyCode == 13 {
                workspace.closeActiveTab()
                return nil
            }
            if controlOnly, event.keyCode == 48 {
                workspace.cycleTabsForward()
                return nil
            }
            if noModifiers, event.keyCode == 53 {
                workspace.cancelRunningConversation()
                return nil
            }
            return event
        }
    }

    private func removeTabShortcutMonitor() {
        if let monitor = tabKeyMonitor {
            NSEvent.removeMonitor(monitor)
            tabKeyMonitor = nil
        }
    }

    @ViewBuilder
    private func visibilityMenuAction(
        _ title: String,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer(minLength: 8)
                if enabled {
                    Image(systemName: "checkmark")
                }
            }
        }
    }

}

private struct WorkspaceSplitView: View {
    @ObservedObject var bridge: BridgeController
    @ObservedObject var workspace: WorkspaceTabsController

    var body: some View {
        GeometryReader { proxy in
            if workspace.groups.count <= 1 || workspace.splitOrientation == nil {
                if let group = workspace.groups.first {
                    TabGroupPaneView(bridge: bridge, workspace: workspace, groupId: group.id)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if workspace.groups.count == 2, let orientation = workspace.splitOrientation {
                let groupA = workspace.groups[0].id
                let groupB = workspace.groups[1].id
                switch orientation {
                case .horizontal:
                    let width = proxy.size.width
                    let left = max(320, min(width - 320, width * workspace.splitRatio))
                    HStack(spacing: 0) {
                        TabGroupPaneView(bridge: bridge, workspace: workspace, groupId: groupA)
                            .frame(width: left)
                        Rectangle()
                            .fill(Color(nsColor: .separatorColor))
                            .frame(width: 4)
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(minimumDistance: 1)
                                    .onChanged { value in
                                        guard width > 10 else { return }
                                        let ratio = (left + value.translation.width) / width
                                        workspace.splitRatio = max(0.2, min(0.8, ratio))
                                    }
                            )
                        TabGroupPaneView(bridge: bridge, workspace: workspace, groupId: groupB)
                            .frame(width: max(320, width - left - 4))
                    }
                case .vertical:
                    let height = proxy.size.height
                    let top = max(220, min(height - 220, height * workspace.splitRatio))
                    VStack(spacing: 0) {
                        TabGroupPaneView(bridge: bridge, workspace: workspace, groupId: groupA)
                            .frame(height: top)
                        Rectangle()
                            .fill(Color(nsColor: .separatorColor))
                            .frame(height: 4)
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(minimumDistance: 1)
                                    .onChanged { value in
                                        guard height > 10 else { return }
                                        let ratio = (top + value.translation.height) / height
                                        workspace.splitRatio = max(0.2, min(0.8, ratio))
                                    }
                            )
                        TabGroupPaneView(bridge: bridge, workspace: workspace, groupId: groupB)
                            .frame(height: max(220, height - top - 4))
                    }
                }
            } else if workspace.groups.count == 3, let orientation = workspace.splitOrientation {
                let groupA = workspace.groups[0].id
                let groupB = workspace.groups[1].id
                let groupC = workspace.groups[2].id
                switch orientation {
                case .horizontal:
                    let width = proxy.size.width
                    let left = max(320, min(width - 320, width * workspace.splitRatio))
                    HStack(spacing: 0) {
                        TabGroupPaneView(bridge: bridge, workspace: workspace, groupId: groupA)
                            .frame(width: left)
                        Rectangle()
                            .fill(Color(nsColor: .separatorColor))
                            .frame(width: 4)
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(minimumDistance: 1)
                                    .onChanged { value in
                                        guard width > 10 else { return }
                                        let ratio = (left + value.translation.width) / width
                                        workspace.splitRatio = max(0.2, min(0.8, ratio))
                                    }
                            )
                        VStack(spacing: 0) {
                            TabGroupPaneView(bridge: bridge, workspace: workspace, groupId: groupB)
                            Rectangle()
                                .fill(Color(nsColor: .separatorColor))
                                .frame(height: 4)
                            TabGroupPaneView(bridge: bridge, workspace: workspace, groupId: groupC)
                        }
                        .frame(width: max(320, width - left - 4))
                    }
                case .vertical:
                    let height = proxy.size.height
                    let top = max(220, min(height - 220, height * workspace.splitRatio))
                    VStack(spacing: 0) {
                        TabGroupPaneView(bridge: bridge, workspace: workspace, groupId: groupA)
                            .frame(height: top)
                        Rectangle()
                            .fill(Color(nsColor: .separatorColor))
                            .frame(height: 4)
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(minimumDistance: 1)
                                    .onChanged { value in
                                        guard height > 10 else { return }
                                        let ratio = (top + value.translation.height) / height
                                        workspace.splitRatio = max(0.2, min(0.8, ratio))
                                    }
                            )
                        HStack(spacing: 0) {
                            TabGroupPaneView(bridge: bridge, workspace: workspace, groupId: groupB)
                            Rectangle()
                                .fill(Color(nsColor: .separatorColor))
                                .frame(width: 4)
                            TabGroupPaneView(bridge: bridge, workspace: workspace, groupId: groupC)
                        }
                        .frame(height: max(220, height - top - 4))
                    }
                }
            } else {
                let width = proxy.size.width
                let split = max(320, min(width - 320, width * workspace.splitRatio))
                let topRow = Array(workspace.groups.prefix(2))
                let bottomRow = Array(workspace.groups.dropFirst(2))
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        if let left = topRow.first {
                            TabGroupPaneView(bridge: bridge, workspace: workspace, groupId: left.id)
                                .frame(width: split)
                        }
                        Rectangle()
                            .fill(Color(nsColor: .separatorColor))
                            .frame(width: 4)
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(minimumDistance: 1)
                                    .onChanged { value in
                                        guard width > 10 else { return }
                                        let ratio = (split + value.translation.width) / width
                                        workspace.splitRatio = max(0.2, min(0.8, ratio))
                                    }
                            )
                        if topRow.count > 1 {
                            TabGroupPaneView(
                                bridge: bridge,
                                workspace: workspace,
                                groupId: topRow[1].id
                            )
                            .frame(width: max(320, width - split - 4))
                        }
                    }
                    Rectangle()
                        .fill(Color(nsColor: .separatorColor))
                        .frame(height: 4)
                    HStack(spacing: 0) {
                        if let left = bottomRow.first {
                            TabGroupPaneView(
                                bridge: bridge,
                                workspace: workspace,
                                groupId: left.id
                            )
                            .frame(width: split)
                        } else {
                            Color(nsColor: .windowBackgroundColor)
                                .frame(width: split)
                        }
                        Rectangle()
                            .fill(Color(nsColor: .separatorColor))
                            .frame(width: 4)
                        if bottomRow.count > 1 {
                            TabGroupPaneView(
                                bridge: bridge,
                                workspace: workspace,
                                groupId: bottomRow[1].id
                            )
                            .frame(width: max(320, width - split - 4))
                        } else {
                            Color(nsColor: .windowBackgroundColor)
                                .frame(width: max(320, width - split - 4))
                        }
                    }
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct TabGroupPaneView: View {
    @ObservedObject var bridge: BridgeController
    @ObservedObject var workspace: WorkspaceTabsController
    let groupId: UUID

    var body: some View {
        guard let group = workspace.group(for: groupId) else {
            return AnyView(EmptyView())
        }
        return AnyView(
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(group.tabs) { tab in
                                tabButton(tab: tab, isActive: tab.id == group.activeTabId)
                            }
                        }
                    }
                    Menu {
                        Button("Open File...") {
                            guard let path = bridge.pickProjectFile() else { return }
                            workspace.openFile(relativePath: path, preview: false, line: nil)
                        }
                        Button("New File...") {
                            guard let path = bridge.createProjectFile() else { return }
                            workspace.openFile(relativePath: path, preview: false, line: nil)
                        }
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .menuStyle(.borderlessButton)
                }
                .onDrop(of: [UTType.utf8PlainText], isTargeted: nil) { providers in
                    handleTabDrop(providers)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color(nsColor: .controlBackgroundColor))
                Divider()

                if let active = workspace.activeTab(in: groupId) {
                    tabContent(tab: active)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: 10) {
                        Text("No tab selected")
                            .font(.system(size: 13, weight: .medium))
                        Button("Open File...") {
                            guard let path = bridge.pickProjectFile() else { return }
                            workspace.openFile(relativePath: path, preview: false, line: nil)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .onTapGesture {
                workspace.selectGroup(groupId)
            }
        )
    }

    @ViewBuilder
    private func tabContent(tab: EditorTab) -> some View {
        switch tab.content {
        case .canvas:
            CanvasView(bridge: bridge)
        case .canvasProxy:
            VStack(spacing: 12) {
                Text("Canvas is open in another pane.")
                    .font(.system(size: 14, weight: .medium))
                Button("Focus Canvas") {
                    workspace.focusCanvasTab()
                }
                .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
        case .terminal:
            TerminalTabView(terminal: bridge.terminalController)
        case .file(let relativePath):
            MonacoEditorView(
                tabId: tab.id,
                filePath: relativePath,
                bridge: bridge,
                pendingLine: tab.pendingLine,
                onDirtyChanged: { dirty in
                    workspace.markTabModified(tab.id, modified: dirty)
                },
                onLineConsumed: {
                    workspace.consumePendingLine(for: tab.id)
                },
                onRegisterSaveNow: { handler in
                    workspace.registerSaveHandler(tabId: tab.id, handler: handler)
                },
                onUnregisterSaveNow: {
                    workspace.unregisterSaveHandler(tabId: tab.id)
                }
            )
        case .agent(let conversationId):
            AgentChatTabView(
                workspace: workspace,
                bridge: bridge,
                conversationId: conversationId
            )
        }
    }

    private func tabButton(tab: EditorTab, isActive: Bool) -> some View {
        let canClose: Bool = {
            if case .canvas = tab.content { return false }
            return true
        }()
        return HStack(spacing: 6) {
            Image(systemName: tabIcon(tab))
                .font(.system(size: 11, weight: .medium))
            Text(tab.title)
                .font(.system(size: 12, weight: .medium))
                .italicIf(tab.isPreview)
                .lineLimit(1)
                .truncationMode(.tail)
            if tab.isModified {
                Text("●")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.orange)
            }
            if canClose {
                Button {
                    workspace.closeTab(tab.id, in: groupId)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isActive ? Color(nsColor: .selectedContentBackgroundColor) : Color.clear)
        )
        .foregroundStyle(isActive ? Color.white : Color.primary)
        .contentShape(Rectangle())
        .onTapGesture {
            workspace.selectTab(tab.id, in: groupId)
        }
        .onTapGesture(count: 2) {
            workspace.makeTabPermanent(tab.id)
        }
        .onDrag {
            NSItemProvider(
                object: NSString(string: "\(groupId.uuidString)|\(tab.id.uuidString)")
            )
        }
        .contextMenu {
            Button("Split Right") {
                workspace.selectTab(tab.id, in: groupId)
                workspace.splitActivePane(.horizontal)
            }
            Button("Split Down") {
                workspace.selectTab(tab.id, in: groupId)
                workspace.splitActivePane(.vertical)
            }
            if canClose {
                Divider()
                Button("Close Tab") {
                    workspace.closeTab(tab.id, in: groupId)
                }
            }
        }
    }

    private func tabIcon(_ tab: EditorTab) -> String {
        switch tab.content {
        case .canvas: return "map"
        case .canvasProxy: return "map.fill"
        case .terminal: return "terminal"
        case .file: return "doc.text"
        case .agent: return "bubble.left.and.bubble.right"
        }
    }

    private func handleTabDrop(_ providers: [NSItemProvider]) -> Bool {
        guard
            let provider = providers.first(where: {
                $0.canLoadObject(ofClass: NSString.self)
            })
        else {
            return false
        }
        provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let text = object as? String else { return }
            let parts = text.split(separator: "|", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return }
            guard
                let sourceGroupId = UUID(uuidString: parts[0]),
                let tabId = UUID(uuidString: parts[1])
            else { return }
            Task { @MainActor in
                workspace.moveTab(tabId: tabId, from: sourceGroupId, to: groupId)
            }
        }
        return true
    }
}

private struct MonacoEditorView: NSViewRepresentable {
    let tabId: UUID
    let filePath: String
    let bridge: BridgeController
    let pendingLine: Int?
    let onDirtyChanged: (Bool) -> Void
    let onLineConsumed: () -> Void
    let onRegisterSaveNow: (@escaping () -> Void) -> Void
    let onUnregisterSaveNow: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            tabId: tabId,
            filePath: filePath,
            bridge: bridge,
            onDirtyChanged: onDirtyChanged,
            onUnregisterSaveNow: onUnregisterSaveNow
        )
    }

    func makeNSView(context: Context) -> WKWebView {
        let contentController = WKUserContentController()
        contentController.add(context.coordinator, name: "monacoBridge")

        let config = WKWebViewConfiguration()
        config.userContentController = contentController
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.setValue(false, forKey: "drawsBackground")
        context.coordinator.attach(webView)
        onRegisterSaveNow {
            context.coordinator.requestSaveNow()
        }
        webView.loadHTMLString(Self.monacoHTML, baseURL: nil)
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        context.coordinator.updateFilePath(filePath)
        if let line = pendingLine {
            context.coordinator.goToLine(line)
            DispatchQueue.main.async {
                onLineConsumed()
            }
        }
    }

    static func dismantleNSView(_ nsView: WKWebView, coordinator: Coordinator) {
        nsView.configuration.userContentController.removeScriptMessageHandler(
            forName: "monacoBridge")
        coordinator.detach()
    }

    final class Coordinator: NSObject, WKScriptMessageHandler {
        private let tabId: UUID
        private var filePath: String
        private weak var webView: WKWebView?
        private let bridge: BridgeController
        private let onDirtyChanged: (Bool) -> Void
        private let onUnregisterSaveNow: () -> Void
        private var isReady = false
        private var isDirty = false
        private var fileUpdateObserver: NSObjectProtocol?

        init(
            tabId: UUID,
            filePath: String,
            bridge: BridgeController,
            onDirtyChanged: @escaping (Bool) -> Void,
            onUnregisterSaveNow: @escaping () -> Void
        ) {
            self.tabId = tabId
            self.filePath = filePath
            self.bridge = bridge
            self.onDirtyChanged = onDirtyChanged
            self.onUnregisterSaveNow = onUnregisterSaveNow
        }

        func attach(_ webView: WKWebView) {
            self.webView = webView
            if fileUpdateObserver == nil {
                fileUpdateObserver = NotificationCenter.default.addObserver(
                    forName: BridgeController.editorFileDidChangeNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] note in
                    self?.handleExternalFileUpdate(note: note)
                }
            }
        }

        func detach() {
            if let fileUpdateObserver {
                NotificationCenter.default.removeObserver(fileUpdateObserver)
                self.fileUpdateObserver = nil
            }
            webView = nil
            onUnregisterSaveNow()
        }

        func updateFilePath(_ value: String) {
            guard filePath != value else { return }
            filePath = value
            if isReady { loadFileInEditor() }
        }

        func requestSaveNow() {
            webView?.evaluateJavaScript("window.bridge && window.bridge.requestSaveNow();")
        }

        func goToLine(_ line: Int) {
            guard isReady else { return }
            send(["type": "goToLine", "line": line])
        }

        func userContentController(
            _ userContentController: WKUserContentController,
            didReceive message: WKScriptMessage
        ) {
            _ = userContentController
            guard let body = message.body as? [String: Any] else { return }
            let type = body["type"] as? String ?? ""
            switch type {
            case "editorReady":
                isReady = true
                loadFileInEditor()
            case "dirtyState":
                let dirty = body["dirty"] as? Bool ?? false
                isDirty = dirty
                DispatchQueue.main.async { [onDirtyChanged] in
                    onDirtyChanged(dirty)
                }
            case "contentChanged", "saveNow":
                let content = body["content"] as? String ?? ""
                writeFileContent(content)
            default:
                break
            }
        }

        private func loadFileInEditor() {
            guard
                let url = bridge.fileURLForRelativePath(filePath),
                let text = try? String(contentsOf: url, encoding: .utf8)
            else {
                send(["type": "loadFile", "fileName": filePath, "content": ""])
                return
            }
            send([
                "type": "loadFile",
                "fileName": url.lastPathComponent,
                "content": text,
            ])
            isDirty = false
            DispatchQueue.main.async { [onDirtyChanged] in
                onDirtyChanged(false)
            }
        }

        private func writeFileContent(_ content: String) {
            guard let url = bridge.fileURLForRelativePath(filePath) else { return }
            do {
                try content.write(to: url, atomically: true, encoding: .utf8)
                isDirty = false
                DispatchQueue.main.async { [onDirtyChanged] in
                    onDirtyChanged(false)
                }
            } catch {
                isDirty = true
                DispatchQueue.main.async { [onDirtyChanged] in
                    onDirtyChanged(true)
                }
            }
        }

        private func handleExternalFileUpdate(note: Notification) {
            guard isReady, !isDirty else { return }
            guard let payload = note.userInfo as? [String: Any] else { return }
            guard let relativePath = payload["relativePath"] as? String else { return }
            guard relativePath == filePath else { return }
            let content = payload["content"] as? String ?? ""
            let fileName = URL(fileURLWithPath: relativePath).lastPathComponent
            send([
                "type": "loadFile",
                "fileName": fileName,
                "content": content,
            ])
            DispatchQueue.main.async { [onDirtyChanged] in
                onDirtyChanged(false)
            }
        }

        private func send(_ payload: [String: Any]) {
            guard
                let data = try? JSONSerialization.data(withJSONObject: payload),
                let json = String(data: data, encoding: .utf8)
            else { return }
            webView?.evaluateJavaScript("window.bridge && window.bridge.receive(\(json));")
        }
    }

    private static let monacoHTML = """
        <!doctype html>
        <html>
        <head>
          <meta charset="utf-8" />
          <style>html,body,#editor{margin:0;padding:0;height:100%;overflow:hidden;background:#1e1e1e;}</style>
        </head>
        <body>
          <div id="editor"></div>
          <script src="https://cdnjs.cloudflare.com/ajax/libs/monaco-editor/0.45.0/min/vs/loader.min.js"></script>
          <script>
            let editor = null;
            let suppressDirty = { value:false };
            function detectLanguage(fileName){
              const lowerName = (fileName || '').toLowerCase();
              if (lowerName === 'dockerfile' || lowerName.startsWith('dockerfile.')) return 'dockerfile';
              const ext = (lowerName.split('.').pop() || '').toLowerCase();
              const map = {
                js:'javascript',ts:'typescript',jsx:'javascript',tsx:'typescript',py:'python',
                rs:'rust',go:'go',rb:'ruby',java:'java',swift:'swift',c:'c',cpp:'cpp',h:'c',
                css:'css',html:'html',json:'json',md:'markdown',yaml:'yaml',yml:'yaml',
                toml:'toml',sql:'sql',sh:'shell',bash:'shell',dockerfile:'dockerfile',
                xml:'xml',csv:'plaintext'
              };
              return map[ext] || 'plaintext';
            }
            window.bridge = {
              receive(msg){
                if(!editor) return;
                if(msg.type === 'loadFile'){
                  const model = editor.getModel();
                  monaco.editor.setModelLanguage(model, detectLanguage(msg.fileName || ''));
                  suppressDirty.value = true;
                  editor.setValue(msg.content || '');
                  suppressDirty.value = false;
                  editor.setScrollTop(0);
                }
                if(msg.type === 'goToLine'){
                  const line = Math.max(1, Number(msg.line || 1));
                  editor.revealLineInCenter(line);
                  editor.setPosition({ lineNumber: line, column: 1 });
                  editor.focus();
                }
              },
              send(msg){
                window.webkit.messageHandlers.monacoBridge.postMessage(msg);
              },
              requestSaveNow(){
                if(!editor) return;
                bridge.send({ type:'saveNow', content: editor.getValue() });
              }
            };
            require.config({ paths: { vs:'https://cdnjs.cloudflare.com/ajax/libs/monaco-editor/0.45.0/min/vs' } });
            require(['vs/editor/editor.main'], function() {
              editor = monaco.editor.create(document.getElementById('editor'), {
                value: '',
                language: 'plaintext',
                theme: 'vs-dark',
                fontSize: 13,
                minimap: { enabled: true },
                lineNumbers: 'on',
                wordWrap: 'off',
                automaticLayout: true,
                scrollBeyondLastLine: false
              });
              let saveTimer = null;
              editor.onDidChangeModelContent(() => {
                if (suppressDirty.value) return;
                bridge.send({ type:'dirtyState', dirty:true });
                clearTimeout(saveTimer);
                saveTimer = setTimeout(() => {
                  bridge.send({ type:'contentChanged', content: editor.getValue() });
                }, 500);
              });
              editor.addCommand(monaco.KeyMod.CtrlCmd | monaco.KeyCode.KeyS, () => {
                bridge.send({ type:'saveNow', content: editor.getValue() });
              });
              bridge.send({ type:'editorReady' });
            });
          </script>
        </body>
        </html>
        """
}

private struct AgentChatTabView: View {
    @ObservedObject var workspace: WorkspaceTabsController
    @ObservedObject var bridge: BridgeController
    let conversationId: String
    @State private var draft = ""

    private var conversation: AgentConversation? {
        workspace.conversation(id: conversationId)
    }

    var body: some View {
        VStack(spacing: 0) {
            if let conversation {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(conversation.messages) { message in
                            messageBubble(message, conversation: conversation)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                }
                Divider()
                VStack(spacing: 8) {
                    if conversation.status == "running" {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Agent is running...")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                    }
                    HStack(spacing: 8) {
                        HStack(spacing: 8) {
                            Text(">")
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.secondary)
                            TextField(
                                "Type a command...",
                                text: $draft,
                                axis: .vertical
                            )
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                            .onSubmit {
                                sendDraft(to: conversation.id)
                            }
                            .disabled(conversation.status == "running")
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 7)
                                .fill(Color(nsColor: .controlBackgroundColor))
                        )
                        Button("Send") { sendDraft(to: conversation.id) }
                            .keyboardShortcut(.return, modifiers: [.command])
                            .buttonStyle(.borderedProminent)
                            .disabled(conversation.status == "running")
                    }
                    HStack(spacing: 8) {
                        let selectedFiles = workspace.selectedCanvasFileCount()
                        let pinnedFiles = conversation.contextFiles.count
                        let totalFiles = workspace.effectiveContextFiles(for: conversation).count
                        Text(
                            "Submitting \(totalFiles) file\(totalFiles == 1 ? "" : "s") (\(pinnedFiles) pinned + \(selectedFiles) selected on canvas)"
                        )
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        Spacer()
                    }
                    HStack(spacing: 8) {
                        Text("Context: \(conversation.contextFiles.joined(separator: ", "))")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer()
                        Button("+ Add Files") {
                            addFiles(to: conversation.id)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(10)
                .background(Color(nsColor: .windowBackgroundColor))
            } else {
                Text("Conversation not found")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder
    private func messageBubble(_ message: AgentChatMessage, conversation: AgentConversation)
        -> some View
    {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(message.role.capitalized) · \(timeLabel(message.timestamp))")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            agentMessageContent(message.content)
            if message.role == "agent" {
                let refs = lineReferences(
                    in: message.content, contextFiles: conversation.contextFiles)
                ForEach(Array(refs.enumerated()), id: \.offset) { _, ref in
                    Button("Open \(ref.file) line \(ref.line)") {
                        workspace.openFile(relativePath: ref.file, preview: false, line: ref.line)
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 11))
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(
                    message.role == "user"
                        ? Color.accentColor.opacity(0.16) : Color(nsColor: .controlBackgroundColor))
        )
    }

    @ViewBuilder
    private func agentMessageContent(_ content: String) -> some View {
        if let tokenized = splitAgentCancelToken(in: content) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if !tokenized.before.isEmpty {
                    Text(tokenized.before)
                }
                Button("Cancel current") {
                    workspace.cancelRunningConversation()
                }
                .buttonStyle(.link)
                .font(.system(size: 12))
                if !tokenized.after.isEmpty {
                    Text(tokenized.after)
                }
            }
            .font(.system(size: 12))
        } else {
            Text(content)
                .font(.system(size: 12))
                .textSelection(.enabled)
        }
    }

    private func timeLabel(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    private func addFiles(to conversationId: String) {
        guard let bridge = workspace.bridge else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.directoryURL = bridge.projectRootURL
        guard panel.runModal() == .OK else { return }
        let files = panel.urls.compactMap { bridge.relativePathForURL($0) }
        workspace.addContextFiles(conversationId: conversationId, files: files)
    }

    private func sendDraft(to conversationId: String) {
        let outgoing = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !outgoing.isEmpty else { return }
        draft = ""
        workspace.sendAgentMessage(conversationId: conversationId, content: outgoing)
    }

    private func lineReferences(in text: String, contextFiles: [String]) -> [(
        file: String, line: Int
    )] {
        let pattern = "(?i)([A-Za-z0-9_./-]+\\.[A-Za-z0-9]+)?[^\\n]{0,20}line\\s+(\\d+)"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap {
            match in
            guard match.numberOfRanges >= 3 else { return nil }
            let lineText = ns.substring(with: match.range(at: 2))
            guard let line = Int(lineText), line > 0 else { return nil }
            let file: String
            if match.range(at: 1).location != NSNotFound {
                file = ns.substring(with: match.range(at: 1))
            } else if let first = contextFiles.first {
                file = first
            } else {
                return nil
            }
            return (file, line)
        }
    }
}

private struct TerminalTabView: View {
    @ObservedObject var terminal: TerminalController

    var body: some View {
        VStack(spacing: 0) {
            TerminalDockView(terminal: terminal)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct TerminalDockView: View {
    @ObservedObject var terminal: TerminalController

    var body: some View {
        VStack(spacing: 0) {
            InteractiveTerminalTextView(
                text: terminal.output,
                onSubmit: { input in
                    terminal.sendUserInput(input)
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack(spacing: 8) {
                Label(
                    terminal.isShellReady ? "Shell ready" : "Shell not ready",
                    systemImage: "terminal"
                )
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                Spacer()
                if terminal.isTaskRunning {
                    Label("Task running", systemImage: "bolt.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.orange)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color(nsColor: .windowBackgroundColor))
        }
    }
}

extension View {
    @ViewBuilder
    fileprivate func italicIf(_ enabled: Bool) -> some View {
        if enabled {
            self.italic()
        } else {
            self
        }
    }
}

private struct RootToolbarProjectLabel: View {
    let title: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "folder")
                .font(.system(size: 11, weight: .semibold))
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            Capsule()
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .frame(maxWidth: 240, alignment: .leading)
        .help(title)
    }
}

private struct ToolbarSeparator: View {
    var body: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(width: 1, height: 16)
            .padding(.horizontal, 2)
            .accessibilityHidden(true)
    }
}

private struct FileTreeSidebarView: View {
    @ObservedObject var bridge: BridgeController
    @ObservedObject var workspace: WorkspaceTabsController

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "folder")
                    .foregroundStyle(.secondary)
                Text(bridge.projectRootBadgeTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color(nsColor: .controlBackgroundColor))

            List {
                OutlineGroup(bridge.projectFileTree, children: \.children) { item in
                    FileTreeRow(item: item, bridge: bridge, workspace: workspace)
                }
            }
            .listStyle(.sidebar)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.bottom, 6)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct FileTreeRow: View {
    let item: ProjectTreeItem
    @ObservedObject var bridge: BridgeController
    @ObservedObject var workspace: WorkspaceTabsController

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: item.isDirectory ? "folder" : "doc.text")
                .foregroundStyle(item.isDirectory ? .secondary : .primary)
            Text(item.isTruncatedDepth ? "..." : item.name)
                .lineLimit(1)
                .foregroundStyle(
                    bridge.highlightedProjectFiles.contains(item.relativePath)
                        ? Color.accentColor : Color.primary
                )
            Spacer(minLength: 0)
            if !item.isDirectory, bridge.isFileOnCanvas(relativePath: item.relativePath) {
                Text("●")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if item.isTruncatedDepth {
                bridge.expandTruncatedDirectory(relativePath: item.relativePath)
                return
            }
            guard !item.isDirectory else { return }
            workspace.openFile(relativePath: item.relativePath, preview: false, line: nil)
        }
        .onTapGesture(count: 2) {
            guard !item.isDirectory, !item.isTruncatedDepth else { return }
            workspace.openFile(relativePath: item.relativePath, preview: false, line: nil)
        }
        .onDrag {
            guard
                !item.isDirectory,
                !item.isTruncatedDepth,
                let url = bridge.fileURLForRelativePath(item.relativePath)
            else {
                return NSItemProvider(object: NSString(string: item.relativePath))
            }
            let provider = NSItemProvider(object: url as NSURL)
            provider.suggestedName = url.lastPathComponent
            provider.registerDataRepresentation(
                forTypeIdentifier: UTType.fileURL.identifier,
                visibility: .all
            ) { completion in
                Task { @MainActor in
                    completion(url.absoluteString.data(using: .utf8), nil)
                }
                return nil
            }
            provider.registerDataRepresentation(
                forTypeIdentifier: UTType.utf8PlainText.identifier,
                visibility: .all
            ) { completion in
                Task { @MainActor in
                    completion(url.path.data(using: .utf8), nil)
                }
                return nil
            }
            return provider
        }
        .contextMenu {
            if item.isDirectory && !item.isTruncatedDepth {
                Button("New File...") {
                    guard
                        let path = bridge.createProjectFile(relativeDirectory: item.relativePath)
                    else { return }
                    workspace.openFile(relativePath: path, preview: false, line: nil)
                }
            }
            if !item.isDirectory && !item.isTruncatedDepth {
                Button("Open") {
                    workspace.openFile(relativePath: item.relativePath, preview: false, line: nil)
                }
                Button("Chat About This File") {
                    workspace.newAgentChat(
                        contextFiles: [item.relativePath], title: "Chat \(item.name)")
                }
                Button("Add to Canvas") {
                    bridge.openFileFromTree(relativePath: item.relativePath)
                }
                Button("Copy Path") {
                    bridge.copyRelativePath(item.relativePath)
                }
            }
        }
        .help(item.relativePath)
    }
}

private struct ProjectWarningBar: View {
    let relink: () -> Void
    let close: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
            Text("Project directory moved.")
                .font(.system(size: 12, weight: .semibold))
            Button("Relink", action: relink)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help("Relink moved project directory")
            Button("Close Project", action: close)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Close current project")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(nsColor: .windowBackgroundColor))
                .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
        )
        .padding(.horizontal, 10)
    }
}

private struct AgentMessageReference: Hashable {
    let file: String
    let line: Int?
}

private struct AgentSidebarView: View {
    @ObservedObject var bridge: BridgeController
    @ObservedObject var workspace: WorkspaceTabsController
    @State private var draft = ""

    private var activeConversation: AgentConversation? {
        if let id = workspace.activeConversationId {
            return workspace.conversation(id: id)
        }
        return workspace.conversations.first
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Picker("Agent Panel", selection: $workspace.activeAgentPanelTab) {
                    Text("Agents").tag(AgentPanelTab.agents)
                    Text("History").tag(AgentPanelTab.history)
                }
                .pickerStyle(.segmented)
                Button {
                    workspace.newAgentChat(contextFiles: bridge.selectedCanvasFileRelativePaths())
                    draft = ""
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderedProminent)
                .help("New agent conversation (Cmd+Shift+A)")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            Divider()

            if workspace.activeAgentPanelTab == .agents {
                agentsTab
            } else {
                historyTab
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            if workspace.activeConversationId == nil {
                DispatchQueue.main.async {
                    workspace.activeConversationId = workspace.conversations.first?.id
                }
            }
        }
    }

    @ViewBuilder
    private var agentsTab: some View {
        if let conversation = activeConversation {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(conversation.messages) { message in
                            agentMessageRow(message, conversation: conversation)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                }
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    if conversation.messages.isEmpty {
                        HStack(spacing: 8) {
                            Text("Agent type:")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                            Picker(
                                "Agent Type",
                                selection: Binding(
                                    get: { conversation.agentType },
                                    set: {
                                        workspace.setAgentType(
                                            conversationId: conversation.id, agentType: $0)
                                    }
                                )
                            ) {
                                ForEach(workspace.availableAgentTypes(), id: \.self) { type in
                                    Text(type.capitalized).tag(type)
                                }
                            }
                            .pickerStyle(.menu)
                            Spacer()
                        }
                    }

                    HStack(spacing: 8) {
                        TextField("Type a message...", text: $draft, axis: .vertical)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { sendDraft(conversationId: conversation.id) }
                            .disabled(conversation.status == "running")
                        Button("Send") {
                            sendDraft(conversationId: conversation.id)
                        }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.return, modifiers: [.command])
                        .disabled(conversation.status == "running")
                    }

                    HStack(alignment: .top, spacing: 6) {
                        Text("Context:")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(conversation.contextFiles, id: \.self) { file in
                                    HStack(spacing: 4) {
                                        Text(file)
                                            .font(.system(size: 11))
                                            .lineLimit(1)
                                        Button {
                                            workspace.removeContextFile(
                                                conversationId: conversation.id, file: file)
                                        } label: {
                                            Image(systemName: "xmark")
                                                .font(.system(size: 9, weight: .semibold))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 4)
                                    .background(
                                        Capsule().fill(Color(nsColor: .controlBackgroundColor)))
                                }
                            }
                        }
                        Button("+ Add") {
                            addFiles(to: conversation.id)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    HStack(spacing: 8) {
                        let selected = workspace.selectedCanvasFileCount()
                        let pinned = conversation.contextFiles.count
                        let total = workspace.effectiveContextFiles(for: conversation).count
                        Text(
                            "Submitting \(total) files (\(pinned) pinned + \(selected) selected on canvas)"
                        )
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        Spacer()
                        if conversation.status == "running" {
                            ProgressView()
                                .controlSize(.small)
                            Button("Cancel") {
                                workspace.cancelRunningConversation()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
                .padding(10)
            }
        } else {
            VStack(spacing: 10) {
                Text("No active conversation")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Button("New Conversation") {
                    workspace.newAgentChat(contextFiles: bridge.selectedCanvasFileRelativePaths())
                }
                .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var historyTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(workspace.conversations, id: \.id) { conversation in
                    Button {
                        workspace.openAgentConversation(conversationId: conversation.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text(statusSymbol(conversation.status))
                                    .foregroundStyle(statusColor(conversation.status))
                                Text(conversation.title)
                                    .font(.system(size: 12, weight: .semibold))
                                    .lineLimit(1)
                                Spacer()
                                Text(conversation.agentType.capitalized)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            HStack(spacing: 6) {
                                Text(statusLine(conversation))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                if let changed = conversation.changedFiles, !changed.isEmpty {
                                    Text("· \(changed.count) files changed")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(Color(nsColor: .controlBackgroundColor)))
                    }
                    .buttonStyle(.plain)
                }
                if workspace.conversations.isEmpty {
                    Text("No conversations yet")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.top, 8)
                }
            }
            .padding(10)
        }
    }

    @ViewBuilder
    private func agentMessageRow(_ message: AgentChatMessage, conversation: AgentConversation)
        -> some View
    {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(message.role.capitalized) · \(timestampLabel(message.timestamp))")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            agentMessageContent(message.content)
            if message.role == "agent" {
                let refs = messageReferences(in: message.content, conversation: conversation)
                ForEach(Array(refs), id: \.self) { ref in
                    Button(ref.line == nil ? "Open \(ref.file)" : "Open \(ref.file):\(ref.line!)") {
                        workspace.openFile(
                            relativePath: ref.file, preview: false, line: ref.line)
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 11))
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(
                    message.role == "user"
                        ? Color.accentColor.opacity(0.14)
                        : Color(nsColor: .controlBackgroundColor)
                )
        )
    }

    @ViewBuilder
    private func agentMessageContent(_ content: String) -> some View {
        if let tokenized = splitAgentCancelToken(in: content) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if !tokenized.before.isEmpty {
                    Text(tokenized.before)
                }
                Button("Cancel current") {
                    workspace.cancelRunningConversation()
                }
                .buttonStyle(.link)
                .font(.system(size: 12))
                if !tokenized.after.isEmpty {
                    Text(tokenized.after)
                }
            }
            .font(.system(size: 12))
        } else {
            Text(content)
                .font(.system(size: 12))
                .textSelection(.enabled)
        }
    }

    private func addFiles(to conversationId: String) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.directoryURL = bridge.projectRootURL
        guard panel.runModal() == .OK else { return }
        let files = panel.urls.compactMap { bridge.relativePathForURL($0) }
        workspace.addContextFiles(conversationId: conversationId, files: files)
    }

    private func sendDraft(conversationId: String) {
        let outgoing = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !outgoing.isEmpty else { return }
        draft = ""
        workspace.sendAgentMessage(conversationId: conversationId, content: outgoing)
    }

    private func statusSymbol(_ status: String) -> String {
        switch status {
        case "running":
            return "●"
        case "complete":
            return "✓"
        case "failed":
            return "✗"
        default:
            return "○"
        }
    }

    private func statusColor(_ status: String) -> Color {
        switch status {
        case "running":
            return .blue
        case "complete":
            return .green
        case "failed":
            return .red
        default:
            return .secondary
        }
    }

    private func statusLine(_ conversation: AgentConversation) -> String {
        let when = conversation.updatedAt ?? conversation.messages.last?.timestamp ?? Date()
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        let relative = formatter.localizedString(for: when, relativeTo: Date())
        let state: String
        switch conversation.status {
        case "running":
            state = "Running"
        case "complete":
            state = "Complete"
        case "failed":
            state = "Failed"
        default:
            state = "Idle"
        }
        return "\(state) · \(relative)"
    }

    private func timestampLabel(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    private func messageReferences(in text: String, conversation: AgentConversation)
        -> [AgentMessageReference]
    {
        let known = Set(flattenProjectFiles(bridge.projectFileTree))
        let context = Set(conversation.contextFiles)
        var refs = Set<AgentMessageReference>()
        let ns = text as NSString

        if let pathLineRegex = try? NSRegularExpression(
            pattern: #"([A-Za-z0-9_./-]+\.[A-Za-z0-9]+):(\d+)"#)
        {
            for match in pathLineRegex.matches(
                in: text, range: NSRange(location: 0, length: ns.length))
            {
                guard match.numberOfRanges == 3 else { continue }
                let file = ns.substring(with: match.range(at: 1))
                guard known.contains(file) || context.contains(file) else { continue }
                let line = Int(ns.substring(with: match.range(at: 2)))
                refs.insert(AgentMessageReference(file: file, line: line))
            }
        }

        if let pathRegex = try? NSRegularExpression(pattern: #"[A-Za-z0-9_./-]+\.[A-Za-z0-9]+"#) {
            for match in pathRegex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            {
                let file = ns.substring(with: match.range)
                guard known.contains(file) || context.contains(file) else { continue }
                refs.insert(AgentMessageReference(file: file, line: nil))
            }
        }

        if refs.isEmpty,
            let lineRegex = try? NSRegularExpression(pattern: #"(?i)\bline\s+(\d+)\b"#),
            let firstContext = conversation.contextFiles.first
        {
            for match in lineRegex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            {
                guard match.numberOfRanges > 1 else { continue }
                if let line = Int(ns.substring(with: match.range(at: 1))) {
                    refs.insert(AgentMessageReference(file: firstContext, line: line))
                }
            }
        }

        return refs.sorted { lhs, rhs in
            if lhs.file != rhs.file { return lhs.file < rhs.file }
            return (lhs.line ?? 0) < (rhs.line ?? 0)
        }
    }

    private func flattenProjectFiles(_ items: [ProjectTreeItem]) -> [String] {
        var result: [String] = []
        for item in items {
            if item.isDirectory {
                result.append(contentsOf: flattenProjectFiles(item.children ?? []))
            } else {
                result.append(item.relativePath)
            }
        }
        return result
    }
}

private struct ErrorOverlay: View {
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Text("Canvas Unavailable")
                .font(.system(size: 16, weight: .semibold))
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(nsColor: .windowBackgroundColor))
                .shadow(radius: 14)
        )
    }
}

private struct ShortcutsOverlay: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Keyboard Shortcuts")
                .font(.system(size: 13, weight: .semibold))
            Text("Cmd+E: Toggle agent panel")
            Text("Cmd+1: Toggle file tree")
            Text("Cmd+J: Toggle bottom terminal")
            Text("Cmd+Shift+A: New conversation")
            Text("Cmd+Enter: Send message in agent input")
            Text("Shift+Cmd+H/V: Space nodes")
            Text("Shift+Cmd+L: Auto-layout")
            Text("Cmd+V: Paste as snippet")
            Text("Cmd+F: Focus search")
            Text("Delete/Backspace: Remove selected nodes")
            Text("Cmd+Z / Shift+Cmd+Z: Undo / Redo")
            Text("Press any key to dismiss")
                .foregroundStyle(.secondary)
        }
        .font(.system(size: 12))
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(nsColor: .windowBackgroundColor))
                .shadow(radius: 18)
        )
    }
}

private final class InteractiveTerminalNSTextView: NSTextView {
    var onKey: ((NSEvent) -> Bool)?

    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if onKey?(event) == true {
            return
        }
        super.keyDown(with: event)
    }
}

private struct InteractiveTerminalTextView: NSViewRepresentable {
    let text: String
    let onSubmit: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onSubmit: onSubmit)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = NSColor.textBackgroundColor
        scrollView.borderType = .noBorder

        let textView = InteractiveTerminalNSTextView(frame: .zero)
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = false
        textView.importsGraphics = false
        textView.usesFindBar = true
        textView.drawsBackground = true
        textView.backgroundColor = NSColor.textBackgroundColor
        textView.textColor = NSColor.labelColor
        textView.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.onKey = { event in
            context.coordinator.handleKey(event: event, textView: textView)
        }
        scrollView.documentView = textView
        context.coordinator.render(output: text, textView: textView)
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let textView = nsView.documentView as? InteractiveTerminalNSTextView else { return }
        context.coordinator.render(output: text, textView: textView)
    }

    final class Coordinator {
        private let onSubmit: (String) -> Void
        private var lastOutput = ""
        private var inputBuffer = ""

        init(onSubmit: @escaping (String) -> Void) {
            self.onSubmit = onSubmit
        }

        func handleKey(event: NSEvent, textView: NSTextView) -> Bool {
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let commandDown = modifiers.contains(.command)
            let optionDown = modifiers.contains(.option)
            let controlDown = modifiers.contains(.control)

            if controlDown, event.charactersIgnoringModifiers == "c" {
                inputBuffer = ""
                render(output: lastOutput, textView: textView)
                onSubmit("\u{3}")
                return true
            }
            if event.keyCode == 36, commandDown {
                let command = inputBuffer
                inputBuffer = ""
                render(output: lastOutput, textView: textView)
                onSubmit(command)
                return true
            }
            if commandDown, event.charactersIgnoringModifiers == "v" {
                let pasted = NSPasteboard.general.string(forType: .string) ?? ""
                if !pasted.isEmpty {
                    inputBuffer.append(pasted)
                    render(output: lastOutput, textView: textView)
                }
                return true
            }
            if optionDown || commandDown {
                return false
            }

            switch event.keyCode {
            case 36:  // return
                let command = inputBuffer
                inputBuffer = ""
                render(output: lastOutput, textView: textView)
                onSubmit(command)
                return true
            case 51:  // delete
                if !inputBuffer.isEmpty {
                    inputBuffer.removeLast()
                    render(output: lastOutput, textView: textView)
                }
                return true
            case 53:  // escape
                inputBuffer = ""
                render(output: lastOutput, textView: textView)
                return true
            case 123, 124, 125, 126:  // arrows
                return true
            default:
                break
            }

            guard let chars = event.characters, !chars.isEmpty else {
                return true
            }
            inputBuffer.append(chars)
            render(output: lastOutput, textView: textView)
            return true
        }

        func render(output: String, textView: NSTextView) {
            lastOutput = output
            let rendered = output + "❯ " + inputBuffer
            guard textView.string != rendered else { return }
            textView.string = rendered
            textView.setSelectedRange(NSRange(location: rendered.count, length: 0))
            textView.scrollToEndOfDocument(nil)
        }
    }
}

private struct ToolbarSearchField: View {
    @Binding var text: String
    let focusNonce: Int
    let onChange: (String) -> Void
    @FocusState private var focused: Bool
    @State private var lastFocusNonce = 0

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search nodes", text: $text)
                .textFieldStyle(.plain)
                .focused($focused)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .onChange(of: text) { _, value in
            onChange(value)
        }
        .onChange(of: focusNonce) { _, value in
            guard value != lastFocusNonce else { return }
            lastFocusNonce = value
            focused = true
        }
    }
}
