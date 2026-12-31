import SwiftUI
import Foundation

@MainActor @Observable
final class PortableDesk {
    enum Tab:String,CaseIterable {case incoming="Import",outgoing="Export",list="Transfers"}
    let owner:String
    var tab:Tab
    var options:CopySettings
    var revision=""
    var title=""
    var keepName=false
    var selected:SelectedFiles?
    var item:ProjectTransfer?
    var transfers=[ProjectTransfer]()
    var loading=false
    var operation:String?
    var status=""
    var fraction:Double?
    var warning=""
    var pdf:Data?
    var document:PortableDocument?
    var saveFile=false
    var didSave=false
    @ObservationIgnored private var running:Task<Void,Never>?
    @ObservationIgnored private var version=0
    init(account:Account,space:String?,note:String?,outgoing:Bool) {
        owner=account.owner
        tab=outgoing ? .outgoing:.incoming
        options=CopySettings(space:space ?? account.spaces.first?.id ?? "",note:note)
    }
    func reset() {
        running?.cancel()
        running=nil
        version+=1
        operation=nil;loading=false;status="";fraction=nil;warning=""
        pdf=nil;document=nil;didSave=false;saveFile=false
        item=nil;selected=nil;title="";keepName=false
        transfers=[]
    }
    func choose(_ next:Tab,desk:Desk) {
        reset()
        tab=next
        desk.message=""
        if next == .list {reload(desk)}
    }
    private func run(_ desk:Desk,label:String,id:String?=nil,work:@escaping @MainActor () async throws->Void) {
        guard !loading,owner==desk.session?.owner else {return}
        status=label;fraction=nil;warning="";desk.message=""
        operation=id;loading=true
        let active=version
        running=Task {
            defer {
                if version==active {loading=false;status="";operation=nil;fraction=nil;running=nil}
            }
            do {try await work()}
            catch is CancellationError {}
            catch where !Task.isCancelled && version==active {
                if desk.message.isEmpty {warning=(error as? CopyError)?.localizedDescription ?? CopyError.interrupted.localizedDescription}
            } catch {}
        }
    }
    private func request(_ desk:Desk,_ c:TransferCall.Command) async throws->TransferReply {
        try Task.checkCancellation()
        guard owner==desk.session?.owner,!desk.locked,
              let result=await desk.readBound(TransferCall(owner:owner,command:c))?.portable else {throw CopyError.interrupted}
        try Task.checkCancellation()
        return result
    }
    func pick(_ urls:[URL],folder:Bool,desk:Desk) {
        run(desk,label:"Checking originals") { [self] in
            let read=Task.detached(priority:.userInitiated){try SelectedFiles.read(urls,folder:folder)}
            do {
                let input=try await withTaskCancellationHandler(operation:{try await read.value},onCancel:{read.cancel()})
                try Task.checkCancellation()
                if item==nil {title=input.title}
                selected=input
            } catch let e as CopyError {throw e}
            catch {throw CopyError.unreadable}
        }
    }
    func reload(_ desk:Desk) {
        run(desk,label:"Checking transfers"){ [self] in
            transfers=try await request(desk,.init(kind:"list")).transfers ?? []
        }
    }
    func inspect(_ value:ProjectTransfer) {
        item=value;title=value.title;keepName=value.conflict=="keep";warning="";pdf=nil;didSave=false;selected=nil
    }
    func discard(_ id:String,desk:Desk) {
        reset()
        tab = .list
        run(desk,label:"Removing temporary copy"){ [self] in
            _=try await request(desk,.init(kind:"discard",transfer:id))
            transfers=try await request(desk,.init(kind:"list")).transfers ?? []
        }
    }
    func review(_ desk:Desk) {
        let id=item?.id ?? newID()
        run(desk,label:"Starting import",id:id) { [self] in
            var state=item
            if state==nil,let selected {
                state=try await request(desk,.init(kind:"start",transfer:id,title:title,
                              conflict:keepName ? "keep":"rename",files:selected.files)).transfer
            }
            guard var current=state,let parts=current.parts else {throw CopyError.interrupted}
            for (index,part) in parts.enumerated() {
                var offset=part.received ?? 0
                guard offset<part.bytes else {continue}
                guard let selected else {throw CopyError.missing}
                let data=try selected.data(for:part)
                status="Uploading "+part.path
                while offset<part.bytes {
                    let end=min(part.bytes,offset+SelectedFiles.chunk)
                    fraction=Double(current.received)/Double(max(1,current.bytes))
                    let reply=try await request(desk,.init(kind:"upload",transfer:id,part:index,offset:offset,
                                                          data:data.subdata(in:offset..<end)))
                    guard let verified=reply.transfer else {throw CopyError.interrupted}
                    current=verified;offset=end
                }
            }
            self.item=current;self.selected=nil;fraction=nil;status="Checking folders, links and originals"
            guard let ready=try await request(desk,.init(kind:"preview",transfer:id)).transfer,ready.ready else {throw CopyError.interrupted}
            inspect(ready)
        }
    }
    func confirm(_ desk:Desk) async {
        guard let item,item.ready,item.incoming,desk.stored,desk.account?.owner==owner else {return}
        guard let space=await desk.projectCall(TransferCall.confirm(item,owner:owner))?.receipt?.space else {return}
        reset()
        if let note=desk.account?.notes.first(where:{$0.space==space}) {
            desk.select(note.id);desk.panel=nil
        } else {desk.panel = .projects}
    }
    func prepare(_ desk:Desk) {
        let id=newID()
        var settings=options
        settings.revision=settings.history ? nil:Int(revision)
        run(desk,label:settings.format=="pdf" ? "Laying out PDF":"Preparing documents and originals",id:id){ [self] in
            guard let value=try await request(desk,.init(kind:"export",transfer:id,options:settings)).transfer,
                value.ready else {throw CopyError.interrupted}
            inspect(value)
            if value.kind=="pdf" {pdf=try await receive(value,desk)}
        }
    }
    private func receive(_ item:ProjectTransfer,_ desk:Desk) async throws->Data {
        guard item.bytes>0,item.bytes<=SelectedFiles.limit,let proof=item.proof else {throw CopyError.invalid}
        var data=Data()
        status="Receiving "+item.label
        while data.count<item.bytes {
            fraction=Double(data.count)/Double(item.bytes)
            let reply=try await request(desk,.init(kind:"download",transfer:item.id,offset:data.count,proof:proof))
            guard let chunk=reply.data,!chunk.isEmpty,reply.offset==data.count+chunk.count,
                data.count+chunk.count<=item.bytes,reply.done==(data.count+chunk.count==item.bytes) else {throw CopyError.invalid}
            data.append(chunk)
        }
        guard data.sha256==item.digest else {throw CopyError.invalid}
        return data
    }
    func download(_ desk:Desk,showPreview:Bool) {
        guard let item,!item.incoming,item.ready else {return}
        run(desk,label:"Checking copy",id:item.id){ [self] in
            let bytes=try await receive(item,desk)
            if showPreview {pdf=bytes}
            else {document=PortableDocument(bytes);saveFile=true}
        }
    }
}
