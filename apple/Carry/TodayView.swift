import SwiftUI

struct ReachableNavigation:ViewModifier {
    @Bindable var desk:Desk
    @State private var typing=false
    @Environment(\.dynamicTypeSize) private var size

    func body(content:Content)->some View {
        // The navigation bar and the editor need separate layout space.
        // An inset outside NavigationStack can cover the editor’s save action.
        VStack(spacing:0) {
            content.frame(maxWidth:.infinity,maxHeight:.infinity)
            if !typing {
                VStack(spacing:0) {
                    Divider()
                    HStack(alignment:.top,spacing:0) {
                        item("My Notes","note.text",active:desk.showLibrary && desk.landing == .notes) {
                            desk.browseNotes()
                        }
                        item("Today","sun.max",active:desk.showLibrary && desk.landing == .today) {
                            desk.landing = .today;desk.showLibrary=true
                        }
                        item("Spaces","rectangle.stack",active:desk.showLibrary && desk.landing == .spaces) {
                            desk.landing = .spaces;desk.showLibrary=true
                        }
                        item("Capture","plus.circle.fill") {
                            desk.panel=desk.account==nil ? .intake:.clips
                        }
                        item("Review","tray",count:desk.reviewCount) {
                            if desk.account==nil {desk.panel = .localReview} else {desk.inbox()}
                        }
                    }.padding(.vertical,4).padding(.horizontal,5)
                }.background(.regularMaterial)
            }
        }
            .onReceive(NotificationCenter.default.publisher(for:UIResponder.keyboardWillShowNotification)) {_ in typing=true}
            .onReceive(NotificationCenter.default.publisher(for:UIResponder.keyboardWillHideNotification)) {_ in typing=false}
            .onChange(of:desk.panel) {if desk.panel==nil {typing=false}}
    }

    private func item(_ title:String,_ symbol:String,active:Bool=false,count:Int=0,action:@escaping ()->Void)->some View {
        Button(action:action) {
            VStack(spacing:4) {
                Image(systemName:symbol).font(.title3.weight(.medium))
                    .overlay(alignment:.topTrailing) {
                        if count>0 { Circle().fill(Color.orange).frame(width:8,height:8).offset(x:6,y:-1) }
                    }
                if !size.isAccessibilitySize {
                    Text(LocalizedStringKey(title)).font(.caption.weight(active ? .bold:.medium))
                        .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.9)
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .foregroundStyle(active || title=="Capture" ? Color.pine:Color.primary)
            .frame(maxWidth:.infinity,minHeight:48)
            .background(active ? Color.pine.opacity(0.1):Color.clear,in:RoundedRectangle(cornerRadius:14))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
        .accessibilityLabel(Text(LocalizedStringKey(title=="Review" ? "Review and alerts":title)))
        .accessibilityValue(count>0 ? desk.book.region.pending(count):"")
        .accessibilityIdentifier(title=="My Notes" ? "notes.home":desk.book.region.label(title=="Review" ? "Review and alerts":title))
        .accessibilityAddTraits(active ? .isSelected:[])
    }
}

struct TodayView:View {
    @Bindable var desk:Desk
    @Environment(\.dynamicTypeSize) private var size
    private var space:Space? {desk.space ?? desk.account?.spaces.first}
    private var tasks:[ProjectTask] {
        let scheduled=Set(desk.book.events.filter{$0.removed != true}.map(\.id))
        return (space?.organization?.tasks ?? []).filter{!$0.done && !scheduled.contains($0.id)}.sorted{($0.due ?? "~")<($1.due ?? "~")}
    }
    private var snippet:String {
        let text=desk.book.text
        let range=desk.book.selection.range(in:text)
        let offset=min(range.location,text.utf16.count)
        guard !text.isEmpty,let index=String.Index(utf16Offset:offset,in:text).samePosition(in:text) else {return ""}
        let start=text[..<index].lastIndex(of:"\n").map{text.index(after:$0)} ?? text.startIndex
        return String(text[start...].prefix(160)).trimmingCharacters(in:.whitespacesAndNewlines)
    }
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:22) {
                Notice(desk:desk)
                if desk.pendingRoute != nil {
                    if desk.account==nil {Text("Sign in to open this link.")}
                    else {Button("Check link again"){Task{await desk.followRoute()}}}
                    Button("Dismiss link") {desk.clearRoute()}
                }
                VStack(alignment:.leading,spacing:8) {
                    Text(Date.now.formatted(.dateTime.weekday(.wide).month(.wide).day())).font(.subheadline.weight(.medium)).foregroundStyle(Color.pine)
                    Text(space?.display(in:desk.account?.spaces ?? []) ?? "On this device")
                        .font(.system(.largeTitle,design:.serif,weight:.semibold))
                }
                if desk.book.selected != nil && desk.book.canEdit && !desk.isEmpty {
                    Button {desk.showLibrary=false} label:{
                        VStack(alignment:.leading,spacing:10) {
                            Label("Continue",systemImage:"bookmark").font(.caption.weight(.bold)).foregroundStyle(Color.pine)
                            Text(desk.book.title.noteTitle).font(.system(.title2,design:.serif,weight:.medium))
                            if !snippet.isEmpty {Text(snippet).foregroundStyle(.secondary).lineLimit(3)}
                            else if let page=desk.book.visiblePages.first {
                                Label(page.title,systemImage:"pencil.tip").foregroundStyle(.secondary)
                            }
                            Divider()
                            HStack { Text(desk.status).font(.footnote).foregroundStyle(.secondary);Spacer();Image(systemName:"arrow.right") }
                        }.padding(18).frame(maxWidth:.infinity,alignment:.leading)
                            .background(Color.paper,in:RoundedRectangle(cornerRadius:18))
                    }.buttonStyle(.plain).accessibilityIdentifier("Continue note")
                }
                let actions=size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading)):AnyLayout(HStackLayout())
                actions {
                    Button {desk.new(in:space)} label:{Label("Write a note",systemImage:"square.and.pencil").frame(maxWidth:.infinity)}
                        .buttonStyle(.borderedProminent).disabled(!desk.stored)
                    Button {desk.panel = .intake} label:{Label("Open a file",systemImage:"doc").frame(maxWidth:.infinity)}
                        .buttonStyle(.bordered)
                }.controlSize(.large)
                NextAlertLink(desk:desk)
                TodayCalendar(desk:desk)
                if let timer=desk.book.timer {FocusStrip(desk:desk,timer:timer).accessibilityHidden(desk.panel != nil)}
                if desk.account != nil {
                    SyncLink(desk:desk)
                    Button {desk.packSelection=nil;desk.panel = .lastBar} label:{
                        Label("Last Bar · Prepare for offline study",systemImage:"arrow.down.circle")
                    }
                    ShortWorkLink(desk:desk)
                    Button("Ask Carry",systemImage:"bubble.left.and.text.bubble.right"){desk.showAsk(space:space?.id)}
                    HStack(spacing:20) {
                        Button("Lost Here",systemImage:"bookmark.circle"){desk.showLecture()}
                        Menu("Study tools",systemImage:"books.vertical"){
                            Button("Switchbook",systemImage:"tablecells"){desk.openTools(space:space?.id)}
                            Button("Paper Twin",systemImage:"printer"){desk.openPaper(space?.id)}
                            Button("Office hours",systemImage:"person.2.wave.2"){desk.showOffice(space:space?.id)}
                            Button("Practice",systemImage:"rectangle.stack"){desk.showPractice()}
                            Button("Voice answers",systemImage:"waveform"){desk.showVoice()}
                            Button("Project memory",systemImage:"books.vertical"){desk.showMemory(space:space?.id)}
                        }
                    }
                }
                if let space {
                    if !tasks.isEmpty {
                        Text("Up next").font(.headline)
                        ForEach(tasks.prefix(3)) {task in
                            HStack(alignment:.firstTextBaseline,spacing:12) {
                                Button {
                                    Task {
                                        var item=task
                                        item.done=true
                                        _=await desk.organize(space.id,["kind":.string("task"),"task":.object(item.fields)])
                                    }
                                } label:{Image(systemName:"circle").frame(width:40,height:44)}
                                    .accessibilityLabel("Complete "+task.title).disabled(desk.busy)
                                Button {
                                    if let note=task.note,desk.book.note(note)?.space==space.id {desk.select(note)}
                                    else {desk.panel = .projects}
                                } label:{
                                    VStack(alignment:.leading) {
                                        Text(task.title).font(.body)
                                        if let due=task.due {Text(due).font(.footnote).foregroundStyle(.secondary)}
                                    }.frame(maxWidth:.infinity,alignment:.leading)
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                    if let place=desk.places.first(where:{$0.space==space.id}),let next=place.position?.next,!next.isEmpty {
                        Button {desk.panel = .places} label:{Label(next,systemImage:"bookmark.circle")}
                    }
                    if let plan=desk.schedule?.pending.first(where:{$0.space==space.id}) {
                        Button {desk.sessions(job:plan.id)} label:{SessionRow(desk:desk,job:plan)}
                            .accessibilityIdentifier("Session "+plan.outcome)
                    }
                    if let next=desk.decisions.first(where:{$0.space==space.id && $0.today}) {
                        Button {desk.inbox(next.id)} label:{DecisionRow(item:next)}
                    }
                }
                VStack(alignment:.leading,spacing:0) {
                    if desk.account != nil {
                        row("Search workspace","magnifyingglass",.search)
                        row("New space","folder.badge.plus",.space)
                        if desk.space != nil {row("Files & sources","paperclip",.sources)}
                        if desk.schedule != nil {row("Work sessions","clock",.sessions)}
                    }
                    row(desk.account==nil ? "Sign in":"Account & devices","person.crop.circle",.account)
                    row("This device","gearshape",.deviceSettings)
                }
            }.padding(20).frame(maxWidth:700,alignment:.leading).frame(maxWidth:.infinity)
        }.background(Color.shelf.ignoresSafeArea())
        .navigationTitle("Today").navigationBarTitleDisplayMode(.inline)
        .toolbar {Button("New note",systemImage:"square.and.pencil"){desk.new()}.disabled(!desk.stored)}
        .refreshable {await desk.refresh()}
    }
    private func row(_ title:String,_ symbol:String,_ panel:Panel)->some View {
        Button {
            if panel == .account && desk.session==nil {desk.signIn()}
            else if panel == .sessions {desk.sessions()}
            else {desk.panel=panel}
        } label:{
            HStack(spacing:14) {
                Image(systemName:symbol).foregroundStyle(Color.pine).frame(width:24)
                Text(title).frame(maxWidth:.infinity,alignment:.leading)
                Image(systemName:"chevron.right").font(.footnote.weight(.medium)).foregroundStyle(.secondary)
            }.padding(.vertical,12).frame(minHeight:50).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
