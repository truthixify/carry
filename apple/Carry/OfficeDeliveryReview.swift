import SwiftUI

struct OfficeDeliveryReview:View {
    @Bindable var screen:OfficeScreen
    let review:OfficeDelivery
    var completed:(OfficeGroup)->Void
    @State private var submitting=false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase

    var body:some View {
        NavigationStack {
            Form {
                if submitting {
                    ProgressView("Confirming the change…")
                } else {
                    TimelineView(.periodic(from:.now,by:1)){_ in
                        if phase == .active,screen.reviewReply(review.group,selected:review.recipients)==review {
                            content
                        } else {
                            Label("The reply or recipients changed. Review this group again.",systemImage:"exclamationmark.triangle")
                        }
                    }
                }
            }
            .navigationTitle("Review private replies")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button("Cancel"){dismiss()}.disabled(submitting)
                }
            }
        }
        .interactiveDismissDisabled(submitting)
    }

    private var content:some View {
        VStack(alignment:.leading,spacing:14) {
            Text(review.title).font(.headline)
            LabeledContent("Published edition",value:review.edition.formatted())
            LabeledContent("Visitors",value:review.people.formatted())
            LabeledContent("Questions awaiting reply",value:review.targets.count.formatted())
            if review.delivered>0 {
                LabeledContent("Already delivered",value:review.delivered.formatted())
                Text("Only the remaining questions will receive a reply.").font(.callout)
            }
            Divider()
            Text("Reply").font(.headline)
            Text(review.answer).textSelection(.enabled)
            if let fact=review.source {
                Label(fact.source,systemImage:"text.quote").font(.subheadline)
                Text(fact.statement).font(.callout).foregroundStyle(.secondary)
            } else {Label("Owner decision",systemImage:"person")}
            Divider()
            Text("Recipients").font(.headline)
            ForEach(review.targets){q in
                VStack(alignment:.leading,spacing:5) {
                    Text(q.label).font(.subheadline.bold())
                    Text(q.question)
                    LabeledContent("Expires",value:q.expires.asDate.formatted()).font(.caption).foregroundStyle(.secondary)
                }
            }
            Divider()
            if review.kind=="approve" {
                Text("Approval saves this reply and recipient list. Sending is a separate step.")
            } else {
                Text("Each visitor receives a private reply in Carry. Other questions and recipients stay private.")
            }
            Button(action:confirm){
                if review.kind=="approve" {Text("Approve this reply")}
                else if review.state=="partial" {Text("Retry undelivered replies")}
                else {Text("Send approved replies")}
            }.buttonStyle(.borderedProminent).disabled(screen.checking || screen.working)
        }.padding(.vertical,6)
    }

    private func confirm() {
        guard !submitting,phase == .active else {return}
        submitting=true
        Task {
            let ok=await screen.confirmReply(review)
            if ok,let group=screen.studio?.groups?.first(where:{$0.id==review.group}) {completed(group)}
            submitting=false;dismiss()
        }
    }
}
