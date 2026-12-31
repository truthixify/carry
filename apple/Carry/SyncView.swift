import SwiftUI

struct SyncLink:View {
    @Bindable var desk:Desk
    var body:some View {
        let pending=desk.book.activeChanges.count
        let large=desk.book.ledger.offer?.matches(desk.account)==true
        Button {desk.panel = .sync} label:{
            Label(large ? "Sync · Review download":pending==0 ? "Sync":"Sync · \(pending) pending",systemImage:"arrow.triangle.2.circlepath")
        }.accessibilityIdentifier("Workspace sync")
    }
}

struct SyncView:View {
    @Bindable var desk:Desk
    private var waiting:Bool {desk.book.ledger.unmetered && !TransferPath.shared.wifi}
    private func size(_ n:Int)->String {ByteCountFormatter.string(fromByteCount:Int64(n),countStyle:.file)}
    private var recent:[DeliveryEntry] {
        desk.book.ledger.entries.values.filter{$0.confirmed != nil}.sorted{$0.changed>$1.changed}
    }
    var body:some View {
        Form {
            if !desk.message.isEmpty || !desk.stored {Section {Notice(desk:desk)}}
            if let account=desk.account {
                let ledger=desk.book.ledger
                let pending=desk.book.activeChanges
                if let ref=desk.syncNotice {
                    Section("From Notifications") {
                        if let capture=desk.book.captureForNotice(ref),let entry=desk.book.delivery(capture) {
                            SyncItemView(desk:desk,account:account,item:entry)
                        } else {Text("This upload no longer needs the same action.")}
                        Button("All transfers"){desk.syncNotice=nil}
                    }
                }
                if let offer=ledger.offer,offer.matches(account) {
                    Section("Check data use") {
                        Text(offer.full ? "The service needs to refresh this workspace. Your drafts will stay on this device.":"The changes are larger than your automatic download limit.")
                        if offer.bytes<=100_000_000 {
                            Button("Download up to "+size(offer.bytes)){Task {await desk.approveDownload(offer)}}
                                .disabled(waiting || desk.busy || !desk.stored)
                        } else {Text("This update is larger than 100 MB. Reduce the active workspace before trying again.")}
                        Text("Close this screen to wait. This estimate covers the update, excluding network overhead.").font(.footnote)
                    }
                }
                Section {
                    if waiting {Label("Waiting for unmetered Wi-Fi",systemImage:"wifi.slash")}
                    else if desk.offline {Label("Offline",systemImage:"cloud.slash")}
                    LabeledContent("Waiting to sync",value:"\(pending.count)")
                    if let at=ledger.lastCheck ?? desk.book.refreshed {LabeledContent("Last check",value:at.formatted())}
                    if let at=ledger.lastAccepted {LabeledContent("Last receipt",value:at.asDate.formatted())}
                    Button("Sync now"){Task {await desk.refresh()}}.disabled(desk.busy || waiting || !desk.stored || ledger.offer?.matches(account)==true)
                } footer:{Text("Sync retries eligible changes. Items that need a decision stay here.")}
                Section {
                    Toggle("Sync over Wi-Fi only",isOn:Binding(get:{desk.book.ledger.unmetered},set:{value in
                        _=desk.changeBook{$0.ledger.unmetered=value}
                    })).disabled(desk.busy || !desk.stored)
                } footer:{Text("Pauses automatic sync and queued uploads on cellular or metered connections. Sign-in and actions you request online can still use data.")}
                let focused=desk.syncNotice.flatMap{desk.book.captureForNotice($0)?.call.operation}
                let remaining=pending.filter{$0.id != focused}
                if !remaining.isEmpty {
                    Section("On this device") {
                        ForEach(remaining){item in
                            SyncItemView(desk:desk,account:account,item:item)
                        }
                    }
                }
                let local=desk.book.drafts.filter{$0.pending==nil || $0.pending != $0.write}
                if !local.isEmpty {
                    Section {
                        ForEach(local){draft in
                            Button {desk.select(draft.id);desk.panel=nil} label:{
                                VStack(alignment:.leading,spacing:4) {
                                    Text(draft.write.title.isEmpty ? "Untitled note":draft.write.title)
                                    Text(draft.deliveryFailure ?? (draft.pending==nil ? "Open to review and send":"Newer edits are still here"))
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        }
                    } header:{Text("Unsent drafts")} footer:{Text("Drafts stay on this device until you save them to the workspace.")}
                }
                if !ledger.traffic.isEmpty {
                    Section {
                        DisclosureGroup("Sync data on this device") {
                            ForEach(ledger.traffic.keys.sorted(),id:\.self){key in
                                if let bytes=ledger.traffic[key] {
                                    VStack(alignment:.leading,spacing:4) {
                                        Text(key)
                                        Text("Sent \(size(max(bytes.sent,bytes.payloadSent))) · Received \(size(max(bytes.received,bytes.payloadReceived)))").font(.caption)
                                    }
                                }
                            }
                        }
                    } footer:{Text("Estimates include available request and response headers. Offline pack downloads appear in Last Bar. Automatic refreshes pause above 2 MB.")}
                }
                if !recent.isEmpty {
                    Section {
                        ForEach(recent.prefix(20)){item in
                            SyncItemView(desk:desk,account:account,item:item)
                        }
                    } header:{Text("Recent receipts")} footer:{Text("A receipt confirms delivery. Some changes still need review.")}
                }
            } else {Text("Sign in to check workspace sync.")}
        }
    }
}

private struct SyncItemView:View {
    @Bindable var desk:Desk
    let account:Account
    let item:DeliveryEntry
    private var clip:QueuedClip? {desk.book.clips.first{$0.call.operation==item.id}}
    private var project:String? {
        guard let space=item.space else {return nil}
        return account.spaces.first{$0.id==space}?.title ?? "Unavailable project"
    }
    private var title:String {
        if let clip {return clip.title}
        if item.kind=="Note",let id=item.target,let name=desk.book.draft(id)?.write.title ?? desk.book.note(id)?.title,!name.isEmpty {return name}
        return item.kind
    }
    private var status:String {
        if let receipt=item.confirmed {
            if receipt.review != nil {return "Received for review"}
            if let revision=receipt.revision {return "Accepted · version \(revision)"}
            if receipt.ignored==true {return "Already handled"}
            return "Accepted"
        }
        if item.device != account.device {return "Paused after sign-in"}
        if !item.dependencies.isEmpty {return "Waiting on \(item.dependencies.count) earlier change(s)"}
        if item.held || clip?.problem != nil {return "Needs attention"}
        if let retry=item.retry,retry>Date() {return "Retry after "+retry.formatted(date:.omitted,time:.standard)}
        return "Pending"
    }
    private func size(_ bytes:Int)->String {ByteCountFormatter.string(fromByteCount:Int64(bytes),countStyle:.file)}
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            Text(title).font(.headline).lineLimit(2)
            if let project {Text(project).font(.subheadline)}
            Text(status).foregroundStyle(.secondary).font(.footnote)
            if item.confirmed==nil {
                if item.total>0 {
                    let done=desk.uploadProgress[item.target ?? ""] ?? item.offset
                    ProgressView(value:Double(done),total:Double(item.total))
                    Text("\(size(done)) of \(size(item.total)) verified").font(.caption)
                }
                if let issue=item.issue ?? clip?.problem {Text(issue).font(.callout)}
                recovery
            } else {
                Text(item.confirmed?.at?.asDate.formatted() ?? item.changed.formatted()).font(.caption)
            }
            if item.uploadBytes+item.downloadBytes>0 {
                Text("Sent \(size(item.uploadBytes)) · Received \(size(item.downloadBytes))").font(.caption).foregroundStyle(.secondary)
            }
        }.padding(.vertical,4)
    }
    @ViewBuilder private var recovery:some View {
        if let clip {
            NavigationLink("Review capture"){LocalClip(desk:desk,item:clip)}
        } else if item.kind=="Note",let id=item.target {
            Button("Review note"){desk.select(id);desk.panel=nil}
        } else if item.kind=="Answer" {
            Button("Review answer"){desk.panel = .spare}
        } else if item.kind=="Calendar" {
            Button("Review calendar"){desk.panel = .calendar}
        } else if item.kind=="Focus" {
            Button("Review timer"){desk.showFocus()}
        } else if item.kind=="Switchbook" {
            Button("Review tool change"){desk.openTools(space:item.space,id:item.target)}
        } else if item.kind=="Paper Twin" || item.kind=="Paper photo" {
            Button("Review paper"){desk.openPaper(item.space)}
        } else if item.kind=="Practice" {
            Button("Review practice"){desk.showPractice(card:item.target)}
        } else if item.kind=="Lost Here" {
            Button("Check marker"){desk.showLecture(marker:item.target)}
        } else if item.kind=="Notification" {
            Button("Review notification"){desk.showAlerts()}
        } else if item.kind=="Withdraw" {
            Button("Review decisions"){desk.panel = .decisions}
        }
    }
}
