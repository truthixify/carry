import Foundation

extension AskMatch {
    var passage:LectureValue.Passage? {
        guard revision==note.revision,let block,let start,let end,start>=0,end>start,end-start<=4000 else {return nil}
        let result=LectureValue.Passage(block:block,start:start,end:end)
        return LectureValue(revision:revision,passage:result).selected(note)==nil ? nil:result
    }

    var surroundings:Phrase? {
        guard let passage,let text=note.textBlock(passage.block)?.text,
              let span=Range(NSRange(location:passage.start,length:passage.end-passage.start),in:text) else {return nil}
        let before=text[..<span.lowerBound].suffix(50),after=text[span.upperBound...].prefix(50)
        return Phrase(before:(before.startIndex==text.startIndex ? "":"…")+String(before),
                      match:String(text[span]),after:String(after)+(after.endIndex==text.endIndex ? "":"…"))
    }
}

extension AskScope {
    func checkedPassage(in book:Notebook,at now:Date)->LectureValue.Passage? {
        guard let selected,let note,let block,let original=book.note(note),original.revision==revision,
              original.space==spaces.first,spaces.count==1,selected.block==block,
              book.draft(note)==nil,valid(book,at:now),
              LectureValue(revision:original.revision,passage:selected).selected(original) != nil else {return nil}
        return selected
    }
}

extension Conversation {
    // Review against the current turn and recompute the exact selection.
    // The conversation never persists a copy of the paragraph or a link.
    func narrowing(to match:AskMatch,from turn:AskTurn,in book:Notebook,now:Date=Date())throws->Conversation {
        guard !paused,usable(book,at:now),visible==turn.id,turn.scope==scope,turns.last?.id==turn.id,
              case .find=turn.intent,book.draft(match.note.id)==nil,let passage=match.passage,
              let current=AskLookup(turn,book:book,now:now).matches.first(where:{$0.id==match.id}),
              current.passage==passage,current.excerpt==match.excerpt else {throw CarryIssue.unconfirmed}
        var focused=AskScope(book,spaces:[current.note.space],note:current.note.id,block:passage.block)
        focused.selected=passage
        guard focused.checkedPassage(in:book,at:now) != nil else {throw CarryIssue.unconfirmed}
        return Conversation(scope:focused,now:now)
    }

    mutating func typeRequest(_ value:String) {
        if input=="On-device speech" {input="Corrected speech"}
        if text != value {visible=nil}
        text=value
    }
}

extension Desk {
    func focusOn(_ match:AskMatch,from turn:AskTurn) {
        guard !locked,stored,session?.expired==false,panel == .ask,let active=conversation,
              let next=try? active.narrowing(to:match,from:turn,in:book) else {
            message=String(localized:"The passage changed. Check your sources again.")
            return
        }
        conversation=next;message=""
    }

    func questionAboutSelection() {
        guard !locked,stored,session?.expired==false,panel == .ask,let current=conversation,
              !current.paused,current.usable(book),let note=current.scope.note,
              let selected=current.scope.checkedPassage(in:book,at:Date()) else {return}
        var id:String?
        if changeBook({b in id=try b.markMoment(note:note,at:0,passage:selected)}),let id {
            showLecture(marker:id,note:note)
        }
    }
}
