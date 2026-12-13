import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings = Settings.shared
    @ObservedObject var updates = UpdateChecker.shared

    var body: some View {
        Form {
            Section {
                Picker("Strength", selection: $settings.hapticStrength) {
                    ForEach(Settings.HapticStrength.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                HStack {
                    Text("Felt when the pointer reaches the notch and it opens.")
                        .font(.caption).foregroundColor(.secondary)
                    Spacer()
                    Button("Try it") { Haptic.preview() }
                        .disabled(settings.hapticStrength == .off)
                }
                Toggle("Tick for each day when swiping the calendar", isOn: $settings.hapticOnScroll)
                    .disabled(settings.hapticStrength == .off)
                Toggle("Also pulse when a Pomodoro phase ends", isOn: $settings.hapticOnPomodoro)
                    .disabled(settings.hapticStrength == .off)
            } header: { Text("Haptic feedback") }

            Section {
                Picker("Open delay", selection: $settings.openDelay) {
                    ForEach(Settings.OpenDelay.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                Text("A short delay stops the notch opening when you only pass by on the way to the menu bar.")
                    .font(.caption).foregroundColor(.secondary)
                Picker("When it opens, show", selection: $settings.startTab) {
                    ForEach(Settings.StartTab.allCases) { Text($0.rawValue).tag($0) }
                }
            } header: { Text("Opening the notch") }

            Section {
                Toggle("Now playing", isOn: $settings.activityMusic)
                Toggle("Pomodoro countdown", isOn: $settings.activityPomodoro)
                Toggle("Charger connected", isOn: $settings.activityCharging)
            } header: { Text("Live activities in the closed notch") }

            Section {
                Toggle("Camera mirror on Home", isOn: $settings.showCamera)
                Toggle("Calendar", isOn: $settings.showCalendar)
                Toggle("Clipboard", isOn: $settings.showClipboard)
                Toggle("Shelf", isOn: $settings.showShelf)
                Toggle("AI usage", isOn: $settings.showAI)
            } header: { Text("Tabs and cards") }

            Section {
                Stepper("Focus: \(settings.focusMinutes) min", value: $settings.focusMinutes, in: 5...90, step: 5)
                Stepper("Short break: \(settings.shortBreakMinutes) min", value: $settings.shortBreakMinutes, in: 1...30)
                Stepper("Long break: \(settings.longBreakMinutes) min", value: $settings.longBreakMinutes, in: 5...60, step: 5)
                Stepper("Long break after \(settings.sessionsBeforeLongBreak) focus sessions",
                        value: $settings.sessionsBeforeLongBreak, in: 2...8)
                Toggle("Start the next phase automatically", isOn: $settings.autoStartNext)
                Toggle("Play a sound when a phase ends", isOn: $settings.pomodoroSound)
            } header: { Text("Pomodoro") }

            Section {
                Picker("Keep", selection: $settings.clipboardLimit) {
                    Text("20 items").tag(20)
                    Text("40 items").tag(40)
                    Text("100 items").tag(100)
                }
                Text("History stays in memory only and is never saved to disk. Passwords from password managers are skipped.")
                    .font(.caption).foregroundColor(.secondary)
            } header: { Text("Clipboard history") }

            Section {
                HStack {
                    Text("See how well Brim recognises your face. It doesn't unlock your Mac yet.")
                        .font(.caption).foregroundColor(.secondary)
                    Spacer()
                    Button("Open…") { FaceSetupWindowController.shared.show() }
                }
            } header: { Text("Face recognition (early test)") }

            if updates.isConfigured {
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
                } header: { Text("Updates") }
            }

            Section {
                Toggle("Launch Brim at login", isOn: Binding(get: { settings.launchAtLogin },
                                                             set: { settings.launchAtLogin = $0 }))
                HStack {
                    Text("Brim \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")")
                        .foregroundColor(.secondary)
                    Spacer()
                    Button("Reset to Defaults") { settings.resetToDefaults() }
                }
            } header: { Text("General") }
        }
        .formStyle(.grouped)
        .onChange(of: settings.autoCheckUpdates) { on in if on { updates.startAutomaticChecks() } }
        .frame(width: 480)
        .frame(minHeight: 560)
    }
}

extension SettingsView {
    var updateStatus: String {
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

/// The Settings window (one, reused).
final class SettingsWindowController {
    static let shared = SettingsWindowController()
    private(set) var window: NSWindow?

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 640),
                             styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "Brim Settings"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: SettingsView())
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
