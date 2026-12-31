import SwiftUI

struct PracticeSessionDetails:View {
    @Bindable var desk:Desk
    let session:PracticeSession
    var body:some View {
        let rows=session.report(in:desk.book)
        let synced=rows.filter{$0.status.accepted}.count
        let waiting=rows.filter{$0.status == .saved}.count
        let needs=rows.filter{[.changed,.missing,.attention,.compare].contains($0.status)}.count
        DisclosureGroup {
            if waiting>0 {LabeledContent("Waiting for sync",value:waiting.formatted())}
            if needs>0 {LabeledContent("Review needed",value:needs.formatted())}
            ForEach(rows){row in
                if let card=row.card {
                    Button {
                        guard desk.book.card(card.id)==card else {return}
                        desk.practiceSelection=card.id
                    } label:{
                        VStack(alignment:.leading,spacing:3) {
                            Text(row.number.formatted()+" · "+card.name)
                            if let project=desk.account?.spaces.first(where:{$0.id==card.space}) {
                                Text(project.display(in:desk.account?.spaces ?? [])).font(.caption).foregroundStyle(.secondary)
                            }
                            Text(row.status.title).font(.footnote)
                        }
                    }
                    .disabled(desk.practiceSelection==card.id)
                } else {Text(row.number.formatted()+" · "+row.status.title)}
            }
        } label:{
            LabeledContent("Synced answers",value:synced.formatted()+" / "+rows.count.formatted())
        }
        .accessibilityIdentifier("practice.session.details")
    }
}
