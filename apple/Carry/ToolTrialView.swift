import SwiftUI

struct ToolEffectList:View {
    let impact:ToolImpact
    var body:some View {
        if impact.changedRules>0 {
            LabeledContent("Records changing rules",value:impact.changedRules.formatted())
        }
        if impact.indirect>0 {
            LabeledContent("Other records affected by calculations",value:impact.indirect.formatted())
        }
        if !impact.views.isEmpty {
            DisclosureGroup("Affected views") {
                ForEach(impact.views){view in
                    VStack(alignment:.leading,spacing:3){
                        Text(view.label).font(.headline)
                        LabeledContent("Records",value:view.before.count.formatted()+" → "+view.after.count.formatted())
                        LabeledContent("Affected",value:view.changed.formatted())
                    }
                }
            }
        }
    }
}

struct ToolTrialView:View {
    @Bindable var desk:Desk
    let preview:ToolPreview
    @State private var record:String
    @State private var index=0
    @State private var date:Date
    @State private var result:ToolTrial?
    @State private var problem=""
    init(desk:Desk,preview:ToolPreview) {
        self.desk=desk;self.preview=preview
        _record=State(initialValue:preview.book.rows.first?.id ?? "")
        let cal=Calendar.agenda(preview.book.timeZone ?? .gmt)
        let start=preview.book.policies.last.flatMap{cal.fromDay($0.from)}
        _date=State(initialValue:max(start ?? Date(),Date()))
    }
    private var book:ToolBook {preview.book}
    private var calendar:Calendar {Calendar.agenda(book.timeZone ?? .gmt)}
    private var current:Bool {
        let call=preview.call
        return !desk.locked && desk.account?.owner==call.owner && desk.account?.device==call.device &&
            desk.book.toolAccess(call.space,sources:call.sources) && desk.book.tool(call.tool)==preview.before &&
            call.currentSources(desk.book)
    }
    private var adding:Bool {["append","duplicate"].contains(book.actions[index].kind)}
    private var key:String {adding ? calendar.dayKey(date):book.row(record)?.day ?? ""}
    private func clear(){result=nil;problem=""}
    var body:some View {
        Form {
            if current,book.actions.indices.contains(index),book.row(record) != nil {
                Section {
                    Picker("Control",selection:$index){
                        ForEach(book.actions.indices,id:\.self){i in Text(book.actions[i].label).tag(i)}
                    }.pickerStyle(.menu).accessibilityIdentifier("tool.try.control")
                    Picker("Record",selection:$record) {
                        ForEach(book.rows.indices,id:\.self){i in
                            let row=book.rows[i]
                            let title=[(i+1).formatted()+". "+row.label,row.cells["event"],row.day].compactMap{$0}
                            Text(title.joined(separator:" · ")).tag(row.id)
                        }
                    }
                    if adding {
                        DatePicker("Example date",selection:$date,displayedComponents:.date)
                            .environment(\.timeZone,calendar.timeZone)
                    } else {LabeledContent("Record date",value:desk.book.region.dayLabel(key))}
                    Text(book.zone).font(.caption)
                    Button("Try on a copy",systemImage:"play.circle"){run()}.accessibilityIdentifier("tool.try")
                } footer:{
                    Text("This example stays on this screen. Approving the proposal won’t save the example.")
                }
                if !problem.isEmpty {Text(problem)}
                if let result {comparison(result)}
            } else {
                Text("The tool or its source changed. Check the latest accepted version.")
            }
        }
        .onChange(of:record){_,_ in clear()}
        .onChange(of:index){_,_ in clear()}
        .onChange(of:date){_,_ in clear()}
        .onChange(of:current){_,valid in if !valid {clear()}}
        .navigationTitle("Try a control").navigationBarTitleDisplayMode(.inline)
    }
    @ViewBuilder private func comparison(_ trial:ToolTrial)->some View {
        if let prior=trial.prior,!prior.totals.isEmpty || !prior.advice.isEmpty {
            Section("With the current rule"){ToolTotals(report:prior)}
        }
        Section("With the proposal"){
            ToolTotals(report:trial.projected)
            ToolEffectList(impact:trial.effects)
            Button("Clear example"){clear()}
        }
        Section("Example changes"){
            ForEach(trial.changes){change in ToolChangeRow(change:change,book:trial.book)}
        }
    }
    private func run(){
        clear()
        guard current else {return}
        do {result=try ToolTrial(preview,in:desk.book,index:index,row:record,day:key)}
        catch {problem=(error as? ToolIssue)?.hint(book) ?? error.localizedDescription}
    }
}
