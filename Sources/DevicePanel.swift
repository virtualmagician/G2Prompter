import SwiftUI

struct DevicePanel: View {
    @Bindable var g: Glasses
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        VStack(alignment:.leading,spacing:17) {
            HStack(spacing:11) {
                Image(systemName:"eyeglasses").font(.system(size:25)).foregroundStyle(Color.mintLight)
                Text("Even Realities \(g.model)").font(.title2.bold())
                if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
                    Text(version).font(.caption).foregroundStyle(Color.hint)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            if !g.busy {
                Picker("Glasses",selection:Binding(get:{ g.isG1 },set:{ g.selectG1($0) })) {
                    Text("G2").tag(false)
                    Text("G1").tag(true)
                }.pickerStyle(.segmented)
                if g.isG1 {
                    Text("Disconnect other G1 apps. If needed, connect with the glasses in the open case, then put them on when both arms link. The right arm carries audio.")
                        .fixedSize(horizontal:false,vertical:true).lineSpacing(2)
                } else {
                    Text("Disconnect the phone app and wake the glasses near this Mac. Choose Both arms for the G2 microphone. For the display alone, the right arm drives both lenses.")
                        .fixedSize(horizontal:false,vertical:true).lineSpacing(2)
                    Picker("Connection",selection:$g.bothArms) {
                        Text("Automatic arms").tag(false)
                        Text("Both arms (experimental)").tag(true)
                    }.pickerStyle(.segmented)
                    Text("Connecting syncs the G2 clock and sends the current preview. Close other lens pages first.")
                        .font(.callout).foregroundStyle(Color.hint).fixedSize(horizontal:false,vertical:true)
                }
            }
            if g.busy || g.state == .failed {
                HStack {
                    Text("Right  ·  " + g.rightStatus)
                    Spacer()
                    Text("Left  ·  " + g.leftStatus)
                    if !g.connected { Spacer(); Text("\(g.elapsed) s").monospacedDigit() }
                }.foregroundStyle(Color.hint).font(.callout)
            }
            HStack {
                if [.scanning,.connecting,.opening,.closing].contains(g.state) {
                    ProgressView().controlSize(.small)
                }
                Text(g.detail).foregroundStyle(g.state == .failed ? Color.orange : Color.mintLight).fixedSize(horizontal:false,vertical:true)
                Spacer()
                if g.busy {
                    Button(g.connected ? "Disconnect" : "Cancel") { g.disconnect() }.disabled(g.state == .closing)
                } else {
                    if g.isG1, g.preferred != nil, g.state != .scanning {
                        Button("Reconnect") { g.scan(automatic:true) }
                    }
                    Button(g.state == .scanning ? "Rescan" : "Scan for \(g.model)") { g.scan() }
                }
            }.padding(13).background(Color.white.opacity(0.055),in:RoundedRectangle(cornerRadius:10))
            if g.connected {
                Text("Glasses microphone · " + g.micStatus).font(.callout).foregroundStyle(Color.hint)
                if g.isG1 {
                    HStack {
                        Text(g.g1Battery.line ?? "Waiting for battery…").monospacedDigit()
                        Spacer()
                        Button("Refresh G1 display") { g.refreshG1Display() }
                    }
                } else if g.leftStatus == "Connected" {
                    Text("Left startup     \(g.leftSetupReplies) of 7 replies")
                        .font(.system(size:11,design:.monospaced)).foregroundStyle(Color.hint)
                }
                Text((g.isG1 ? "Text replies" : "Link replies") + "     Right  \(g.rightReplies)" + (g.requiresBoth ? "     Left  \(g.leftReplies)" : ""))
                    .font(.system(size:11,design:.monospaced)).foregroundStyle(Color.hint)
            }
            if g.state == .scanning {
                ForEach(g.groups.values.sorted(by: { $0.id < $1.id })) { group in
                    HStack {
                        VStack(alignment:.leading) {
                            Text("Even \(g.model) · \(group.id)").fontWeight(.semibold)
                            Text(group.summary).foregroundStyle(Color.hint)
                        }
                        Spacer()
                        Button("Connect") { g.connect(group.id) }.disabled(!group.ready(g.requiresBoth))
                    }
                }
            }
            Divider()
            VStack(alignment:.leading,spacing:6) {
                Toggle("Connect automatically",isOn:$g.automatic).toggleStyle(.switch).controlSize(.small)
                Text(g.preferred.map { "Remembered \(g.model) · \($0.group). Disconnect pauses retries until the next launch." } ??
                    "Connect once to remember these glasses for future launches.")
                    .font(.callout).foregroundStyle(Color.hint).fixedSize(horizontal:false,vertical:true)
            }
            Toggle(g.isG1 ? "Use temple gestures" : "Use temple or ring gestures",isOn:$g.gestures).toggleStyle(.switch).controlSize(.small)
            Group {
                if g.isG1 {
                    if g.gestures {
                        Text("Tap to play or pause. Double-tap to blank or restore. If text overlaps or Even AI appears, turn off gestures for plain text.")
                    } else {
                        Text("Plain text is recommended for G1. With this panel closed, press Space to play or pause and B to blank or restore. Speech following still works.")
                    }
                } else {
                    Text("Tap to play or pause. Swipe to change cues. Double-tap to blank or restore text.")
                }
            }.font(.callout).foregroundStyle(Color.hint).fixedSize(horizontal:false,vertical:true)
            if !g.diagnostics.isEmpty {
                HStack {
                    Text((g.state == .failed ? g.diagnostics.dropLast().last : g.diagnostics.last) ?? "").lineLimit(2).font(.system(size:11,design:.monospaced)).foregroundStyle(Color.hint)
                    Spacer()
                    Button(copied ? "Copied" : "Copy connection log") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(g.diagnostics.joined(separator:"\n"),forType:.string)
                        copied = true
                    }
                }
            }
        }.padding(24).frame(width:500).background(Color.panel).tint(Color.mintLight)
            .onDisappear { if g.state == .scanning && !g.autoScan { g.disconnect() } }
    }
}
