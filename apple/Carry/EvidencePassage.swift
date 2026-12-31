import Foundation

struct EvidenceFile:Equatable {
    let owner,device:String
    let meta:FileInfo

    init?(_ meta:FileInfo,space:String,in account:Account?) {
        guard let account,meta.space==space,account.spaces.contains(where:{$0.id==space}),
              account.library?.files?.contains(meta)==true,
              ["csv","text","markdown","pdf"].contains(meta.kind) else {return nil}
        if meta.provider != "local" {
            guard account.library?.box?.contains(where:{$0.file==meta.file && $0.space==space &&
                $0.revision==meta.revision && $0.sample==(meta.provider=="box-sample") &&
                ["active","moved","renamed"].contains($0.status ?? "")})==true else {return nil}
        }
        owner=account.owner;device=account.device;self.meta=meta
    }

    func accepts(_ received:FileInfo,account:Account?)->Bool {
        guard self==Self(meta,space:meta.space,in:account) else {return false}
        return received.space==meta.space && received.file==meta.file && received.revision==meta.revision &&
            received.digest==meta.digest && received.provider==meta.provider &&
            received.kind==meta.kind && received.bytes==meta.bytes
    }

    func reference(for position:SectionBlock,received:FileInfo,account:Account?,at:Date=Date())->SectionBlock? {
        guard accepts(received,account:account) else {return nil}
        return ["file":.string(meta.file),"revision":.string(meta.revision),"capturedAt":.int(Int(at.alertMS)),
                "position":.object(position)]
    }

    static func current(_ ref:SectionBlock,in space:String,account:Account?)->Bool {
        guard let id=ref["file"]?.string,let revision=ref["revision"]?.string,
              let meta=account?.library?.files?.first(where:{$0.space==space && $0.file==id && $0.revision==revision})
            else {return false}
        return Self(meta,space:space,in:account) != nil
    }
}

struct EvidencePassage:Identifiable,Equatable {
    struct ID:Hashable {
        let location,start,end:Int
    }
    let id:ID
    let label,preview:String
    let position:SectionBlock
    var rangeLabel:String {(id.start+1).formatted()+"–"+id.end.formatted()}

    // The shared contract uses UTF-16 offsets. Compute both endpoints
    // from the original text, never from a case-folded search string.
    static func choices(_ locations:[FileViewData.Location],query:String,limit:Int,literal:Bool=false)->[EvidencePassage] {
        guard limit>0,query.utf16.count<=16000 else {return []}
        let term=query.trimmingCharacters(in:.whitespacesAndNewlines)
        var result=[EvidencePassage]()
        for (index,location) in locations.enumerated() {
            let text=location.text
            guard let number=location.page ?? location.line,number>0,
                  !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {continue}
            var from=text.startIndex
            while from<text.endIndex {
                let range:Range<String.Index>
                if term.isEmpty {range=text.startIndex..<text.endIndex}
                else {
                    guard let found=text.range(of:term,options:literal ? .literal:.caseInsensitive,range:from..<text.endIndex,
                                               locale:literal ? nil:Locale(identifier:"en_US_POSIX")),!found.isEmpty else {break}
                    range=found
                }
                let span=NSRange(range,in:text)
                let id=ID(location:index,start:span.location,end:span.location+span.length)
                var position:SectionBlock=["kind":.string("passage"),"at":.string(location.page==nil ? "line":"page"),
                    "number":.int(number),"start":.int(id.start),"end":.int(id.end),"whole":.bool(term.isEmpty)]
                if let heading=location.heading {position["heading"] = .string(heading)}
                let preview:String
                if term.isEmpty {preview=String(text.prefix(140))+(text.count>140 ? "…":"")}
                else {
                    let before=text[..<range.lowerBound].suffix(42)
                    let after=text[range.upperBound...].prefix(42)
                    let excerpt=text[range]
                    preview=[before.startIndex==text.startIndex ? "":"…",String(before),
                        String(excerpt.prefix(140)),excerpt.count>140 ? "…":"",String(after),
                        after.endIndex==text.endIndex ? "":"…"].joined()
                }
                result.append(EvidencePassage(id:id,label:location.label,preview:preview,position:position))
                if result.count>=limit {return result}
                from=range.upperBound
            }
        }
        return result
    }
}
