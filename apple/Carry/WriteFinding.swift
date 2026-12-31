import SwiftUI

struct WriteFinding:View {
    @Bindable var desk:Desk
    let finding:SourceFinding
    var suggested:EvidenceCell?
    @State private var evidence:SectionBlock?
    @State private var waiting=false
    @State private var words=""
    @State private var problem=false
    @Environment(\.scenePhase) private var phase

    private var ready:Bool {
        phase == .active && !desk.locked && !desk.offline && desk.session?.expired==false &&
        desk.session?.owner==finding.target.owner && SourceFinding(finding.target,in:desk.book)==finding
    }
    private var length:Int {words.trimmingCharacters(in:.whitespacesAndNewlines).utf16.count}
    var body:some View {
        Form {
            if !ready {
                Text("Check your connection, the note and the current file before adding this citation.")
            } else {
                Section("Source reference") {
                    EvidencePicker(desk:desk,space:finding.target.meta.space,selected:$evidence,waiting:$waiting,
                                   pinned:finding.target,suggested:suggested)
                }
                Section {
                    Text(desk.book.title.noteTitle).font(.headline)
                    TextField("Your finding",text:$words,axis:.vertical)
                        .lineLimit(2...8).accessibilityIdentifier("finding.words")
                    if length>16000 {Text("Shorten the finding to 16,000 characters.")}
                    if !SourceFinding.hasRoom(in:desk.book) {Text("This note needs room for a paragraph and its citation.")}
                    if problem {
                        Text(desk.message.isEmpty ? String(localized:"Check this note and its source again."):desk.message)
                    }
                    Button("Add to draft") {add()}.accessibilityIdentifier("finding.add")
                        .disabled(!desk.stored || desk.busy || waiting || evidence==nil ||
                                  !SourceFinding.hasRoom(in:desk.book) || !(1...16000).contains(length))
                } footer:{
                    Text("Adds your words and the reference to this note on this device. Review them before saving to the workspace.")
                }
            }
        }.navigationTitle("Write a finding").navigationBarTitleDisplayMode(.inline)
    }
    private func add() {
        guard ready,!waiting,let evidence,!desk.busy,desk.stored else {return}
        guard desk.changeBook({book in try finding.add(words,evidence:evidence,to:&book)}) else {problem=true;return}
        desk.panel=nil
    }
}
