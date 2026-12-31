import SwiftUI
import UserNotifications

struct AlertRefresh:ViewModifier {
    @Bindable var desk:Desk
    @Environment(\.scenePhase) var phase
    private struct Trigger:Equatable {
        var account:String
        var device:String
        var cursor:String?
        var open:Bool
        var changes:[String]
        var permissions:DeviceAlertSettings
        var local:[String]
        var timer:String?
        var version:Int?
    }
    private struct Enrollment:Equatable {
        let ready:Bool
        let device:String
        let settings:DeviceAlertSettings
        let remove:Bool
    }
    private var enrollment:Enrollment {
        let journal=desk.book.alertJournal
        return Enrollment(ready:phase == .active && !desk.locked && !desk.offline,device:journal.device,
                          settings:journal.settings,remove:journal.pushRemoval==true)
    }
    private var state:Trigger {
        let book=desk.book
        let journal=book.alertJournal
        let local=journal.local
        var tokens=local.schedules.map{$0.id+"-"+String($0.version)}
        tokens+=local.marks.compactMap{$0.history.last?.operation}
        tokens+=book.agenda.localItems.map{$0.id+"-"+String($0.version)}
        tokens.append(String(local.version))
        tokens+=book.agenda.queue.map(\.id)
        tokens+=journal.trials?.map(\.id) ?? []
        tokens+=book.offlinePacks.map{$0.id+String($0.sequence)}
        let now=Date()
        tokens+=book.clips.compactMap{book.captureNotice($0,now:now)?.id}
        let timer=book.timer
        return Trigger(account:book.owner,device:book.focusDevice,cursor:book.account?.cursor,
            open:phase == .active && !desk.locked,changes:journal.queue.filter{$0.call.command.kind != .window}.map(\.id),
            permissions:journal.settings,local:tokens,timer:timer?.id,version:timer?.version)
    }
    func body(content:Content)->some View {
        content.task(id:state) {
            guard state.open,desk.files.window==nil else {return}
            await desk.processAlertCallbacks()
            if desk.book.alertStore != nil || desk.account != nil || !AlertCallbacks.buffer.tickets.isEmpty {
                await desk.reconcileDelivery()
            }
        }.onChange(of:desk.busy){_,busy in
            if phase == .active,!busy,!desk.processingNotices,!desk.offline,desk.noticeRetry<=Date(),!AlertCallbacks.buffer.actions.isEmpty {
                Task {await desk.processAlertCallbacks()}
            }
        }.onChange(of:enrollment,initial:true){_,next in
            if next.ready {Task {await desk.syncPush(requestToken:true)}}
        }.onReceive(NotificationCenter.default.publisher(for:PushTokens.changed)){_ in
            if phase == .active {Task {await desk.syncPush(requestToken:false)}}
        }.onReceive(NotificationCenter.default.publisher(for:AlertCallbacks.changed)){_ in
            if phase == .active {Task {await desk.processAlertCallbacks()}}
        }.onReceive(NotificationCenter.default.publisher(for:UIApplication.significantTimeChangeNotification)){_ in
            if phase == .active {Task {await desk.reconcileDelivery();await desk.syncPush(requestToken:true)}}
        }
    }
}

extension Desk {
    func eventTask(_ ref:AlertRef)->AgendaOccurrence? {
        guard ref.origin == .agenda || ref.origin == .deadline,
              let entry=book.events.first(where:{$0.id==ref.id && $0.version==ref.version}),
              let target=entry.occurrence(ref.index,in:.current),target.allowsReminders,
              target.reminderOrigin==ref.origin,target.value.reminders.contains(ref.lead) else {return nil}
        return target
    }

    @discardableResult
    func handleAlerts(_ action:AlertAction,refs:[AlertRef],at:Date=Date(),snoozeUntil:Date?=nil)->Bool {
        guard !locked,stored,!refs.isEmpty else {return false}
        let current=AlertPlan(book,now:at).events
        let keys=Set(refs)
        let matched=current.filter{keys.contains($0.ref)}
        guard matched.count==keys.count else {return false}
        let mutating=[AlertAction.snooze,.skip,.stop].contains(action)
        guard !mutating || matched.allSatisfy({!$0.ended && $0.expiry>at && $0.ref.origin != .timer}) else {return false}
        let until=action == .snooze ? snoozeUntil ?? at.addingTimeInterval(Double(matched[0].snooze*60)):nil
        if let until,!matched.allSatisfy({until<$0.expiry}) {message="That reminder would expire before the new time.";return false}
        let ok=changeBook {draft in
            for local in [false,true] {
                var items=refs.filter{($0.origin == .local)==local}
                while !items.isEmpty {
                    let chunk=Array(items.prefix(100))
                    try draft.changeAlerts(.init(kind:.mark,items:chunk,action:action,at:at.alertMS,until:until?.alertMS))
                    items.removeFirst(chunk.count)
                }
            }
            for e in matched {draft.alertJournal.log(e.id,action.rawValue,planned:e.when.alertMS,now:at)}
        }
        if ok,session != nil {Task {await refresh(quiet:true)}}
        return ok
    }

    func recordedDecision(_ selected:AlertOccurrence)->Decision? {
        guard !locked,stored,let account,let event=selected.message,event.source=="decision",
              selected.id==event.ref.key(account.owner),!event.active,
              book.alerts.messages.contains(event),account.spaces.contains(where:{$0.id==event.space}) else {return nil}
        return decisions.first{$0.owner==account.owner && $0.id==event.target && $0.space==event.space &&
            $0.version>=event.version && !$0.pending}
    }
    func openBriefEntry(_ task:AgendaOccurrence,from event:AlertOccurrence) {
        guard !locked,stored else {return}
        let now=Date()
        guard let current=DailyBrief.current(book,event:event,now:now),
              current.open.contains(task),handleAlerts(.open,refs:[event.ref],at:now) else {unavailableAlert();return}
        openCalendarEntry(task)
    }
    private func openCalendarEntry(_ task:AgendaOccurrence) {
        let zone=AgendaSelection(book).zone
        if changeBook({draft in
            draft.agenda.day=Calendar.agenda(zone).dayKey(task.when)
            draft.agenda.selectedProject=task.space==AgendaStore.local ? nil:task.space
            draft.agenda.layout=AgendaLayout.day.rawValue
        }) {alertAgendaID=task.id;panel = .calendar}
    }
    func openAlert(_ selected:AlertOccurrence) {
        guard !locked,stored else {return}
        let view=AlertPlan(book)
        if let event=view.events.first(where:{$0.id==selected.id}),let outcome=recordedDecision(event) {
            inbox(outcome.id,tab:"Results")
            return
        }
        guard let e=view.events.first(where:{$0.id==selected.id}),!e.ended,e.expiry>view.now,
              handleAlerts(.open,refs:[e.ref]) else {unavailableAlert();return}
        switch e.ref.origin {
        case .agenda,.deadline:
            guard let task=eventTask(e.ref) else {unavailableAlert();return}
            openCalendarEntry(task)
        case .timer:showFocus()
        case .schedule:showAlerts(e.id)
        case .local:
            if e.family == .offline,let pack=book.pack(e.ref.id),pack.hasAccess(book) {
                packSelection=pack.id;panel = .lastBar
            }
            else if e.family == .practice {panel = .spare}
            else if e.family == .sync {
                guard book.captureForNotice(e.ref) != nil else {unavailableAlert();return}
                syncNotice=e.ref
                panel = .sync
            }
            else {showAlerts(e.id)}
        case .message:
            guard let event=e.message,let account else {unavailableAlert();return}
            switch event.source {
            case "office":
                guard let space=event.space,account.spaces.contains(where:{$0.id==space}) else {unavailableAlert();return}
                showOffice(.locate(event.target,event.version,space),space:space)
            case "tool":
                guard let t=book.tool(event.target),t.version==event.version,t.space==event.space else {unavailableAlert();return}
                openTools(space:t.space,id:t.id)
            case "practice":
                guard let card=book.card(event.target),card.version==event.version,card.space==event.space,
                      card.note==event.note,card.eligible(in:book) else {unavailableAlert();return}
                showPractice(card:card.id)
            case "lecture":
                guard let m=book.marker(event.target),m.version==event.version,m.space==event.space,m.note==event.note else {unavailableAlert();return}
                showLecture(marker:m.id)
            case "voice":
                guard let clip=voiceIndex.first(where:{$0.id==event.target && $0.space==event.space}) else {unavailableAlert();return}
                showVoice(id:clip.id)
            case "decision":
                guard decisions.contains(where:{$0.id==event.target && $0.space==event.space && $0.version==event.version}) else {unavailableAlert();return}
                inbox(event.target)
            case "review":
                guard account.reviews.contains(where:{$0.id==event.target && $0.write.space==event.space}) else {unavailableAlert();return}
                reviewsID=event.target;panel = .review
            case "preparation":sessionJob=event.target;panel = .sessions
            case "worker":
                guard let note=book.note(event.note),note.space==event.space else {unavailableAlert();return}
                select(note.id);panel = .account
            case "device":panel = .account
            case "invitation":panel = .sharing
            case "thread":
                guard let note=book.note(event.note),note.space==event.space else {unavailableAlert();return}
                select(note.id);focusedDiscussion=event.target;panel = .feedback
            case "connector":panel = .sources
            default:unavailableAlert()
            }
        }
    }
    private func unavailableAlert() {
        showAlerts()
        message="This alert changed or is unavailable. Check the current list."
    }
    func processAlertCallbacks() async {
        guard DeviceDelivery.available,files.window==nil,!locked,stored,!busy else {return}
        let actions=AlertCallbacks.buffer.actions
        guard !actions.isEmpty,!processingNotices else {return}
        processingNotices=true
        defer {processingNotices=false}
        var authenticated=false
        if actions.contains(where:{$0.remote}),session != nil {
            authenticated=await authorizeNotice()
            noticeRetry=authenticated ? .distantPast:Date().addingTimeInterval(10)
        }
        guard stored,!locked else {return}
        for callback in actions {
            let plan=AlertPlan(book)
            let keys:[AlertRef]
            if callback.remote {
                if (callback.expires ?? 0)<=Date().alertMS || Date().timeIntervalSince(callback.date)>86400 {
                    AlertCallbacks.finish(callback)
                    if callback.action=="open" {unavailableAlert()}
                    continue
                }
                guard authenticated else {
                    if callback.action=="open",session==nil {message="Sign in to open this notification."}
                    continue
                }
                guard let current=plan.events.first(where:{$0.message?.id==callback.token}) else {
                    AlertCallbacks.finish(callback)
                    if callback.action=="open" {unavailableAlert()}
                    continue
                }
                if callback.grouped==true {
                    let ids=Set(book.alerts.groups?.first(where:{$0.contains(callback.token)}) ?? [callback.token])
                    keys=plan.events.filter{ids.contains($0.ref.id) && $0.message != nil}.map(\.ref)
                } else {keys=[current.ref]}
                if callback.action=="open",let outcome=recordedDecision(current) {
                    inbox(outcome.id,tab:"Results");AlertCallbacks.finish(callback);continue
                }
            } else {
                guard let route=book.alertJournal.accepted.first(where:{$0.token==callback.token}) else {
                    AlertCallbacks.finish(callback)
                    if callback.action=="open" {unavailableAlert()}
                    continue
                }
                keys=route.refs
            }
            let events=plan.events.filter{keys.contains($0.ref) && !$0.ended && $0.expiry>plan.now}
            if events.isEmpty {
                if callback.action=="open" {unavailableAlert()}
            } else if callback.action=="complete" {
                if events.count==1,!events[0].privateEvent,let task=eventTask(events[0].ref) {
                    // The versioned calendar operation is authoritative.
                    if scheduleEntries([.mark(.done,task,next:task.progress?.next ?? "")]) {
                        changeBook{$0.alertJournal.log(events[0].id,"Completed")}
                    }
                } else {unavailableAlert()}
            } else if callback.action=="open" || callback.action=="focus" {
                if events.count==1 {openAlert(events[0])}
                else {showAlerts(group:Set(events.map(\.ref)))}
            } else if let action=AlertAction(rawValue:callback.action) {
                if action == .stop,events[0].family == .focus {
                    changeBook{$0.alertJournal.log(events[0].id,"Cue stopped")}
                } else {
                    handleAlerts(action,refs:events.map(\.ref),at:callback.date,snoozeUntil:callback.snoozeUntil)
                }
            }
            if stored {AlertCallbacks.finish(callback)} else {break}
        }
    }
}
