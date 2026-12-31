import Foundation
import SwiftUI
#if canImport(AlarmKit)
import AlarmKit
import ActivityKit
import AppIntents

@available(iOS 26.0, *)
struct CarryAlarmMetadata:AlarmMetadata {}

@available(iOS 26.0, *)
struct CarryStopAlarm:LiveActivityIntent {
    static var title:LocalizedStringResource = "Stop Carry alarm"
    static var isDiscoverable:Bool {false}
    @Parameter(title:"Alarm") var token:String
    init(){}
    init(_ id:String){token=id}
    @MainActor func perform() async throws ->some IntentResult {
        if AlertCallbacks.buffer.tickets.contains(where:{$0.token==token}) {
            try AlertCallbacks.add(.init(token:token,action:"stop"))
            AlertCallbacks.revoke(token)
        }
        return .result()
    }
}

@available(iOS 26.0, *)
struct CarrySnoozeAlarm:LiveActivityIntent {
    static var title:LocalizedStringResource = "Snooze Carry alarm"
    static var isDiscoverable:Bool {false}
    @Parameter(title:"Alarm") var token:String
    init(){}
    init(_ id:String){token=id}
    @MainActor func perform() async throws ->some IntentResult {
        guard let ticket=AlertCallbacks.buffer.tickets.first(where:{$0.token==token}),ticket.allowSnooze,
              let id=UUID(uuidString:token),ticket.expiry>Date(),AlarmManager.shared.authorizationState == .authorized else {
            return .result()
        }
        let time=Date().addingTimeInterval(TimeInterval(ticket.minutes*60))
        guard time<ticket.expiry else {return .result()}
        let callback=AlertCallback(token:token,action:"snooze",snoozeUntil:time)
        try AlertCallbacks.add(callback)
        try? AlarmManager.shared.stop(id:id)
        // A new fixed alarm makes snooze independent of a running view.
        try await AppleAlarms.schedule(ticket,at:time)
        return .result()
    }
}
#endif

@MainActor enum AppleAlarms {
    static var permission:AlertPermission {
        #if canImport(AlarmKit)
        if #available(iOS 26.0,*) {
            switch AlarmManager.shared.authorizationState {
            case .authorized:return .allowed
            case .notDetermined:return .undecided
            case .denied:return .denied
            @unknown default:return .unavailable
            }
        }
        #endif
        return .unavailable
    }
    static func requestAccess() async ->AlertPermission {
        #if canImport(AlarmKit)
        if #available(iOS 26.0,*),permission == .undecided {
            _=try? await AlarmManager.shared.requestAuthorization()
        }
        #endif
        return permission
    }
    static func confirmed()throws->[String:Date] {
        #if canImport(AlarmKit)
        if #available(iOS 26.0,*),permission.canSchedule {
            var result=[String:Date]()
            for value in try AlarmManager.shared.alarms {
                if case let .fixed(date)=value.schedule {result[value.id.uuidString.lowercased()]=date}
            }
            return result
        }
        #endif
        return [:]
    }
    static func cancel(_ token:String)throws {
        AlertCallbacks.revoke(token)
        #if canImport(AlarmKit)
        if #available(iOS 26.0,*),let id=UUID(uuidString:token),permission.canSchedule {
            try AlarmManager.shared.cancel(id:id)
        }
        #endif
    }
    static func schedule(_ ticket:AlarmTicket,at date:Date) async throws {
        #if canImport(AlarmKit)
        if #available(iOS 26.0,*),permission == .allowed,let id=UUID(uuidString:ticket.token),date>Date() {
            let snooze=ticket.allowSnooze ? AlarmButton(text:"Snooze",textColor:.white,systemImageName:"zzz"):nil
            let alert:AlarmPresentation.Alert
            if #available(iOS 26.1,*) {
                alert=AlarmPresentation.Alert(title:"Carry alarm",secondaryButton:snooze,
                                              secondaryButtonBehavior:snooze==nil ? nil:.custom)
            } else {
                alert=AlarmPresentation.Alert(title:"Carry alarm",stopButton:AlarmButton(text:"Stop",textColor:.white,systemImageName:"stop.fill"),
                    secondaryButton:snooze,secondaryButtonBehavior:snooze==nil ? nil:.custom)
            }
            let attributes=AlarmAttributes(presentation:AlarmPresentation(alert:alert),metadata:CarryAlarmMetadata(),tintColor:.pine)
            let config=AlarmManager.AlarmConfiguration.alarm(schedule:.fixed(date),attributes:attributes,
                stopIntent:CarryStopAlarm(ticket.token),secondaryIntent:ticket.allowSnooze ? CarrySnoozeAlarm(ticket.token):nil)
            try AlertCallbacks.setTicket(ticket)
            do {
                let result=try await AlarmManager.shared.schedule(id:id,configuration:config)
                guard result.id==id,case .scheduled=result.state,
                      AlertCallbacks.buffer.tickets.contains(ticket) else {
                    try? cancel(ticket.token)
                    throw CarryIssue.unconfirmed
                }
                return
            } catch {AlertCallbacks.revoke(ticket.token);throw error}
        }
        #endif
        throw CarryIssue.unconfirmed
    }
}
