import Foundation
import UniformTypeIdentifiers

enum SharedInput {
    private static func file(_ provider:NSItemProvider,_ type:UTType) async throws ->IncomingShare {
        let suggested=provider.suggestedName
        return try await withCheckedThrowingContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier:type.identifier) {url,_ in
                // The provider may revoke this URL as soon as the callback returns.
                guard let url else {continuation.resume(throwing:IncomingShare.Problem.invalid);return}
                do {
                    let values=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
                    guard values.isRegularFile==true,values.isSymbolicLink != true else {throw IncomingShare.Problem.invalid}
                    guard (values.fileSize ?? 0)<=IncomingShare.maximum else {throw IncomingShare.Problem.tooLarge}
                    let input=try FileHandle(forReadingFrom:url)
                    defer {try? input.close()}
                    let data=try input.read(upToCount:IncomingShare.maximum+1) ?? Data()
                    guard values.fileSize==nil || values.fileSize==data.count else {throw IncomingShare.Problem.invalid}
                    var name=suggested ?? url.lastPathComponent
                    if (name as NSString).pathExtension.isEmpty,let ext=type.preferredFilenameExtension {
                        name+="."+ext
                    }
                    if !IncomingShare.extensions.contains((name as NSString).pathExtension.lowercased()) {
                        name=url.lastPathComponent
                    }
                    continuation.resume(returning:try IncomingShare(kind:.file,name:name,data:data))
                } catch {continuation.resume(throwing:error)}
            }
        }
    }

    private static func text(_ provider:NSItemProvider,link:Bool) async throws ->IncomingShare {
        if link && provider.canLoadObject(ofClass:NSURL.self) {
            return try await withCheckedThrowingContinuation { continuation in
                provider.loadObject(ofClass:NSURL.self) { object,_ in
                    guard let url=object as? URL else {continuation.resume(throwing:IncomingShare.Problem.invalid);return}
                    do {continuation.resume(returning:try IncomingShare.words(url.absoluteString,linkOnly:true))}
                    catch {continuation.resume(throwing:error)}
                }
            }
        }
        let type=link ? UTType.url:UTType.plainText
        return try await withCheckedThrowingContinuation {continuation in
            provider.loadItem(forTypeIdentifier:type.identifier,options:nil) {value,_ in
                do {
                    if let url=value as? URL {
                        continuation.resume(returning:try IncomingShare.words(url.absoluteString,linkOnly:true))
                    } else if let string=value as? String {
                        continuation.resume(returning:try IncomingShare.words(string,linkOnly:link))
                    } else if let bytes=value as? Data,let string=String(data:bytes,encoding:.utf8) {
                        continuation.resume(returning:try IncomingShare.words(string,linkOnly:link))
                    } else {throw IncomingShare.Problem.invalid}
                } catch {continuation.resume(throwing:error)}
            }
        }
    }

    static func read(_ provider:NSItemProvider) async throws ->IncomingShare {
        let types=provider.registeredTypeIdentifiers.compactMap {UTType($0)}
        if types.contains(where:{$0.conforms(to:.url) && !$0.conforms(to:.fileURL)}) {
            return try await text(provider,link:true)
        }
        for type in types {
            let ext=type.preferredFilenameExtension ?? ""
            if type == .plainText || type == .utf8PlainText {
                if provider.suggestedName==nil {return try await text(provider,link:false)}
            }
            if IncomingShare.extensions.contains(ext) {return try await file(provider,type)}
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            return try await text(provider,link:false)
        }
        throw IncomingShare.Problem.invalid
    }
}
