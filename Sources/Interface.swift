import SwiftUI
import AVFoundation

extension Color {
    static let mintLight = Color(red:0.49,green:0.94,blue:0.73)
    static let canvas = Color(red:0.071,green:0.078,blue:0.09)
    static let panel = Color(red:0.101,green:0.11,blue:0.122)
    static let hint = Color(red:0.64,green:0.67,blue:0.69)
    static let rule = Color.white.opacity(0.095)
    static let lens = Color(red:0.54,green:1,blue:0.62)
    static func ink(_ level: Int) -> Color {
        lens.opacity([0.15,0.34,0.52,0.70,1.0][level])
    }
}

private struct SectionTag: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View {
        Text(name.uppercased()).font(.system(size:10.5,weight:.bold)).tracking(1.4).foregroundStyle(Color.hint)
    }
}

private struct Header: View {
    @Bindable var screens: ScreenOutput
    @Bindable var player: Player
    var body: some View {
        HStack(spacing:14) {
            Image(systemName:"captions.bubble").font(.system(size:24,weight:.medium)).foregroundStyle(Color.mintLight)
            VStack(alignment:.leading,spacing:2) {
                Text(player.filename.isEmpty ? "Open a script" : player.filename)
                    .font(.system(size:16,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                HStack(spacing:6) {
                    Text(player.speaking ? "\(player.script.lines.count) cues  ·  Speech" : "\(player.script.lines.count) cues  ·  \(timecode(player.script.end))")
                        .monospacedDigit().foregroundStyle(Color.hint)
                    if player.skipped > 0 { Text("\(player.skipped) skipped").foregroundStyle(.orange) }
                }.font(.system(size:12))
            }
            Button { player.choose() } label: { Label("Open SRT",systemImage:"folder").padding(.horizontal,3) }
                .controlSize(.large).help("Open an SRT or WebVTT file  ⌘O")
            Button { screens.choose() } label: {
                Label(screens.visible ? "Screens · \(screens.active.count)" : "Screens",systemImage:"display.2")
                    .foregroundStyle(screens.visible ? Color.mintLight : Color.primary)
            }.controlSize(.large).help("Select full-screen displays  ⌘D")
            Spacer(minLength:10)
            let g = player.glasses
            HStack(spacing:7) {
                Circle().fill(g.state == .live ? Color.mintLight : (g.state == .idle ? Color.hint : .orange)).frame(width:7,height:7)
                Text(g.state == .failed ? "Connection issue" : g.detail).foregroundStyle(Color.hint).font(.system(size:12))
                    .lineLimit(1)
            }.help(g.detail)
            Button { player.showDevice = true } label: {
                Label(g.busy || g.autoScan ? "Manage \(g.model)" : "Connect glasses",systemImage:"eyeglasses")
                    .fontWeight(.medium).padding(.horizontal,5)
            }.controlSize(.large)
        }.padding(.horizontal,22).frame(height:69).background(Color.panel)
    }
}

private struct LensPreview: View {
    let player: Player
    var body: some View {
        let f = player.lensFrame
        ZStack {
            RoundedRectangle(cornerRadius:14).fill(Color(red:0.012,green:0.023,blue:0.022))
            GeometryReader { geo in
                let scale = min(geo.size.width/576, geo.size.height/288)
                let width = 576*scale, height = 288*scale
                ZStack(alignment:.topLeading) {
                    Path { path in
                        for sx in [CGFloat(1),-1] {
                            for sy in [CGFloat(1),-1] {
                                let x = sx > 0 ? 13 : width-13
                                let y = sy > 0 ? 13 : height-13
                                path.move(to:CGPoint(x:x+sx*13,y:y))
                                path.addLine(to:CGPoint(x:x,y:y))
                                path.addLine(to:CGPoint(x:x,y:y+sy*13))
                            }
                        }
                    }.stroke(Color.mintLight.opacity(0.23),lineWidth:1)
                    let lines = f.compact ? f.regions : f.text.components(separatedBy:"\n").map { LensRow(text:$0,brightness:4) }
                    VStack(alignment:.leading,spacing:0) {
                        ForEach(lines.indices,id:\.self) { index in
                            let row = lines[index]
                            let focus = row.brightness == 4
                            Text(verbatim:row.text)
                                .font(.system(size:(f.compact ? 19.5 : 23)*scale,weight:focus ? .medium : .regular))
                                .foregroundStyle(Color.ink(row.brightness))
                                .shadow(color:Color.lens.opacity(focus ? 0.26 : 0),radius:5)
                                .lineLimit(1).minimumScaleFactor(0.65)
                                .frame(width:CGFloat(f.width)*scale,height:(f.compact ? CGFloat(f.height) : 30)*scale,alignment:.leading)
                        }
                    }.offset(x:CGFloat(f.x)*scale,y:CGFloat(f.y)*scale)
                    if player.blank {
                        Label("Lens blanked",systemImage:"eye.slash").foregroundStyle(Color.hint)
                            .frame(width:width,height:height)
                    }
                }.frame(width:width,height:height,alignment:.topLeading)
                    .position(x:geo.size.width/2,y:geo.size.height/2)
            }
        }.overlay(RoundedRectangle(cornerRadius:14).stroke(Color.white.opacity(0.115),lineWidth:1))
            .aspectRatio(2,contentMode:.fit)
            .accessibilityElement(children:.ignore).accessibilityLabel(player.blank ? "Blank" : f.text)
    }
}

private struct TransportIcon: View {
    let icon: String
    let hint: String
    var active = false
    var small = false
    let action: () -> Void
    @State private var hovered = false
    var body: some View {
        Button(action:action) {
            Image(systemName:icon).font(.system(size:small ? 15 : 18,weight:.medium))
                .foregroundStyle(active ? Color.mintLight : (small ? .hint : .white))
                .frame(width:34,height:34).contentShape(Rectangle())
                .background(RoundedRectangle(cornerRadius:9).fill(Color.white.opacity(hovered ? 0.085 : 0)))
        }.buttonStyle(.plain).onHover { hovered = $0 }.help(hint).accessibilityLabel(hint)
    }
}

private struct Scrubber: View {
    let p: Player
    var body: some View {
        HStack(spacing:12) {
            Text(timecode(p.time)).foregroundStyle(Color.mintLight)
            Slider(value: Binding(get:{ p.time },set:{ p.seek($0) }),in:p.start...max(0.01,p.duration))
                .controlSize(.small).accessibilityLabel("Source time")
            Text(timecode(p.duration)).foregroundStyle(Color.hint)
        }.font(.system(size:12.5,weight:.medium,design:.monospaced))
    }
}

private struct SpeechProgress: View {
    let p: Player
    var body: some View {
        HStack(spacing:10) {
            Image(systemName:p.voice.recovering ? "arrow.triangle.2.circlepath" : p.voice.listening ? "mic.fill" : "mic.slash")
                .foregroundStyle(p.voice.listening ? Color.mintLight : Color.hint)
            Text(p.speechEnded ? "End of script" : p.voice.status)
                .foregroundStyle(p.voice.recovering ? Color.orange : p.playing ? Color.mintLight : Color.hint)
            HStack(spacing:2) {
                ForEach(0..<12,id:\.self) { i in
                    Capsule().fill(Float(i)/12 < p.voice.level ? Color.mintLight : Color.rule)
                        .frame(width:3,height:10)
                }
            }.accessibilityLabel("Input level")
            Spacer()
            Text("Cue \(p.pageIndex + 1) of \(p.script.lines.count)").monospacedDigit()
                .foregroundStyle(Color.hint)
        }.font(.system(size:12.5,weight:.medium)).frame(height:16)
    }
}

private struct Transport: View {
    @Bindable var p: Player
    var body: some View {
        VStack(spacing:10) {
            if p.speaking { SpeechProgress(p:p) } else { Scrubber(p:p) }
            ZStack {
                HStack(spacing:6) {
                    TransportIcon(icon:"arrow.counterclockwise",hint:"Stop and return to start  R",small:true) { p.reset() }
                    TransportIcon(icon:"repeat",hint:"Loop script",active:p.settings.loop,small:true) { p.settings.loop.toggle() }
                    Spacer()
                    if p.speaking {
                        Text(p.voice.usesGlasses ? "\(p.glasses.model) mic" : "Mac input").font(.caption).foregroundStyle(Color.hint).help(p.voice.inputLabel)
                    } else {
                    Menu {
                        ForEach([0.5,0.75,0.9,1,1.1,1.25,1.5,2],id:\.self) { rate in
                            Button { p.settings.rate = rate } label: {
                                if p.settings.rate == rate { Label(String(format:"%g×",rate),systemImage:"checkmark") }
                                else { Text(String(format:"%g×",rate)) }
                            }
                        }
                    } label: { Text(String(format:"%g×",p.settings.rate)).monospacedDigit() }
                    .frame(width:78).menuStyle(.borderlessButton).padding(.vertical,4).padding(.horizontal,6)
                    .background(Color.white.opacity(0.06),in:Capsule()).help("Playback speed")
                    }
                }
                HStack(spacing:18) {
                    TransportIcon(icon:"backward.end.fill",hint:"Previous cue  ←") { p.step(-1) }
                    Button { p.toggle() } label:{
                        Image(systemName:p.playing ? "pause.fill" : (p.speaking ? "mic.fill" : "play.fill"))
                            .font(.system(size:19,weight:.bold)).offset(x:p.playing ? 0 : 1.5)
                            .foregroundStyle(Color.canvas).frame(width:48,height:48)
                            .background(Color.mintLight,in:Circle())
                    }.buttonStyle(.plain).help(p.speaking ? "Start or stop listening  Space" : "Play or pause  Space").accessibilityLabel(p.playing ? "Pause" : (p.speaking ? "Start listening" : "Play"))
                    TransportIcon(icon:"forward.end.fill",hint:"Next cue  →") { p.step(1) }
                }
            }
        }
    }
}

private struct CueList: View {
    @Bindable var player: Player
    var body: some View {
        // Read the script in this body so lazy rows never capture a stale array.
        let lines = player.script.lines
        VStack(spacing:8) {
            HStack {
                SectionTag("Script")
                if let current = player.view.current {
                    Text("\(current+1) / \(player.script.lines.count)").monospacedDigit().foregroundStyle(Color.hint)
                } else if player.finished { Text("End").foregroundStyle(Color.hint) }
                else { Text("Gap").foregroundStyle(Color.hint) }
                Spacer()
                Toggle("Follow playback",isOn:$player.follow).toggleStyle(.checkbox).controlSize(.small)
                    .foregroundStyle(Color.hint)
            }.padding(.horizontal,4)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing:2) {
                        ForEach(Array(lines.enumerated()),id:\.element.id) { idx,line in
                            let active = player.view.current == idx
                            Button { player.jump(idx) } label: {
                                HStack(spacing:12) {
                                    Text("\(idx+1)").frame(width:26,alignment:.trailing)
                                        .foregroundStyle(active ? Color.mintLight : Color.hint.opacity(0.8))
                                    if !player.speaking {
                                    Text(timecode(line.start)).font(.system(size:12,weight:.medium,design:.monospaced))
                                        .foregroundStyle(active ? Color.mintLight : Color.hint)
                                    }
                                    Text(line.text.replacingOccurrences(of:"\n",with:" "))
                                        .font(.system(size:14,weight:active ? .semibold : .regular))
                                        .foregroundStyle(active ? Color.mintLight : Color.white.opacity(0.85))
                                        .lineLimit(2).multilineTextAlignment(.leading)
                                    Spacer(minLength:0)
                                }.monospacedDigit().frame(minHeight:32).padding(.vertical,1).padding(.trailing,10).padding(.leading,5)
                                    .contentShape(Rectangle())
                                    .background(active ? Color.mintLight.opacity(0.105) : Color.clear, in:RoundedRectangle(cornerRadius:7))
                                    .overlay(alignment:.leading) {
                                        if active { Capsule().fill(Color.mintLight).frame(width:3,height:18) }
                                    }
                            }.buttonStyle(.plain).id(idx).help(line.text)
                        }
                    }
                }.scrollIndicators(.automatic)
                .onAppear {
                    if player.follow { proxy.scrollTo(player.pageIndex,anchor:.center) }
                }
                .onChange(of:player.pageIndex) { _,idx in
                    if player.follow { proxy.scrollTo(idx,anchor:.center) }
                }
                .onChange(of:player.follow) { _,on in if on { proxy.scrollTo(player.pageIndex,anchor:.center) } }
            }
        }.frame(minHeight:87)
    }
}

private struct Monitor: View {
    @Bindable var player: Player
    var body: some View {
        GeometryReader { g in
            VStack(spacing:0) {
                HStack(spacing:10) {
                    SectionTag("Lens preview")
                    Text("576 × 288").font(.system(size:11,design:.monospaced)).foregroundStyle(Color.hint)
                    if player.view.count > 1 {
                        Text("\((player.glasses.isG1 || player.settings.reading.enabled) ? "Line" : "Page") \(player.view.part + 1) of \(player.view.count)").font(.caption).foregroundStyle(Color.hint)
                    }
                    if player.view.held { Text("Holding").font(.caption).foregroundStyle(Color.mintLight) }
                    Spacer()
                    Button { player.blank.toggle() } label: {
                        Label(player.blank ? "Show text" : "Blank all",systemImage:player.blank ? "eye" : "eye.slash")
                            .foregroundStyle(player.blank ? Color.mintLight : Color.hint)
                    }.buttonStyle(.plain).help("Blank or restore text without pausing  B")
                }.frame(height:22).padding(.bottom,11)
                let lensWidth = min(g.size.width,max(420,(g.size.height - 247)*2))
                LensPreview(player:player)
                    .frame(width:lensWidth,height:lensWidth / 2)
                Transport(p:player).padding(.top,13).padding(.bottom,16)
                Divider().padding(.bottom,15)
                // Scroll targets reuse numeric indices across files. A fresh scroll
                // container drops the prior file's cached rows and scroll anchors.
                CueList(player:player).id(player.revision).id(player.speaking)
            }
        }.padding(.horizontal,22).padding(.top,16).padding(.bottom,14)
    }
}

private struct ChoiceStrip<Choice: Hashable>: View {
    let options: [Choice]
    @Binding var selection: Choice
    let label: (Choice) -> String
    var body: some View {
        HStack(spacing:2) {
            ForEach(options,id:\.self) { choice in
                let active = selection == choice
                Button {
                    selection = choice
                } label: {
                    Text(label(choice)).font(.system(size:12.5,weight:.medium))
                        .foregroundStyle(active ? Color.canvas : .white.opacity(0.84))
                        .frame(maxWidth:.infinity).frame(height:26)
                        .background(active ? Color.mintLight : .clear,in:RoundedRectangle(cornerRadius:6))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
            }
        }.padding(2).background(Color.white.opacity(0.075),in:RoundedRectangle(cornerRadius:8))
    }
}

private struct ToneSelector: View {
    let title: String
    @Binding var level: Int
    var body: some View {
        HStack(spacing:8) {
            Text(title)
            Spacer()
            HStack(spacing:3) {
                ForEach(0...3,id:\.self) { value in
                    Button {
                        level = value
                    } label: {
                        Text("Aa").font(.system(size:14,weight:.medium))
                            .foregroundStyle(Color.ink(value))
                            .frame(width:36,height:26).contentShape(Rectangle())
                            .background(Color.black.opacity(0.66),in:RoundedRectangle(cornerRadius:6))
                            .overlay(RoundedRectangle(cornerRadius:6).stroke(level == value ? Color.mintLight : Color.rule))
                    }.buttonStyle(.plain)
                        .accessibilityLabel("\(title) brightness \(value)")
                        .accessibilityAddTraits(level == value ? .isSelected : [])
                        .help(value == 0 ? "Darkest · may be nearly invisible on the lens" : "\(title) brightness \(value) of 4")
                }
            }
        }
    }
}

private struct Inspector: View {
    @Bindable var p: Player

    private var columns: Binding<Int> {
        p.settings.reading.enabled ? $p.settings.reading.columns : $p.settings.columns
    }

    private var g1Layout: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("Even G1").foregroundStyle(Color.mintLight)
                Spacer()
                Text("5 lines").foregroundStyle(Color.hint)
            }
            Text("The > marks the reading line. Pause to see battery levels in the preview and on the glasses.")
                .font(.callout).foregroundStyle(Color.hint).lineSpacing(2).fixedSize(horizontal:false,vertical:true)
            if let charge = p.glasses.g1Battery.line {
                Text(charge).foregroundStyle(Color.mintLight)
                    .font(.system(size:12,weight:.medium)).monospacedDigit()
            }
        }.padding(12).background(Color.white.opacity(0.045),in:RoundedRectangle(cornerRadius:9))
    }

    @ViewBuilder private var g2Layout: some View {
        ChoiceStrip(options:[true,false],selection:$p.settings.reading.enabled) { $0 ? "Script" : "Cue" }
            .help("Read continuous lines or one cue at a time")
        if p.settings.reading.enabled {
            VStack(spacing:10) {
                HStack {
                    Text("Visible lines").frame(width:95,alignment:.leading)
                    ChoiceStrip(options:[6,7,8],selection:$p.settings.reading.count) { String($0) }
                }
                HStack {
                    Text("Reading line").frame(width:95,alignment:.leading)
                    ChoiceStrip(options:[2,3,4],selection:$p.settings.reading.focus) { String($0) }
                }
            }
            VStack(alignment:.leading,spacing:10) {
                HStack {
                    SectionTag("Brightness")
                    Spacer()
                    Text("Current · full").font(.caption).foregroundStyle(Color.lens)
                }
                ToneSelector(title:"Previous", level:$p.settings.reading.past)
                ToneSelector(title:"Upcoming", level:$p.settings.reading.future)
            }
        } else {
            VStack(alignment:.leading,spacing:8) {
                Text("Vertical position")
                ChoiceStrip(options:Position.allCases,selection:$p.settings.position) { $0.rawValue.capitalized }
            }
            VStack(alignment:.leading,spacing:8) {
                Text("Rows per page")
                ChoiceStrip(options:[1,2,3],selection:$p.settings.rows) { String($0) }
            }
            HStack { Text("Preview next page"); Spacer(); Toggle("Preview next page",isOn:$p.settings.preview).labelsHidden() }
        }
        VStack(spacing:6) {
            HStack {
                Text("Line width")
                Spacer()
                Text("\(columns.wrappedValue) chars").monospacedDigit().foregroundStyle(Color.mintLight)
            }
            Slider(value:Binding(get:{ Double(columns.wrappedValue) },set:{ columns.wrappedValue = Int($0.rounded()) }),
                   in:p.settings.reading.enabled ? 28...54 : 18...44).controlSize(.small)
                .accessibilityLabel("Maximum characters per row")
        }
        HStack { Text("Mark current text with  >"); Spacer(); Toggle("Mark current text",isOn:$p.settings.marker).labelsHidden() }
    }

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:15) {
                HStack {
                    Text("Lens settings").font(.system(size:17,weight:.semibold))
                    Spacer()
                    if !p.glasses.isG1 {
                        Button("Reset") { p.settings = Settings() }
                            .buttonStyle(.plain).foregroundStyle(Color.mintLight).help("Restore display and playback defaults")
                    }
                }.padding(.bottom,2)
                if p.glasses.isG1 { g1Layout } else { g2Layout }
                Divider()
                SectionTag("Timing")
                ChoiceStrip(options:[false,true],selection:$p.settings.speechMode) { $0 ? "Speech" : "SRT timestamps" }
                    .help("Choose a clock or follow your voice. Switching pauses playback.")
                if p.speaking {
                    VStack(alignment:.leading,spacing:10) {
                        Picker("Input",selection:Binding(get:{ p.voice.input },set:{ p.voice.input = $0 })) {
                            ForEach(p.voice.inputs) { item in Text(item.name).tag(item.id) }
                            if !p.voice.inputs.contains(where:{ $0.id == p.voice.input }) {
                                Text("Unavailable input").tag(p.voice.input)
                            }
                        }.disabled(p.playing).help("Pause to select the glasses or any available Mac microphone")
                        .onAppear { p.voice.refresh() }
                        .onReceive(NotificationCenter.default.publisher(for:AVCaptureDevice.wasConnectedNotification)) { _ in p.voice.refresh() }
                        .onReceive(NotificationCenter.default.publisher(for:AVCaptureDevice.wasDisconnectedNotification)) { _ in p.voice.refresh() }
                        Picker("Language",selection:Binding(get:{ p.voice.language },set:{ p.voice.language = $0 })) {
                            ForEach(p.voice.languages,id:\.self) { id in Text(Voice.label(id)).tag(id) }
                        }.disabled(p.playing)
                        Text(p.voice.failure ?? (p.voice.recovering ?
                             "Keep the glasses awake. Listening resumes automatically. Press Space to cancel." : p.playing ?
                             "Read the highlighted line. Pause to stop listening or change inputs." :
                             "Press Space to listen. The script follows your words and waits when you pause."))
                            .font(.system(size:12)).foregroundStyle(p.voice.failure == nil ? Color.hint : Color.orange)
                            .lineSpacing(2).fixedSize(horizontal:false,vertical:true)
                    }.task { await p.voice.loadLanguages() }
                } else {
                VStack(alignment:.leading,spacing:8) {
                    Text("Between cues")
                    ChoiceStrip(options:Gap.allCases,selection:$p.settings.gap) { $0 == .brief ? "Brief hold" : $0.rawValue.capitalized }
                    Text(p.settings.gap == .brief ? "Hold through gaps up to 0.35 seconds." :
                            (p.settings.gap == .hold ? "Keep the last page until the next cue." : "Clear current text at the SRT end time."))
                        .font(.system(size:12)).foregroundStyle(Color.hint)
                }
                VStack(alignment:.leading,spacing:7) {
                    HStack {
                        Text("Timing offset")
                        Spacer()
                        Button { p.settings.lead = 0 } label: {
                            Text(p.settings.lead == 0 ? "0.00 s" : String(format:"%+.2f s",p.settings.lead))
                                .monospacedDigit().foregroundStyle(Color.mintLight)
                        }.buttonStyle(.plain).help("Reset offset to zero")
                        Stepper("Adjust offset",value:$p.settings.lead,in:-3...3,step:0.05).labelsHidden().controlSize(.small)
                    }
                    Slider(value:Binding(get:{ p.settings.lead },set:{ p.settings.lead = ($0*20).rounded()/20 }),
                           in:-3...3).controlSize(.small).accessibilityLabel("Timing offset")
                    HStack { Text("3 s later"); Spacer(); Text("3 s earlier") }.font(.system(size:11)).foregroundStyle(Color.hint)
                }
                }
                Divider()
                HStack(alignment:.top,spacing:10) {
                    Image(systemName:"eyeglasses").font(.system(size:17))
                    Text(p.glasses.isG1 ? "G1 uses a fixed font. The preview approximates line wrapping." :
                            "The G2 uses a fixed font. The preview approximates size and brightness.")
                        .font(.system(size:12)).lineSpacing(2).fixedSize(horizontal:false,vertical:true)
                }.foregroundStyle(Color.hint)
            }.toggleStyle(.switch).controlSize(.small).font(.system(size:13,weight:.medium))
                .padding(.horizontal,21).padding(.vertical,21)
        }.frame(width:300).background(Color.panel)
    }
}

struct Studio: View {
    @Bindable var player: Player
    @Bindable var screens: ScreenOutput
    @State private var dropping = false
    var body: some View {
        VStack(spacing:0) {
            Header(screens:screens,player:player)
            Divider()
            HStack(spacing:0) {
                Monitor(player:player)
                Divider()
                Inspector(p:player)
            }
        }.background(Color.canvas).tint(Color.mintLight).preferredColorScheme(.dark)
            .frame(minWidth:900,minHeight:650)
            .dropDestination(for:URL.self) { urls,_ in
                guard let url = urls.first else { return false }
                player.load(url)
                return true
            } isTargeted: { dropping = $0 }
            .overlay { if dropping { RoundedRectangle(cornerRadius:12).strokeBorder(Color.mintLight,lineWidth:3) } }
            .sheet(isPresented:$screens.panelOpen) { ScreenPanel(screens:screens,player:player) }
            .sheet(isPresented:$player.showDevice) { DevicePanel(g:player.glasses) }
            .alert("Couldn’t open script",isPresented:Binding(get:{player.error != nil},set:{ if !$0 { player.error = nil } })) {
                Button("OK") { player.error = nil }
            } message:{ Text(player.error ?? "") }
    }
}
