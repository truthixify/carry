import Foundation
import UserNotifications
import UIKit

@MainActor final class DeviceDelivery {
    static let shared=DeviceDelivery()
    private lazy var center=UNUserNotificationCenter.current()
    private var generation=UUID()
    static var available:Bool {
        guard let id=Bundle.main.bundleIdentifier else {return false}
        return id=="app.carrynotes.workspace" || id=="app.carrynotes.workspace.dev"
    }

    static func readPermissions(_ previous:DeviceAlertSettings) async ->DeviceAlertSettings {
        let system=await UNUserNotificationCenter.current().notificationSettings()
        var state=previous
        switch system.authorizationStatus {
        case .authorized:state.permission = .allowed
        case .provisional,.ephemeral:state.permission = .quiet
        case .denied:state.permission = .denied
        case .notDetermined:state.permission = .undecided
        @unknown default:state.permission = .unavailable
        }
        state.alarmAccess=AppleAlarms.permission
        state.sound=system.soundSetting == .enabled
        state.badge=system.badgeSetting == .enabled
        state.visual=system.alertSetting == .enabled && system.lockScreenSetting == .enabled
        return state
    }
    static func request(_ state:DeviceAlertSettings,alarm:Bool) async ->DeviceAlertSettings {
        var current=await readPermissions(state)
        if alarm {
            current.alarmAccess=await AppleAlarms.requestAccess()
            current.alarms=current.alarmAccess.canSchedule
        } else {
            if current.permission == .undecided {
                _=try? await UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound,.badge])
            }
            current=await readPermissions(current)
            current.notifications=current.permission.canSchedule
        }
        return current
    }
    func close(preserveRemoteOpen:Bool=false) {
        guard Self.available else {return}
        generation=UUID()
        let ids=Set(AlertCallbacks.buffer.tickets.map(\.token)).union((try? AppleAlarms.confirmed())?.keys.map{$0} ?? [])
        for token in ids {try? AppleAlarms.cancel(token)}
        var kept=AlertCallbacks.Buffer()
        if preserveRemoteOpen {
            kept.actions=AlertCallbacks.buffer.actions.filter{$0.remote && $0.action=="open" && Date().timeIntervalSince($0.date)<86400}
        }
        try? AlertCallbacks.write(kept)
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
        Task {try? await center.setBadgeCount(0)}
    }

    private func reminder(_ batch:AlertBatch,token:String,plan:AlertPlan) async throws {
        let content=UNMutableNotificationContent()
        content.title="Carry"
        content.body=batch.notificationBody(plan.prefs)
        content.categoryIdentifier=batch.category
        content.sound=plan.reminderSound ? .default:nil
        content.interruptionLevel=plan.passive ? .passive:.active
        var components=Calendar.civil.dateComponents([.year,.month,.day,.hour,.minute,.second],from:batch.time)
        components.timeZone = .gmt
        components.calendar=Calendar.civil
        let trigger=UNCalendarNotificationTrigger(dateMatching:components,repeats:false)
        guard let next=trigger.nextTriggerDate(),abs(next.timeIntervalSince(batch.time))<1.1 else {throw CarryIssue.unconfirmed}
        try await center.add(UNNotificationRequest(identifier:AlertCallbacks.prefix+token,content:content,trigger:trigger))
    }
    private func cancel(_ route:AcceptedRoute)throws {
        if route.alarm {
            try AppleAlarms.cancel(route.token)
            guard try AppleAlarms.confirmed()[route.token]==nil else {throw CarryIssue.unconfirmed}
        }
        else {
            let id=AlertCallbacks.prefix+route.token
            center.removePendingNotificationRequests(withIdentifiers:[id])
            center.removeDeliveredNotifications(withIdentifiers:[id])
        }
    }
    private func scheduled() async ->Set<String> {
        Set(await center.pendingNotificationRequests().compactMap { notice in
            notice.identifier.hasPrefix(AlertCallbacks.prefix) ? String(notice.identifier.dropFirst(AlertCallbacks.prefix.count)):nil
        })
    }
    func reconcile(plan:AlertPlan,prior:AlertJournal) async ->AlertJournal? {
        let run=UUID()
        generation=run
        var result=prior
        var gap=plan.gap
        var trouble:String?
        let pending=await scheduled()
        guard run==generation else {return nil}
        let native:[String:Date]
        do {native=try AppleAlarms.confirmed()}
        catch {native=[:];trouble="Couldn’t verify this device’s alarms. Check Clock before relying on a wake-up."}
        var chosen=[AcceptedRoute]()
        var confirmed=[AcceptedRoute]()
        let wanted=Set(plan.batches.map{plan.signature($0)})
        let live=Set(plan.events.filter{!$0.ended && !$0.archived}.map(\.id))
        let bypassed=Set(AlertCallbacks.buffer.actions.filter{$0.action=="snooze"}.map(\.token))
        let activeTokens=Set(prior.accepted.map(\.token))
        // Remove orphan requests after interruption between native acceptance
        // and writing the receipt. Never cancel unrelated system requests.
        let extras=pending.subtracting(activeTokens).map{AlertCallbacks.prefix+$0}
        if !extras.isEmpty {center.removePendingNotificationRequests(withIdentifiers:extras)}
        for token in native.keys where !activeTokens.contains(token) && !bypassed.contains(token) {try? AppleAlarms.cancel(token)}
        for old in prior.accepted {
            if bypassed.contains(old.token) {chosen.append(old);continue}
            let exists=old.alarm ? native[old.token].map{abs($0.timeIntervalSince(old.at.asDate))<1}==true:pending.contains(old.token)
            // AlarmKit may already have rescheduled this identifier from
            // a snooze intent while the app was closed.
            if old.alarm,let scheduled=native[old.token],!exists,
               let same=plan.batches.first(where:{$0.alarm && $0.refs==old.refs && abs(scheduled.timeIntervalSince($0.time))<1}) {
                let updated=AcceptedRoute(token:old.token,refs:old.refs,at:same.time.alertMS,expires:same.expiry.alertMS,
                    alarm:true,snooze:same.first.snooze,signature:plan.signature(same))
                chosen.append(updated);confirmed.append(updated)
            } else if old.at<=plan.now.alertMS,old.expires>plan.now.alertMS,
                      !old.alarm || native[old.token]==nil || exists,
                      old.refs.contains(where:{live.contains($0.key(plan.owner))}) {
                chosen.append(old)
            } else if wanted.contains(old.signature) && exists {
                chosen.append(old);confirmed.append(old)
            } else {
                do {
                    if !old.alarm || native[old.token] != nil {try cancel(old)}
                    else {AlertCallbacks.revoke(old.token)}
                    for ref in old.refs {result.log(ref.key(plan.owner),exists ? "Cancelled":"No longer scheduled",planned:old.at)}
                } catch {
                    trouble="A previous alarm may still ring. Check the device before relying on the new time."
                    chosen.append(old)
                }
            }
        }
        var added=[AcceptedRoute]()
        for batch in plan.batches where !confirmed.contains(where:{$0.signature==plan.signature(batch)}) {
            if run != generation {return nil}
            if Task.isCancelled {return nil}
            if batch.alarm && (trouble != nil || chosen.contains(where:{!$0.refs.isEmpty && bypassed.contains($0.token) && $0.refs==batch.refs})) {
                gap=min(gap ?? batch.time,batch.time);continue
            }
            let route=AcceptedRoute(token:newID(),refs:batch.refs,at:batch.time.alertMS,expires:batch.expiry.alertMS,alarm:batch.alarm,
                                    snooze:batch.first.snooze,signature:plan.signature(batch))
            do {
                if batch.alarm {
                    try await AppleAlarms.schedule(.init(token:route.token,minutes:route.snooze,expiry:batch.expiry,
                                                         allowSnooze:batch.first.family == .wake),at:batch.time)
                } else {try await reminder(batch,token:route.token,plan:plan)}
                if run != generation {try? cancel(route);return nil}
                added.append(route)
            } catch {
                gap=min(gap ?? batch.time,batch.time)
                trouble=batch.alarm ? "Alarm scheduling was not confirmed. Use Clock or choose a reminder.":"Couldn’t schedule every reminder on this device."
            }
        }
        let accepted=added.isEmpty ? pending:await scheduled()
        let alarms=added.contains(where:{$0.alarm}) ? (try? AppleAlarms.confirmed()) ?? [:]:native
        guard run==generation else {return nil}
        for route in added {
            if route.alarm ? alarms[route.token].map({abs($0.timeIntervalSince(route.at.asDate))<1})==true:accepted.contains(route.token) {
                confirmed.append(route);chosen.append(route)
                for ref in route.refs {result.log(ref.key(plan.owner),route.alarm ? "Alarm accepted":"Reminder accepted",planned:route.at)}
            } else {
                gap=min(gap ?? route.at.asDate,route.at.asDate)
                trouble="The device did not confirm every request. Check your settings."
                try? cancel(route)
            }
        }
        if result.settings.permission.canSchedule && result.settings.badge {
            try? await center.setBadgeCount(plan.prefs.badge && plan.prefs.center ? plan.unread:0)
        }
        guard run==generation else {return nil}
        result.accepted=chosen
        result.warning=trouble
        let records=confirmed.flatMap{route in route.refs.map{AlertRequestInfo(key:$0.key(plan.owner),at:route.at,alarm:route.alarm)}}.sorted{$0.key<$1.key}
        result.report=AlertWindow(checked:plan.now.alertMS,permission:result.settings.permission,alarms:result.settings.alarmAccess,
                                  next:records.map(\.at).min(),gap:gap?.alertMS,requests:Array(records.prefix(256)))
        return result
    }
}
