import Foundation
import Network

// Store byte counts only. Request URLs, headers and credentials never enter
// the traffic journal. Reject redirects even when this per-task delegate is in use.
final class ServiceMeasure:NSObject,URLSessionTaskDelegate,@unchecked Sendable {
    private let lock=NSLock()
    private var measurements=TrafficBytes()
    var value:TrafficBytes {lock.withLock{measurements}}
    func body(sent:Int,received:Int) {
        lock.withLock{
            measurements.payloadSent=sent
            measurements.payloadReceived=received
        }
    }
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest,completionHandler:@escaping(URLRequest?)->Void) {completionHandler(nil)}
    func urlSession(_ session:URLSession,task:URLSessionTask,didFinishCollecting metrics:URLSessionTaskMetrics) {
        lock.withLock {
            for item in metrics.transactionMetrics {
                measurements.sent+=Int(max(0,item.countOfRequestBodyBytesSent)+max(0,item.countOfRequestHeaderBytesSent))
                measurements.received+=Int(max(0,item.countOfResponseBodyBytesReceived)+max(0,item.countOfResponseHeaderBytesReceived))
            }
        }
    }
}
struct TrafficBytes:Codable,Equatable {
    var sent=0,received=0,payloadSent=0,payloadReceived=0
    var total:Int {max(sent,payloadSent)+max(received,payloadReceived)}
}

@MainActor @Observable final class TransferPath {
    static let shared=TransferPath()
    private(set) var wifi=false
    private(set) var online=false
    private(set) var checked=false
    private let monitor=NWPathMonitor()
    init(){
        monitor.pathUpdateHandler={ [weak self] path in
            let up=path.status == .satisfied
            let eligible=up && path.usesInterfaceType(.wifi) && !path.isExpensive && !path.isConstrained
            Task { @MainActor [weak self] in
                self?.wifi=eligible;self?.online=up;self?.checked=true
            }
        }
        monitor.start(queue:DispatchQueue(label:"app.carrynotes.transfer.path"))
    }
    deinit {monitor.cancel()}
}
