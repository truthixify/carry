import SwiftUI
import PhotosUI
import AVFoundation

private struct PaperPhoto:Identifiable {
    let id=newID(),file=newID()
    let bytes:Data
    let name:String
    let image:CGImage
}
struct PaperCapture:View {
    @Bindable var desk:Desk
    let space:String
    let notebook:Bool
    var held:PaperHeld?
    @State private var photo:PaperPhoto?
    @State private var photos:PhotosPickerItem?
    @State private var camera=false
    @State private var files=false
    @State private var reading=false
    @State private var pass=UUID()
    @State private var result:PaperAnalysis?
    @State private var crop=PaperCrop()
    @State private var applied=PaperCrop()
    @State private var readings:[PaperReading]=[]
    @State private var manual:String?
    @State private var notesOnly=false
    @State private var confirmation=false
    @State private var discard=false
    @State private var details=""
    @State private var submitted:String?
    @Environment(\.dismiss) private var dismiss
    private var pages:[PrintPage] {desk.book.paperShelf.pages.filter{$0.space==space}}
    private var selected:PrintPage? {pages.first{$0.id==(manual ?? result?.page)}}
    private var automatic:Bool {result?.page != nil && manual==nil}
    private var freeform:Bool {notebook || notesOnly}
    private var count:Int {readings.filter{["accept","confirmed"].contains($0.choice)}.count}
    private var allowed:Bool {!desk.locked && desk.book.paperAvailable(space)}
    var body:some View {
        Form {
            if !desk.stored || !desk.message.isEmpty {Notice(desk:desk)}
            if !allowed {Text("Reconnect to check the project before comparing a page.")}
            else if let submitted {saved(submitted)}
            else {
                input
                if reading {ProgressView("Reading on this device…")}
                if !details.isEmpty {Text(details).font(.callout)}
                if let photo,let result {
                    preview(photo,result)
                    if !freeform {matching(result)}
                    if !result.suggestions.isEmpty {
                        Section("Possible additions"){
                            ForEach(Array(result.suggestions.enumerated()),id:\.offset){_,line in Text(line)}
                            Text("These are suggestions. After syncing, choose one, correct it and confirm before adding a task.").font(.footnote)
                        }
                    }
                    commit(photo,result)
                }
            }
        }.navigationTitle(notebook ? "Notebook page":"Review scan").navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented:$camera){
            PaperCamera {image in
                camera=false
                guard let image else {return}
                guard let bytes=image.jpegData(compressionQuality:0.95) else {details="The camera didn’t return a usable photo.";return}
                load(bytes)
            }.ignoresSafeArea()
        }
        .fileImporter(isPresented:$files,allowedContentTypes:[.png,.jpeg,.webP]){value in
            guard case let .success(url)=value else {return}
            let access=url.startAccessingSecurityScopedResource()
            defer {if access {url.stopAccessingSecurityScopedResource()}}
            do {load(try PickedSource.read(url).bytes)} catch {details=error.localizedDescription}
        }
        .task(id:photos) {
            guard let photos else {return}
            do {
                guard let data=try await photos.loadTransferable(type:Data.self),!Task.isCancelled else {return}
                load(data)
            } catch {details="Choose a downloaded photo or import a JPEG or PNG from Files."}
        }
        .task {
            if let held,allowed,desk.book.paperHeld?.contains(held)==true,photo==nil {
                do {load(try desk.paperPhotos.read(held.item))}
                catch {details="Couldn’t read the local photo. The file on your device was left in place."}
            }
        }
        .onDisappear {pass=UUID();reading=false}
    }
    private var input:some View {
        Section {
            if held==nil {
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button(photo==nil ? "Photograph a page":"Retake",systemImage:"camera"){
                        Task {
                            if await AVCaptureDevice.requestAccess(for:.video),allowed {camera=true}
                            else {details="Camera access is off. Choose a photo or a file instead."}
                        }
                    }
                }
                PhotosPicker(selection:$photos,matching:.images,preferredItemEncoding:.compatible){
                    Label("Choose a photo",systemImage:"photo")
                }
                Button("Import a scan",systemImage:"folder"){files=true}
            } else {
                Button("Remove device copy",role:.destructive){discard=true}
                    .confirmationDialog("Remove this set-aside photo from this device?",isPresented:$discard,titleVisibility:.visible){
                        Button("Remove device copy",role:.destructive){removeHeld();dismiss()}
                    } message:{Text("Existing project files and task decisions stay in place.")}
            }
            if !notebook {
                Toggle("Treat as a notebook page",isOn:$notesOnly)
                    .onChange(of:notesOnly){_,_ in if let photo {analyze(photo)}}
            }
        } footer:{Text(freeform ? "Photograph the whole page. Diagrams and handwritten notes stay together.":"Use a well-lit photo of one full page, including all four codes. JPEG, PNG and WebP up to 8 MB.")}
    }
    private func preview(_ photo:PaperPhoto,_ result:PaperAnalysis)->some View {
        Section {
            Image(decorative:result.preview,scale:1).resizable().scaledToFit().frame(maxHeight:460)
                .accessibilityLabel("Reviewed photo of the sheet")
            DisclosureGroup("Rotate or crop for reading") {
                Button("Rotate a quarter turn",systemImage:"rotate.right"){
                    crop.turns=(crop.turns+1)%4;analyze(photo)
                }
                margin("Top",value:$crop.top)
                margin("Bottom",value:$crop.bottom)
                margin("Left",value:$crop.left)
                margin("Right",value:$crop.right)
                Button("Read cropped area"){analyze(photo)}.disabled(crop==applied)
                Button("Undo crop and rotation"){crop=PaperCrop();analyze(photo)}
                Text("Rereading resets the proposed marks. The project keeps the original, uncropped photo.").font(.footnote)
            }
            Text(result.guidance)
        }
    }
    private func margin(_ title:String,value:Binding<Double>)->some View {
        VStack(alignment:.leading) {
            Text(title+" · \(Int((100*value.wrappedValue).rounded()))%").font(.caption)
            Slider(value:value,in:0...0.35,step:0.01).accessibilityLabel(title+" crop")
        }
    }
    @ViewBuilder private func matching(_ result:PaperAnalysis)->some View {
        Section("Printed sheet"){
            Picker("Page",selection:Binding(get:{manual ?? result.page},set:{id in
                manual=id
                if let page=pages.first(where:{$0.id==id}) {
                    readings=page.rows.indices.map{PaperReading($0,seen:"unclear",confidence:0,matched:false)}
                } else {readings=[]}
            })){
                if result.page==nil {Text("Choose manually").tag(nil as String?)}
                ForEach(pages){p in Text(p.title+" · "+p.code).tag(Optional(p.id))}
            }
            if manual != nil {
                Text("Manual assignment. No box will be completed automatically.")
                if result.page != nil {
                    Button("Use detected page"){manual=nil;readings=result.marks}
                }
            }
        }
        if let page=selected {
            Section {
                ForEach($readings){$reading in
                    if page.rows.indices.contains(reading.index) {
                        row(page.rows[reading.index],reading:$reading,analysis:result)
                    }
                }
            } header:{Text("Check each row")} footer:{Text("A blank box never reopens a task. A task changed since printing waits for a new decision.")}
        }
    }
    private func row(_ row:PrintRow,reading:Binding<PaperReading>,analysis:PaperAnalysis)->some View {
        let i=reading.wrappedValue.index
        let mark=reading.wrappedValue
        let current=desk.account?.spaces.first(where:{$0.id==space})?.details.tasks.first{$0.id==row.task}
        return VStack(alignment:.leading,spacing:6) {
            HStack {
                if automatic,analysis.samples.indices.contains(i){
                    Image(decorative:analysis.samples[i],scale:1).resizable().scaledToFit().frame(width:48,height:48)
                        .accessibilityLabel("Printed box \(i+1)")
                }
                VStack(alignment:.leading){
                    Text("\(i+1). "+row.title).font(.headline)
                    Text("Printed v\(row.revision) · "+(automatic ? mark.seen+" · \(mark.confidence/10)% confidence":"Check original photo"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let current {
                if current.done {Text("Already completed.")}
                else if current.title != row.title || current.note != row.note || current.due != row.due {
                    Text("Changed since printing. Now “"+current.title+"”.")
                }
                Picker("Decision",selection:reading.choice){
                    if automatic && mark.seen=="tick" && mark.confidence>=900 {Text("Accept clear tick").tag("accept")}
                    Text("I confirm a tick").tag("confirmed")
                    Text("Review later").tag("review")
                    Text("Leave unchanged").tag("skip")
                }.disabled(current.done)
            } else {Text("No matching task in this project.")}
        }.padding(.vertical,3)
    }
    private func commit(_ photo:PaperPhoto,_ result:PaperAnalysis)->some View {
        Section {
            Button(freeform ? "Review notebook import":"Review \(count) proposed completions",systemImage:"checkmark.circle"){
                confirmation=true
            }.disabled(reading || crop != applied || (!freeform && (selected==nil || readings.count != selected?.rows.count)))
            .confirmationDialog(freeform ? "Save this notebook page?":"Save and compare these rows?",isPresented:$confirmation,titleVisibility:.visible){
                Button(freeform ? "Save the page":"Save and apply unchanged matches"){submit(photo,result)}
                Button("Cancel",role:.cancel){}
            } message:{
                Text("Saves the full photo and suggestions in this project when online. " +
                    (freeform ? "No tasks will be created.":"Only the approved ticks that still match can complete tasks."))
            }
        } footer:{Text("Your original photo, including any embedded details, will be stored in project files. No pages are shared with other accounts.")}
    }
    @ViewBuilder private func saved(_ id:String)->some View {
        if let scan=desk.book.paperShelf.scans.first(where:{$0.id==id && $0.space==space}) {
            Section {
                Text("Saved · \(scan.completed) completed · \(scan.unsure) to review")
                NavigationLink("Open comparison"){ScanReview(desk:desk,space:space,id:id)}
                Button("Scan another page"){reset()}
            }
        } else if let waiting=desk.book.paperQueue.first(where:{$0.target==id}) {
            Section {
                Text(waiting.problem ?? "Saved here. Reconnect to compare with the current tasks.")
                Button("Check for updates"){Task {await desk.refresh()}}.disabled(desk.busy)
                Button("Back to Paper Twin"){dismiss()}
            }
        } else {Text("This comparison is no longer available.")}
    }
    private func load(_ data:Data){
        guard allowed else {return}
        do {
            let value=try PaperReader.image(data)
            let picked=PaperPhoto(bytes:data,name:value.name,image:value.picture)
            crop=PaperCrop();photo=picked;analyze(picked)
        } catch {details="Choose a clear JPEG or PNG up to 8 MB. "+error.localizedDescription}
    }
    private func analyze(_ value:PaperPhoto){
        let token=UUID(),known=pages,area=crop,book=freeform
        pass=token;applied=area;reading=true;result=nil;manual=nil;readings=[];details=""
        Task {
            do {
                let input=value.image
                let checked=try await Task.detached(priority:.userInitiated){
                    try PaperReader.analyze(input,crop:area,pages:known,notebook:book)
                }.value
                guard allowed,pass==token,photo?.id==value.id else {return}
                result=checked;readings=checked.marks
            } catch {if pass==token {details="Couldn’t read this page. Choose another photo."}}
            if pass==token {reading=false}
        }
    }
    private func submit(_ photo:PaperPhoto,_ result:PaperAnalysis) {
        guard allowed,!reading,crop==applied,self.photo?.id==photo.id,freeform || selected != nil else {return}
        do {
            try desk.keepScan(space:space,id:photo.id,file:photo.file,bytes:photo.bytes,name:photo.name,
                page:freeform ? nil:selected,automatic:automatic,readings:freeform ? []:readings,suggestions:result.suggestions)
            submitted=photo.id
            if held != nil {removeHeld()}
        } catch {details=error.localizedDescription}
    }
    private func removeHeld() {
        guard let held,allowed,desk.book.paperHeld?.contains(held)==true,
              desk.changeBook({$0.paperHeld?.removeAll{$0.id==held.id}}) else {return}
        do {try desk.paperPhotos.discard(held.item)}
        catch {desk.message="Couldn’t clear the local file. Check your storage."}
    }
    private func reset(){
        photos=nil;photo=nil;result=nil;readings=[];manual=nil;notesOnly=false;submitted=nil;details=""
    }
}
private struct PaperCamera:UIViewControllerRepresentable {
    let done:(UIImage?)->Void
    func makeCoordinator()->Handler {Handler(done:done)}
    func makeUIViewController(context:Context)->UIImagePickerController {
        let picker=UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.delegate=context.coordinator
        return picker
    }
    func updateUIViewController(_ uiViewController:UIImagePickerController,context:Context){}
    final class Handler:NSObject,UIImagePickerControllerDelegate,UINavigationControllerDelegate {
        let done:(UIImage?)->Void
        init(done:@escaping (UIImage?)->Void){self.done=done}
        func imagePickerControllerDidCancel(_ picker:UIImagePickerController){done(nil)}
        func imagePickerController(_ picker:UIImagePickerController,didFinishPickingMediaWithInfo info:[UIImagePickerController.InfoKey:Any]){
            done(info[.originalImage] as? UIImage)
        }
    }
}
