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
        let host = NSHostingView(rootView:Studio(player:player))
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
    }
}
