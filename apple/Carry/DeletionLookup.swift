import SwiftUI

// A private reference is sufficient to read status. This path has no device
// ticket, session token, or means of clearing files on the viewing device.
struct DeletionReference {
    let value:String
    init?(_ input:String) {
        let text=input.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        guard text.utf8.count==36,let id=UUID(uuidString:text),id.uuidString.lowercased()==text,
              id.uuid.6 >> 4 == 4,id.uuid.8 >> 6 == 2 else {return nil}
        value=text
    }
    func read() async throws ->RemovalReceipt {
        let request=AccountRequest(change:AccountAction(kind:"status",reference:value))
        let result=try await Service.shared.post(request,at:Service.defaultOrigin)
        try Task.checkCancellation()
        guard let receipt=result.removal,receipt.confirmed else {throw RemovalIssue.unconfirmed}
        return receipt
    }
}

struct DeletionLookup:View {
    @Bindable var desk:Desk
    let scope:HelpScope
    @Environment(\.scenePhase) private var phase
    @State private var input=""
    @State private var receipt:RemovalReceipt?
    @State private var issue=""
    @State private var checking:Task<Void,Never>?
    @FocusState private var editing:Bool
    private var reference:DeletionReference? {DeletionReference(input)}
    var body:some View {
        Form {
            if scope==desk.helpScope {
                Section {
                    SecureField("Deletion reference",text:$input)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .keyboardType(.asciiCapable).focused($editing).submitLabel(.done)
                        .onSubmit {lookup()}.disabled(checking != nil)
                        .accessibilityIdentifier("removal.reference")
                    if !input.isEmpty,reference==nil {
                        Text("Enter the full 36-character reference, including dashes.")
                    }
                    Button("Check deletion status"){lookup()}
                        .disabled(reference==nil || checking != nil)
                        .accessibilityIdentifier("removal.lookup")
                    if checking != nil {ProgressView("Checking…")}
                    if !issue.isEmpty {Text(LocalizedStringKey(issue)).accessibilityIdentifier("removal.lookupIssue")}
                    if !input.isEmpty {
                        Button("Clear reference"){clear()}.accessibilityIdentifier("removal.clear")
                    }
                } footer:{
                    Text("Use the private reference from a completed deletion request. It works for 90 days. Checking it won’t sign you in or remove anything on this device.")
                }
                if let receipt {
                    Section {
                        Label("Workspace closed",systemImage:"checkmark.circle")
                            .accessibilityIdentifier("removal.closed")
                        DeletionStatusRows(receipt:receipt)
                    } footer:{
                        Text("A closed workspace may still have copies awaiting cleanup. This status does not confirm what is on an offline device.")
                    }
                }
            }
        }
        .privacySensitive()
        .navigationTitle(desk.book.region.label("Deletion status"))
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of:input){_,_ in receipt=nil;issue=""}
        .onChange(of:desk.helpScope){_,_ in clear()}
        .onChange(of:phase){_,next in if next == .background {clear()}}
        .onDisappear {clear()}
    }
    private func clear(){
        checking?.cancel();checking=nil
        editing=false;input="";receipt=nil;issue=""
    }
    private func lookup(){
        guard scope==desk.helpScope,let reference,checking==nil else {return}
        editing=false;receipt=nil;issue=""
        checking=Task {
            do {
                let result=try await reference.read()
                guard !Task.isCancelled,scope==desk.helpScope else {return}
                receipt=result
            } catch {
                guard !Task.isCancelled,scope==desk.helpScope else {return}
                if case CarryIssue.service("unknown",_)=error {
                    issue="No current receipt was found. Check the reference and its expiry date."
                } else {issue="Couldn’t check this reference. Check your connection and try again."}
            }
            checking=nil
        }
    }
}

struct DeletionStatusRows:View {
    let receipt:RemovalReceipt
    @Environment(\.locale) private var locale
    var body:some View {
        LabeledContent("Closed on",value:date(receipt.removedAt))
        ForEach(receipt.items) {item in detail(item)}
        LabeledContent("Check until",value:date(receipt.expires))
    }
    private func date(_ ms:Int64)->String {
        ms.asDate.formatted(.dateTime.day().month().year().hour().minute().locale(locale))
    }
    private func detail(_ item:RemovalReceipt.Step)->some View {
        let names=["workspace":"Workspace","provider":"Sign-in provider","index":"Search index",
                   "workers":"Remote storage","backups":"Backups"]
        let states=["waiting":"Pending","running":"In progress","retry":"Needs another attempt",
                    "removed":"Removed","retained":"Kept for the new account"]
        let due=item.reviewBy>0 && !["removed","retained"].contains(item.state)
        return VStack(alignment:.leading,spacing:4){
            Text(LocalizedStringKey(names[item.part] ?? "Other storage")).font(.headline)
            Text(LocalizedStringKey(states[item.state] ?? "Pending"))
            if item.state=="retry" {
                Text("Carry could not confirm cleanup. The last attempt is shown below. Check again later.")
                LabeledContent("Last attempt",value:date(item.updated))
            }
            if due {
                LabeledContent(item.reviewBy.asDate<Date() ? LocalizedStringKey("Review overdue"):LocalizedStringKey("Review by"),
                               value:date(item.reviewBy))
            } else if item.state != "retry" {LabeledContent("Updated",value:date(item.updated))}
        }.accessibilityElement(children:.combine)
    }
}
