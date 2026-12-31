import Foundation
import CryptoKit

struct SpeechAccess:Codable,Equatable {
    let seconds,characters,listenMicros,speakMicros:Int
    func estimate(seconds:Int=0,characters:Int=0)->String {
        String(format:"$%.6f", (Double(seconds)*Double(listenMicros)+Double(characters)*Double(speakMicros))/1_000_000)
    }
}
struct VoiceIndex:Codable,Identifiable,Equatable {
    let id,space,note,block:String
    let revision,version:Int
    let state,language,format:String
    let created,expires:Int64
    let seconds:Double
    let played:Bool?
    let spoken:String?
    var processing:Bool {state=="processing" || spoken=="processing"}
    var status:String {
        switch state {
        case "ready":return "Transcript ready"
        case "queued":return "Stored · waiting for permission"
        case "processing":return "Transcribing"
        case "uncertain":return "Check receipt"
        case "failed":return "Needs your words"
        case "changed":return "Compare source"
        default:return "Stopped"
        }
    }
    func available(_ book:Notebook)->Bool {
        version>0 && expires.asDate>Date() && book.account?.spaces.contains(where:{$0.id==space})==true &&
            book.note(note)?.space==space
    }
}
struct VoiceLine:Codable,Equatable {
    let text,by:String
    let at:Int64
    var parts:[SpokenWords.Fragment]?
    var delay:Double?
    var recording:String?
    var uncertain:[SpokenWords.Fragment] {(parts ?? []).filter{$0.confidence<0.75}}
}
struct SpeechStep:Decodable,Identifiable {
    let operation,kind,state:String
    let at:Int64
    let finished:Int64?
    let seconds,characters,estimatedMicros,bytes:Int?
    let part,reason:String?
    let edition:Int?
    var id:String {operation}
}
struct VoiceTurn:Decodable {
    let info:VoiceIndex
    let target:SectionBlock
    let sha256:String
    let transcripts:[VoiceLine]
    let steps:[SpeechStep]
    let issue:String?
    enum CodingKeys:CodingKey {case target,sha256,transcripts,steps,issue}
    init(from decoder:Decoder)throws {
        info=try VoiceIndex(from:decoder)
        let c=try decoder.container(keyedBy:CodingKeys.self)
        target=try c.decode(SectionBlock.self,forKey:.target)
        sha256=try c.decode(String.self,forKey:.sha256)
        transcripts=try c.decode([VoiceLine].self,forKey:.transcripts)
        steps=try c.decode([SpeechStep].self,forKey:.steps)
        issue=try c.decodeIfPresent(String.self,forKey:.issue)
    }
    var prompt:String {target["prompt"]?.string ?? ""}
    func matches(_ draft:VoiceDraft)->Bool {
        info.id==draft.id && info.note==draft.item.note && info.space==draft.item.space && info.revision==draft.item.revision &&
        info.block==draft.item.block && target==draft.target && (draft.submission.map{$0.sha256==sha256} ?? true)
    }
}
struct VoiceResponse:Decodable {
    let turn:VoiceTurn?
    let data,sha256,operation:String?
    let deleted:Bool?
    func verifiedAudio(_ original:Bool)throws->Data {
        guard let data,data.utf8.count<=11_184_812,let bytes=Data(base64Encoded:data),!bytes.isEmpty,
              VoiceDraft.digest(bytes)==sha256,!original || turn?.sha256==sha256 else {throw CarryIssue.unconfirmed}
        return bytes
    }
}
struct VoiceCall:Encodable {
    let action="voice"
    let owner,space,turn:String
    let command:SectionBlock
}
struct VoiceSubmit:Codable,Equatable {
    let operation:String
    let language,sha256:String
    let days:Int
}
struct VoiceDecision:Codable,Equatable {
    let operation:String
    let command:SectionBlock
}

// Keep only a locator and the receipt for a checked passage. The passage
// itself is read from the project whenever the user opens the reference.
struct AnswerCitation:Codable,Equatable {
    let source:SourceSpot
    let proof:String
    let fact:String?
    let answerDigest:String
    var fields:SectionBlock {
        var data:SectionBlock=["source":.object(source.fields),"proof":.string(proof)]
        data["fact"]=fact.map(Value.string)
        return data
    }
    static func spot(_ value:Value?)->SourceSpot? {
        guard let s=value?.object["source"]?.object,let file=s["file"]?.string,
              let revision=s["revision"]?.string,let part=s["part"]?.integer,part>=0,
              let start=s["start"]?.integer,start>=0,let end=s["end"]?.integer,
              end>start,end-start<=1200 else {return nil}
        return SourceSpot(file:file,revision:revision,part:part,start:start,end:end)
    }
    static func file(_ source:SourceSpot,space:String,in book:Notebook)->FileInfo? {
        guard let found=book.account?.library?.files?.first(where:{
            $0.file==source.file && $0.space==space && $0.revision==source.revision
        }),found.kind != "csv",EvidenceFile(found,space:space,in:book.account) != nil else {return nil}
        return found
    }
    func matches(_ draft:VoiceDraft,in book:Notebook)->Bool {
        book.owner==draft.item.owner && book.memory?.answerCitation==true &&
        book.memory?.excluded.contains(draft.item.space)==false &&
        Self.file(source,space:draft.item.space,in:book) != nil &&
        VoiceDraft.digest(Data(draft.words.utf8))==answerDigest &&
        draft.turn.rewrite.utf8.elementsEqual((draft.item.source+" "+draft.words).utf8)
    }
}

struct VoiceDraft:Codable,Equatable,Identifiable {
    var turn:ShortTurn
    var item:ShortItem {turn.item}
    var id:String {item.id}
    let references:[SectionBlock]
    var created=Date()
    var lines:[VoiceLine]=[]
    var submission:VoiceSubmit?
    var pending:VoiceDecision?
    var remoteEdition:Int?
    var citation:AnswerCitation?
    var archived:Bool=false
    var otherTake:String?
    var target:SectionBlock {
        var data:SectionBlock=["note":.string(item.note),"block":.string(item.block),"revision":.int(item.revision),
            "prompt":.string(item.prompt),"evidence":.list(references.map(Value.object))]
        data["thread"]=item.question.map(Value.object)
        return data
    }
    static func sources(_ item:ShortItem,_ book:Notebook)throws->[SectionBlock] {
        let claims=(book.account?.library?.claims ?? []).filter {
            $0.space==item.space && $0.note==item.note && $0.block==item.block
        }.sorted{$0.id<$1.id}
        guard claims.count<=100 else {throw CarryIssue.unconfirmed}
        return try claims.map {c in
            guard ["valid","kept"].contains(c.state),let current=c.current,let file=c.source["file"]?.string else {throw CarryIssue.unconfirmed}
            return ["file":.string(file),"claim":.string(c.id),"revision":.string(current)]
        }
    }
    init(_ item:ShortItem,in book:Notebook)throws {
        guard item.format == .explanation,item.valid,item.problem(in:book,offline:false)==nil else {throw CarryIssue.unconfirmed}
        turn=ShortTurn(item:item)
        references=try Self.sources(item,book)
    }
    func problem(_ book:Notebook)->String? {
        if let reason=item.problem(in:book,offline:false) {return reason}
        if (try? Self.sources(item,book)) != references {return "The evidence changed. Check the source and start a fresh answer."}
        return nil
    }
    var canEdit:Bool {pending==nil && turn.decision==nil}
    var words:String {turn.response.trimmingCharacters(in:.whitespacesAndNewlines)}
    mutating func addLine(_ line:VoiceLine,replace:Bool=false)throws {
        guard canEdit,!line.text.isEmpty,line.text.utf16.count<=6000,lines.count<40 else {throw CarryIssue.unconfirmed}
        lines.append(line)
        if words.isEmpty || replace {turn.response=line.text}
    }
    static func digest(_ data:Data)->String {SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()}
    func upload(_ bytes:Data,in book:Notebook)throws->VoiceCall {
        guard let submission,SpeechLanguage.connected.contains(submission.language),
              problem(book)==nil,turn.recording != nil,canEdit,
              !bytes.isEmpty,bytes.count<=8*1024*1024,Self.digest(bytes)==submission.sha256 else {throw CarryIssue.unconfirmed}
        let clip:SectionBlock=["format":.string("m4a"),"language":.string(submission.language),
                               "sha256":.string(submission.sha256),"data":.string(bytes.base64EncodedString())]
        return VoiceCall(owner:item.owner,space:item.space,turn:id,command:["kind":.string("submit"),
                   "operation":.string(submission.operation),"consent":.bool(true),"days":.int(submission.days),
                   "clip":.object(clip),"target":.object(target)])
    }
    func proposal(in book:Notebook,linked:VoiceTurn?)throws->VoiceDecision {
        if let pending {return pending}
        guard canEdit,!words.isEmpty,problem(book)==nil else {throw CarryIssue.unconfirmed}
        var result=try turn.proposal()
        guard var proposal=result["proposal"]?.object,var answer=proposal["answer"]?.object else {throw CarryIssue.unconfirmed}
        answer["sources"] = .list(references.map(Value.object))
        if let citation {
            guard citation.matches(self,in:book),var effect=proposal["effect"]?.object,effect.kind=="edit" else {
                throw CarryIssue.unconfirmed
            }
            // Preserve whitespace in the original paragraph exactly.
            effect["text"] = .string(turn.rewrite)
            proposal["effect"] = .object(effect)
            answer["support"] = .object(citation.fields)
        }
        if let edition=remoteEdition {
            guard let linked,linked.info.available(book),linked.matches(self),linked.info.state=="ready",
                  linked.transcripts.count==edition,linked.transcripts.last?.text==words else {throw CarryIssue.unconfirmed}
            answer["voice"] = .object(["turn":.string(id),"edition":.int(edition)])
        }
        proposal["answer"] = .object(answer)
        result["proposal"] = .object(proposal)
        return VoiceDecision(operation:newID(),command:result)
    }
}
extension Notebook {
    var voiceDrafts:[VoiceDraft] {
        get {voices ?? []}
        set {voices=newValue}
    }
    func voice(_ id:String?)->VoiceDraft? {voiceDrafts.first{$0.id==id && $0.item.owner==owner}}
    var validVoices:Bool {
        guard let voices else {return true}
        return Set(voices.map(\.id)).count==voices.count && voices.allSatisfy{v in
            v.item.owner==account?.owner && v.item.valid && v.lines.count<=40 && v.validTakes &&
            (v.pending==nil || v.pending?.command["proposal"]?.object["answer"]?.object["item"]?.string==v.id)
        }
    }
}

// A turn ends at a natural pause, on silence or at a hard limit. This never sends audio.
struct VoiceGate {
    enum Result:Equatable {case listening,answer,silence,finished}
    var heard:Double?
    let limit:Double
    mutating func observe(seconds:Double,power:Float)->Result {
        if seconds>=limit {return .finished}
        if power.isFinite,power > -37 {heard=seconds}
        if let heard,seconds-heard>=1.45 || seconds>=30 {return .answer}
        if heard==nil && seconds>=8 {return .silence}
        return .listening
    }
    static func stop(_ text:String)->Bool {
        let phrase=text.lowercased().split(whereSeparator:{!$0.isLetter}).joined(separator:" ")
        // Match whole commands only, so an answer about a bus stop stays an answer.
        let command=phrase.folding(options:.diacriticInsensitive,locale:Locale(identifier:"en_US_POSIX"))
        return ["stop","stop listening","stop carry","carry stop","finish session","end session",
                "arrete","arrete carry","arreter la session","arrete la session",
                "stopp","stopp carry","sitzung beenden","para","para carry","detener","terminar sesion",
                "fermati","fermati carry","termina sessione","parar","pare","pare carry","encerrar sessao",
                "stoppen","sessie stoppen","توقف","توقف الان","انه الجلسة"].contains(command)
    }
}
