import CryptoKit
import Foundation
import UIKit

final class Service: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = Service()
    static var callback: String { Bundle.main.object(forInfoDictionaryKey:"CarryCallback") as? String ?? "" }
    static var defaultOrigin: String {
        let configured = Bundle.main.object(forInfoDictionaryKey:"CarryOrigin") as? String ?? ""
        #if DEBUG && targetEnvironment(simulator)
        if configured.isEmpty {
            // Standalone simulator XCTest bundles run with xctest as the main process.
            let built=Bundle(for:Service.self).object(forInfoDictionaryKey:"CarryOrigin") as? String
            if built=="http://127.0.0.1:42773" {return "http://127.0.0.1:42773"}
            return "http://127.0.0.1:3000"
        }
        #endif
        return configured
    }

    static func origin(_ value: String) throws -> String {
        let raw = value.trimmingCharacters(in:.whitespacesAndNewlines)
        #if DEBUG && targetEnvironment(simulator)
        if ["http://127.0.0.1:3000", "http://127.0.0.1:42773"].contains(raw) { return raw }
        #endif
        guard let parsed = URLComponents(string:raw),
              parsed.scheme == "https", parsed.host?.isEmpty == false,
              parsed.user == nil, parsed.password == nil, parsed.path == "" || parsed.path == "/",
              parsed.query == nil, parsed.fragment == nil,
              let url = parsed.url else { throw CarryIssue.invalidOrigin }
        let base = url.absoluteString.trimmingCharacters(in:CharacterSet(charactersIn:"/"))
        #if !DEBUG
        guard base == defaultOrigin else { throw CarryIssue.invalidOrigin }
        #endif
        return base
    }

    private lazy var transport: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 120
        return URLSession(configuration:config,delegate:self,delegateQueue:nil)
    }()

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func post<T:Encodable>(_ call: T, at origin: String, token: String? = nil, measure:ServiceMeasure?=nil, unmetered:Bool=false, sync:SyncRequest?=nil) async throws -> Reply {
        guard origin == Self.defaultOrigin else { throw CarryIssue.invalidOrigin }
        let base = try Self.origin(origin)
        guard let endpoint = URL(string:base + "/api/carry") else { throw CarryIssue.invalidOrigin }
        var request = URLRequest(url:endpoint)
        request.httpMethod = "POST"
        if call is TransferCall || call is VoiceCall || call is MemoryCall {request.timeoutInterval=110}
        if call is ForegroundCheck {request.timeoutInterval=21}
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.setValue("v1",forHTTPHeaderField:"X-Carry")
        request.setValue("native",forHTTPHeaderField:"X-Carry-Client")
        if let sync {request.setValue(try sync.header(),forHTTPHeaderField:"X-Carry-Sync")}
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField:"Authorization") }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        request.httpBody = try encoder.encode(call)
        if unmetered {
            request.allowsCellularAccess=false
            request.allowsExpensiveNetworkAccess=false
            request.allowsConstrainedNetworkAccess=false
        }
        measure?.body(sent:request.httpBody?.count ?? 0,received:0)
        let (bytes, raw) = try await transport.data(for:request,delegate:measure)
        measure?.body(sent:request.httpBody?.count ?? 0,received:bytes.count)
        guard let response = raw as? HTTPURLResponse, let reply = try? JSONDecoder().decode(Reply.self,from:bytes) else {
            throw CarryIssue.offline
        }
        if (502...504).contains(response.statusCode), reply.code == nil { throw CarryIssue.offline }
        guard response.statusCode == 200 else {
            throw CarryIssue.service(reply.code ?? "",reply.message ?? "Try again when connected.")
        }
        if let version = reply.data?.version, version != 1 {
            throw CarryIssue.service("version","Update Carry before opening this workspace.")
        }
        return reply
    }
}

extension Data {
    var urlEncoded: String {
        base64EncodedString().replacingOccurrences(of:"+",with:"-")
            .replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"")
    }
}

struct DeviceProof {
    let verifier:String
    var challenge:String {Data(SHA256.hash(data:Data(verifier.utf8))).urlEncoded}
    init() throws {
        var bytes=[UInt8](repeating:0,count:32)
        guard SecRandomCopyBytes(kSecRandomDefault,bytes.count,&bytes)==errSecSuccess else {throw CarryIssue.expired}
        verifier=Data(bytes).urlEncoded
    }
    func exchange(_ ticket:String,label:String,origin:String) async throws ->Reply {
        guard SignInLink.valid(ticket) else {throw CarryIssue.expired}
        return try await Service.shared.post(Call(action:"exchange",label:label,ticket:ticket,verifier:verifier),at:origin)
    }
}

// The verifier never leaves the app until the ticket is exchanged. The
// browser and its callback only see a random challenge and a return state.
struct HostedRequest {
    let proof:DeviceProof
    let origin,label,scheme,state:String
    let url:URL

    init(origin:String,label:String,scheme:String) throws {
        guard !scheme.isEmpty else {throw CarryIssue.invalidOrigin}
        proof=try DeviceProof()
        state=try DeviceProof().verifier
        self.origin=origin
        self.label=label
        self.scheme=scheme
        url=try SignInLink.start(origin:origin,label:label,challenge:proof.challenge,state:state)
    }

    func exchange(_ result:URL) async throws ->Reply {
        let ticket=try SignInLink.ticket(from:result,scheme:scheme,state:state)
        return try await proof.exchange(ticket,label:label,origin:origin)
    }
}
