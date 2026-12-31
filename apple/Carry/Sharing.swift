import Foundation

struct ShareCall:WorkspaceCall {
    let action:String
    var owner,operation,space,note:String?
    var revision:Int?
    var access,scope,command,file:SectionBlock?
}

struct Participation:Decodable {
    var address:String
    var invitations:[Invitation]
}
struct Invitation:Decodable,Identifiable {
    let invitation,direction,address,state,role,space:String
    let version:Int
    let expires:Int64
    var note,summary:String?
    var counts:[String:Int]?
    var permissions:[String:Bool]?
    var id:String {invitation}
    var access:SectionBlock {["invitation":.string(invitation),"version":.int(version)]}
    var issued:Bool {direction=="sent"}
    var active:Bool {state=="invited" || state=="joined"}
}
struct SharePlan:Decodable {
    let title,proof:String
    let scope:SectionBlock
    let items:[RoomItem]
    let attachments:[RoomFile]
    let excluded,threads:Int
}
struct RoomItem:Decodable,Identifiable {let id,title:String;let revision:Int}
struct RoomFile:Decodable,Identifiable {
    let file,name,revision,kind:String
    var id:String {file+"@"+revision}
    func reference(_ download:Bool)->SectionBlock {
        ["id":.string(file),"revision":.string(revision),"download":.bool(download)]
    }
}
struct SharedRoom:Decodable {
    let title,role,me,space:String
    let items:[RoomItem]
    var selected:Page?
    var source:FileViewData?
    struct Page:Decodable {
        let id,title:String
        let revision,latest,hidden:Int
        let versions:[Int]
        let blocks:[Paragraph]
        let sheets:[Sheet]
        let threads:[Discussion]
        let attachments:[RoomFile]
        let downloads:Bool
        var editedBy:String?
    }
    struct Sheet:Decodable {let label,preview:String}
    struct Paragraph:Decodable,Identifiable {
        let id,kind,text:String
        func anchor(_ selection:Selection,revision:Int,whole:Bool=false)->SectionBlock? {
            let ns=text as NSString
            let range=whole ? NSRange(location:0,length:ns.length) : selection.range(in:text)
            guard range.length>0,range.length<=16000,Range(range,in:text) != nil else {return nil}
            let quote=ns.substring(with:range)
            guard !quote.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {return nil}
            return ["block":.string(id),"revision":.int(revision),"start":.int(range.location),
                    "end":.int(NSMaxRange(range)),"quote":.string(quote)]
        }
    }
    var canSpeak:Bool {role != "viewer" && selected?.revision==selected?.latest}
}
struct Discussion:Decodable,Identifiable {
    let id:String
    let anchor:SectionBlock
    let resolved:Bool
    let version:Int
    let messages:[Message]
    let history:[Event]
    struct Event:Decodable {
        let at:Int64
        let by,label:String
        var anchor:SectionBlock?
    }
    struct Message:Decodable,Identifiable {
        let id,by,text:String
        let at:Int64
        var imported:Credit?
        var corrections:[Correction]?
        var current:String {corrections?.last?.text ?? text}
        struct Credit:Decodable {
            let label,origin:String
            var when:Int64?
        }
        struct Correction:Decodable {let at:Int64;let text:String}
    }
}
struct SharedTarget:Identifiable {
    var id=newID()
    var space:String
    var note:String?
    var access:SectionBlock?
    func call(_ owner:String,_ revision:Int?=nil,_ file:SectionBlock?=nil)->ShareCall {
        ShareCall(action:"sharedContent",owner:owner,space:space,note:note,revision:revision,access:access,file:file)
    }
    func command(_ kind:String,_ values:SectionBlock=[:])->SectionBlock {
        var c=values
        c["kind"] = .string(kind)
        c["space"] = .string(space)
        c["note"] = note.map(Value.string)
        c["access"] = access.map(Value.object)
        return c
    }
}
// No cached member document or original paragraph belongs in a device journal.
struct Contribution:Identifiable,Codable {
    var id=newID()
    let owner,device:String
    let space,note,block:String
    let access:SectionBlock
    let base:Int
    var text=""
    func belongs(_ a:Account?)->Bool {a?.owner==owner && a?.device==device}
    var request:ShareCall {
        let target=SharedTarget(space:space,note:note,access:access)
        return ShareCall(action:"collaborate",owner:owner,operation:id,
            command:target.command("edit",["block":.string(block),"text":.string(text),"base":.int(base)]))
    }
}
let shareRoles=["viewer","commenter","editor"]
let shareFlags=[("files","Linked local file previews"),("downloads","Download originals"),
    ("recordings","Include recordings"),("history","Earlier note revisions"),("feedback","Existing feedback, including private questions")]
func shareDescription(_ role:String)->String {
    switch role {
    case "transfer":return "Acceptance transfers sole ownership. Existing access and invitations end. Jobs and connections stay behind."
    case "commenter":return "Read, ask a question, reply and correct your own messages."
    case "editor":return "Edit text, participate in discussions and resolve questions. Competing edits go to the owner."
    default:return "Read notes and any permitted references."
    }
}
