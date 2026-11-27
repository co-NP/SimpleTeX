import CoreServices
import Foundation

/// Watches a folder tree with FSEvents and reports changed file paths on the main thread.
final class FileWatcher {
    private nonisolated(unsafe) var stream: FSEventStreamRef?
    fileprivate let onChange: ([String]) -> Void

    init(folder: URL, onChange: @escaping ([String]) -> Void) {
        self.onChange = onChange
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let flags = UInt32(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents
                           | kFSEventStreamCreateFlagNoDefer)
        guard let stream = FSEventStreamCreate(nil, fileWatcherCallback, &context,
                                               [folder.path] as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                                               0.3, flags) else { return }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
    }

    deinit {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}

private nonisolated func fileWatcherCallback(_ stream: ConstFSEventStreamRef, _ info: UnsafeMutableRawPointer?, _ count: Int,
                                 _ paths: UnsafeMutableRawPointer, _ flags: UnsafePointer<FSEventStreamEventFlags>,
                                 _ ids: UnsafePointer<FSEventStreamEventId>) {
    guard let info else { return }
    let list = (Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String]) ?? []
    let address = UInt(bitPattern: info)
    // The stream is scheduled on the main queue.
    MainActor.assumeIsolated {
        guard let pointer = UnsafeMutableRawPointer(bitPattern: address) else { return }
        let watcher = Unmanaged<FileWatcher>.fromOpaque(pointer).takeUnretainedValue()
        watcher.onChange(list)
    }
}
