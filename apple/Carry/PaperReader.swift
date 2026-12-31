import Foundation
import UIKit
import Vision
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO

struct PaperCrop:Equatable,Hashable {
    var top=0.0,bottom=0.0,left=0.0,right=0.0
    var turns=0
    func apply(_ source:CIImage)->CIImage {
        let angle=[CGImagePropertyOrientation.up,.right,.down,.left][turns%4]
        let image=source.oriented(angle)
        let area=image.extent
        let box=CGRect(x:area.minX+area.width*left,y:area.minY+area.height*bottom,
                       width:area.width*(1-left-right),height:area.height*(1-top-bottom)).integral
        return image.cropped(to:box).transformed(by:CGAffineTransform(translationX:-box.minX,y:-box.minY))
    }
}
struct PaperAnalysis {
    let preview:CGImage
    var page:String?
    var marks:[PaperReading]=[]
    var samples:[CGImage]=[]
    var suggestions:[String]=[]
    var guidance:String
}

enum PaperReader {
    static let context=CIContext()
    static func image(_ bytes:Data)throws->(name:String,picture:CGImage) {
        guard bytes.count<=PickedSource.limit else {throw PickedSource.Problem.size}
        guard let source=CGImageSourceCreateWithData(bytes as CFData,nil),
              let type=CGImageSourceGetType(source) as String?,
              let ext=["public.jpeg":"jpg","public.png":"png","org.webmproject.webp":"webp"][type],
              CGImageSourceGetCount(source)==1 else {throw PickedSource.Problem.type}
        let options=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,
                     kCGImageSourceThumbnailMaxPixelSize:2600] as CFDictionary
        guard let cg=CGImageSourceCreateThumbnailAtIndex(source,0,options),min(cg.width,cg.height)>=120 else {
            throw PickedSource.Problem.unreadable
        }
        return ("Paper scan."+ext,cg)
    }
    // Every marker has to name the same opaque page. A lone corner or a
    // second sheet can never authorize an automatic row assignment.
    static func corners(_ results:[(String,CGPoint)])->(String,[CGPoint])? {
        var ids=Set<String>(),points=[Int:CGPoint]()
        for (raw,point) in results {
            guard let value=PaperDocument.identify(raw) else {continue}
            ids.insert(value.page)
            guard points[value.corner]==nil else {return nil}
            points[value.corner]=point
        }
        guard ids.count==1,let id=ids.first,points.count==4 else {return nil}
        let ordered=(0...3).compactMap{points[$0]}
        for i in 0..<4 {
            let a=ordered[i],b=ordered[(i+1)%4],c=ordered[(i+2)%4]
            let ab=CGPoint(x:b.x-a.x,y:b.y-a.y),bc=CGPoint(x:c.x-b.x,y:c.y-b.y)
            guard hypot(ab.x,ab.y)>=300,ab.x*bc.y-ab.y*bc.x < -8_000 else {return nil}
        }
        return (id,ordered)
    }
    private static func mapped(_ cg:CGImage)->(String,CGImage)? {
        let request=VNDetectBarcodesRequest()
        request.symbologies=[.qr]
        let size=CGSize(width:cg.width,height:cg.height)
        let found:[(String,CGPoint)]
        do {
            try VNImageRequestHandler(cgImage:cg).perform([request])
            found=(request.results ?? []).compactMap{result in
                guard let raw=result.payloadStringValue else {return nil}
                let center=CGPoint(x:result.boundingBox.midX*size.width,y:result.boundingBox.midY*size.height)
                return (raw,center)
            }
        } catch {
            // Some Vision environments have no inference context. The QR
            // decoder still has to satisfy the same four-corner checks.
            let detector=CIDetector(ofType:CIDetectorTypeQRCode,context:context,options:[CIDetectorAccuracy:CIDetectorAccuracyHigh])
            let features=detector?.features(in:CIImage(cgImage:cg)) ?? []
            found=features.compactMap{feature in
                guard let code=feature as? CIQRCodeFeature,let raw=code.messageString else {return nil}
                return (raw,CGPoint(x:code.bounds.midX,y:code.bounds.midY))
            }
        }
        guard let (page,p)=corners(found) else {return nil}
        let correction=CIFilter.perspectiveCorrection()
        correction.inputImage=CIImage(cgImage:cg)
        correction.topLeft=p[0];correction.topRight=p[1];correction.bottomRight=p[2];correction.bottomLeft=p[3]
        guard let fixed=correction.outputImage,fixed.extent.width>=300,fixed.extent.height>=300,
              !fixed.extent.isInfinite else {return nil}
        let box=PaperDocument.interior
        let normalized=fixed.transformed(by:CGAffineTransform(translationX:-fixed.extent.minX,y:-fixed.extent.minY))
            .transformed(by:CGAffineTransform(scaleX:box.width*3/fixed.extent.width,y:box.height*3/fixed.extent.height))
        guard let result=context.createCGImage(normalized,from:CGRect(x:0,y:0,width:box.width*3,height:box.height*3)) else {return nil}
        return (page,result)
    }
    static func sample(_ image:CGImage,index:Int)->CGImage? {
        guard (0..<8).contains(index) else {return nil}
        let frame=PaperDocument.interior,rect=PaperDocument.square(index)
        let sx=CGFloat(image.width)/frame.width,sy=CGFloat(image.height)/frame.height
        return image.cropping(to:CGRect(x:(rect.minX-frame.minX)*sx,y:(rect.minY-frame.minY)*sy,
                                        width:rect.width*sx,height:rect.height*sy).integral)
    }
    // Shape and coverage are separate. A dark smudge, a straight line or
    // faint pencil should leave the row for a person to decide.
    static func readBox(_ image:CGImage,index:Int)->PaperReading {
        let width=80
        func value(_ seen:String,_ score:Int)->PaperReading {
            PaperReading(index,seen:seen,confidence:score,matched:true)
        }
        var pixels=[UInt8](repeating:255,count:width*width)
        let ready=pixels.withUnsafeMutableBytes{buffer in
            guard let g=CGContext(data:buffer.baseAddress,width:width,height:width,bitsPerComponent:8,bytesPerRow:width,
                                  space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue) else {return false}
            g.setFillColor(gray:1,alpha:1);g.fill(CGRect(x:0,y:0,width:width,height:width))
            g.draw(image,in:CGRect(x:0,y:0,width:width,height:width));return true
        }
        guard ready else {return value("unclear",0)}
        var median=[(x:Int,y:Int)](),dark=0,light=0,wide=0
        let background=Int(pixels.sorted()[pixels.count*3/4])
        guard background>145 else {return value("unclear",100)}
        for x in 8..<72 {
            var column=[Int]()
            for y in 8..<72 {
                let v=Int(pixels[y*width+x])
                if v<background-36 {light+=1}
                if v<background-95 {column.append(y);dark+=1}
            }
            if column.count>=2 {
                median.append((x,column[column.count/2]))
                if column.last!-column.first!>22 {wide+=1}
            }
        }
        if light<=8 {return value("blank",990)}
        guard (105...1450).contains(dark),dark*2>=light,wide<=4,median.count>=30,
              let first=median.first,let last=median.last,last.x-first.x>30 else {return value("unclear",350)}
        let outer=max(3,median.count/10)
        func average(_ points:ArraySlice<(x:Int,y:Int)>)->Int {points.reduce(0){$0+$1.y}/points.count}
        let y0=average(median.prefix(outer)),y1=average(median.suffix(outer))
        let inner=outer..<(median.count-outer)
        guard let split=inner.max(by:{median[$0].y<median[$1].y}) else {return value("unclear",300)}
        let pit=median[split]
        let a=pit.x-first.x,b=last.x-pit.x
        guard a>=7,b>=14,a<b*2,pit.y-y0>=9,pit.y-y1>=17,y0-y1>=3 else {return value("unclear",490)}
        var deviation=0
        for (i,v) in median.enumerated() {
            let predicted=i<=split ? y0+(pit.y-y0)*(v.x-first.x)/a : pit.y+(y1-pit.y)*(v.x-pit.x)/b
            deviation+=abs(v.y-predicted)
        }
        let error=Double(deviation)/Double(median.count)
        guard error<=4.25,median.count*10>=(last.x-first.x)*9 else {return value("unclear",610)}
        return value("tick",max(800,985-Int(error*17)-wide*10))
    }
    private static func handwriting(_ image:CGImage)->[String] {
        let request=VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection=false
        guard (try? VNImageRequestHandler(cgImage:image).perform([request])) != nil else {return []}
        return (request.results ?? []).compactMap{observation->String? in
            guard let best=observation.topCandidates(1).first,best.confidence>=0.25 else {return nil}
            let s=best.string.trimmingCharacters(in:.whitespacesAndNewlines)
            guard (2...240).contains(s.utf16.count) else {return nil}
            return s
        }.prefix(30).map{$0}
    }
    static func analyze(_ image:CGImage,crop:PaperCrop,pages:[PrintPage],notebook:Bool=false,recognize:Bool=true)throws->PaperAnalysis {
        let adjusted=crop.apply(CIImage(cgImage:image))
        guard let preview=context.createCGImage(adjusted,from:adjusted.extent) else {throw PickedSource.Problem.unreadable}
        if notebook {
            return PaperAnalysis(preview:preview,suggestions:recognize ? handwriting(preview):[],
               guidance:"Keep the full page, including sketches. You can correct suggested words and add tasks one at a time after syncing.")
        }
        var output=PaperAnalysis(preview:preview,guidance:"Keep the four corner codes in view. Retake the photo or choose the sheet and check each row.")
        guard let (id,mapped)=mapped(preview) else {return output}
        guard let page=pages.first(where:{$0.id==id}),page.valid else {
            output.guidance="This sheet is unavailable in the selected project. Check the project and refresh before continuing."
            return output
        }
        let samples=page.rows.indices.compactMap{sample(mapped,index:$0)}
        guard samples.count==page.rows.count else {return output}
        output.page=id;output.samples=samples
        output.marks=samples.enumerated().map{readBox($0.element,index:$0.offset)}
        let y=CGFloat(154+58*page.rows.count)-PaperDocument.interior.minY
        if recognize,let notes=mapped.cropping(to:CGRect(x:18*3,y:y*3,width:462*3,height:(624-y)*3)) {
            output.suggestions=handwriting(notes)
        }
        output.guidance="Page "+page.code+" matched. Compare the boxes with the full photo before accepting."
        return output
    }
}
