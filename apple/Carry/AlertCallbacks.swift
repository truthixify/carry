import Foundation
import UserNotifications
import UIKit

struct AlertCallback:Codable,Equatable,Identifiable {
    var id=newID()
    var token:String
    var action:String
    var date=Date()
    var remote=false
    var grouped:Bool?
    var expires:Int64?
    var snoozeUntil:Date?
}
struct AlarmTicket:Codable,Equatable {
    let token:String
    let minutes:Int
    let expiry:Date
    let allowSnooze:Bool
}

// A system interaction can precede first unlock or the scene opening.
// The handoff file contains opaque identifiers and choices only. Access
// to a project, calendar or note is checked in the signed-in notebook.
@MainActor enum AlertCallbacks {
    struct Buffer:Codable {
        var tickets:[AlarmTicket]=[]
        var actions:[AlertCallback]=[]
    }
    static var file:URL {DeviceStore.home.appending(path:"system-actions.json")}
    static var buffer:Buffer {
        guard let data=try? Data(contentsOf:file) else {return Buffer()}
        return (try? JSONDecoder().decode(Buffer.self,from:data)) ?? Buffer()
    }
    static let changed=Notification.Name("CarryAlertActionsChanged")
    static let prefix="carry."
    static func write(_ value:Buffer)throws {
        var folder=file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        var options=URLResourceValues();options.isExcludedFromBackup=true
        try folder.setResourceValues(options)
        try JSONEncoder().encode(value).write(to:file,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
    }
    static func setTicket(_ value:AlarmTicket)throws {
        var data=buffer
        data.tickets.removeAll{$0.token==value.token || $0.expiry<Date()}
        data.tickets.append(value)
        try write(data)
    }
    static func revoke(_ token:String) {
        var state=buffer
        state.tickets.removeAll{$0.token==token}
        try? write(state)
    }
    static func add(_ input:AlertCallback)throws {
        guard UUID(uuidString:input.token) != nil else {return}
        var state=buffer
        if state.actions.contains(where:{$0.token==input.token && $0.action==input.action && $0.remote==input.remote && abs($0.date.timeIntervalSince(input.date))<2}) {return}
        state.actions.append(input)
        try write(state)
        NotificationCenter.default.post(name:changed,object:nil)
    }
    static func finish(_ callback:AlertCallback) {
        var state=buffer
        state.actions.removeAll{$0.id==callback.id}
        try? write(state)
    }
}

final class CarryNoticeDelegate:NSObject,UIApplicationDelegate,UNUserNotificationCenterDelegate {
    func application(_ application:UIApplication,didFinishLaunchingWithOptions options:[UIApplication.LaunchOptionsKey:Any]?=nil)->Bool {
        let center=UNUserNotificationCenter.current()
        center.delegate=self
        let snooze=UNNotificationAction(identifier:"snooze",title:"Snooze",options:[.foreground,.authenticationRequired])
        let done=UNNotificationAction(identifier:"complete",title:"Mark complete",options:[.foreground,.authenticationRequired])
        let skip=UNNotificationAction(identifier:"skip",title:"Skip this time",options:[.foreground,.authenticationRequired])
        let focus=UNNotificationAction(identifier:"focus",title:"Open timer",options:[.foreground,.authenticationRequired])
        let choices:[String:[UNNotificationAction]]=["task":[done,snooze],"brief":[snooze,skip],"focus":[focus],"open":[snooze],"group":[]]
        let categories=choices.map{UNNotificationCategory(identifier:$0.key,actions:$0.value,intentIdentifiers:[],options:.customDismissAction)}
        center.setNotificationCategories(Set(categories))
        return true
    }
    func application(_ application:UIApplication,didRegisterForRemoteNotificationsWithDeviceToken token:Data) {
        PushTokens.set(token)
    }
    func application(_ application:UIApplication,didFailToRegisterForRemoteNotificationsWithError error:Error) {
        PushTokens.set(nil)
    }
    private func record(_ input:UNNotificationRequest,_ action:String) async {
        let token:String
        let remote=input.trigger is UNPushNotificationTrigger
        if remote {
            guard let key=input.content.userInfo["event"] as? String else {return}
            token=key
        } else {
            guard input.identifier.hasPrefix("carry.") else {return}
            token=String(input.identifier.dropFirst(6))
        }
        let userInfo=input.content.userInfo
        try? AlertCallbacks.add(AlertCallback(token:token,action:action,remote:remote,grouped:userInfo["grouped"] as? Bool,
            expires:(userInfo["expires"] as? NSNumber)?.int64Value))
    }
    func userNotificationCenter(_ center:UNUserNotificationCenter,willPresent notification:UNNotification) async ->UNNotificationPresentationOptions {
        await record(notification.request,"observe")
        if notification.request.content.interruptionLevel == .passive {return [.list,.badge]}
        return [.banner,.list,.sound,.badge]
    }
    func userNotificationCenter(_ center:UNUserNotificationCenter,didReceive response:UNNotificationResponse) async {
        let command:String
        switch response.actionIdentifier {
        case UNNotificationDefaultActionIdentifier:command="open"
        case UNNotificationDismissActionIdentifier:command="dismiss"
        case "complete","snooze","skip","focus":command=response.actionIdentifier
        default:return
        }
        await record(response.notification.request,command)
    }
}
