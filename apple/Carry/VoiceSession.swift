import Foundation
import AVFAudio
import Observation
import UIKit

@MainActor @Observable final class AnswerAudio {
    let mic=VoiceCapture()
    let recognition=DeviceSpeech()
    private(set) var phase=""
    private(set) var notice=""
    private(set) var deadline:Date?
    private(set) var playing=false
    private(set) var activeID:String?
    @ObservationIgnored private let speaker=AVSpeechSynthesizer()
    @ObservationIgnored private var player:AVAudioPlayer?
    @ObservationIgnored private var task:Task<Void,Never>?
    @ObservationIgnored private var clock:Task<Void,Never>?
    @ObservationIgnored private var generation=UUID()
    var occupied:Bool {mic.recording || mic.paused || mic.waiting || recognition.working || playing || deadline != nil}

    func stop(_ detail:String="") {
        generation=UUID()
        task?.cancel();task=nil
        clock?.cancel();clock=nil
        mic.stop()
        recognition.cancel()
        speaker.stopSpeaking(at:.immediate)
        player?.stop();player=nil;playing=false
        if !phase.isEmpty {try? AVAudioSession.sharedInstance().setActive(false,options:[.notifyOthersOnDeactivation])}
        phase="";deadline=nil;activeID=nil
        notice=detail
    }
    func interrupt(_ detail:String) {
        if occupied {stop(detail+" Any recorded audio stays on this device.")}
    }
    func play(_ data:Data,at:Double=0,until:Double?=nil) {
        guard !mic.recording,!mic.paused else {return}
        stop()
        do {
            let audio=try AVAudioPlayer(data:data)
            try AVAudioSession.sharedInstance().setCategory(.playback,mode:.spokenAudio)
            try AVAudioSession.sharedInstance().setActive(true)
            audio.currentTime=min(max(0,at),audio.duration)
            guard audio.play() else {throw CarryIssue.storage}
            player=audio;playing=true;phase="Playing"
            task=Task { [weak self] in
                while audio.isPlaying,!Task.isCancelled,audio.currentTime<(until ?? .infinity) {try? await Task.sleep(for:.milliseconds(55))}
                if !Task.isCancelled {self?.stop()}
            }
        } catch {stop("This audio could not be played. Your words are still available.")}
    }
    func speak(_ words:String,language:String) {
        stop()
        task=Task {
            guard await say(words,language) else {return}
            stop()
        }
    }
    private func say(_ text:String,_ language:String) async->Bool {
        guard !Task.isCancelled else {return false}
        let line=AVSpeechUtterance(string:text)
        line.voice=AVSpeechSynthesisVoice(language:SpeechLanguage.local(language).identifier)
        phase="Reading aloud";playing=true
        speaker.speak(line)
        try? await Task.sleep(for:.milliseconds(150))
        while speaker.isSpeaking,!Task.isCancelled {try? await Task.sleep(for:.milliseconds(80))}
        guard !Task.isCancelled else {return false}
        playing=false
        return true
    }
    func record(_ desk:Desk,_ draft:VoiceDraft,retake:Bool=false) {
        guard !occupied else {return}
        stop()
        task=Task {_ = await begin(desk,draft,retake:retake)}
    }
    private func begin(_ desk:Desk,_ draft:VoiceDraft,retake:Bool=false) async->Bool {
        let token=generation
        guard !Task.isCancelled,let login=desk.session,!login.expired,login.owner==draft.item.owner,
              !desk.locked,desk.stored,draft.allowsCapture(in:desk.book,retake:retake) else {return false}
        let inbox=desk.voiceInbox
        mic.clear()
        activeID=draft.id;phase="Waiting for microphone"
        await mic.begin(in:inbox,meter:deadline != nil)
        guard !Task.isCancelled,generation==token else {return false}
        guard let url=mic.location,mic.recording,inbox.owns(url),desk.voiceInbox.folder==inbox.folder,
              desk.session==login,!login.expired,!desk.locked,desk.stored,
              draft.allowsCapture(in:desk.book,retake:retake),desk.editVoice(draft.id,{v in
                  try v.attachTake(url.deletingPathExtension().lastPathComponent,retake:retake)
              }) else {
            stop(mic.reason.isEmpty ? "Couldn’t attach this clip. Check Recovered clips or type an answer.":mic.reason)
            return false
        }
        phase="Listening"
        return true
    }
    func transcribe(_ desk:Desk,_ draft:VoiceDraft,language:String) {
        guard !occupied else {return}
        stop()
        task=Task {_ = await recognize(desk,draft,language);if !Task.isCancelled {stop(notice)}}
    }
    private func recognize(_ desk:Desk,_ draft:VoiceDraft,_ language:String) async->String? {
        guard let url=desk.voiceInbox.shortRecording(draft.turn.recording),!Task.isCancelled else {return nil}
        let started=Date(),token=generation
        activeID=draft.id;phase="Transcribing on this device"
        var result:String?
        let locale=SpeechLanguage.local(language)
        await recognition.transcribe(url,locale:locale) { [weak self,weak desk] words in
            guard let self,self.generation==token,let desk,desk.book.voice(draft.id)?.turn.recording==draft.turn.recording,
                  !desk.locked,desk.session?.expired==false,desk.voiceInbox.owns(url) else {return}
            if self.deadline != nil,VoiceGate.stop(words.text) {result=words.text;return}
            let line=VoiceLine(text:words.text,by:"On this device",at:Date().alertMS,parts:words.parts,
                               delay:Date().timeIntervalSince(started),recording:draft.turn.recording)
            if desk.editVoice(draft.id,{try $0.addLine(line)}) {result=words.text}
            else {self.notice="Couldn’t save more versions. The recording is still here."}
        }
        while recognition.working,!Task.isCancelled,Date().timeIntervalSince(started)<60 {try? await Task.sleep(for:.milliseconds(100))}
        guard generation==token,!Task.isCancelled else {return nil}
        if recognition.working {recognition.cancel();notice="Transcription took too long. Keep the clip or type your answer."}
        if !recognition.issue.isEmpty {notice=recognition.issue}
        return result
    }
    func handsFree(_ desk:Desk,ids:[String],minutes:Int,language:String) {
        guard !occupied,!desk.locked,desk.stored,desk.session?.expired==false,[2,5].contains(minutes),let first=desk.book.voice(ids.first),
              (2...12).contains(ids.count),Set(ids).count==ids.count else {return}
        stop()
        let end=Date().addingTimeInterval(TimeInterval(minutes*60))
        deadline=end
        clock=Task { [weak self] in
            try? await Task.sleep(for:.seconds(minutes*60))
            if !Task.isCancelled {self?.stop("Time is up. Your answers are saved here.")}
        }
        task=Task {
            for id in ids {
                guard !Task.isCancelled,Date()<end,let draft=desk.book.voice(id),draft.item.space==first.item.space,
                      draft.allowsCapture(in:desk.book,retake:false),draft.words.isEmpty,
                      !desk.locked,desk.stored,desk.session?.expired==false else {break}
                activeID=id
                guard await say(draft.item.prompt,language),await begin(desk,draft) else {break}
                var gate=VoiceGate(limit:end.timeIntervalSinceNow)
                var outcome=VoiceGate.Result.listening
                while mic.recording,!Task.isCancelled,outcome == .listening {
                    try? await Task.sleep(for:.milliseconds(120))
                    outcome=gate.observe(seconds:mic.elapsed,power:mic.power())
                }
                guard !Task.isCancelled else {return}
                mic.stop()
                guard outcome == .answer,let recorded=desk.book.voice(id) else {
                    stop(outcome == .silence ? "No voice detected. Check the clip or type your answer.":"Stopped. Check your last clip.")
                    return
                }
                guard let text=await recognize(desk,recorded,language) else {break}
                if VoiceGate.stop(text) {stop("Stopped by voice. You can remove the last clip.");return}
                guard await say(text,language) else {break}
            }
            if !Task.isCancelled {stop(notice.isEmpty ? "Session ended. Review each answer before sending.":notice)}
        }
    }
}
