import Foundation

enum AgendaScope:String,Codable,CaseIterable {case once,future,series}
struct SessionDateProof:Codable,Equatable {
    let job:String
    let version:Int
}
struct AgendaTaskProof:Codable,Equatable {
    let title:String
    var note,due:String?
    var source:SourceSpot?
    var suggestion:SessionDateProof?
    init(_ task:ProjectTask){title=task.title;note=task.note;due=task.due}
}
struct AgendaCommand:Codable,Equatable {
    enum Kind:String,Codable {case set,status,remove,undo}
    let kind:Kind
    let id,space:String
    var version:Int
    var scope:AgendaScope?
    var index:Int?
    var value:AgendaValue?
    var original:AgendaStamp?
    var existingTask:AgendaTaskProof?
    var status:AgendaState?
    var next:String?
    var change:String?
    var companion:String?

    static func set(_ item:AgendaValue,id:String=newID(),space:String,version:Int=0,
                    scope:AgendaScope = .series,at occurrence:AgendaOccurrence?=nil,
                    task:ProjectTask?=nil)->Self {
        let single=scope != .series
        return Self(kind:.set,id:id,space:space,version:version,scope:scope,index:single ? occurrence?.index:0,
            value:item,original:single ? occurrence?.original:nil,existingTask:task.map(AgendaTaskProof.init))
    }
    static func mark(_ state:AgendaState,_ item:AgendaOccurrence,next:String="")->Self {
        Self(kind:.status,id:item.entry,space:item.space,version:item.version,index:item.index,
            original:item.original,status:state,next:next)
    }

    func applying(to previous:AgendaSeries?,undo:AgendaSeries?,operation:String,now:Date)throws->AgendaSeries {
        guard previous?.version ?? 0 == version,previous?.id==nil || previous?.id==id,
              previous?.space==nil || previous?.space==space,previous != nil || kind == .set else {throw CarryIssue.unconfirmed}
        var result=previous ?? AgendaSeries(id:id,space:space)
        guard result.removed != true || kind == .undo else {throw CarryIssue.unconfirmed}
        let at=Int64(now.timeIntervalSince1970*1000)
        if let original,let index {
            guard original==previous?.occurrence(index,in:.gmt)?.original else {throw CarryIssue.unconfirmed}
        }
        switch kind {
        case .set:
            guard let value,let scope,let index else {throw CarryIssue.unconfirmed}
            if let problem=value.problem {throw CarryIssue.service("calendar",problem)}
            if let first=previous?.segments.first?.value,first.kind != value.kind || first.private != value.private {
                throw CarryIssue.unconfirmed
            }
            switch scope {
            case .once:
                guard result.repeating,original != nil,value.rule==nil else {throw CarryIssue.unconfirmed}
                result.exceptions.removeAll{$0.index==index}
                result.exceptions.append(AgendaSegment(index:index,value:value,original:original))
            case .future:
                guard result.repeating,original != nil else {throw CarryIssue.unconfirmed}
                result.segments.removeAll{$0.index>=index}
                result.segments.append(AgendaSegment(index:index,value:value))
                result.exceptions.removeAll{$0.index==index}
            case .series:
                guard index==0 else {throw CarryIssue.unconfirmed}
                result.segments=[AgendaSegment(index:0,value:value)]
            }
        case .status:
            guard let original,let index,let status,let next,next.utf16.count<=500 else {throw CarryIssue.unconfirmed}
            result.history.append(AgendaHistory(index:index,original:original,at:at,status:status,next:next))
        case .remove:result.removed=true
        case .undo:
            guard let change,result.last==change else {throw CarryIssue.unconfirmed}
            if let undo,undo.id==id,undo.space==space {
                result=undo
            } else if result.removed==true,companion==nil,let first=result.segments.first?.value,
                      first.kind == .class,first.private,first.source != nil {
                // Imported series keep their complete schedule on removal. A
                // signed-in device can preview that one undo without the
                // server's previous row. The service verifies the operation.
                result.removed=nil
            } else {throw CarryIssue.unconfirmed}
        }
        result.last=kind == .undo || previous==nil ? nil:operation
        result.version=version+1
        result.changed=at
        return result
    }
}

struct AgendaCall:WorkspaceCall,Codable,Equatable {
    var action="calendar"
    var owner:String?
    var operation:String?
    var command:AgendaCommand
    var basis:[String:Int]?
    var assistant:MoveApproval?
}
struct PendingAgenda:Codable,Identifiable,Equatable {
    let id:String
    var device:String
    let call:AgendaCall
    let projected:AgendaSeries
    var problem:String?
    func valid(for owner:String)->Bool {
        call.owner==owner && call.action=="calendar" && call.operation==id && call.command.id==projected.id &&
        call.command.space==projected.space && projected.version==call.command.version+1 && !device.isEmpty
    }
}

struct AgendaStore:Codable {
    static let local="00000000-0000-4000-8000-000000000001"
    var localItems:[AgendaSeries]=[]
    var undo:[String:AgendaSeries]=[:]
    var queue:[PendingAgenda]=[]
    var day:String?
    var zone:String?
    var layout:String?
    var owner:String?
    var selectedProject:String?
    var preferences:DayPreferences?
    var planHistory:[DayDecision]?
    var observations:[StudyDuration]?

    func valid(for account:Account?)->Bool {
        if let account {
            return owner==account.owner && localItems.isEmpty && undo.isEmpty &&
                Set(queue.map(\.id)).count==queue.count && queue.allSatisfy{$0.valid(for:account.owner)}
        }
        return owner==nil && queue.isEmpty && localItems.allSatisfy{$0.space==Self.local}
    }
    func retry(for account:Account?,eligible:(PendingAgenda)->Bool={_ in true})->PendingAgenda? {
        guard let account else {return nil}
        var held=Set<String>()
        for pending in queue {
            if pending.device != account.device || pending.problem != nil || !eligible(pending) {held.insert(pending.projected.id)}
            if !held.contains(pending.projected.id),pending.valid(for:account.owner) {return pending}
        }
        return nil
    }

    func entries(_ account:Account?)->[AgendaSeries] {
        guard let account else {return localItems}
        guard valid(for:account) else {return []}
        var values=account.library?.calendar ?? []
        for pending in queue {
            let item=pending.projected
            guard account.spaces.contains(where:{$0.id==item.space}) else {continue}
            if let i=values.firstIndex(where:{$0.id==item.id}) {values[i]=item}
            else {values.append(item)}
        }
        return values
    }
}

extension Notebook {
    var agenda:AgendaStore {
        get {calendarStore ?? AgendaStore(owner:account?.owner)}
        set {calendarStore=newValue}
    }
    var events:[AgendaSeries] {agenda.entries(account)}
    var nextCalendarChange:PendingAgenda? {agenda.retry(for:account)}

    @discardableResult
    mutating func schedule(_ change:AgendaCommand,now:Date=Date(),checkingSchedule:Bool=false,assistant:MoveApproval?=nil) throws ->AgendaSeries {
        guard agenda.valid(for:account) else {throw CarryIssue.wrongAccount}
        if let account {
            guard account.spaces.contains(where:{$0.id==change.space}) else {throw CarryIssue.wrongAccount}
            if agenda.queue.contains(where:{$0.projected.id==change.id && ($0.problem != nil || $0.device != account.device)}) {
                throw CarryIssue.service("calendar","Review your waiting changes before editing this item again.")
            }
        } else if change.space != AgendaStore.local {throw CarryIssue.wrongAccount}
        let previous=events.first{$0.id==change.id}
        let op=newID()
        let next=try change.applying(to:previous,undo:agenda.undo[change.id],operation:op,now:now)
        if let account {
            let call=AgendaCall(owner:owner,operation:op,command:change,basis:checkingSchedule ? calendarBasis:nil,assistant:assistant)
            agenda.queue.append(PendingAgenda(id:op,device:account.device,call:call,projected:next))
        } else {
            agenda.undo[change.id]=change.kind == .undo ? nil:previous
            agenda.localItems.removeAll{$0.id==change.id}
            agenda.localItems.append(next)
        }
        return next
    }

    mutating func acceptCalendar(_ pending:PendingAgenda,reply:Reply)throws {
        guard let account,let data=reply.data,data.owner==owner,data.device==account.device,
              pending.valid(for:owner),pending.device==account.device,agenda.queue.contains(pending),
              let receipt=reply.receipt,receipt.operation==pending.id,receipt.calendar==pending.projected.id,
              receipt.space==pending.projected.space,receipt.calendarVersion==pending.projected.version else {
            throw CarryIssue.unconfirmed
        }
        try accept(data)
        agenda.queue.removeAll{$0.id==pending.id}
    }
}

enum AgendaResolution {case resume,discard,duplicate}

extension Notebook {
    mutating func resolveCalendar(_ id:String,resolution:AgendaResolution,for active:Account)throws {
        let pending=agenda.queue.filter{$0.projected.id==id}
        guard let account,account.owner==active.owner,account.device==active.device,agenda.valid(for:account),
              let item=pending.last?.projected else {throw CarryIssue.wrongAccount}
        switch resolution {
        case .resume:
            guard !pending.contains(where:{$0.problem != nil}) else {throw CarryIssue.unconfirmed}
            for i in agenda.queue.indices where agenda.queue[i].projected.id==id {
                agenda.queue[i].device=account.device
            }
        case .discard:agenda.queue.removeAll{$0.projected.id==id}
        case .duplicate:
            guard item.removed != true,item.segments.first?.value.source==nil,
                  var value=item.occurrence(pending.last?.call.command.index ?? 0,in:.current)?.value else {
                throw CarryIssue.unconfirmed
            }
            value.rule=nil
            value.note=nil
            value.parent=nil
            value.task=nil
            value.needs=[]
            try schedule(.set(value,space:item.space))
            agenda.queue.removeAll{$0.projected.id==id}
        }
    }
}
