import AVFoundation
import Speech

// Optional macOS 26 integration test. This uses the synthesized local file
// supplied by speech-test.sh and never starts a microphone or Bluetooth.
@main struct CheckRecognition {
    static func main() async throws {
        let file = try AVAudioFile(forReading:URL(fileURLWithPath:CommandLine.arguments[1]))
        let track = SubtitleParser.parse(data:try Data(contentsOf:URL(fileURLWithPath:"Resources/Night Sky.srt")))
        let layout = Script(lines:track.lines,settings:Settings(useVoice:true))
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo:Locale(identifier:"en_US")) else {
            fatalError("An English on-device recognizer is needed.")
        }
        let recognizer = SpeechTranscriber(locale:locale,transcriptionOptions:[],
                                           reportingOptions:[.volatileResults,.fastResults],attributeOptions:[])
        if let install = try await AssetInventory.assetInstallationRequest(supporting:[recognizer]) {
            try await install.downloadAndInstall()
        }
        let analyzer = SpeechAnalyzer(modules:[recognizer])
        let reading = Task {
            var follower = Follower(pages:layout.pages)
            var seen = [1]
            for try await result in recognizer.results {
                follower.hear(String(result.text.characters),start:result.range.start.seconds,
                              end:result.range.end.seconds,isFinal:result.isFinal)
                if seen.last != follower.position.cue+1 { seen.append(follower.position.cue+1) }
            }
            return seen
        }
        if let end = try await analyzer.analyzeSequence(from:file) {
            try await analyzer.finalizeAndFinish(through:end)
        } else { await analyzer.cancelAndFinishNow() }
        let seen = try await reading.value
        precondition(seen == [1,2,3,4,5,6],"unexpected cue sequence \(seen)")
        print("PASS  Apple speech to cue alignment, \(seen)")
    }
}
