import Foundation

struct LectureWindow:Codable,Equatable {
    let time,before,after:Int
    let audio:LectureValue.Audio?
    let recordedHere:Bool
    init(_ value:LectureValue) {
        time=value.time;before=value.before;after=value.after
        audio=value.audio;recordedHere=value.recordedHere==true
    }
    var timestamp:String {String(format:"%02d:%02d.%01d",time/60000,(time/1000)%60,(time/100)%10)}
}

struct LectureTextPreview:Codable,Equatable {
    let window:LectureWindow
    let text:String
}

extension LectureDraft {
    var needsTimingCheck:Bool {
        value.transcript != nil && (confirmedWindow.map{$0 != LectureWindow(value)} ?? false)
    }
    var canSend:Bool {value.valid && !needsTimingCheck && preview==nil}

    // Old notebooks have no separate time receipt. Bind their existing
    // words to the previous window on the first edit that moves it.
    mutating func trackWindowChange(from original:LectureDraft) {
        if value.transcript==nil {confirmedWindow=nil}
        else if original.value.transcript != nil,confirmedWindow==nil,
                LectureWindow(value) != LectureWindow(original.value) {
            confirmedWindow=original.confirmedWindow ?? LectureWindow(original.value)
        }
    }
    mutating func confirmWindow()throws {
        guard value.valid,value.transcript != nil,preview==nil else {throw CarryIssue.unconfirmed}
        confirmedWindow=LectureWindow(value)
    }
    mutating func preparePreview(_ words:SpokenWords)throws {
        guard value.recordedHere==true,recording != nil,let text=value.segment(words) else {throw CarryIssue.unconfirmed}
        preview=LectureTextPreview(window:LectureWindow(value),text:text)
    }
    mutating func acceptPreview()throws {
        guard let candidate=preview,candidate.window==LectureWindow(value),
              candidate.text.utf16.count<=3500,!candidate.text.isEmpty else {throw CarryIssue.unconfirmed}
        value.transcript=candidate.text
        confirmedWindow=candidate.window
        preview=nil
    }
}

extension LectureValue {
    static func matches(_ words:String,in paragraph:String,limit:Int)->[EvidencePassage] {
        let query=words.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !query.isEmpty,query.utf16.count<=4000 else {return []}
        return EvidencePassage.choices([.init(label:"",text:paragraph,line:1)],query:query,limit:limit,literal:true)
    }
    mutating func choose(_ result:EvidencePassage,in text:String,block:String,words:String)throws {
        let start=result.id.start,end=result.id.end
        guard start>=0,end>start,end<=text.utf16.count,end-start<=4000,
              (text as NSString).rangeOfComposedCharacterSequences(for:NSRange(location:start,length:end-start))==NSRange(location:start,length:end-start),
              let range=Range(NSRange(location:start,length:end-start),in:text),
              text[range].utf16.elementsEqual(words.trimmingCharacters(in:.whitespacesAndNewlines).utf16) else {
            throw CarryIssue.unconfirmed
        }
        passage=Passage(block:block,start:start,end:end)
    }
}

extension Notebook {
    func selectedLecturePassage(_ source:Note)->LectureValue.Passage? {
        guard selected==source.id,draft(source.id)==nil,
              note(source.id)?.revision==source.revision,let position=documentCursor?[source.id],
              let paragraph=source.textBlock(position.block) else {return nil}
        let location=position.selection.start,length=position.selection.length
        guard (1...4000).contains(length),location>=0,location<=paragraph.text.utf16.count-length,
              (paragraph.text as NSString).rangeOfComposedCharacterSequences(for:NSRange(location:location,length:length))==NSRange(location:location,length:length),
              let range=Range(NSRange(location:location,length:length),in:paragraph.text),
              !paragraph.text[range].trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {return nil}
        return LectureValue.Passage(block:paragraph.id,start:location,end:location+length)
    }
}

extension Desk {
    private func otherLectureClips()throws->Set<String> {
        guard let session,!session.expired,!locked,stored,session.owner==book.owner else {throw CarryIssue.wrongAccount}
        var keys=Set<String>()
        for slot in try files.otherWindows(session) {
            guard let peer=try siblingBook(slot,session:session),peer.account?.owner==session.owner else {throw CarryIssue.storage}
            keys.formUnion(peer.school.recordings.values)
            keys.formUnion(peer.school.clips.map(\.id))
            keys.formUnion(peer.school.local.compactMap(\.recording))
        }
        return keys
    }

    func recoveredLectureClips()throws->[URL] {
        var known=try otherLectureClips()
        known.formUnion(book.school.clips.map(\.id))
        known.formUnion(book.school.recordings.values)
        known.formUnion(book.school.local.compactMap(\.recording))
        return try lectureInbox.recordings().filter{url in
            let key=url.deletingPathExtension().lastPathComponent
            return !known.contains(key) && lectureInbox.shortRecording(key)==url
        }
    }

    func removeLectureRecording(_ url:URL)throws {
        let key=url.deletingPathExtension().lastPathComponent
        guard lectureInbox.shortRecording(key)==url,try !otherLectureClips().contains(key) else {throw CarryIssue.unconfirmed}
        guard changeBook({b in
            b.school.clips.removeAll{$0.id==key}
            b.school.recordings=b.school.recordings.filter{$0.value != key}
            for i in b.school.local.indices where b.school.local[i].recording==key {
                b.school.local[i].recording=nil
            }
        }) else {throw CarryIssue.storage}
        try FileManager.default.removeItem(at:url)
    }
}
