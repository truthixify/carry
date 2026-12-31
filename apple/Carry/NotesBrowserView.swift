import SwiftUI

struct NotesBrowserView:View {
    @Bindable var desk:Desk
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.scenePhase) private var phase
    @FocusState private var searching:Bool
    @State private var library:NoteLibrary?
    @State private var failed=false
    @State private var expired=false

    private var browser:NotesBrowser {desk.notesBrowser}
    private var project:Space? {desk.libraryProject}
    private var gallery:Bool {browser.layout == .gallery && !size.isAccessibilitySize}
    private var deadline:Int64? {[desk.session?.expiresAt,desk.account?.offlineUntil].compactMap{$0}.min()}
    private var allowed:Bool {
        !desk.locked && !expired && desk.session?.expired != true &&
        desk.session?.owner==desk.account?.owner && (desk.account==nil || (desk.account?.offlineUntil ?? 0)>Date().alertMS)
    }
    private var stamp:DeviceSearch.Stamp? {
        allowed && desk.showLibrary && phase == .active ? DeviceSearch.Stamp(desk.book):nil
    }
    private var title:String {
        project?.display(in:desk.account?.spaces ?? []) ?? desk.book.region.label("My Notes")
    }
    var body:some View {
        VStack(spacing:0) {
            if !desk.stored || !desk.message.isEmpty {Notice(desk:desk).padding(.horizontal,18)}
            if !allowed || failed {
                ContentUnavailableView {
                    Label("Notes unavailable",systemImage:"arrow.clockwise")
                } description: {
                    Text("Refresh to check access to this workspace. Your local drafts are still on this device.")
                } actions: {
                    if desk.session != nil {
                        Button("Refresh workspace") {Task{await desk.refresh()}}.disabled(desk.busy)
                    }
                }
            } else if browser.project != nil && project==nil {
                ContentUnavailableView {
                    Label("Project unavailable",systemImage:"folder.badge.questionmark")
                } actions: {Button("Show all notes"){desk.browseNotes()}}
            } else if let library,library.stamp==DeviceSearch.Stamp(desk.book) {
                results(library)
            } else {ProgressView().frame(maxWidth:.infinity,maxHeight:.infinity)}
        }
        .background(Color.paper.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItemGroup(placement:.topBarTrailing) {
                if desk.session==nil,desk.showLibrary {
                    Button("Sign in"){desk.signIn()}.disabled(desk.busy || !desk.stored)
                }
                if !size.isAccessibilitySize {
                    Button(gallery ? "List view":"Gallery view",systemImage:gallery ? "list.bullet":"square.grid.2x2") {
                        desk.notesBrowser.layout = gallery ? .list:.gallery
                    }.accessibilityIdentifier("notes.layout")
                }
                if let library,library.projects.count>1,project==nil,library.stamp==stamp {
                    Menu("New note",systemImage:"square.and.pencil") {
                        Section("New note in") {
                            ForEach(library.projects){space in
                                Button(space.display(in:library.projects)){desk.new(in:space)}
                            }
                        }
                    }.disabled(!desk.stored)
                } else {
                    Button("New note",systemImage:"square.and.pencil") {desk.new(in:project)}
                        .disabled(!desk.stored || (browser.project != nil && project==nil))
                }
            }
        }
        .task(id:stamp) {await load()}
        .task(id:deadline) {
            expired=false
            guard let deadline else {return}
            let seconds=deadline.asDate.timeIntervalSinceNow
            if seconds>0 {do {try await Task.sleep(for:.seconds(seconds))} catch {return}}
            guard !Task.isCancelled else {return}
            expired=true
            library=nil
        }
    }

    private func load() async {
        guard let key=stamp else {
            if !allowed {library=nil}
            return
        }
        guard library?.stamp != key else {return}
        failed=false
        let book=desk.book
        let task=Task.detached(priority:.userInitiated){try NoteLibrary(book)}
        do {
            let index=try await withTaskCancellationHandler {try await task.value} onCancel:{task.cancel()}
            guard !Task.isCancelled,key==stamp else {return}
            library=index
        } catch {
            guard !Task.isCancelled,key==stamp else {return}
            library=nil
            failed=true
        }
    }

    private var options:some View {
        Menu {
            Picker("Sort by",selection:$desk.notesBrowser.order) {
                Label("Date edited",systemImage:"clock").tag(NotesBrowser.Order.modified)
                Label("Title",systemImage:"textformat").tag(NotesBrowser.Order.title)
            }
            Picker("Show",selection:$desk.notesBrowser.filter) {
                Label("All notes",systemImage:"note.text").tag(NotesBrowser.Filter.everything)
                if desk.account != nil {
                    Label("Pinned",systemImage:"pin").tag(NotesBrowser.Filter.pinned)
                    Label("Local drafts",systemImage:"internaldrive").tag(NotesBrowser.Filter.drafts)
                }
                Label("Handwriting",systemImage:"pencil.tip").tag(NotesBrowser.Filter.handwriting)
            }
            if let library,library.projects.count>1,library.stamp==stamp {
                Menu("Project",systemImage:"folder") {
                    Button("All projects"){desk.browseNotes()}
                    ForEach(library.projects) {item in
                        Button(item.display(in:library.projects)){desk.browseNotes(in:item)}
                    }
                }
            }
        } label: {
            HStack(spacing:6) {
                Text(browser.order == .modified ? "Date edited":"Title")
                Image(systemName:"arrow.up.arrow.down").font(.caption.weight(.medium))
            }.frame(minHeight:44).contentShape(Rectangle())
                .accessibilityLabel("Sort and filter notes")
        }.foregroundStyle(Color.pine).accessibilityIdentifier("notes.options")
    }

    private var search:some View {
        HStack(spacing:10) {
            Image(systemName:"magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Search notes",text:$desk.notesBrowser.query)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .focused($searching).submitLabel(.search)
                .accessibilityIdentifier("notes.search")
            if !browser.query.isEmpty {
                Button("Clear search",systemImage:"xmark.circle.fill"){desk.notesBrowser.query=""}
                    .labelStyle(.iconOnly).foregroundStyle(.secondary).frame(minWidth:38,minHeight:44)
            }
        }.padding(.leading,14).padding(.trailing,6).frame(minHeight:44)
            .background(Color.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:13))
    }

    @ViewBuilder private var filter:some View {
        if browser.filter != .everything {
            Button {
                desk.notesBrowser.filter = .everything
            } label:{
                HStack(spacing:5) {
                    switch browser.filter {
                    case .pinned:Text("Pinned")
                    case .drafts:Text("Local drafts")
                    case .handwriting:Text("Handwriting")
                    default:EmptyView()
                    }
                    Image(systemName:"xmark.circle.fill")
                }.frame(minHeight:44)
            }.accessibilityHint("Clear filter")
        }
    }

    private func results(_ library:NoteLibrary)->some View {
        let rows=library.results(browser)
        return ScrollView {
            VStack(alignment:.leading,spacing:0) {
                search
                HStack(spacing:10) {
                    if browser.query.isEmpty,browser.project==nil,browser.filter == .everything {
                        Text("All notes")
                        Text(rows.count,format:.number)
                            .font(.caption.weight(.medium)).monospacedDigit()
                            .padding(.horizontal,7).padding(.vertical,2)
                            .background(Color.primary.opacity(0.06),in:Capsule())
                    } else if rows.count==1 {Text("1 note")}
                    else {Text("\(rows.count) notes")}
                    if desk.offline,desk.session != nil {Label("Offline",systemImage:"icloud.slash")}
                    Spacer()
                    options
                }.font(.subheadline).foregroundStyle(Color.primary.opacity(0.68)).frame(minHeight:44)
                if browser.project != nil || browser.filter != .everything {
                    HStack(spacing:16) {
                        if browser.project != nil {
                            Button("All notes",systemImage:"chevron.backward"){desk.browseNotes()}.frame(minHeight:44)
                        }
                        filter
                    }.font(.subheadline)
                }
                if !library.recovery.isEmpty,browser.project==nil,browser.query.isEmpty,browser.filter == .everything {
                    DisclosureGroup("Drafts to recover") {
                        ForEach(library.recovery,id:\.self) {id in
                            Button {desk.openLibraryNote(id,from:library)} label:{
                                Label(desk.book.draft(id)?.write.title.noteTitle ?? "Local draft",systemImage:"arrow.uturn.backward")
                                    .frame(maxWidth:.infinity,minHeight:48,alignment:.leading)
                            }.disabled(!desk.stored)
                        }
                    }.padding(.bottom,10)
                }
                if rows.isEmpty {empty}
                else if gallery {
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:155,maximum:260),spacing:18,alignment:.top)],spacing:24) {
                        ForEach(rows){row in note(row,in:library)}
                    }
                } else {
                    LazyVStack(spacing:0) {
                        ForEach(rows) {row in
                            note(row,in:library)
                            Divider()
                        }
                    }
                }
            }
            .padding(.horizontal,desk.wideDesk ? 24:18)
            .padding(.top,6).padding(.bottom,32)
            .frame(maxWidth:960).frame(maxWidth:.infinity)
        }
        .scrollDismissesKeyboard(.immediately)
        .refreshable {await desk.refresh()}
    }

    @ViewBuilder private var empty:some View {
        if !browser.query.isEmpty || browser.filter != .everything {
            ContentUnavailableView {
                Label("No matching notes",systemImage:"magnifyingglass")
            } actions: {
                Button("Clear search and filters"){desk.notesBrowser.browse(browser.project)}
            }.padding(.top,40)
        } else {
            ContentUnavailableView {
                Label("No notes yet",systemImage:"note.text")
            } description: {
                Text("Start with a blank page or type your first note.")
            } actions: {
                Button("Create a note"){desk.new(in:project)}.buttonStyle(.borderedProminent).disabled(!desk.stored)
            }.padding(.top,40)
        }
    }

    private func note(_ row:NoteLibrary.Row,in library:NoteLibrary)->some View {
        Button {
            searching=false
            desk.openLibraryNote(row.id,from:library)
        } label:{
            NotePreview(row:row,region:desk.book.region,gallery:gallery,showProject:browser.project==nil && library.projects.count>1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!desk.stored)
        .accessibilityIdentifier("Open note "+row.title)
        .accessibilityValue(row.id==desk.book.selected ? Text("Last opened"):Text(""))
    }
}

private struct NotePreview:View {
    let row:NoteLibrary.Row
    let region:AccountPreferences
    let gallery,showProject:Bool
    @Environment(\.dynamicTypeSize) private var size

    private var date:String {
        if region.calendar.isDateInToday(row.edited) {return region.time(row.edited)}
        if region.calendar.isDateInYesterday(row.edited) {return region.label("Yesterday")}
        return region.date(row.edited)
    }

    var body:some View {
        if gallery {
            VStack(alignment:.leading,spacing:9) {
                if let page=row.page,!page.preview.isEmpty {
                    PagePreview(page:page,sections:row.labels)
                        .frame(maxWidth:.infinity).accessibilityHidden(true)
                } else {
                    Color.shelf.aspectRatio(0.75,contentMode:.fit).overlay(alignment:.topLeading) {
                        if !row.preview.isEmpty {
                            Text(row.preview).font(.system(.body,design:.serif))
                                .lineSpacing(3).foregroundStyle(Color.primary.opacity(0.85))
                                .padding(15).accessibilityHidden(true)
                        } else {
                            Image(systemName:row.page != nil ? "pencil.tip":"note.text")
                                .font(.title2).foregroundStyle(Color.pine).padding(15).accessibilityHidden(true)
                        }
                    }.clipShape(RoundedRectangle(cornerRadius:9))
                        .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(Color.primary.opacity(0.09)))
                }
                heading
                metadata
            }.frame(maxWidth:.infinity,alignment:.leading)
        } else {
            HStack(spacing:16) {
                VStack(alignment:.leading,spacing:6) {
                    HStack(alignment:.firstTextBaseline,spacing:10) {
                        heading
                        if !size.isAccessibilitySize {Spacer(minLength:4);timestamp}
                    }
                    if !row.preview.isEmpty {
                        Text(row.preview).font(.subheadline).foregroundStyle(Color.primary.opacity(0.72))
                            .lineLimit(size.isAccessibilitySize ? 3:2)
                    }
                    if size.isAccessibilitySize || showProject || row.pageCount>0 || row.state != .saved {metadata}
                }.frame(maxWidth:.infinity,alignment:.leading)
                if let page=row.page,!page.preview.isEmpty,!size.isAccessibilitySize {
                    PagePreview(page:page,sections:row.labels).frame(width:54).accessibilityHidden(true)
                }
                Image(systemName:"chevron.forward").font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary).accessibilityHidden(true)
            }.frame(minHeight:44).padding(.vertical,15)
        }
    }
    private var heading:some View {
        HStack(alignment:.firstTextBaseline,spacing:6) {
            if row.pinned {Image(systemName:"pin.fill").font(.caption).foregroundStyle(Color.pine).accessibilityLabel("Pinned")}
            Text(row.title).font(gallery ? .headline:.system(.title3,design:.serif,weight:.semibold))
                .lineLimit(size.isAccessibilitySize ? nil:2)
        }
    }
    private var timestamp:some View {
        Text(date).font(.caption).foregroundStyle(Color.primary.opacity(0.65))
            .fixedSize(horizontal:!size.isAccessibilitySize,vertical:true)
            .accessibilityLabel("Edited \(region.date(row.edited)) at \(region.time(row.edited))")
    }
    private var metadata:some View {
        let layout=size.isAccessibilitySize || gallery ? AnyLayout(VStackLayout(alignment:.leading,spacing:4)):AnyLayout(HStackLayout(spacing:10))
        return layout {
            if gallery || size.isAccessibilitySize {timestamp}
            if showProject,let project=row.project {
                Label(project,systemImage:"folder").lineLimit(1)
            }
            if row.pageCount==1 {Label("1 page",systemImage:"pencil.tip")}
            else if row.pageCount>1 {Label("\(row.pageCount) pages",systemImage:"pencil.tip")}
            Group {
                switch row.state {
                case .saved:EmptyView()
                case .local:Label("On this device",systemImage:"internaldrive")
                case .waiting:Label("Waiting to sync",systemImage:"arrow.triangle.2.circlepath")
                case .paused:Label("Save paused",systemImage:"pause.circle")
                case .changed:Label("Changed elsewhere",systemImage:"arrow.triangle.branch")
                }
            }.foregroundStyle(Color.pine)
        }.font(.caption).foregroundStyle(Color.primary.opacity(0.68)).labelStyle(.titleAndIcon)
    }
}
