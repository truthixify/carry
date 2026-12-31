import SwiftUI

// This snapshot stays with the unsaved preference form across SwiftUI
// updates. A new owner, session or set of defaults requires a new review.
struct AlertPreferenceRevision:Equatable {
    let owner,device:String
    let version:Int

    init(_ book:Notebook) {
        owner=book.owner
        device=book.focusDevice
        version=book.alerts.version
    }

    func unavailableProjects(_ value:AlertPreferences,in book:Notebook)->Set<String> {
        Set(value.muted+value.grouped).subtracting(book.account?.spaces.map(\.id) ?? [])
    }

    func canSave(_ value:AlertPreferences,in book:Notebook)->Bool {
        guard self==Self(book),book.alertJournal.valid(for:book.account),
              !value.devices.isEmpty,value.devices.count<=20,
              Set(value.devices).count==value.devices.count,
              Set(value.muted).isDisjoint(with:value.grouped),
              unavailableProjects(value,in:book).isEmpty,
              !value.quiet.contains(where:{$0.start==$0.end}) else {return false}
        guard let account=book.account else {return value.devices==[device]}
        let connected=Set(account.devices.filter{["iPhone","iPad"].contains($0.label)}.map(\.id))
        return Set(value.devices).isSubset(of:connected)
    }

    func change(_ value:AlertPreferences,in book:Notebook)->AlertChange? {
        guard canSave(value,in:book) else {return nil}
        return .init(kind:.preferences,base:version,value:value)
    }
}

struct AlertPreferenceReview {
    let plan:AlertPlan
    let badge:Int?
    struct Route:Identifiable {
        let family:AlertFamily
        let mode:AlertDelivery
        let reason:String
        let example:AlertOccurrence?
        let delivery:Date?
        var id:String {family.id}
    }
    init?(_ settings:AlertPreferences,from revision:AlertPreferenceRevision,in book:Notebook,
          now:Date=Date(),zone:TimeZone = .current) {
        guard let change=revision.change(settings,in:book) else {return nil}
        var preview=book
        do {try preview.changeAlerts(change)} catch {return nil}
        guard preview.alerts.prefs==settings else {return nil}
        let result=AlertPlan(preview,now:now,local:zone)
        plan=result
        badge=settings.center && settings.badge && result.settings.permission.canSchedule &&
            result.settings.badge ? result.unread:nil
    }

    func route(_ family:AlertFamily,space:String?=nil)->Route {
        let prefs=plan.prefs
        let mode=prefs.mode(family,space)
        // Only show a real example from the selected scope. The first
        // future item takes precedence over a still-current inbox entry.
        let relevant=plan.events.filter{$0.family==family && (space==nil || $0.space==space) &&
            !$0.ended && !$0.archived && $0.expiry>plan.now}
        if let event=relevant.first(where:{$0.time>=plan.now}) ?? relevant.last,
           let explanation=plan.explanations[event.id] {
            let delivery=plan.batches.first{$0.members.contains(where:{$0.id==event.id})}?.time
            return Route(family:family,mode:prefs.mode(family,event.space),reason:explanation,example:event,delivery:delivery)
        }
        let hasOwnDevices=family == .wake || family == .brief || family == .focus
        let here=hasOwnDevices || prefs.devices.contains(plan.device)
        let alarm=family == .wake || (family == .focus && prefs.alarmTimer)
        let reason:String
        if let blocked=plan.restriction(family,space:space,here:here,alarm:alarm) {reason=blocked}
        else if family == .wake || family == .brief {reason="Uses the devices on each schedule"}
        else if family == .focus {reason="Follows the device controlling focus"}
        else if mode == .digest {reason="Held for the daily group"}
        else {reason="Available on this device"}
        return Route(family:family,mode:mode,reason:reason,example:nil,delivery:nil)
    }
}

struct ReviewAlertSettings:View {
    @Bindable var desk:Desk
    let revision:AlertPreferenceRevision
    let proposed:AlertPreferences
    let save:()->Void
    @Environment(\.dismiss) private var dismiss
    @State private var selected:String?
    private var projects:[Space] {desk.account?.spaces ?? []}
    private func label(_ key:String)->String {desk.book.region.label(key)}

    var body:some View {
        NavigationStack {
            Group {
                if !desk.locked,desk.stored,let review=AlertPreferenceReview(proposed,from:revision,in:desk.book) {
                    List {
                        device(review)
                        if !projects.isEmpty {
                            Section {
                                Picker("Project",selection:$selected) {
                                    Text("All projects").tag(nil as String?)
                                    ForEach(projects){space in Text(space.title).tag(Optional(space.id))}
                                }
                            }
                        }
                        Section {
                            ForEach(AlertFamily.allCases){family in
                                row(review.route(family,space:selected))
                            }
                        } header:{Text("Delivery by category")} footer:{
                            Text("Times are estimates for this device. See Device history for confirmed requests. A disconnected device may still have an earlier schedule.")
                        }
                        Section {
                            Button("Save preferences"){save()}
                                .disabled(desk.session?.expired==true)
                        } footer:{
                            Text(desk.account==nil ? "These settings stay on this device.":"Account settings sync. Permissions apply to this device only.")
                        }
                    }.privacySensitive()
                } else {
                    ContentUnavailableView("Review unavailable",systemImage:"bell.slash",
                        description:Text("Settings changed on another device. Reopen this page before saving."))
                }
            }
            .navigationTitle("Review settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {ToolbarItem(placement:.cancellationAction){Button("Back"){dismiss()}}}
            .onChange(of:projects.map(\.id)){if let selected,!projects.contains(where:{$0.id==selected}) {self.selected=nil}}
        }
    }

    private func device(_ review:AlertPreferenceReview)->some View {
        let status=review.plan.settings
        return Section {
            LabeledContent("Reminders",value:label(status.permission.label))
            LabeledContent("Alarms",value:label(status.alarmAccess.label))
            LabeledContent("Unread badge",value:review.badge.map(String.init) ?? label("Off"))
            if proposed.sound && (!status.sound || status.permission == .quiet) {
                Label("System settings limit reminder sounds.",systemImage:"speaker.slash").font(.footnote)
            }
            if !status.visual {
                Label("Some visual alerts are off in Settings.",systemImage:"eye.slash").font(.footnote)
            }
            if !proposed.privatePreview {
                Text("Previews can show the category. Private classes stay discreet.").font(.footnote)
            }
        } header:{Text("On this "+desk.label)} footer:{
            Text("Reviewing changes won’t ask for permission or schedule an alert.")
        }
    }

    private func row(_ route:AlertPreferenceReview.Route)->some View {
        VStack(alignment:.leading,spacing:5) {
            LabeledContent {
                Text(label(route.mode.label)).font(.callout)
            } label:{
                Label(label(route.family.title),systemImage:route.family.icon).font(.headline)
            }
            if let event=route.example {
                Text(event.title).font(.subheadline)
                if let project=projects.first(where:{$0.id==event.space}) {
                    Text(project.title).font(.caption).foregroundStyle(.secondary)
                }
                if event.ref.origin == .agenda || event.ref.origin == .deadline {
                    if event.ref.lead==0 {Text("At start").font(.footnote)}
                    else {Text("\(event.ref.lead) minutes before").font(.footnote)}
                }
            }
            if route.reason != route.mode.label {
                Text(label(route.reason)).font(.footnote).foregroundStyle(.secondary)
            }
            if let time=route.delivery,route.example?.time==time {
                Text(time.formatted(date:.abbreviated,time:.shortened)).font(.footnote)
            }
        }
        .padding(.vertical,4)
        .accessibilityElement(children:.combine)
        .accessibilityIdentifier("delivery.preview."+route.id)
    }
}
