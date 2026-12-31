import SwiftUI

struct RegionPanel:View {
    @Bindable var desk:Desk
    private let owner:String?
    @State private var values:AccountPreferences
    @State private var version:Int
    @State private var loading=false
    @State private var ready:Bool
    @State private var supportsReplies:Bool
    @State private var supportsSystemSpeech:Bool
    @State private var saving=false
    @State private var issue=""
    @Environment(\.dismiss) private var dismiss

    init(desk:Desk,details:AccountDetails?=nil) {
        self.desk=desk
        owner=desk.account?.owner
        let origin=desk.book.region
        _values=State(initialValue:details.map{$0.version==0 ? .device(name:$0.profile.displayName):$0.profile} ?? origin)
        _version=State(initialValue:details?.version ?? desk.account?.library?.profile?.version ?? 0)
        _ready=State(initialValue:owner==nil || details != nil)
        _supportsSystemSpeech=State(initialValue:owner==nil || details?.transcriptionLanguages?.contains("system")==true)
        _supportsReplies=State(initialValue:owner==nil || details?.supportsReplies==true)
    }

    private var language:Binding<String> {
        Binding(get:{values.systemLanguage==true ? "system":values.language},set:{code in
            values.systemLanguage=code=="system"
            if code != "system" {values.language=code}
        })
    }
    private var current:Bool {desk.account?.owner==owner && !desk.locked}
    private var valid:Bool {
        let name=values.displayName.trimmingCharacters(in:.whitespacesAndNewlines)
        return current && ready && !saving && !loading && desk.stored && !desk.busy &&
            (owner==nil || (!name.isEmpty && name.utf16.count<=80))
    }
    var body:some View {
        Form {
            if !current {Text("Open the original account to continue.")}
            else {
                if !issue.isEmpty {
                    Section {
                        Text(issue)
                        if owner != nil {
                            Button("Reload saved settings"){Task {await load()}}.disabled(saving || loading)
                        }
                    }
                }
                if loading {ProgressView("Checking your account…")}
                if ready {
                    if owner != nil {
                        Section {
                            TextField("Name",text:$values.displayName).textContentType(.name)
                            if values.displayName.utf16.count>80 {Text("Use up to 80 characters.")}
                        }
                    }
                    languageSection
                    dateSection
                    sample
                    Section {
                        Button("Save settings"){Task {await save()}}
                            .disabled(!valid).accessibilityIdentifier("region.save")
                        if saving {ProgressView("Saving…")}
                    } footer:{
                        if owner==nil {Text("These settings stay with your on-device drafts.")}
                        else {Text("Saved settings follow this account when your devices sync.")}
                    }
                }
            }
        }
        .navigationTitle(desk.book.region.label("Language & region")).navigationBarTitleDisplayMode(.inline)
        .task {if !ready {await load()}}
    }

    private var languageSection:some View {
        Section {
            Picker("App language",selection:language) {
                Text("System default").tag("system")
                Text(verbatim:"English").tag("en")
                Text(verbatim:"Français").tag("fr")
                Text(verbatim:"العربية").tag("ar")
                if !["en","fr","ar"].contains(values.language) {
                    Text(verbatim:values.language).tag(values.language)
                }
            }.accessibilityIdentifier("region.language")
            Picker("Transcription",selection:Binding(get:{values.transcription ?? "en"},set:{values.transcription=$0})) {
                if supportsSystemSpeech {Text("System default").tag("system")}
                ForEach(VoiceLanguage.names.keys.sorted(),id:\.self){key in
                    Text(LocalizedStringKey(VoiceLanguage.names[key] ?? key)).tag(key)
                }
            }.accessibilityIdentifier("region.speech")
            if supportsReplies {
                Picker("Ask Carry replies",selection:Binding(get:{values.responseLanguage ?? "en"},set:{values.responseLanguage=$0})) {
                    Text("System default").tag("system")
                    Text(verbatim:"English").tag("en")
                    Text(verbatim:"Français").tag("fr")
                    Text(verbatim:"العربية").tag("ar")
                }.accessibilityIdentifier("region.replies")
            }
        } footer:{
            if supportsReplies {
                Text("Other explanations and untranslated controls use English. Transcription depends on speech support. Your writing stays as you wrote it.")
            } else {
                Text("Untranslated controls and Carry’s explanations use English. Transcription depends on available speech support. Your writing stays as you wrote it.")
            }
        }
    }
    private var dateSection:some View {
        Section {
            NavigationLink {
                AgendaZonePicker(selection:Binding(get:{values.timeZone},set:{values.zone=$0.identifier}))
            } label:{
                VStack(alignment:.leading,spacing:4){
                    Text("Time zone")
                    Text(values.zoneLabel).font(.footnote).foregroundStyle(.secondary)
                }
            }.accessibilityIdentifier("region.zone")
            Picker("Week starts",selection:$values.weekStarts) {
                Text("Monday").tag("Monday")
                Text("Sunday").tag("Sunday")
                Text("Saturday").tag("Saturday")
            }.accessibilityIdentifier("region.week")
            Picker("Date format",selection:$values.dateFormat) {
                Text("Short").tag("short")
                Text("Medium").tag("medium")
                Text("Long").tag("long")
            }
            Picker("Time format",selection:Binding(get:{values.clock ?? "system"},set:{values.clock=$0})) {
                Text("System default").tag("system")
                Text("12-hour").tag("h12")
                Text("24-hour").tag("h23")
            }.accessibilityIdentifier("region.clock")
        } footer:{
            Text("Changing the display time zone leaves existing deadlines and repeat rules in their original zones.")
        }
    }
    private var sample:some View {
        Section("Preview") {
            let now=Date()
            Text(values.date(now,weekday:true)).accessibilityIdentifier("region.day")
            Text(values.time(now)).monospacedDigit()
            Text(RegionalNumber.display("1234.50",unit:"USD",locale:values.locale)).monospacedDigit()
                .accessibilityIdentifier("region.amount")
            if supportsReplies {
                Text("Example reply").font(.caption).foregroundStyle(.secondary)
                AskReply("Which original did you mean? These matches are still separate.",in:values)
                    .accessibilityIdentifier("region.replySample")
            }
        }
    }

    private func load()async {
        guard current,!loading,!saving,owner != nil else {return}
        loading=true;issue=""
        defer {loading=false}
        do {
            let info=try await desk.accountDetails()
            guard current,info.owner==owner,!Task.isCancelled else {return}
            values=info.version==0 ? .device(name:info.profile.displayName):info.profile
            supportsReplies=info.supportsReplies
            supportsSystemSpeech=info.transcriptionLanguages?.contains("system")==true
            version=info.version;ready=true
        } catch {
            if !Task.isCancelled {issue=error.localizedDescription}
        }
    }
    private func save()async {
        guard valid else {return}
        saving=true;issue=""
        defer {saving=false}
        values.displayName=values.displayName.trimmingCharacters(in:.whitespacesAndNewlines)
        do {
            try await desk.saveRegion(values,owner:owner,version:version)
            if current {dismiss()}
        } catch {
            if case CarryIssue.service("changed",_)=error {
                issue=String(localized:"Settings changed on another device. Reload to see its choices before trying again.",locale:desk.book.region.locale)
            } else {issue=error.localizedDescription}
        }
    }
}
