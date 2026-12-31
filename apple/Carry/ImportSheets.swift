import SwiftUI

struct ImportSheets:View {
    let desk:Desk
    let note:String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var target:RestoredSheets.Destination
    @State private var reading=false
    @State private var loading:Task<Void,Never>?
    @State private var received:RestoredSheets?
    @State private var preview:Data?
    @State private var problem:SheetFileError?

    init(desk:Desk,note:String) {
        self.desk=desk;self.note=note
        _target=State(initialValue:RestoredSheets.Destination(desk.book))
    }
    private var current:Bool {
        !desk.locked && target.available && desk.session?.expired != true &&
            target.note==note && target==RestoredSheets.Destination(desk.book)
    }
    var body:some View {
        NavigationStack {
            Group {
                if !current {Text(LocalizedStringKey(SheetFileError.changed.title)).padding()}
                else if let received,let preview {
                    VStack(spacing:10) {
                        ReadingPDF(bytes:preview)
                        if received.omittedFromPreview {
                            Label("The preview skips text boxes that are too small. Import keeps the full text. Resize the boxes in Edit document.",
                                  systemImage:"exclamationmark.triangle").font(.callout)
                        }
                        Text("Add to \(desk.book.title.noteTitle)").font(.headline)
                        Text("New pages are added at the end. Your existing work stays in place.")
                            .font(.footnote).foregroundStyle(.secondary)
                        if let problem {Text(LocalizedStringKey(problem.title))}
                        Button("Add pages to this note") {
                            guard current,phase == .active else {return}
                            do {try desk.addSheets(received,at:target);dismiss()}
                            catch {problem=(error as? SheetFileError) ?? .invalid}
                        }.buttonStyle(.borderedProminent).disabled(!desk.stored || desk.busy)
                    }.multilineTextAlignment(.center).padding([.horizontal,.bottom])
                } else if loading != nil {
                    ProgressView("Checking editable pages…")
                } else {
                    Form {
                        Section {
                            Button("Choose a Carry ink file",systemImage:"folder"){reading=true}
                        } footer:{
                            Text("Choose a .carryink file up to 8 MB. Review the pages here before adding them to this note.")
                        }
                        if let problem {Text(LocalizedStringKey(problem.title))}
                    }
                }
            }
            .navigationTitle("Import editable pages").navigationBarTitleDisplayMode(.inline)
            .toolbar {ToolbarItem(placement:.cancellationAction) {Button("Cancel"){dismiss()}}}
            .accessibilityHidden(phase != .active || desk.locked)
            .overlay {if phase != .active || desk.locked {PrivacyCover()}}
            .fileImporter(isPresented:$reading,allowedContentTypes:[.carryInk]) {result in
                guard current else {return}
                switch result {
                case .success(let url):load(url)
                case .failure:problem = .invalid
                }
            }
            .onChange(of:current) {_,active in if !active {clear()}}
            .onDisappear {clear()}
        }
    }
    private func clear() {
        loading?.cancel()
        loading=nil;received=nil;preview=nil
    }
    private func load(_ url:URL) {
        problem=nil
        loading=Task {
            let work=Task.detached(priority:.userInitiated) {
                let items=try EditableSheets.read(url)
                return (items,try items.preview())
            }
            do {
                let result=try await withTaskCancellationHandler {try await work.value} onCancel:{work.cancel()}
                guard !Task.isCancelled,current else {return}
                received=result.0
                preview=result.1
            } catch {
                guard !Task.isCancelled,current else {return}
                problem=(error as? SheetFileError) ?? .invalid
            }
            loading=nil
        }
    }
}
