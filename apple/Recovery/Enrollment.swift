#if !targetEnvironment(simulator) || !DEBUG || !CARRY_RECOVERY
#error("The local recovery driver is only for the dedicated debug simulator.")
#endif
import UIKit

// One store per isolated test run, shared by every account and cold launch
// in that run. No uninstall, data reset or access to the ordinary app.
enum RecoveryRun {
    static let key:String = {
        guard let value=ProcessInfo.processInfo.environment["CARRY_TEST_RUN"] else {return "manual"}
        precondition(value.utf8.count==15 &&
            value.range(of:"^recovery-[A-Za-z0-9]{6}$",options:.regularExpression) != nil)
        return value
    }()
    static func directory(in home:URL)->URL {
        home.appending(path:"Runs",directoryHint:.isDirectory).appending(path:key,directoryHint:.isDirectory)
    }
    static func service(_ id:String)->String {id+"."+key}
}

// This source replaces HostedLogin.swift in CarryRecovery.xcodeproj only.
// Exercise the development service's real enrollment, device and revocation
// records. No provider, hosted callback or browser is simulated.
@MainActor
final class SignInSession {
    nonisolated static let identity="development"
    weak var window:UIWindow?
    private var attempt:UUID?
    private struct Login:Encodable {
        let action="signIn"
        let handle,password,label:String
    }

    func cancel() {attempt=nil}
    func begin(origin:String,label:String) async throws ->Reply {
        let environment=ProcessInfo.processInfo.environment
        // In command-line recovery checks xctest is the main process.
        let build=Bundle(for:Service.self)
        guard build.bundleIdentifier=="app.carrynotes.workspace.test",
              build.object(forInfoDictionaryKey:"CarryCallback") as? String=="carrynotes-test",
              attempt==nil,origin=="http://127.0.0.1:42773",origin==Service.defaultOrigin,
              ["iPhone","iPad"].contains(label),
              let user=environment["CARRY_HANDOFF_USER"],user.utf8.count==18,
              user.range(of:"^river-[a-f0-9]{12}$",options:.regularExpression) != nil,
              let secret=environment["CARRY_HANDOFF_PASS"],secret.utf8.count==32,
              secret.range(of:"^[a-f0-9]{32}$",options:.regularExpression) != nil
        else {throw CarryIssue.invalidOrigin}
        let id=UUID()
        attempt=id
        defer {if attempt==id {attempt=nil}}
        let options=try await Service.shared.post(Call(action:"options"),at:origin)
        guard options.identity==Self.identity,attempt==id else {throw CarryIssue.invalidOrigin}
        let reply=try await Service.shared.post(Login(handle:user,password:secret,label:label),at:origin)
        guard attempt==id else {throw CarryIssue.cancelled}
        guard reply.data?.identity==Self.identity else {throw CarryIssue.wrongAccount}
        return reply
    }
}
