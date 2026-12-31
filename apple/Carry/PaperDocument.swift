import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins

// Corner order and geometry are part of the printed format. Keep old sheets
// readable by assigning a different prefix to incompatible future layouts.
enum PaperDocument {
    static let size=CGSize(width:612,height:792)
    static let anchors=[CGPoint(x:56,y:56),CGPoint(x:556,y:56),CGPoint(x:556,y:736),CGPoint(x:56,y:736)]
    static let interior=CGRect(x:56,y:56,width:500,height:680)
    static func square(_ row:Int)->CGRect {CGRect(x:71,y:134+row*58,width:32,height:32)}
    static func marker(_ page:PrintPage,_ corner:Int)->String {
        "CP1:"+String(corner)+":"+page.id.uppercased()
    }
    static func identify(_ text:String)->(page:String,corner:Int)? {
        let parts=text.split(separator:":",omittingEmptySubsequences:false)
        guard parts.count==3,parts[0]=="CP1",parts[1].count==1,let corner=Int(parts[1]),(0..<4).contains(corner),
              let id=UUID(uuidString:String(parts[2])) else {return nil}
        return (id.uuidString.lowercased(),corner)
    }
    private static let render=CIContext()
    private static func stamp(_ value:String)->UIImage? {
        let filter=CIFilter.qrCodeGenerator()
        filter.message=Data(value.utf8)
        filter.correctionLevel="M"
        guard let raw=filter.outputImage else {return nil}
        let big=raw.transformed(by:CGAffineTransform(scaleX:10,y:10))
        guard let image=render.createCGImage(big,from:big.extent) else {return nil}
        return UIImage(cgImage:image)
    }
    static func pdf(_ pages:[PrintPage],project:String,region:AccountPreferences?=nil)throws->Data {
        guard let first=pages.first,first.total==pages.count,
              pages.enumerated().allSatisfy({i,p in
                  p.valid && p.batch==first.batch && p.number==i+1 && p.day==first.day && p.space==first.space && p.edition==first.edition
              }) else {throw CarryIssue.unconfirmed}
        var failed=false
        let pdf=UIGraphicsPDFRenderer(bounds:CGRect(origin:.zero,size:size)).pdfData { context in
            for page in pages {
                context.beginPage()
                if !draw(page,project:project,in:context.cgContext,region:region) {failed=true}
            }
        }
        guard !failed,!pdf.isEmpty else {throw CarryIssue.storage}
        return pdf
    }
    static func draw(_ page:PrintPage,project:String,in g:CGContext,region:AccountPreferences?=nil)->Bool {
        func label(_ key:String)->String {region?.label(key) ?? key}
        func day(_ key:String)->String {region?.dayLabel(key) ?? key}
        var fits=true
        let black=UIColor(white:0.10,alpha:1)
        let gray=UIColor(white:0.29,alpha:1)
        let accent=UIColor(red:0.08,green:0.30,blue:0.28,alpha:1)
        let line=UIColor(white:0.72,alpha:1)
        g.setFillColor(UIColor.white.cgColor);g.fill(CGRect(origin:.zero,size:size))
        func text(_ string:String,_ frame:CGRect,_ pt:CGFloat,_ weight:UIFont.Weight,_ ink:UIColor,center:Bool=false){
            let paragraph=NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byWordWrapping
            paragraph.alignment=center ? .center:.natural
            let clean=string.components(separatedBy:.newlines).joined(separator:" ") as NSString
            var font=pt
            let options:NSStringDrawingOptions=[.usesLineFragmentOrigin]
            // Keep the scan grid fixed. Fit up to three readable lines, and
            // refuse to export an incomplete task rather than clipping it.
            var attributes:[NSAttributedString.Key:Any]=[.foregroundColor:ink,.paragraphStyle:paragraph]
            while true {
                attributes[.font]=UIFont.systemFont(ofSize:font,weight:weight)
                let area=clean.boundingRect(with:CGSize(width:frame.width,height:10000),options:options,attributes:attributes,context:nil)
                if area.height<=frame.height && area.width<=frame.width+0.5 {break}
                guard font>9 else {fits=false;return}
                font-=0.5
            }
            g.saveGState();g.clip(to:frame)
            clean.draw(with:frame,options:options,attributes:attributes,context:nil)
            g.restoreGState()
        }
        func rule(_ y:CGFloat){
            g.setFillColor(line.cgColor);g.fill(CGRect(x:65,y:y,width:482,height:0.6))
        }
        for (i,point) in anchors.enumerated() {
            guard let mark=stamp(marker(page,i)) else {return false}
            g.interpolationQuality = .none
            mark.draw(in:CGRect(x:point.x-30,y:point.y-30,width:60,height:60))
        }
        text("CARRY     /     "+label("STUDY PLAN"),CGRect(x:105,y:24,width:402,height:15),10,.semibold,accent,center:true)
        text(project,CGRect(x:105,y:42,width:402,height:29),21,.bold,black,center:true)
        let edition=label("Edition")+" \(page.edition)"
        let number=label("Page")+" \(page.number)/\(page.total)"
        text(day(page.day)+"    ·    "+edition+"    ·    "+number,
             CGRect(x:105,y:72,width:402,height:19),12,.medium,gray,center:true)
        text(label("Tick inside each box. Keep all four corner codes in the photo."),CGRect(x:54,y:99,width:504,height:16),
             11,.regular,gray,center:true)
        rule(121)
        for (i,row) in page.rows.enumerated() {
            let box=square(i),y=box.minY
            g.setStrokeColor(black.cgColor);g.stroke(box,width:1.25)
            text(region.map{(i+1).formatted(.number.locale($0.locale))} ?? String(i+1),CGRect(x:40,y:y+8,width:20,height:17),11,.medium,gray,center:true)
            text(row.title,CGRect(x:121,y:y-6,width:417,height:35),13,.semibold,black)
            let due=row.due.map{label("Due")+" "+day($0)+"    ·    "} ?? ""
            text(due+label("Open at print")+"    ·    v\(row.revision)    ·    "+page.code+"–\(i+1)",
                 CGRect(x:121,y:y+29,width:417,height:15),9.5,.regular,gray)
            rule(y+45)
        }
        let start=136+CGFloat(page.rows.count)*58
        text(label("NOTES & SKETCHES"),CGRect(x:70,y:start,width:444,height:14),10,.semibold,accent)
        var y=start+36
        while y<=680 {rule(y);y+=24}
        text("Paper Twin    /    "+page.code,CGRect(x:106,y:711,width:400,height:18),12,.semibold,black,center:true)
        text(label("Review changes in Carry before accepting."),CGRect(x:106,y:732,width:400,height:18),10.5,.regular,gray,center:true)
        return fits
    }
}
