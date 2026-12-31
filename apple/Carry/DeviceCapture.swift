import SwiftUI
import AVFAudio
import VisionKit

@MainActor @Observable final class VoiceCapture:NSObject,AVAudioRecorderDelegate {
    private(set) var recording=false
    private(set) var paused=false
    private(set) var waiting=false
    private(set) var elapsed:TimeInterval=0
    private(set) var location:URL?
    private(set) var reason=""
    @ObservationIgnored private var recorder:AVAudioRecorder?
    @ObservationIgnored private var timer:Timer?
    @ObservationIgnored private var permissionRequest:UUID?
    var inProgress:Bool {location != nil || waiting}
    var duration:String {String(format:"%d:%02d",Int(elapsed)/60,Int(elapsed)%60)}

    func power()->Float {
        guard recording,let recorder else {return -160}
        recorder.updateMeters()
        return recorder.averagePower(forChannel:0)
    }
    func begin(in inbox:DeviceInbox,meter:Bool=false) async {
        guard !inProgress else {return}
        reason=""
        waiting=true
        let request=UUID()
        permissionRequest=request
        let grant=await AVAudioApplication.requestRecordPermission()
        guard request==permissionRequest else {return}
        waiting=false
        guard grant else {reason="Microphone access is off. Type a note or change access in Settings.";return}
        guard UIApplication.shared.applicationState == .active else {reason="Tap Record when Carry is open.";return}
        do {
            try inbox.prepare()
            guard (inbox.available ?? Int64.max)>Int64(PickedSource.limit)*2 else {reason="Free some space before recording.";return}
            let output=inbox.folder.appending(path:newID()+".m4a")
            let session=AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord,mode:.default,options:[.defaultToSpeaker])
            try session.setActive(true)
            let capture=try AVAudioRecorder(url:output,settings:[
                AVFormatIDKey:Int(kAudioFormatMPEG4AAC),AVSampleRateKey:44100,
                AVNumberOfChannelsKey:1,AVEncoderBitRateKey:64000
            ])
            recorder=capture
            capture.delegate=self
            capture.isMeteringEnabled=meter
            guard capture.prepareToRecord() else {throw CarryIssue.storage}
            try FileManager.default.setAttributes([.protectionKey:FileProtectionType.complete],ofItemAtPath:output.path)
            location=output
            elapsed=0
            guard capture.record(forDuration:600),capture.isRecording else {throw CarryIssue.storage}
            recording=true
            watch()
        } catch {
            stop()
            reason="Couldn’t start the microphone. Check available space and access, or type a note."
        }
    }
    private func watch() {
        timer?.invalidate()
        timer=Timer.scheduledTimer(withTimeInterval:0.25,repeats:true) {[weak self] _ in
            Task { @MainActor in
                guard let self,let recorder=self.recorder,self.recording else {return}
                self.elapsed=recorder.currentTime
                if !recorder.isRecording || self.elapsed>=599 || AVAudioApplication.shared.recordPermission != .granted {
                    self.interrupt("Recording ended")
                }
            }
        }
    }
    func pause() {
        guard recording,let recorder else {return}
        elapsed=recorder.currentTime
        recorder.pause()
        recording=false
        paused=true
    }
    func resume() {
        guard paused,let recorder,AVAudioApplication.shared.recordPermission == .granted else {return}
        if recorder.record(forDuration:max(1,600-elapsed)),recorder.isRecording {
            recording=true
            paused=false
            watch()
        } else {interrupt("Unable to resume")}
    }
    func stop() {
        permissionRequest=nil
        waiting=false
        timer?.invalidate()
        timer=nil
        if let recorder {
            if recorder.currentTime>0 {elapsed=recorder.currentTime}
            recorder.delegate=nil
            recorder.stop()
            self.recorder=nil
            try? AVAudioSession.sharedInstance().setActive(false,options:[.notifyOthersOnDeactivation])
        }
        recording=false
        paused=false
    }
    func interrupt(_ explanation:String) {
        guard recording || paused else {return}
        stop()
        reason=explanation+" at "+duration+". Review this clip before starting another."
    }
    func clear() {
        stop()
        location=nil
        elapsed=0
        reason=""
    }
    nonisolated func audioRecorderDidFinishRecording(_ recorder:AVAudioRecorder,successfully flag:Bool) {
        let url=recorder.url
        Task {@MainActor [weak self] in
            if self?.location==url { self?.interrupt(flag ? "Recording ended":"Recording was interrupted") }
        }
    }
    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder:AVAudioRecorder,error:Error?) {
        let url=recorder.url
        Task {@MainActor [weak self] in
            if self?.location==url {self?.interrupt("Recording stopped")}
        }
    }
}

extension DeviceInbox {
    func recordings() throws -> [URL] {
        try prepare()
        return try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil)
            .filter { $0.pathExtension=="m4a" && UUID(uuidString:$0.deletingPathExtension().lastPathComponent) != nil }
            .sorted{$0.lastPathComponent<$1.lastPathComponent}
    }
    func owns(_ recording:URL)->Bool {
        recording.deletingLastPathComponent().standardizedFileURL.path==folder.standardizedFileURL.path &&
        recording.pathExtension=="m4a" && UUID(uuidString:recording.deletingPathExtension().lastPathComponent) != nil
    }
    func keepRecording(_ url:URL) throws ->Item {
        guard owns(url) else {throw CarryIssue.wrongAccount}
        let original=try PickedSource.read(url)
        let audio=try AVAudioPlayer(data:original.bytes)
        guard audio.duration.isFinite,audio.duration>0 else {throw PickedSource.Problem.unreadable}
        let at=(try? url.resourceValues(forKeys:[.creationDateKey]))?.creationDate ?? Date()
        let title="Voice note "+String(Int(at.timeIntervalSince1970))+".m4a"
        let item=try keep(PickedSource(id:url.deletingPathExtension().lastPathComponent,name:title,bytes:original.bytes),
                          origin:"microphone",at:at)
        try FileManager.default.removeItem(at:url)
        return item
    }
}

struct PageScanner:UIViewControllerRepresentable {
    var finished:(Result<PickedSource,Error>?)->Void
    func makeCoordinator()->Handler {Handler(finished:finished)}
    func makeUIViewController(context:Context)->VNDocumentCameraViewController {
        let picker=VNDocumentCameraViewController()
        picker.delegate=context.coordinator
        return picker
    }
    func updateUIViewController(_ uiViewController:VNDocumentCameraViewController,context:Context) {}
    final class Handler:NSObject,VNDocumentCameraViewControllerDelegate {
        let finished:(Result<PickedSource,Error>?)->Void
        init(finished:@escaping (Result<PickedSource,Error>?)->Void){self.finished=finished}
        func documentCameraViewControllerDidCancel(_ controller:VNDocumentCameraViewController) {finished(nil)}
        func documentCameraViewController(_ controller:VNDocumentCameraViewController,didFailWithError error:Error) {
            finished(.failure(error))
        }
        func documentCameraViewController(_ controller:VNDocumentCameraViewController,didFinishWith scan:VNDocumentCameraScan) {
            guard (1...24).contains(scan.pageCount) else {finished(.failure(PickedSource.Problem.size));return}
            let bounds=CGRect(x:0,y:0,width:612,height:792)
            let data=UIGraphicsPDFRenderer(bounds:bounds).pdfData { renderer in
                for index in 0..<scan.pageCount {
                    autoreleasepool {
                        let input=scan.imageOfPage(at:index)
                        let factor=min(bounds.width/input.size.width,bounds.height/input.size.height)
                        let width=input.size.width*factor,height=input.size.height*factor
                        renderer.beginPage()
                        input.draw(in:CGRect(x:(bounds.width-width)/2,y:(bounds.height-height)/2,width:width,height:height))
                    }
                }
            }
            guard data.count<=PickedSource.limit else {finished(.failure(PickedSource.Problem.size));return}
            finished(.success(PickedSource(name:"Scanned pages.pdf",bytes:data)))
        }
    }
}
