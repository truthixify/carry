import SwiftUI

enum SectionEntry:String,Identifiable {
    case link,tag,question,comment,citation
    var id:String {rawValue}
    var annotation:Bool {self != .link && self != .tag}
}

struct SectionForm:View {
    @Bindable var desk:Desk
    @State private var evidence:SectionBlock?
    @State private var waiting=false
    let form:SectionEntry
    let account:Account?
    let space:Space?
    let current:String
    let add:(SectionBlock)->Void
    @State private var text=""
    @State private var detail=""
    @State private var target=""
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    private var candidates:[Note] {account?.notes.filter{$0.space==space?.id && $0.id != current} ?? []}
    private var valid:Bool {
        if waiting || desk.locked {return false}
        if let account {
            guard desk.account?.owner==account.owner,desk.account?.device==account.device else {return false}
        }
        if let evidence {
            guard let space,EvidenceFile.current(evidence,in:space.id,account:desk.account) else {return false}
        }
        if text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {return false}
        if form == .link && target.isEmpty {
            guard let url=URL(string:detail),url.isWebLink,detail.utf16.count<=2048 else {return false}
        } else if form.annotation && detail.utf16.count>120 {return false}
        return text.utf16.count<=(form == .tag ? 64:16_000)
    }
    var body:some View {
        NavigationStack {
            Form {
                TextField(form == .link ? "Link label" : form.rawValue.capitalized,text:$text,axis:.vertical)
                if form == .link {
                    if !candidates.isEmpty {
                        Picker("Destination",selection:$target) {
                            Text("Web address").tag("")
                            ForEach(candidates) { note in Text(note.title.noteTitle).tag(note.id) }
                        }
                    }
                    if target.isEmpty {
                        TextField("https://",text:$detail).textInputAutocapitalization(.never).keyboardType(.URL).autocorrectionDisabled()
                    }
                } else if form.annotation {
                    TextField("Author or source (optional)",text:$detail)
                    if form == .citation,let space {EvidencePicker(desk:desk,space:space.id,selected:$evidence,waiting:$waiting)}
                }
            }
            .navigationTitle("Add "+form.rawValue).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction){Button("Cancel"){dismiss()}}
                ToolbarItem(placement:.confirmationAction){Button("Add"){submit()}.disabled(!valid)}
            }.overlay {if phase != .active {PrivacyCover()}}
        }.presentationDetents([.medium,.large])
    }
    private func submit() {
        guard valid else {return}
        var value=SectionBlock.block(form.annotation ? "annotation":form.rawValue,text:text)
        if form == .link {value[target.isEmpty ? "url":"target"] = .string(target.isEmpty ? detail:target)}
        if form.annotation {
            value["style"] = .string(form.rawValue)
            if form == .citation,let evidence {value["evidence"] = .object(evidence)}
            if !detail.isEmpty {value["author"] = .string(detail)}
        }
        add(value)
        dismiss()
    }
}
