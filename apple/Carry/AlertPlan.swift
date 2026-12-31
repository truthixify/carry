import Foundation

extension AgendaOccurrence {
    // A file import never copies VALARM. A private class can have reminder
    // leads explicitly chosen by the owner later. Busy blocks remain silent.
    var allowsReminders:Bool {
        state == .open && !value.reminders.isEmpty &&
            (!value.private || (value.kind == .class && value.source != nil))
    }
    var reminderOrigin:AlertRef.Origin {
        value.kind == .exam || value.due != nil ? .deadline:.agenda
    }
}

struct AlertOccurrence:Identifiable,Equatable {
    let id:String
    let ref:AlertRef
    let family:AlertFamily
    let title:String
    var detail:String
    var space:String?
    var when:Date
    var expiry:Date
    var devices:[String]
    var alarm=false
    var bypass=false
    var needed=false
    var active=true
    var snooze=10
    var mark:AlertMark?
    var message:AlertMessage?
    var adjusted=false
    var zone=""
    var privateEvent=false
    var routine:Bool {family != .focus && !(alarm && bypass)}
    var archived:Bool {mark?.archived==true}
    var read:Bool {mark?.read==true}
    var ended:Bool {mark?.stopped==true || !active}
    var time:Date {mark?.snoozed?.asDate ?? when}
    func due(_ now:Date)->Bool {!ended && !archived && expiry>now && time<=now}
    func scope(_ device:String)->Bool {devices.isEmpty || devices.contains(device)}
    var nativeActions:String {
        if privateEvent {return "open"}
        if alarm {return "alarm"}
        if ref.origin == .agenda || ref.origin == .deadline {return "task"}
        if family == .focus {return "focus"}
        if family == .brief {return "brief"}
        return "open"
    }
}

struct AlertBatch:Equatable {
    var members:[AlertOccurrence]
    let time:Date
    var held:Bool
    var first:AlertOccurrence {members[0]}
    var label:String {members.count>1 ? "\(members.count) updates":first.title}
    var refs:[AlertRef] {members.map(\.ref)}
    var expiry:Date {members.map(\.expiry).max() ?? time}
    var alarm:Bool {first.alarm}
    var category:String {members.count>1 ? "group":first.nativeActions}
    func notificationBody(_ prefs:AlertPreferences)->String {
        if prefs.privatePreview || members.contains(where:\.privateEvent) {
            return "Open Carry to review an update."
        }
        return members.count>1 ? "A group of updates is ready.":first.family.title
    }
}
struct AlertPlan {
    let now:Date
    let zone:TimeZone
    let prefs:AlertPreferences
    let device:String
    let owner:String
    let settings:DeviceAlertSettings
    private let remoteRegistered:Bool
    var events:[AlertOccurrence]=[]
    var batches:[AlertBatch]=[]
    var explanations:[String:String]=[:]
    var gap:Date?
    var horizon:Date
    var focusUntil:Date?
    struct Course:Identifiable {
        let id:String
        let entries:[AlertOccurrence]
    }
    func courses(_ items:[AlertOccurrence])->[Course] {
        let study=items.filter{e in e.family == .practice && e.space != nil && !e.ended &&
            !e.archived && e.expiry>now && prefs.mode(e.family,e.space) != .muted}
        return Dictionary(grouping:study,by:{$0.space ?? ""}).map {id,members in
            Course(id:id,entries:members.sorted{a,b in a.needed != b.needed ? a.needed:a.time<b.time})
        }.sorted{$0.id<$1.id}
    }
    var unread:Int {events.filter{$0.due(now) && !$0.read && prefs.mode($0.family,$0.space) != .muted}.count}
    var next:AlertOccurrence? {events.first{$0.active && !$0.ended && !$0.archived && $0.time>now && $0.scope(device) && prefs.mode($0.family,$0.space) != .muted}}
    private let marks:[String:AlertMark]

    init(_ book:Notebook,now:Date=Date(),local:TimeZone = .current,notificationLimit:Int=48,alarmLimit:Int=20,days:Int=45) {
        self.now=now;zone=local;device=book.focusDevice;owner=book.owner
        let account=book.alerts
        prefs=account.prefs;settings=book.alertJournal.settings
        remoteRegistered=book.alertJournal.pushActive(at:now)
        horizon=Calendar.agenda(local).date(byAdding:.day,value:days,to:now) ?? now.addingTimeInterval(45*86400)
        marks=Dictionary(account.marks.map{($0.id,$0)},uniquingKeysWith:{first,_ in first})
        for message in account.messages where !(message.source=="device" && message.target==device) {
            addMessage(message,book:book)
        }
        for rule in account.schedules where rule.cancelled != true {addRule(rule,days:days)}
        let span=DateInterval(start:now.addingTimeInterval(-7*86400),end:horizon.addingTimeInterval(28*86400))
        for series in book.events where series.removed != true {
            var occurrences=series.occurrences(in:span,zone:local)
            if !series.repeating,occurrences.isEmpty,let once=series.occurrence(0,in:local),once.value.due != nil {occurrences=[once]}
            for item in occurrences where item.allowsReminders {addAgenda(item)}
        }
        let focus=FocusDelivery(book,now:now)
        focusUntil=focus.end
        if let timer=book.timer {addFocus(timer,book:book)}
        for localEvent in book.extraAlertEvents(now:now) {append(localEvent)}
        var seen=Set<String>()
        events=events.sorted{($0.time,$0.id)<($1.time,$1.id)}.filter{seen.insert($0.id).inserted}
        planDevices(focus:focus,notificationLimit:notificationLimit,alarmLimit:alarmLimit)
    }

    private mutating func append(_ original:AlertOccurrence) {
        var value=original
        value.mark=marks[value.id]
        events.append(value)
    }
    private mutating func addMessage(_ m:AlertMessage,book:Notebook) {
        let label:String
        switch m.source {
        case "office":label="Office hours · questions to review"
        case "tool":label=book.tool(m.target)?.changed==true ? "Review a changed source":"Review a tool preview"
        case "practice":label=m.needed ? "Review a missed concept":"Practice is ready"
        case "lecture":label=m.needed ? "Check a lecture marker":"Lecture explanation ready"
        case "voice":label="Check a voice answer"
        case "decision":label=m.category == .sync ? "A citation needs review":"Review a proposal"
        case "worker":label="A requested check finished"
        case "preparation":label="Study plan update"
        case "review":label="Compare saved versions"
        case "device":label="A device signed in"
        case "invitation":label="Project invitation"
        case "thread":label="Open question"
        case "connector":label="Review connection access"
        default:label=m.category.title
        }
        let space=book.account?.spaces.first(where:{$0.id==m.space})
        let current=m.active && (m.space==nil || space != nil)
        let event=AlertOccurrence(id:m.ref.key(owner),ref:m.ref,family:m.category,title:label,
            detail:current ? space?.title ?? "Carry":"This update is no longer current.",space:m.space,
            when:m.created.asDate,expiry:m.expires.asDate,devices:prefs.devices,needed:m.needed && current,
            active:current,snooze:prefs.snooze,message:m)
        append(event)
    }
    private mutating func addRule(_ rule:AlertSchedule,days:Int) {
        var mostRecent:AlertOccurrence?
        let localDay=Calendar.agenda(zone).dayKey(now)
        let stopped=Dictionary(marks.values.compactMap{mark -> (Int,AlertRef)? in
            guard mark.stopped==true,mark.ref.origin == .schedule,mark.ref.id==rule.id else {return nil}
            return (mark.ref.index,mark.ref)
        },uniquingKeysWith:{$0.version>$1.version ? $0:$1})
        for offset in -9...(days+2) {
            guard let day=Calendar.civil.move(localDay,by:offset),let slot=rule.slot(on:day),
                  let index=Int(day.replacingOccurrences(of:"-",with:"")) else {continue}
            let spec=slot.spec
            let stamp=spec.stamp(day,local:zone)
            guard let time=stamp.instant(adjustGap:true),time<horizon else {continue}
            let ref=stopped[index] ?? AlertRef(origin:.schedule,id:rule.id,version:slot.version,index:index)
            let adjusted=stamp.instant()==nil
            var description=stamp.display(in:zone)+" · "+stamp.zone
            if adjusted {description+=" · Clock gap adjusted"}
            else if stamp.ambiguous {description+=spec.late ? " · Second occurrence":" · First occurrence"}
            let span:TimeInterval=spec.kind == .wake ? 4*3600:spec.kind == .morning || spec.kind == .evening ? 6*3600:24*3600
            let event=AlertOccurrence(id:ref.key(owner),ref:ref,family:spec.kind.family,title:spec.title,
                detail:description,space:spec.spaces.count==1 ? spec.spaces.first:nil,when:time,expiry:time.addingTimeInterval(span),
                devices:spec.devices,alarm:spec.alarm,bypass:spec.overrideQuiet,snooze:spec.snooze,adjusted:adjusted,zone:stamp.zone)
            if time<=now && marks[event.id]==nil {mostRecent=event}
            else {append(event)}
        }
        if let mostRecent {append(mostRecent)}
    }
    private mutating func addAgenda(_ item:AgendaOccurrence) {
        let value=item.value
        let deadline=item.reminderOrigin == .deadline
        let base=value.due?.instant(deadline:true,adjustGap:true) ?? item.when
        let family:AlertFamily=deadline ? .deadline:[.task,.routine].contains(value.kind) ? .task:.calendar
        let origin=item.reminderOrigin
        for lead in Set(value.reminders) {
            let ref=AlertRef(origin:origin,id:item.entry,version:item.version,index:item.index,lead:lead)
            let when=base.addingTimeInterval(-Double(lead)*60)
            guard when<=horizon,when>now.addingTimeInterval(-7*86400) else {continue}
            let expiry=deadline ? base.addingTimeInterval(86400):max(item.end,base.addingTimeInterval(3600))
            let zone=value.due?.zone ?? value.start.zone
            let sourceZone=TimeZone(identifier:zone) ?? self.zone
            let stamp=value.due ?? value.start
            let time=stamp.minute==nil && !deadline ? stamp.display(in:sourceZone) :
                AgendaStamp(base,zone:sourceZone).display(in:sourceZone)
            let description=(deadline ? "Due ":"Starts ")+time+" · "+zone
            let title=value.private ? String(localized:"Private calendar reminder"):value.title
            append(AlertOccurrence(id:ref.key(owner),ref:ref,family:family,title:title,detail:description,space:item.space,
                when:when,expiry:expiry,devices:prefs.devices,needed:deadline && base<now,snooze:prefs.snooze,
                zone:zone,privateEvent:value.private))
        }
    }
    private mutating func addFocus(_ timer:FocusRecord,book:Notebook) {
        guard timer.released != true else {return}
        guard !timer.paused,timer.limit>0 else {return}
        let end=(timer.since+timer.limit-timer.spent).asDate
        let ref=AlertRef(origin:.timer,id:timer.id,version:timer.version)
        let uncertain=book.focusTime(for:timer).uncertain
        append(AlertOccurrence(id:ref.key(owner),ref:ref,family:.focus,title:timer.phase.title+" interval",
            detail:uncertain ? "Check device time first.":timer.program.goal,space:timer.program.space,
            when:end,expiry:end.addingTimeInterval(86400),devices:[timer.device],alarm:prefs.alarmTimer,
            bypass:true,needed:end<=now,active:!uncertain))
    }
    private mutating func planDevices(focus:FocusDelivery,notificationLimit:Int,alarmLimit:Int) {
        var groups:[String:AlertBatch]=[:]
        for event in events {
            if let reason=blocked(event) {explanations[event.id]=reason;continue}
            let mode=prefs.mode(event.family,event.space)
            let scheduled=event.time
            var date=scheduled,held=false
            if event.routine {
                if focus.issued(event) || event.acknowledgedUpdate {
                    explanations[event.id]="Past · check history"
                    continue
                }
                if mode == .digest {
                    guard let release=prefs.nextDigest(date,local:zone) else {explanations[event.id]="No available delivery time";continue}
                    date=release
                    held=date>scheduled
                } else if event.incomingUpdate,date<=now,date>now.addingTimeInterval(-45) {
                    // Incoming messages need a future trigger. The small
                    // lead and course rounding must also obey quiet hours.
                    date=scheduled.addingTimeInterval(50)
                }
                if event.family == .practice,event.space != nil,!event.alarm,mode != .digest {
                    let rounded=Date(timeIntervalSince1970:ceil(date.timeIntervalSince1970/60)*60)
                    if rounded<event.expiry {date=rounded}
                }
                guard let release=prefs.nextAllowed(date,local:zone) else {explanations[event.id]="Held by quiet hours";continue}
                let afterFocus=focus.release(release)
                if afterFocus == .distantFuture {explanations[event.id]="Held until focus ends";continue}
                guard let allowed=prefs.nextAllowed(afterFocus,local:zone) else {explanations[event.id]="Held by quiet hours";continue}
                held=held || allowed>date
                date=allowed
            }
            if date>=event.expiry {explanations[event.id]="Expires before the next allowed time";continue}
            if date<=now {explanations[event.id]="Past · check history";continue}
            let group:String
            if event.family == .practice,let space=event.space,!event.alarm,!held,mode != .digest {
                group="study-\(space)-\(date.alertMS)"
            } else {group=(held || mode == .digest) && !event.alarm ? "group-\(date.alertMS)":event.id}
            if var batch=groups[group] {batch.members.append(event);groups[group]=batch}
            else {groups[group]=AlertBatch(members:[event],time:date,held:held)}
            explanations[event.id]=held ? "Held until "+date.formatted(date:.abbreviated,time:.shortened):event.alarm ? "Alarm requested":"Reminder requested"
        }
        var reminders=0,alarms=0
        for batch in groups.values.sorted(by:{($0.time,$0.first.id)<($1.time,$1.first.id)}) {
            if batch.alarm ? alarms>=alarmLimit:reminders>=notificationLimit {
                if gap==nil {gap=batch.time}
                for item in batch.members {explanations[item.id]="Waiting for a device slot"}
                continue
            }
            if batch.alarm {alarms+=1} else {reminders+=1}
            batches.append(batch)
        }
    }
    private func blocked(_ event:AlertOccurrence)->String? {
        guard !event.ended,event.expiry>now else {return "No longer active"}
        if event.archived {return "Archived"}
        if let reason=restriction(event.family,space:event.space,here:event.scope(device),alarm:event.alarm) {return reason}
        if event.message != nil,remoteRegistered,event.mark?.snoozed==nil {return "Remote notification · check inbox for updates"}
        return nil
    }
    func restriction(_ family:AlertFamily,space:String?,here:Bool,alarm:Bool)->String? {
        switch prefs.mode(family,space) {
        case .muted:return "Muted"
        case .inbox:return "Inbox only"
        default:break
        }
        if !here {return "Another device is responsible"}
        if settings.disabled.contains(family) {return "Off on this device"}
        if alarm {
            if !settings.alarms || !settings.alarmAccess.canSchedule {return "Alarm unavailable · use Clock or choose a reminder"}
        } else if !settings.notifications || !settings.permission.canSchedule {return "Notifications off · in Carry only"}
        return nil
    }
}

extension Notebook {
    func extraAlertEvents(now:Date)->[AlertOccurrence] {
        var values=[AlertOccurrence]()
        for test in alertJournal.trials ?? [] where test.at.addingTimeInterval(600)>now {
            let ref=AlertRef(origin:.local,id:test.id,version:1)
            values.append(AlertOccurrence(id:ref.key(owner),ref:ref,family:test.alarm ? .wake:.task,
                title:test.alarm ? "Test alarm":"Test reminder",detail:"Device test",when:test.at,
                expiry:test.at.addingTimeInterval(600),devices:[focusDevice],alarm:test.alarm,bypass:test.alarm,snooze:1))
        }
        for pack in offlinePacks where pack.state != .removed && pack.hasAccess(self,at:now) {
            let current=pack.current(self,at:now)
            let state=current ? pack.state:PackPhase.outdated
            let label=pack.options.goal
            let when=pack.options.departure
            if when.addingTimeInterval(3600)>now {
                let reminder=AlertRef(origin:.local,id:pack.id,version:1,index:0)
                values.append(AlertOccurrence(id:reminder.key(owner),ref:reminder,family:.offline,title:"Check before departure",
                    detail:label,space:pack.space,when:when,expiry:when.addingTimeInterval(3600),devices:[focusDevice],needed:true))
            }
            if [.ready,.incomplete,.outdated,.paused].contains(state),let check=pack.statusTime ?? pack.checked {
                let ref=AlertRef(origin:.local,id:pack.id,version:pack.sequence+1,index:1)
                values.append(AlertOccurrence(id:ref.key(owner),ref:ref,family:.offline,title:state == .ready ? "Offline check finished":"Check a reading",
                    detail:label,space:pack.space,when:check,expiry:check.addingTimeInterval(7*86400),devices:[focusDevice],needed:state != .ready))
            }
        }
        values+=clips.compactMap{captureNotice($0,now:now)}
        return values
    }
}

struct EarlierReminder {
    let command:AgendaCommand
    let time:Date
    let deadline:Date
}
extension AlertPlan {
    func beforeQuiet(_ event:AlertOccurrence,series:AgendaSeries)->EarlierReminder? {
        guard event.ref.origin == .deadline,!event.ended,event.ref.id==series.id,event.ref.version==series.version,
              let occurrence=series.occurrence(event.ref.index,in:zone),occurrence.state == .open,
              !occurrence.value.private,occurrence.value.reminders.contains(event.ref.lead),
              let released=prefs.nextAllowed(event.when,local:zone),released>event.when else {return nil}
        let deadline=occurrence.value.due?.instant(deadline:true,adjustGap:true) ?? occurrence.when
        let bound=min(40320,event.ref.lead+7*1440)
        guard event.ref.lead<bound else {return nil}
        for lead in stride(from:event.ref.lead+5,through:bound,by:5) {
            let candidate=deadline.addingTimeInterval(-Double(lead*60))
            if candidate<=now {break}
            if prefs.nextAllowed(candidate,local:zone) != candidate || occurrence.value.reminders.contains(lead) {continue}
            var draft=AgendaDraft(series,occurrence,scope:.once)
            draft.value.reminders=draft.value.reminders.map{$0==event.ref.lead ? lead:$0}
            return EarlierReminder(command:draft.command,time:candidate,deadline:deadline)
        }
        return nil
    }
}
