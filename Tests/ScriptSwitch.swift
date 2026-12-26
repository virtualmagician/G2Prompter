import SwiftUI
import AppKit

/// Render the same cue numbers and timestamps with different text. The
/// crop contains only list rows, so a changed title or lens cannot mask stale
/// list cells. The test uses an offscreen window and no peripheral connection.
@main struct ScriptSwitch {
    @MainActor static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.appearance = NSAppearance(named:.darkAqua)
        let directory = URL(fileURLWithPath:CommandLine.arguments[1])
        let player = Player()
        player.settings = Settings()
        player.follow = false
        let first = directory.appendingPathComponent("first.srt")
        let second = directory.appendingPathComponent("second.srt")
        let text = (1...7).map { i in
            "\(i)\n00:00:0\(i-1),000 --> 00:00:0\(i),000\nShort line \(i)\n"
        }.joined(separator:"\n")
        try text.write(to:first,atomically:true,encoding:.utf8)
        try text.replacingOccurrences(of:"Short line",with:"A much longer replacement line for cue")
            .write(to:second,atomically:true,encoding:.utf8)
        player.load(first)
        let rect = NSRect(x:0,y:0,width:1060,height:826)
        let window = NSWindow(contentRect:rect,styleMask:[.borderless],backing:.buffered,defer:false)
        let domain = "G2DisplayTest-" + UUID().uuidString
        let defaults = UserDefaults(suiteName:domain)!
        defer { defaults.removePersistentDomain(forName:domain) }
        var outputs = [NSWindow]()
        let screens = ScreenOutput(defaults:defaults) { outputs.append($0) }
        screens.control = window
        let host = NSHostingView(rootView:Studio(player:player,screens:screens))
        host.sizingOptions = []
        window.contentView = host
        window.setContentSize(rect.size)
        @MainActor func rows(_ label: String) async throws -> Data {
            try await Task.sleep(for:.milliseconds(500))
            host.layoutSubtreeIfNeeded()
            let crop = NSRect(x:25,y:host.isFlipped ? 640 : 26,width:670,height:160)
            let bitmap = host.bitmapImageRepForCachingDisplay(in:crop)!
            host.cacheDisplay(in:crop,to:bitmap)
            try bitmap.representation(using:.png,properties:[:])!.write(to:directory.appendingPathComponent(label+".png"))
            return Data(bytes:bitmap.bitmapData!,count:bitmap.bytesPerRow * bitmap.pixelsHigh)
        }
        print(directory.path)
        let initial = try await rows("initial")
        player.load(second)
        let replacement = try await rows("replacement")
        precondition(player.view.frame.text.contains("replacement"))
        precondition(initial != replacement,"Cue list did not change with the script")
        player.load(first)
        let restored = try await rows("restored")
        precondition(initial == restored,"Original cue rows did not return")
        print("PASS  Opening another script refreshes the visible cue rows in both directions")

        screens.refresh()
        precondition(!screens.choices.isEmpty && screens.available.isEmpty)
        screens.present(player)
        precondition(outputs.isEmpty)
        for item in screens.choices { screens.select(item.id,true) }
        let saved = ScreenOutput(defaults:defaults)
        saved.refresh()
        precondition(!saved.visible && saved.available == screens.available)
        player.blank = false
        screens.present(player)
        precondition(outputs.count == NSScreen.screens.count)
        for display in NSScreen.screens {
            precondition(outputs.contains { $0.frame == display.frame && !$0.canBecomeKey && !$0.isVisible })
        }
        screens.present(player)
        precondition(outputs.count == screens.active.count)
        print("PASS  \(outputs.count) selected full-screen windows cover their displays, with no duplicate windows or launch output")
        let view = outputs[0].contentView!
        @MainActor func sample() async throws -> Data {
            try await Task.sleep(for:.milliseconds(350))
            view.layoutSubtreeIfNeeded()
            let rect = view.bounds
            let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:480,pixelsHigh:270,
                                          bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,
                                          colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
            bitmap.size = rect.size
            view.cacheDisplay(in:rect,to:bitmap)
            return Data(bytes:bitmap.bitmapData!,count:bitmap.bytesPerRow * bitmap.pixelsHigh)
        }
        let start = try await sample()
        player.jump(3)
        let advanced = try await sample()
        precondition(start != advanced,"Jump did not refresh the full-screen output")
        player.blank = true
        let blanked = try await sample()
        precondition(advanced != blanked,"Blank command did not change the full-screen output")
        player.blank = false
        let resumed = try await sample()
        precondition(advanced == resumed,"Restore did not return to the active cue")
        if screens.active.count > 1 {
            screens.select(screens.choices[0].id,false)
            screens.present(player)
            precondition(screens.active == screens.available && screens.active.count == outputs.count-1)
        }
        screens.stop()
        precondition(!screens.visible && outputs.allSatisfy { $0.contentView == nil })
        print("PASS  Cue changes, blanking, restoration, screen selection and teardown")
    }
}
