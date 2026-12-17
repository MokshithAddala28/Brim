import AppKit

// Started by an older Brim during an update, only to take over the face key. No window, no app.
if FaceHandover.isAdopting { exit(FaceHandover.adopt()) }
// Run on the installed Brim by install.sh, before a locally built copy replaces it:
// the same hand-over the updater does, so face unlock doesn't ask for the password again.
// The new copy must be signed with the same certificate (see FaceHandover).
if let i = CommandLine.arguments.firstIndex(of: "--hand-over-to"), i + 1 < CommandLine.arguments.count {
    let items = FaceHandover.collect()
    if items.isEmpty { exit(1) }
    exit(FaceHandover.give(items, to: URL(fileURLWithPath: CommandLine.arguments[i + 1])) ? 0 : 2)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory) // no Dock icon; lives in the notch + menu bar
app.run()
