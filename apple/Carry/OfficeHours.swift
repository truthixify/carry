import Foundation

struct OfficeLink:Equatable {
    let code:String
    init?(_ url:URL,scheme:String=Service.callback) {
        guard !scheme.isEmpty,let u=URLComponents(url:url,resolvingAgainstBaseURL:false),
              u.scheme==scheme,u.host=="hours",u.port==nil,u.user==nil,u.password==nil,u.fragment==nil,u.query==nil else {return nil}
        let p=u.percentEncodedPath.components(separatedBy:"/")
        guard p.count==2,p.first=="",let key=p.last,UUID(uuidString:key) != nil else {return nil}
        self.code=key.lowercased()
    }
    static func url(_ code:String?,scheme:String=Service.callback)->URL? {
        guard let code,UUID(uuidString:code) != nil,!scheme.isEmpty else {return nil}
        return URL(string:scheme+"://hours/"+code.lowercased())
    }
}

enum OfficeLocation:Equatable,Hashable {
    case index,room(String),visit(String),locate(String,Int,String)
    var code:String? {if case let .visit(id)=self {return id};return nil}
    var fetch:SectionBlock {
        switch self {
        case .index:return ["kind":.string("list")]
        case .room(let id):return ["kind":.string("studio"),"room":.string(id)]
        case .visit(let code):return ["kind":.string("visit"),"code":.string(code)]
        case .locate(let id,let revision,_):return ["kind":.string("locate"),"group":.string(id),"revision":.int(revision)]
        }
    }
}
struct OfficeFact:Codable,Equatable,Identifiable {
    var id=newID()
    var question=""
    var aliases:[String]=[]
    var statement=""
    var source=""
    var valid:Bool {
        func text(_ s:String,_ n:Int)->Bool {s.utf16.count<=n && !s.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}
        return UUID(uuidString:id) != nil && text(question,240) && text(statement,1200) && text(source,240) &&
            aliases.count<=5 && aliases.allSatisfy{text($0,240)}
    }
    var fields:SectionBlock {
        ["id":.string(id),"question":.string(question),"aliases":.strings(aliases),"statement":.string(statement),"source":.string(source)]
    }
}
struct OfficeBoard:Codable,Equatable {
    var title=""
    var facts=[OfficeFact()]
    var expires=Date().addingTimeInterval(7*86400).alertMS
    var policy="published"
    var days=7
    var edition:Int?
    var valid:Bool {
        !title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && title.utf16.count<=100 &&
            ["published","owner"].contains(policy) && [1,7,30].contains(days) &&
            (1...20).contains(facts.count) && Set(facts.map(\.id)).count==facts.count && facts.allSatisfy(\.valid)
    }
    var fields:SectionBlock {
        ["title":.string(title),"facts":.list(facts.map{.object($0.fields)}),"expires":.int(Int(expires)),
         "policy":.string(policy),"days":.int(days)]
    }
}
struct OfficeDraft:Codable,Equatable,Identifiable {
    var id=newID()
    let owner:String
    var space:String
    var version=0
    var operation=newID()
    var value=OfficeBoard()
    var command:SectionBlock {
        ["kind":.string("publish"),"space":.string(space),"room":.string(id),"version":.int(version),
         "operation":.string(operation),"value":.object(value.fields)]
    }
}
struct VisitorDraft:Codable,Equatable,Identifiable {
    let id,owner:String
    var operation=newID()
    let edition:Int
    var question=""
    var days=1
    var personal=false
    init(owner:String,code:String,edition:Int){
        self.id=Self.key(owner,code);self.owner=owner;self.edition=edition
    }
    static func key(_ owner:String,_ code:String)->String {Data(("office-question/"+owner+"/"+code).utf8).sha256}
    func submit(_ code:String)throws->SectionBlock {
        guard id==Self.key(owner,code),!question.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,question.utf16.count<=1600 else {throw CarryIssue.unconfirmed}
        return ["kind":.string("ask"),"code":.string(code),"operation":.string(operation),"edition":.int(edition),
                "question":.string(question),"personal":.bool(personal),"days":.int(days)]
    }
}
struct OfficeJournal:Codable {
    let owner:String
    var publications:[OfficeDraft]=[]
    var questions:[VisitorDraft]=[]
    func valid(_ account:Account?)->Bool {
        owner==account?.owner && publications.allSatisfy{$0.owner==owner && UUID(uuidString:$0.id) != nil} &&
          questions.allSatisfy{$0.owner==owner && $0.id.count==64} &&
          Set(publications.map(\.id)).count==publications.count && Set(questions.map(\.id)).count==questions.count
    }
}
extension Notebook {
    var office:OfficeJournal {
        get {officeStore ?? OfficeJournal(owner:owner)}
        set {officeStore=newValue}
    }
    mutating func keepOffice(_ draft:OfficeDraft)throws {
        guard draft.owner==owner,account?.spaces.contains(where:{$0.id==draft.space})==true else {throw CarryIssue.wrongAccount}
        office.publications.removeAll{$0.id==draft.id}
        office.publications.insert(draft,at:0)
    }
    mutating func keepQuestion(_ draft:VisitorDraft)throws {
        guard draft.owner==owner,account?.owner==owner else {throw CarryIssue.wrongAccount}
        office.questions.removeAll{$0.id==draft.id}
        if !draft.question.isEmpty {office.questions.insert(draft,at:0)}
    }
}
struct OfficeMember:Decodable,Identifiable {
    let id,label:String
    let version:Int
    let blocked,muted,reported:Bool
}
struct OfficeQuestion:Decodable,Identifiable {
    let id,question,state:String
    let at,expires:Int64
    var reply,source,fact:String?
    var sent:Int64?
    var flag:Bool?
    var member,group:String?
}
struct OfficeGroup:Decodable,Identifiable {
    let id,state:String
    let revision:Int
    let answer,source:String?
    let approved:Int64?
    let questions:[OfficeQuestion]
    var waiting:[OfficeQuestion] {questions.filter{$0.state=="queued"}}
    var status:String {
        switch state {
        case "draft":return "Needs approval"
        case "approved":return "Approved · ready to send"
        case "partial":return "Retry undelivered replies"
        case "sent":return "Delivered"
        case "declined":return "Declined"
        default:return "Needs an answer"
        }
    }
}
struct OfficeRoom:Decodable,Identifiable {
    let id,space,state,title:String
    let version,edition,open:Int
    let expires:Int64
    var code:String?
    var board:OfficeBoard?
    var members:[OfficeMember]?
    var groups:[OfficeGroup]?
    var individual:[OfficeQuestion]?
    var held:Bool?

    func member(_ q:OfficeQuestion)->OfficeMember? {members?.first{$0.id==q.member}}
    func command(_ kind:String,fields:SectionBlock=[:],operation:String=newID())->SectionBlock {
        var body=fields
        body["kind"] = .string(kind);body["room"] = .string(id);body["version"] = .int(version);body["operation"] = .string(operation)
        return body
    }
    func decision(_ kind:String,_ g:OfficeGroup,_ targets:Set<String>,answer:String?=nil,source:String?=nil)->SectionBlock {
        var body:SectionBlock=["group":.string(g.id),"revision":.int(g.revision),"recipients":.strings(targets.sorted())]
        if let answer {body["answer"] = .string(answer)}
        if let source {body["source"] = .string(source)}
        return command(kind,fields:body)
    }
}
struct VisitorPage:Decodable {
    let code:String
    let board:OfficeBoard
    let own:[OfficeQuestion]
    func change(_ q:OfficeQuestion,kind:String)->SectionBlock {
        ["kind":.string(kind),"code":.string(code),"edition":.int(board.edition ?? 0),"question":.string(q.id),"operation":.string(newID())]
    }
}
struct OfficeCall:Encodable {
    let action="office"
    let owner:String
    let command:SectionBlock
}
struct OfficeReply:Decodable {
    let owner,device:String
    let operation:String?
    let at:Int64
    let rooms:[OfficeRoom]?
    let studio:OfficeRoom?
    let visit:VisitorPage?
    func accepts(_ call:OfficeCall,account:Account)->Bool {
        let c=call.command
        guard owner==call.owner,owner==account.owner,device==account.device,operation==c["operation"]?.string else {return false}
        func current(_ r:OfficeRoom)->Bool {account.spaces.contains{$0.id==r.space}}
        if let code=c["code"]?.string {
            guard studio==nil,rooms==nil,let v=visit,v.code==code,v.board.valid,v.board.expires>at,let edition=v.board.edition,
                  c["edition"]==nil || c["edition"]?.integer==edition else {return false}
            return v.own.allSatisfy{$0.member==nil && $0.group==nil && $0.expires>at}
        }
        guard visit==nil else {return false}
        if c.kind=="list" {return studio==nil && rooms?.allSatisfy(current)==true}
        guard rooms==nil,let s=studio,current(s) else {return false}
        if c.kind=="locate" {return s.groups?.contains(where:{$0.id==c["group"]?.string && $0.revision==c["revision"]?.integer})==true}
        return s.id==c["room"]?.string && (c["space"]==nil || c["space"]?.string==s.space)
    }
}
