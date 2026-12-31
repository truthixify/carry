import SwiftUI
import UniformTypeIdentifiers

extension Dictionary where Key==String,Value==Carry.Value {
    func styledText(traits:UITraitCollection?=nil) -> NSAttributedString {
        let fontStyle:UIFont.TextStyle=style=="heading" ? .title1 : style=="subheading" ? .title3 : .body
        var font=UIFont.preferredFont(forTextStyle:fontStyle,compatibleWith:traits)
        if style=="heading" || style=="subheading",let bold=font.fontDescriptor.withSymbolicTraits(.traitBold) {
            font=UIFont(descriptor:bold,size:0)
        }
        let color:UIColor=style=="quote" ? .secondaryLabel:.label
        let text=NSMutableAttributedString(string:bodyText,attributes:[.font:font,.foregroundColor:color])
        for value in self["marks"]?.array ?? [] {
            let m=value.object
            guard let start=m["start"]?.integer,let end=m["end"]?.integer,start>=0,end>start,end<=text.length else {continue}
            let range=NSRange(location:start,length:end-start)
            switch m.style {
            case "highlight":text.addAttribute(.backgroundColor,value:UIColor.systemYellow.withAlphaComponent(0.35),range:range)
            case "underline":text.addAttribute(.underlineStyle,value:NSUnderlineStyle.single.rawValue,range:range)
            case "code":text.addAttribute(.font,value:UIFont.monospacedSystemFont(ofSize:font.pointSize,weight:.regular),range:range)
            case "bold","italic":
                text.enumerateAttribute(.font,in:range) { previous,r,_ in
                    let descriptor=(previous as? UIFont ?? font).fontDescriptor
                    var traits=descriptor.symbolicTraits
                    traits.insert(m.style=="bold" ? .traitBold:.traitItalic)
                    if let next=descriptor.withSymbolicTraits(traits) {
                        text.addAttribute(.font,value:UIFont(descriptor:next,size:0),range:r)
                    }
                }
            default:break
            }
        }
        return text
    }
    // Only use characters and the supported inline styles. No file references
    // or embedded objects from the originating app become document content.
    func pasting(_ text:NSAttributedString,at range:NSRange) -> Self? {
        guard bodyText.containsOffsets(range),let swiftRange=Range(range,in:bodyText), text.length>0, !text.string.contains("\u{fffc}"),
              bodyText.utf16.count-range.length+text.length<=100_000 else {return nil}
        let copy=replacing(bodyText.replacingCharacters(in:swiftRange,with:text.string))
        var marks=copy["marks"]?.array ?? []
        text.enumerateAttributes(in:NSRange(location:0,length:text.length)) { attributes,r,_ in
            var styles:[String]=[]
            if let font=attributes[.font] as? UIFont {
                let traits=font.fontDescriptor.symbolicTraits
                if traits.contains(.traitBold) {styles.append("bold")}
                if traits.contains(.traitItalic) {styles.append("italic")}
                if traits.contains(.traitMonoSpace) {styles.append("code")}
            }
            if let u=attributes[.underlineStyle] as? Int,u>0 {styles.append("underline")}
            for style in styles where marks.count<200 {
                marks.append(.object(["style":.string(style),"start":.int(range.location+r.location),
                    "end":.int(range.location+NSMaxRange(r)),"id":.string(newID())]))
            }
        }
        return copy.setting("marks",marks.isEmpty ? nil:.list(marks))
    }
}

final class SectionTextView:UITextView {
    var richPaste:((NSAttributedString,NSRange)->Bool)?
    override func paste(_ sender:Any?) {
        if let data=UIPasteboard.general.data(forPasteboardType:UTType.rtf.identifier),data.count<=1_000_000,
           let text=try? NSAttributedString(data:data,options:[.documentType:NSAttributedString.DocumentType.rtf],documentAttributes:nil),
           richPaste?(text,selectedRange)==true { return }
        super.paste(sender)
    }
}

struct ParagraphEditor:UIViewRepresentable {
    let block:SectionBlock
    let selection:Selection?
    let focus:String?
    let update:(SectionBlock,String,Selection?)->Void
    let select:(Selection)->Void
    let focused:()->Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context:Context) -> SectionTextView {
        let v=SectionTextView()
        v.isScrollEnabled=false
        v.backgroundColor = .clear
        v.textContainer.lineFragmentPadding=0
        v.textContainerInset=UIEdgeInsets(top:8,left:0,bottom:8,right:0)
        v.adjustsFontForContentSizeCategory=true
        v.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        v.accessibilityIdentifier="Paragraph "+block.key
        v.delegate=context.coordinator
        v.richPaste={ [weak v,weak coordinator=context.coordinator] text,range in
            guard let v,let parent=coordinator?.parent,let edited=parent.block.pasting(text,at:range) else {return false}
            parent.update(edited,"paste",Selection(start:range.location+text.length))
            v.delegate=nil
            v.attributedText=edited.styledText(traits:v.traitCollection)
            v.selectedRange=NSRange(location:range.location+text.length,length:0)
            v.delegate=coordinator
            return true
        }
        return v
    }

    func sizeThatFits(_ proposal:ProposedViewSize,uiView:SectionTextView,context:Context) -> CGSize? {
        guard let width=proposal.width,width.isFinite,width>0 else {return nil}
        let fitted=uiView.sizeThatFits(CGSize(width:width,height:.greatestFiniteMagnitude))
        return CGSize(width:width,height:max(44,ceil(fitted.height)))
    }

    func updateUIView(_ v:SectionTextView,context:Context) {
        let coordinator=context.coordinator
        coordinator.parent=self
        v.accessibilityLabel=block.style.capitalized
        guard v.markedTextRange==nil else {return}
        if coordinator.rendered != block || coordinator.size != v.traitCollection.preferredContentSizeCategory {
            let saved=v.text==block.bodyText && v.isFirstResponder ? v.selectedRange : (selection ?? Selection()).range(in:block.bodyText)
            v.delegate=nil
            v.font = .preferredFont(forTextStyle:.body)
            v.attributedText=block.styledText(traits:v.traitCollection)
            v.selectedRange=saved
            v.delegate=coordinator
            coordinator.rendered=block
            coordinator.size=v.traitCollection.preferredContentSizeCategory
            v.invalidateIntrinsicContentSize()
        }
        if focus==block.key {
            DispatchQueue.main.async { [weak v,weak coordinator] in
                guard let v,let current=coordinator?.parent,current.focus==current.block.key,v.window != nil else {return}
                v.becomeFirstResponder()
                v.selectedRange=(current.selection ?? Selection()).range(in:current.block.bodyText)
                current.focused()
            }
        }
    }
    final class Coordinator:NSObject,UITextViewDelegate {
        var parent:ParagraphEditor
        var rendered:SectionBlock?
        var size:UIContentSizeCategory?
        init(_ parent:ParagraphEditor) {self.parent=parent}
        func textViewDidBeginEditing(_ textView:UITextView) {textViewDidChangeSelection(textView)}
        func textViewDidChangeSelection(_ view:UITextView) {
            guard view.isFirstResponder,view.selectedRange.location != NSNotFound,parent.block.bodyText==view.text else {return}
            parent.select(Selection(start:view.selectedRange.location,length:view.selectedRange.length))
        }
        func textViewDidChange(_ view:UITextView) {
            let range=view.selectedRange
            let mark=range.location==NSNotFound ? nil:Selection(start:range.location,length:range.length)
            parent.update(parent.block.replacing(view.text),"edit",mark)
            view.invalidateIntrinsicContentSize()
        }
    }
}
