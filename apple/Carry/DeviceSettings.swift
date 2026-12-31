import SwiftUI
import AVFoundation
import UserNotifications

struct LocalReviewView:View {
    @Bindable var desk:Desk
    var body:some View {
        Section {
            ForEach(desk.book.drafts) {draft in
                Button {
                    desk.select(draft.id)
                    desk.panel=nil
                } label:{
                    VStack(alignment:.leading){
                        Text(draft.write.title.noteTitle)
                        Text(draft.changed.formatted()).font(.caption).foregroundStyle(.secondary)
                    }
                }.disabled(!desk.stored)
            }
        } header:{Text("On this device")} footer:{Text("Sign in to compare shared changes. Notes here stay private until you choose to copy one.")}
        Button("Sign in"){desk.signIn()}.disabled(desk.busy || !desk.stored)
    }
}

struct DeviceSettingsView:View {
    @Bindable var desk:Desk
    @State private var notifications="Checking…"
    @State private var files:Int?
    @State private var unreadable=0
    @State private var available:Int64?
    @State private var total:Int64?
    @Environment(\.scenePhase) var phase
    @Environment(\.openURL) private var openURL

    private var microphone:String {
        switch AVAudioApplication.shared.recordPermission {
        case .granted:return "Allowed"
        case .denied:return "Off"
        default:return "Not requested"
        }
    }
    private var camera:String {
        switch AVCaptureDevice.authorizationStatus(for:.video) {
        case .authorized:return "Allowed"
        case .notDetermined:return "Not requested"
        case .restricted:return "Restricted"
        default:return "Off"
        }
    }
    private func size(_ n:Int64)->String {ByteCountFormatter.string(fromByteCount:n,countStyle:.file)}
    var body:some View {
        if desk.account != nil {Section("Workspace") {SyncLink(desk:desk)}}
        Section {
            NavigationLink {RegionPanel(desk:desk)} label:{
                Label("Language & region",systemImage:"globe")
            }.accessibilityIdentifier("region.open")
            HelpLink(desk:desk)
        }
        Section("Reminders and alarms") {
            Button("Notification center and settings"){desk.showAlerts()}
        }
        Section("Calendar") {
            Button("Open calendar"){desk.panel = .calendar}
            Text("Calendar files are one-time imports. Reimport a file to compare updates. There is no ongoing external calendar connection.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        Section {
            NavigationLink {DeviceSpaceView(desk:desk)} label:{
                Label("Review storage",systemImage:"internaldrive")
            }.accessibilityIdentifier("storage.review")
            if let total {
                if unreadable>0 {
                    LabeledContent("Available local captures",value:size(total))
                    LabeledContent("Unavailable local files",value:unreadable.formatted(.number.locale(desk.book.region.locale)))
                } else {LabeledContent("Local captures",value:size(total))}
            }
            if let available {LabeledContent("Available",value:size(available))}
            if let files {Button("Review local files (\(files))"){desk.panel = .intake}}
            LabeledContent("Drafts",value:String(desk.book.drafts.count))
            LabeledContent("Waiting for receipts",value:String(desk.book.drafts.filter{$0.pending != nil}.count+desk.book.clips.count))
            if let refreshed=desk.book.refreshed {LabeledContent("Last sync",value:refreshed.formatted())}
            if desk.account != nil {
                Button("Sync now"){Task {await desk.refresh()}}.disabled(desk.busy || !desk.stored)
            }
        } header:{Text("Storage")} footer:{Text("Local drafts and recordings can be lost if you remove Carry or lose this device. Use Files to save a copy or send them to your workspace.")}
        Section("Access") {
            LabeledContent("Microphone",value:microphone)
            LabeledContent("Camera",value:camera)
            LabeledContent("Notifications",value:notifications)
            LabeledContent("Background refresh",value:UIApplication.shared.backgroundRefreshStatus == .available ? "Available":"Off")
            Button("Open system settings") {
                if let link=URL(string:UIApplication.openSettingsURLString){openURL(link)}
            }
        }.task(id:phase) {
            guard phase == .active else {return}
            let inbox=desk.inboxFiles
            total=nil;files=nil;unreadable=0;available=nil
            if let result=try? inbox.inventory(),let clips=try? inbox.recordings() {
                let items=result.items
                unreadable=result.unavailable
                total=items.reduce(Int64(0)){$0+Int64($1.bytes)}+clips.reduce(Int64(0)) {$0+Int64((try? $1.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0)}
                files=items.count+clips.count
                available=inbox.available
            }
            let settings=await UNUserNotificationCenter.current().notificationSettings()
            switch settings.authorizationStatus {
            case .authorized:notifications="Allowed"
            case .denied:notifications="Off"
            case .provisional:notifications="Quiet delivery"
            case .ephemeral:notifications="Temporary"
            default:notifications="Not requested"
            }
        }
    }
}
