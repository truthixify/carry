import SwiftUI

// Kept out of the notebook, the share sheet and the offline search index.
// Only a fresh owner-scoped History request returns the proposal.
struct MergeOriginals:Decodable {
    struct Wording:Decodable {
        let title,text,author:String
    }
    let note,space,block:String
    let revision:Int
    let accepted,proposed:Wording

    func matches(_ item:Note)->Bool {
        item.hasOriginals==true && item.id==note && item.space==space && item.revision==revision &&
        revision>1 && item.textBlock(block) != nil
    }
}

extension Desk {
    func canKeepOriginals(_ item:Review)->Bool {
        guard let account,!locked,session?.owner==account.owner,session?.expired==false,
              account.library?.mergeHistory==true,item.member==nil,item.reason=="overlap",
              item.write.owner==account.owner,item.write.blocks==nil,item.write.pages?.isEmpty != false,
              let note=book.note(item.write.note),note.space==item.write.space,
              note.textBlock(item.write.block) != nil else {return false}
        return account.reviews.contains{$0.id==item.id && $0.write==item.write}
    }

    func mayReadOriginals(_ item:Note)->Bool {
        guard panel == .history,!locked,item.hasOriginals==true,item.revision>1,
              let account,session?.owner==account.owner,session?.expired==false,
              (account.offlineUntil ?? 0)>Date().alertMS,account.spaces.contains(where:{$0.id==item.space}),
              book.current?.id==item.id,book.current?.space==item.space else {return false}
        return history.contains{$0.id==item.id && $0.revision==item.revision && $0.hasOriginals==true &&
            $0.space==item.space && $0.blocks==item.blocks}
    }

    func readOriginals(_ item:Note) async ->MergeOriginals? {
        guard mayReadOriginals(item),let session else {return nil}
        let device=account?.device
        let call=Call(action:"revision",owner:session.owner,note:item.id,revision:item.revision,originals:true)
        guard let result=await projectCall(call)?.originals,!Task.isCancelled,
              self.session==session,account?.device==device,mayReadOriginals(item),result.matches(item) else {return nil}
        return result
    }
}

struct OriginalWordings:View {
    @Bindable var desk:Desk
    let revision:Note
    @Environment(\.scenePhase) private var phase
    @State private var values:MergeOriginals?
    @State private var loading=false
    @State private var attempt=0
    @State private var expired=false
    private var deadline:Int64? {
        [desk.session?.expiresAt,desk.account?.offlineUntil].compactMap{$0}.min()
    }
    private var available:Bool { !expired && desk.mayReadOriginals(revision) }

    var body:some View {
        Form {
            if !available {
                Text("Return to History and reconnect to check access.")
            } else if let values,values.matches(revision) {
                Section("Before combining") {
                    wording(values.accepted)
                }
                Section("Private proposal") {
                    wording(values.proposed)
                }
                if let paragraph=revision.textBlock(values.block) {
                    Section("Combined version") {
                        wording(.init(title:revision.title,text:paragraph.text,author:revision.updatedBy))
                    }
                }
            } else if loading {
                ProgressView("Opening original wordings")
            } else {
                Text("Couldn’t open the original wordings. Check your connection and try again.")
                Button("Try again") {attempt+=1}.disabled(desk.busy)
            }
        }
        .navigationTitle("Original wordings")
        .navigationBarTitleDisplayMode(.inline)
        .task(id:attempt) {
            guard available else {return}
            loading=true
            values=await desk.readOriginals(revision)
            loading=false
        }
        .task(id:deadline) {
            guard let deadline else {values=nil;expired=true;return}
            expired=false
            let delay=deadline.asDate.timeIntervalSinceNow
            if delay>0 {do {try await Task.sleep(for:.seconds(delay))} catch {return}}
            guard !Task.isCancelled else {return}
            values=nil
            expired=true
        }
        .onDisappear {values=nil}
        .accessibilityHidden(phase != .active || desk.locked)
        .overlay {if phase != .active || desk.locked {PrivacyCover()}}
    }

    @ViewBuilder private func wording(_ value:MergeOriginals.Wording)->some View {
        VStack(alignment:.leading,spacing:8) {
            Text(verbatim:value.author).font(.caption).foregroundStyle(.secondary)
            Text(verbatim:value.title.noteTitle).font(.headline)
            if value.text.isEmpty {Text("Empty paragraph").italic()}
            else {Text(verbatim:value.text).textSelection(.enabled)}
        }.padding(.vertical,4)
    }
}
