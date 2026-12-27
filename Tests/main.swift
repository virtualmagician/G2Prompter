import Foundation

let sample = try Data(contentsOf:URL(fileURLWithPath:"Resources/Night Sky.srt"))
let track = SubtitleParser.parse(data:sample)
precondition(track.lines.count == 28 && track.skippedBlocks == 0)
let classic = Settings(scriptOptions:Reading(enabled:false))
let script = Script(lines:track.lines,settings:classic)
precondition(script.end == 75.5)
precondition(script.display(at:1.416,gap:.clear).current == 1)
precondition(script.display(at:3.708,gap:.clear).current == nil)
precondition(script.display(at:3.708,gap:.brief).held)
precondition(script.display(at:10.7,gap:.brief).current == nil)
precondition(script.display(at:10.7,gap:.hold).current == 4)
precondition(script.display(at:script.end,gap:.hold).frame.text == " ")
for (index,line) in script.lines.enumerated() {
    let d = script.display(at:line.start,gap:.clear)
    precondition(d.current == index, "missing sample cue \(index + 1)")
    precondition(d.frame.text.hasPrefix(">") || d.frame.text.contains("\n>"))
    precondition(d.frame.text.utf8.count < 900)
}
for tick in stride(from:0,through:75600,by:29) {
    let t = Double(tick)/1000
    let d = script.display(at:t,gap:.clear)
    precondition(d.current.map { script.lines[$0].id } == PrompterClock.currentLine(at:t,in:track.lines)?.id)
    precondition(d.next.map { script.lines[$0].id } == PrompterClock.nextLine(after:t,in:track.lines)?.id)
}
print("PASS  Night Sky.srt • 28 starts, end 01:15.500, gaps and StageWizard clock comparison")
let vtt = SubtitleParser.parse(text:"\u{feff}WEBVTT\r\n\r\n00:01.100 --> 00:03.500 align:start\r\n<i>Hello</i>\r\nthere\r\n\r\nbad block")
precondition(vtt.lines.first?.text == "Hello\nthere" && vtt.skippedBlocks == 1)
let overlap = Script(lines:[.init(start:2,end:3,text:"B"),.init(start:2,end:4,text:"C"),
                           .init(start:1,end:7,text:"A")],settings:.init())
precondition(overlap.display(at:2.8,gap:.clear).current == 1)
precondition(overlap.display(at:3,gap:.clear).current == 2)
precondition(overlap.display(at:4,gap:.clear).current == 0)
var clock = RehearsalClock()
clock.set(3,running:true,now:100,speed:1.25)
precondition(clock.time(104) == 8)
clock.set(clock.time(104),running:false,now:104,speed:1)
precondition(clock.time(600) == 8)
clock.set(-0.25,running:true,now:601,speed:0.5)
precondition(clock.time(601.5) == 0)
let longText = String(repeating:"W",count:100) + " Grüße und 你好世界 " + String(repeating:"文",count:107)
for rows in 1...3 {
    for width in [18,32,44] {
        for position in Position.allCases {
            let s = Settings(scriptOptions:Reading(enabled:false),columns:width,rows:rows,position:position)
            let layout = Script(lines:[.init(start:0,end:15,text:longText)],settings:s)
            precondition(layout.pages[0].flatMap(\.rows).joined().replacingOccurrences(of:" ",with:"") ==
                         longText.replacingOccurrences(of:" ",with:""))
            for (index,page) in layout.pages[0].enumerated() {
                let d = layout.display(at:page.start,gap:.clear)
                precondition(index == d.part && page.rows.allSatisfy { Script.fits($0,columns:width) })
                precondition(d.frame.text.utf8.count < 900 && d.frame.text.split(separator:"\n").count * 32 <= d.frame.height)
            }
        }
    }
}
print("PASS  UTF-8, line breaking, overlap, rate, pause, trim and pagination at all three heights")
precondition(TempleID("Even G2_99_R_ABCDEF")?.group == "99")
precondition(TempleID("Even G2_99_L_ABC012")?.side == "L")
precondition(TempleID("Even G1_99_L_ABC012") == nil)
precondition(Proto([0x80]) == nil && Proto([10,8,0]) == nil)
precondition(Packet.checksum(Array("123456789".utf8)) == 0x29b1)
let beat = Packet.hub(12,79,14,[])
precondition(beat.frames(1,mtu:244)[0] == Data([0xaa,0x21,1,8,1,1,0xe0,0x20,8,12,16,79,0x72,0,0x79,0xcc]))
precondition(Packet.dashboard.frames(0x92,mtu:244)[0] == Data([0xaa,0x21,0x92,0x13,1,1,1,0x20,8,2,16,0x9c,1,0x22,10,26,8,18,6,18,4,8,0,16,0,0xa1,0x42]))
for tz in [-20,0,23] {
    let exchange = Packet.handshake(epoch:1777777777,quarterHours:tz)
    precondition(exchange.map(\.magic) == [12,14,15,16,17,18,19])
    precondition(exchange[6].body?.child(128)?[2] == tz)
}
for size in [20,182,244,512] {
    var rx = Receiver()
    let p = Packet.update(250,name:"promptA",text:longText)
    let frames = p.frames(0x40,mtu:size)
    precondition(frames.count > 1 && frames.allSatisfy { $0.count <= size })
    let output = frames.compactMap { rx.push($0) }
    precondition(output.count == 1 && output[0].payload == p.payload)
    var damaged = frames
    damaged[0][9] ^= 1
    precondition(damaged.compactMap { rx.push($0) }.isEmpty)
    precondition(frames.dropFirst().compactMap { rx.push($0) }.isEmpty)
}
print("PASS  Pair naming, handshake, signed time zone, known dashboard and heartbeat bytes, fragmentation, damaged frames")
let first = script.display(at:0,gap:.clear).frame
func reply(_ req: Packet, result:Int? = nil) -> Packet {
    let cmd = req.body![1]
    let response = req.sid == 224 && cmd != 12 ? cmd + 1 : cmd
    var data = Proto.int(1,response) + Proto.int(2,req.magic)
    // Independent device fixtures. Response command 6 carries result 8,
    // while response command 8 carries result 6.
    if req.sid == 224, let field = [0:4,5:10,7:8,9:12][cmd] {
        let value = result ?? [0:0,5:8,7:6,9:10][cmd]!
        data += Proto.nested(field,Proto.int(1,value))
    }
    return Packet(sid:req.sid,flag:0,payload:data)
}
var now = 0.0
@MainActor func advance(_ s:inout G2Session) -> Packet {
    now += 0.1
    guard let p = s.poll(now) else { fatalError("missing write at \(now), \(s.log)") }
    return p
}
@MainActor func ack(_ s:inout G2Session,_ p:Packet,_ code:Int? = nil) {
    now += 0.08
    s.receive(reply(p,result:code),now:now)
}
// A real left arm returned only three matching replies. Missing or late
// replies must not stall the mic or advance the wrong request.
var startup = TempleSetup()
var startupAt = 0.0
for (index,magic) in [12,14,15,16,17,18,19].enumerated() {
    let p = startup.poll(startupAt)!
    precondition(p.sid == 0x80 && p.magic == magic)
    startup.receive(Packet(sid:0x80,flag:0,payload:Proto.int(2,magic-1)))
    precondition(startup.poll(startupAt+0.1) == nil)
    if [0,3,4].contains(index) { startup.receive(reply(p)) }
    startupAt += 0.7
}
precondition(startup.poll(startupAt) == nil && startup.done && startup.replies == 3)
print("PASS  Partial and delayed left-arm startup replies do not block audio")
var linkTest = G2Session(frame:first)
let sync = linkTest.linkSync()
precondition(sync.sid == 128 && sync.flag == 0 && sync.payload == [8,14,16,32,106,0])
precondition(sync.frames(64,mtu:244).first?.count == 16)
var session = G2Session(frame:first)
for sid in [128,128,128,128,128,128,128,1,224] {
    let sent = advance(&session)
    precondition(sent.sid == sid)
    if sid == 224 {
        precondition(sent.body?.child(3)?.child(3)?.blobs[12] == Bytes(first.text.utf8))
        session.receive(reply(Packet.hub(0,40,3,[])),now:now+0.01)
        precondition(!session.live)
    }
    ack(&session,sent)
}
precondition(session.live && session.poll(now+0.1) == nil)
session.desired = script.display(at:1.416,gap:.clear).frame
let update = advance(&session)
precondition(update.body?[1] == 5)
session.desired = script.display(at:4,gap:.clear).frame
session.desired = first.blanked()
precondition(session.poll(now+0.02) == nil)
ack(&session,update)
let blank = advance(&session)
precondition(blank.body?.child(9)?.blobs[5] == [32])
ack(&session,blank,9)
let rebuild = advance(&session)
precondition(rebuild.body?[1] == 7)
ack(&session,rebuild)
precondition(session.acknowledged == session.desired && session.live)
precondition(session.log.last!.contains("OK (6)"))
let started = session
var recoveryPage = session
let kept = recoveryPage.acknowledged
recoveryPage.refreshPage()
let redraw = advance(&recoveryPage)
precondition(redraw.body?[1] == 7 && recoveryPage.inFlight?.frame == kept)
ack(&recoveryPage,redraw,11)
precondition(recoveryPage.live && recoveryPage.acknowledged == kept && recoveryPage.poll(now+0.1) == nil)
recoveryPage.refreshPage()
let redrawAgain = advance(&recoveryPage)
ack(&recoveryPage,redrawAgain)
precondition(recoveryPage.live && recoveryPage.acknowledged == kept)
print("PASS  A recovery refresh preserves an intentional blank and a rejected refresh keeps the display alive")
let flow = Script(lines:track.lines,settings:Settings())
let migrated = try JSONDecoder().decode(Settings.self,from:Data(#"{"columns":34,"rows":3,"position":"middle","marker":true,"preview":true,"gap":"brief","lead":0,"rate":1,"loop":false}"#.utf8))
precondition(migrated.reading.enabled && migrated.reading.count == 8 && migrated.columns == 34)
let eight = flow.display(at:7.5,gap:.clear).frame
precondition(eight.regions.map(\.brightness) == [1,1,4,3,3,3,3,3])
precondition(eight.regions[2].text == ">  Then the sky fills with light.")
precondition(eight.regions[0].text.contains("Give your eyes"))
precondition(eight.regions[7].text.contains("one side"))
precondition(eight.blanked().regions.allSatisfy { $0.text == " " })
precondition(flow.display(at:flow.end,gap:.hold).frame.text == " ")
precondition(flow.display(at:3.8,gap:.clear).frame.regions.allSatisfy { $0.brightness < 4 })
precondition(flow.display(at:3.8,gap:.brief).frame.regions[1].brightness == 4)
let firstEight = flow.display(at:0,gap:.clear).frame
precondition(firstEight.regions.allSatisfy { $0.text != " " })
for count in 6...8 {
    for focus in 2...4 {
        let reading = Reading(count:count,focus:focus,past:2,future:3)
        let script = Script(lines:track.lines,settings:Settings(scriptOptions:reading,marker:false))
        for (idx,line) in script.lines.enumerated() {
            let d = script.display(at:line.start,gap:.clear)
            precondition(d.current == idx && d.frame.regions.count == count)
            precondition(d.frame.regions.filter { $0.brightness == 4 }.count == 1)
            if idx >= 3 {
                precondition(d.frame.regions[focus-1].brightness == 4 && d.frame.regions[0].brightness == 2)
            }
            precondition(d.frame.y + d.frame.height * count <= 288)
        }
    }
}
let wraps = Script(lines:[.init(start:0,end:30,text:longText)],settings:Settings())
precondition(wraps.pages[0].count > 5)
for (i,p) in wraps.pages[0].enumerated() {
    let frame = wraps.display(at:p.start,gap:.clear).frame
    precondition(frame.regions[min(i,2)].text == ">  " + p.rows[0])
    precondition(Script.fitsScript(p.rows[0],columns:50))
}
var rollSession = G2Session(frame:eight)
for _ in 0..<8 { let tx = advance(&rollSession); ack(&rollSession,tx) }
let create = advance(&rollSession)
let payload = create.body!.blobs[3]!
precondition(create.body?.child(3)?[1] == 8)
var bytes = Array(payload.dropFirst(2))
for (index,row) in eight.regions.enumerated() {
    precondition(bytes.removeFirst() == 26)
    let length = Int(bytes.removeFirst())
    let box = Proto(Array(bytes.prefix(length)))!
    bytes.removeFirst(length)
    precondition(box[9] == index+1 && box[11] == (index == 0 ? 1 : 0))
    precondition(box[14] == row.brightness && box.blobs[12] == Bytes(row.text.utf8))
    precondition(box[2] == eight.y + index * 32 && box[4] == 32)
}
precondition(bytes == Proto.int(5,10_000))
ack(&rollSession,create)
for change in [firstEight,firstEight.blanked(),eight,first] {
    rollSession.desired = change
    let tx = advance(&rollSession)
    precondition(tx.body?[1] == 7 && tx.body?.child(7)?[1] == change.regions.count)
    var rx = Receiver()
    precondition(tx.frames(7,mtu:182).compactMap { rx.push($0) }.first?.payload == tx.payload)
    ack(&rollSession,tx)
    precondition(rollSession.acknowledged == change && rollSession.poll(now + 0.01) == nil)
}
print("PASS  Script view • 6–8 lines, brightness, all cue starts, anchoring, gaps, wrap timing, blank and BLE page transitions")
var beats = 0
for i in 0..<600 {
    if i % 74 == 0 { _ = session.linkSync(); _ = session.linkSync() }
    session.desired.regions[0].text = "Cue \(i)"
    var packet = advance(&session)
    if packet.body?[1] == 12 {
        beats += 1
        ack(&session,packet)
        packet = advance(&session)
    }
    precondition(packet.body?[1] == 5 && (1...255).contains(packet.magic))
    ack(&session,packet)
    precondition(session.live && session.acknowledged == session.desired && session.log.last!.contains("OK (8)"))
}
precondition(beats > 20)
session.close()
let shutdown = advance(&session)
precondition(shutdown.body?[1] == 9)
ack(&session,shutdown)
precondition(session.closed)
var broken = started
broken.desired.x += 1
var rebuildPacket = advance(&broken)
precondition(rebuildPacket.body?[1] == 12)
ack(&broken,rebuildPacket)
rebuildPacket = advance(&broken)
precondition(rebuildPacket.body?[1] == 7)
ack(&broken,rebuildPacket,7)
precondition(broken.failure != nil && !broken.live)
var lost = started
precondition(advance(&lost).body?[1] == 12)
now += 4.1
precondition(advance(&lost).body?[1] == 12)
now += 2.1
precondition(advance(&lost).body?[1] == 9)
precondition(lost.failure != nil)
var stale = G2Session(frame:first)
for _ in 0..<8 { let p = advance(&stale); ack(&stale,p) }
let rejected = advance(&stale)
ack(&stale,rejected,1)
for command in [9,2,0] {
    let p = advance(&stale)
    precondition(p.body?[1] == command)
    ack(&stale,p)
}
precondition(stale.live)
print("PASS  Simulated G2 • 600 text changes, \(beats) heartbeats, coalescing, retries, stale pages, timeouts and shutdown")

// Voice alignment operates on words and the original block order only.
var voiceSettings = Settings()
voiceSettings.speechMode = true
voiceSettings.reading.past = 0
voiceSettings.reading.future = 0
let spoken = Script(lines:track.lines,settings:voiceSettings)
let shadePage = Packet.page(3,spoken.display(cue:5,part:0).frame,name:"flow",create:true)
precondition(shadePage.body?.child(3)?.child(3)?.ints[14] == 0)
var reader = Follower(pages:spoken.pages)
var partialReader = Follower(pages:spoken.pages)
partialReader.hear("Look up tonight give your eyes a little time",start:0,end:3,isFinal:true)
partialReader.hear("At first a handful of stars a",start:3,end:4,isFinal:false)
precondition(partialReader.position.cue == 2)
partialReader.hear("At first a handful of stars appear th",start:3,end:5,isFinal:false)
precondition(partialReader.position.cue == 3)
var utterance = 0.0
for (cue,block) in spoken.pages.enumerated() {
    for (pi,page) in block.enumerated() {
        precondition(reader.position == ScriptPosition(cue:cue,part:pi), "wrong voice position before \(cue)")
        var transcript = ""
        for word in page.rows.joined(separator:" ").split(separator:" ") {
            transcript += " " + word
            reader.hear(transcript,start:utterance,end:utterance+1,isFinal:false)
            let old = reader.cursor
            reader.hear(transcript,start:utterance,end:utterance+1,isFinal:false)
            precondition(reader.cursor == old)
        }
        reader.hear(transcript,start:utterance,end:utterance+1,isFinal:true)
        utterance += 1
    }
}
precondition(reader.finished)
let staggered = Script(lines:[
    .init(start:80,end:84,text:"A little echo."),
    .init(start:3,end:4,text:"Echo in the room."),
    .init(start:3,end:4,text:"This is the next line."),
    .init(start:2,end:55,text:"A very unusual question.")
],settings:voiceSettings)
precondition(staggered.display(cue:0,part:0).frame.regions[0].text.contains("little echo"))
var followTest = Follower(pages:staggered.pages)
followTest.hear("That last meeting had a question.",start:0,end:1,isFinal:true)
precondition(followTest.position.cue == 0)
followTest.seek(.init())
followTest.hear("A little ech",start:0,end:1,isFinal:false)
precondition(followTest.position.cue == 0)
followTest.hear("A little echo",start:0,end:1,isFinal:false)
precondition(followTest.position.cue == 1)
followTest.hear("A little echo.",start:0,end:1,isFinal:true)
precondition(followTest.cursor == 3)
followTest.hear("Echo in the room",start:1,end:2,isFinal:true)
precondition(followTest.position.cue == 2)
followTest.hear("A very unusual question",start:20,end:21,isFinal:true)
precondition(followTest.finished)
followTest.seek(.init(cue:1))
precondition(!followTest.finished && followTest.position.cue == 1)
var longSpoken = voiceSettings
longSpoken.reading.columns = 28
let parts = Script(lines:[.init(start:20,end:21,text:"This is deliberately longer than the screen can accommodate in a single row.")],settings:longSpoken)
var wrappedVoice = Follower(pages:parts.pages)
wrappedVoice.hear(parts.pages[0][0].rows[0],start:0,end:900,isFinal:true)
precondition(wrappedVoice.position.part == 1 && !wrappedVoice.finished)
print("PASS  Speech • 28 cues, partial and repeated words, manual jumps, missing lines, wraps and out-of-order times")

let device = PreferredG2(group:"99",right:UUID(),left:nil)
precondition(device.matches(group:"99",right:device.right,left:nil,bothArms:false))
precondition(!device.matches(group:"99",right:UUID(),left:nil,bothArms:false))
precondition(!device.matches(group:"35",right:device.right,left:nil,bothArms:false))
precondition(!device.matches(group:"99",right:device.right,left:UUID(),bothArms:true))
let name = "G2Prompter.Test." + UUID().uuidString
let prefs = Preferences(UserDefaults(suiteName:name)!)
prefs.save(voiceSettings,"layoutV1")
prefs.save(device,"preferredG2")
prefs.defaults.set(false,forKey:"follow")
let restored = Preferences(UserDefaults(suiteName:name)!)
precondition(restored.layout == voiceSettings && restored.layout.reading.future == 0)
precondition(restored.read("preferredG2",as:PreferredG2.self) == device)
precondition(!restored.flag("follow",fallback:true))
prefs.defaults.removePersistentDomain(forName:name)
print("PASS  Darkest shading sent explicitly, saved settings restored, wrong display identifiers rejected")

// Battery pushes are per connection. Never invent a missing percentage.
do {
    var charge = G1Battery()
    for packet: [UInt8] in [[], [0xf5,0x0a], [0xf5,0x0f,255], [0xf5,0x0a,101], [0xf5,1,80], [0xf1,0x0a,80]] {
        charge.receive(Data(packet),fromLeft:true)
    }
    precondition(charge.line == nil)
    charge.receive(Data([0xf5,0x0f,0]),fromLeft:false)
    precondition(charge.line == "Case 0%")
    charge.receive(Data([0xf5,0x0a,100]),fromLeft:true)
    precondition(charge.line == "G1 100%   Case 0%")
    charge.receive(Data([0xf5,0x0a,100]),fromLeft:false)
    precondition(charge.glassesText == "100%")
    charge.receive(Data([0xf5,0x0a,99]),fromLeft:false)
    charge.receive(Data([0xf5,0x0f,100]),fromLeft:true)
    precondition(charge.line == "G1 L 100%  R 99%   Case 100%")
    print("PASS  G1 battery reports from either arm, missing values, invalid packets and case charge")
}

// G1 transport, bounds and display setup. No radio or local hardware needed.
do {
    precondition(G1Temple("Even G1_12_L_fixture")?.group == "12")
    precondition(G1Temple("G1_12_R_fixture")?.side == "R")
    precondition(G1Temple("G2_12_L_fixture") == nil && TempleID("G1_12_R_fixture") == nil)
    let body = String(repeating: "é界", count:85)
    let packets = G1Session.packets(body,seq:255,status:0x71,mtu:110)
    precondition(packets.count == 5 && packets.allSatisfy { $0.count <= 110 })
    precondition(packets.enumerated().allSatisfy { i, p in
        p.prefix(9) == Data([0x4e,255,5,UInt8(i),0x71,0,0,0,1])
    })
    precondition(packets.map { String(decoding:$0.dropFirst(9),as:UTF8.self) }.joined() == body)
    precondition(G1Session.packets(body+body,seq:0,status:0x71,mtu:244).isEmpty)
    var g = G1Session()
    func poll(_ time: Double, _ text: String = "first") -> G1Session.Write? {
        g.poll(time,text:text,gestures:true,mtu:185,leftReady:true,rightReady:true)
    }
    precondition(poll(0)!.left && !poll(0.05)!.left)
    precondition(poll(0.1) == nil)
    let first = poll(0.2)!
    precondition(first.left && first.data[4] == 0x71 && first.data.dropFirst(9) == Data([32]))
    precondition(!g.receive(Data([0x4e,0xc9]),left:false) && !g.canEnableMic)
    precondition(poll(0.9) == nil)
    let retry = poll(1.8)!
    precondition(retry.left && retry.data[1] != first.data[1])
    precondition(g.receive(Data([0x4e,0xc9]),left:true))
    let second = poll(1.9,"latest")!
    precondition(!second.left && second.data == retry.data)
    precondition(!g.receive(Data([0x4e,0xc9,first.data[1],1,0]),left:false))
    precondition(g.receive(Data([0x4e,0xc9,second.data[1],1,0]),left:false))
    precondition(!g.live && !g.canEnableMic && poll(2,"latest") == nil)
    for side in [true,false] {
        let pin = poll(2.05,"latest")!
        precondition(pin.left == side && pin.data[4] == 0x51)
        precondition(String(decoding:pin.data.dropFirst(9),as:UTF8.self) == "latest")
        precondition(g.receive(Data([0x4e,0xc9]),left:side))
    }
    precondition(g.canEnableMic && poll(2.2,"latest") == nil)
    precondition(!g.doubleTap(at:2.25)) // echo while switching surfaces
    let redraw = g.poll(2.6,text:"latest",gestures:true,mtu:185,leftReady:true,rightReady:true,micActive:true)!
    precondition(redraw.left && redraw.data[4] == 0x51 && redraw.data.dropFirst(9) == Data("latest".utf8))
    precondition(g.canEnableMic && g.receive(Data([0x4e,0xc9]),left:true))
    precondition(poll(2.7,"latest") == nil) // no second right write
    precondition(poll(9,"latest")!.data.first == 0x25 && !poll(9,"latest")!.left)
    precondition(g.poll(9.1,text:"latest",gestures:true,mtu:185,leftReady:true,rightReady:true,micActive:true) == nil)
    let keep = poll(9.2,"latest")!
    precondition(keep.left && keep.data[4] == 0x51)
    g.singleTap(at:9.3)
    precondition(!g.takeSingleTap(at:9.45))
    precondition(g.doubleTap(at:9.5) && !g.doubleTap(at:9.6))
    precondition(!g.takeSingleTap(at:9.8))
    precondition(!g.receive(Data([0x4e,0xc9]),left:true))
    precondition(poll(9.65," ") == nil)
    let blank = poll(9.8," ")!
    precondition(blank.left && blank.data[4] == 0x71 && blank.data.dropFirst(9) == Data([32]))
    precondition(g.receive(Data([0x4e,0xc9]),left:true))
    let lost = poll(9.85," ")!
    precondition(!lost.left && lost.data == blank.data)
    precondition(!g.doubleTap(at:10.2)) // late close while right ACK is missing
    func both(_ time: Double, _ text: String, _ mode: UInt8) {
        for left in [true,false] {
            let write = poll(time,text)!
            precondition(write.left == left && write.data[4] == mode)
            precondition(write.data.dropFirst(9) == Data((mode == 0x71 ? " " : text).utf8))
            precondition(g.receive(Data([0x4e,0xc9]),left:left))
        }
    }
    both(10.45," ",0x71)
    precondition(g.live && !g.canEnableMic)
    both(10.60," ",0x51)
    let repeatBlank = poll(11.15," ")!
    precondition(repeatBlank.left && repeatBlank.data[4] == 0x51 && repeatBlank.data.dropFirst(9) == Data([32]))
    // A lost optional left reply must never disconnect or revive an old page.
    precondition(poll(12.6," ") == nil && g.failure == nil && g.canEnableMic)
    precondition(g.doubleTap(at:12.7))
    both(13,"old",0x71)
    both(13.15,"current",0x51)
    both(13.45,"newer",0x51)
    precondition(poll(13.8,"newer") == nil)
    print("PASS  G1 blank primer, echo suppression, right ACK loss and one left redraw with the latest frame")

    g.singleTap(at:13.9)
    g.reopen(at:14,holding:true)
    precondition(!g.takeSingleTap(at:14.3) && !g.doubleTap(at:14.4))
    precondition(poll(15,"newer") == nil)
    // No release event. Both arms still recover with the current cue.
    both(16.02,"newer",0x71)
    both(16.2,"newest",0x51)
    precondition(g.live && g.canEnableMic)
    print("PASS  G1 Even AI hold cancels a pending tap and recovers if the release event is lost")
}

// Plain G1 pages stay full width through setup, refresh and gesture changes.
do {
    var g = G1Session(readyAt:2.5)
    func send(_ t: Double, _ text: String = "cue", gestures: Bool = false) -> G1Session.Write? {
        g.poll(t,text:text,gestures:gestures,mtu:185,leftReady:true,rightReady:true)
    }
    let ack = Data([0x4e,0xc9])
    precondition(send(2.4) == nil)
    precondition(send(2.5)!.left && !send(2.6)!.left)
    for t in [2.8,4.3,5.8] {
        let missed = send(t)!
        precondition(missed.left && missed.data[4] == 0x71)
    }
    precondition(send(7.3) == nil && g.failure == nil && !g.live && !g.canEnableMic)
    precondition(send(9.2) == nil)
    precondition(send(9.4)!.left && !send(9.5)!.left)
    let left = send(9.7,"current")!
    precondition(left.left && left.data[4] == 0x71 && left.data.dropFirst(9) == Data("current".utf8))
    precondition(g.receive(ack,left:true))
    let right = send(9.8,"current")!
    precondition(!right.left && right.data == left.data)
    precondition(!g.receive(Data([0x4e,0xc9,0,1,0]),left:false))
    precondition(g.receive(ack,left:false) && g.canEnableMic)
    precondition(send(14.1,"current") == nil)
    func both(_ t: Double, _ gestures: Bool, _ status: UInt8) {
        for side in [true,false] {
            let packet = send(t,"current",gestures:gestures)!
            precondition(packet.left == side && packet.data[4] == status)
            precondition(g.receive(ack,left:side))
        }
    }
    both(14.2,true,0x71)
    both(14.4,true,0x51)
    both(14.5,false,0x71)
    precondition(send(15.1,"current") == nil && !g.doubleTap(at:15.2))
    g.reopen(at:15.3)
    both(15.6,false,0x71)
    for side in [true,false] {
        let beat = send(17.6,"current")!
        precondition(beat.left == side && beat.data.first == 0x25)
    }
    // Ordinary post-startup faults still trigger normal recovery.
    for t in [18.0,19.5,21.0] {
        let lost = send(t,"next")!
        precondition(lost.left && lost.data.first == 0x4e)
    }
    precondition(send(22.5,"next") == nil && g.failure != nil)
    print("PASS  G1 plain mode retries waking lenses, ignores stale replies and cancels manual redraws")
}
