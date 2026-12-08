import AppKit

/// Files parked in the notch. Stores references (paths) only; files aren't moved.
final class Shelf: ObservableObject {
    @Published private(set) var urls: [URL] = []
    private let key = SelfTest.isActive ? "shelf.paths.selftest" : "shelf.paths"

    init() {
        let paths = UserDefaults.standard.stringArray(forKey: key) ?? []
        urls = paths.map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    func add(_ url: URL) {
        guard !urls.contains(url) else { return }
        urls.append(url)
        save()
    }

    func remove(_ url: URL) {
        urls.removeAll { $0 == url }
        save()
    }

    func clear() {
        urls.removeAll()
        save()
    }

    func airDrop(_ items: [URL]? = nil) {
        NSSharingService(named: .sendViaAirDrop)?.perform(withItems: items ?? urls)
    }

    private func save() {
        UserDefaults.standard.set(urls.map(\.path), forKey: key)
    }
}
