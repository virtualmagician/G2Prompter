import Foundation
import CoreBluetooth
import AVFoundation
import LC3

// Test-only stand-ins. The Swift declarations in this target shadow the
// framework's classes. No Bluetooth manager, radio or microphone is opened.
protocol CBCentralManagerDelegate: AnyObject {
    func centralManagerDidUpdateState(_ central: CBCentralManager)
}
protocol CBPeripheralDelegate: AnyObject {
    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral)
}
@MainActor final class CBCentralManager {
    static var current: CBCentralManager!
    var state: CBManagerState = .poweredOn
    var isScanning = false
    var known: [CBPeripheral] = []
    var requests = [UUID]()
    var existing = [CBPeripheral]()
    func retrieveConnectedPeripherals(withServices: [CBUUID]) -> [CBPeripheral] { existing }
    init(delegate: Glasses, queue: DispatchQueue, options: [String:Any]) { Self.current = self }
    func scanForPeripherals(withServices: [CBUUID]?, options: [String:Any]) { isScanning = true }
    func stopScan() { isScanning = false }
    func connect(_ p: CBPeripheral, options: [String:Any]?) { requests.append(p.identifier) }
    func retrievePeripherals(withIdentifiers ids: [UUID]) -> [CBPeripheral] {
        known.filter { ids.contains($0.identifier) }
    }
    func cancelPeripheralConnection(_ p: CBPeripheral) { p.state = .disconnected }
}
final class CBCharacteristic {
    let uuid: CBUUID
    var value: Data?
    var isNotifying = false
    let properties: CBCharacteristicProperties = [.writeWithoutResponse]
    init(_ suffix: String) { uuid = CBUUID(string:suffix.count == 4 ? "00002760-08C2-11E1-9073-0E8AC72E"+suffix : suffix) }
}
final class CBService {
    let uuid: CBUUID
    let characteristics: [CBCharacteristic]?
    init(g1: Bool = false) {
        uuid = CBUUID(string:g1 ? "6E400001-B5A3-F393-E0A9-E50E24DCCA9E" : "00002760-08C2-11E1-9073-0E8AC72E0000")
        characteristics = (g1 ? ["6E400002-B5A3-F393-E0A9-E50E24DCCA9E","6E400003-B5A3-F393-E0A9-E50E24DCCA9E"] :
                             ["5401","5402","6402"]).map(CBCharacteristic.init)
    }
}
@MainActor final class CBPeripheral {
    let identifier = UUID()
    var name: String?
    weak var delegate: Glasses?
    var state: CBPeripheralState = .connected
    var canSendWriteWithoutResponse = true
    var services: [CBService]? = [CBService()]
    var stream: CBCharacteristic { services![0].characteristics![2] }
    var rx: CBCharacteristic { services![0].characteristics![1] }
    var uart = [Data]()
    var unansweredPages = 0
    var audioSequence: UInt8 = 0
    var g1Text: [Data] { uart.filter { $0.first == 0x4e } }
    var g1Controls: [UInt8] { uart.filter { $0.first == 0x0e }.map { $0[1] } }
    func notify(_ bytes: Data) {
        rx.value = bytes
        delegate?.peripheral(self,didUpdateValueFor:rx,error:nil)
    }
    func g1Audio(_ data: Data) {
        let packet = Data([0xf1,audioSequence]) + data
        audioSequence &+= 1
        notify(packet)
    }
    var writes = [Packet]()
    var commands: [Int] { writes.filter { $0.sid == 0xe0 }.map { $0.body![1] } }
    var controls: [Int] { writes.compactMap { $0.sid == 0xe0 ? $0.body?.child(18)?[1] : nil } }
    private var parser = Receiver()
    init(_ side: String) { name = "Even G2_19_" + side + "_fixture" }
    func discoverServices(_ ids: [CBUUID]?) {}
    func discoverCharacteristics(_ ids: [CBUUID], for service: CBService) {}
    func maximumWriteValueLength(for type: CBCharacteristicWriteType) -> Int { 184 }
    func writeValue(_ bytes: Data, for c: CBCharacteristic, type: CBCharacteristicWriteType) {
        if name?.hasPrefix("G1_") == true {
            precondition(c === services![0].characteristics![0] && rx.isNotifying)
            precondition([0x4d,0x4e,0x25,0x18,0x0e].contains(bytes.first!))
            uart.append(bytes)
            let response: Data
            switch bytes[0] {
            case 0x4e:
                if unansweredPages > 0 { unansweredPages -= 1; return }
                response = Data([0x4e,bytes[3]+1 == bytes[2] ? 0xc9 : 0xcb,bytes[1],bytes[2],bytes[3]])
            case 0x0e: response = Data([0x0e,0xc9,bytes[1]])
            default: response = Data([bytes[0],0xc9])
            }
            Task { @MainActor in self.notify(response) }
            return
        }
        guard let p = parser.push(bytes) else { return }
        writes.append(p)
        let cmd = p.body![1]
        if p.sid == 0xe0 && cmd == 15 { return }
        let reply = p.sid == 0xe0 && cmd != 12 ? cmd+1 : cmd
        let packet = Packet(sid:p.sid,flag:0,payload:Proto.int(1,reply)+Proto.int(2,p.magic))
        Task { @MainActor in
            self.rx.value = packet.frames(0,mtu:184)[0]
            self.delegate?.peripheral(self,didUpdateValueFor:self.rx,error:nil)
        }
    }
    func setNotifyValue(_ on: Bool, for c: CBCharacteristic) {
        c.isNotifying = on
        delegate?.peripheral(self,didUpdateNotificationStateFor:c,error:nil)
    }
    func silentAudio() { audio(Data(repeating:0,count:200)) }
    func gesture(_ action: Int) {
        let event = Proto.nested(3, Proto.int(1,action))
        let message = Packet(sid:0xe0,flag:1,payload:Proto.int(1,2) + Proto.nested(13,event))
        rx.value = message.frames(0,mtu:184).first
        delegate?.peripheral(self,didUpdateValueFor:rx,error:nil)
    }
    func audio(_ data: Data) {
        precondition(stream.isNotifying && state == .connected)
        stream.value = data
        delegate?.peripheral(self,didUpdateValueFor:stream,error:nil)
    }
}

@main struct MicLink {
    // Send a synthetic reading through the real LC3 decoder and the
    // recognizer after recovery. A level meter alone cannot prove timing.
    @MainActor static func readInto(_ arm: CBPeripheral, g1: Bool = false) async throws {
        let input = try AVAudioFile(forReading:URL(fileURLWithPath:CommandLine.arguments[1]),
                                    commonFormat:.pcmFormatInt16,interleaved:false)
        precondition(input.processingFormat.sampleRate == 16_000)
        let buffer = AVAudioPCMBuffer(pcmFormat:input.processingFormat,frameCapacity:AVAudioFrameCount(input.length))!
        try input.read(into:buffer)
        let storage = UnsafeMutableRawPointer.allocate(byteCount:Int(lc3_encoder_size(10_000,16_000)),alignment:16)
        defer { storage.deallocate() }
        let encoder = lc3_setup_encoder(10_000,16_000,0,storage)!
        let samples = Array(UnsafeBufferPointer(start:buffer.int16ChannelData![0],count:Int(buffer.frameLength))) +
            [Int16](repeating:0,count:32_000)
        let count = g1 ? 1600 : 800
        let size = g1 ? 20 : 40
        for offset in stride(from:0,through:samples.count-count,by:count) {
            var packet = Data()
            for pos in stride(from:offset,to:offset+count,by:160) {
                var encoded = [UInt8](repeating:0,count:size)
                let status = samples.withUnsafeBufferPointer {
                    lc3_encode(encoder,LC3_PCM_FORMAT_S16,$0.baseAddress!+pos,1,Int32(size),&encoded)
                }
                precondition(status == 0)
                packet.append(contentsOf:encoded)
            }
            if g1 { arm.g1Audio(packet) } else { arm.audio(packet) }
            try await Task.sleep(for:.milliseconds(g1 ? 90 : 45))
        }
    }

    @MainActor static func main() async throws {
        let player = Player()
        player.glasses.selectG1(false)
        player.blank = false
        player.load(URL(fileURLWithPath:"Resources/Night Sky.srt"))
        player.settings.speechMode = true
        player.voice.language = "en_US"
        player.voice.input = "glasses"
        player.jump(8)
        let g = player.glasses
        g.bothArms = true
        g.automatic = true
        g.gestures = true
        g.scan()
        let manager = CBCentralManager.current!
        let left = CBPeripheral("L"), right = CBPeripheral("R")
        manager.known = [left,right]
        @MainActor func wait(_ seconds: Double = 4, _ ready: () -> Bool) async throws {
            let limit = ProcessInfo.processInfo.systemUptime+seconds
            while !ready() {
                if ProcessInfo.processInfo.systemUptime > limit {
                    fatalError("Timed out • \(g.detail), \(g.micStatus), \(player.voice.status), \(player.voice.failure ?? "") • \(g.diagnostics.suffix(14))")
                }
                try await Task.sleep(for:.milliseconds(40))
            }
        }
        @MainActor func discover(_ p: CBPeripheral) {
            p.state = .connected
            p.services = [CBService()]
            g.peripheral(p,didDiscoverServices:nil)
            g.peripheral(p,didDiscoverCharacteristicsFor:p.services![0],error:nil)
        }
        @MainActor func link() async throws {
            g.centralManagerDidUpdateState(manager)
            for p in manager.known { g.centralManager(manager,didDiscover:p,advertisementData:[:],rssi:-51) }
            if g.state == .scanning { g.connect("19") }
            g.centralManager(manager,didConnect:right)
            g.centralManager(manager,didConnect:left)
            discover(left)
            discover(right)
            try await wait { g.state == .live }
        }
        try await link()
        player.toggle()
        try await wait(12) { right.controls.last == 1 }
        precondition(g.leftSetupReplies == 7)
        precondition(left.writes.prefix(7).map(\.magic) == [12,14,15,16,17,18,19])
        left.silentAudio()
        precondition(player.voice.listening && player.playing)
        let controls = right.controls
        for _ in 0..<34 {
            try await Task.sleep(for:.milliseconds(50))
            left.silentAudio()
        }
        precondition(right.controls == controls)
        let before = player.view.frame
        try await wait { player.voice.status == "Recovering G2 mic…" }
        try await wait { right.controls.suffix(3) == [1,0,1] }
        precondition(right.commands.contains(7) && player.view.frame == before && !player.blank)
        left.silentAudio()
        precondition(player.voice.listening && player.pageIndex == 8)
        print("PASS  Silent packets, stream stall, mic cycle and same-frame recovery")

        left.state = .disconnected
        let count = manager.requests.count
        g.centralManager(manager,didDisconnectPeripheral:left,error:nil)
        try await wait { manager.requests.count > count }
        precondition(manager.requests.last == left.identifier && !manager.isScanning && g.connected)
        g.centralManager(manager,didConnect:left)
        discover(left)
        try await wait(6) { g.leftSetupReplies == 7 }
        precondition(left.writes.filter { $0.body?[1] != 14 }.count == 14)
        print("PASS  Independent left startup on first link and reconnect")
        try await Task.sleep(for:.seconds(14))
        precondition(player.playing && !player.voice.listening && g.connected && player.view.frame == before)
        try await wait { left.stream.isNotifying && right.controls.last == 1 }
        left.silentAudio()
        precondition(player.voice.listening && player.playing && player.pageIndex == 8)
        print("PASS  Remembered left arm, 14-second interruption and automatic listening at the same cue")
        try await readInto(left)
        try await wait { player.pageIndex >= 9 }
        let advanced = player.pageIndex
        print("PASS  Synthetic LC3 speech moved the script from cue 9 to cue \(advanced+1) after recovery")

        g.centralManager(manager,didDisconnectPeripheral:right,error:nil)
        precondition(player.playing && !player.voice.listening)
        try await wait { g.autoScan }
        try await link()
        try await wait { right.controls.last == 1 && left.stream.isNotifying && g.micStatus == "Waiting for audio" }
        left.silentAudio()
        precondition(player.voice.listening && player.pageIndex == advanced)
        g.centralManager(manager,didDisconnectPeripheral:right,error:nil)
        player.toggle()
        try await wait { g.autoScan }
        let sent = right.controls.count
        try await link()
        try await Task.sleep(for:.milliseconds(400))
        precondition(!player.playing && !player.voice.listening && right.controls.count == sent)
        player.toggle()
        try await wait { right.controls.count > sent }
        left.silentAudio()
        g.disconnect()
        precondition(!player.playing && !player.voice.listening && right.controls.last == 0)
        print("PASS  Full Bluetooth reconnect resumes speech, Pause and Disconnect prevent automatic mic restart")
        try await wait { g.state == .idle }
        let savedG2 = g.preferred
        let layout = player.settings
        g.bothArms = false
        g.selectG1(true)
        g.gestures = true
        precondition(player.voice.inputLabel == "Even G1 glasses")
        player.jump(8)
        precondition(g.requiresBoth && player.lensFrame.regions.count == 5 && player.settings == layout)
        precondition(player.lensFrame.regions[2].text.hasPrefix(">"))
        let l = CBPeripheral("L"), r = CBPeripheral("R")
        l.name = "G1_19_L_fixture"
        r.name = "G1_19_R_fixture"
        manager.known = [right,left,l,r]
        manager.existing = [left,right,r]
        g.scan()
        precondition(g.groups["19"]?.ready(true) == false && g.groups["19"]?.right.first === r)
        g.centralManager(manager,didDiscover:l,advertisementData:[:],rssi:-45)
        g.connect("19")
        @MainActor func openG1() async throws {
            for arm in [l,r] {
                arm.state = .connected
                arm.services = [CBService(g1:true)]
                g.centralManager(manager,didConnect:arm)
                g.peripheral(arm,didDiscoverServices:nil)
                g.peripheral(arm,didDiscoverCharacteristicsFor:arm.services![0],error:nil)
            }
            try await wait(13) { g.connected }
            precondition(g.preferred?.left == l.identifier && g.preferred?.right == r.identifier)
        }
        // Both arms are linked, but the right display stays asleep in the case.
        let initialRequests = manager.requests.count
        r.unansweredPages = 3
        try await openG1()
        precondition(manager.requests.count == initialRequests)
        precondition(r.uart.filter { $0.first == 0x4d }.count == 2)
        precondition(r.g1Controls.isEmpty && l.g1Controls.isEmpty)
        print("PASS  G1 retries the first page after three missed replies without relinking or starting audio")
        precondition(l.uart == r.uart && l.uart.last?[4] == 0x51)
        precondition(l.uart.suffix(2).first?.dropFirst(9) == Data([32]))
        let firstLinks = manager.requests.count
        player.settings.speechMode = false
        player.reset()
        player.jump(0)
        let firstLine = player.lensFrame.regions[0]
        l.notify(Data([0xf5,0x0a,81]))
        r.notify(Data([0xf5,0x0f,43]))
        let batteryLine = "G1 81%   Case 43%"
        precondition(player.lensFrame.regions[0] == firstLine && firstLine.text.hasPrefix(">  "))
        precondition(player.lensFrame.regions[4].text == batteryLine)
        precondition(!player.view.frame.text.contains(batteryLine), "Battery leaked onto the external prompter")
        try await wait {
            let body = Data(player.lensFrame.text.utf8)
            return l.g1Text.last?.dropFirst(9) == body && r.g1Text.last?.dropFirst(9) == body
        }
        l.notify(Data([0xf5,1]))
        try await wait { player.playing }
        precondition(!player.lensFrame.text.contains(batteryLine))
        r.notify(Data([0xf5,1]))
        try await wait { !player.playing }
        precondition(player.pageIndex == 0 && player.time > 0 && g.connected)
        let paused = player.time
        let page = player.lensFrame.text
        precondition(page.contains(batteryLine))
        // Some G1 taps arrive on both links and can be preceded by F5 01.
        r.notify(Data([0xf5,1]))
        l.notify(Data([0xf5,0]))
        r.notify(Data([0xf5,0]))
        try await wait { player.blank && r.g1Text.last?[4] == 0x51 && r.g1Text.last?.dropFirst(9) == Data([32]) }
        r.notify(Data([0xf5,0])) // firmware echo from the pin
        try await wait { l.g1Text.suffix(3).map { $0[4] } == [0x71,0x51,0x51] }
        precondition(player.blank && !player.playing && player.time == paused && g.connected)
        precondition(l.uart.suffix(3).allSatisfy { $0.dropFirst(9) == Data([32]) })
        precondition(r.uart.suffix(2).map { $0[4] } == [0x71,0x51])
        let leftCount = l.uart.count
        g.refreshG1Display()
        try await wait { l.uart.count >= leftCount+3 }
        precondition(l.uart.dropFirst(leftCount).allSatisfy { $0.dropFirst(9) == Data([32]) })
        precondition(player.blank && g.connected && !player.playing)
        r.notify(Data([0xf5,0x0a,81]))
        precondition(player.lensFrame.text == " ")
        r.notify(Data([0xf5,0]))
        try await wait { !player.blank && r.g1Text.last?[4] == 0x51 && r.g1Text.last?.dropFirst(9) == Data(page.utf8) }
        precondition(manager.requests.count == firstLinks && !player.playing && g.connected)
        precondition(!r.uart.contains(Data([0x18])) && !l.uart.contains(Data([0x18])))
        print("PASS  G1 both temples play/pause. Double tap and manual refresh keep blank text hidden until restore")
        try await Task.sleep(for:.milliseconds(400))
        l.notify(Data([0xf5,1]))
        r.notify(Data([0xf5,0x17]))
        try await Task.sleep(for:.milliseconds(380))
        precondition(!player.playing && !player.blank && r.g1Controls.isEmpty)
        let beforeRelease = l.uart.count
        r.notify(Data([0xf5,0x18]))
        try await wait { l.uart.count >= beforeRelease+3 && l.uart.last?.dropFirst(9) == Data(page.utf8) }
        precondition(!player.playing && !player.blank && player.time == paused && g.connected)
        precondition(r.g1Controls.isEmpty && manager.requests.count == firstLinks)
        precondition((l.uart+r.uart).filter { $0.first == 0x4e }.allSatisfy { packet in
            packet[4] == 0x51 || (packet[4] == 0x71 && packet.dropFirst(9) == Data([32]))
        })
        print("PASS  G1 hold and release redraw the paused script without entering Even AI or requesting audio")
        player.settings.speechMode = true
        player.jump(8)
        precondition(player.lensFrame.regions[0].text == batteryLine && player.lensFrame.regions[2].text.hasPrefix(">  "))
        try await Task.sleep(for:.milliseconds(420))
        r.notify(Data([0xf5,1]))
        try await wait(12) { r.g1Controls.last == 1 }
        precondition(!player.voice.listening && l.g1Controls.isEmpty)
        let silence = Data(repeating:0,count:200)
        l.g1Audio(silence)
        r.notify(Data([0xf1,0,1]))
        precondition(!player.voice.listening)
        r.audioSequence = 255
        r.g1Audio(silence)
        r.g1Audio(silence)
        precondition(player.voice.status == "Listening · G1")
        r.notify(Data([0xf5,0x0a,79]))
        precondition(g.g1Battery.right == 79 && !player.lensFrame.text.contains("Case 43%"))
        print("PASS  G1 battery appears during timed and speech pauses without moving the reading line or revealing a blank page")
        try await wait(6) { r.g1Controls.suffix(3) == [1,0,1] }
        r.g1Audio(silence)
        precondition(player.voice.listening && player.pageIndex == 8)
        g.centralManager(manager,didDisconnectPeripheral:l,error:nil)
        precondition(!player.voice.listening && player.playing && r.g1Controls.last == 0)
        try await wait(6) { manager.requests.count > firstLinks }
        precondition(manager.requests.suffix(2) == [r.identifier,l.identifier])
        try await openG1()
        precondition(g.g1Battery.line == nil)
        try await wait { r.g1Controls.last == 1 }
        try await readInto(r,g1:true)
        try await wait { player.pageIndex >= 9 }
        print("PASS  G1 recovered from a packet stall and arm loss, then 20-byte LC3 speech advanced the cue")
        let links = manager.requests.count
        let micCommands = r.g1Controls
        let position = player.pageIndex
        r.g1Audio(silence)
        r.notify(Data([0xf5,0]))
        try await wait { player.blank && r.g1Text.last?[4] == 0x51 && r.g1Text.last?.dropFirst(9) == Data([32]) }
        precondition(player.playing && player.voice.listening && g.connected)
        r.g1Audio(silence)
        try await Task.sleep(for:.milliseconds(450))
        r.g1Audio(silence)
        let beforeRestore = r.uart.count
        l.notify(Data([0xf5,0]))
        try await wait {
            guard !player.blank, r.uart.count > beforeRestore, let packet = r.uart.last,
                  packet.first == 0x4e, packet[4] == 0x51 else { return false }
            return packet.dropFirst(9) != Data([32])
        }
        precondition(player.playing && player.voice.listening && player.pageIndex == position)
        r.g1Audio(silence)
        let visible = r.uart.last!.dropFirst(9)
        let leftBeforeRepeat = l.uart.count
        try await wait { l.uart.count > leftBeforeRepeat && l.uart.last?.dropFirst(9) == visible }
        r.g1Audio(silence)
        precondition(manager.requests.count == links && micCommands == r.g1Controls && player.voice.listening)
        l.notify(Data([0xf5,1]))
        try await wait { !player.playing && r.g1Controls.last == 0 }
        precondition(player.pageIndex == position && g.connected)
        print("PASS  G1 speech keeps listening through blank/restore, then pauses from the other temple without skipping")
        g.gestures = false
        l.notify(Data([0xf5,0x0a,62]))
        try await wait { player.lensFrame.regions[0].text == "G1 62%" && r.g1Text.last?.dropFirst(9) == Data(player.lensFrame.text.utf8) }
        g.disconnect()
        try await wait { g.state == .idle }
        precondition(!player.playing && !player.voice.listening && r.g1Controls.last == 0)
        precondition(l.uart.last == Data([0x18]) && r.uart.last == Data([0x18]))
        precondition(g.g1Battery.line == nil && !player.lensFrame.text.contains("G1 62%"))
        print("PASS  G1 charge updates with gestures disabled and clears on disconnect and reconnect")
        g.automatic = false
        g.selectG1(false)
        precondition(player.voice.inputLabel == "Even G2 glasses")
        precondition(g.preferred == savedG2 && !g.bothArms && g.gestures && player.settings == layout)
        print("PASS  G1 exit stops the mic and restores the saved G2 identity on switch")
    }
}
