import Foundation
import UniformTypeIdentifiers
import SwiftUI

struct CopySettings:Codable,Equatable {
    var format="pdf"
    var space:String
    var note:String?
    var revision:Int?
    var annotations=false
    var history=false
    var audio=false
    var transcripts=false
    var privateNotes=false
}

struct TransferFile:Codable,Hashable {
    let path:String
    let bytes:Int
    let digest:String
    var received:Int?
}

struct CopyReport:Decodable {
    struct Entry:Decodable {let path,result:String}
    struct Omission:Decodable {let reason:String;let count:Int}
    let entries:[Entry]
    let warnings:[String]
    let omissions:[Omission]
    let notes,versions,files,folders,tasks,citations,pages,tables,annotations,links:Int
    let printPages:Int?
    var totals:String {
        let pairs=[(notes,"note"),(versions,"version"),(files,"file"),(folders,"folder"),(tasks,"task"),
                   (citations,"citation"),(pages,"sheet"),(tables,"table"),(annotations,"annotation"),(links,"link")]
        return pairs.filter{$0.0>0}.map{"\($0.0) \($0.1)"+($0.0==1 ? "":"s")}.joined(separator:" · ")
    }
}

struct ProjectTransfer:Decodable,Identifiable {
    let id,kind,title:String
    let expires:Int64
    let received,bytes:Int
    let space,conflict,proof,name,digest,anchor:String?
    let parts:[TransferFile]?
    let report:CopyReport?
    let options:CopySettings?
    var ready:Bool {proof != nil && report != nil}
    var incoming:Bool {kind=="import"}
    var expiry:Date {Date(timeIntervalSince1970:Double(expires)/1000)}
    var typeName:String {incoming ? "Import":kind=="pdf" ? "Submission PDF":"Editable ZIP"}
    var label:String {name ?? title}
    var size:String {ByteCountFormatter.string(fromByteCount:Int64(bytes),countStyle:.file)}
}

struct TransferReply:Decodable {
    var transfers:[ProjectTransfer]?
    var transfer:ProjectTransfer?
    var offset:Int?
    var data:Data?
    var done:Bool?
}
struct TransferCall:WorkspaceCall {
    struct Command:Encodable {
        var kind:String
        var transfer:String?
        var title,conflict:String?
        var files:[TransferFile]?
        var part,offset:Int?
        var data:Data?
        var proof:String?
        var options:CopySettings?
    }
    var action="portable"
    var owner:String?
    var operation:String?
    var command:Command?
    var transfer,proof:String?
    static func confirm(_ item:ProjectTransfer,owner:String)->Self {
        Self(action:"importProject",owner:owner,operation:item.id,transfer:item.id,proof:item.proof)
    }
}

enum CopyError:LocalizedError {
    case selection,missing,changed,invalid,unreadable,limit,interrupted
    var errorDescription:String? {
        switch self {
        case .selection:return "Choose one folder, a ZIP or files with different names."
        case .missing:return "Choose the same original files or folder to finish uploading."
        case .changed:return "A selected file has changed. Select the original or start a new import."
        case .invalid:return "The copy did not pass verification. Download it again."
        case .unreadable:return "Couldn’t read the complete selection. Check access in Files and try again."
        case .limit:return "Select up to 200 files of 8 MB each, up to 32 MB total, or one ZIP up to 32 MB."
        case .interrupted:return "Check Transfers to resume or retry."
        }
    }
}

struct SelectedFiles:Sendable {
    static let limit=32*1024*1024
    static let chunk=768*1024
    var title=""
    var files=[TransferFile]()
    var contents=[String:Data]()
    var skipped=0
    var bytes:Int {files.reduce(0){$0+$1.bytes}}
    static func read(_ urls:[URL],folder:Bool)throws->Self {
        guard let first=urls.first,!folder || urls.count==1 else {throw CopyError.selection}
        var result=Self()
        let name=folder ? first.lastPathComponent:first.deletingPathExtension().lastPathComponent
        result.title=String(name.prefix(100))
        let keys:Set<URLResourceKey>=[.fileSizeKey,.isDirectoryKey,.isRegularFileKey,.isSymbolicLinkKey,.isHiddenKey]
        func item(_ url:URL,path:String)throws {
            try Task.checkCancellation()
            let values=try url.resourceValues(forKeys:keys)
            guard values.isRegularFile==true,values.isSymbolicLink != true,values.isHidden != true else {
                result.skipped+=1;return
            }
            let key=path.precomposedStringWithCanonicalMapping
            guard !result.files.contains(where:{$0.path.lowercased()==key.lowercased()}) else {throw CopyError.selection}
            let zip = !folder && urls.count==1 && url.pathExtension.lowercased()=="zip"
            let allowance=min(limit-result.bytes,zip ? limit:PickedSource.limit)
            guard result.files.count<200,(values.fileSize ?? 0)<=allowance else {throw CopyError.limit}
            let handle=try FileHandle(forReadingFrom:url)
            defer {try? handle.close()}
            let data=try handle.read(upToCount:allowance+1) ?? Data()
            guard data.count<=allowance else {throw CopyError.limit}
            guard values.fileSize==nil || values.fileSize==data.count else {throw CopyError.unreadable}
            result.contents[key]=data
            result.files.append(TransferFile(path:key,bytes:data.count,digest:data.sha256))
        }
        for url in urls {
            let granted=url.startAccessingSecurityScopedResource()
            defer {if granted {url.stopAccessingSecurityScopedResource()}}
            if !folder {try item(url,path:url.lastPathComponent);continue}
            let root=url.standardizedFileURL
            let top=try root.resourceValues(forKeys:keys)
            guard top.isDirectory==true,top.isSymbolicLink != true else {throw CopyError.selection}
            func visit(_ parent:URL,depth:Int)throws {
                guard depth<25 else {throw CopyError.limit}
                let children=try FileManager.default.contentsOfDirectory(at:parent,includingPropertiesForKeys:Array(keys))
                for child in children {
                    try Task.checkCancellation()
                    let values=try child.resourceValues(forKeys:keys)
                    if values.isSymbolicLink==true || values.isHidden==true || child.lastPathComponent=="__MACOSX" {
                        result.skipped+=1;continue
                    }
                    let start=root.pathComponents
                    let full=child.standardizedFileURL.pathComponents
                    guard full.starts(with:start) else {throw CopyError.unreadable}
                    if values.isDirectory==true {try visit(child,depth:depth+1)}
                    else {try item(child,path:full.dropFirst(start.count).joined(separator:"/"))}
                }
            }
            try visit(root,depth:0)
        }
        guard !result.files.isEmpty else {throw CopyError.selection}
        result.files.sort{$0.path<$1.path}
        return result
    }
    func data(for part:TransferFile)throws->Data {
        guard let bytes=contents[part.path],let file=files.first(where:{$0.path==part.path}) else {throw CopyError.missing}
        guard file.digest==part.digest,bytes.count==part.bytes else {throw CopyError.changed}
        return bytes
    }
}

struct PortableDocument:FileDocument {
    static var readableContentTypes:[UTType] {[.pdf,.zip]}
    let data:Data
    init(_ bytes:Data) {data=bytes}
    init(configuration:ReadConfiguration)throws {
        guard let bytes=configuration.file.regularFileContents else {throw CopyError.unreadable}
        data=bytes
    }
    func fileWrapper(configuration:WriteConfiguration)throws->FileWrapper {FileWrapper(regularFileWithContents:data)}
}
