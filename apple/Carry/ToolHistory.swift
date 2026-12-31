import SwiftUI

struct ToolHistory:View {
    @Environment(\.locale) private var locale
    @Bindable var desk:Desk
    let tool:SavedTool
    var readOnly=false
    @State private var preview:ToolPreview?
    @State private var issue=""
    @Environment(\.dismiss) private var dismiss
    private var current:Bool {desk.book.tool(tool.id)==tool && tool.current(desk.book)}
    var body:some View {
        Form {
            if !desk.locked && (readOnly || current || desk.book.tool(tool.id) != nil) {
                if readOnly {Text("History from this file is for comparison only. It cannot authorize a change.")}
                else if !current {Text("Open the latest version before reversing a change.")}
                if !issue.isEmpty {Text(issue)}
                ForEach(tool.history.reversed()){entry in
                    Section {
                        Text(entry.reason).font(.headline)
                        Text(entry.label+" · "+entry.at.asDate.formatted()).font(.footnote)
                        Text("Schema \(entry.schema) · rule \(entry.rule) · "+entry.zone)
                        if entry.rule>1 {Text("Effective "+entry.effective+(entry.retroactive ? " · included earlier records":""))}
                        if let prior=entry.reverseOf {Text("Reversed version \(prior)")}
                        let before=entry.before.map{$0.name+"  "+$0.amount(in:locale)}
                        let after=entry.after.map{$0.name+"  "+$0.amount(in:locale)}
                        if !before.isEmpty {Text("Before · "+before.joined(separator:" · ")).monospacedDigit()}
                        if !after.isEmpty {Text("After · "+after.joined(separator:" · ")).monospacedDigit()}
                        if !entry.rows.isEmpty {
                            DisclosureGroup("Affected records · \(entry.rows.count)"){
                                ForEach(entry.rows){d in ToolChangeRow(change:d,book:tool.book)}
                            }
                        }
                        DisclosureGroup("Receipt"){
                            LabeledContent("Operation",value:entry.operation)
                            LabeledContent("Author",value:entry.author)
                            LabeledContent("Device",value:entry.device)
                        }.font(.caption).textSelection(.enabled)
                        if !readOnly && current && tool.state=="active" && ["add","correct","remove","schema","policy"].contains(entry.kind) &&
                            !tool.history.contains(where:{$0.reverseOf==entry.version}) {
                            Button("Preview undo"){undo(entry)}
                        }
                    } header:{Text("v\(entry.version) · "+entry.kind.capitalized)}
                }
            }
        }
        .navigationTitle("History").navigationBarTitleDisplayMode(.inline)
        .sheet(item:$preview){p in ToolApproval(desk:desk,preview:p){_ in dismiss()}}
    }
    private func undo(_ entry:ToolEvent){
        do {
            let copy=try tool.reversing(entry)
            preview=try desk.book.planTool("reverse",reason:"Reverse the change made in version \(entry.version).",
                current:tool,book:copy,retroactive:entry.kind=="policy",reverseOf:entry.version)
            issue=""
        } catch {issue=error.localizedDescription}
    }
}

struct ToolSettings:View {
    @Bindable var desk:Desk
    let tool:SavedTool
    @State private var draft:ToolBook
    @State private var formulas:[String:String]
    @State private var day:String
    @State private var earlier=false
    @State private var reason=""
    @State private var phrase=""
    @State private var policy=false
    @State private var problem:ToolIssue?
    @State private var issue=""
    @State private var preview:ToolPreview?
    @Environment(\.dismiss) private var dismiss
    init(desk:Desk,tool:SavedTool){
        self.desk=desk;self.tool=tool
        _draft=State(initialValue:tool.book)
        let today=tool.book.day()
        _day=State(initialValue:today)
        _formulas=State(initialValue:tool.book.policies.first{$0.version==tool.book.policy(on:today)}?.formulas ?? [:])
        _phrase=State(initialValue:desk.toolRequest ?? "")
    }
    var body:some View {
        Form {
            if !desk.locked,desk.book.tool(tool.id)==tool,tool.current(desk.book) {
                ToolPrompt(desk:desk,phrase:$phrase,example:tool.book.kind=="tutoring" ?
                           "From today, paired lessons use half a credit":"Rename Item to Topic"){refine()}
                if !issue.isEmpty {Text(issue)}
                Picker("Change",selection:$policy){
                    Text("Controls").tag(false)
                    if !formulas.isEmpty {Text("Rule").tag(true)}
                }.pickerStyle(.segmented)
                if policy {ruleEditor}
                else {ToolControlFields(book:$draft,preview:false,problem:problem)}
                Section {
                    TextField("Reason for this change",text:$reason,axis:.vertical)
                    Button("Compare before and after"){compare()}
                        .disabled(reason.isEmpty || (!policy && draft==tool.book) || (policy && day<tool.book.day() && !earlier))
                } footer:{Text("Review one change at a time. Existing records keep their assigned rules unless you choose to recalculate them.")}
            } else {Text("The tool or its source changed. Check the latest accepted version.")}
        }
        .onChange(of:formulas){_,_ in problem=nil;issue=""}
        .onChange(of:day){_,_ in problem=nil;issue=""}
        .onChange(of:draft){_,_ in problem=nil;issue=""}
        .onChange(of:policy){_,_ in problem=nil;issue=""}
        .navigationTitle("Change tool").navigationBarTitleDisplayMode(.inline)
        .sheet(item:$preview){p in ToolApproval(desk:desk,preview:p){_ in desk.toolRequest=nil;dismiss()}}
    }
    @ViewBuilder private var ruleEditor:some View {
        Section("Effective date") {
            TextField("YYYY-MM-DD",text:$day).keyboardType(.numbersAndPunctuation)
            Text(tool.book.zone).font(.footnote)
            Toggle("Recalculate existing entries from this date",isOn:$earlier)
            if day<tool.book.day() && !earlier {Text("Select recalculation to use an earlier date.")}
        }
        Section("Formulas"){
            ForEach(formulas.keys.sorted(),id:\.self){key in
                Text(tool.book.label(key)).font(.headline)
                ToolFieldWarning(issue:problem,key:key)
                TextField("Formula",text:Binding(get:{formulas[key] ?? ""},set:{formulas[key]=$0}),axis:.vertical)
                    .font(.system(.body,design:.monospaced)).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            Menu("Use an earlier rule"){
                ForEach(tool.book.policies.filter{$0.cancels==nil}){old in
                    Button("Rule \(old.version)"){formulas=old.formulas;reason="Restore the calculations from rule \(old.version)."}
                }
            }
        }
        ToolFormulaHelp(book:tool.book)
    }
    private func refine(){
        do {
            let change=try ToolRefinement(phrase,in:draft)
            if let rule=change.rule {day=rule.from;formulas=rule.formulas;policy=true;earlier=false}
            else {draft=change.edited;policy=false}
            reason=change.explanation
            issue=""
        } catch {issue=error.localizedDescription}
    }
    private func compare(){
        do {
            let next=policy ? try tool.book.revise(from:day,formulas:formulas,retroactive:earlier):draft
            preview=try desk.book.planTool(policy ? "policy":"schema",reason:reason,current:tool,book:next,retroactive:policy && earlier)
            issue="";problem=nil
        } catch {
            problem=error as? ToolIssue
            issue=problem?.hint(draft) ?? error.localizedDescription
        }
    }
}

struct ToolRemap:View {
    @Bindable var desk:Desk
    let tool:SavedTool
    @State private var review:ToolSourceReview?
    @State private var preview:ToolPreview?
    @State private var issue=""
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        Form {
            if !desk.locked,tool==desk.book.tool(tool.id) {
                Section {
                    Text("Compare the wording with your records. Nothing changes until you approve the mapping.")
                    ForEach(tool.sources){s in
                        if let n=desk.book.note(s.note){
                            Text(n.title.noteTitle+" · v\(s.revision) → v\(n.revision)").font(.headline)
                            DisclosureGroup("Read the latest note"){
                                ForEach(n.blocks,id:\.key){b in Text(b.searchable)}
                            }
                        }
                    }
                }
                Section("Accepted records"){
                    ForEach(tool.book.rows){r in
                        ToolReadRow(book:tool.book,row:r,report:tool.report)
                    }
                }
                if let binding=Binding($review),binding.wrappedValue.current(desk.book) {
                    Section("New or changed lines"){
                        if binding.wrappedValue.lines.isEmpty {
                            Text("No additional rows identified. You can keep the accepted records.")
                        }
                        if binding.wrappedValue.skipped>0 {
                            Text("Some lines did not fit the preview. Review the original note before continuing.")
                        }
                        ForEach(binding.lines){item in
                            ToolSourceLine(line:item,book:tool.book)
                        }
                    }
                    Button("Review mapping"){prepare()}
                } else {
                    Text("Save your changes and reload the notes first.")
                    Button("Reload source notes"){load()}
                }
                if !issue.isEmpty {Text(issue)}
            } else {Text("Reopen the latest version of this tool.")}
        }
        .onAppear {if review==nil {load()}}
        .navigationTitle("Compare source").navigationBarTitleDisplayMode(.inline)
        .sheet(item:$preview){p in ToolApproval(desk:desk,preview:p){_ in dismiss()}}
    }
    private func load(){
        guard !desk.locked else {return}
        do {review=try ToolSourceReview(tool,in:desk.book);issue=""}
        catch {review=nil;issue=error.localizedDescription}
    }
    private func prepare(){
        do {preview=try review?.preview(in:desk.book);issue=""}
        catch {issue=(error as? ToolIssue)?.hint(tool.book) ?? error.localizedDescription}
    }
}

private struct ToolSourceLine:View {
    typealias Choice=ToolSourceReview.Line.Choice
    @Binding var line:ToolSourceReview.Line
    let book:ToolBook
    @Environment(\.locale) private var locale
    private var records:[ToolRow] {book.rows.filter{$0.source?.note==line.source.note}}
    private var title:String {
        let row=line.candidate
        return [row.label,row.cells["event"],row.day].compactMap{$0}.joined(separator:" · ")
    }
    private func label(_ record:ToolRow)->String {
        let index=(book.rows.firstIndex{$0.id==record.id} ?? 0)+1
        return [index.formatted()+". "+record.label,record.cells["event"],record.day].compactMap{$0}.joined(separator:" · ")
    }
    var body:some View {
        DisclosureGroup {
            Text(line.source.phrase).textSelection(.enabled)
            if let hint=line.hint {Label(hint,systemImage:"questionmark.circle").font(.footnote)}
            Picker("Use this line",selection:Binding(get:{line.choice},set:{line.choose($0)})){
                Text("Leave out").tag(Choice.leave)
                Text("Add as a separate entry").tag(Choice.add)
                if !records.isEmpty {
                    Section("Update an existing record") {
                        ForEach(records){record in Text(label(record)).tag(Choice.update(record.id))}
                    }
                }
            }
            if let id=line.target,let before=book.row(id) {
                if let source=before.source {
                    Text("Earlier wording").font(.footnote).foregroundStyle(.secondary)
                    Text(source.phrase).textSelection(.enabled)
                }
                Text("The record will link to this line. Only selected values will change.").font(.footnote)
                if before.day != line.candidate.day {
                    Toggle(isOn:$line.includeDay) {
                        Text("Record date")
                        Text(before.day+" → "+line.candidate.day).font(.footnote)
                    }
                }
                ForEach(book.fields.filter{!$0.computed}){field in
                    let old=before.cells[field.id] ?? "",new=line.candidate.cells[field.id] ?? ""
                    if old != new {
                        Toggle(isOn:Binding(get:{line.fields.contains(field.id)},set:{on in
                            if on {line.fields.insert(field.id)} else {line.fields.remove(field.id)}
                        })){
                            Text(field.label)
                            Text(book.display(old,field:field,row:before,locale:locale) + " → " +
                                 book.display(new,field:field,row:line.candidate,locale:locale)).font(.footnote)
                        }
                    }
                }
            }
            if line.choice != .leave {
                DisclosureGroup("Edit proposed values"){ToolRowFields(book:book,row:$line.candidate)}
            }
        }label:{Label(title,systemImage:line.choice == .leave ? "circle":"checkmark.circle")}
    }
}
