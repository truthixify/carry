import Foundation

enum AlertAction:String,Codable,CaseIterable {
    case read,unread,archive,restore,dismiss,open,skip,stop,snooze,observe
}

struct AlertChange:Codable,Equatable {
    enum Kind:String,Codable {case preferences,schedule,cancel,mark,window}
    let kind:Kind
    var base:Int?
    var id:String?
    var value:AlertPreferences?
    var spec:AlertSpec?
    var future:Bool?
    var single:Bool?
    var items:[AlertRef]?
    var action:AlertAction?
    var at,until:Int64?
    var report:AlertWindow?

    func apply(_ target:inout AlertBox,owner:String,device:String,operation:String)throws {
        let stale=CarryIssue.service("changed","The schedule changed. Compare it before saving another version.")
        switch kind {
        case .preferences:
            guard let value,base==target.version else {throw stale}
            target.preferences=value;target.version+=1
        case .schedule,.cancel:
            guard let id,let base else {throw stale}
            let last=target.schedules.first{$0.id==id}
            guard base==(last?.version ?? 0),last?.cancelled != true else {throw stale}
            var next=last ?? AlertSchedule(id:id,version:0,segments:[])
            if kind == .cancel {
                guard last != nil else {throw stale}
                next.cancelled=true
            } else {
                guard let spec,spec.valid else {throw stale}
                let revisions=next.revisions
                if single==true {
                    guard future==false,spec.weekdays.isEmpty,let source=next.segment(on:spec.day),
                          !source.weekdays.isEmpty,source.kind==spec.kind,!target.stopped(id,day:spec.day) else {throw stale}
                    var exceptions=next.exceptions?.filter{$0.spec.day != spec.day} ?? []
                    guard exceptions.count<100 else {throw CarryIssue.service("limit","Create a separate schedule for this date.")}
                    exceptions.append(.init(version:base+1,spec:spec))
                    next.segmentVersions=revisions
                    next.exceptions=exceptions
                } else {
                    if future==true {
                        guard let previous=last?.segments.first,previous.day<=spec.day,previous.kind==spec.kind else {throw stale}
                        next.segments.removeAll{$0.day>=spec.day}
                        next.exceptions?.removeAll{$0.spec.day>=spec.day}
                        if next.exceptions?.isEmpty==true {next.exceptions=nil}
                    } else {next.segments=[];next.exceptions=nil}
                    guard next.segments.count<100 else {throw CarryIssue.service("limit","Create a separate series for future dates.")}
                    next.segmentVersions=Array(revisions.prefix(next.segments.count))+[base+1]
                    next.segments.append(spec)
                }
            }
            next.version=base+1
            target.schedules.removeAll{$0.id==id}
            target.schedules.append(next)
        case .mark:
            guard let at,let action,let items,!items.isEmpty,items.count<=100 else {throw stale}
            for ref in Set(items) {
                let id=ref.key(owner)
                var mark=target.marks.first{$0.id==id} ?? AlertMark(id:id,ref:ref)
                if mark.history.contains(where:{$0.operation==operation}) {continue}
                if ref.origin == .schedule,[AlertAction.skip,.stop,.snooze].contains(action) {
                    guard let day=ref.scheduleDay,let rule=target.schedules.first(where:{$0.id==ref.id}),
                          rule.slot(on:day)?.version==ref.version,!target.stopped(rule.id,day:day) else {throw stale}
                }
                switch action {
                case .read,.open:mark.read=true
                case .unread:mark.read=false
                case .archive:mark.archived=true
                case .restore:mark.archived=false
                case .stop,.skip:mark.stopped=true;mark.snoozed=nil;mark.read=true
                case .snooze:
                    guard let until,until>at,mark.stopped != true else {throw stale}
                    mark.snoozed=until
                case .dismiss,.observe:break
                }
                mark.history.append(.init(at:at,device:device,action:action.rawValue,operation:operation))
                mark.history=Array(mark.history.suffix(40))
                target.marks.removeAll{$0.id==id}
                target.marks.insert(mark,at:0)
            }
        case .window:
            guard var report else {throw stale}
            report.device=device
            target.windows.removeAll{$0.device==device}
            target.windows.append(report)
        }
    }
}

struct AlertCall:Codable,Equatable {
    var action="alerts"
    let owner:String
    var operation=newID()
    let command:AlertChange
}
struct PendingAlert:Codable,Equatable,Identifiable {
    var device:String
    let call:AlertCall
    var problem:String?
    var id:String {call.operation}
}
struct DeviceAlertSettings:Codable,Equatable {
    var notifications=false
    var alarms=false
    var disabled:Set<AlertFamily>=[]
    var permission:AlertPermission = .undecided
    var alarmAccess:AlertPermission = .undecided
    var sound=true
    var visual=true
    var badge=true
    var push=false
    var muteHere:Bool?
    var centerOnly:Bool?
}
struct AcceptedRoute:Codable,Equatable {
    let token:String
    let refs:[AlertRef]
    let at:Int64
    let expires:Int64
    let alarm:Bool
    let snooze:Int
    let signature:String
}
struct AlertTrace:Codable,Identifiable,Equatable {
    var id=newID()
    let key:String
    let status:String
    let at:Int64
    var planned:Int64?
}
struct DeliveryTrial:Codable,Equatable,Identifiable {
    var id=newID()
    var alarm:Bool
    var at:Date
}
struct AlertJournal:Codable {
    let owner:String
    var device: String
    var local=AlertBox()
    var queue:[PendingAlert]=[]
    var settings=DeviceAlertSettings()
    var pushUntil:Int64?
    var pushRemoval:Bool?
    var accepted:[AcceptedRoute]=[]
    var report:AlertWindow?
    var trace:[AlertTrace]=[]
    var trials:[DeliveryTrial]?
    var warning:String?
    var lastSync:Date?
    func valid(for account:Account?)->Bool {
        guard owner==(account?.owner ?? "guest") else {return false}
        if account==nil {return queue.isEmpty && device=="local"}
        return local.schedules.isEmpty && local.preferences==nil &&
            Set(queue.map(\.id)).count==queue.count && queue.allSatisfy{$0.call.owner==owner && $0.call.action=="alerts"}
    }

    mutating func log(_ key:String,_ status:String,planned:Int64?=nil,now:Date=Date()) {
        trace.insert(AlertTrace(key:key,status:status,at:now.alertMS,planned:planned),at:0)
        if trace.count>400 {trace.removeLast(trace.count-400)}
    }
    func conflict(_ change:AlertChange)->String {
        switch change.kind {
        case .preferences:return "preferences"
        case .schedule,.cancel:return "rule-"+(change.id ?? "")
        case .mark:return "mark-"+(change.items?.first?.id ?? "")
        case .window:return "window"
        }
    }
    func next(_ account:Account,eligible:(PendingAlert)->Bool={_ in true})->PendingAlert? {
        var blocked=Set<String>()
        for item in queue {
            let key=conflict(item.call.command)
            if item.device != account.device || item.problem != nil || !eligible(item) {blocked.insert(key)}
            if !blocked.contains(key) {return item}
        }
        return nil
    }
}

extension Notebook {
    var alertJournal:AlertJournal {
        get {alertStore ?? AlertJournal(owner:owner,device:focusDevice)}
        set {alertStore=newValue}
    }
    var alerts:AlertBox {
        let store=alertJournal
        guard store.valid(for:account) else {return AlertBox()}
        guard let account else {return store.local}
        var box=account.library?.alerts ?? AlertBox()
        box.marks+=store.local.marks.filter{$0.ref.origin == .local}
        for entry in store.queue where entry.device==account.device && entry.problem==nil {
            try? entry.call.command.apply(&box,owner:owner,device:entry.device,operation:entry.id)
        }
        return box
    }
    mutating func reconcileAlertDevice() {
        guard let device=account?.device,let saved=alertStore,saved.device != device else {return}
        // A new device session never inherits local permission choices,
        // schedules or the authority to silently send an old action.
        var updated=AlertJournal(owner:owner,device:device)
        updated.queue=saved.queue.filter{$0.call.command.kind != .window}
        updated.local.marks=saved.local.marks
        updated.trace=saved.trace
        alertStore=updated
    }
    mutating func changeAlerts(_ change:AlertChange)throws {
        guard alertJournal.valid(for:account) else {throw CarryIssue.wrongAccount}
        let call=AlertCall(owner:owner,command:change)
        var next=alerts
        try change.apply(&next,owner:owner,device:focusDevice,operation:call.operation)
        if account==nil {alertJournal.local=next}
        else if change.kind == .mark,change.items?.allSatisfy({$0.origin == .local})==true {
            alertJournal.local.marks=next.marks.filter{$0.ref.origin == .local}
        } else {
            guard change.items?.contains(where:{$0.origin == .local}) != true else {throw CarryIssue.unconfirmed}
            if change.kind == .window {alertJournal.queue.removeAll{$0.call.command.kind == .window}}
            alertJournal.queue.append(PendingAlert(device:focusDevice,call:call))
        }
    }
    mutating func acceptAlert(_ pending:PendingAlert,reply:Reply)throws {
        guard let account,let data=reply.data,data.owner==owner,data.device==account.device,
              pending.device==account.device,pending.call.owner==owner,alertJournal.queue.contains(pending),
              let receipt=reply.receipt,receipt.operation==pending.id else {throw CarryIssue.unconfirmed}
        if let base=pending.call.command.base,receipt.alertVersion != base+1 {throw CarryIssue.unconfirmed}
        try accept(data)
        alertJournal.queue.removeAll{$0.id==pending.id}
        if receipt.ignored==true {alertJournal.warning="An earlier action no longer applies. The current schedule was kept."}
        alertJournal.lastSync=Date()
    }
}
