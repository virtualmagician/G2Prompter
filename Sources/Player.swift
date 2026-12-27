import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

@MainActor @Observable final class Player {
    let glasses = Glasses()
    let voice = Voice()
    private let prefs = Preferences()
    var showDevice = false
    var follow = Preferences().flag("follow",fallback:true) {
        didSet { prefs.defaults.set(follow,forKey:"follow") }
    }
    var blank = Preferences().flag("blank") {
        didSet { prefs.defaults.set(blank,forKey:"blank"); render() }
    }
    @ObservationIgnored private var source = [PrompterLine]()
    @ObservationIgnored private var file: URL?
    @ObservationIgnored private var follower = Follower()
    private(set) var speechEnded = false
    var speaking: Bool { settings.speechMode }
    var error: String?
    private(set) var filename = ""
    private(set) var skipped = 0
    private(set) var script = Script(lines:[],settings:Settings())
    private(set) var view = Display(frame:LensFrame(x:18,y:12,text:" "), current:nil, next:nil)
    private(set) var time = 0.0
    private(set) var playing = false {
        didSet {
            if playing != oldValue && glasses.isG1 { glasses.render(lensFrame) }
        }
    }

    // Put the charge readout on the operator preview and glasses only.
    // Keep all five script rows on the external prompter screens.
    var lensFrame: LensFrame {
        var frame = view.frame
        guard glasses.isG1, !playing, !blank, let charge = glasses.g1Battery.line else { return frame }
        let focus = frame.regions.firstIndex { $0.text.hasPrefix(">  ") } ?? 0
        let row = focus >= 2 ? 0 : frame.regions.count - 1
        frame.regions[row] = LensRow(text:charge,brightness:3)
        return frame
    }
    private(set) var revision = 0
    private var clock = RehearsalClock()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var activity: NSObjectProtocol?
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    var start: Double { min(0,-settings.lead) }
    var duration: Double { script.end + max(0,-settings.lead) }
    var pageIndex: Int { view.current ?? view.next ?? max(0,script.lines.count-1) }
    var finished: Bool { speaking ? speechEnded : time >= duration }
    var settings = Settings() {
        didSet {
            guard settings != oldValue else { return }
            let switching = settings.speechMode != oldValue.speechMode
            if switching { stopTimer() }
            if settings.rate != oldValue.rate && !speaking {
                let stamp = now
                clock.set(clock.time(stamp), running:playing, now:stamp, speed:settings.rate)
            }
            let layout = settings.columns != oldValue.columns || settings.rows != oldValue.rows ||
                settings.position != oldValue.position || settings.preview != oldValue.preview ||
                settings.marker != oldValue.marker || settings.reading != oldValue.reading
            if switching || layout {
                let oldCue = script.lines.indices.contains(pageIndex) ? script.lines[pageIndex].id : nil
                let wasPart = view.part
                let oldPages = script.pages
                script = Script(lines:source,settings:settings,g1:glasses.isG1)
                let index = script.lines.firstIndex { $0.id == oldCue } ?? 0
                if speaking && (switching || oldPages != script.pages) {
                    follower = Follower(pages:script.pages)
                    follower.seek(.init(cue:index,part:wasPart))
                    speechEnded = false
                    if playing { voice.start() }
                } else if switching && !speaking && script.pages.indices.contains(index) {
                    let block = script.pages[index]
                    seek(block[min(wasPart,block.count-1)].start - settings.lead)
                }
            }
            if !speaking && (time < start || time > duration) { seek(time) }
            render()
            prefs.save(settings,"layoutV1")
        }
    }

    init() {
        settings = prefs.layout
        voice.glasses = glasses
        voice.refresh()
        glasses.onModelChanged = { [weak self] in
            guard let self else { return }
            self.stopTimer()
            self.voice.refresh()
            let cue = self.pageIndex
            self.script = Script(lines:self.source,settings:self.settings,g1:self.glasses.isG1)
            if self.speaking {
                self.follower = Follower(pages:self.script.pages)
                self.follower.seek(.init(cue:cue))
                self.speechEnded = false
            }
            self.render()
        }
        glasses.onG1BatteryChanged = { [weak self] in
            guard let self, !self.playing, !self.blank else { return }
            self.glasses.render(self.lensFrame)
        }
        glasses.onMicWaiting = { [weak self] message in self?.voice.waitingForMic(message) }
        voice.onRecognizerRestart = { [weak self] in
            self?.glasses.recognitionRestarted()
            self?.follower.resetInput()
        }
        glasses.onMicLost = { [weak self] in self?.voice.lostMic() }
        voice.onPhrase = { [weak self] phrase in self?.heard(phrase) }
        voice.onStopped = { [weak self] in self?.stopTimer() }
        glasses.onGesture = { [weak self] event in
            switch event {
            case 0: self?.toggle()
            case 1: self?.step(-1)
            case 2: self?.step(1)
            case 3: self?.blank.toggle()
            default: break
            }
        }
        let previous: PlaybackBookmark? = prefs.read("session")
        if let path = previous?.path { load(URL(fileURLWithPath:path)) }
        else if let url = Bundle.main.url(forResource:"Night Sky",withExtension:"srt") { load(url) }
        if let previous, !script.lines.isEmpty {
            if speaking { follower.seek(previous.position); render() }
            else if previous.time.isFinite { seek(previous.time) }
        }
    }

    func saveAndStop() {
        stopTimer()
        guard let file else { return }
        let local = file == Bundle.main.url(forResource:"Night Sky",withExtension:"srt")
        prefs.save(PlaybackBookmark(path:local ? nil : file.path, time:time,
                                    position:ScriptPosition(cue:pageIndex,part:view.part)), "session")
    }

    private func heard(_ phrase: Phrase) {
        guard playing, speaking else { return }
        let previous = follower.position
        follower.hear(phrase.text,start:phrase.start,end:phrase.end,isFinal:phrase.final)
        if follower.finished {
            if settings.loop {
                follower.seek(.init())
                voice.start()
            } else {
                speechEnded = true
                stopTimer()
            }
        }
        if previous != follower.position { glasses.speechAdvanced() }
        if previous != follower.position || speechEnded { render() }
    }

    func choose() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = ["srt","vtt"].compactMap { UTType(filenameExtension:$0) } + [.plainText]
        picker.prompt = "Open script"
        picker.allowsMultipleSelection = false
        if picker.runModal() == .OK, let url = picker.url { load(url) }
    }

    func load(_ url: URL) {
        do {
            let data = try Data(contentsOf:url)
            let result = SubtitleParser.parse(data:data)
            guard !result.lines.isEmpty else {
                error = "No timed subtitles found in \(url.lastPathComponent). Open an SRT or WebVTT file with valid start and end times."
                return
            }
            let new = Script(lines:result.lines, settings:settings,g1:glasses.isG1)
            stopTimer()
            file = url
            source = result.lines
            filename = url.lastPathComponent
            skipped = result.skippedBlocks
            script = new
            revision += 1
            speechEnded = false
            follower = speaking ? Follower(pages:new.pages) : Follower()
            time = 0
            if speaking { render() } else { seek(0) }
        } catch { self.error = error.localizedDescription }
    }

    func toggle() {
        if speaking {
            if playing { stopTimer(); return }
            guard !script.lines.isEmpty else { return }
            if speechEnded { follower.seek(.init()); speechEnded = false; render() }
            follower.resetInput()
            playing = true
            voice.start()
            activity = ProcessInfo.processInfo.beginActivity(options:[.userInitiated,.idleSystemSleepDisabled],
                reason:"Follow the spoken script")
            return
        }
        if playing {
            let t = clock.time(now)
            stopTimer()
            seek(t)
        } else if !script.lines.isEmpty {
            playing = true
            seek(finished ? 0 : time)
            let timer = Timer(timeInterval:1/30, repeats:true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            RunLoop.main.add(timer,forMode:.common)
            self.timer = timer
            activity = ProcessInfo.processInfo.beginActivity(options:[.userInitiated,.idleSystemSleepDisabled],
                reason:"Timing subtitles during rehearsal")
        }
    }

    private func stopTimer() {
        voice.stop()
        timer?.invalidate()
        timer = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity); self.activity = nil }
        playing = false
    }

    private func tick() {
        let t = clock.time(now)
        if t >= duration {
            if settings.loop && duration > 0 { seek(t.truncatingRemainder(dividingBy:duration)) }
            else { stopTimer(); seek(duration) }
        } else { time = t; render() }
    }

    func reset() {
        stopTimer()
        if speaking { jump(0) } else { seek(0) }
    }
    func seek(_ seconds: Double) {
        guard !speaking else { return }
        time = min(duration,max(start,seconds))
        clock.set(time,running:playing,now:now,speed:settings.rate)
        render()
    }
    func jump(_ index: Int) {
        guard script.lines.indices.contains(index) else { return }
        if speaking {
            follower.seek(.init(cue:index))
            speechEnded = false
            render()
            if playing { voice.start() }
        } else { seek(script.lines[index].start - settings.lead) }
    }
    func step(_ direction: Int) {
        if direction > 0 {
            if let next = view.next { jump(next) }
            else if settings.loop { jump(0) }
        } else {
            let before = (view.current ?? view.next ?? script.lines.count) - 1
            jump(max(0,before))
        }
    }

    private func render() {
        // Remove sub-nanosecond subtraction error after seeking with a nonzero offset.
        let source = ((time + settings.lead) * 1e9).rounded() / 1e9
        var d = speaking ? script.display(cue:follower.position.cue,part:follower.position.part) :
            script.display(at:source,gap:settings.gap)
        if blank { d.frame = d.frame.blanked() }
        if d != view { view = d; glasses.render(lensFrame) }
    }
}
