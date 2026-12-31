import Foundation

struct SectionCursor:Codable,Equatable {
    let block:String
    let selection:Selection
}

// UIKit and the web use UTF-16 ranges. Follow an unchanged prefix or suffix,
// never an unrelated occurrence of the same excerpt.
func shiftedRange(_ before:String, _ after:String, _ mark:SectionBlock) -> NSRange? {
    let a = before as NSString, b = after as NSString
    let start = mark["start"]?.integer ?? -1
    let end = mark["end"]?.integer ?? -1
    guard start >= 0, end > start, end <= a.length else { return nil }
    let limit = min(a.length,b.length)
    var left = 0, right = 0
    while left < limit, a.character(at:left) == b.character(at:left) { left += 1 }
    while right < limit-left, a.character(at:a.length-right-1) == b.character(at:b.length-right-1) { right += 1 }
    if end <= left { return NSRange(location:start,length:end-start) }
    if start >= a.length-right { return NSRange(location:start+b.length-a.length,length:end-start) }
    return nil
}

func trackQuestions(_ before:[SectionBlock], _ next:[SectionBlock]) -> [SectionBlock] {
    next.map { section in
        guard section.kind=="annotation", section["detached"] != .bool(true),
              let key=section["block"]?.string else { return section }
        guard let target=next.first(where:{$0.key==key && $0.kind=="text"}) else {
            return section.setting("detached",.bool(true))
        }
        guard let old=before.first(where:{$0.key==section.key}), old["block"]==section["block"],
              old["start"]==section["start"], old["end"]==section["end"], old["revision"]==section["revision"],
              old["detached"] != .bool(true) else { return section }
        let earlier=before.first(where:{$0.key==key})?.bodyText ?? ""
        guard let updated=shiftedRange(earlier,target.bodyText,old) else {
            return section.setting("detached",.bool(true))
        }
        return section.setting("start",.int(updated.location)).setting("end",.int(NSMaxRange(updated)))
    }
}

// Rebase changes typed during delivery on the exact acknowledged sections.
// If a target changed on both sides keep the earlier base for server review.
func rebaseSections(_ base:[SectionBlock],_ accepted:[SectionBlock],_ draft:[SectionBlock]) -> [SectionBlock]? {
    var result=draft
    for remote in accepted {
        let prior=base.first(where:{$0.key==remote.key})
        if prior == remote { continue }
        if let index=result.firstIndex(where:{$0.key==remote.key}) {
            if result[index] != prior && result[index] != remote { return nil }
            result[index]=remote
        } else if prior == nil { result.append(remote) }
        else { return nil }
    }
    for old in base where !accepted.contains(where:{$0.key==old.key}) {
        if let index=result.firstIndex(where:{$0.key==old.key}) {
            guard result[index]==old else { return nil }
            result.remove(at:index)
        }
    }
    let order=accepted.map(\.key)
    let shared=Set(order).intersection(base.map(\.key)).intersection(draft.map(\.key))
    let original=base.map(\.key).filter(shared.contains)
    let latest=order.filter(shared.contains)
    if latest != original && draft.map(\.key).filter(shared.contains) != original { return nil }
    if latest != original || accepted.contains(where:{ item in !base.contains(where:{$0.key==item.key}) }) {
        var ordered=accepted.compactMap { row in result.first(where:{$0.key==row.key}) }
        var index=0
        for item in result {
            if let found=ordered.firstIndex(where:{$0.key==item.key}) { index=found+1 }
            else { ordered.insert(item,at:index);index += 1 }
        }
        result=ordered
    }
    return trackQuestions(accepted,result)
}

extension Notebook {
    var sections:[SectionBlock] { Self.noteSections(saved:current,local:local) }

    static func noteSections(saved current:Note?,local:Draft?)->[SectionBlock] {
        if let blocks=local?.write.blocks { return blocks }
        guard let draft=local else { return current?.blocks ?? [] }
        if let current,current.id==draft.id,current.space==draft.write.space {
            return trackQuestions(current.blocks,current.blocks.map { $0.key==draft.write.block ? $0.replacing(draft.write.text) : $0 })
        }
        return [["id":.string(draft.write.block),"kind":.string("text"),"text":.string(draft.write.text)]]
    }

    var visibleSections:[SectionBlock] {
        if needsRecovery,let local {
            return sections.onVisiblePages(local.write.pages ?? [],remembering:local.visibleSheetIDs ?? [])
        }
        return sections.onVisiblePages(pages)
    }
    var sharedText:String { title+"\n\n"+visibleSections.plainText }

    var needsRecovery:Bool {
        guard let write=local?.write,write.base>0,local?.pending==nil else { return false }
        return current==nil || current?.space != write.space
    }

    mutating func updateSections(_ value:[SectionBlock],command:String,typing:String?=nil) {
        let previous=sections
        guard !value.isEmpty, value.count<=500, let selected, let first=value.first(where:{$0.kind=="text"}) else { return }
        if local==nil { edit() }
        guard let i=drafts.firstIndex(where:{$0.id==selected}) else { return }
        var draft=drafts[i]
        let next=trackQuestions(previous,value)
        let batch=typing != nil && draft.typing==typing && Date().timeIntervalSince(draft.changed)<1
        func append(_ stack:[[SectionBlock]]?) -> [[SectionBlock]] {
            var history=Array((stack ?? []).suffix(19))+[previous]
            while !history.isEmpty, (try? JSONEncoder().encode(history).count) ?? Int.max > 650_000 {
                history.removeFirst()
            }
            return history
        }
        if command=="undo" {
            _=draft.undo?.popLast()
            draft.redo=append(draft.redo)
        } else {
            if !batch { draft.undo=append(draft.undo) }
            if command=="redo" { _=draft.redo?.popLast() } else { draft.redo=nil }
        }
        draft.typing=typing
        if !needsRecovery { draft.visibleSheetIDs=visiblePages.map(\.id) }
        draft.write.blocks=next
        draft.write.commands=Array(((draft.write.commands ?? [])+[command]).suffix(100))
        draft.write.block=first.key
        draft.write.text=first.bodyText
        draft.changed=Date()
        drafts[i]=draft
    }

    mutating func recoverCopy() {
        guard needsRecovery,let draft=local else { return }
        var copy=Write(owner:owner,space:newID(),spaceTitle:"Recovered notes",title:draft.write.title,text:draft.write.text)
        // This is a fresh private note. Do not revive the old workspace or its outside references.
        var pages:[String:String]=[:]
        copy.pages=draft.write.pages?.filter{!$0.removed}.map { old in
            let new=old.duplicate()
            pages[old.id]=new.id
            return new
        }
        if draft.write.blocks != nil {
            copy.blocks=visibleSections.copiedSections(pages:pages,guest:false)
            if let first=copy.blocks?.first(where:{$0.kind=="text"}) { copy.block=first.key;copy.text=first.bodyText }
        }
        drafts.insert(Draft(write:copy),at:0)
        selected=copy.note
        setWriting(false)
    }
}
