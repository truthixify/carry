import SwiftUI

struct MemoryControls:View {
    @Bindable var desk:Desk
    let space:Space
    let working:Bool
    @Binding var context:SessionContext?
    let now:Date
    let action:(String,SectionBlock)->Void
    @State private var minutes=20
    @State private var words=""
    @State private var length=7
    private var catalog:MemoryCatalog? {desk.book.memory}
    private var preferred:MemoryPreference? {catalog?.preference(space.id)}
    private var excluded:Bool {catalog?.excluded.contains(space.id)==true}
    private var records:[StudyDuration] {
        guard desk.book.learns(space.id) else {return []}
        return (desk.book.agenda.observations ?? []).filter{value in
            value.space==space.id && desk.book.events.contains{$0.id==value.entry && $0.space==space.id && $0.removed != true && $0.segments.first?.value.private==false}
        }.sorted{$0.at>$1.at}
    }
    var body:some View {
        Section {
            Toggle("Exclude this project",isOn:Binding(get:{excluded},set:{value in
                context=nil
                action("exclude",["space":.string(space.id),"excluded":.bool(value)])
            })).disabled(catalog==nil)
            Toggle("Pause learning everywhere",isOn:Binding(get:{catalog?.paused==true},set:{value in
                action("pause",["paused":.bool(value)])
            })).disabled(catalog==nil)
        } header:{Text("Privacy")} footer:{
            Text("Excluding stops memory lookup and removes related entries from future searches. Pausing stops learning and related queries. Both clear affected learned lengths here. Your notes and chosen preferences remain.")
        }
        if !excluded {
            Section {
                if let preferred {
                    Text("Your preference · \(preferred.minutes) minutes")
                    Text("Set "+preferred.at.asDate.formatted()).font(.footnote)
                }
                Stepper("Study blocks · \(minutes) min",value:$minutes,in:5...180)
                Button(preferred==nil ? "Set my preference":"Update my preference"){prefer(minutes)}
                    .disabled(working || preferred?.minutes==minutes)
                if preferred != nil {
                    Button("Clear preference",role:.destructive) {
                        action("prefer",["space":.string(space.id),"minutes":.null])
                    }.disabled(working)
                }
            } header:{Text("Your planning preference")} footer:{Text("Day planning will try \(minutes)-minute flexible study blocks in this project. You still review the times. Fixed appointments stay as scheduled.")}
            .onAppear {minutes=preferred?.minutes ?? 20}
            .onChange(of:preferred){_,next in if let next {minutes=next.minutes}}
            if catalog?.paused != true {inference}
            temporary
        }
    }
    @ViewBuilder private var inference:some View {
        Section {
            Toggle("Learn from focus lengths on this device",isOn:Binding(get:{desk.book.dayPreferences.learn},set:{active in
                _=desk.changeAgenda{book in
                    var updated=book.dayPreferences
                    updated.learn=active
                    if !active {book.agenda.observations=nil}
                    book.agenda.preferences=updated
                }
            }))
            if !records.isEmpty {
                let ids=records.map(\.entry).reduce(into:[String]()){prior,id in if !prior.contains(id) {prior.append(id)}}
                ForEach(ids,id:\.self){id in
                    let support=records.filter{$0.entry==id}
                    if let recent=support.first,let event=desk.book.events.first(where:{$0.id==id})?.segments.first?.value {
                        DisclosureGroup(event.title+" · \(recent.minutes) min") {
                            Text("Estimate from the latest completed session. It may not fit the next one.").font(.callout)
                            ForEach(Array(support.enumerated()),id:\.offset){_,v in
                                Text("\(v.minutes) minutes · "+v.at.formatted()).font(.footnote)
                            }
                            if (5...180).contains(recent.minutes) {
                                Button("Use \(recent.minutes) min as my study preference"){prefer(recent.minutes)}.disabled(working)
                            }
                            Button("Adjust in preference editor"){minutes=min(180,max(5,recent.minutes))}
                            Button("Forget these lengths",role:.destructive) {
                                _=desk.changeAgenda{book in book.agenda.observations?.removeAll{$0.space==space.id && $0.entry==id}}
                            }
                        }
                    }
                }
            } else {Text("No learned lengths in this project.").font(.footnote)}
        } header:{Text("Inferred patterns")} footer:{
            Text("With permission, Carry keeps up to 100 recent durations here. A chosen study preference takes priority. Turning learning off clears all learned lengths here.")
        }
    }
    @ViewBuilder private var temporary:some View {
        Section {
            if let context,context.active(desk.book.owner,space.id,at:now) {
                Text(context.task)
                Text("Until "+context.expires.formatted(date:.omitted,time:.shortened))
                Button("End this session"){self.context=nil}
            } else {
                TextField("What are you looking for?",text:$words,axis:.vertical)
                Stepper("For \(length) min",value:$length,in:1...60)
                Button("Use in Find for this session") {
                    context=SessionContext(owner:desk.book.owner,space:space.id,task:words,minutes:length,now:now)
                    words=""
                }.disabled(words.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || words.utf16.count>240)
            }
        } header:{Text("Temporary context")} footer:{Text("Kept in this view until the timer ends or you leave. Nothing is saved to the project.")}
    }
    private func prefer(_ value:Int) {
        action("prefer",["space":.string(space.id),"minutes":.int(value)])
    }
}
