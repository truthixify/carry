import SwiftUI
import UniformTypeIdentifiers

struct HelpLink:View {
    @Bindable var desk:Desk
    var body:some View {
        NavigationLink {HelpPanel(desk:desk,scope:desk.helpScope)} label:{
            Label("Help & service status",systemImage:"questionmark.circle")
        }.accessibilityIdentifier("help.open")
    }
}

struct HelpPanel:View {
    @Bindable var desk:Desk
    @State var scope:HelpScope
    @State private var status:ServiceStatus?
    @State private var checking=false
    @State private var failed=false
    @State private var records:[HelpReference]=[]
    @State private var error=false
    @State private var typed=""
    @State private var forget:HelpReference?
    @Environment(\.dismiss) private var dismiss
    private var region:AccountPreferences {desk.book.region}
    private var reference:String {typed.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()}
    var body:some View {
        List {
            if scope==desk.helpScope {
                availability
                Section {
                    NavigationLink {
                        HelpComposer(desk:desk,scope:scope)
                    } label:{Label("Contact support",systemImage:"bubble.left")}
                        .accessibilityIdentifier("help.compose")
                } footer:{Text("Only send a description of the problem. Keep notes, names, passwords and sign-in codes private.")}
                if scope != .locked {saved}
                Section {
                    SecureField("Private reference",text:$typed)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.done)
                        .accessibilityIdentifier("help.reference")
                    NavigationLink("Check for a reply") {
                        HelpThread(desk:desk,scope:scope,record:HelpReference(id:reference))
                    }.disabled(!HelpReference.valid(reference)).accessibilityIdentifier("help.lookup")
                } header:{Text("Use a reference")} footer:{
                    Text("Anyone with your reference can read the reply. Requests and replies expire after 30 days.")
                }
                Section {
                    NavigationLink {
                        DeletionLookup(desk:desk,scope:scope)
                    } label:{Label("Deletion status",systemImage:"doc.badge.clock")}
                        .accessibilityIdentifier("removal.lookupOpen")
                } footer:{Text("Use a deletion reference, even if you signed out or reinstalled Carry.")}
            }
        }
        .privacySensitive()
        .navigationTitle(region.label("Help & service status")).navigationBarTitleDisplayMode(.inline)
        .onAppear {load()}
        .onChange(of:desk.helpScope){if desk.helpScope != scope {dismiss()}}
        .confirmationDialog("Remove this reference from this device?",isPresented:Binding(
            get:{forget != nil},set:{if !$0 {forget=nil}}),presenting:forget){record in
            Button("Remove reference",role:.destructive){
                do {try desk.files.rememberHelp(record,scope:scope,forget:true);load()}
                catch {self.error=true}
            }
            Button("Cancel",role:.cancel){}
        } message:{_ in Text("Keep your own copy first. The request will still expire after 30 days.")}
    }
    private var availability:some View {
        Section {
            if checking {ProgressView("Checking…")}
            else if failed {
                Label("Couldn’t reach Carry",systemImage:"wifi.exclamationmark")
            } else if let status {
                switch status.state {
                case .reachable:Label("Carry is reachable",systemImage:"checkmark.circle")
                case .limited:
                    Label("Some features are paused",systemImage:"pause.circle")
                    ServicePauses(features:status.paused,region:region)
                case .paused:Label("Connected work is paused",systemImage:"pause.circle")
                case .maintenance:Label("Sign-in or sync is unavailable",systemImage:"exclamationmark.circle")
                }
                LabeledContent("Checked",value:region.time(status.at.asDate))
            }
            Button("Check service status",systemImage:"arrow.clockwise") {Task{await check()}}
                .disabled(checking).accessibilityIdentifier("help.status")
            if let summary=desk.syncHelp,scope != .locked {
                SyncHelpRows(summary:summary,region:region)
                Button("Review pending sync"){desk.panel = .sync}
            }
        } footer:{
            if failed || status?.state == .maintenance {
                Text("Keep this app installed. Keep a copy of unsent work on the device and try again when connected.")
            } else {
                Text("This checks the connection to Carry. Check sync separately to see which changes reached your workspace.")
            }
        }
    }
    @ViewBuilder private var saved:some View {
        if error {Text("Couldn’t read the saved references on this device.").foregroundStyle(.red)}
        if !records.isEmpty {
            Section("Saved references") {
                ForEach(records) { item in
                    NavigationLink {
                        HelpThread(desk:desk,scope:scope,record:item)
                    } label:{
                        VStack(alignment:.leading,spacing:5) {
                            Text(item.confirmed ? "Request received":"Check receipt")
                            Text(String(item.id.prefix(8))+" · "+region.date(item.until)).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }.swipeActions {
                        Button("Remove reference",role:.destructive){forget=item}
                    }
                }
            }
        }
    }
    private func load(){
        guard scope==desk.helpScope else {records=[];return}
        do {records=try desk.files.references(scope);error=false}
        catch {self.error=true}
    }
    private func check() async {
        guard !checking else {return}
        checking=true
        defer {checking=false}
        do {status=try await ServiceStatus.check();failed=false}
        catch {failed=true;status=nil}
    }
}

private struct PrivateReference:View {
    let value:String
    @State private var copied=false
    var body:some View {
        Text(verbatim:value).font(.callout.monospaced()).textSelection(.enabled)
            .environment(\.layoutDirection,.leftToRight)
        Button(copied ? "Copied for two minutes":"Copy reference",systemImage:"doc.on.doc") {
            UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier:value]],
                options:[.localOnly:true,.expirationDate:Date().addingTimeInterval(120)])
            copied=true
        }.accessibilityIdentifier("help.copy")
    }
}

private struct HelpComposer:View {
    @Bindable var desk:Desk
    let scope:HelpScope
    @State private var topic=HelpTopic.problem
    @State private var text=""
    @State private var diagnostics=false
    @FocusState private var writing:Bool
    @State private var kept=false
    @State private var ready:SupportMessage?
    @State private var record=HelpReference()
    @State private var sending=false
    @State private var checking=false
    @State private var issue=""
    @State private var result:SupportResponse?
    @Environment(\.dismiss) private var dismiss
    private var details:String? {diagnostics ? desk.supportDetails():nil}
    private var draft:SupportMessage? {SupportMessage(topic:topic,text:text,diagnostics:details)}
    var body:some View {
        Form {
            if scope==desk.helpScope {
                if let result {HelpReceipt(desk:desk,record:record,receipt:result)}
                else if let ready {review(ready)}
                else {form}
            }
        }
        .privacySensitive()
        .navigationTitle(desk.book.region.label(result != nil ? "Request received":ready != nil ? "Review request":"Contact support"))
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.immediately)
        .toolbar {
            if writing {
                ToolbarItem(placement:.topBarTrailing) {
                    Button("Done typing"){writing=false}.accessibilityIdentifier("help.endTyping")
                }
            }
        }
        .interactiveDismissDisabled(sending)
        .navigationBarBackButtonHidden(sending)
        .onChange(of:desk.helpScope){if desk.helpScope != scope {dismiss()}}
    }
    private var characterCount:String {
        let excluded=details.map{$0.utf16.count + 2} ?? 0
        return "\(text.utf16.count) / \(2000 - excluded)"
    }
    @ViewBuilder private var form:some View {
        entry
        sharing
        Section {
            Button("Review request"){ready=draft}.disabled(draft==nil).accessibilityIdentifier("help.review")
        }
    }
    private var entry:some View {
        Section {
            Picker("Topic",selection:$topic) {
                ForEach(HelpTopic.allCases) {item in Text(LocalizedStringKey(item.rawValue)).tag(item)}
            }
            TextField("What happened?",text:$text,axis:.vertical)
                .focused($writing).lineLimit(4...10).accessibilityIdentifier("help.message")
            Text(characterCount)
                .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
        } footer:{Text("Write at least 8 characters. Leave out private content, passwords and codes.")}
    }
    private var sharing:some View {
        Section {
            Toggle("Include device and sync details",isOn:$diagnostics)
                .accessibilityIdentifier("help.details")
            if let details {Text(verbatim:details).font(.footnote).accessibilityIdentifier("help.preview")}
        } footer:{Text("Optional details include your software version, sync counts, approximate wait and error categories. No drafts or file names are attached.")}
    }
    @ViewBuilder private func review(_ message:SupportMessage)->some View {
        Section("What will be sent") {
            Text(LocalizedStringKey(message.topic.rawValue)).font(.headline)
            Text(verbatim:message.body).textSelection(.enabled).accessibilityIdentifier("help.body")
            if !checking {Button("Edit"){ready=nil;issue=""}.disabled(sending)}
        }
        Section {
            PrivateReference(value:record.id)
            if scope == .locked {
                Toggle("I saved my private reference",isOn:$kept).disabled(checking || sending)
            }
        } header:{Text("Private reference")} footer:{
            if scope == .locked {Text("Save this before sending. Carry can’t keep a reference while locked.")}
            else {Text("Carry saves this reference on the device. Use it to read replies for 30 days.")}
        }
        Section {
            if !issue.isEmpty {Text(issue).foregroundStyle(.red)}
            if sending {ProgressView()}
            else if checking {
                Button("Check receipt"){Task {await submit(nil)}}.accessibilityIdentifier("help.recheck")
            } else {
                Button("Send request"){Task {await submit(message)}}
                    .disabled(scope == .locked && !kept).accessibilityIdentifier("help.send")
            }
        }
    }
    private func submit(_ message:SupportMessage?) async {
        guard !sending,scope==desk.helpScope else {return}
        sending=true;issue=""
        defer {sending=false}
        do {
            result=try await desk.requestHelp(record,scope:scope,message:message,keptReference:kept)
            text="";ready=nil
        } catch let problem as HelpIssue {
            issue=problem.localizedDescription
        } catch CarryIssue.service(let code,let reason) {
            issue=reason
            if code=="report" {checking=message != nil}
        } catch CarryIssue.storage {
            issue=CarryIssue.storage.localizedDescription
        } catch {
            checking=true
            issue=desk.book.region.label("No receipt yet. Check your reference before sending again.")
        }
    }
}

private struct HelpReceipt:View {
    @Bindable var desk:Desk
    let record:HelpReference
    let receipt:SupportResponse
    var body:some View {
        Section("Support reply") {
            if let text=receipt.response {Text(verbatim:text).textSelection(.enabled)}
            else {Text("No reply yet. Check again with this reference.")}
        }
        Section("Private reference") {
            PrivateReference(value:record.id)
            LabeledContent("Check until",value:desk.book.region.date(receipt.until.asDate))
        }
    }
}

private struct HelpThread:View {
    @Bindable var desk:Desk
    let scope:HelpScope
    let record:HelpReference
    @State private var loading=false
    @State private var issue=""
    @State private var response:SupportResponse?
    var body:some View {
        List {
            if scope==desk.helpScope {
                if let response {HelpReceipt(desk:desk,record:record,receipt:response)}
                else {Section("Private reference"){PrivateReference(value:record.id)}}
                if !issue.isEmpty {Text(issue).foregroundStyle(.red)}
                if loading {ProgressView()}
                else {Button("Check for a reply"){Task{await check()}}}
            }
        }
        .privacySensitive()
        .navigationTitle(desk.book.region.label("Support reply")).navigationBarTitleDisplayMode(.inline)
        .task {await check()}
    }
    private func check()async {
        guard !loading else {return}
        loading=true;issue=""
        defer {loading=false}
        do {response=try await desk.requestHelp(record,scope:scope)}
        catch {if !Task.isCancelled {issue=error.localizedDescription}}
    }
}
