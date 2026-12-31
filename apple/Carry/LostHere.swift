import Foundation

struct LectureValue:Codable,Equatable {
    struct Passage:Codable,Equatable {
        let block:String
        let start,end:Int
    }
    struct Slide:Codable,Equatable {let file,revision:String;let part:Int}
    struct Audio:Codable,Equatable {let file,revision:String}
    struct Region:Codable,Equatable {
        let page,stamp:String
        let x,y,width,height:Int
        func current(_ sheet:InkPage)->Bool {
            sheet.id==page && sheet.stamp==stamp && !sheet.removed &&
                (1...1000).contains(width) && (1...1000).contains(height) &&
                (0...1000-width).contains(x) && (0...1000-height).contains(y)
        }
    }
    var title="Lost Here"
    var question=""
    var revision:Int
    var time=0
    var before=8000
    var after=16000
    var passage:Passage?
    var ink:Region?
    var slide:Slide?
    var page:Int?
    var audio:Audio?
    var recordedHere:Bool?
    var transcript:String?
    var start:Double {Double(max(0,time-before))/1000}
    var end:Double {Double(time+after)/1000}
    var timestamp:String {String(format:"%02d:%02d.%01d",time/60000,(time/1000)%60,(time/100)%10)}
    var valid:Bool {
        !title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && title.utf16.count<=140 && question.utf16.count<=1000 &&
        (0...86_400_000).contains(time) && (0...120_000).contains(before) && (1...120_000).contains(after) &&
        (transcript?.utf16.count ?? 0)<=3500 && (transcript==nil || audio != nil || recordedHere==true)
    }
    func selected(_ n:Note)->String? {
        guard revision==n.revision,let p=passage,let text=n.textBlock(p.block)?.text,p.start>=0,p.start<p.end,
              p.end<=text.utf16.count,p.end-p.start<=4000,
              (text as NSString).rangeOfComposedCharacterSequences(for:NSRange(location:p.start,length:p.end-p.start))==NSRange(location:p.start,length:p.end-p.start),
              let range=Range(NSRange(location:p.start,length:p.end-p.start),in:text) else {return nil}
        return String(text[range])
    }
    mutating func select(_ block:String,text:String,selection:String?=nil)throws {
        let target=selection?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        let span:String
        if target.isEmpty {
            var prefix=String(text.prefix(4000))
            while prefix.utf16.count>4000 {prefix.removeLast()}
            span=prefix
        }else {span=target}
        guard span.utf16.count<=4000,!span.isEmpty,let index=text.range(of:span,options:.literal) else {throw CarryIssue.unconfirmed}
        let range=NSRange(index,in:text)
        passage=Passage(block:block,start:range.location,end:NSMaxRange(range))
    }
    func segment(_ words:SpokenWords)->String? {
        let matches=words.parts.filter{$0.at<end && $0.at+$0.length>=start}.map(\.words).joined(separator:" ")
        guard !matches.isEmpty,matches.utf16.count<=3500 else {return nil}
        return matches
    }
    func fields()throws->SectionBlock {
        guard valid else {throw CarryIssue.unconfirmed}
        return try JSONDecoder().decode(SectionBlock.self,from:JSONEncoder().encode(self))
    }
}
struct Explanation:Codable,Equatable {
    struct Proof:Codable,Equatable {let kind,text,location:String}
    struct Prior:Codable,Equatable {let block,text:String}
    let engine:String
    let edition:Int
    let at:Int64
    let source:Proof
    let concept,prerequisite,explanation,example,prompt,expected,check:String
    let prior:Prior?
}
struct LessonAttempt:Codable,Equatable,Identifiable {
    let operation:String
    let at:Int64
    let edition:Int
    let answer,outcome,feedback:String
    var id:String {operation}
}
struct LectureMarker:Codable,Equatable,Identifiable {
    struct Transcript:Codable,Equatable {let at:Int64;let text:String;let time:Int}
    let id,space,note:String
    let version,edition:Int
    let created,updated:Int64
    let value:LectureValue
    let original,state:String
    let lesson:Explanation?
    let problem,merged:String?
    let attempts:[LessonAttempt]
    let transcripts:[Transcript]?
    let undo:Bool
    var label:String {
        switch state {
        case "ready":return "Explanation ready"
        case "attention":return "Needs context"
        case "changed":return "Compare material"
        case "answered":return "Checked"
        case "trash":return "In Trash"
        default:return "Saved"
        }
    }
    func current(in book:Notebook)->Bool {
        guard state != "changed",state != "trash",let original=book.note(note),original.space==space,
              original.revision==value.revision,book.draft(note)==nil else {return false}
        let files=book.account?.library?.files ?? []
        if let slide=value.slide,!files.contains(where:{$0.file==slide.file && $0.revision==slide.revision && $0.space==space}) {return false}
        if let clip=value.audio,!files.contains(where:{$0.file==clip.file && $0.revision==clip.revision && $0.space==space}) {return false}
        if let ink=value.ink,original.pages?.contains(where:ink.current) != true {return false}
        return true
    }
}
struct LectureDraft:Codable,Equatable,Identifiable {
    let id,space,note:String
    var version:Int
    var value:LectureValue
    var recording:String?
    var confirmedWindow:LectureWindow?
    var preview:LectureTextPreview?
}
struct LectureClip:Codable,Equatable,Identifiable {
    let id,note,space:String
    var at=Date()
    var operation=newID()
    var file=newID()
    var checksum:String?
}
struct LessonCall:Codable,Equatable {
    let action,operation,owner,space,note:String
    let command:SectionBlock
}
struct LessonPost:Codable,Equatable,Identifiable {
    let call:LessonCall
    var device:String
    var problem:String?
    var check:PracticeFeedback?
    var id:String {call.operation}
    var target:String {call.command["marker"]?.string ?? call.command["card"]?.string ?? ""}
    var version:Int {call.command["version"]?.integer ?? 0}
    var label:String {call.action=="lecture" ? "Lost Here":"Practice"}
}
struct SchoolJournal:Codable {
    let owner:String
    var local:[LectureDraft]=[]
    var clips:[LectureClip]=[]
    var recordings:[String:String]=[:]
    var pending:[LessonPost]=[]
    var session:PracticeSession?
    var drafts:[String:PracticeDraft]?
    var held:[LessonPost]?
    func valid(_ account:Account?)->Bool {
        owner==account?.owner && Set(local.map(\.id)).count==local.count &&
        (drafts ?? [:]).allSatisfy{key,d in d.owner==owner && key==d.card && d.answer.utf16.count<=2000 && UUID(uuidString:key) != nil} &&
        (pending+(held ?? [])).allSatisfy{$0.call.owner==owner && ["lecture","practice"].contains($0.call.action) &&
            UUID(uuidString:$0.target) != nil && UUID(uuidString:$0.id) != nil} &&
        clips.allSatisfy{UUID(uuidString:$0.id) != nil}
    }
}
extension Notebook {
    var school:SchoolJournal {
        get {schoolStore ?? SchoolJournal(owner:owner)}
        set {schoolStore=newValue}
    }
    var markers:[LectureMarker] {
        (account?.library?.lectures ?? []).filter{v in
            note(v.note)?.space==v.space && account?.spaces.contains(where:{$0.id==v.space})==true
        }
    }
    func marker(_ id:String?)->LectureMarker? {markers.first{$0.id==id}}
    func localMoment(_ id:String?)->LectureDraft? {school.local.first{$0.id==id}}
    func waitingLesson(_ id:String?)->LessonPost? {school.pending.first{$0.target==id}}
    mutating func markMoment(note id:String,at time:Double,clip:String?=nil,passage:LectureValue.Passage?=nil,
                             ink:LectureValue.Region?=nil,page:Int?=nil)throws->String {
        guard let n=note(id),draft(id)==nil,let account,account.spaces.contains(where:{$0.id==n.space}),time.isFinite,
              (0...86_400).contains(time),clip==nil || school.clips.contains(where:{$0.id==clip && $0.note==id && $0.space==n.space}) else {
            throw CarryIssue.service("lecture","Choose a saved lecture note in this project.")
        }
        let key=newID()
        let value=LectureValue(revision:n.revision,time:Int((time*1000).rounded()),passage:passage,ink:ink,page:page,
                               recordedHere:clip==nil ? nil:true)
        school.local.insert(LectureDraft(id:key,space:n.space,note:id,version:0,value:value,recording:clip),at:0)
        if let clip {school.recordings[key]=clip}
        return key
    }
    mutating func queueLesson(_ action:String="lecture",space:String,note id:String,command:SectionBlock,op:String=newID())throws {
        guard let account,account.spaces.contains(where:{$0.id==space}),note(id)?.space==space,school.valid(account) else {throw CarryIssue.wrongAccount}
        let call=LessonCall(action:action,operation:op,owner:owner,space:space,note:id,command:command)
        let waiting=LessonPost(call:call,device:account.device)
        guard !waiting.target.isEmpty,waitingLesson(waiting.target)==nil else {throw CarryIssue.unconfirmed}
        school.pending.append(waiting)
    }
    mutating func queueMoment(_ draft:LectureDraft,explain:Bool)throws {
        guard draft.canSend else {throw CarryIssue.service("lecture",String(localized:"Review the transcript and playback time before sending."))}
        guard draft==localMoment(draft.id),note(draft.note)?.revision==draft.value.revision,self.draft(draft.note)==nil else {
            throw CarryIssue.service("changed","Review the latest note before sending your question.")
        }
        try queueLesson(space:draft.space,note:draft.note,command:[
            "kind":.string("save"),"marker":.string(draft.id),"version":.int(draft.version),
            "value":.object(try draft.value.fields()),"explain":.bool(explain)])
    }
    mutating func setLessonAside(_ rejected:LessonPost)throws {
        guard rejected.call.owner==owner,rejected.problem != nil,school.pending.contains(rejected) else {throw CarryIssue.unconfirmed}
        if rejected.call.command.kind != "save" {
            var copies=school.held ?? []
            copies.append(rejected)
            school.held=copies
        }
        school.pending.removeAll{$0.id==rejected.id}
        ledger.entries.removeValue(forKey:rejected.id)
    }
    mutating func acceptLesson(_ post:LessonPost,_ reply:Reply)throws {
        let c=post.call
        guard let account,let data=reply.data,let receipt=reply.receipt,account.owner==c.owner,account.device==post.device,
              data.owner==c.owner,data.device==post.device,school.pending.contains(post),receipt.operation==post.id,
              receipt.space==c.space,receipt.note==c.note else {throw CarryIssue.unconfirmed}
        if c.action=="practice" {
            guard receipt.practice==post.target,receipt.practiceVersion==post.version+1 else {throw CarryIssue.unconfirmed}
        } else {
            guard c.action=="lecture",receipt.lecture==post.target,receipt.lectureVersion==post.version+1 else {throw CarryIssue.unconfirmed}
        }
        try accept(data)
        school.pending.removeAll{$0.id==post.id}
        if c.command.kind=="save" {school.local.removeAll{$0.id==post.target}}
        if c.action=="practice" && c.command.kind=="forget" {school.drafts?[post.target]=nil}
        if c.command.kind=="erase" {school.recordings.removeValue(forKey:post.target)}
    }
}
