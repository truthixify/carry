import SwiftUI

struct RemovalPanel:View {
    @Bindable var desk:Desk
    let info:AccountDetails
    @State private var review:RemovalReview?
    @State private var working:Task<Void,Never>?
    @State private var deleting=false
    @State private var include=false
    @State private var issue=""
    @Environment(\.dismiss) private var dismiss
    private var current:Bool {!desk.locked && desk.account?.owner==info.owner && desk.account?.device==info.device}
    private var details:AccountDetails {review?.details ?? info}

    var body:some View {
        Form {
            if current {
                Section {
                    Text(details.profile.displayName).font(.headline)
                    Text("This permanently deletes your Carry account and the projects you own. All devices lose access. You can’t undo this.")
                    if review==nil,info.available != nil {
                        NavigationLink {PersonalExport(desk:desk,info:info)} label:{
                            Label("Download my data",systemImage:"square.and.arrow.down")
                        }
                    }
                }
                impact
                timeline
                Section {
                    if !issue.isEmpty {Text(issue).foregroundStyle(.red).accessibilityIdentifier("removal.issue")}
                    controls
                }
            } else {Text("Personal data is locked.")}
        }
        .navigationTitle(desk.book.region.label("Delete account")).navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(working != nil)
        .navigationBarBackButtonHidden(working != nil)
        .onDisappear {
            if !deleting {working?.cancel()}
            if let verification=review {
                review=nil
                Task {await desk.cancelRemoval(verification)}
            }
        }
    }

    @ViewBuilder private var impact:some View {
        let usage=details.usage
        Section("What will be removed") {
            LabeledContent("Owned projects",value:usage.projects.formatted())
            LabeledContent("Notes",value:usage.notes.formatted())
            LabeledContent("Saved revisions",value:usage.versions.formatted())
            LabeledContent("Original files",value:usage.files.formatted())
            LabeledContent("Recordings",value:usage.clips.formatted())
            if usage.connections>0 {LabeledContent("Connections",value:usage.connections.formatted())}
            if usage.pending>0 {LabeledContent("Waiting or running",value:usage.pending.formatted())}
            if usage.reviews>0 {LabeledContent("Reviews",value:usage.reviews.formatted())}
            if !desk.book.drafts.isEmpty || !desk.book.activeChanges.isEmpty {
                Label("This device has unsent work. Save it and download a copy before continuing.",systemImage:"exclamationmark.triangle")
                    .accessibilityIdentifier("removal.unsent")
            }
            Text("Saved and unsent workspace drafts, recordings, transcripts, learned information, reminders, exports and pending work will be removed. Drafts you made before sign-in stay here.")
        }
        Section("Sharing") {
            if usage.shared>0 {LabeledContent("Shared access and invitations",value:usage.shared.formatted())}
            if usage.guest>0 {LabeledContent("Shared with you",value:usage.guest.formatted())}
            Text("People lose access to your projects and shared links. Projects owned by others stay with them. Finish any ownership transfers before continuing.")
        }
    }
    private var timeline:some View {
        Section("When it happens") {
            Text("Your workspace closes immediately. We aim to check the sign-in provider within 24 hours, remote storage and search within 7 days, and backups within 30 days.")
            Text("Keep your reference to check progress for 90 days. Any delays appear in the receipt. A disconnected device may retain a copy until it reconnects.")
            Text("Files you exported, copies other people kept and originals in connected services stay under their control.")
        }
    }
    @ViewBuilder private var controls:some View {
        if working != nil {
            if deleting {ProgressView("Deleting account…")}
            else {ProgressView("Checking your account…")}
        } else if let review {
            Toggle("Delete all projects I own, including shared projects",isOn:$include)
                .accessibilityIdentifier("removal.projects")
            TimelineView(.periodic(from:.now,by:10)) { now in
                if now.date>=review.expires {
                    Text("Verification expired. Verify again before deleting.")
                    Button("Verify again"){start(over:review)}
                } else {
                    Button("Permanently delete account",role:.destructive){confirm(review)}
                        .disabled(!include || desk.busy || !desk.stored)
                        .accessibilityIdentifier("removal.confirm")
                }
            }
            Button("Cancel",role:.cancel){dismiss()}.accessibilityIdentifier("removal.cancel")
        } else {
            Text("Sign in to the same account to review the latest totals. Nothing will be deleted until you confirm.")
            Button("Verify account"){start()}.disabled(desk.busy || !desk.stored)
                .accessibilityIdentifier("removal.verify")
        }
    }
    private func start(over old:RemovalReview?=nil) {
        guard working==nil,current else {return}
        review=nil;include=false;issue=""
        working=Task {
            defer {working=nil}
            if let old {await desk.cancelRemoval(old)}
            do {
                let result=try await desk.beginRemoval()
                guard current,!Task.isCancelled else {await desk.cancelRemoval(result);return}
                review=result
            } catch {if !Task.isCancelled {issue=error.localizedDescription}}
        }
    }
    private func confirm(_ approved:RemovalReview) {
        guard working==nil,current,include,review?.reference==approved.reference else {return}
        deleting=true;review=nil;issue=""
        working=Task {
            defer {working=nil;deleting=false;include=false}
            do {_=try await desk.deleteReviewedAccount(approved,includingOwnedProjects:include)}
            catch {if current {issue=error.localizedDescription}}
        }
    }
}

struct RemovalProgress:View {
    @Bindable var desk:Desk
    @Environment(\.dismiss) private var dismiss
    @State private var checking=false
    @State private var issue:[String:String]=[:]

    var body:some View {
        NavigationStack {
            List {
                ForEach(desk.removalTickets.reversed()) { ticket in
                    Section {
                        if let reference=ticket.reference {
                            Text("Keep this reference private. It can show your deletion status for 90 days.")
                            Text(verbatim:reference)
                                .privacySensitive().accessibilityIdentifier("removal.privateReference")
                                .font(.callout.monospaced()).textSelection(.enabled).environment(\.layoutDirection,.leftToRight)
                        }
                        if let receipt=ticket.receipt {
                            if ticket.cleared {Label("Workspace cleared on this device",systemImage:"checkmark.circle")}
                            else {Text("The workspace is closed. Device cleanup is still pending.")}
                            DeletionStatusRows(receipt:receipt)
                        } else {
                            Text("Waiting for confirmation. If no deletion is recorded, sign back in to review your account.")
                        }
                        if let message=issue[ticket.id] {Text(message)}
                        Button("Check deletion status",systemImage:"arrow.clockwise") {check(ticket)}
                            .disabled(checking).accessibilityIdentifier("removal.refresh")
                    }
                }
            }
            .navigationTitle("Deletion status").navigationBarTitleDisplayMode(.inline)
            .toolbar {ToolbarItem(placement:.confirmationAction){Button("Done"){dismiss()}}}
        }
    }

    private func check(_ ticket:RemovalTicket) {
        guard !checking else {return}
        checking=true;issue[ticket.id]=nil
        Task {
            defer {checking=false}
            do {_=try await desk.checkRemoval(ticket)}
            catch CarryIssue.service("unknown",_) {issue[ticket.id]="No completed deletion was found. Check again before making a new request."}
            catch {issue[ticket.id]=error.localizedDescription}
        }
    }
}
