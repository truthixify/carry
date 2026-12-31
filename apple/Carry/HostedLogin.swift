import AuthenticationServices
import UIKit

@MainActor
final class SignInSession:NSObject,ASWebAuthenticationPresentationContextProviding {
    nonisolated static let identity="workos"
    // iPad can have several foreground scenes. Only the initiating window
    // may present this session or accept its result.
    weak var window:UIWindow?
    private var active:(id:UUID,browser:ASWebAuthenticationSession,reply:CheckedContinuation<URL,Error>)?
    private var presenting:UIWindow?
    func presentationAnchor(for session:ASWebAuthenticationSession)->ASPresentationAnchor {
        presenting ?? ASPresentationAnchor()
    }
    private func finish(_ id:UUID,link:URL?,error:Error?) {
        guard let item=active,item.id==id else {return}
        active=nil
        presenting=nil
        if let link,error==nil {item.reply.resume(returning:link)}
        else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin {
            item.reply.resume(throwing:CarryIssue.cancelled)
        } else {item.reply.resume(throwing:CarryIssue.expired)}
    }
    func cancel() {
        guard let item=active else {return}
        active=nil
        presenting=nil
        item.browser.cancel()
        item.reply.resume(throwing:CarryIssue.cancelled)
    }
    func begin(origin:String,label:String) async throws ->Reply {
        guard active==nil,let window,window.windowScene != nil else {throw CarryIssue.expired}
        let request=try HostedRequest(origin:origin,label:label,scheme:Service.callback)
        let id=UUID()
        let link:URL=try await withCheckedThrowingContinuation {reply in
            let browser=ASWebAuthenticationSession(url:request.url,callbackURLScheme:request.scheme) { [weak self] link,error in
                Task {@MainActor in self?.finish(id,link:link,error:error)}
            }
            presenting=window
            active=(id,browser,reply)
            browser.prefersEphemeralWebBrowserSession=true
            browser.presentationContextProvider=self
            if !browser.start() {finish(id,link:nil,error:CarryIssue.expired)}
        }
        guard window.windowScene != nil,window===self.window else {throw CarryIssue.cancelled}
        return try await request.exchange(link)
    }
}
