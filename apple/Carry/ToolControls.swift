import SwiftUI

struct ToolFieldWarning:View {
    let issue:ToolIssue?
    let key:String
    var row:String?=nil
    var body:some View {
        if let issue,issue.field==key,(row==nil || issue.row==row) {
            Label(issue.message,systemImage:"exclamationmark.triangle")
                .font(.callout).foregroundStyle(.red).accessibilityIdentifier("tool.warning."+key)
        }
    }
}

struct ToolRowFields:View {
    let book:ToolBook
    @Binding var row:ToolRow
    var problem:ToolIssue?=nil
    @Environment(\.locale) private var locale
    private func value(_ field:ToolField)->Binding<String> {
        Binding(get:{
            let raw=row.cells[field.id] ?? ""
            return field.number ? RegionalNumber.editing(raw,locale:locale):raw
        },set:{new in
            row.cells[field.id]=field.number ? RegionalNumber.canonical(new,locale:locale):new
        })
    }
    var body:some View {
        ToolFieldWarning(issue:problem,key:"day",row:row.id)
        Text("Record date · YYYY-MM-DD").font(.footnote).foregroundStyle(.secondary)
        TextField("Record date · YYYY-MM-DD",text:$row.day).accessibilityLabel("Record date")
            .keyboardType(.numbersAndPunctuation).textInputAutocapitalization(.never)
        ForEach(book.fields.filter{!$0.computed}){f in
            ToolFieldWarning(issue:problem,key:f.id,row:row.id)
            let v=value(f)
            let label=f.label+(f.required ? " *":"")
            switch f.type {
            case "flag":
                Toggle(label,isOn:Binding(get:{v.wrappedValue=="yes"},set:{v.wrappedValue=$0 ? "yes":"no"}))
            case "choice":
                Picker(label,selection:v) {
                    Text("Choose").tag("")
                    ForEach(f.choices ?? [],id:\.self){item in Text(item).tag(item)}
                }
            case "link":
                Picker(label,selection:v) {
                    Text("None").tag("")
                    ForEach(book.rows.filter{$0.id != row.id}){item in Text(item.label+" · "+item.day).tag(item.id)}
                }
            default:
                let hint=f.type=="date" ? "YYYY-MM-DD":f.type=="time" ? "HH:mm":f.unit ?? ""
                VStack(alignment:.leading,spacing:5) {
                    Text(label).font(.footnote).foregroundStyle(.secondary)
                    TextField(hint.isEmpty ? f.label:hint,text:v,axis:.vertical)
                        .accessibilityLabel(label).lineLimit(1...5).autocorrectionDisabled(f.type != "text")
                        .keyboardType(f.number || f.type=="date" || f.type=="time" ? .numbersAndPunctuation:.default)
                }
            }
        }
        Text("Required fields have a star. Dates use "+book.zone+".").font(.caption).foregroundStyle(.secondary)
    }
}
struct ToolControlFields:View {
    @Binding var book:ToolBook
    let preview:Bool
    var problem:ToolIssue?=nil
    @State private var label=""
    @State private var kind="text"
    @State private var required=false
    @State private var formula=""
    @State private var unit=""
    @State private var values=""
    private var base:[ToolField] {book.fields.filter{!$0.computed}}
    private var next:String {
        (1...25).map{"field_"+String($0)}.first{key in !book.fields.contains{$0.id==key}} ?? "field_26"
    }
    var body:some View {
        Section("Fields"){
            TextField("Tool name",text:$book.title)
            ForEach($book.fields){$f in
                DisclosureGroup {
                    TextField("Label",text:$f.label)
                    if !f.computed && f.id != "name" {Toggle("Required",isOn:$f.required)}
                    if f.computed && preview && book.policies.count==1 {
                        TextField("Formula",text:Binding(get:{book.policies[0].formulas[f.id] ?? ""},
                                set:{book.policies[0].formulas[f.id]=$0}),axis:.vertical)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    Text("Key · "+f.id+(f.unit.map{" · "+$0} ?? "")).font(.caption).textSelection(.enabled)
                } label:{
                    VStack(alignment:.leading){
                        Text(f.label)
                        ToolFieldWarning(issue:problem,key:f.id)
                        Text(f.type+(f.required ? " · required":"")+(f.computed ? " · calculated":"")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if book.fields.count<24 {addField}
        }
        Section("Buttons"){
            ForEach(book.actions.indices,id:\.self){i in
                DisclosureGroup {
                    TextField("Button name",text:$book.actions[i].label)
                    Picker("Effect",selection:$book.actions[i].kind) {
                        Text("Change yes/no").tag("toggle")
                        Text("Set value").tag("set")
                        Text("Add a number").tag("add")
                        Text("Multiply").tag("multiply")
                        Text("Duplicate record").tag("duplicate")
                        Text("New entry with value").tag("append")
                    }
                    Picker("Field",selection:$book.actions[i].field) {
                        ForEach(base){f in Text(f.label).tag(f.id)}
                    }
                    if ["set","add","multiply","append"].contains(book.actions[i].kind) {
                        TextField("Value",text:Binding(get:{book.actions[i].value ?? ""},set:{book.actions[i].value=$0}))
                    }
                    Button("Remove control",role:.destructive){book.actions.remove(at:i)}.buttonStyle(.borderless)
                } label:{Text(book.actions[i].label)}
            }
            if let f=base.first,book.actions.count<12 {
                Button("Add a button"){book.actions.append(ToolAction(label:"New entry",kind:"duplicate",field:f.id))}
            }
        }
        Section("Views and filters"){
            ForEach(book.views.indices,id:\.self){i in
                DisclosureGroup {
                    TextField("View title",text:$book.views[i].label)
                    Picker("Layout",selection:$book.views[i].style){
                        Text("List").tag("list");Text("Table").tag("table");Text("Schedule").tag("schedule")
                    }
                    Picker("Sort",selection:$book.views[i].sort){
                        Text("Record date").tag("day")
                        ForEach(book.fields){f in Text(f.label).tag(f.id)}
                    }
                    Toggle("Descending",isOn:$book.views[i].descending)
                    Picker("Filter",selection:$book.views[i].field){
                        Text("All records").tag(nil as String?)
                        ForEach(book.fields){f in Text(f.label).tag(Optional(f.id))}
                    }
                    if book.views[i].field != nil {
                        TextField("Match this value",text:Binding(get:{book.views[i].value ?? ""},set:{book.views[i].value=$0}))
                    }
                    if book.views.count>1 {
                        Button("Remove view",role:.destructive){book.views.remove(at:i)}.buttonStyle(.borderless)
                    }
                }label:{Text(book.views[i].label)}
            }
            if book.views.count<12 {
                Button("Add a view"){book.views.append(ToolView(label:"New view",style:"list",sort:"day"))}
            }
        }
        Section("Totals"){
            ForEach(book.totals.indices,id:\.self){i in
                DisclosureGroup {
                    TextField("Total name",text:$book.totals[i].label)
                    Picker("Add",selection:$book.totals[i].field){
                        ForEach(book.fields.filter(\.number)){f in Text(f.label).tag(f.id)}
                    }
                    Picker("Group by",selection:$book.totals[i].group){
                        Text("Entire list").tag(nil as String?)
                        Text("Record date").tag(Optional("day"))
                        ForEach(book.fields){f in Text(f.label).tag(Optional(f.id))}
                    }
                    Button("Remove total",role:.destructive){book.totals.remove(at:i)}.buttonStyle(.borderless)
                } label:{Text(book.totals[i].label)}
            }
            if let f=book.fields.first(where:\.number),book.totals.count<12 {
                Button("Add a total"){book.totals.append(ToolRollup(label:"Total",field:f.id))}
            }
        }
        if preview {ToolFormulaHelp(book:book)}
    }
    private var addField:some View {
        DisclosureGroup("Add field") {
            TextField("Label",text:$label)
            Text("Field key · "+next).font(.caption)
            Picker("Type",selection:$kind) {
                ForEach(["text","date","time","integer","decimal","money","choice","flag","link"],id:\.self){s in
                    Text(s.capitalized).tag(s)
                }
            }
            if ["integer","decimal","money"].contains(kind){
                TextField(kind=="money" ? "Currency · e.g. USD":"Unit · optional",text:$unit)
            }
            if kind=="choice" {TextField("Options, separated by commas",text:$values)}
            Toggle("Required",isOn:$required)
            if preview && book.policies.count==1 {
                TextField("Optional formula",text:$formula,axis:.vertical)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            Button("Insert field"){
                let id=next
                let options=values.components(separatedBy:",").map{$0.trimmingCharacters(in:.whitespaces)}
                let field=ToolField(id:id,label:label,type:kind,required:required,computed:!formula.isEmpty,
                    unit:unit.isEmpty ? nil:unit,choices:kind=="choice" ? options:nil)
                book.fields.append(field)
                if !formula.isEmpty {book.policies[0].formulas[id]=formula}
                label="";formula="";kind="text";required=false;unit="";values=""
            }.disabled(label.isEmpty).buttonStyle(.borderless)
        }
    }
}
struct ToolFormulaHelp:View {
    let book:ToolBook
    var body:some View {
        Section {
            DisclosureGroup("Writing a formula"){
                ForEach(book.fields){f in Text(f.label+" · "+f.id).font(.system(.footnote,design:.monospaced)).textSelection(.enabled)}
                Text("Use field keys, decimal numbers and text in double quotes. For instance, times(sets,reps) multiplies two counts. Each formula can contain 320 characters.")
                Text("Arithmetic · plus, minus, times, divide, min, max, round and unit")
                Text("Conditions · if, eq, above, below, all, any, not, present and fallback")
                Text("Dates · days(end,start) and shift(day,1)")
                Text("Records · sum(field), count(field), group(field,category) and linked(record,field)")
                Text("Units must match. A currency is never converted. Calculations can only read this tool.")
            }
        }
    }
}

struct ToolPrompt:View {
    @Bindable var desk:Desk
    @Binding var phrase:String
    let example:String
    var label="Review request"
    let apply:()->Void
    @State private var mic=VoiceCapture()
    @State private var speech=DeviceSpeech()
    @State private var files:DeviceInbox?
    @State private var task:Task<Void,Never>?
    @State private var notice=""
    @Environment(\.scenePhase) private var phase
    @FocusState private var editing:Bool
    @AppStorage("AskCarrySpokenRequests") private var enabled=true
    var body:some View {
        Section {
            TextField(example,text:$phrase,axis:.vertical).lineLimit(1...5).focused($editing).accessibilityIdentifier("tool.request")
            if enabled {
                if speech.working {ProgressView("Listening back on this device…")}
                else if mic.recording {Button("Stop · "+mic.duration,systemImage:"stop.circle"){finish()}}
                else if mic.waiting {ProgressView("Waiting for microphone…")}
                else if files==nil {Button("Speak a request",systemImage:"mic"){start()}}
                if files != nil {Button("Discard recording",role:.cancel){stop()}}
            }
            if !notice.isEmpty {Text(notice).font(.footnote)}
            Button(label){editing=false;apply()}.disabled(phrase.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || files != nil)
        } footer:{Text("Review the wording before using it. Voice requests use on-device recognition. Temporary audio is removed after transcription or cancellation.")}
        .onDisappear{stop()}.onChange(of:phase){_,value in if value != .active {stop()}}
        .onChange(of:desk.locked){_,value in if value {stop()}}
        .onChange(of:enabled){_,value in if !value {stop()}}
        .onChange(of:speech.issue){_,value in if !value.isEmpty {stop("Speech unavailable. You can type this request.")}}
        .onChange(of:mic.reason){_,value in if !value.isEmpty {stop("Recording ended. Try again or type your request.")}}
    }
    private func start(){
        guard let session=desk.session,enabled,!desk.locked,phase == .active else {return}
        let inbox=DeviceInbox(session:session,root:desk.files.directory,assistant:true,window:desk.files.window)
        files=inbox;notice=""
        task=Task {
            guard !Task.isCancelled,desk.session==session,!desk.locked,phase == .active else {return}
            await mic.begin(in:inbox)
            if !Task.isCancelled,!mic.inProgress {stop("Microphone unavailable. You can type instead.")}
        }
    }
    private func finish(){
        guard mic.recording,let url=mic.location,let session=desk.session else {return}
        mic.stop()
        task=Task {
            guard !Task.isCancelled,phase == .active,desk.session==session else {return}
            await speech.transcribe(url,locale:desk.book.region.speechLocale){words in
                guard enabled,!desk.locked,desk.session==session,phase == .active,!words.parts.isEmpty else {stop();return}
                phrase=words.text
                stop("Check the words before using this request.")
            }
            if !Task.isCancelled,!speech.issue.isEmpty {stop("Speech unavailable. You can type this request.")}
        }
    }
    private func stop(_ info:String="") {
        task?.cancel();task=nil;speech.cancel()
        let url=mic.location
        mic.clear();notice=info
        if let url,files?.owns(url)==true,FileManager.default.fileExists(atPath:url.path) {
            do {try FileManager.default.removeItem(at:url)} catch {notice="Couldn’t clear temporary audio. Check device storage."}
        }
        files=nil
    }
}
