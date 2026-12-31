import SwiftUI
import UniformTypeIdentifiers

struct ToolTotals:View {
    @Environment(\.locale) private var locale
    let report:ToolReport
    var body:some View {
        ForEach(report.totals.indices,id:\.self){i in
            let t=report.totals[i]
            LabeledContent(t.name) {
                Text(t.amount(in:locale)).font(.system(.body,design:.rounded).weight(.semibold)).monospacedDigit()
            }
        }
        ForEach(report.advice.indices,id:\.self){i in
            Label(report.advice[i],systemImage:"info.circle").font(.callout)
        }
    }
}
struct ToolFormulaInfo:View {
    let book:ToolBook
    var body:some View {
        ForEach(book.policies.reversed()){policy in
            DisclosureGroup {
                if let prior=policy.cancels {Text("Reverses rule \(prior). Earlier rules apply on their original dates.")}
                if policy.formulas.isEmpty {Text("This version uses the values you enter.")}
                ForEach(policy.formulas.keys.sorted(),id:\.self){key in
                    Text(book.label(key)).font(.headline)
                    Text(policy.formulas[key] ?? "").font(.system(.footnote,design:.monospaced)).textSelection(.enabled)
                }
            } label:{
                Text("Rule \(policy.version) · "+(policy.version==1 ? "Original":policy.from))
            }
        }
        Text("Dates follow "+book.zone+". Numbers use four decimal places, with halves rounded away from zero. Empty values stay unknown.")
            .font(.footnote).foregroundStyle(.secondary)
    }
}
struct ToolChangeRow:View {
    @Environment(\.locale) private var locale
    let change:ToolChange
    let book:ToolBook
    var body:some View {
        VStack(alignment:.leading,spacing:6){
            let old=change.before,new=change.after
            Text(new?.label ?? old?.label ?? "Entry").font(.headline)
            Text(line(old)+" → "+line(new)).font(.caption).foregroundStyle(.secondary)
            ForEach(book.fields){field in
                let left=change.prior?.cells[field.id] ?? "",right=change.next?.cells[field.id] ?? ""
                if left != right {
                    let oldText=old.map{book.display(left,field:field,row:$0,locale:locale)} ?? "—"
                    let newText=new.map{book.display(right,field:field,row:$0,locale:locale)} ?? "—"
                    Text(field.label+" · "+oldText+" → "+newText)
                }
            }
            if change.prior?.notes != change.next?.notes {
                if let notes=change.prior?.notes,!notes.isEmpty {Text("Before · "+notes.joined(separator:" · "))}
                if let notes=change.next?.notes,!notes.isEmpty {Text("After · "+notes.joined(separator:" · "))}
            }
            if old?.source != new?.source,let earlier=old?.source {
                Text("“"+earlier.phrase+"” · v\(earlier.revision)").font(.callout).foregroundStyle(.secondary)
            }
            if old?.source != new?.source,let source=new?.source {
                Text("“"+source.phrase+"” · v\(source.revision)").font(.callout).foregroundStyle(.secondary)
            }
        }.padding(.vertical,3)
    }
    private func line(_ r:ToolRow?)->String {
        if let r {return r.day+" · v\(r.version) · rule \(r.rule)"}
        return "—"
    }
}
struct ToolApproval:View {
    @Bindable var desk:Desk
    let preview:ToolPreview
    var replacing:ToolPost?
    var finished:(String)->Void={_ in}
    @State private var confirmBackdating=false
    @Environment(\.dismiss) private var dismiss
    private var call:ToolCall {preview.call}
    private var action:String {
        switch call.kind {
        case "preview","import":return "Save preview"
        case "reject":return "Discard proposed tool"
        case "activate":return "Activate tool"
        case "pause":return "Pause tool"
        case "resume":return "Reopen tool"
        case "detach":return "Return to plain note"
        case "reverse":return "Apply reversal"
        case "retry":return "Request preview notice"
        case "remap":return "Accept mapping"
        case "add":return "Add record"
        case "remove":return "Remove record"
        case "policy":return "Apply rule"
        default:return "Approve change"
        }
    }
    private var live:Bool {
        !desk.locked && desk.account?.owner==call.owner && desk.account?.device==call.device &&
            desk.book.toolAccess(call.space,sources:call.sources)
    }
    var body:some View {
        NavigationStack {
            Form {
                if !desk.message.isEmpty || !desk.stored {Notice(desk:desk)}
                if live {
                    heading
                    results
                    if preview.before != desk.book.tool(call.tool) || !call.currentSources(desk.book) {
                        Text("The accepted version changed while this was open. Close and compare with the latest records.")
                    } else if call.retroactive==true {
                        Toggle("I reviewed the effect on existing entries",isOn:$confirmBackdating)
                    }
                } else {Text("Reconnect and check your access to this project.")}
            }
            .safeAreaInset(edge:.bottom,spacing:0) {
                if live,preview.before==desk.book.tool(call.tool),call.currentSources(desk.book) {decision}
            }
            .navigationTitle("Review a copy").navigationBarTitleDisplayMode(.inline)
            .toolbar {ToolbarItem(placement:.cancellationAction){Button("Cancel"){dismiss()}}}
        }
    }
    private var heading:some View {
        Section {
            Text(preview.book.title).font(.system(.title2,design:.serif).weight(.semibold))
            Text(call.reason)
            if let project=desk.account?.spaces.first(where:{$0.id==call.space}) {
                LabeledContent("Project",value:project.title)
            }
            if let prior=preview.before {
                Text("From version \(prior.version) · rule \(prior.rule)")
            } else {Text("Only a saved preview can be activated. You can discard it before activation.")}
            ForEach(call.sources){ref in
                if let source=desk.book.note(ref.note) {Text(source.title.noteTitle+" · revision \(ref.revision)").font(.callout)}
            }
            Text("Private to your account in this project. No connectors, scheduled actions, messages, submissions or payments.")
                .font(.footnote).foregroundStyle(.secondary)
            Text("Approving saves on this device and queues a sync. The service checks the sources and rule again before applying the change.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
    @ViewBuilder private var results:some View {
        if let original=preview.before,!original.report.totals.isEmpty || !original.report.advice.isEmpty {
            Section("Before"){ToolTotals(report:original.report)}
        }
        afterSection
        if ["preview","activate","edit","import","remap","policy","reverse","schema","add","correct","remove"].contains(call.kind) {
            Section {
                if let old=preview.before {
                    if call.kind=="policy" && call.retroactive != true {
                        Text("Existing records keep their rules.")
                    }
                    if call.kind=="policy" || old.book.policies != preview.book.policies {
                        LabeledContent("Rule versions",value:preview.book.policies.count.formatted()+" / 32")
                    }
                    ToolEffectList(impact:ToolImpact(preview))
                }
                LabeledContent("Records",value:preview.book.rows.count.formatted()+" / 160")
                if !preview.book.actions.isEmpty,!preview.book.rows.isEmpty,call.currentSources(desk.book),
                   preview.before==desk.book.tool(call.tool) {
                    NavigationLink("Try a control"){ToolTrialView(desk:desk,preview:preview)}
                        .accessibilityIdentifier("tool.try.link")
                }
            } footer:{Text("Calendar events and reminders stay as they are.")}
        }
        changeSection
        fieldSection
        if let old=preview.before,old.book.policies != preview.book.policies {
            Section("Current calculation"){ToolFormulaInfo(book:old.book)}
        }
        Section("Proposed calculation"){ToolFormulaInfo(book:preview.book)}
    }
    private var afterSection:some View {
        Section("After · \(preview.book.rows.count) records"){
            ToolTotals(report:preview.report)
            Text("\(preview.changes.count) affected · \(preview.book.views.count) views")
            ForEach(preview.book.views.indices,id:\.self){i in
                let view=preview.book.views[i]
                Text(view.label+" · "+view.style+" · sort by "+preview.book.label(view.sort)).font(.callout)
            }
        }
    }
    @ViewBuilder private var changeSection:some View {
        if !preview.changes.isEmpty {
            Section("Changed records"){ForEach(preview.changes){ToolChangeRow(change:$0,book:preview.book)}}
        }
        if preview.changes.isEmpty && ["activate","preview","import","resume"].contains(call.kind) {
            Section("Records"){
                ForEach(preview.book.rows){row in
                    ToolReadRow(book:preview.book,row:row,report:preview.report)
                }
            }
        }
    }
    private var fieldSection:some View {
        Section("Fields and controls") {
            ForEach(preview.book.fields){f in
                let labels=[f.label,f.type,f.required ? "required":nil,f.computed ? "calculated":nil].compactMap{$0}
                Text(labels.joined(separator:" · "))
            }
            ForEach(preview.book.actions.indices,id:\.self){i in
                let a=preview.book.actions[i]
                Text([a.label,"·",a.kind,preview.book.label(a.field),a.value ?? ""].joined(separator:" "))
            }
        }
    }
    private var decision:some View {
        VStack(spacing:6){
            Divider()
            if call.retroactive==true && !confirmBackdating {
                Text("Confirm the effect on existing entries below the calculations.").font(.footnote)
            }
            Button(role:["reject","remove"].contains(call.kind) ? .destructive:nil){
                if desk.submitTool(preview,replacing:replacing){
                    dismiss()
                    finished(call.tool)
                }
            } label:{Text(action).frame(maxWidth:.infinity,minHeight:30)}
            .buttonStyle(.borderedProminent)
            .disabled(!desk.stored || (call.retroactive==true && !confirmBackdating))
            .accessibilityIdentifier("tool.approve").padding(.horizontal)
        }.padding(.bottom,8).background(.bar)
    }
}

private struct ToolFormulaDetail:View {
    let book:ToolBook
    let report:ToolReport
    let key,formula:String
    let rule:Int
    @State private var expanded=false
    @State private var references:[String]?
    var body:some View {
        DisclosureGroup("How this is calculated",isExpanded:$expanded){
            Text(formula).font(.system(.footnote,design:.monospaced)).textSelection(.enabled)
            if let references {
                if references.isEmpty {Text("This calculation uses fixed values.")}
                else {Text("Uses "+references.map{book.label($0)}.joined(separator:", "))}
            } else if expanded {Text("Couldn’t read the fields for this rule.")}
        }.font(.callout)
        .onChange(of:expanded){_,show in
            guard show else {return}
            if book.policy(on:"9999-12-31")==rule {references=report.dependencies[key]}
            else {references=(try? ToolRuntime.references(book,rule:rule))?[key]}
        }
    }
}

struct ToolReadRow:View {
    @Environment(\.locale) private var locale
    let book:ToolBook
    let row:ToolRow
    let report:ToolReport
    var body:some View {
        let line=report.row(row.id)
        VStack(alignment:.leading,spacing:6){
            Text(row.label).font(.headline)
            Text(row.day+" · record v\(row.version) · rule \(row.rule)").font(.footnote).foregroundStyle(.secondary)
            ForEach(book.fields.filter{$0.id != "name"}){field in
                let raw=line?.cells[field.id] ?? row.cells[field.id] ?? ""
                LabeledContent(field.label,value:book.display(raw,field:field,row:row,locale:locale))
                if field.computed,let formula=book.policies.first(where:{$0.version==row.rule})?.formulas[field.id] {
                    ToolFormulaDetail(book:book,report:report,key:field.id,formula:formula,rule:row.rule)
                        .id("\(row.rule)-"+formula)
                }
            }
            if let line,!line.notes.isEmpty {Text(line.notes.joined(separator:" · ")).font(.callout)}
            if let phrase=row.source {Text("“"+phrase.phrase+"” · v\(phrase.revision)").font(.callout).foregroundStyle(.secondary)}
        }
    }
}

struct ToolFile:Codable {
    var format="carry-switchbook-1"
    var data:SavedTool?
    var pending:ToolCall?
    var book:ToolBook? {data?.book ?? pending?.book}
    func bytes()throws->Data {
        let encoder=JSONEncoder()
        encoder.outputFormatting=[.sortedKeys,.withoutEscapingSlashes]
        return try encoder.encode(self)
    }
    static func open(_ bytes:Data)throws->Self {
        guard bytes.count<=8_000_000 else {throw ToolIssue(message:"Choose a Switchbook file up to 8 MB.")}
        let file=try JSONDecoder().decode(Self.self,from:bytes)
        guard file.format=="carry-switchbook-1",(file.data==nil) != (file.pending==nil),
              let book=file.book,book.format==1 else {throw ToolIssue.unavailable}
        let output=try book.report()
        guard output==(file.data?.report ?? file.pending?.expected) else {
            throw ToolIssue(message:"The recorded totals differ from the calculated result. Keep the original and check the file.")
        }
        return file
    }
    func workingCopy()throws->ToolBook {
        guard var copy=book else {throw ToolIssue.unavailable}
        // Preserve local links in the copy but never import an account,
        // a source permission or an operation identifier as a live record.
        var keys=[String:String]()
        for row in copy.rows {keys[row.id]=newID()}
        let links=copy.fields.filter{$0.type=="link"}.map(\.id)
        for i in copy.rows.indices {
            let row=copy.rows[i]
            guard let fresh=keys[row.id] else {throw CarryIssue.unconfirmed}
            copy.rows[i].id=fresh
            copy.rows[i].version=1
            copy.rows[i].source=nil
            for key in links {
                if let linked=row.cells[key],!linked.isEmpty {copy.rows[i].cells[key]=keys[linked]}
            }
        }
        _=try copy.report()
        return copy
    }
}
struct ToolExport:View {
    let file:ToolFile
    @State private var exporting=false
    @State private var bytes:Data?
    @State private var status=""
    var body:some View {
        Section {
            Button("Export editable copy",systemImage:"square.and.arrow.up"){
                do {bytes=try file.bytes();exporting=true}
                catch {status="Couldn’t prepare the export. The records are unchanged."}
            }
            if !status.isEmpty {Text(status).font(.footnote)}
        } footer:{Text("The private file contains values, original phrases, rules and available history. Choose a trusted location.")}
        .fileExporter(isPresented:$exporting,document:bytes.map{SavedOriginal(data:$0)},contentType:.json,defaultFilename:"Switchbook"){
            if case .failure=$0 {status="The export did not finish. Try another location."}
            else {status="Saved an editable copy."}
            bytes=nil
        }
    }
}
