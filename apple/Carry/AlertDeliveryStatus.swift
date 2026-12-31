import Foundation

extension AlertWindow {
    func pending(at now:Date)->[AlertRequestInfo] {
        requests.filter{$0.at>now.alertMS && ($0.alarm ? alarms:permission).canSchedule}
    }
}

struct OlderRequests:Identifiable,Equatable {
    let id:String
    let count:Int
    let next,checked:Date
}

extension AlertPlan {
    // A report is evidence from one device. Its wall time may differ from
    // ours when a rule follows that device's local time.
    private func matches(_ request:AlertRequestInfo,_ event:AlertOccurrence,device target:String)->Bool {
        guard request.key==event.id,request.alarm==event.alarm,
              event.scope(target),!event.ended,!event.archived else {return false}
        let mode=prefs.mode(event.family,event.space)
        guard mode != .muted,mode != .inbox else {return false}
        if let snooze=event.mark?.snoozed,request.at<snooze {return false}
        if target==device {
            return batches.contains{$0.time.alertMS==request.at && $0.alarm==request.alarm &&
                $0.members.contains(where:{$0.id==event.id})}
        }
        return true
    }
    func confirmation(_ event:AlertOccurrence,for target:String,report:AlertWindow?)->AlertRequestInfo? {
        guard let report,report.device==target || (target==device && report.device==nil) else {return nil}
        return report.pending(at:now).first{matches($0,event,device:target)}
    }
    func reminderStatus(_ item:AgendaOccurrence,lead:Int,journal:AlertJournal)->String {
        guard journal.owner==owner,journal.device==device,item.allowsReminders,
              item.value.reminders.contains(lead) else {return "No current reminder on this device"}
        let ref=AlertRef(origin:item.reminderOrigin,id:item.entry,version:item.version,index:item.index,lead:lead)
        guard let event=events.first(where:{$0.ref==ref && $0.space==item.space}) else {
            return "Outside the current notification window"
        }
        // The saved deadline is separate from a device receipt. Quiet hours,
        // snoozes and grouping can change the time the device actually accepted.
        if let request=confirmation(event,for:device,report:journal.report) {
            return "Scheduled here · "+request.at.asDate.formatted(date:.abbreviated,time:.shortened)
        }
        return explanations[event.id] ?? "Waiting for this device"
    }
    func olderRequests(_ box:AlertBox)->[OlderRequests] {
        let lookup=Dictionary(uniqueKeysWithValues:events.map{($0.id,$0)})
        return box.windows.compactMap{report -> OlderRequests? in
            guard let peer=report.device,peer != device else {return nil}
            let unmatched=report.pending(at:now).filter{r in
                guard let e=lookup[r.key] else {return true}
                return !matches(r,e,device:peer)
            }
            guard let first=unmatched.map(\.at).min() else {return nil}
            return OlderRequests(id:peer,count:unmatched.count,next:first.asDate,checked:report.checked.asDate)
        }.sorted{($0.next,$0.id)<($1.next,$1.id)}
    }
}

extension AlertJournal {
    func trialState(_ trial:DeliveryTrial,plan:AlertPlan)->String {
        let key=AlertRef(origin:.local,id:trial.id,version:1).key(owner)
        let log=trace.filter{$0.key==key}
        if log.contains(where:{$0.status=="observe"}) {return "App received the test"}
        if log.contains(where:{$0.status=="stop"}) {return "Test stopped"}
        guard let e=plan.events.first(where:{$0.id==key}),!e.ended else {return "Test ended"}
        if plan.confirmation(e,for:device,report:report) != nil {return "Test scheduled on device"}
        if e.time<=plan.now {return "Test time passed. No delivery recorded."}
        if !plan.batches.contains(where:{$0.refs.contains(e.ref)}) {
            return plan.explanations[key] ?? "Waiting for device"
        }
        return "Waiting for device"
    }
}

extension DeviceAlertSettings {
    var allowsSound:Bool {permission == .allowed && sound && muteHere != true && centerOnly != true}
}

extension AlertPlan {
    var reminderSound:Bool {prefs.sound && settings.allowsSound}
    var passive:Bool {settings.centerOnly==true || settings.permission == .quiet || !prefs.sound}

    func signature(_ batch:AlertBatch)->String {
        var keys=batch.members.map(\.id)
        // Notification preferences must not cancel a native wake alarm.
        keys += [String(batch.time.alertMS),String(batch.alarm),String(batch.first.snooze),batch.category,
                 String(batch.alarm || reminderSound),String(batch.alarm || prefs.privatePreview)]
        if !batch.alarm,passive != !reminderSound {keys.append(passive ? "quiet":"visible")}
        return Data(keys.joined(separator:"/").utf8).sha256
    }

    func sharedReport(_ report:AlertWindow)->AlertWindow {
        // Device-only trials and private readiness checks are not requests
        // another device can reconcile. Keep them in the local report.
        let shared=Set(events.filter{$0.ref.origin != .local}.map(\.id))
        var value=report
        value.device=nil
        value.requests.removeAll{!shared.contains($0.key)}
        value.next=value.requests.map(\.at).min()
        return value
    }
}
