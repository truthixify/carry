import SwiftUI

struct UploadReservation:Decodable,Identifiable,Equatable {
    let transfer,clip,stamp:String
    let size,received:Int
    let expires:Int64
    var id:String {transfer}
    var valid:Bool {
        [transfer,clip,stamp].allSatisfy{UUID(uuidString:$0) != nil} &&
        (1...8*1024*1024).contains(size) && (0...size).contains(received) && expires>0
    }
    func matches(_ item:QueuedClip,account:Account)->Bool {
        valid && item.device==account.device && item.valid(for:account.owner) && item.id==clip &&
        item.call.operation==transfer && item.call.command?.body?.original?.bytes==size
    }
}

struct ReleaseUpload:Encodable {
    struct Command:Encodable {
        let kind="release"
        let stamp:String
        let received:Int
    }
    let action="uploadClip"
    let owner,device,transfer,clip:String
    let command:Command
    init(_ reservation:UploadReservation,in account:Account) {
        owner=account.owner;device=account.device
        transfer=reservation.transfer;clip=reservation.clip
        command=Command(stamp:reservation.stamp,received:reservation.received)
    }
    func validate(_ reply:Reply)throws {
        guard reply.receipt==nil,let status=reply.upload,status.transfer==transfer,status.clip==clip,
              status.device==device,status.offset==0,status.prefix==Data().sha256 else {throw CarryIssue.unconfirmed}
    }
}

extension Notebook {
    // Persist the pause before contacting Carry. A dropped reply must never
    // immediately reserve the same space again on automatic sync.
    mutating func holdUpload(_ item:UploadReservation,at index:Int)throws {
        guard let account,clips.indices.contains(index),item.matches(clips[index],account:account),
              var row=delivery(clips[index]),row.confirmed==nil,
              row.owner==account.owner,row.device==account.device,
              row.id==item.transfer,row.target==item.clip else {throw CarryIssue.wrongAccount}
        row.held=true;row.retryAllowed=false;row.retry=nil;row.failureCode=nil;row.changed=Date()
        row.issue=region.label("Upload paused. Your file is still here. Choose Retry capture to send it again.")
        ledger.entries[row.id]=row
        localCaptures?[index].problem=row.issue
    }
    mutating func confirmRelease(_ item:UploadReservation) {
        guard var row=ledger.entries[item.id],row.target==item.clip,row.held,row.confirmed==nil else {return}
        row.offset=0;row.expires=nil;row.changed=Date()
        ledger.entries[row.id]=row
    }
}

struct UploadReservations:View {
    @Bindable var desk:Desk
    @Binding var info:AccountDetails
    let refreshing:Bool
    let usage:AccountUsage
    @State private var confirm:UploadReservation?
    @State private var working=false
    @State private var message=""
    private var current:Bool {
        !desk.locked && info.owner==desk.account?.owner && info.device==desk.account?.device
    }
    private var region:AccountPreferences {desk.book.region}
    private func stamp(_ ms:Int64)->String {region.date(ms.asDate)+" · "+region.time(ms.asDate)}
    private func bytes(_ n:Int)->String {
        Int64(n).formatted(.byteCount(style:.binary,allowedUnits:.all,spellsOutZero:false).locale(region.locale))
    }
    var body:some View {
        if current,let rows=usage.reservations,usage.uploads>0 || !message.isEmpty || working {
            Section {
                if !message.isEmpty {Text(LocalizedStringKey(message)).accessibilityIdentifier("usage.releaseMessage")}
                if working {ProgressView("Checking…")}
                ForEach(rows) {item in
                    VStack(alignment:.leading,spacing:7) {
                        if let account=desk.account,let clip=desk.book.clips.first(where:{item.matches($0,account:account)}) {
                            Text(verbatim:clip.title).font(.headline).privacySensitive()
                        } else {Text("Temporary upload on this device").font(.headline)}
                        LabeledContent("Received",value:bytes(item.received))
                        LabeledContent("Reserved",value:bytes(item.size))
                        LabeledContent("Expires",value:stamp(item.expires))
                        Button("Release reserved space",role:.destructive){confirm=item}
                            .disabled(!item.valid || refreshing || working || desk.busy || !desk.stored)
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("usage.release")
                            .alert("Release reserved space?",isPresented:Binding(
                                get:{confirm==item},
                                set:{shown in if !shown,confirm==item {confirm=nil}}
                            )) {
                                Button("Release reserved space",role:.destructive) {Task {await release(item)}}
                                Button("Cancel",role:.cancel) {}
                            } message:{
                                Text(bytes(item.size)+" · "+region.label("Only the waiting service copy will be removed. If the file is queued here, automatic upload will pause. You can retry from local captures."))
                            }
                    }
                }
                if usage.uploads>rows.count {
                    LabeledContent("Uploads from other devices",value:(usage.uploads-rows.count).formatted(.number.locale(region.locale)))
                    if let until=usage.nextOtherExpiry {LabeledContent("Next expiry",value:stamp(until))}
                    Text("Use the device that started the upload to manage it.")
                }
                Button("Review local captures"){desk.panel = .clips}
            } header:{Text("Temporary uploads")} footer:{
                Text("Waiting uploads reserve the full file size. Release the temporary copy here or wait for it to expire.")
            }
        }
    }
    private func release(_ item:UploadReservation)async {
        guard current,!working,!refreshing,info.limits?.reservations?.contains(item)==true else {return}
        working=true;message=""
        defer {working=false}
        do {
            try await desk.releaseUpload(item,owner:info.owner,device:info.device)
            guard current else {return}
            message="Reserved space released. Your local files are unchanged."
            let updated=try await desk.accountDetails()
            guard current,updated.owner==info.owner,updated.device==info.device,
                  let rows=updated.limits?.reservations,!rows.contains(where:{$0.stamp==item.stamp}) else {throw CarryIssue.unconfirmed}
            info=updated
        } catch {
            guard current else {return}
            if !message.isEmpty {
                message="Space released. Refresh usage to see the latest totals."
            } else if case CarryIssue.service("changed",_)=error {
                message="This upload changed. Refresh usage before trying again."
            } else if case UploadReleaseIssue.otherWindow=error {
                message="Open the window holding this file to manage its upload."
            } else {
                message="Release unconfirmed. Check local captures and refresh usage before retrying."
            }
        }
    }
}

enum UploadReleaseIssue:Error {
    case otherWindow
}
