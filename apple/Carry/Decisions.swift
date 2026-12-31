import Foundation

struct DecisionEvent:Codable,Identifiable {
    let id,by,label,state:String
    let version:Int
    let at:Int64
    var revision:Int?
}

struct Decision:Codable,Identifiable {
    var box,evidence:SectionBlock?
    let id,owner,space,state,notice,authority,sourceTitle,targetTitle:String
    let version:Int
    let createdAt,expiresAt:Int64
    let proposal:SectionBlock
    let history:[DecisionEvent]
    var before,outcome:String?
    var revision:Int?
    var reversible,previewOnly:Bool?
    var effect:SectionBlock { proposal["effect"]?.object ?? [:] }
    var summary:String { proposal["summary"]?.string ?? "Review change" }
    var source:SectionBlock { proposal["source"]?.object ?? [:] }
    var target:SectionBlock { effect["target"]?.object ?? [:] }
    var title:String {
        switch effect.kind {
        case "warning":return proposal["answer"]==nil ? "Evidence warning":"Review answer"
        case "edit" where effect["field"] == .string("title"):return "Change title"
        case "date":return "Change promised date"
        case "outside":return effect["method"]?.string?.capitalized ?? "External action"
        default:return "Replace paragraph"
        }
    }
    var status:String {
        switch state {
        case "open":return "Needs review"
        case "approved":return "Approved · waiting"
        case "changed":return "Changed · review again"
        case "applying":return "In progress"
        case "unknown":return "Outcome unconfirmed"
        case "undone":return "Reversed"
        default:return state.capitalized
        }
    }
    var active:Bool {state=="open" || state=="deferred"}
    var canStop:Bool {active || state=="approved" || state=="changed"}
    var pending:Bool {canStop || state=="applying" || state=="unknown"}
    var today:Bool {["open","approved","changed","unknown"].contains(state)}
    func visible(_ tab:String)->Bool {
        switch tab {
        case "Review":return pending
        case "Alerts":return ["unread","read"].contains(notice)
        case "Archive":return ["archived","dismissed"].contains(notice)
        default:return !pending
        }
    }
    func command(_ choice:String,notice:Bool=false)->SectionBlock {
        ["decision":.string(id),"version":.int(version),"kind":.string(notice ? "notice":"respond"),
         notice ? "state":"choice":.string(choice)]
    }
}

struct DecisionCall:Encodable {
    var action="decision"
    let owner,operation,space:String
    let command:SectionBlock
}

struct Withdrawal:Codable,Equatable {
    let operation,decision,space,owner,device:String
    let version:Int
    init(_ item:Decision,device:String) {
        operation=newID();decision=item.id;space=item.space;owner=item.owner
        self.device=device;version=item.version
    }
    var call:DecisionCall {
        DecisionCall(owner:owner,operation:operation,space:space,command:[
            "kind":.string("respond"),"decision":.string(decision),"version":.int(version),"choice":.string("withdraw")
        ])
    }
    func belongs(to account:Account?)->Bool {
        account?.owner==owner && account?.device==device
    }
}
