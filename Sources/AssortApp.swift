import Combine
import SwiftUI

@main
struct AssortApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    var body: some Scene { SwiftUI.Settings { EmptyView() } }
}

/// Uses NSStatusItem rather than MenuBarExtra because MenuBarExtra can't act on a plain click.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private lazy var model = AssortModel()
    private let popover = NSPopover()
    private var statusItem: NSStatusItem!
    private var subscription: AnyCancellable?
    private var panelClosedAt = Date.distantPast

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.autosaveName = "Assort"
        let button = statusItem.button!
        button.target = self
        button.action = #selector(clicked)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])

        let host = NSHostingController(rootView: PanelView(model: model, chooseFolder: chooseFolder))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.behavior = .transient
        popover.delegate = self

        Workspace.removeLeftovers()
        updateIcon()
        // objectWillChange fires before the change, so read the new state a moment later.
        subscription = model.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] in self?.updateIcon() }

        if !UserDefaults.standard.bool(forKey: "hasLaunched") {
            UserDefaults.standard.set(true, forKey: "hasLaunched")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.showPanel() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.saveDrafts()
        model.cancel()
        Workspace.removeLeftovers()
    }

    /// Opening the app again from Finder or Spotlight shows the panel.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showPanel()
        return false
    }

    func popoverDidClose(_ notification: Notification) {
        panelClosedAt = .now
        model.saveDrafts()
    }

    private func updateIcon() {
        let isOn = model.settings.isOn, waiting = model.suggestions.count
        statusItem.button?.image = FolderIcon.menuBar(isOn: isOn, needsYou: waiting > 0 || model.message != nil)
        statusItem.button?.toolTip = "Assort: \(model.activity ?? (isOn ? "on" : "off"))" + (waiting > 0 ? ", \(waiting) to review" : "")
    }

    @objc private func clicked() {
        // Pressing the icon already closed an open panel; don't also act on the release.
        guard panelClosedAt.timeIntervalSinceNow < -0.3 else { return }
        let event = NSApp.currentEvent
        let wantsPanel = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        if popover.isShown {
            popover.close()
        } else if wantsPanel || model.agents.isEmpty || !model.suggestions.isEmpty {
            model.page = .main
            showPanel() // a click shows what needs you before it switches anything
        } else {
            model.toggle()
        }
    }

    private func showPanel() {
        guard !popover.isShown, let button = statusItem.button else { return }
        model.refresh()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeFirstResponder(nil) // so typing doesn't change a number by accident
    }

    /// The panel closes while the folder chooser is open, so bring it back afterwards.
    private func chooseFolder(_ prompt: String, _ start: URL, _ use: @escaping (URL) -> Void) {
        popover.close()
        let chooser = NSOpenPanel()
        chooser.canChooseFiles = false
        chooser.canChooseDirectories = true
        chooser.canCreateDirectories = true
        chooser.message = prompt
        chooser.prompt = "Choose"
        chooser.directoryURL = start
        NSApp.activate(ignoringOtherApps: true)
        if chooser.runModal() == .OK, let folder = chooser.url { use(folder) }
        showPanel()
    }
}
