import SwiftUI
import UIKit

struct PushReply:Decodable {
    let device,owner,state:String
    var until:Int64?
}

struct PushChange:Encodable {
    let action="applePush"
    let owner,device:String
    let command:Command
    struct Command:Encodable {
        var kind:String
        var token:String?
        var environment:String?
        var zone:String?
        var permission:AlertPermission?
        var disabled:[String]?
        var sound:Bool?
    }
}

@MainActor enum PushTokens {
    static var environment:String? {
        guard let value=Bundle.main.object(forInfoDictionaryKey:"CarryPushEnvironment") as? String else {return nil}
        switch (value,Bundle.main.bundleIdentifier) {
        case ("development","app.carrynotes.workspace.dev"),("production","app.carrynotes.workspace"):return value
        default:return nil
        }
    }
    static let changed=Notification.Name("CarryDeviceRegistrationChanged")
    private(set) static var value:Data?
    private(set) static var failed=false
    static func set(_ token:Data?) {
        value=token
        failed=token==nil
        NotificationCenter.default.post(name:changed,object:nil)
    }
    static func fetch(){
        guard environment != nil else {return}
        failed=false
        UIApplication.shared.registerForRemoteNotifications()
    }
    static func end(){
        if environment != nil {UIApplication.shared.unregisterForRemoteNotifications()}
        value=nil;failed=false
    }
}

extension AlertJournal {
    func pushActive(at date:Date)->Bool {
        settings.push && settings.notifications && settings.permission.canSchedule && (pushUntil ?? 0)>date.alertMS
    }
    var pushStatus:String {
        if pushRemoval==true {return "Off here. Waiting for the service to remove this device."}
        if !settings.push {return "Off"}
        if pushActive(at:Date()) {return "Registered for workspace updates"}
        return "Waiting for registration. Check your inbox in Carry."
    }
}

extension Desk {
    func setPush(_ enabled:Bool) {
        guard !locked,stored,account != nil,files.window==nil else {return}
        let current=book.alertJournal.settings
        if enabled && (PushTokens.environment==nil || !current.permission.canSchedule || !current.notifications) {return}
        guard changeBook({draft in
            draft.alertJournal.settings.push=enabled
            draft.alertJournal.pushRemoval=enabled ? nil:true
            draft.alertJournal.pushUntil=nil
        }) else {return}
        pushNotice=nil
        if !enabled {PushTokens.end()}
    }

    func syncPush(requestToken:Bool) async {
        guard DeviceDelivery.available,files.window==nil,!locked,stored,let session,let account,
              account.owner==session.owner,let environment=PushTokens.environment else {return}
        let initial=book.alertJournal
        let device=account.device
        guard initial.settings.push || initial.pushRemoval==true else {return}
        if initial.settings.push && (!initial.settings.notifications || !initial.settings.permission.canSchedule) {
            setPush(false)
            return
        }
        if registeringPush {repeatPush=true;return}
        var command=PushChange.Command(kind:"remove")
        if initial.settings.push {
            if requestToken {PushTokens.fetch();return}
            guard let data=PushTokens.value,!data.isEmpty else {
                if PushTokens.failed {pushNotice="Apple registration failed. Try again when connected."}
                return
            }
            command=PushChange.Command(kind:"enroll",token:data.map{String(format:"%02x",$0)}.joined(),environment:environment,
                zone:TimeZone.current.identifier,permission:initial.settings.permission,
                disabled:initial.settings.disabled.map(\.rawValue).sorted(),sound:initial.settings.allowsSound)
        }
        registeringPush=true
        defer {
            registeringPush=false
            if repeatPush {repeatPush=false;Task{await syncPush(requestToken:PushTokens.value==nil)}}
        }
        do {
            let call=PushChange(owner:account.owner,device:device,command:command)
            let reply=try await Service.shared.post(call,at:session.origin,token:session.token)
            guard self.session==session,self.account?.device==device,!locked,book.alertJournal.settings==initial.settings else {return}
            guard let receipt=reply.applePush,receipt.owner==account.owner,receipt.device==device else {throw CarryIssue.unconfirmed}
            if receipt.state=="removed" && !initial.settings.push {
                changeBook(clearMessage:false){$0.alertJournal.pushRemoval=nil;$0.alertJournal.pushUntil=nil}
            } else if receipt.state=="registered",initial.settings.push,let until=receipt.until,until>Date().alertMS {
                changeBook(clearMessage:false){$0.alertJournal.pushUntil=until}
            } else {throw CarryIssue.unconfirmed}
            pushNotice=nil
            await reconcileDelivery()
        } catch {
            guard self.session==session,!locked else {return}
            if case let CarryIssue.service(code,_)=error,["signed_out","wrong_owner"].contains(code) {
                await refresh(quiet:true)
            }
            pushNotice="Couldn’t confirm the change. The inbox is still available in Carry."
        }
    }
}

struct PushControls:View {
    @Bindable var desk:Desk
    @State private var confirm=false
    private var journal:AlertJournal {desk.book.alertJournal}
    var body:some View {
        if desk.account != nil {
            Section {
                if PushTokens.environment==nil {
                    Text("Remote notifications are unavailable in this build. Check the inbox in Carry.")
                } else {
                    Text(journal.pushStatus)
                    if let issue=desk.pushNotice {Text(issue).foregroundStyle(.secondary)}
                    if journal.settings.push {
                        Button("Turn off remote notifications"){desk.setPush(false)}
                    } else if journal.settings.notifications && journal.settings.permission.canSchedule {
                        Button("Enable remote notifications"){confirm=true}
                    } else {Text("Allow reminders on this device first.")}
                    if journal.settings.push || journal.pushRemoval==true {
                        Button("Check registration"){Task {await desk.syncPush(requestToken:true)}}
                    }
                }
            } header:{Text("Workspace updates")}
             footer:{Text("Choose immediate delivery or a daily group in notification settings. Remote notifications carry a private reference. Open Carry to view details.")}
             .disabled(desk.files.window != nil || desk.registeringPush)
             .alert("Allow workspace updates?",isPresented:$confirm){
                 Button("Cancel",role:.cancel){}
                 Button("Enable"){desk.setPush(true)}
             } message:{Text("Carry will register this device with the service for updates from your account, even when the app is closed.")}
        }
    }
}
