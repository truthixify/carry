import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

protocol WorkspaceCall:Encodable {
    var owner:String? {get}
    var operation:String? {get}
}
extension Call:WorkspaceCall {}

struct FileCall:WorkspaceCall {
    let action:String
    var owner:String?
    let space,file:String
    var operation,revision,include,previous,name:String?
    var bytes:Int?
    var sha256,data,charset,note,block,page:String?
    var base:Int?
}

struct FileInfo:Codable,Identifiable,Hashable {
    let file,space,name,revision,mime,digest,provider,kind,searchable:String
    let bytes:Int
    let capturedAt:Int64
    let preview:Bool
    var id:String {file+"@"+revision}
    var size:String {ByteCountFormatter.string(fromByteCount:Int64(bytes),countStyle:.file)}
    var date:Date {Date(timeIntervalSince1970:Double(capturedAt)/1000)}
    var source:String {provider=="local" ? "Imported file":provider=="box-sample" ? "Box sample":"Box"}
    var icon:String {
        switch kind {
        case "pdf":return "doc.richtext"
        case "audio":return "waveform"
        case "photo":return "photo"
        case "csv":return "tablecells"
        default:return "doc.text"
        }
    }
    func verify(_ bytes:Data)->Bool {
        bytes.count==self.bytes && bytes.sha256==digest
    }
}
struct FileViewData:Decodable {
    let meta:FileInfo
    let versions:[FileInfo]
    var details:Details?
    var data,thumbnail:String?
    struct Details:Decodable {
        var locations:[Location]
        var encoding:String?
        var duration:Double?
        var scans:[Int]?
        var headers:[String]?
        var rows:[[String]]?
    }
    struct Location:Decodable {
        let label,text:String
        var heading:String?
        var page,line,row:Int?
    }
    var image:UIImage? {
        guard let thumbnail,let data=Data(base64Encoded:thumbnail) else {return nil}
        return UIImage(data:data)
    }
    var original:Data? {
        guard let data,let bytes=Data(base64Encoded:data),meta.verify(bytes) else {return nil}
        return bytes
    }
}
extension Data {
    var sha256:String {SHA256.hash(data:self).map {String(format:"%02x",$0)}.joined()}
}
extension Dictionary where Key==String,Value==Carry.Value {
    var sourceReference:SourceReference? {
        guard kind=="attachment",self["format"] == .string("carry-file-1"),
              let file=self["file"]?.string,let revision=self["revision"]?.string,
              let digest=self["digest"]?.string,let name=self["name"]?.string else {return nil}
        return SourceReference(file:file,revision:revision,digest:digest,name:name)
    }
}
struct SourceReference:Equatable {
    let file,revision,digest,name:String
    var id:String {file+"@"+revision}
}

struct PickedSource:Identifiable {
    let id:String
    init(id:String=newID(),name:String,bytes:Data) {
        self.id=id
        self.name=name
        self.bytes=bytes
    }
    let name:String
    let bytes:Data
    var newFile=newID()
    static let limit=IncomingShare.maximum
    static let extensions=IncomingShare.extensions
    static var types:[UTType] {extensions.compactMap {UTType(filenameExtension:$0)}}
    enum Problem:LocalizedError {
        case type,size,unreadable
        var errorDescription:String? {
            switch self {
            case .type:return "Choose a PDF, text, Markdown, CSV, photo or audio file."
            case .size:return "This file exceeds 8 MB. Choose a smaller file. The original is unchanged."
            case .unreadable:return "Couldn't read the complete file. Download it to Files and choose it again."
            }
        }
    }
    static func read(_ url:URL) throws -> Self {
        guard extensions.contains(url.pathExtension.lowercased()) else {throw Problem.type}
        let granted=url.startAccessingSecurityScopedResource()
        defer {if granted {url.stopAccessingSecurityScopedResource()}}
        let values=try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey])
        guard values.isRegularFile==true else {throw Problem.unreadable}
        if let count=values.fileSize,count>limit {throw Problem.size}
        let input=try FileHandle(forReadingFrom:url)
        defer {try? input.close()}
        let bytes=try input.read(upToCount:limit+1) ?? Data()
        guard bytes.count<=limit else {throw Problem.size}
        guard !bytes.isEmpty,values.fileSize==nil || values.fileSize==bytes.count else {throw Problem.unreadable}
        return PickedSource(name:url.lastPathComponent,bytes:bytes)
    }
    func call(owner:String,space:String,previous:FileInfo?,encoding:String)->FileCall {
        FileCall(action:"importSource",owner:owner,space:space,file:previous?.file ?? newFile,operation:id,
                 previous:previous?.revision,name:name,bytes:bytes.count,sha256:bytes.sha256,data:bytes.base64EncodedString(),charset:encoding)
    }
}

struct SavedOriginal:FileDocument {
    static var readableContentTypes:[UTType] {[.data]}
    var data:Data
    init(data:Data) {self.data=data}
    init(configuration:ReadConfiguration)throws {
        guard let original=configuration.file.regularFileContents else {throw PickedSource.Problem.unreadable}
        data=original
    }
    func fileWrapper(configuration:WriteConfiguration)throws->FileWrapper {FileWrapper(regularFileWithContents:data)}
}
