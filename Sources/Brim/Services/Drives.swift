import AppKit
import DiskArbitration

/// A disk you can eject: USB drives, SD cards, external disks, disk images and network shares.
struct Drive: Identifiable, Equatable {
    var id: URL { url }
    let url: URL
    let name: String
    let total: Int64?
    let free: Int64?
    let isNetwork: Bool
    let isDiskImage: Bool

    var symbol: String {
        if isNetwork { return "server.rack" }
        if isDiskImage { return "opticaldiscdrive.fill" }
        return "externaldrive.fill"
    }

    var detail: String {
        if let total, let free, total > 0 {
            let f = ByteCountFormatter.string(fromByteCount: free, countStyle: .file)
            let t = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
            return "\(f) free of \(t)"
        }
        return isNetwork ? "Network share" : "Disk"
    }
}

/// Mounted drives that can be ejected, updated when one is mounted or unmounted.
final class Drives: ObservableObject {
    @Published private(set) var drives: [Drive] = []
    /// Drives being ejected right now.
    @Published private(set) var ejecting: Set<URL> = []
    /// Why the last eject failed, shown until the next try.
    @Published private(set) var problem: String?

    private var observers: [NSObjectProtocol] = []

    init() {
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.reload() })
        }
        reload()
    }

    deinit { observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) } }

    /// Reading a volume's free space can hang for up to a minute when a network share's
    /// server is gone, so the list is read here, in order, never on the main thread.
    private let queue = DispatchQueue(label: "Brim drives", qos: .utility)

    func reload() {
        queue.async {
            let list = Self.read()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if list != self.drives { self.drives = list }
                self.ejecting = self.ejecting.filter { u in list.contains { $0.url == u } }
            }
        }
    }

    private static func read() -> [Drive] {
        let keys: [URLResourceKey] = [.volumeLocalizedNameKey, .volumeIsEjectableKey, .volumeIsRemovableKey, .volumeIsInternalKey,
                                      .volumeIsLocalKey, .volumeIsRootFileSystemKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
                                      .volumeIsBrowsableKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        return urls.compactMap { url in
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.volumeIsRootFileSystem != true,
                  v.volumeIsBrowsable != false, url.path.hasPrefix("/Volumes/") else { return nil }
            let network = v.volumeIsLocal == false
            let removable = v.volumeIsEjectable == true || v.volumeIsRemovable == true || v.volumeIsInternal == false
            guard network || removable else { return nil }
            return Drive(url: url, name: v.volumeLocalizedName ?? url.lastPathComponent,
                         total: v.volumeTotalCapacity.map(Int64.init), free: v.volumeAvailableCapacity.map(Int64.init),
                         isNetwork: network, isDiskImage: Self.isDiskImage(url))
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func eject(_ drive: Drive) {
        guard !ejecting.contains(drive.url) else { return }
        problem = nil
        ejecting.insert(drive.url)
        let url = drive.url
        // Ejecting waits for the disk to finish writing, so it runs off the main thread.
        DispatchQueue.global(qos: .userInitiated).async {
            var message: String?
            do { try NSWorkspace.shared.unmountAndEjectDevice(at: url) } catch {
                message = "“\(drive.name)” couldn't be ejected. An app may be using it; quit it and try again."
            }
            DispatchQueue.main.async {
                self.ejecting.remove(url)
                if let message { self.problem = message }
                self.reload()
            }
        }
    }

    func ejectAll() { drives.forEach(eject) }

    func reveal(_ drive: Drive) { NSWorkspace.shared.activateFileViewerSelecting([drive.url]) }

    /// Disk images report themselves as such through their device model.
    private static func isDiskImage(_ url: URL) -> Bool {
        guard let session = DASessionCreate(kCFAllocatorDefault),
              let disk = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, url as CFURL),
              let desc = DADiskCopyDescription(disk) as? [String: Any] else { return false }
        return (desc[kDADiskDescriptionDeviceModelKey as String] as? String)?.contains("Disk Image") == true
    }
}
