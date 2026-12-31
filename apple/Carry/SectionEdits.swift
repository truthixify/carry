import Foundation

extension String {
    func containsOffsets(_ range:NSRange) -> Bool {
        let source=self as NSString
        guard range.location>=0,range.length>=0,range.location<=source.length,range.length<=source.length-range.location else {return false}
        return [range.location,NSMaxRange(range)].allSatisfy { offset in
            offset==source.length || !(0xdc00...0xdfff).contains(source.character(at:offset))
        }
    }
}

extension Array where Element==SectionBlock {
    var plainText:String { map(\.plainText).joined(separator:"\n\n") }

    // Keep removed objects in the draft for Restore. Only project visible
    // objects into a share, copy or list of editable sections.
    func onVisiblePages(_ pages:[InkPage],remembering ids:[String]=[]) -> Self {
        var live=Set(ids)
        for page in pages {
            if page.removed { live.remove(page.id) } else { live.insert(page.id) }
        }
        return filter { item in
            guard item.kind=="sticker" || (item.kind=="attachment" && item["page"] != nil) else {return true}
            return item["page"]?.string.map(live.contains) ?? false
        }
    }

    // A copy must not bind a question or a paper label to the source account.
    func copiedSections(pages:[String:String],guest:Bool) -> Self {
        let ids=Dictionary(uniqueKeysWithValues:map{($0.key,newID())})
        return compactMap { original -> SectionBlock? in
            guard let id=ids[original.key] else { return nil }
            let value=original.setting("id",.string(id))
            switch original.kind {
            case "text":return value.setting("inkSource",nil).setting("pdfCitation",nil)
            case "table","list","tag":return value
            case "annotation":
                guard let ref=original["block"]?.string,let replacement=ids[ref],original["source"]==nil else {
                    return .block("text",text:original.plainText)
                }
                return value.setting("block",.string(replacement)).setting("revision",.int(1))
            case "sticker":
                guard let old=original["page"]?.string,let new=pages[old] else {
                    // Only visible labels reach this point. Keep newly typed
                    // words when there is no local copy of the original sheet.
                    return .block("text",text:original.bodyText)
                }
                return value.setting("page",.string(new))
            case "link" where guest && value["url"] != nil && value["target"]==nil:return value
            default:return .block("text",text:original.plainText)
            }
        }
    }

    func splitSection(_ key:String,at offset:Int) -> Self? {
        guard let index=firstIndex(where:{$0.kind=="text" && $0.key==key}), count<500 else { return nil }
        let source=self[index], string=source.bodyText as NSString
        guard offset>=0, offset<=string.length,
              source.bodyText.containsOffsets(NSRange(location:offset,length:0)) else {return nil}
        let left=source.setting("text",.string(string.substring(to:offset)))
            .setting("marks",source.clippedMarks(from:0,to:offset))
        let right=SectionBlock.block("text",text:string.substring(from:offset))
            .setting("marks",source.clippedMarks(from:offset,to:string.length))
        var copy=self
        copy.replaceSubrange(index...index,with:[left,right])
        return copy
    }

    func joinedSection(_ key:String,visible:[SectionBlock]?=nil) -> Self? {
        let shown=visible ?? self
        guard let index=shown.firstIndex(where:{$0.key==key && $0.kind=="text"}),index>0,
              shown[index-1].kind=="text",let previous=firstIndex(of:shown[index-1]),
              let i=firstIndex(of:shown[index]),previous<i else {return nil}
        let left=self[previous],right=self[i],offset=left.bodyText.utf16.count
        let text=left.bodyText+right.bodyText
        var marks=left["marks"]?.array ?? []
        for item in right["marks"]?.array ?? [] {
            let mark=item.object
            marks.append(.object(mark.setting("id",.string(newID()))
                .setting("start",.int((mark["start"]?.integer ?? 0)+offset))
                .setting("end",.int((mark["end"]?.integer ?? 0)+offset))))
        }
        guard marks.count<=200,text.utf16.count<=100_000 else {return nil}
        var copy=self
        copy[previous]=left.setting("text",.string(text)).setting("marks",marks.isEmpty ? nil:.list(marks))
        copy.remove(at:i)
        return copy
    }
}
extension Dictionary where Key==String,Value==Carry.Value {
    var plainText:String {
        switch kind {
        case "table":return rows.map{$0.joined(separator:"\t")}.joined(separator:"\n")
        case "list":return items.enumerated().map{ (i,item) in
            (self["ordered"] == .bool(true) ? "\(i+1). ":"• ")+item
        }.joined(separator:"\n")
        case "link":return bodyText+(self["url"]?.string.map{" (\($0))"} ?? "")
        case "annotation":return "“\(self["excerpt"]?.string ?? "")”\n"+bodyText
        default:return bodyText.isEmpty && !supported ? (self["name"]?.string ?? "[\(kind)]") : bodyText
        }
    }
    var items:[String] { self["items"]?.array.map{$0.string ?? ""} ?? [] }
    var rows:[[String]] { self["rows"]?.array.map{$0.array.map{$0.string ?? ""}} ?? [] }
    var style:String { self["style"]?.string ?? "paragraph" }
    func clippedMarks(from:Int,to:Int) -> Carry.Value? {
        let items:[Carry.Value]=self["marks"]?.array.compactMap { value in
            let mark=value.object
            let start=Swift.max(from,mark["start"]?.integer ?? 0), end=Swift.min(to,mark["end"]?.integer ?? 0)
            guard start<end else {return nil}
            return .object(mark.setting("start",.int(start-from)).setting("end",.int(end-from)))
        } ?? []
        return items.isEmpty ? nil : .list(items)
    }
    func toggleMark(_ style:String,_ range:NSRange) -> Self? {
        guard kind=="text",range.length>0,bodyText.containsOffsets(range) else {return nil}
        var marks=self["marks"]?.array ?? []
        if let i=marks.firstIndex(where:{$0.object["style"] == .string(style) &&
            $0.object["start"] == .int(range.location) && $0.object["end"] == .int(NSMaxRange(range))}) {
            marks.remove(at:i)
        } else {
            guard marks.count<200 else {return nil}
            marks.append(.object(["id":.string(newID()),"style":.string(style),"start":.int(range.location),"end":.int(NSMaxRange(range))]))
        }
        return setting("marks",.list(marks))
    }
    func anchoring(_ note:SectionBlock,selection:Selection,revision:Int) -> SectionBlock? {
        let r=selection.range(in:bodyText)
        guard kind=="text", r.length>0,r.length<=16_000,bodyText.containsOffsets(r),let range=Range(r,in:bodyText) else {return nil}
        return note.setting("unverified",nil).setting("detached",.bool(false)).setting("revision",.int(revision))
            .setting("block",.string(key)).setting("start",.int(r.location)).setting("end",.int(NSMaxRange(r)))
            .setting("excerpt",.string(String(bodyText[range])))
    }
}
