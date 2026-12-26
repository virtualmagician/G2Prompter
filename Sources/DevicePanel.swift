import SwiftUI

struct DevicePanel: View {
    @Bindable var g: Glasses
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        VStack(alignment:.leading,spacing:17) {
            HStack(spacing:11) {
                Image(systemName:"eyeglasses").font(.system(size:25)).foregroundStyle(Color.mintLight)
                Text("Even Realities G2  ·  0.8.2").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            if !g.busy {
                Text("Disconnect the phone app and wake the glasses near this Mac. Choose Both arms for the G2 microphone. For the display alone, the right arm drives both lenses.")
                    .fixedSize(horizontal:false,vertical:true).lineSpacing(2)
                Picker("Connection",selection:$g.bothArms) {
                    Text("Automatic arms").tag(false)
                    Text("Both arms (experimental)").tag(true)
                }.pickerStyle(.segmented)
                Text("Connecting syncs the G2 clock and sends the current preview. Close other lens pages first.")
                    .font(.callout).foregroundStyle(Color.hint).fixedSize(horizontal:false,vertical:true)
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
                    Button(g.state == .scanning ? "Rescan" : "Scan for G2") { g.scan() }
                }
            }.padding(13).background(Color.white.opacity(0.055),in:RoundedRectangle(cornerRadius:10))
            if g.connected {
                Text("Glasses microphone · " + g.micStatus).font(.callout).foregroundStyle(Color.hint)
                if g.leftStatus == "Connected" {
                    Text("Left startup     \(g.leftSetupReplies) of 7 replies")
                        .font(.system(size:11,design:.monospaced)).foregroundStyle(Color.hint)
                }
                Text("Link replies     Right  \(g.rightReplies)" + (g.bothArms ? "     Left  \(g.leftReplies)" : ""))
                    .font(.system(size:11,design:.monospaced)).foregroundStyle(Color.hint)
            }
            if g.state == .scanning {
                ForEach(g.groups.values.sorted(by: { $0.id < $1.id })) { group in
                    HStack {
                        VStack(alignment:.leading) {
                            Text("Even G2 · \(group.id)").fontWeight(.semibold)
                            Text(group.summary).foregroundStyle(Color.hint)
                        }
                        Spacer()
                        Button("Connect") { g.connect(group.id) }.disabled(!group.ready(g.bothArms))
                    }
                }
            }
            Divider()
            VStack(alignment:.leading,spacing:6) {
                Toggle("Connect automatically",isOn:$g.automatic).toggleStyle(.switch).controlSize(.small)
                Text(g.preferred.map { "Remembered G2 · \($0.group). Disconnect pauses retries until the next launch." } ??
                    "Connect once to remember these glasses for future launches.")
                    .font(.callout).foregroundStyle(Color.hint).fixedSize(horizontal:false,vertical:true)
            }
            Toggle("Use temple or ring gestures",isOn:$g.gestures).toggleStyle(.switch).controlSize(.small)
            Text("Tap to play or pause. Swipe to change cues. Double-tap to blank or restore text.")
                .font(.callout).foregroundStyle(Color.hint).fixedSize(horizontal:false,vertical:true)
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
        }.padding(24).frame(width:500).tint(Color.mintLight)
            .onDisappear { if g.state == .scanning && !g.autoScan { g.disconnect() } }
    }
}
