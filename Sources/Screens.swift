import SwiftUI
import AppKit
import CoreGraphics
import Observation

struct ScreenChoice: Identifiable, Equatable {
    let id: String
    let title: String
    let size: String
    let builtIn: Bool
    let controller: Bool

    static func identifier(_ number: CGDirectDisplayID) -> String {
        if let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue() {
            return CFUUIDCreateString(nil,uuid) as String
        }
        return "display-\(number)"
    }

    @MainActor init?(_ screen: NSScreen, controller: NSScreen?) {
        guard let n = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
        let number = n.uint32Value
        id = Self.identifier(number)
        title = screen.localizedName
        let pixels = screen.convertRectToBacking(NSRect(origin:.zero,size:screen.frame.size))
        size = "\(Int(pixels.width)) × \(Int(pixels.height))"
        builtIn = CGDisplayIsBuiltin(number) != 0
        self.controller = screen == controller
    }
}

private final class PromptWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(frame: NSRect) {
        super.init(contentRect:frame,styleMask:.borderless,backing:.buffered,defer:false)
        title = "G2 Prompter — Output"
        isReleasedWhenClosed = false
        backgroundColor = .black
        hasShadow = false
        isOpaque = true
        isMovable = false
        level = .init(rawValue:NSWindow.Level.mainMenu.rawValue+1)
        collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.stationary,.ignoresCycle]
        animationBehavior = .none
    }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// One borderless window per selected desktop. Never open a new screen
/// merely because macOS reports it as a replacement for an unplugged one.
@MainActor @Observable final class ScreenOutput {
    private(set) var choices: [ScreenChoice] = []
    private(set) var selected: Set<String>
    private(set) var active: Set<String> = []
    var panelOpen = false
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let showWindow: (NSWindow) -> Void
    @ObservationIgnored weak var control: NSWindow?
    @ObservationIgnored private var windows = [String:PromptWindow]()
    @ObservationIgnored private var displays = [String:NSScreen]()
    @ObservationIgnored private var assertion: NSObjectProtocol?
    var visible: Bool { !active.isEmpty }
    var available: Set<String> { selected.intersection(choices.map(\.id)) }

    init(defaults: UserDefaults = .standard, showWindow: @escaping (NSWindow) -> Void = { $0.orderFrontRegardless() }) {
        self.showWindow = showWindow
        self.defaults = defaults
        selected = Set(defaults.stringArray(forKey:"promptScreens") ?? [])
    }

    func select(_ id: String, _ value: Bool) {
        if value { selected.insert(id) } else { selected.remove(id) }
        defaults.set(selected.sorted(),forKey:"promptScreens")
    }

    func refresh() {
        var next = [String:NSScreen]()
        var list = [ScreenChoice]()
        for screen in NSScreen.screens {
            guard let info = ScreenChoice(screen,controller:control?.screen), next[info.id] == nil else { continue }
            next[info.id] = screen
            list.append(info)
        }
        if choices != list { choices = list }
        displays = next
        for (id,window) in Array(windows) {
            if let target = next[id] { window.setFrame(target.frame,display:true) }
            else { close(id) }
        }
        updateActivity()
    }

    func revealControls() {
        if let screen = control?.screen, let info = ScreenChoice(screen,controller:screen), active.contains(info.id) {
            stop()
        }
    }

    func choose() {
        revealControls()
        refresh()
        panelOpen = true
    }

    func present(_ player: Player) {
        refresh()
        let targets = available
        guard !targets.isEmpty else { return }
        for id in active.subtracting(targets) { close(id) }
        for id in targets.subtracting(active) {
            guard let screen = displays[id] else { continue }
            let window = PromptWindow(frame:screen.frame)
            let host = NSHostingView(rootView:FullScreenPrompt(player:player) { [weak self] in self?.stop() })
            host.sizingOptions = []
            window.contentView = host
            window.setFrame(screen.frame,display:true)
            windows[id] = window
            showWindow(window)
        }
        updateActivity()
    }

    private func close(_ id: String) {
        guard let window = windows.removeValue(forKey:id) else { return }
        window.orderOut(nil)
        window.contentView = nil
        window.close()
    }
    private func updateActivity() {
        if active != Set(windows.keys) { active = Set(windows.keys) }
        if active.isEmpty, let assertion {
            ProcessInfo.processInfo.endActivity(assertion)
            self.assertion = nil
        } else if !active.isEmpty && assertion == nil {
            assertion = ProcessInfo.processInfo.beginActivity(options:[.idleDisplaySleepDisabled],
                                                               reason:"Show the teleprompter on selected screens")
        }
    }
    func stop() {
        for id in Array(windows.keys) { close(id) }
        updateActivity()
    }
}

/// The player publishes only the current lens frame. All screens follow
/// the same cue, without a second media clock or microphone session.
struct FullScreenPrompt: View {
    let player: Player
    let stop: () -> Void
    var body: some View {
        GeometryReader { geo in
            let frame = player.view.frame
            let lines = frame.compact ? frame.regions :
                frame.text.components(separatedBy:"\n").map { LensRow(text:$0,brightness:4) }
            let w = min(geo.size.width*0.90,geo.size.height*2.52)
            let columns = frame.compact ? player.settings.reading.columns : player.settings.columns
            let point = min(w / (CGFloat(columns+4)*0.49),geo.size.height * (frame.compact ? 0.078 : 0.095))
            let spacing = min(point*1.48,geo.size.height*0.89 / CGFloat(max(1,lines.count)))
            ZStack {
                Color.black
                if !player.blank {
                    VStack(alignment:.leading,spacing:0) {
                        ForEach(lines.indices,id:\.self) { i in
                            let line = lines[i]
                            Text(verbatim:line.text)
                                .font(.system(size:point,weight:line.brightness == 4 ? .semibold : .regular))
                                .foregroundStyle(Color.ink(line.brightness))
                                .lineLimit(1).minimumScaleFactor(0.4)
                                .frame(width:w,height:spacing,alignment:.leading)
                        }
                    }.frame(width:w,height:geo.size.height*0.89,alignment:frame.compact ? .center :
                        player.settings.position == .top ? .top : player.settings.position == .bottom ? .bottom : .center)
                }
            }.frame(width:geo.size.width,height:geo.size.height)
        }.ignoresSafeArea().contentShape(Rectangle()).onTapGesture(count:2,perform:stop)
    }
}

struct ScreenPanel: View {
    @Bindable var screens: ScreenOutput
    let player: Player
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment:.leading,spacing:15) {
            HStack(spacing:10) {
                Image(systemName:"display.2").font(.system(size:23)).foregroundStyle(Color.mintLight)
                Text("Full-screen prompter").font(.title2.bold())
            }
            Text("Select one or more displays. Each shows the same live text as the glasses.").foregroundStyle(Color.hint)
                .fixedSize(horizontal:false,vertical:true)
            ScrollView {
                VStack(spacing:6) {
                    ForEach(Array(screens.choices.enumerated()),id:\.element.id) { index,item in
                        let checked = screens.selected.contains(item.id)
                        Toggle(isOn:Binding(get:{ screens.selected.contains(item.id) },set:{ screens.select(item.id,$0) })) {
                            HStack(spacing:12) {
                                Image(systemName:item.builtIn ? "laptopcomputer" : "display")
                                    .font(.system(size:22)).frame(width:31).foregroundStyle(checked ? Color.mintLight : Color.hint)
                                VStack(alignment:.leading,spacing:3) {
                                    Text("\(index+1)  ·  \(item.title)").fontWeight(.semibold).lineLimit(1)
                                    Text(item.size + (item.controller ? "   ·   Controls here" : ""))
                                        .font(.caption).foregroundStyle(Color.hint)
                                }
                                Spacer()
                                if screens.active.contains(item.id) { Text("Live").foregroundStyle(Color.mintLight) }
                            }
                        }.toggleStyle(.checkbox).padding(.horizontal,13).frame(height:60)
                        .background(checked ? Color.mintLight.opacity(0.085) : Color.white.opacity(0.045),in:RoundedRectangle(cornerRadius:10))
                    }
                }
            }.frame(height:min(324,CGFloat(screens.choices.count*66)))
            Text("Esc or double-click the prompt to return. B blanks all outputs. Use extended displays for independent selection.")
                .font(.callout).foregroundStyle(Color.hint).fixedSize(horizontal:false,vertical:true)
            Divider()
            HStack {
                if screens.visible {
                    Button("Stop output") { screens.stop(); dismiss() }
                }
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(screens.visible ? "Update screens" : "Show full screen") {
                    dismiss()
                    screens.present(player)
                }.keyboardShortcut(.defaultAction).disabled(screens.available.isEmpty)
            }
        }.padding(24).frame(width:470).tint(Color.mintLight).preferredColorScheme(.dark)
    }
}
