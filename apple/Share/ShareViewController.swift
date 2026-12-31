import SwiftUI
import UniformTypeIdentifiers
import UIKit
import ImageIO

final class ShareViewController:UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let inputs=extensionContext?.inputItems.compactMap {$0 as? NSExtensionItem} ?? []
        let providers=inputs.flatMap {$0.attachments ?? []}
        let text=inputs.count==1 ? inputs.first?.attributedContentText?.string:nil
        let screen=ShareReview(providers:providers,text:text,finish:{[weak self] saved in
            if saved { self?.extensionContext?.completeRequest(returningItems:[],completionHandler:nil) }
            else {self?.extensionContext?.cancelRequest(withError:CocoaError(.userCancelled))}
        })
        let host=UIHostingController(rootView:screen)
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints=false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo:view.topAnchor),
            host.view.leadingAnchor.constraint(equalTo:view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo:view.trailingAnchor),
            host.view.bottomAnchor.constraint(equalTo:view.bottomAnchor)
        ])
        host.didMove(toParent:self)
    }
}

private struct ShareReview:View {
    let providers:[NSItemProvider]
    let text:String?
    let finish:(Bool)->Void
    @State private var item:IncomingShare?
    @State private var grant:ShareDrop.Grant?
    @State private var error=""
    @State private var writing=false
    @State private var covered=false

    var body:some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    if let item {
                        if item.kind == .file {
                            Label(item.name,systemImage:"doc")
                                .font(.headline)
                            Text(ByteCountFormatter.string(fromByteCount:Int64(item.data.count),countStyle:.file))
                            if let source=CGImageSourceCreateWithData(item.data as CFData,nil),
                               let image=CGImageSourceCreateThumbnailAtIndex(source,0,[
                                kCGImageSourceCreateThumbnailFromImageAlways:true,
                                kCGImageSourceCreateThumbnailWithTransform:true,
                                kCGImageSourceThumbnailMaxPixelSize:768
                               ] as CFDictionary) {
                                Image(uiImage:UIImage(cgImage:image)).resizable().scaledToFit().frame(maxHeight:300)
                            }
                        } else {
                            Text(String(String(decoding:item.data,as:UTF8.self).prefix(3000))).textSelection(.enabled)
                        }
                        Divider()
                        Text("This copy stays on this device. Open Capture in Carry to choose a project or your private inbox.")
                            .foregroundStyle(.secondary)
                        Button("Keep on this device",action:keep).buttonStyle(.borderedProminent)
                            .disabled(writing)
                    } else if error.isEmpty {ProgressView("Preparing preview…")}
                    if !error.isEmpty {Text(error).foregroundStyle(.secondary)}
                }
                .frame(maxWidth:.infinity,alignment:.leading).padding(24)
            }
            .navigationTitle("Save to Carry")
            .toolbar {ToolbarItem(placement:.cancellationAction){Button("Cancel"){finish(false)}.disabled(writing)}}
        }
        .tint(Color(red:0.13,green:0.35,blue:0.26))
        // Extensions have a host lifecycle of their own. A SwiftUI scene can
        // report background even when the share sheet is visible and active.
        .onReceive(NotificationCenter.default.publisher(for:.NSExtensionHostWillResignActive)) {_ in covered=true}
        .onReceive(NotificationCenter.default.publisher(for:.NSExtensionHostDidBecomeActive)) {_ in covered=false}
        .overlay {if covered {Color(uiColor:.systemBackground).ignoresSafeArea()}}
        .task {
            do {
                guard let drop=ShareDrop.configured else {throw IncomingShare.Problem.unavailable}
                grant=try drop.current()
                if providers.count==1 {item=try await SharedInput.read(providers[0])}
                else if providers.isEmpty,let text {item=try IncomingShare.words(text)}
                else {throw IncomingShare.Problem.invalid}
            } catch {self.error=(error as? IncomingShare.Problem)?.localizedDescription ?? "The original is unavailable. Download it in Files, then try again."}
        }
    }
    private func keep() {
        guard let item,let grant,let drop=ShareDrop.configured else {return}
        writing=true
        Task {
            do {
                try await Task.detached {try drop.save(item,with:grant)}.value
                finish(true)
            } catch {
                self.error=(error as? IncomingShare.Problem)?.localizedDescription ?? "Couldn’t save this copy. Check free space and try again."
                writing=false
            }
        }
    }
}
