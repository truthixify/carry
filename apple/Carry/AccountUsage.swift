import SwiftUI

struct AccountUsage:Decodable {
    struct Line:Decodable,Identifiable {
        let kind,unit,state:String
        let used,limit:Int
        var id:String {kind}
        var title:String {
            let labels=["files":"Original files","inbox":"Inbox storage","clips":"Unfiled clips","recordings":"Voice recordings",
                        "turns":"Voice answers","uploads":"Reserved upload space","transfers":"Pending uploads",
                        "listen":"Transcription","speak":"Spoken playback","memory":"Related search text",
                        "search":"Related search requests","combined":"Speech and search combined"]
            return labels[kind] ?? "Other usage"
        }
        var needsAttention:Bool {state=="full" || state=="near"}
        var proportion:Double {limit>0 ? min(1,max(0,Double(used)/Double(limit))):0}
    }
    struct Project:Decodable,Identifiable {
        let id:String
        let files,audio,queued,cpuMs,transfer:Int
    }
    struct Worker:Decodable {
        let status:String
        let reserved,active:Int
        var through:Int64?
    }
    struct Activity:Decodable,Identifiable {
        let mode:String
        let cpuMs,elapsedMs,transfer,stored,checks,pending:Int
        var estimate:Double?
        var observed:Int64?
        var id:String {mode}

        // Worker estimates and reservations arrive in US cents. Avoid an
        // unchecked conversion to Int64 when rendering a delayed estimate.
        var usd:Decimal? {
            guard let estimate,estimate.isFinite,estimate>=0,
                  let cents=Decimal(string:String(estimate),locale:Locale(identifier:"en_US_POSIX")),
                  !cents.isNaN else {return nil}
            return cents/100
        }
    }
    let at,reset:Int64
    let remote:String
    var until:Int64?
    var paused:[String]?
    let storage,daily:[Line]
    let projects:[Project]
    let attempts:[Activity]
    let worker:Worker
    let queued,voiceQueued,uploads:Int
    var speechEstimateMicros:Int64?
    var reservations:[UploadReservation]?
    var nextOtherExpiry:Int64?
    var warnings:[Line] {(storage+daily).filter(\.needsAttention)}
}

struct AccountUsagePanel:View {
    @Bindable var desk:Desk
    @State var info:AccountDetails
    @State private var refreshing=false
    @State private var issue=""
    private var region:AccountPreferences {desk.book.region}
    private var current:Bool {
        !desk.locked && info.owner==desk.account?.owner && info.device==desk.account?.device
    }
    private func stamp(_ ms:Int64)->String {region.date(ms.asDate)+" · "+region.time(ms.asDate)}
    private func number(_ value:Int)->String {value.formatted(.number.locale(region.locale))}
    private func bytes(_ value:Int)->String {
        if value<1024 {return number(value)+" B"}
        return Int64(value).formatted(.byteCount(style:.binary).locale(region.locale))
    }
    private func amount(_ n:Int,_ unit:String)->String {
        if unit=="bytes" {return bytes(n)}
        if unit=="seconds" {return number(n)+" s"}
        if unit=="characters" {return number(n)+" "+region.label("characters")}
        return number(n)
    }
    private func price(_ micros:Int64)->String {price(Decimal(micros)/1_000_000)}
    private func price(_ value:Decimal)->String {
        return value.formatted(.currency(code:"USD").precision(.fractionLength(2...6)).locale(region.locale))
    }
    var body:some View {
        List {
            if !current {Text("Personal data is locked.")}
            else if let usage=info.limits {
                summary(usage)
                Section {
                    ForEach(usage.storage){meter($0)}
                } header:{Text("Service storage")} footer:{
                    Text("Files include saved versions. Waiting uploads reserve their full size. Finish or cancel a transfer before trying another.")
                }
                UploadReservations(desk:desk,info:$info,refreshing:refreshing,usage:usage)
                Section {
                    ForEach(usage.daily){meter($0)}
                    if let estimate=usage.speechEstimateMicros {
                        LabeledContent("Estimated speech usage",value:price(estimate))
                    }
                    LabeledContent("Resets",value:stamp(usage.reset))
                } header:{Text("Speech & search")} footer:{
                    Text("Daily allowances reset at midnight UTC. Interrupted requests can count. Type an answer or search saved text at any time.")
                }
                activity(usage)
                projects(usage)
                actions
            } else {Text("Usage is unavailable on this service version.")}
        }
        .navigationTitle(region.label("Usage & limits")).navigationBarTitleDisplayMode(.inline)
        .refreshable {await refresh()}
    }
    private func summary(_ usage:AccountUsage)->some View {
        Section {
            if usage.remote=="expired" {
                Label("Connected work has expired",systemImage:"clock.badge.exclamationmark")
            } else if usage.remote != "available" {
                Label("Connected work is paused",systemImage:"pause.circle")
            } else if let until=usage.until {
                LabeledContent("Connected work until",value:stamp(until))
            }
            if usage.remote != "available" {
                Text("An operator must restore access before new connected work can start. You can still write locally and download saved work.")
            }
            if usage.remote=="available" {
                ServicePauses(features:usage.paused ?? [],region:region)
            }
            ForEach(usage.warnings){item in
                Label(region.label(item.title)+" · "+region.label(item.state=="full" ? "Limit reached":"Near limit"),
                      systemImage:"exclamationmark.triangle")
            }
            if !issue.isEmpty {Text(issue).foregroundStyle(.red)}
            LabeledContent("Checked",value:stamp(usage.at))
            Button("Refresh usage",systemImage:"arrow.clockwise"){Task {await refresh()}}
                .disabled(refreshing || desk.busy).accessibilityIdentifier("usage.refresh")
        } footer:{Text("Limits apply to this account across devices. No purchase is needed to keep writing locally.")}
    }
    private func meter(_ line:AccountUsage.Line)->some View {
        VStack(alignment:.leading,spacing:6) {
            Text(LocalizedStringKey(line.title)).font(.headline)
            if line.state=="unavailable" {
                Label("Unavailable",systemImage:"minus.circle").foregroundStyle(.secondary)
                if line.used>0 {Text(amount(line.used,line.unit))}
            } else {
                Text(amount(line.used,line.unit)+" / "+amount(line.limit,line.unit)).monospacedDigit()
                ProgressView(value:line.proportion).accessibilityHidden(true)
                if line.state=="full" {Label("Limit reached",systemImage:"exclamationmark.circle")}
                else if line.state=="near" {Label("Near limit",systemImage:"exclamationmark.triangle")}
            }
        }.accessibilityElement(children:.combine).accessibilityIdentifier("usage."+line.id)
    }
    private func activity(_ usage:AccountUsage)->some View {
        let labels=["disabled":"Unavailable","waiting":"Waiting","provisioning":"Starting","ready":"Ready","sleeping":"Sleeping",
                    "waking":"Waking","capacity":"At capacity","retired":"Retired","unavailable":"Unavailable"]
        let transfer=desk.book.ledger.traffic.values.reduce(0){$0+$1.sent+$1.received}
        return Section {
            LabeledContent("Study worker",value:region.label(labels[usage.worker.status] ?? "Unavailable"))
            LabeledContent("Queued or running",value:number(usage.queued+usage.voiceQueued))
            if usage.worker.reserved>0 {
                LabeledContent("Reserved ceiling",value:price(Decimal(usage.worker.reserved)/100))
                if let through=usage.worker.through {LabeledContent("Budget period ends",value:stamp(through))}
                Text("The reservation can remain after cancellation. The provider reports actual charges separately.").font(.footnote)
            }
            ForEach(usage.attempts) { item in
                if item.mode=="simulation" {Text("Simulated preparation").font(.headline)}
                else {Text("Remote preparation").font(.headline)}
                LabeledContent("Compute",value:number(item.cpuMs)+" ms")
                LabeledContent("Worker transfer",value:bytes(item.transfer))
                LabeledContent("Connector checks",value:number(item.checks))
                if let estimate=item.usd,let observed=item.observed {
                    LabeledContent("Latest worker estimate",value:price(estimate))
                    Text(stamp(observed)).font(.footnote)
                }
                if item.pending>0 {LabeledContent("Waiting for usage reports",value:number(item.pending))}
            }
            LabeledContent("Sync on this device",value:bytes(transfer))
        } header:{Text("Activity today")} footer:{
            Text("Worker estimates can arrive late and cover previous work. Device sync is the recorded total on this device. Network fees and provider invoices are separate.")
        }
    }
    @ViewBuilder private func projects(_ usage:AccountUsage)->some View {
        if !usage.projects.isEmpty {
            Section("By project") {
                ForEach(usage.projects){project in
                    if let entry=desk.account?.spaces.first(where:{$0.id==project.id}) {
                        DisclosureGroup(entry.title) {
                            LabeledContent("Original files",value:bytes(project.files))
                            LabeledContent("Voice recordings",value:bytes(project.audio))
                            LabeledContent("Study sessions waiting",value:number(project.queued))
                            LabeledContent("Compute today",value:number(project.cpuMs)+" ms")
                            LabeledContent("Worker transfer today",value:bytes(project.transfer))
                        }
                    }
                }
            }
        }
    }
    private var actions:some View {
        Section {
            Button("Review pending sync"){desk.panel = .sync}
            if desk.schedule != nil {Button("Manage work sessions"){desk.panel = .sessions}}
            Button("Review unfiled clips"){desk.panel = .clips}
            if info.available != nil {NavigationLink("Download my data"){PersonalExport(desk:desk,info:info)}}
        } header:{Text("Manage usage")} footer:{
            Text("Export your work before cleanup. Try a smaller file. Move inbox clips into a project or remove a service recording you no longer need.")
        }
    }
    private func refresh()async {
        guard !refreshing,current else {return}
        refreshing=true;issue=""
        defer {refreshing=false}
        do {
            let value=try await desk.accountDetails()
            guard current,value.owner==info.owner,value.device==info.device,value.limits != nil else {throw CarryIssue.unconfirmed}
            info=value
        } catch {if !Task.isCancelled {issue="Couldn’t refresh usage. The last checked totals are still shown."}}
    }
}

struct ServicePauses:View {
    let features:[String]
    let region:AccountPreferences
    private let names=["worker":"Study worker","speech":"Speech","memory":"Related search","apple":"Push notifications","box":"Box"]
    var body:some View {
        ForEach(features,id:\.self) { key in
            Label(region.label(names[key] ?? "Connected feature")+" · "+region.label("Paused"),systemImage:"pause.circle")
        }
    }
}
