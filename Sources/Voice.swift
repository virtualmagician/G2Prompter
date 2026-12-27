import Foundation
import Observation
@preconcurrency import AVFoundation
import CoreAudio
import IOKit
import Speech

struct Phrase: Sendable {
    let text: String
    let start: Double
    let end: Double
    let final: Bool
}

private struct VoiceError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct AudioChoice: Identifiable {
    var id: String
    var name: String

    static func available() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes:[.microphone],mediaType:.audio,position:.unspecified)
            .devices.filter { $0.isConnected }
    }
    static func lidClosed() -> Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault,IOServiceMatching("IOPMrootDomain"))
        guard root != IO_OBJECT_NULL else { return false }
        defer { IOObjectRelease(root) }
        return IORegistryEntryCreateCFProperty(root,"AppleClamshellState" as CFString,kCFAllocatorDefault,0)?.takeRetainedValue() as? Bool ?? false
    }

    static func menu(model: String = "G2") -> [Self] {
        let devices = available()
        var names = [String:Int]()
        var options = [Self(id:"glasses",name:"Even \(model) glasses"),Self(id:"system",name:"Mac system default")]
        for item in devices {
            let name = item.localizedName
            names[name,default:0] += 1
            let suffix = names[name,default:1] > 1 ? " (\(names[name]!))" : ""
            options.append(Self(id:item.uniqueID,name:name+suffix))
        }
        return options
    }
}

/// Use an explicit input without changing the system-wide device.
@available(macOS 26, *)
private final class MacMic: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label:"G2Prompter.builtin")
    private let capture = AVCaptureSession()
    private let output = AVCaptureAudioDataOutput()
    private let target: AVAudioFormat
    private let feed: AsyncStream<AnalyzerInput>.Continuation
    private let level: @Sendable (Float) -> Void
    private var lastMeter = 0.0
    private var peak: Float = 0

    init(deviceID: String, format: AVAudioFormat, feed: AsyncStream<AnalyzerInput>.Continuation,
         level: @escaping @Sendable (Float) -> Void) throws {
        self.feed = feed
        self.level = level
        self.target = format
        super.init()
        let device = deviceID == "system" ? AVCaptureDevice.default(for:.audio) :
            AudioChoice.available().first { $0.uniqueID == deviceID }
        guard let device else { throw VoiceError("This microphone is unavailable. Choose another input.") }
        if UInt32(bitPattern:device.transportType) == kAudioDeviceTransportTypeBuiltIn && AudioChoice.lidClosed() {
            throw VoiceError("The MacBook lid is closed. Open it or select the glasses or an external mic.")
        }
        let input = try AVCaptureDeviceInput(device:device)
        guard capture.canAddInput(input) else { throw VoiceError("Cannot open the selected microphone.") }
        capture.addInput(input)
        output.audioSettings = format.settings
        output.setSampleBufferDelegate(self,queue:queue)
        guard capture.canAddOutput(output) else { throw VoiceError("Cannot configure the microphone for speech.") }
        capture.addOutput(output)
    }

    func start() { queue.async { self.capture.startRunning() } }
    func stop() {
        feed.finish()
        queue.async {
            self.output.setSampleBufferDelegate(nil,queue:nil)
            self.capture.stopRunning()
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        let n = sample.numSamples
        guard n > 0, let desc = sample.formatDescription else { return }
        let format = AVAudioFormat(cmAudioFormatDescription:desc)
        guard format.sampleRate == target.sampleRate, format.channelCount == target.channelCount,
              format.commonFormat == target.commonFormat,
              let pcm = AVAudioPCMBuffer(pcmFormat:target,frameCapacity:AVAudioFrameCount(n)) else { return }
        pcm.frameLength = AVAudioFrameCount(n)
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample,at:0,frameCount:Int32(n),into:pcm.mutableAudioBufferList) == noErr else { return }
        if let samples = pcm.int16ChannelData?[0] {
            for i in 0..<n { peak = max(peak,abs(Float(samples[i]))/32768) }
        } else if let samples = pcm.floatChannelData?[0] {
            for i in 0..<n { peak = max(peak,abs(samples[i])) }
        }
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastMeter > 0.09 {
            level(peak)
            peak = 0
            lastMeter = now
        }
        feed.yield(AnalyzerInput(buffer:pcm))
    }
}

@MainActor @Observable final class Voice {
    @ObservationIgnored weak var glasses: Glasses?
    private(set) var inputs = AudioChoice.menu()
    var input = UserDefaults.standard.string(forKey:"speechInput") ?? "glasses" {
        didSet {
            UserDefaults.standard.set(input,forKey:"speechInput")
            failure = nil
        }
    }
    var model: String { glasses?.model ?? "G2" }
    var usesGlasses: Bool { input == "glasses" }
    var inputLabel: String { inputs.first(where:{ $0.id == input })?.name ?? "Unavailable" }
    func refresh() { inputs = AudioChoice.menu(model:model) }
    func waitingForMic(_ message: String) {
        guard usesGlasses, cleanup != nil else { return }
        status = message
        recovering = true
        level = 0
        listening = false
    }
    func lostMic() {
        if usesGlasses && cleanup != nil { fail("\(model) link lost. Press Play after the glasses reconnect.") }
    }

    private(set) var status = "Mic off"
    private(set) var listening = false
    private(set) var recovering = false
    private(set) var level: Float = 0
    private(set) var failure: String?
    private(set) var languages = ["en_US"]
    var language = UserDefaults.standard.string(forKey:"speechLanguage") ?? "en_US" {
        didSet { UserDefaults.standard.set(language,forKey:"speechLanguage"); failure = nil }
    }
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var job: Task<Void,Never>?
    @ObservationIgnored private var watchdog: Task<Void,Never>?
    @ObservationIgnored private var cleanup: (() -> Void)?
    @ObservationIgnored private var finishInput: (() -> Void)?
    @ObservationIgnored private var g2Feed: (([Int16]) -> Void)?
    @ObservationIgnored var onRecognizerRestart: (() -> Void)?
    @ObservationIgnored private var lastInput: Double = 0
    @ObservationIgnored var onPhrase: ((Phrase) -> Void)?
    @ObservationIgnored var onStopped: (() -> Void)?

    func loadLanguages() async {
        if #available(macOS 26, *) {
            let supported = await SpeechTranscriber.supportedLocales
            languages = Set(supported.map(\.identifier) + [language]).sorted { Self.label($0) < Self.label($1) }
        }
    }
    static func label(_ id: String) -> String { Locale.current.localizedString(forIdentifier:id) ?? id }

    func start() {
        stop()
        failure = nil
        status = "Starting…"
        let id = generation
        job = Task { [weak self] in
            guard let self else { return }
            var restarts: [Double] = []
            while !Task.isCancelled && id == self.generation {
                do {
                    if #available(macOS 26, *) { try await self.run(id) }
                    else { throw VoiceError("Speech timing requires macOS 26 or later.") }
                    throw VoiceError("Speech recognition ended. Press Play to resume.")
                } catch {
                    guard id == self.generation, !Task.isCancelled else { return }
                    let now = ProcessInfo.processInfo.systemUptime
                    restarts.removeAll { now - $0 > 60 }
                    // Only restart a previously opened glasses session. Setup and
                    // permission errors must remain actionable.
                    guard self.usesGlasses, self.cleanup != nil, restarts.count < 3 else {
                        self.fail(error.localizedDescription)
                        return
                    }
                    restarts.append(now)
                    self.g2Feed = nil
                    self.waitingForMic("Restarting speech…")
                    self.onRecognizerRestart?()
                    try? await Task.sleep(for:.milliseconds(400 * restarts.count))
                }
            }
        }
    }

    func stop() {
        generation += 1
        job?.cancel()
        job = nil
        watchdog?.cancel()
        watchdog = nil
        g2Feed = nil
        finishInput?()
        finishInput = nil
        let release = cleanup
        cleanup = nil
        release?()
        status = "Mic off"
        recovering = false
        level = 0
        listening = false
    }

    private func fail(_ reason: String) {
        stop()
        failure = reason
        onStopped?()
    }

    private func meter(_ peak: Float) {
        lastInput = ProcessInfo.processInfo.systemUptime
        level = min(1,sqrt(peak)*1.8)
        if !listening {
            listening = true
            recovering = false
            status = usesGlasses ? "Listening · \(model)" : "Listening"
        }
    }

    @available(macOS 26, *)
    private func run(_ id: Int) async throws {
        try Task.checkCancellation()
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo:Locale(identifier:language)) else {
            throw VoiceError("This language is unavailable for on-device speech. Try another language.")
        }
        try Task.checkCancellation()
        let transcriber = SpeechTranscriber(locale:locale,transcriptionOptions:[],
                                           reportingOptions:[.volatileResults,.fastResults],attributeOptions:[])
        status = "Preparing speech…"
        if let request = try await AssetInventory.assetInstallationRequest(supporting:[transcriber]) {
            try Task.checkCancellation()
            status = "Preparing language…"
            try await request.downloadAndInstall()
        }
        try Task.checkCancellation()
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith:[transcriber]) else {
            throw VoiceError("This Mac has no compatible speech audio format.")
        }
        let analyzer = SpeechAnalyzer(modules:[transcriber])
        try await analyzer.prepareToAnalyze(in:format)
        try Task.checkCancellation()
        let (stream,feed) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy:.bufferingNewest(128))
        finishInput = { feed.finish() }
        defer {
            if id == generation { finishInput = nil }
            feed.finish()
            Task { await analyzer.cancelAndFinishNow() }
        }
        try await analyzer.start(inputSequence:stream)
        try Task.checkCancellation()
        lastInput = ProcessInfo.processInfo.systemUptime
        if usesGlasses {
            status = "Opening \(model) mic…"
            guard let glasses, cleanup != nil || glasses.state == .live else {
                throw VoiceError("Wait for the \(model) display to connect, then press Play.")
            }
            guard format.sampleRate == 16_000 && format.channelCount == 1 && format.commonFormat == .pcmFormatInt16 else {
                throw VoiceError("Choose a speech language that accepts 16 kHz mono input.")
            }
            g2Feed = { [weak self] samples in
                guard let self, self.generation == id,
                      let pcm = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(samples.count)),
                      let dest = pcm.int16ChannelData?[0] else { return }
                pcm.frameLength = AVAudioFrameCount(samples.count)
                samples.withUnsafeBufferPointer { dest.update(from:$0.baseAddress!,count:$0.count) }
                let peak = samples.reduce(Float(0)) { max($0,abs(Float($1))) } / 32768
                self.meter(peak)
                feed.yield(AnalyzerInput(buffer:pcm))
            }
            if cleanup == nil {
                guard glasses.startMic({ [weak self] samples in
                    guard let self, self.generation == id else { return }
                    self.g2Feed?(samples)
                }) else { throw VoiceError("Unable to start the glasses microphone.") }
                cleanup = { [weak glasses] in glasses?.stopMic() }
            } else if glasses.state != .live {
                waitingForMic("Reconnecting \(model)…")
            }
        } else {
            status = "Allow microphone…"
            guard await AVCaptureDevice.requestAccess(for:.audio) else {
                throw VoiceError("Allow G2 Prompter in System Settings → Privacy & Security → Microphone, then press Play.")
            }
            try Task.checkCancellation()
            status = "Opening mic…"
            let mic = try MacMic(deviceID:input,format:format,feed:feed) { [weak self] peak in
                Task { @MainActor in
                    guard let self, self.generation == id else { return }
                    self.meter(peak)
                }
            }
            cleanup = { mic.stop() }
            lastInput = ProcessInfo.processInfo.systemUptime
            mic.start()
            watchdog = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for:.seconds(2))
                    guard !Task.isCancelled, let self, self.generation == id else { return }
                    if ProcessInfo.processInfo.systemUptime-self.lastInput > 4 {
                        self.fail("No audio from this microphone. Check the input and try again.")
                        return
                    }
                }
            }
        }
        for try await result in transcriber.results {
            guard generation == id, !Task.isCancelled else { return }
            let phrase = Phrase(text:String(result.text.characters),start:result.range.start.seconds,
                                end:result.range.end.seconds,final:result.isFinal)
            onPhrase?(phrase)
        }
    }
}
