import AppKit
import Combine
import MusicvisCore
import SwiftUI

/// Subclassed NSHostingView that handles right-click toggling of the settings panel
/// (except when clicking inside the open settings panel itself).
final class VisualizerHostingView<Content: View>: NSHostingView<Content> {
    var isSettingsOpen: () -> Bool = { false }
    var onToggleSettings: () -> Void = {}

    override func rightMouseDown(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        if isSettingsOpen() {
            // Keep right-clicks inside the settings panel (top-right 360pt) from closing it.
            let panelRect = NSRect(x: bounds.maxX - 380, y: 0, width: 380, height: bounds.height)
            if panelRect.contains(location) {
                super.rightMouseDown(with: event)
                return
            }
        }
        onToggleSettings()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let model = AppModel()
    private var window: NSWindow!
    private var statusItem: NSStatusItem?
    private var eventMonitor: Any?
    private var cursorIdleTimer: Timer?
    private var isCursorHidden = false
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()
        setupWindow()
        setupInputMonitors()
        bindModel()

        applyWindowSettings(model.settings, isInitial: true)
        model.start()

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        unhideCursorIfNeeded()
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
        model.stop()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    // MARK: - Window & Menu Setup

    private func setupWindow() {
        let contentRect = NSRect(x: 0, y: 0, width: 1280, height: 720)
        let styleMask: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        let win = NSWindow(contentRect: contentRect, styleMask: styleMask, backing: .buffered, defer: false)
        win.title = "musicvis"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isMovableByWindowBackground = true
        win.backgroundColor = .black
        win.isOpaque = true
        win.minSize = NSSize(width: 640, height: 360)
        win.collectionBehavior = [.fullScreenPrimary, .managed]
        win.delegate = self
        win.center()

        let hostingView = VisualizerHostingView(rootView: ContentView(model: model))
        hostingView.isSettingsOpen = { [weak self] in
            self?.model.isSettingsOpen ?? false
        }
        hostingView.onToggleSettings = { [weak self] in
            self?.model.isSettingsOpen.toggle()
        }
        win.contentView = hostingView
        window = win
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenuItem.submenu = appMenu

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(toggleSettingsMenuAction), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)

        appMenu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit musicvis", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenu.addItem(quitItem)

        let viewMenuItem = NSMenuItem()
        mainMenu.addItem(viewMenuItem)
        let viewMenu = NSMenu(title: "View")
        viewMenuItem.submenu = viewMenu

        let fullscreenItem = NSMenuItem(title: "Toggle Fullscreen", action: #selector(toggleFullscreenMenuAction), keyEquivalent: "f")
        fullscreenItem.keyEquivalentModifierMask = []
        fullscreenItem.target = self
        viewMenu.addItem(fullscreenItem)

        NSApp.mainMenu = mainMenu
    }

    @objc private func toggleSettingsMenuAction() {
        model.isSettingsOpen.toggle()
    }

    @objc private func toggleFullscreenMenuAction() {
        window.toggleFullScreen(nil)
    }

    @objc private func disableClickThroughMenuAction() {
        model.updateSettings { $0.clickThrough = false }
    }

    private func setupInputMonitors() {
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .mouseMoved]) { [weak self] event in
            guard let self else { return event }
            switch event.type {
            case .mouseMoved:
                self.handleMouseMoved()
                return event
            case .keyDown:
                return self.handleKeyDown(event)
            default:
                return event
            }
        }
    }

    private func handleKeyDown(_ event: NSEvent) -> NSEvent? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if event.keyCode == 53 { // Escape
            if model.isSettingsOpen {
                model.isSettingsOpen = false
                return nil
            }
            return event
        }

        if flags == .command && event.charactersIgnoringModifiers == "," {
            model.isSettingsOpen.toggle()
            return nil
        }

        if flags.isEmpty,
           !event.isARepeat,
           event.charactersIgnoringModifiers?.lowercased() == "f",
           !(window.firstResponder is NSTextView) {
            window.toggleFullScreen(nil)
            return nil
        }

        return event
    }

    private func bindModel() {
        model.onWindowSettingsChanged = { [weak self] settings in
            self?.applyWindowSettings(settings, isInitial: false)
        }
        model.onToggleFullscreenRequested = { [weak self] in
            self?.window.toggleFullScreen(nil)
        }
        model.$isSettingsOpen
            .sink { [weak self] _ in
                self?.updateCursorIdleScheduling()
            }
            .store(in: &cancellables)
        model.$isFullscreen
            .sink { [weak self] _ in
                self?.updateCursorIdleScheduling()
            }
            .store(in: &cancellables)
    }

    private func applyWindowSettings(_ settings: AppSettings, isInitial: Bool) {
        window.level = settings.alwaysOnTop ? .floating : .normal
        window.ignoresMouseEvents = settings.clickThrough

        if settings.clickThrough {
            NSApp.setActivationPolicy(.accessory)
            installClickThroughStatusItem()
        } else {
            removeClickThroughStatusItem()
            NSApp.setActivationPolicy(.regular)
        }

        let isCurrentlyFullScreen = window.styleMask.contains(.fullScreen)
        if settings.fullscreen != isCurrentlyFullScreen {
            if isInitial {
                DispatchQueue.main.async { [weak self] in
                    self?.window.toggleFullScreen(nil)
                }
            } else {
                window.toggleFullScreen(nil)
            }
        }
    }

    /// Shows a small menu bar icon while click-through is enabled (since the Dock icon
    /// is hidden and the window ignores mouse events) so the user can always exit click-through.
    private func installClickThroughStatusItem() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "musicvis")
        let menu = NSMenu()
        let disableItem = NSMenuItem(
            title: "Disable Click-through",
            action: #selector(disableClickThroughMenuAction),
            keyEquivalent: ""
        )
        disableItem.target = self
        menu.addItem(disableItem)
        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Quit musicvis", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quitItem)
        item.menu = menu
        statusItem = item
    }

    private func removeClickThroughStatusItem() {
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
    }

    // MARK: - Fullscreen Cursor Idle Hiding

    private func updateCursorIdleScheduling() {
        if !model.isFullscreen || model.isSettingsOpen {
            cancelCursorIdleTimer()
            unhideCursorIfNeeded()
            return
        }
        scheduleCursorHide()
    }

    private func handleMouseMoved() {
        guard model.isFullscreen && !model.isSettingsOpen else { return }
        unhideCursorIfNeeded()
        scheduleCursorHide()
    }

    private func scheduleCursorHide() {
        cancelCursorIdleTimer()
        cursorIdleTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.model.isFullscreen, !self.model.isSettingsOpen else { return }
                self.hideCursorIfNeeded()
            }
        }
    }

    private func cancelCursorIdleTimer() {
        cursorIdleTimer?.invalidate()
        cursorIdleTimer = nil
    }

    private func hideCursorIfNeeded() {
        guard !isCursorHidden else { return }
        NSCursor.hide()
        isCursorHidden = true
    }

    private func unhideCursorIfNeeded() {
        guard isCursorHidden else { return }
        NSCursor.unhide()
        isCursorHidden = false
    }

    // MARK: - NSWindowDelegate

    func windowDidEnterFullScreen(_ notification: Notification) {
        model.syncFullscreenFromWindow(true)
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        model.syncFullscreenFromWindow(false)
    }

    func windowWillClose(_ notification: Notification) {
        unhideCursorIfNeeded()
        model.stop()
    }
}

@main
enum MusicvisMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}
