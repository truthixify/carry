import Foundation
import PDFKit
import ImageIO
import AVFAudio

struct PackRange:Encodable {
    let action="filePart"
    let owner,space,file,revision,digest:String
    let offset,length:Int
    init(owner:String,file meta:FileInfo,offset:Int) {
        self.owner=owner;space=meta.space;file=meta.file;revision=meta.revision;digest=meta.digest
        self.offset=offset;length=min(PackBudget.chunk,max(0,meta.bytes-offset))
    }
}
struct DownloadedPart:Decodable {
    let file,revision:String
    let offset,total:Int
    let hash:String
    let data:Data
}

struct PackFiles {
    let folder:URL
    let owner:String
    init(_ session:Session,root:URL) {
        folder=root.appending(path:"Readings").appending(path:session.fileKey)
        owner=session.owner
    }
    func prepare()throws {
        let manager=FileManager.default
        try manager.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.protectionKey:FileProtectionType.complete])
        var values=URLResourceValues();values.isExcludedFromBackup=true
        var url=folder
        try url.setResourceValues(values)
    }
    var available:Int {
        let values=try? folder.resourceValues(forKeys:[.volumeAvailableCapacityForImportantUsageKey,.volumeAvailableCapacityKey])
        return values?.volumeAvailableCapacityForImportantUsage.map(Int.init) ?? values?.volumeAvailableCapacity ?? 0
    }
    func original(_ item:PackEntry)->URL {folder.appending(path:item.key+".source")}
    func partial(_ item:PackEntry,pack:String)->URL {
        folder.appending(path:Data((pack+item.key).utf8).sha256+".partial")
    }
    func read(_ item:PackEntry)throws->Data {
        guard let data=try? Data(contentsOf:original(item),options:.mappedIfSafe) else {throw PackIssue.missing}
        guard item.meta.verify(data) else {throw PackIssue.corrupt}
        return data
    }
    func prefix(_ item:PackEntry,in pack:StudyPack)->Data {
        guard owner==pack.owner,let state=pack.progress[item.key],state.offset>0,state.offset<=item.meta.bytes,
              let value=try? Data(contentsOf:partial(item,pack:pack.id)),value.count>=state.offset else {return Data()}
        let accepted=Data(value.prefix(state.offset))
        return accepted.sha256==state.hash ? accepted:Data()
    }
    func append(_ part:DownloadedPart,for item:PackEntry,in pack:StudyPack)throws->PackReceipt {
        var data=prefix(item,in:pack)
        let expected=PackRange(owner:owner,file:item.meta,offset:data.count)
        guard owner==pack.owner,pack.entries.contains(item),part.file==expected.file,part.revision==expected.revision,
              part.offset==data.count,part.total==item.meta.bytes,part.data.count==expected.length,
              part.data.count>0,part.data.sha256==part.hash else {throw PackIssue.corrupt}
        data.append(part.data)
        let digest=data.sha256
        guard data.count<part.total || digest==item.meta.digest else {throw PackIssue.corrupt}
        do {try data.write(to:partial(item,pack:pack.id),options:[.atomic,.completeFileProtection])}
        catch {throw PackIssue.storage}
        return PackReceipt(offset:data.count,hash:digest,attempts:pack.progress[item.key]?.attempts ?? 0)
    }
    func finish(_ item:PackEntry,in pack:StudyPack)throws {
        let content=prefix(item,in:pack)
        guard item.meta.verify(content) else {throw PackIssue.corrupt}
        try Self.decode(content,as:item.meta)
        // Publish the immutable, revision-specific copy only after full
        // verification. Existing packs and user-owned input stay untouched.
        do {try content.write(to:original(item),options:[.atomic,.completeFileProtection])}
        catch {throw PackIssue.storage}
        try verify(item)
        try? FileManager.default.removeItem(at:partial(item,pack:pack.id))
    }
    func verify(_ item:PackEntry)throws {
        try Self.decode(read(item),as:item.meta)
    }
    // A receipt is an observation of this device's copy, not a promise
    // that the previous successful open still holds. Keep good prefixes.
    func checkedReceipt(_ item:PackEntry,in pack:StudyPack,at now:Date=Date())->PackReceipt {
        let attempts=pack.progress[item.key]?.attempts ?? 0
        do {
            guard pack.owner==owner,pack.entries.contains(item) else {throw PackIssue.stale}
            try verify(item)
            return PackReceipt(offset:item.meta.bytes,hash:item.meta.digest,opened:now,attempts:attempts,checked:now)
        } catch {
            let data=prefix(item,in:pack)
            return PackReceipt(offset:data.count,hash:data.isEmpty ? "":data.sha256,attempts:attempts,
                               checked:now,issue:error as? PackIssue ?? .local)
        }
    }
    static func text(_ data:Data)->String? {
        let encoding:String.Encoding
        if data.starts(with:[0xff,0xfe]) {encoding = .utf16LittleEndian}
        else if data.starts(with:[0xfe,0xff]) {encoding = .utf16BigEndian}
        else {encoding = .utf8}
        guard let text=String(data:data,encoding:encoding),!text.isEmpty,!text.contains("\0") else {return nil}
        return text
    }
    static func decode(_ data:Data,as meta:FileInfo)throws {
        guard !data.isEmpty,meta.verify(data) else {throw PackIssue.corrupt}
        switch meta.kind {
        case "pdf":
            let value=try StudyDocument(data:data,source:StudySource(meta))
            guard value.pdf.pageCount>0 else {throw PackIssue.unsupported}
            for page in 0..<value.pdf.pageCount {
                guard let leaf=value.pdf.page(at:page),!leaf.bounds(for:.mediaBox).isEmpty else {throw PackIssue.unsupported}
            }
            guard let first=value.pdf.page(at:0),first.thumbnail(of:CGSize(width:72,height:96),for:.mediaBox).cgImage != nil else {throw PackIssue.unsupported}
        case "photo":
            guard let source=CGImageSourceCreateWithData(data as CFData,nil),
                  CGImageSourceGetStatus(source) == .statusComplete,
                  CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,
                    kCGImageSourceThumbnailMaxPixelSize:512] as CFDictionary) != nil else {throw PackIssue.unsupported}
        case "audio":
            guard let player=try? AVAudioPlayer(data:data),player.duration.isFinite,player.duration>0 else {throw PackIssue.unsupported}
        case "csv","text","markdown":
            guard text(data) != nil else {throw PackIssue.unsupported}
        default:throw PackIssue.unsupported
        }
    }
    func remove(_ entries:[PackEntry],from pack:StudyPack,keeping others:[StudyPack])throws {
        guard pack.owner==owner else {throw CarryIssue.wrongAccount}
        let keep=Set(others.filter{$0.owner==owner && $0.state != .removed}.flatMap{$0.entries.map(\.key)})
        for entry in entries where pack.entries.contains(entry) {
            let purge=keep.contains(entry.key) ? [partial(entry,pack:pack.id)]:[partial(entry,pack:pack.id),original(entry)]
            for url in purge where FileManager.default.fileExists(atPath:url.path) {try FileManager.default.removeItem(at:url)}
        }
    }
}
