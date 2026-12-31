import SwiftUI

// Use the window that actually holds this desk when several scenes are open.
struct SignInWindow:UIViewRepresentable {
    let login:SignInSession
    final class Anchor:UIView {
        weak var login:SignInSession?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let window {login?.window=window}
        }
    }
    func makeUIView(context:Context)->Anchor {
        let anchor=Anchor()
        anchor.login=login
        anchor.isUserInteractionEnabled=false
        return anchor
    }
    func updateUIView(_ view:Anchor,context:Context) {
        view.login=login
        if let window=view.window {login.window=window}
    }
}

struct ConfirmSignIn:View {
    @Bindable var desk:Desk
    let entrance:AccountEntrance
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:22) {
                Text(LocalizedStringKey(entrance.different ? "A different account":"Confirm your account"))
                    .font(.system(.largeTitle,design:.serif,weight:.semibold)).accessibilityAddTraits(.isHeader)
                VStack(alignment:.leading,spacing:6) {
                    Label(entrance.label,systemImage:"person.crop.circle").font(.headline).privacySensitive()
                    Text("Carry account · "+String(entrance.session.owner.prefix(8))).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                if entrance.different {
                    Text("This account has a separate workspace. Your earlier notes stay with their original account.")
                }
                if entrance.source != nil {
                    Text("Copy the open draft and its handwritten pages to this account? The original stays on this device. You choose when to sync the copy.")
                    Button {Task {await desk.confirmEntrance(copy:true)}} label:{
                        Text("Copy draft and continue").frame(maxWidth:.infinity,minHeight:36)
                    }.buttonStyle(.borderedProminent)
                }
                Button {Task {await desk.confirmEntrance(copy:false)}} label:{
                    Text(LocalizedStringKey(entrance.source==nil ? "Open this account":"Continue without copying")).frame(maxWidth:.infinity,minHeight:36)
                }.buttonStyle(.bordered)
                Button("Use another account") {
                    desk.cancelEntrance()
                    desk.signIn()
                }
            }
            .frame(maxWidth:400,alignment:.leading).padding(26).frame(maxWidth:.infinity)
        }.disabled(desk.busy || !desk.stored)
    }
}
