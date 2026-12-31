import SwiftUI

struct BoxReceipt:Equatable {
    let owner,device,space,decision,connection,file,item,revision,folder,name:String
    let sample:Bool

    init?(_ proposal:Decision,in account:Account) {
        guard proposal.owner==account.owner,proposal.state=="completed",
              account.spaces.contains(where:{$0.id==proposal.space}),
              let box=proposal.box,case let .bool(sample)?=box["sample"],
              let id=box["connection"]?.string,let file=box["file"]?.string,
              let name=box["name"]?.string,!name.isEmpty,let folder=box["folder"]?.string,
              let item=box["item"]?.string,!item.isEmpty,let revision=box["resultRevision"]?.string,!revision.isEmpty,
              let link=account.library?.box?.first(where:{$0.id==id && $0.space==proposal.space}),
              link.file==file,link.folder==folder,link.sample==sample,link.item != item,
              let state=link.status,["active","renamed","moved"].contains(state) else {return nil}
        owner=account.owner;device=account.device;space=proposal.space;decision=proposal.id
        connection=id;self.file=file;self.item=item;self.revision=revision
        self.sample=sample;self.name=name;self.folder=folder
    }
    var request:BoxCall {BoxCall(action:"verifyBoxCopy",owner:owner,space:space,decision:decision)}
}

struct BoxCheck:Decodable {
    enum Original:String,Decodable {case same,changed}
    enum Copy:String,Decodable {case same,changed,missing}
    let space,decision,item,revision:String
    let sample:Bool
    let checkedAt:Int64
    let original:Original
    let copy:Copy
    func matches(_ receipt:BoxReceipt)->Bool {
        checkedAt>0 && decision==receipt.decision && space==receipt.space && item==receipt.item &&
            revision==receipt.revision && sample==receipt.sample
    }
}

struct BoxReceiptView:View {
    @Bindable var desk:Desk
    let proposal:Decision
    @Environment(\.scenePhase) private var phase
    @State private var checking=false
    @State private var result:BoxCheck?
    @State private var retry=false
    private var receipt:BoxReceipt? {
        guard let account=desk.account,account.library?.boxVerification==true,!desk.locked else {return nil}
        return BoxReceipt(proposal,in:account)
    }
    var body:some View {
        if let receipt {
            Section {
                Text(receipt.name).font(.headline).textSelection(.enabled)
                Text("Folder \(receipt.folder) · Revision \(receipt.revision)")
                    .font(.caption).foregroundStyle(.secondary)
                if let result,result.matches(receipt),phase == .active {
                    switch result.copy {
                    case .same:Label("Copy matches the approved contents",systemImage:"checkmark.circle")
                    case .changed:Label("The copy changed after delivery",systemImage:"exclamationmark.triangle")
                    case .missing:Label("Copy missing from the approved folder",systemImage:"questionmark.folder")
                    }
                    switch result.original {
                    case .same:Label("Original matches the imported revision",systemImage:"checkmark.circle")
                    case .changed:Label("The original has changed",systemImage:"exclamationmark.triangle")
                    }
                    Text(result.checkedAt.asDate.formatted()).font(.caption).foregroundStyle(.secondary)
                }
                if retry {Text("Couldn’t check both files. Check access and try again.")}
                if checking {ProgressView("Checking both files")}
                else {
                    Button("Check both files",systemImage:"checkmark.shield"){checking=true}
                        .disabled(desk.busy || desk.offline || phase != .active)
                }
            } header:{
                if receipt.sample {Text("Sample copy")} else {Text("Box copy")}
            } footer:{
                if receipt.sample {Text("This checks the simulated files only.")}
                else {Text("Carry reads the original and the delivered copy for comparison. Neither file is edited.")}
            }
            .task(id:checking) {
                guard checking else {return}
                result=nil;retry=false
                defer {checking=false}
                let checked=await desk.readBound(receipt.request)?.boxCheck
                guard !Task.isCancelled,self.receipt==receipt,phase == .active else {return}
                if let checked,checked.matches(receipt) {result=checked}
                else {retry=true}
            }
            .onChange(of:phase){if phase != .active {checking=false;result=nil}}
            .onChange(of:receipt){checking=false;result=nil;retry=false}
        }
    }
}
