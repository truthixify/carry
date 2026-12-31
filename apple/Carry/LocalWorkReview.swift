import SwiftUI

struct LocalWork {
    struct Item:Identifiable,Equatable {
        enum Kind:String {
            case note,practice,lecture,recording,paper,tool,office,voice
            var label:LocalizedStringKey {
                switch self {
                case .note:return "Unsent note"
                case .practice:return "Unchecked practice answer"
                case .lecture:return "Lost Here draft"
                case .recording:return "Local lecture recording"
                case .paper:return "Scan set aside"
                case .tool:return "Switchbook draft"
                case .office:return "Office Hours draft"
                case .voice:return "Local voice answer"
                }
            }
        }
        let kind:Kind
        let key,space:String
        var note:String?
        var id:String {kind.rawValue+"-"+key}
    }
    let owner,device:String
    let selection:PersonalSelection?
    let items:[Item]
    let pending:Int
    var empty:Bool {items.isEmpty && pending==0}

    init?(_ b:Notebook,owner:String,device:String,selection:PersonalSelection?=nil,now:Date=Date()) {
        guard let a=b.account,a.owner==owner,a.device==device,(a.offlineUntil ?? 0)>now.alertMS else {return nil}
        let active=Set(a.spaces.map(\.id))
        let projects=selection.map{active.intersection($0.projects)} ?? active
        func matches(_ space:String,_ id:String)->Bool {projects.contains(space) && b.note(id)?.space==space}
        var values=[Item]()
        for draft in b.drafts where draft.write.owner==owner && (draft.pending==nil || draft.pending != draft.write) {
            let w=draft.write
            guard projects.contains(w.space) || (selection==nil && w.base==0 && w.spaceTitle != nil),
                  w.base>0 || !w.title.isEmpty || !w.text.isEmpty || w.pages?.isEmpty==false || w.blocks?.isEmpty==false else {continue}
            values.append(Item(kind:.note,key:draft.id,space:w.space,note:draft.id))
        }
        let school=b.school
        if school.owner==owner {
            for row in (school.drafts ?? [:]).values.sorted(by:{$0.card<$1.card}) where row.owner==owner &&
                matches(row.space,row.note) && !row.answer.isEmpty && b.waitingLesson(row.card)==nil {
                values.append(Item(kind:.practice,key:row.card,space:row.space,note:row.note))
            }
            for row in school.local where matches(row.space,row.note) && b.waitingLesson(row.id)==nil {
                values.append(Item(kind:.lecture,key:row.id,space:row.space,note:row.note))
            }
            for clip in school.clips where matches(clip.space,clip.note) {
                values.append(Item(kind:.recording,key:clip.id,space:clip.space,note:clip.note))
            }
        }
        for row in b.paperHeld ?? [] where projects.contains(row.space) {
            values.append(Item(kind:.paper,key:row.id,space:row.space))
        }
        for row in b.toolDrafts ?? [] where projects.contains(row.space) && b.toolAccess(row.space,sources:row.sources,now:now) {
            values.append(Item(kind:.tool,key:row.id,space:row.space))
        }
        if b.office.owner==owner {
            for row in b.office.publications where row.owner==owner && projects.contains(row.space) {
                values.append(Item(kind:.office,key:row.id,space:row.space))
            }
        }
        for row in b.voiceDrafts where row.item.owner==owner && !row.archived && row.remoteEdition==nil &&
            matches(row.item.space,row.item.note) && (!row.words.isEmpty || row.turn.recording != nil || row.otherTake != nil) {
            values.append(Item(kind:.voice,key:row.id,space:row.item.space,note:row.item.note))
        }
        self.owner=owner;self.device=device;self.selection=selection;items=values
        pending=b.activeChanges.filter{change in
            guard change.owner==owner else {return false}
            guard let space=change.space else {return selection==nil || (selection?.inbox==true && change.kind=="Capture")}
            return projects.contains(space)
        }.count
    }
}

extension Desk {
    @discardableResult func reviewLocal(_ row:LocalWork.Item,from snapshot:LocalWork)->Bool {
        guard !locked,stored,session?.expired==false,session?.owner==snapshot.owner,
              let latest=LocalWork(book,owner:snapshot.owner,device:snapshot.device,selection:snapshot.selection),
              snapshot.items.contains(row),latest.items.contains(row) else {return false}
        switch row.kind {
        case .note:select(row.key);panel=nil
        case .practice:showPractice(card:row.key,space:row.space)
        case .lecture:showLecture(marker:row.key,note:row.note)
        case .recording:showLecture(note:row.note)
        case .paper:openPaper(row.space)
        case .tool:openTools(space:row.space)
        case .office:showOffice(space:row.space)
        case .voice:showVoice(id:row.key,note:row.note,space:row.space)
        }
        return true
    }
}

struct LocalWorkSection:View {
    @Bindable var desk:Desk
    let owner,device:String
    var selection:PersonalSelection?=nil
    var body:some View {
        if !desk.locked,desk.session?.owner==owner,desk.session?.expired==false,
           let status=LocalWork(desk.book,owner:owner,device:device,selection:selection),!status.empty {
            Section {
                if status.pending>0 {
                    Button {desk.panel = .sync} label:{
                        LabeledContent("Waiting for a receipt",value:status.pending.formatted())
                    }
                }
                if !status.items.isEmpty {
                    DisclosureGroup {
                        ForEach(status.items){item in
                            Button {
                                if !desk.reviewLocal(item,from:status) {
                                    desk.message=String(localized:"This item changed. Check the current draft.")
                                }
                            } label:{
                                VStack(alignment:.leading,spacing:4){
                                    Text(item.kind.label)
                                    if let space=desk.account?.spaces.first(where:{$0.id==item.space}) {
                                        Text(space.display(in:desk.account?.spaces ?? [])).font(.footnote)
                                    }
                                    if let id=item.note {
                                        let draft=desk.book.draft(id)?.write
                                        let saved=desk.book.note(id)
                                        let title=draft?.space==item.space ? draft?.title : (saved?.space==item.space ? saved?.title:nil)
                                        if let title {Text(title.noteTitle).lineLimit(1).font(.callout)}
                                    }
                                }
                            }.disabled(!desk.stored)
                        }
                    } label:{LabeledContent("Local work to review",value:status.items.count.formatted())}
                }
            } header:{Text("On this device")} footer:{
                Text("The ZIP and other devices can recover only work Carry has accepted. Review drafts here and check Sync for pending changes. Check other windows separately.")
            }
        }
    }
}
