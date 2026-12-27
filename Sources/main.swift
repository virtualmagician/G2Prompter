import SwiftUI
import AppKit

@MainActor final class AppController: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let screens = ScreenOutput()
    private let player = Player()
    private var window: NSWindow!
    private var monitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named:.darkAqua)
        NSApp.mainMenu = menu()
        let area = NSScreen.main?.visibleFrame.size ?? NSSize(width:1100,height:850)
        let size = NSSize(width:max(900,min(1030,area.width - 40)),height:max(650,min(806,area.height - 54)))
        window = NSWindow(contentRect:NSRect(origin:.zero,size:size),
                          styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        window.title = "G2 Prompter"
        window.backgroundColor = NSColor(srgbRed:0.101,green:0.11,blue:0.122,alpha:1)
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        screens.control = window
        let host = NSHostingView(rootView:Studio(player:player,screens:screens))
        host.sizingOptions = []
        window.contentView = host
        window.contentMinSize = NSSize(width:900,height:650)
        window.center()
        window.setFrameAutosaveName("G2 Prompter Window")
        window.makeKeyAndOrderFront(nil)
        screens.refresh()
        NSApp.activate(ignoringOtherApps:true)
        player.glasses.startAutomatic()
        monitor = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
            guard let self, self.window.isKeyWindow, self.window.attachedSheet == nil,
                  event.modifierFlags.intersection([.command,.control,.option]).isEmpty else { return event }
            switch event.keyCode {
            case 53:
                guard self.screens.visible else { return event }
                self.screens.stop()
            case 49: if !event.isARepeat { self.player.toggle() }
            case 123: self.player.step(-1)
            case 124: self.player.step(1)
            default:
                switch event.charactersIgnoringModifiers?.lowercased() {
                case "b": if !event.isARepeat { self.player.blank.toggle() }
                case "r": self.player.reset()
                default: return event
                }
            }
            return nil
        }
    }

    func application(_ sender: NSApplication, open urls:[URL]) {
        if let url = urls.first { player.load(url) }
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) { screens.refresh() }
    func windowDidChangeScreen(_ notification: Notification) { screens.refresh() }
    func windowWillClose(_ notification: Notification) { screens.stop() }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        screens.stop()
        player.saveAndStop()
        guard player.glasses.busy else { return .terminateNow }
        player.glasses.onRelease = {
            DispatchQueue.main.async { NSApp.reply(toApplicationShouldTerminate:true) }
        }
        player.glasses.disconnect()
        return .terminateLater
    }

    private func menu() -> NSMenu {
        let bar = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let menu = NSMenu(title:title)
            bar.addItem(withTitle:title,action:nil,keyEquivalent:"").submenu = menu
            return menu
        }
        let app = submenu("G2 Prompter")
        app.addItem(withTitle:"About G2 Prompter", action:#selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent:"")
        app.addItem(.separator())
        app.addItem(withTitle:"Hide G2 Prompter",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        app.addItem(withTitle:"Quit G2 Prompter",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let file = submenu("File")
        file.addItem(withTitle:"Open SRT or WebVTT…",action:#selector(choose),keyEquivalent:"o").target = self
        file.addItem(withTitle:"Glasses Connection…",action:#selector(showDevice),keyEquivalent:"k").target = self
        file.addItem(.separator())
        file.addItem(withTitle:"Close",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        let playback = submenu("Playback")
        for (title,action,key) in [("Play / Pause",#selector(play)," "),("Previous Cue",#selector(previous),"\u{f702}"),
                                   ("Next Cue",#selector(next),"\u{f703}"),("Stop and Return to Start",#selector(reset),"r"),
                                   ("Blank / Restore All Outputs",#selector(blank),"b")] {
            let item = playback.addItem(withTitle:title,action:action,keyEquivalent:key)
            item.keyEquivalentModifierMask = []
            item.target = self
        }
        let windowMenu = submenu("Window")
        windowMenu.addItem(withTitle:"Full-Screen Displays…",action:#selector(chooseScreens),keyEquivalent:"d").target = self
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle:"Minimize",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        windowMenu.addItem(withTitle:"Zoom",action:#selector(NSWindow.performZoom(_:)),keyEquivalent:"")
        NSApp.windowsMenu = windowMenu
        return bar
    }
    @objc func chooseScreens() {
        guard window.attachedSheet == nil else { return }
        screens.choose()
    }
    @objc func choose() {
        guard window.attachedSheet == nil else { return }
        screens.revealControls()
        player.choose()
    }
    @objc func showDevice() {
        guard window.attachedSheet == nil else { return }
        screens.revealControls()
        player.showDevice = true
    }
    @objc func play() { player.toggle() }
    @objc func previous() { player.step(-1) }
    @objc func next() { player.step(1) }
    @objc func reset() { player.reset() }
    @objc func blank() { player.blank.toggle() }
}

let app = NSApplication.shared
let controller = AppController()
app.delegate = controller
app.setActivationPolicy(.regular)
app.run()
