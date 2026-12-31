import Foundation
import AVFAudio
import Speech

// Compile with Carry/DeviceSpeech.swift for a dedicated simulator. Do not
// request recognition access, even when the recognizer is installed.
@main struct RequestAudioCheck {
    @MainActor static func main() async throws {
        let root=URL(fileURLWithPath:CommandLine.arguments[1])
        let allowed=SFSpeechRecognizer.authorizationStatus() == .authorized
        for id in ["en-US","en-GB","en-AU","noise","silence"] {
            let url=root.appending(path:id+".wav")
            let audio=try AVAudioFile(forReading:url)
            let n=AVAudioFrameCount(audio.length)
            let buffer=AVAudioPCMBuffer(pcmFormat:audio.processingFormat,frameCapacity:n)!
            try audio.read(into:buffer)
            precondition(buffer.frameLength==n && audio.processingFormat.sampleRate==16000 && n>8000)
            let channel=buffer.floatChannelData![0]
            var sum=0.0
            for i in 0..<Int(n) {sum+=Double(channel[i]*channel[i])}
            let rms=(sum/Double(n)).squareRoot()
            precondition(rms.isFinite && (id=="silence" ? rms==0:rms>0.001))
            let locale=Locale(identifier:id.hasPrefix("en-") ? id:"en-US")
            let engine=SFSpeechRecognizer(locale:locale)
            let supported=engine?.supportsOnDeviceRecognition==true
            print("\(id) frames \(n) rms \(String(format:"%.4f",rms)) authorized \(allowed) onDevice \(supported)")
            guard allowed,supported,engine?.isAvailable==true else {continue}
            let recognition=DeviceSpeech()
            let start=ProcessInfo.processInfo.systemUptime
            var correct=false
            await recognition.transcribe(url,locale:locale) {result in
                let words=result.text.lowercased().split{!$0.isLetter}.joined(separator:" ")
                correct=words=="what should i do before my meeting"
            }
            while recognition.working,ProcessInfo.processInfo.systemUptime-start<12 {
                try await Task.sleep(for:.milliseconds(100))
            }
            let timedOut=recognition.working
            recognition.cancel()
            let seconds=ProcessInfo.processInfo.systemUptime-start
            let passed=id=="silence" ? !recognition.issue.isEmpty && !timedOut:correct
            print("\(id) recognized \(passed) timeout \(timedOut) ms \(Int(seconds*1000))")
            precondition(passed)
        }
    }
}
