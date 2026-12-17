import AppKit
import SwiftUI

/// The pages in the Settings sidebar.
enum SettingsPage: String, CaseIterable, Identifiable {
    case general, notch, tabs, sound, haptics, pomodoro, clipboard, faceUnlock, updates
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .notch: return "Notch"
        case .tabs: return "Tabs"
        case .sound: return "Sound"
        case .haptics: return "Haptics"
        case .pomodoro: return "Pomodoro"
        case .clipboard: return "Clipboard"
        case .faceUnlock: return "Face Unlock"
        case .updates: return "Updates"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .notch: return "rectangle.topthird.inset.filled"
        case .tabs: return "square.grid.2x2.fill"
        case .sound: return "speaker.wave.2.fill"
        case .haptics: return "hand.tap.fill"
        case .pomodoro: return "timer"
        case .clipboard: return "doc.on.clipboard.fill"
        case .faceUnlock: return "faceid"
        case .updates: return "arrow.down.circle.fill"
        }
    }

    /// Icon tile colour, like System Settings.
    var tint: Color {
        switch self {
        case .general: return .gray
        case .notch: return .black
        case .tabs: return .blue
        case .sound: return .pink
        case .haptics: return .purple
        case .pomodoro: return .red
        case .clipboard: return .orange
        case .faceUnlock: return .green
        case .updates: return .indigo
        }
    }
}

final class SettingsNav: ObservableObject {
    @Published var page: SettingsPage? = .general
}

/// Coloured rounded tile with a white symbol, as in System Settings' sidebar.
struct SettingsIcon: View {
    var page: SettingsPage
    var size: CGFloat = 20
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(page.tint.gradient)
            .overlay(Image(systemName: page.symbol)
                .font(.system(size: size * 0.55, weight: .semibold))
                .foregroundColor(.white))
            .frame(width: size, height: size)
    }
}

struct SettingsView: View {
    @StateObject private var nav = SettingsNav()
    @ObservedObject var updates = UpdateChecker.shared
    var startPage: SettingsPage = .general

    private var pages: [SettingsPage] {
        SettingsPage.allCases.filter { $0 != .updates || updates.isConfigured }
    }

    var body: some View {
        HStack(spacing: 0) {
            List(selection: $nav.page) {
                ForEach(pages) { p in
                    HStack(spacing: 8) {
                        SettingsIcon(page: p)
                        Text(p.title)
                    }
                    .padding(.vertical, 1)
                    .tag(p)
                }
            }
            .listStyle(.sidebar)
            .frame(width: 190)
            Divider()
            SettingsDetail(page: nav.page ?? .general)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 680, minHeight: 520)
        .onAppear { if nav.page == .general { nav.page = startPage } }
        // The window's title names the page, as in System Settings.
        .onReceive(nav.$page) { p in SettingsWindowController.shared.window?.title = p?.title ?? "Brim Settings" }
    }
}

/// One page's controls.
struct SettingsDetail: View {
    var page: SettingsPage
    @ObservedObject var settings = Settings.shared
    @ObservedObject var updates = UpdateChecker.shared
    @ObservedObject var apps = AppVolumes.shared

    var body: some View {
        Form {
            switch page {
            case .general: general
            case .notch: notch
            case .tabs: tabs
            case .sound: sound
            case .haptics: haptics
            case .pomodoro: pomodoro
            case .clipboard: clipboard
            case .faceUnlock: faceUnlock
            case .updates: updatesPage
            }
        }
        .formStyle(.grouped)
        .onChange(of: settings.autoCheckUpdates) { on in if on { updates.startAutomaticChecks() } }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Pages

    @ViewBuilder private var general: some View {
        Section {
            Toggle("Launch Brim at login", isOn: Binding(get: { settings.launchAtLogin },
                                                         set: { settings.launchAtLogin = $0 }))
        }
        Section {
            LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")
            HStack {
                note("Puts every setting back the way it was when you installed Brim. Face unlock is not changed.")
                Spacer()
                Button("Reset to Defaults…") { confirmReset() }
            }
        } header: { Text("About") }
    }

    @ViewBuilder private var notch: some View {
        Section {
            HStack(spacing: 10) {
                ForEach(Settings.PanelSize.allCases) { s in
                    SizeChoice(size: s, selected: settings.panelSize == s) { settings.panelSize = s }
                }
            }
            .padding(.vertical, 4)
            note("How big the notch gets when you move the pointer to it. Compact is one short row of music and a timer or mirror; Large adds CPU, GPU and sound controls to Home and gives every tab more room.")
            if settings.panelSize == .small {
                Picker("Next to music in Compact", selection: $settings.compactCard) {
                    ForEach(Settings.CompactCard.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
            }
        } header: { Text("Size when open") }

        Section {
            Picker("Open delay", selection: $settings.openDelay) {
                ForEach(Settings.OpenDelay.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            note("A short delay stops the notch opening when you only pass by on the way to the menu bar.")
            Picker("When it opens, show", selection: $settings.startTab) {
                ForEach(Settings.StartTab.allCases) { Text($0.rawValue).tag($0) }
            }
        } header: { Text("Opening") }

        Section {
            Toggle(isOn: $settings.showPet) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Brick, the notch pet")
                    Text("Lives beside the camera and reacts to your Mac: dances to music, focuses with your timer, cheers when it ends, sweats when the CPU is busy, dozes when the battery is low.")
                        .font(.caption).foregroundColor(.secondary)
                }
            }
            Toggle("Now playing", isOn: $settings.activityMusic)
            Toggle("Pomodoro countdown", isOn: $settings.activityPomodoro)
            Toggle("Charger connected", isOn: $settings.activityCharging)
        } header: { Text("Live activities in the closed notch") }
    }

    @ViewBuilder private var tabs: some View {
        Section {
            tabToggle(.calendar, $settings.showCalendar)
            tabToggle(.system, $settings.showSystem, detail: "CPU, GPU and memory, with a graph of the last minute")
            tabToggle(.sound, $settings.showSound, detail: "Output, microphone and each app's volume")
            tabToggle(.clipboard, $settings.showClipboard)
            tabToggle(.shelf, $settings.showShelf)
            tabToggle(.ai, $settings.showAI)
            tabToggle(.drives, $settings.showDrives, detail: "Only appears while a drive or disk image is connected")
        } header: { Text("Tabs in the notch") } footer: {
            note("Turning tabs off makes the notch narrower.")
        }
        Section {
            Toggle("Camera mirror", isOn: $settings.showCamera)
        } header: { Text("Home") } footer: {
            note("For Standard and Large. Compact has its own choice under Notch.")
        }
    }

    private func tabToggle(_ tab: NotchTab, _ on: Binding<Bool>, detail: String? = nil) -> some View {
        Toggle(isOn: on) {
            HStack(spacing: 8) {
                Image(systemName: tab.symbol).frame(width: 18).foregroundColor(.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(tab.title)
                    if let detail { Text(detail).font(.caption).foregroundColor(.secondary) }
                }
            }
        }
    }

    @ViewBuilder private var sound: some View {
        Section {
            Toggle(isOn: $settings.appVolumes) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Volume for each app")
                    Text("Turn one app down without touching the rest, from the Sound tab.").font(.caption).foregroundColor(.secondary)
                }
            }
            .disabled(!AppVolumes.isSupported)
            .onChange(of: settings.appVolumes) { on in if on { apps.requestAccess() } }
            if !AppVolumes.isSupported {
                note("Needs macOS 14.4 or later.")
            } else if settings.appVolumes {
                LabeledContent("System Audio Recording") {
                    switch apps.access {
                    case .granted: Label("Allowed", systemImage: "checkmark.circle.fill").foregroundColor(.green)
                    case .denied: Button("Open Privacy Settings") { apps.openPrivacySettings() }
                    default: Button("Allow…") { apps.requestAccess() }
                    }
                }
                if !apps.gains.isEmpty {
                    HStack {
                        note("\(apps.gains.count) app\(apps.gains.count == 1 ? " is" : "s are") turned down.")
                        Spacer()
                        Button("Put All Back to 100%") { apps.resetAll() }
                    }
                }
            }
        } header: { Text("App volumes") } footer: {
            note("Apps left at 100% are never touched. For an app you turn down, Brim plays its sound through your speakers at the level you choose. The sound is never recorded, saved or sent, and if Brim quits every app plays at full volume again. While an app is turned down, macOS shows a purple recording dot in the menu bar.")
        }
        .onAppear { apps.recheckAccess() }
    }

    @ViewBuilder private var haptics: some View {
        Section {
            Picker("Strength", selection: $settings.hapticStrength) {
                ForEach(Settings.HapticStrength.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            HStack {
                note("Felt on the trackpad when the pointer reaches the notch and it opens.")
                Spacer()
                Button("Try It") { Haptic.preview() }
                    .disabled(settings.hapticStrength == .off)
            }
            Toggle("Tick for each day when swiping the calendar", isOn: $settings.hapticOnScroll)
                .disabled(settings.hapticStrength == .off)
            Toggle("Also pulse when a Pomodoro phase ends", isOn: $settings.hapticOnPomodoro)
                .disabled(settings.hapticStrength == .off)
        } header: { Text("Haptic feedback") }
    }

    @ViewBuilder private var pomodoro: some View {
        Section {
            Stepper("Focus: \(settings.focusMinutes) min", value: $settings.focusMinutes, in: 5...90, step: 5)
            Stepper("Short break: \(settings.shortBreakMinutes) min", value: $settings.shortBreakMinutes, in: 1...30)
            Stepper("Long break: \(settings.longBreakMinutes) min", value: $settings.longBreakMinutes, in: 5...60, step: 5)
            Stepper("Long break after \(settings.sessionsBeforeLongBreak) focus sessions",
                    value: $settings.sessionsBeforeLongBreak, in: 2...8)
        } header: { Text("Lengths") }
        Section {
            Toggle("Start the next phase automatically", isOn: $settings.autoStartNext)
            Toggle("Play a sound when a phase ends", isOn: $settings.pomodoroSound)
        } header: { Text("When a phase ends") }
    }

    @ViewBuilder private var clipboard: some View {
        Section {
            Picker("Keep", selection: $settings.clipboardLimit) {
                Text("20 items").tag(20)
                Text("40 items").tag(40)
                Text("100 items").tag(100)
            }
        } header: { Text("Clipboard history") } footer: {
            note("History stays in memory only and is never saved to disk. Passwords from password managers are skipped.")
        }
    }

    @ViewBuilder private var faceUnlock: some View {
        Section {
            HStack {
                note("Unlock your Mac by looking at it. Your face never leaves this Mac. Off until you set it up.")
                Spacer()
                Button("Open Face Unlock…") { FaceSetupWindowController.shared.show() }
            }
        } header: { Text("Face unlock (beta)") }
    }

    @ViewBuilder private var updatesPage: some View {
        Section {
            HStack {
                Text(updateStatus).foregroundColor(.secondary)
                Spacer()
                if updates.availableVersion != nil {
                    Button("Install and Restart") { updates.install() }
                } else {
                    Button("Check Now") { updates.check() }
                        .disabled(updates.state == .checking || updates.state == .downloading || updates.state == .installing)
                }
            }
            Toggle("Check for updates automatically", isOn: $settings.autoCheckUpdates)
        } header: { Text("Updates") } footer: {
            note("Brim only installs updates signed with its own key.")
        }
    }

    private func confirmReset() {
        let alert = NSAlert()
        alert.messageText = "Reset all settings?"
        alert.informativeText = "Every setting goes back to how it was when you installed Brim. Face unlock is not changed."
        alert.addButton(withTitle: "Reset")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { settings.resetToDefaults() }
    }

    private var updateStatus: String {
        switch updates.state {
        case .idle: return "You have Brim \(updates.currentVersion)."
        case .checking: return "Checking…"
        case .upToDate: return "Brim \(updates.currentVersion) is the newest version."
        case .available(let v): return "Brim \(v) is available (you have \(updates.currentVersion))."
        case .downloading: return "Downloading the update…"
        case .installing: return "Installing…"
        case .failed(let m): return m
        }
    }
}

/// One of the three sizes, with a little picture of the open notch.
private struct SizeChoice: View {
    var size: Settings.PanelSize
    var selected: Bool
    var action: () -> Void

    /// The open panel's proportions at each size, scaled down.
    private var preview: CGSize {
        switch size {
        case .small: return CGSize(width: 62, height: 18)
        case .medium: return CGSize(width: 78, height: 23)
        case .large: return CGSize(width: 99, height: 37)
        }
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack(alignment: .top) {
                    LinearGradient(colors: [Color(red: 0.36, green: 0.42, blue: 0.62), Color(red: 0.62, green: 0.46, blue: 0.6)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    NotchShape(topRadius: 2, bottomRadius: 5)
                        .fill(Color.black)
                        .frame(width: preview.width, height: preview.height)
                        .overlay(alignment: .top) {
                            // Hints of the cards inside.
                            HStack(spacing: 3) {
                                ForEach(0..<(size == .small ? 2 : 3), id: \.self) { _ in
                                    RoundedRectangle(cornerRadius: 1.5).fill(Color.white.opacity(0.22))
                                }
                            }
                            .frame(height: size == .large ? 11 : preview.height - 10)
                            .padding(.horizontal, 6)
                            .padding(.top, 6)
                        }
                        .overlay(alignment: .bottom) {
                            if size == .large {
                                HStack(spacing: 3) {
                                    ForEach(0..<3, id: \.self) { _ in
                                        RoundedRectangle(cornerRadius: 1.5).fill(Color.white.opacity(0.14))
                                    }
                                }
                                .frame(height: 11).padding(.horizontal, 6).padding(.bottom, 5)
                            }
                        }
                }
                .frame(height: 62)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(spacing: 1) {
                    Text(size.rawValue).font(.system(size: 12, weight: .semibold))
                    Text(size.detail).font(.system(size: 10)).foregroundColor(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.85)
                }
            }
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.12) : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(selected ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: selected ? 2 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The Settings window (one, reused).
final class SettingsWindowController {
    static let shared = SettingsWindowController()
    private(set) var window: NSWindow?

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 560),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = "Brim Settings"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: SettingsView())
            w.contentMinSize = NSSize(width: 680, height: 520)
            w.center()
            w.setFrameAutosaveName("BrimSettings")
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
