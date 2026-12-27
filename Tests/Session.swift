import Foundation
import LC3
@main struct CheckSession {
    @MainActor static func main() {
        var s = G2Session(frame:LensFrame(x:0,y:0,text:" "))
        let on = s.audioControl(enabled:true), off = s.audioControl(enabled:false)
        precondition(on.body?[1] == 15 && on.body?.child(18)?[1] == 1 && off.body?.child(18)?.ints[1] == 0)
        let bytes = Int(lc3_encoder_size(10_000,16_000))
        let storage = UnsafeMutableRawPointer.allocate(byteCount:bytes,alignment:16)
        defer { storage.deallocate() }
        let enc = lc3_setup_encoder(10_000,16_000,0,storage)!
        let decoder = G2Audio()!
        var packet = Data()
        for i in 0..<5 {
            let pcm = (0..<160).map { Int16(8000 * sin(Double(i*160+$0)*0.18)) }
            var encoded = [UInt8](repeating:0,count:40)
            precondition(lc3_encode(enc, LC3_PCM_FORMAT_S16, pcm, 1, 40, &encoded) == 0)
            packet.append(contentsOf:encoded)
        }
        let tagged = packet + Data([0,0,0,0,255])
        let pcm = decoder.decode(tagged)!
        precondition(pcm.count == 800 && pcm.max()! > 3000)
        precondition(decoder.decode(tagged) == nil)
        precondition(decoder.decode(packet + Data([0,0,0,0,0]))?.count == 800)
        precondition(decoder.decode(packet + Data([0,0,0,0,2]))?.count == 1600)
        precondition(decoder.decode(packet + Data([1,2,3])) == nil)
        print("PASS  LC3 mic • 16 kHz PCM, packet counter, duplicate rejection, loss concealment and explicit off")
        var mic = MicRecovery()
        precondition(mic.poll(0,ready:false) == nil && mic.poll(0,ready:true) == .enable)
        mic.received("Left",at:0.05)
        precondition(!mic.expired(at:0.4,lost:"Right"))
        precondition(!mic.expired(at:1.29))
        precondition(mic.expired(at:1.31))
        precondition(mic.poll(1.31,ready:true) == .enable)
        precondition(mic.poll(3.32,ready:true) == .reset)
        precondition(mic.poll(3.4,ready:true) == nil && mic.poll(3.68,ready:true) == .enable)
        mic.armReturned(at:3.7)
        precondition(mic.poll(3.71,ready:true) == .enable)
        mic.received("Left",at:3.75)
        precondition(mic.expired(at:3.8,lost:"Left"))
        precondition(mic.poll(3.8,ready:true) == .enable)
        var commands = 0
        for i in 0..<6000 {
            if mic.poll(4+Double(i)/100,ready:true) != nil { commands += 1 }
        }
        precondition((10...20).contains(commands))
        mic.received("Right",at:70)
        precondition(mic.side == "Right" && mic.failures == 0 && mic.poll(70.5,ready:true) == nil)
        print("PASS  Mic packet deadline, backoff, immediate arm return and alternate audio side")
        let url = URL(fileURLWithPath:"Resources/Night Sky.srt")
        let first = Player()
        first.glasses.automatic = false
        first.glasses.selectG1(false)
        first.load(url)
        first.settings.speechMode = true
        first.settings.reading.past = 0
        first.settings.reading.future = 0
        first.settings.reading.focus = 4
        first.settings.reading.count = 7
        first.settings.reading.columns = 53
        first.settings.loop = true
        first.settings.rate = 1.25
        first.settings.lead = 0.35
        first.settings.gap = .hold
        first.follow = false
        first.blank = true
        first.glasses.automatic = false
        first.glasses.bothArms = true
        first.glasses.gestures = true
        first.voice.language = "en_GB"
        first.voice.input = "system"
        first.jump(13)
        first.saveAndStop()
        let second = Player()
        precondition(!second.playing && !second.voice.listening && second.pageIndex == 13 && second.speaking)
        precondition(second.voice.input == "system")
        precondition(second.settings == first.settings && second.voice.language == "en_GB")
        precondition(!second.follow && second.blank && second.view.frame.text == " ")
        precondition(second.glasses.gestures && second.glasses.bothArms && !second.glasses.automatic)
        second.blank = false
        precondition(second.view.frame.regions[3].text.contains("Take turns pointing"))
        second.settings.speechMode = false
        precondition(second.pageIndex == 13 && second.time == second.script.lines[13].start - 0.35)
        second.jump(23)
        second.saveAndStop()
        let third = Player()
        precondition(third.pageIndex == 23 && third.time == second.time && !third.playing && !third.speaking)
        third.settings.speechMode = true
        precondition(third.pageIndex == 23 && !third.voice.listening)
        let g2Settings = third.settings
        UserDefaults.standard.removeObject(forKey:"g1Gestures")
        third.glasses.selectG1(true)
        precondition(!third.glasses.gestures)
        UserDefaults.standard.removeObject(forKey:"g1Gestures")
        precondition(!Glasses().gestures)
        third.glasses.gestures = true
        precondition(Glasses().gestures)
        third.glasses.gestures = false
        print("PASS  G1 defaults to plain text on selection and launch, and preserves explicit opt-in")
        third.saveAndStop()
        let g1 = Player()
        precondition(g1.glasses.isG1 && !g1.glasses.gestures && g1.pageIndex == 23)
        precondition(g1.lensFrame.regions.count == 5 && g1.settings == g2Settings)
        g1.glasses.selectG1(false)
        precondition(g1.glasses.gestures && g1.lensFrame.regions.count == 7 && g1.pageIndex == 23)
        print("PASS  G1 selection, independent temple gestures and restoration of G2 layout across launches")
        print("PASS  Speech/SRT handoff and restoration of script, position, all layout, playback, language and device settings")
    }
}
