import SwiftUI

struct LibraryView:View {
    @Bindable var desk:Desk
    let sidebar:Bool
    @State private var showAllSpaces=false
    @State private var studyExpanded=false
    @State private var filesExpanded=false

    private var signedIn:Bool {desk.account != nil}
    private var spaces:[Space] {
        // The default project has the same name as the complete library.
        // Its own notes remain available in Projects and the project filter.
        (desk.account?.spaces ?? []).filter {
            !$0.isDefaultNotes
        }.sorted {left,right in
            if left.details.pinned != right.details.pinned {return left.details.pinned}
            return left.title.localizedStandardCompare(right.title) == .orderedAscending
        }
    }

    private var brand:some View {
        HStack(spacing:8) {
            Image("CarryMark").resizable().frame(width:28,height:28)
            if sidebar {
                Text("Carry").font(.title3.weight(.semibold)).lineLimit(1)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
        }
        // The compact toolbar centers narrow items. Keep the slot wide
        // enough to align the mark with the icons in the inset list.
        .padding(.leading,sidebar ? 26:10)
        .frame(minWidth:sidebar ? nil:40,alignment:.leading)
        .fixedSize(horizontal:true,vertical:false)
        .environment(\.layoutDirection,.leftToRight)
        .accessibilityElement(children:.ignore)
        .accessibilityLabel("Carry")
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("carry.brand")
    }

    var body:some View {
        let library=Group {
            if sidebar {contents.listStyle(.sidebar)}
            else {contents.listStyle(.insetGrouped)}
        }
        Group {
            if #available(iOS 18.0,*) {
                library.navigationTitle("Carry").toolbar(removing:.title)
            } else {
                library.navigationTitle("")
            }
        }
        .scrollContentBackground(.hidden).background(Color.shelf)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            let heading=ToolbarItem(placement:.topBarLeading) {brand}
            if #available(iOS 26.0,*) {
                heading.sharedBackgroundVisibility(.hidden)
            } else {
                heading
            }
            if !sidebar {
                ToolbarItem(placement:.topBarTrailing) {
                    Button("New note",systemImage:"square.and.pencil") {desk.new()}.disabled(!desk.stored)
                }
            }
        }
    }

    private var contents:some View {
        List {
            Section {
                if sidebar {
                    destination("My Notes","note.text",active:desk.showLibrary && desk.landing == .notes && desk.notesBrowser.project==nil) {
                        desk.browseNotes()
                    }.accessibilityIdentifier("notes.home")
                    destination("Today","sun.max",active:desk.landing == .today){desk.landing = .today;desk.showLibrary=true}
                    Button("Review & alerts",systemImage:"tray"){
                        if signedIn {desk.inbox()} else {desk.panel = .localReview}
                    }.badge(desk.reviewCount)
                }
                if signedIn {
                    Button("Search workspace",systemImage:"magnifyingglass"){desk.panel = .search}
                    if !desk.places.isEmpty {Button("Saved places",systemImage:"bookmark"){desk.panel = .places}}
                } else {
                    Button("Find on this device",systemImage:"magnifyingglass") {desk.panel = .search}
                        .accessibilityIdentifier("device-search.show")
                }
            }
            if !sidebar && (!desk.message.isEmpty || !desk.stored) {Section {Notice(desk:desk)}}
            if signedIn {projects}
            Section("Plan") {
                Button("Calendar",systemImage:"calendar"){desk.panel = .calendar}
                Button("Focus",systemImage:"timer"){desk.showFocus()}
                if desk.schedule != nil {Button("Work sessions",systemImage:"calendar.badge.clock"){desk.sessions()}}
                Button("Notifications",systemImage:"bell"){desk.showAlerts()}
            }
            Section("Tools") {
                if signedIn {
                    DisclosureGroup(isExpanded:$studyExpanded) {
                        study
                    } label:{Label("Study tools",systemImage:"graduationcap")}
                    DisclosureGroup(isExpanded:$filesExpanded) {
                        files
                    } label:{Label("Files & sharing",systemImage:"folder.badge.person.crop")}
                } else {
                    Button("Files, camera & voice",systemImage:"waveform.badge.plus"){desk.panel = .intake}
                }
                WindowMenu(desk:desk)
            }
            Section("Settings") {
                if signedIn {
                    Button {desk.panel = .account} label:{
                        Label("Account & devices",systemImage:"person.crop.circle")
                    }.accessibilityLabel("Account & devices").accessibilityIdentifier("Account & devices")
                    SyncLink(desk:desk)
                } else if !sidebar {
                    Button("Sign in",systemImage:"person.crop.circle"){desk.signIn()}
                }
                Button("This device",systemImage:"gearshape"){desk.panel = .deviceSettings}
            }
        }
        .environment(\.defaultMinListRowHeight,44)
        .refreshable {await desk.refresh()}
    }

    private func destination(_ title:LocalizedStringKey,_ symbol:String,active:Bool,action:@escaping ()->Void)->some View {
        Button(action:action) {Label(title,systemImage:symbol)}
            .font(.body.weight(active ? .semibold:.regular))
            .accessibilityAddTraits(active ? .isSelected:[])
            .foregroundStyle(active ? Color.pine:Color.primary)
            .listRowBackground(active ? selection:nil)
    }

    private var selection:some View {
        RoundedRectangle(cornerRadius:12,style:.continuous).fill(Color.pine.opacity(0.12))
    }

    private var projects:some View {
        let ordered=spaces
        return projectLinks(ordered)
    }

    private func projectLinks(_ ordered:[Space])->some View {
        Section("Spaces") {
            ForEach(ordered.prefix(showAllSpaces ? ordered.count:4)){space in
                Button {desk.browseNotes(in:space)} label:{
                    Label(space.display(in:desk.account?.spaces ?? []),systemImage:space.details.pinned ? "pin.fill":"folder")
                        .lineLimit(2)
                }
                .accessibilityIdentifier("Browse project "+space.id)
                .accessibilityAddTraits(desk.libraryProject?.id==space.id ? .isSelected:[])
                .listRowBackground(desk.libraryProject?.id==space.id ? selection:nil)
                .contextMenu {
                    if desk.book.location(in:space.id) != nil {
                        Button("Resume last note",systemImage:"bookmark"){desk.resumeProject(space)}
                            .disabled(!desk.stored)
                    }
                    Button("New note",systemImage:"square.and.pencil"){desk.new(in:space)}.disabled(!desk.stored)
                }
            }
            if ordered.count>4 {
                Button(showAllSpaces ? "Show fewer spaces":"Show all spaces",systemImage:showAllSpaces ? "chevron.up":"chevron.down") {
                    showAllSpaces.toggle()
                }.font(.subheadline)
            }
            Button("Projects",systemImage:"folder"){desk.panel = .projects}
            Button("New space",systemImage:"folder.badge.plus"){desk.panel = .space}
        }
    }

    @ViewBuilder private var study:some View {
        Button("Ask Carry",systemImage:"bubble.left.and.text.bubble.right"){desk.showAsk()}
        Button("Practice",systemImage:"rectangle.stack"){desk.showPractice()}
        Button("Voice answers",systemImage:"waveform"){desk.showVoice()}
        Button("Spare Five",systemImage:"hourglass"){desk.panel = .spare}
        Button("Lost Here",systemImage:"bookmark.circle"){desk.showLecture()}
        Button("Project memory",systemImage:"books.vertical"){desk.showMemory()}
        Button("Office hours",systemImage:"person.2.wave.2"){desk.showOffice()}
        Button("Switchbook",systemImage:"tablecells"){desk.openTools(space:nil)}
        Button("Paper Twin",systemImage:"printer"){desk.openPaper()}
    }
    @ViewBuilder private var files:some View {
        Button("Files, camera & voice",systemImage:"waveform.badge.plus"){desk.panel = .intake}
        Button("Quick capture",systemImage:"tray.and.arrow.down"){desk.panel = .clips}
            .badge(desk.visibleClips.count+desk.book.clips.count)
        Button("Import & export",systemImage:"arrow.left.arrow.right"){desk.panel = .portable}
        Button("Sharing",systemImage:"person.2"){desk.panel = .sharing}
            .badge(desk.account?.library?.pendingInvitations ?? 0)
        Button("Last Bar",systemImage:"arrow.down.circle"){desk.packSelection=nil;desk.panel = .lastBar}
        Button("Archive & Trash",systemImage:"archivebox"){desk.panel = .archive}
    }
}
