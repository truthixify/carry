import SwiftUI
import PencilKit

struct StudyReviewPoint:Equatable {
    let owner,device,note:String
    let page:Int
    let paragraph:String?
    let citation:StudyCitation?

    init?(book:Notebook,earlier:StudySource,updated:StudySource,paragraph:String?) {
        guard let account=book.account,let note=book.selected,book.studyPane.source==earlier,
              earlier.space==updated.space,earlier.file==updated.file,
              book.canCitePDF(earlier),book.canCitePDF(updated),
              let head=book.pdfFile(updated),StudySource(head)==updated else {return nil}
        self.note=note
        owner=account.owner
        device=account.device
        page=book.studyPane.page
        self.paragraph=paragraph
        if let paragraph {
            guard let link=book.pdfCitation(for:paragraph),link.source==earlier,link.page==page else {return nil}
            citation=link
        } else {citation=nil}
    }
}

struct StudyRevision:Identifiable {
    var id:String {updated.source.id}
    let earlier:StudyDocument
    let updated:StudyDocument
    let marks:[Int:StudyMark]
    let existing:[Int:StudyMark]
    let point:StudyReviewPoint?
    let proposed:[Int:Int]
    let matchingPage:Int?

    init(earlier:StudyDocument,updated:StudyDocument,marks:[Int:StudyMark],existing:[Int:StudyMark],
         point:StudyReviewPoint?=nil) throws {
        guard earlier.source.space==updated.source.space,earlier.source.file==updated.source.file,
              earlier.source.local==nil,updated.source.local==nil else {throw CarryIssue.wrongAccount}
        self.earlier=earlier;self.updated=updated;self.marks=marks;self.existing=existing;self.point=point
        var wanted=Set(marks.values.map(\.fingerprint))
        let focus=point.flatMap{earlier.page($0.page)?.fingerprint}
        if let focus {wanted.insert(focus)}
        // An identical page may also have appeared twice in the *earlier*
        // document, even when only one of those pages had handwritten marks.
        func positions(_ document:StudyDocument)throws ->[String:[Int]] {
            var result:[String:[Int]]=[:]
            if !wanted.isEmpty {
                for index in 0..<document.pdf.pageCount {
                    try Task.checkCancellation()
                    guard let hash=autoreleasepool(invoking:{document.page(index)?.fingerprint}) else {
                        throw CarryIssue.unconfirmed
                    }
                    if wanted.contains(hash) {result[hash,default:[]].append(index)}
                }
            }
            return result
        }
        let before=try positions(earlier),after=try positions(updated)
        func only(_ index:Int,_ hash:String)->Int? {
            guard before[hash]==[index],let matches=after[hash],matches.count==1 else {return nil}
            return matches.first
        }
        if let point,let focus {matchingPage=only(point.page,focus)}
        else {matchingPage=nil}
        var map=[Int:Int]()
        for (index,mark) in marks {
            if let next=only(index,mark.fingerprint),existing[next]==nil {map[index]=next}
        }
        proposed=map
    }

    // If only the crop or rotation changed, project through the original PDF
    // coordinate system. Never drop clipped ink during a manual reassignment.
    func transferred(_ old:Int,to new:Int)throws ->StudyMark {
        guard existing[new]==nil,let original=marks[old],
              let before=earlier.page(old),let after=updated.page(new),
              before.fingerprint==original.fingerprint,original.bounds==before.bounds,
              original.rotation==before.rotation else {throw CarryIssue.unconfirmed}
        var mark=after.blank()
        mark.caption=original.caption
        let transform:CGAffineTransform
        if before.bounds==after.bounds && before.rotation==after.rotation {
            transform = .identity
        } else if before.page.pageRef?.getBoxRect(.mediaBox)==after.page.pageRef?.getBoxRect(.mediaBox) {
            transform=before.mapping.inverted().concatenating(after.mapping)
        } else {
            transform=CGAffineTransform(scaleX:after.rect.width/before.rect.width,y:after.rect.height/before.rect.height)
        }
        mark.regions=try original.regions.map {value in
            var copy=value
            let area=before.expand(value.region).applying(transform)
            guard after.rect.insetBy(dx:-0.01,dy:-0.01).contains(area),!area.isEmpty else {throw CarryIssue.unconfirmed}
            if !transform.isIdentity {copy.region=after.unit(area)}
            return copy
        }
        if !original.ink.isEmpty {
            let drawing=try PKDrawing(data:original.ink)
            if transform.isIdentity {mark.ink=original.ink}
            else {
                let changed=drawing.transformed(using:transform)
                guard after.rect.insetBy(dx:-0.01,dy:-0.01).contains(changed.bounds) else {throw CarryIssue.unconfirmed}
                mark.ink=changed.dataRepresentation()
            }
        }
        return mark
    }

    func copy(_ choices:[Int:Int]) throws ->[Int:StudyMark] {
        guard Set(choices.values).count==choices.count else {throw CarryIssue.unconfirmed}
        var result=existing
        for (old,new) in choices {result[new]=try transferred(old,to:new)}
        return result
    }

    func current(in book:Notebook,paragraph:String?)->Bool {
        guard let point,point==StudyReviewPoint(book:book,earlier:earlier.source,updated:updated.source,paragraph:paragraph)
        else {return false}
        return (book.study?.marks[earlier.source.id] ?? [:])==marks &&
               (book.study?.marks[updated.source.id] ?? [:])==existing
    }

    // Keep the quotation bound to the version that was read. A unique match
    // is only a viewing shortcut and never changes the draft or its attachment.
    func applying(_ choices:[Int:Int],to book:Notebook,paragraph:String?)throws ->(book:Notebook,match:StudyCitation?) {
        guard let point,current(in:book,paragraph:paragraph) else {throw CarryIssue.unconfirmed}
        let records=try copy(choices)
        var next=book
        if !records.isEmpty {next.study?.marks[updated.source.id]=records}
        var pane=book.studyPane
        pane.source=updated.source
        let target=choices[point.page] ?? matchingPage ?? 0
        pane.move(target)
        var match:StudyCitation?
        if let link=point.citation,matchingPage==target,updated.page(target)?.fingerprint==link.fingerprint {
            match=StudyCitation(note:link.note,source:updated.source,page:target,fingerprint:link.fingerprint,area:link.area)
            pane.zoom=2
            pane.x=link.area.midX
            pane.y=link.area.midY
        }
        next.changePane(pane)
        guard next.studyPane==pane else {throw CarryIssue.unconfirmed}
        return (next,match)
    }
}
