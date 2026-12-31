import Foundation
import Speech
import Observation

enum SpeechLanguage {
    // "multi" is a service choice. Local recognition always uses one locale.
    static let connected:Set<String>=["en","fr","de","es","it","pt","nl","multi"]
    static func local(_ code:String?,system:Locale = .current)->Locale {
        guard let code,code != "multi",connected.contains(code) else {return system}
        return Locale(identifier:code)
    }
    static func service(_ code:String,system:Locale = .current)->String? {
        let resolved=code=="system" ? system.language.languageCode?.identifier:code
        guard let resolved,connected.contains(resolved) else {return nil}
        return resolved
    }
}

extension AccountPreferences {
    var speechLocale:Locale {SpeechLanguage.local(transcription)}
}

struct SpokenWords:Equatable {
    struct Fragment:Codable,Equatable {
        let words:String
        let at,length:TimeInterval
        let confidence:Float
    }
    let text:String
    let parts:[Fragment]
}

@MainActor @Observable final class DeviceSpeech {
    private(set) var working=false
    private(set) var issue=""
    @ObservationIgnored private var generation=UUID()
    @ObservationIgnored private var task:SFSpeechRecognitionTask?
    @ObservationIgnored private var engine:SFSpeechRecognizer?

    func cancel() {
        generation=UUID()
        task?.cancel()
        task=nil;engine=nil;working=false
    }
    // Do not start a request at all when the selected language needs
    // network recognition. Recording and playback remain usable.
    func transcribe(_ url:URL,locale:Locale,receive:@escaping @MainActor (SpokenWords)->Void) async {
        guard !working,url.isFileURL else {return}
        issue=""
        guard let recognizer=SFSpeechRecognizer(locale:locale),recognizer.supportsOnDeviceRecognition else {
            issue="On-device transcription is unavailable for this language. Keep the recording or type your answer."
            return
        }
        let attempt=UUID()
        generation=attempt;working=true
        let grant=await withCheckedContinuation {resume in
            SFSpeechRecognizer.requestAuthorization {resume.resume(returning:$0)}
        }
        guard generation==attempt,!Task.isCancelled else {return}
        guard grant == .authorized,recognizer.isAvailable,recognizer.supportsOnDeviceRecognition else {
            issue="On-device speech recognition is off or unavailable. You can keep the audio without a transcript."
            working=false
            return
        }
        let request=SFSpeechURLRecognitionRequest(url:url)
        request.requiresOnDeviceRecognition=true
        request.shouldReportPartialResults=false
        request.addsPunctuation=true
        engine=recognizer
        task=recognizer.recognitionTask(with:request){[weak self] result,error in
            guard error != nil || result?.isFinal==true else {return}
            let transcript=result?.bestTranscription
            let text=transcript?.formattedString.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
            let parts=transcript?.segments.map {SpokenWords.Fragment(words:$0.substring,at:$0.timestamp,length:$0.duration,confidence:$0.confidence)} ?? []
            Task { @MainActor in
                guard let self,self.generation==attempt else {return}
                self.cancel()
                if text.isEmpty {self.issue="Couldn’t read the words. The original recording is still here."}
                else {receive(SpokenWords(text:text,parts:parts))}
            }
        }
    }
}
