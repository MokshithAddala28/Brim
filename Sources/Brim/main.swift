import AppKit

// Started by an older Brim during an update, only to take over the face key. No window, no app.
if FaceHandover.isAdopting { exit(FaceHandover.adopt()) }

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory) // no Dock icon; lives in the notch + menu bar
app.run()
