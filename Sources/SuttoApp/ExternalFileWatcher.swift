import Darwin
import Foundation

private final class WatchSourceBox: @unchecked Sendable {
    private let lock = NSLock()
    private var source: DispatchSourceFileSystemObject?

    init(_ source: DispatchSourceFileSystemObject) {
        self.source = source
    }

    func cancel() {
        lock.lock()
        let src = source
        source = nil
        lock.unlock()
        src?.cancel()
    }

    deinit {
        cancel()
    }
}

/// Lightweight vnode file watcher using `O_EVTONLY` + `DispatchSourceFileSystemObject`.
/// Watches BOTH the target file and its parent directory so atomic rename-replace writes,
/// delayed delete+recreate (`git checkout`, `rm && cp`), and symlink retargeting are all caught
/// cleanly without leaking file descriptors or touching non-Sendable state in `deinit`.
@MainActor
final class ExternalFileWatcher {
    private var logicalURL: URL?
    private var watchedTargetIdentity: (dev: dev_t, ino: ino_t)?
    private var targetBox: WatchSourceBox?
    private var parentDirBoxes: [WatchSourceBox] = []
    private var debounceTask: Task<Void, Never>?
    private var watchGeneration: UInt64 = 0
    private var isStopped = false
    private let onExternalChange: @MainActor () -> Void

    init(onExternalChange: @escaping @MainActor () -> Void) {
        self.onExternalChange = onExternalChange
    }

    func watch(url: URL?) {
        let standardized = url?.standardizedFileURL
        if logicalURL == standardized && (!parentDirBoxes.isEmpty || targetBox != nil) {
            return
        }
        watchGeneration &+= 1
        teardownSources()
        debounceTask?.cancel()
        debounceTask = nil
        logicalURL = standardized
        watchedTargetIdentity = nil
        isStopped = false

        guard let standardized else { return }
        let gen = watchGeneration
        armParentDirectories(for: standardized, generation: gen)
        armTargetSource(for: standardized, generation: gen)
    }

    func stop() {
        isStopped = true
        watchGeneration &+= 1
        debounceTask?.cancel()
        debounceTask = nil
        teardownSources()
        logicalURL = nil
        watchedTargetIdentity = nil
    }

    private func teardownSources() {
        targetBox?.cancel()
        targetBox = nil
        for box in parentDirBoxes {
            box.cancel()
        }
        parentDirBoxes.removeAll()
    }

    private func armParentDirectories(for logical: URL, generation: UInt64) {
        var dirs: [URL] = [logical.deletingLastPathComponent().standardizedFileURL]
        let resolvedParent = logical.resolvingSymlinksInPath().deletingLastPathComponent().standardizedFileURL
        if !dirs.contains(resolvedParent) {
            dirs.append(resolvedParent)
        }
        for dir in dirs {
            let fd = Darwin.open(dir.path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let src = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .rename, .delete],
                queue: .main
            )
            src.setEventHandler { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, !self.isStopped, self.watchGeneration == generation else { return }
                    self.handleParentDirectoryEvent(generation: generation)
                }
            }
            src.setCancelHandler {
                Darwin.close(fd)
            }
            let box = WatchSourceBox(src)
            parentDirBoxes.append(box)
            src.resume()
        }
    }

    private func armTargetSource(for logical: URL, generation: UInt64) {
        targetBox?.cancel()
        targetBox = nil

        let resolved = logical.resolvingSymlinksInPath().standardizedFileURL
        let fd = Darwin.open(resolved.path, O_EVTONLY)
        guard fd >= 0 else {
            watchedTargetIdentity = nil
            return
        }

        var st = stat()
        if Darwin.fstat(fd, &st) == 0 {
            watchedTargetIdentity = (st.st_dev, st.st_ino)
        } else {
            watchedTargetIdentity = nil
        }

        let mask: DispatchSource.FileSystemEvent = [.write, .extend, .attrib, .rename, .delete]
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: mask,
            queue: .main
        )
        src.setEventHandler { [weak self] in
            let flags = src.data
            let needsRearm = flags.contains(.delete) || flags.contains(.rename)
            Task { @MainActor [weak self] in
                guard let self, !self.isStopped, self.watchGeneration == generation else { return }
                if needsRearm {
                    self.targetBox?.cancel()
                    self.targetBox = nil
                    self.watchedTargetIdentity = nil
                }
                self.scheduleDebouncedNotification(rearm: needsRearm, generation: generation)
            }
        }
        src.setCancelHandler {
            Darwin.close(fd)
        }
        targetBox = WatchSourceBox(src)
        src.resume()
    }

    private func handleParentDirectoryEvent(generation: UInt64) {
        guard let logical = logicalURL else { return }
        let resolved = logical.resolvingSymlinksInPath().standardizedFileURL
        var st = stat()
        let exists = (Darwin.lstat(resolved.path, &st) == 0)
        if !exists {
            if targetBox != nil || watchedTargetIdentity != nil {
                targetBox?.cancel()
                targetBox = nil
                watchedTargetIdentity = nil
                scheduleDebouncedNotification(rearm: true, generation: generation)
            }
            return
        }
        let currentIdentity = (dev: st.st_dev, ino: st.st_ino)
        let identityChanged: Bool
        if let prev = watchedTargetIdentity {
            identityChanged = (prev.dev != currentIdentity.dev || prev.ino != currentIdentity.ino)
        } else {
            identityChanged = true
        }
        if targetBox == nil || identityChanged {
            armTargetSource(for: logical, generation: generation)
            scheduleDebouncedNotification(rearm: false, generation: generation)
        }
    }

    private func scheduleDebouncedNotification(rearm: Bool, generation: UInt64) {
        debounceTask?.cancel()
        debounceTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: 140_000_000)
            } catch {
                return
            }
            guard let self,
                  !self.isStopped,
                  !Task.isCancelled,
                  self.watchGeneration == generation
            else { return }
            self.debounceTask = nil
            if rearm, let logical = self.logicalURL, self.targetBox == nil {
                self.armTargetSource(for: logical, generation: generation)
            }
            self.onExternalChange()
        }
    }

    deinit {
        debounceTask?.cancel()
    }
}
