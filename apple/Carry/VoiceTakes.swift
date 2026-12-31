import Foundation
import AVFAudio

extension VoiceDraft {
    var takes:[String] {[turn.recording,otherTake].compactMap{$0}}
    var validTakes:Bool {
        (otherTake==nil || turn.recording != nil) && Set(takes).count==takes.count &&
        takes.allSatisfy{UUID(uuidString:$0) != nil}
    }
    var canChangeTake:Bool {
        validTakes && canEdit && submission==nil && remoteEdition==nil
    }
    func allowsCapture(in book:Notebook,retake:Bool)->Bool {
        canChangeTake && (turn.recording != nil)==retake && otherTake==nil && problem(book)==nil &&
        item.visible(in:book) && book.voice(id)?.takes==takes && book.voice(id)?.canChangeTake==true
    }
    mutating func attachTake(_ key:String,retake:Bool)throws {
        guard UUID(uuidString:key) != nil,canChangeTake,!takes.contains(key),otherTake==nil,
              (turn.recording != nil)==retake else {throw CarryIssue.unconfirmed}
        if retake {otherTake=key} else {turn.recording=key}
    }
    mutating func selectOtherTake()throws {
        guard canChangeTake,let picked=otherTake else {throw CarryIssue.unconfirmed}
        otherTake=turn.recording
        turn.recording=picked
    }
    mutating func detachTake(_ key:String)throws {
        guard canChangeTake,takes.contains(key) else {throw CarryIssue.unconfirmed}
        if turn.recording==key {turn.recording=otherTake}
        otherTake=nil
    }
}

extension Desk {
    private func sameVoice(_ draft:VoiceDraft)->Bool {
        !locked && stored && session?.owner==draft.item.owner && session?.expired==false &&
        book.voice(draft.id)==draft
    }

    @discardableResult
    func chooseOtherTake(_ expected:VoiceDraft)->Bool {
        guard sameVoice(expected),expected.problem(book)==nil,expected.canChangeTake,
              voiceInbox.shortRecording(expected.otherTake) != nil else {return false}
        return editVoice(expected.id){try $0.selectOtherTake()}
    }

    // The inbox is shared by this account's windows. An interrupted capture
    // is recoverable only if no window has attached it to an answer.
    private func retainedTakes()throws->Set<String> {
        guard let session,!session.expired,!locked,stored,session.owner==book.owner else {throw CarryIssue.wrongAccount}
        var keys=Set(book.voiceDrafts.flatMap(\.takes))
        for slot in try files.otherWindows(session) {
            guard let sibling=try siblingBook(slot,session:session),sibling.account?.owner==session.owner else {
                throw CarryIssue.storage
            }
            keys.formUnion(sibling.voiceDrafts.flatMap(\.takes))
        }
        return keys
    }
    func recoveredVoiceClips()throws->[URL] {
        let retained=try retainedTakes()
        return try voiceInbox.recordings().filter{url in
            let key=url.deletingPathExtension().lastPathComponent
            return !retained.contains(key) && voiceInbox.shortRecording(key)==url
        }
    }
    func removeRecoveredVoice(_ url:URL)throws {
        guard voiceInbox.owns(url),try recoveredVoiceClips().contains(url) else {throw CarryIssue.unconfirmed}
        try FileManager.default.removeItem(at:url)
    }
    private func removeUnreferencedTakes(_ keys:[String]) {
        do {
            let reserved=try retainedTakes()
            for key in keys where !reserved.contains(key) {
                if let url=voiceInbox.shortRecording(key) {try FileManager.default.removeItem(at:url)}
            }
        } catch {message=String(localized:"Check Recovered clips for any recording that could not be removed.")}
    }

    @discardableResult
    func removeVoiceTake(_ expected:VoiceDraft,key:String)->Bool {
        guard sameVoice(expected),expected.canChangeTake,expected.takes.contains(key),
              editVoice(expected.id,{try $0.detachTake(key)}) else {return false}
        removeUnreferencedTakes([key])
        return true
    }
    @discardableResult
    func deleteVoiceHere(_ expected:VoiceDraft)->Bool {
        guard sameVoice(expected),expected.pending==nil,
              changeBook({$0.voiceDrafts.removeAll{$0.id==expected.id}}) else {return false}
        removeUnreferencedTakes(expected.takes)
        voiceSelection=nil
        return true
    }
}


// A voice memo is a new local take. Copy just its audio into a fresh M4A
// so that unrelated tracks, file tags and the source URL stay out of sync.
struct ImportedVoiceTake:Sendable {
    let name:String
    let data:Data
    let seconds:Int
    init(url:URL)throws {
        guard url.isFileURL,url.pathExtension.lowercased()=="m4a" else {throw PickedSource.Problem.type}
        let picked=try PickedSource.read(url)
        let folder=FileManager.default.temporaryDirectory.appending(path:newID(),directoryHint:.isDirectory)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false,
            attributes:[.protectionKey:FileProtectionType.complete])
        let original=folder.appending(path:"original.m4a"),copy=folder.appending(path:"answer.m4a")
        defer {try? FileManager.default.removeItem(at:folder)}
        try picked.bytes.write(to:original,options:[.completeFileProtection,.withoutOverwriting])
        let input=try AVAudioFile(forReading:original)
        let format=input.processingFormat
        guard format.sampleRate.isFinite,(8000...48000).contains(format.sampleRate),
              (1...2).contains(format.channelCount),
              (0.2...600).contains(Double(input.length)/format.sampleRate),
              let buffer=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:8192) else {throw PickedSource.Problem.unreadable}
        try Self.copyAudio(input,into:copy,using:buffer)
        let data=try Data(contentsOf:copy)
        guard !data.isEmpty,data.count<=PickedSource.limit else {throw PickedSource.Problem.size}
        let audio=try AVAudioPlayer(data:data)
        guard audio.duration.isFinite,(0.2...600).contains(audio.duration) else {throw PickedSource.Problem.unreadable}
        name=picked.name;self.data=data;seconds=Int(ceil(audio.duration))
    }
    private static func copyAudio(_ source:AVAudioFile,into url:URL,using buffer:AVAudioPCMBuffer)throws {
        let destination=try AVAudioFile(forWriting:url,settings:[
            AVFormatIDKey:Int(kAudioFormatMPEG4AAC),AVSampleRateKey:buffer.format.sampleRate,
            AVNumberOfChannelsKey:Int(buffer.format.channelCount),AVEncoderBitRateKey:64000])
        var remaining=source.length
        while remaining>0 {
            try Task.checkCancellation()
            try source.read(into:buffer,frameCount:AVAudioFrameCount(min(remaining,Int64(buffer.frameCapacity))))
            guard buffer.frameLength>0 else {throw PickedSource.Problem.unreadable}
            try destination.write(from:buffer)
            remaining-=Int64(buffer.frameLength)
        }
    }
}

extension Desk {
    func importVoiceTake(_ audio:ImportedVoiceTake,for expected:VoiceDraft)->Bool {
        let retake=expected.turn.recording != nil
        guard sameVoice(expected),voiceSelection==expected.id,
              expected.allowsCapture(in:book,retake:retake) else {return false}
        let inbox=voiceInbox,key=newID()
        let url=inbox.folder.appending(path:key+".m4a")
        guard inbox.owner==expected.item.owner,inbox.owns(url) else {return false}
        do {
            try inbox.prepare()
            try audio.data.write(to:url,options:[.withoutOverwriting,.completeFileProtection])
            guard editVoice(expected.id,{try $0.attachTake(key,retake:retake)}) else {
                removeUnreferencedTakes([key])
                return false
            }
            return true
        } catch {return false}
    }
}
