import CoreBluetooth
import Foundation
import Observation

@MainActor @Observable final class Glasses: NSObject, @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    enum State { case idle, scanning, connecting, opening, live, hidden, closing, failed }
    struct Pair: Identifiable {
        let id: String
        var left = [CBPeripheral]()
        var right = [CBPeripheral]()
        var available: [UUID: Bool] = [:]
        var signal: [UUID: Int] = [:]
        func ready(_ both: Bool) -> Bool {
            guard right.count == 1, let r = right.first, available[r.identifier] != false else { return false }
            if !both { return true }
            return left.count == 1 && left.first.map { available[$0.identifier] != false } == true
        }
        func status(_ arms: [CBPeripheral]) -> String {
            guard let p = arms.first else { return "unseen" }
            if arms.count > 1 { return "ambiguous" }
            if available[p.identifier] == false { return "unavailable" }
            if let db = signal[p.identifier], db < 0 { return "\(db) dBm" }
            return "seen"
        }
        var summary: String { "Right  " + status(right) + "      Left  " + status(left) }
    }
    private let prefs = Preferences()
    private(set) var preferred: PreferredG2? = Preferences().read("preferredG2")
    var bothArms = Preferences().flag("bothArms",fallback:true) {
        didSet { prefs.defaults.set(bothArms,forKey:"bothArms") }
    }
    var automatic = Preferences().flag("autoConnect",fallback:true) {
        didSet {
            prefs.defaults.set(automatic,forKey:"autoConnect")
            if !automatic {
                retry?.cancel()
                if autoScan { disconnect() }
                else if !connected { cancelListening() }
            } else if !busy { startAutomatic() }
        }
    }
    private(set) var autoScan = false
    @ObservationIgnored private var retry: Task<Void,Never>?
    @ObservationIgnored private var delay = 2
    @ObservationIgnored private var suspended = false

    func startAutomatic() {
        guard automatic, !suspended, !busy, let preferred,
              !bothArms || preferred.left != nil else { return }
        scan(automatic:true)
    }

    private var willReconnect: Bool {
        automatic && preferred != nil && (!bothArms || preferred?.left != nil) &&
            !suspended && onRelease == nil && central?.state != .unauthorized &&
            central?.state != .unsupported
    }

    private func retryIfNeeded() {
        guard willReconnect else { return }
        let wait = delay
        delay = min(30,delay*2)
        retry?.cancel()
        retry = Task { [weak self] in
            try? await Task.sleep(for:.seconds(wait))
            guard !Task.isCancelled else { return }
            self?.startAutomatic()
        }
    }
    private(set) var rightStatus = "—"
    private(set) var leftStatus = "—"
    private(set) var elapsed = 0
    @ObservationIgnored private var started = 0.0
    @ObservationIgnored private var events: [String] = []
    @ObservationIgnored private var previousLog: [String] = []
    private func note(_ text: String) {
        events.append(text)
        if events.count > 35 { events.removeFirst() }
        diagnostics = events + previousLog
    }
    private func reason(_ error: Error?) -> String {
        guard let e = error as NSError? else { return "" }
        return " \(e.localizedDescription) (\(e.domain) \(e.code))"
    }
    private(set) var state = State.idle
    private(set) var detail = "Preview only"
    private(set) var groups: [String:Pair] = [:]
    private(set) var group = ""
    private(set) var diagnostics: [String] = []
    var gestures = Preferences().flag("gestures") {
        didSet { prefs.defaults.set(gestures,forKey:"gestures") }
    }
    var connected: Bool { state == .live || state == .hidden }
    var busy: Bool { connected || [.connecting,.opening,.closing].contains(state) }
    var onGesture: ((Int) -> Void)?
    var onRelease: (() -> Void)?
    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var left: CBPeripheral?
    @ObservationIgnored private var right: CBPeripheral?
    @ObservationIgnored private var tx: CBCharacteristic?
    @ObservationIgnored private var rx: CBCharacteristic?
    @ObservationIgnored private var leftTx: CBCharacteristic?
    @ObservationIgnored private var leftRx: CBCharacteristic?
    @ObservationIgnored private var leftSequence: UInt8 = 0x40
    @ObservationIgnored private var nextLeftSync = Double.infinity
    @ObservationIgnored private var nextRightSync = Double.infinity
    @ObservationIgnored private var leftReader = Receiver()
    @ObservationIgnored private var leftSetup: TempleSetup?
    @ObservationIgnored private var leftLinkedAt = 0.0
    private(set) var leftSetupReplies = 0
    private(set) var leftReplies = 0
    private(set) var rightReplies = 0
    @ObservationIgnored private var session: G2Session?
    @ObservationIgnored private var reader = Receiver()
    @ObservationIgnored private var outbox: [Data] = []
    @ObservationIgnored private var sequence: UInt8 = 0x40
    @ObservationIgnored private var latest = LensFrame(x:18,y:12,text:" ")
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var deadline = Double.infinity
    @ObservationIgnored private var lastEvent = -Double.infinity
    @ObservationIgnored private var activity: NSObjectProtocol?
    private static let stream = CBUUID(string:"00002760-08C2-11E1-9073-0E8AC72E6402")
    @ObservationIgnored private var streamR: CBCharacteristic?
    @ObservationIgnored private var streamL: CBCharacteristic?
    @ObservationIgnored private var audioSink: (([Int16]) -> Void)?
    @ObservationIgnored private var decoder: G2Audio?
    @ObservationIgnored private var mic = MicRecovery()
    @ObservationIgnored private var armSearch = false
    @ObservationIgnored private var leftDeadline = Double.infinity
    @ObservationIgnored private var retryLeftAt = 0.0
    @ObservationIgnored private var nextDirectAttempt = 0.0
    @ObservationIgnored private var nextSubscribe = 0.0
    @ObservationIgnored private var micEnabled = false
    @ObservationIgnored private var stopPending = false
    @ObservationIgnored var onMicWaiting: ((String) -> Void)?
    private(set) var micStatus = "Off"
    @ObservationIgnored var onMicLost: (() -> Void)?
    private static let write = CBUUID(string:"00002760-08C2-11E1-9073-0E8AC72E5401")
    private static let notify = CBUUID(string:"00002760-08C2-11E1-9073-0E8AC72E5402")
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    func recognitionRestarted() { note("G2 speech recognizer restarting") }

    func startMic(_ receive: @escaping ([Int16]) -> Void) -> Bool {
        guard state == .live, let d = G2Audio() else { return false }
        decoder = d
        audioSink = receive
        mic = MicRecovery()
        micStatus = "Requesting stream"
        nextSubscribe = 0
        subscribe(now)
        return true
    }

    private func subscribe(_ t: Double) {
        guard t >= nextSubscribe else { return }
        nextSubscribe = t + 1.5
        if let streamR, !streamR.isNotifying { right?.setNotifyValue(true,for:streamR) }
        if let streamL, !streamL.isNotifying { left?.setNotifyValue(true,for:streamL) }
    }

    func stopMic() {
        guard audioSink != nil || micEnabled else { return }
        audioSink = nil
        decoder = nil
        mic = MicRecovery()
        micStatus = "Off"
        if armSearch { central?.stopScan(); armSearch = false; leftStatus = "Released" }
        if leftDeadline.isFinite, let left {
            clearMicArm(now)
            central?.cancelPeripheralConnection(left)
        }
        stopPending = micEnabled
        if stopPending { pump() }
    }

    private func cancelListening() {
        guard audioSink != nil else { return }
        stopMic()
        onMicLost?()
    }

    private func connectMicArm(_ peripheral: CBPeripheral, central: CBCentralManager) {
        if armSearch { central.stopScan(); armSearch = false }
        left = peripheral
        leftDeadline = now + 8
        leftStatus = "Connecting mic"
        peripheral.delegate = self
        central.connect(peripheral,options:nil)
    }

    private func clearMicArm(_ t: Double) {
        left?.delegate = nil
        left = nil
        leftTx = nil
        leftRx = nil
        streamL = nil
        leftReader = Receiver()
        leftSetup = nil
        leftDeadline = .infinity
        retryLeftAt = t + 0.4
        leftStatus = "Released"
        checkStream(t,lost:"Left")
    }

    private func listenForLeft(_ t: Double) {
        guard let central, connected, audioSink != nil else { return }
        if let left {
            if t >= leftDeadline {
                clearMicArm(t)
                central.cancelPeripheralConnection(left)
                note("Mic arm setup timed out")
            }
            return
        }
        guard t >= retryLeftAt else { return }
        // A previously connected arm may be reachable without advertising
        // its local name. Only reconnect the ID belonging to this pair.
        if t >= nextDirectAttempt, let preferred, preferred.group == group,
           preferred.right == right?.identifier, let id = preferred.left {
            nextDirectAttempt = t + 12
            if let match = central.retrievePeripherals(withIdentifiers:[id]).first {
                note("Reconnecting remembered mic arm")
                connectMicArm(match,central:central)
                return
            }
        }
        guard !armSearch else { return }
        armSearch = true
        leftStatus = "Looking for mic"
        central.scanForPeripherals(withServices:nil,options:[CBCentralManagerScanOptionAllowDuplicatesKey:true])
    }

    private func checkStream(_ t: Double, lost side: String? = nil) {
        guard audioSink != nil, mic.expired(at:t,lost:side) else { return }
        decoder = G2Audio()
        nextSubscribe = 0
        micStatus = "Recovering audio"
        onMicWaiting?("Recovering G2 mic…")
        note("Mic stream interrupted • \(Int((t - (mic.lastPacket ?? t))*1000)) ms since last packet")
    }

    private func driveMicrophone(_ t: Double) {
        guard let right, let tx, session != nil else { return }
        let wanted = audioSink != nil && session?.live == true
        if wanted {
            checkStream(t)
            if mic.side == nil && session?.hidden == false {
                listenForLeft(t)
                subscribe(t)
            }
        }
        guard outbox.isEmpty, right.canSendWriteWithoutResponse else { return }
        let enabled: Bool
        if stopPending {
            stopPending = false
            enabled = false
        } else {
            guard wanted, leftSetup == nil, session?.hidden == false, session?.inFlight == nil,
                  let action = mic.poll(t,ready:streamR?.isNotifying == true || streamL?.isNotifying == true)
            else { return }
            enabled = action == .enable
            if !enabled {
                // A plain enable didn't restore packets. Renew the stream
                // subscriptions and redraw the same frame, never a blank.
                micStatus = "Recovering audio"
                onMicWaiting?("Recovering G2 mic…")
                note("Mic retry • renewing audio notifications")
                if let streamL, streamL.isNotifying { left?.setNotifyValue(false,for:streamL) }
                if let streamR, streamR.isNotifying { right.setNotifyValue(false,for:streamR) }
                nextSubscribe = t + 0.2
                decoder = G2Audio()
                if mic.failures <= 2 || left?.state == .connected { session?.refreshPage() }
            }
        }
        guard let packet = session?.audioControl(enabled:enabled),
              let frame = packet.frames(sequence,mtu:right.maximumWriteValueLength(for:.withoutResponse)).first else { return }
        sequence &+= 1
        micEnabled = enabled
        if enabled { micStatus = "Waiting for audio" }
        right.writeValue(frame,for:tx,type:.withoutResponse)
        note("G2 mic \(enabled ? "start" : "stop") #\(packet.magic)")
    }

    private func receiveAudio(_ bytes: Data, side: String) {
        guard let audioSink, micEnabled, mic.side == nil || mic.side == side,
              let samples = decoder?.decode(bytes) else { return }
        let t = now
        if mic.side == nil {
            if armSearch { central?.stopScan(); armSearch = false; leftStatus = "Not needed" }
            micStatus = side + " · streaming"
            let gap = mic.lastPacket.map { " • recovered after \(Int((t-$0)*1000)) ms" } ?? ""
            note("Mic stream " + side + " • \(bytes.count) bytes" + gap)
        }
        mic.received(side,at:t)
        audioSink(samples)
    }

    func render(_ frame: LensFrame) {
        latest = frame
        session?.desired = frame
        if connected { pump() }
    }

    func scan(automatic: Bool = false) {
        guard !busy else { return }
        if !automatic { cancelListening() }
        retry?.cancel()
        suspended = false
        autoScan = automatic
        central?.stopScan()
        state = .scanning
        detail = "Waiting for Bluetooth…"
        groups = [:]
        diagnostics = []
        events = []
        previousLog = []
        rightStatus = "—"
        leftStatus = "—"
        elapsed = 0
        note("G2 Prompter 0.8.2 • scan")
        if let central { centralManagerDidUpdateState(central) }
        else {
            central = CBCentralManager(delegate:self, queue:.main,
                options:[CBCentralManagerOptionShowPowerAlertKey:false])
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard busy || state == .scanning else { return }
        switch central.state {
        case .poweredOn:
            guard state == .scanning else { return }
            central.scanForPeripherals(withServices:nil, options:[CBCentralManagerScanOptionAllowDuplicatesKey:true])
            detail = autoScan ? "Looking for G2 " + (preferred?.group ?? "") + "…" : "Looking for G2 glasses…"
        case .unauthorized: release("Allow G2 Prompter in System Settings → Privacy & Security → Bluetooth.")
        case .poweredOff: release("Turn on Bluetooth, then scan again.")
        case .unsupported: release("Bluetooth LE is unavailable on this Mac.")
        case .unknown: break
        default: release("Bluetooth reset. Scan again.")
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData data: [String:Any], rssi RSSI: NSNumber) {
        guard state == .scanning || armSearch, let id = [data[CBAdvertisementDataLocalNameKey] as? String, peripheral.name]
            .compactMap({ $0.flatMap(TempleID.init) }).first else { return }
        if armSearch {
            guard id.group == group, id.side == "L", left == nil,
                  preferred?.left == nil || preferred?.left == peripheral.identifier,
                  (data[CBAdvertisementDataIsConnectable] as? NSNumber)?.boolValue != false else { return }
            connectMicArm(peripheral,central:central)
            return
        }
        var pair = groups[id.group] ?? Pair(id:id.group)
        let uid = peripheral.identifier
        let isNew = !(pair.left + pair.right).contains(where: { $0.identifier == uid })
        let available = (data[CBAdvertisementDataIsConnectable] as? NSNumber)?.boolValue
        let db = RSSI.intValue
        let changed = available != nil && pair.available[uid] != available
        if isNew {
            if id.side == "L" { pair.left.append(peripheral) } else { pair.right.append(peripheral) }
        }
        if isNew || changed {
            note("\(id.side) • \(db) dBm • connectable \(available.map { $0 ? "yes" : "no" } ?? "unknown")")
        }
        guard isNew || changed || abs((pair.signal[uid] ?? 0) - db) > 4 else { return }
        if let available { pair.available[uid] = available }
        pair.signal[uid] = db
        groups[id.group] = pair
        if autoScan, let preferred {
            if pair.ready(bothArms), let r = pair.right.first,
               preferred.matches(group:id.group, right:r.identifier, left:pair.left.first?.identifier, bothArms:bothArms) {
                connect(id.group)
            }
            return
        }
        if groups.values.contains(where: { $0.ready(true) }) { detail = "Both arms available." }
        else if groups.values.contains(where: { $0.ready(false) }) { detail = "Right display arm available." }
        else { detail = "Waiting for the right display arm…" }
    }

    func connect(_ id: String) {
        guard state == .scanning, let p = groups[id], p.ready(bothArms), let central,
              let r = p.right.first else { return }
        if audioSink != nil && preferred?.matches(group:id, right:r.identifier,
                left:p.left.first?.identifier, bothArms:bothArms) != true {
            cancelListening()
        }
        retry?.cancel()
        autoScan = false
        suspended = false
        central.stopScan()
        group = id
        state = .connecting
        detail = "Connecting to the right arm…"
        started = now
        deadline = now + 14
        left = bothArms ? p.left.first : nil
        right = r
        leftStatus = bothArms ? "Waiting" : "Not needed"
        rightStatus = "Connecting"
        note("Requesting right arm • " + p.summary)
        left?.delegate = self
        r.delegate = self
        sequence = 0x40
        central.connect(r, options:nil)
        let t = Timer(timeInterval:0.04, repeats:true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pump() }
        }
        timer = t
        RunLoop.main.add(t,forMode:.common)
        activity = ProcessInfo.processInfo.beginActivity(options:[.userInitiated,.idleSystemSleepDisabled],
            reason:"Maintain the G2 prompter display")
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === right || peripheral === left else { central.cancelPeripheralConnection(peripheral); return }
        if peripheral === left {
            leftLinkedAt = now
            leftSetup = TempleSetup()
            leftSetupReplies = 0
        }
        if peripheral === left && connected {
            note("Mic arm linked")
            leftStatus = "Connected"
            leftSequence = 0x40
            nextLeftSync = now
            if let right, let preferred, preferred.left == nil, preferred.right == right.identifier {
                let pair = PreferredG2(group:group,right:right.identifier,left:peripheral.identifier)
                self.preferred = pair
                prefs.save(pair,"preferredG2")
            }
            peripheral.discoverServices(nil)
            return
        }
        guard state == .connecting else { return }
        if peripheral === right {
            rightStatus = "Connected"
            note("Right arm linked")
            if let left {
                leftStatus = "Connecting"
                detail = "Connecting to the left arm…"
                deadline = now + 10
                note("Requesting left arm")
                central.connect(left,options:nil)
                return
            }
        } else {
            leftStatus = "Connected"
            note("Left arm linked")
        }
        guard rightStatus == "Connected" else { return }
        state = .opening
        detail = "Finding the G2 display service…"
        note("Inspecting right arm services")
        deadline = now + 12
        right?.discoverServices(nil)
        left?.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        if peripheral === left && connected {
            clearMicArm(now)
            retryLeftAt = now + 2
            leftStatus = "Unavailable"
            note("Left arm unavailable" + reason(error))
            return
        }
        if peripheral === right || peripheral === left {
            let side = peripheral === right ? "Right" : "Left"
            release(side + " arm could not connect." + reason(error))
        }
    }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        if peripheral === left && session?.live == true {
            note("Left arm uptime \(Int((now-leftLinkedAt)*1000)) ms")
            clearMicArm(now)
            note("Left link released. Continuing over the display link." + reason(error))
            return
        }
        if peripheral === right || peripheral === left {
            let side = peripheral === right ? "Right" : "Left"
            release(state == .closing ? nil : side + " arm disconnected." + reason(error))
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === right || peripheral === left else { return }
        guard error == nil, let services = peripheral.services, !services.isEmpty else {
            if peripheral === left && connected { central?.cancelPeripheralConnection(peripheral); return }
            release("No G2 services available. Check pairing."); return
        }
        note((peripheral === right ? "Right" : "Left") + " arm • \(services.count) services")
        for service in services {
            peripheral.discoverCharacteristics([Self.write,Self.notify,Self.stream],for:service)
        }
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === right || peripheral === left else { return }
        if let audio = service.characteristics?.first(where:{ $0.uuid == Self.stream }) {
            if peripheral === left { streamL = audio } else { streamR = audio }
            if audioSink != nil { peripheral.setNotifyValue(true,for:audio) }
        }
        if peripheral === left {
            for c in service.characteristics ?? [] {
                if c.uuid == Self.write && c.properties.contains(.writeWithoutResponse) { leftTx = c }
                if c.uuid == Self.notify && leftRx == nil {
                    leftRx = c
                    peripheral.setNotifyValue(true,for:c)
                }
            }
            beginIfReady()
            return
        }
        guard peripheral === right, session == nil else { return }
        for c in service.characteristics ?? [] {
            if c.uuid == Self.write && c.properties.contains(.writeWithoutResponse) { tx = c; note("Found 5401 write") }
            if c.uuid == Self.notify && rx == nil {
                note("Found 5402 notify")
                rx = c
                peripheral.setNotifyValue(true,for:c)
            }
        }
        beginIfReady()
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        if characteristic.uuid == Self.stream {
            guard (peripheral === left && characteristic === streamL) ||
                  (peripheral === right && characteristic === streamR) else { return }
            let side = peripheral === left ? "Left" : "Right"
            note(side + (characteristic.isNotifying ? " audio ready" : " audio unavailable"))
            if peripheral === left && characteristic.isNotifying {
                nextLeftSync = now
                if leftSetup == nil {
                    if leftDeadline.isFinite { mic.armReturned(at:now) }
                    leftDeadline = .infinity
                }
            } else if !characteristic.isNotifying {
                checkStream(now,lost:side)
            }
            return
        }
        if peripheral === left && connected && error != nil { return }
        guard (peripheral === right && characteristic === rx) ||
              (peripheral === left && characteristic === leftRx) else { return }
        guard error == nil && characteristic.isNotifying else { release("G2 notifications unavailable. Check pairing."); return }
        beginIfReady()
    }

    private func beginIfReady() {
        guard state == .opening, tx != nil, rx?.isNotifying == true, session == nil else { return }
        if left != nil && (leftTx == nil || leftRx?.isNotifying != true) { return }
        leftReplies = 0
        rightReplies = 0
        leftSequence = 0x40
        nextLeftSync = now + 1
        nextRightSync = now + 3
        detail = "Starting the G2 handshake…"
        note("5402 notifications enabled")
        session = G2Session(frame:latest)
        deadline = now + 24
        pump()
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        if characteristic.uuid == Self.stream {
            if error == nil, let bytes = characteristic.value,
               (peripheral === right && characteristic === streamR) || (peripheral === left && characteristic === streamL) {
                receiveAudio(bytes,side:peripheral === left ? "Left" : "Right")
            }
            return
        }
        if peripheral === left, characteristic === leftRx, let data = characteristic.value,
           let msg = leftReader.push(data), msg.sid == 0x80 {
            if leftSetup != nil { leftSetup?.receive(msg) }
            else if msg.flag == 0 { leftReplies += 1 }
            return
        }
        guard peripheral === right, characteristic === rx, let data = characteristic.value,
              error == nil, let message = reader.push(data) else { return }
        if message.sid == 0x80 && message.flag == 0 && session?.live == true { rightReplies += 1 }
        if message.sid == 0xe0, let body = message.body, body[1] == 16 {
            let on = body.child(19)?[1] == 1
            note(on ? "G2 mic enabled" : "G2 mic disabled")
            if on && audioSink == nil { stopPending = true }
        }
        session?.receive(message,now:now)
        if let action = message.gesture, gestures, state == .live, (0...3).contains(action), now-lastEvent > 0.3 {
            lastEvent = now
            note("Gesture • " + ["tap","previous","next","double tap"][action])
            onGesture?(action)
        }
        pump()
    }
    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        if peripheral === right { pump() }
    }

    private func driveLeftSetup(_ t: Double) {
        guard leftSetup != nil, let left, let leftTx, leftRx?.isNotifying == true,
              left.canSendWriteWithoutResponse else { return }
        if let packet = leftSetup?.poll(t) {
            let mtu = left.maximumWriteValueLength(for:.withoutResponse)
            for frame in packet.frames(leftSequence,mtu:mtu) {
                left.writeValue(frame,for:leftTx,type:.withoutResponse)
            }
            leftSequence &+= 1
        }
        if let setup = leftSetup, setup.done {
            leftSetupReplies = setup.replies
            note("Left startup • \(setup.replies)/7 replies")
            leftSetup = nil
            if streamL?.isNotifying == true { leftDeadline = .infinity }
            nextLeftSync = t + 1
            mic.armReturned(at:t)
        }
    }

    private func pump() {
        let t = now
        if state == .connecting || state == .opening {
            if elapsed != Int(t - started) { elapsed = Int(t - started) }
        }
        if t > deadline {
            if state == .connecting {
                if rightStatus == "Connecting" {
                    rightStatus = "Timed out"
                    release("Right arm visible, but Bluetooth didn’t connect. Release the phone link. If this persists, turn Mac Bluetooth off and back on, then rescan.")
                } else {
                    leftStatus = "Timed out"
                    release("The left arm timed out. Try Display only.")
                }
            } else {
                release(state == .closing ? nil : "G2 stopped responding during display setup.")
            }
            return
        }
        guard let right, let tx, session != nil else { return }
        driveLeftSetup(t)
        driveMicrophone(t)
        // Independent, staggered sync packets match the phone cadence. Keep
        // all fragments of a text message contiguous on the right channel.
        if session?.live == true {
            if leftSetup == nil, t >= nextLeftSync, let left, let leftTx, left.canSendWriteWithoutResponse,
               let frame = session?.linkSync().frames(leftSequence,mtu:244).first {
                left.writeValue(frame,for:leftTx,type:.withoutResponse)
                leftSequence &+= 1
                nextLeftSync = t + 15
                nextRightSync = t + 2
            }
            if t >= nextRightSync, outbox.isEmpty, session?.inFlight == nil,
               right.canSendWriteWithoutResponse, let frame = session?.linkSync().frames(sequence,mtu:244).first {
                right.writeValue(frame,for:tx,type:.withoutResponse)
                sequence &+= 1
                nextRightSync = t + 15
                return
            }
        }
        if !outbox.isEmpty, let sent = session?.inFlight, t - sent.time > sent.op.timeout {
            release("G2 stopped accepting Bluetooth writes. Connect again to resume.")
            return
        }
        if outbox.isEmpty, let p = session?.poll(t) {
            outbox = p.frames(sequence,mtu:right.maximumWriteValueLength(for:.withoutResponse))
            guard !outbox.isEmpty else { release("The Bluetooth write size is too small."); return }
            sequence &+= 1
        }
        if let s = session {
            if previousLog != s.log { previousLog = s.log; diagnostics = events + previousLog }
            if state == .opening, let op = s.inFlight?.op {
                let phase = op == .sync ? "Syncing the G2 clock…" : (op == .dashboard ? "Waiting for the G2 dashboard…" : "Opening the text page…")
                if phase != detail { detail = phase }
            }
            if s.closed {
                if s.failure?.hasPrefix("Page closed") == true { suspended = true }
                release(s.failure)
                return
            }
            if s.live {
                if deadline != .infinity {
                    note("Lens page accepted")
                    let knownLeft = preferred?.right == right.identifier ? preferred?.left : nil
                    preferred = PreferredG2(group:group,right:right.identifier,left:left?.identifier ?? knownLeft)
                    prefs.save(preferred,"preferredG2")
                    delay = 2
                }
                deadline = .infinity
                let target: State = s.hidden ? .hidden : .live
                if state != target {
                    state = target
                    detail = s.hidden ? "G2 page in background" : "G2 \(group) connected"
                }
            }
        }
        while right.canSendWriteWithoutResponse && !outbox.isEmpty {
            right.writeValue(outbox.removeFirst(),for:tx,type:.withoutResponse)
        }
    }

    func disconnect() {
        suspended = true
        cancelListening()
        retry?.cancel()
        if state == .closing { return }
        guard session != nil else { release(); return }
        state = .closing
        deadline = now + 2
        detail = "Closing the lens page…"
        session?.close()
        pump()
    }

    private func release(_ failure: String? = nil) {
        timer?.invalidate()
        timer = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity); self.activity = nil }
        if central?.isScanning == true { central?.stopScan() }
        for p in [left,right].compactMap({ $0 }) {
            p.delegate = nil
            central?.cancelPeripheralConnection(p)
        }
        // Keep the existing speech feed only for an automatic return to the
        // remembered pair. Pause, manual scan and disconnect cancel it.
        let resume = audioSink != nil && failure != nil && willReconnect
        micEnabled = false
        stopPending = false
        decoder = resume ? G2Audio() : nil
        streamL = nil
        streamR = nil
        mic = MicRecovery()
        nextSubscribe = 0
        leftDeadline = .infinity
        retryLeftAt = 0
        nextDirectAttempt = 0
        armSearch = false
        micStatus = resume ? "Waiting for G2" : "Off"
        if let failure { diagnostics.append(failure) }
        if rightStatus == "Connected" || rightStatus == "Connecting" { rightStatus = "Released" }
        if leftStatus == "Connected" || leftStatus == "Connecting" { leftStatus = "Released" }
        left = nil
        right = nil
        group = ""
        groups.removeAll()
        leftTx = nil
        leftRx = nil
        leftReader = Receiver()
        leftSetup = nil
        tx = nil
        rx = nil
        session = nil
        reader = Receiver()
        outbox = []
        autoScan = false
        state = failure == nil ? .idle : .failed
        detail = failure ?? "Preview only"
        if resume { onMicWaiting?("Reconnecting G2…") }
        else { cancelListening() }
        if failure != nil { retryIfNeeded() }
        onRelease?()
        onRelease = nil
    }
}
