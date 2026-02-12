import Darwin
import Foundation

final class FileWatcher {
    enum Event {
        case write
        case rename
        case delete
    }

    private let queue = DispatchQueue(label: "ContextCanvas.FileWatcher")
    private var sources: [String: DispatchSourceFileSystemObject] = [:]
    private var paths: [String: String] = [:]
    private var pendingWrites: [String: DispatchWorkItem] = [:]
    private let onEvent: (String, Event) -> Void

    init(onEvent: @escaping (String, Event) -> Void) {
        self.onEvent = onEvent
    }

    deinit {
        queue.sync {
            for nodeId in Array(sources.keys) {
                stopWatchingLocked(nodeId: nodeId)
            }
        }
    }

    func watch(nodeId: String, path: String) {
        queue.async {
            if self.paths[nodeId] == path, self.sources[nodeId] != nil { return }
            self.stopWatchingLocked(nodeId: nodeId)

            let fd = open(path, O_EVTONLY)
            guard fd >= 0 else { return }

            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .rename, .delete],
                queue: self.queue
            )
            source.setEventHandler { [weak self, weak source] in
                guard let self, let source else { return }
                let flags = source.data
                if flags.contains(.delete) {
                    self.pendingWrites[nodeId]?.cancel()
                    self.pendingWrites.removeValue(forKey: nodeId)
                    self.stopWatchingLocked(nodeId: nodeId)
                    self.dispatch(nodeId: nodeId, event: .delete)
                    return
                }
                if flags.contains(.rename) {
                    self.pendingWrites[nodeId]?.cancel()
                    self.pendingWrites.removeValue(forKey: nodeId)
                    self.stopWatchingLocked(nodeId: nodeId)
                    self.dispatch(nodeId: nodeId, event: .rename)
                    return
                }
                if flags.contains(.write) {
                    self.pendingWrites[nodeId]?.cancel()
                    let work = DispatchWorkItem { [weak self] in
                        guard let self else { return }
                        self.pendingWrites.removeValue(forKey: nodeId)
                        self.dispatch(nodeId: nodeId, event: .write)
                    }
                    self.pendingWrites[nodeId] = work
                    self.queue.asyncAfter(deadline: .now() + 0.2, execute: work)
                }
            }
            source.setCancelHandler {
                close(fd)
            }
            self.sources[nodeId] = source
            self.paths[nodeId] = path
            source.resume()
        }
    }

    func unwatch(nodeId: String) {
        queue.async {
            self.pendingWrites[nodeId]?.cancel()
            self.pendingWrites.removeValue(forKey: nodeId)
            self.stopWatchingLocked(nodeId: nodeId)
        }
    }

    func watchCount() -> Int {
        queue.sync { sources.count }
    }

    func watchedNodeIDs() -> [String] {
        queue.sync { Array(sources.keys) }
    }

    private func stopWatchingLocked(nodeId: String) {
        pendingWrites[nodeId]?.cancel()
        pendingWrites.removeValue(forKey: nodeId)
        paths.removeValue(forKey: nodeId)
        guard let source = sources.removeValue(forKey: nodeId) else { return }
        source.cancel()
    }

    private func dispatch(nodeId: String, event: Event) {
        DispatchQueue.main.async {
            self.onEvent(nodeId, event)
        }
    }
}

final class ProjectDirectoryWatcher {
    private let queue = DispatchQueue(label: "ContextCanvas.ProjectDirectoryWatcher")
    private var sources: [String: DispatchSourceFileSystemObject] = [:]
    private var pendingPaths: Set<String> = []
    private var pendingWork: DispatchWorkItem?
    private var rootPath: String?
    private let shouldWatchDirectory: (String) -> Bool
    private let onBatchEvents: (Set<String>) -> Void

    init(
        shouldWatchDirectory: @escaping (String) -> Bool,
        onBatchEvents: @escaping (Set<String>) -> Void
    ) {
        self.shouldWatchDirectory = shouldWatchDirectory
        self.onBatchEvents = onBatchEvents
    }

    deinit {
        queue.sync {
            self.stopWatchingLocked()
        }
    }

    func watch(rootPath: String) {
        queue.async {
            self.rootPath = rootPath
            self.rebuildWatchersLocked()
        }
    }

    func stop() {
        queue.async {
            self.rootPath = nil
            self.stopWatchingLocked()
        }
    }

    private func rebuildWatchersLocked() {
        stopWatchingLocked()
        guard let rootPath else { return }
        for path in allDirectoriesToWatch(rootPath: rootPath) {
            addWatcherLocked(for: path)
        }
    }

    private func allDirectoriesToWatch(rootPath: String) -> [String] {
        var result = [rootPath]
        let rootURL = URL(fileURLWithPath: rootPath, isDirectory: true)
        guard
            let enumerator = FileManager.default.enumerator(
                at: rootURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsPackageDescendants]
            )
        else {
            return result
        }

        for case let url as URL in enumerator {
            guard
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey]),
                values.isDirectory == true
            else { continue }
            let relativePath = url.path.replacingOccurrences(of: rootPath + "/", with: "")
            guard shouldWatchDirectory(relativePath) else {
                enumerator.skipDescendants()
                continue
            }
            result.append(url.path)
        }
        return result
    }

    private func addWatcherLocked(for path: String) {
        guard sources[path] == nil else { return }
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete],
            queue: queue
        )
        source.setEventHandler { [weak self, weak source] in
            guard let self, let source else { return }
            let flags = source.data
            if flags.contains(.delete) || flags.contains(.rename) {
                self.pendingPaths.insert(path)
                self.scheduleDispatchLocked()
                self.rebuildWatchersLocked()
                return
            }
            if flags.contains(.write) {
                self.pendingPaths.insert(path)
                self.scheduleDispatchLocked()
            }
        }
        source.setCancelHandler {
            close(fd)
        }
        sources[path] = source
        source.resume()
    }

    private func scheduleDispatchLocked() {
        pendingWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let payload = self.pendingPaths
            self.pendingPaths.removeAll()
            DispatchQueue.main.async {
                self.onBatchEvents(payload)
            }
            self.rebuildWatchersLocked()
        }
        pendingWork = work
        queue.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    private func stopWatchingLocked() {
        pendingWork?.cancel()
        pendingWork = nil
        pendingPaths.removeAll()
        let all = sources
        sources.removeAll()
        for source in all.values {
            source.cancel()
        }
    }
}
