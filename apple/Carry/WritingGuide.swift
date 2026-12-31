import SwiftUI

// Keep the same PencilKit view and undo stack. The overview maps back
// to paper coordinates, even after a rotation or a change in split width.
struct WritingGuide:View {
    let page:InkPage
    let tools:InkTools
    let finish:()->Void

    private var area:CGRect {tools.visiblePaper}
    private var paper:CGSize {InkPage.size}
    private var row:CGFloat {page.paper == .ruled || page.paper == .blank ? 32:24}

    var body:some View {
        HStack(spacing:1) {
            overview
            Spacer(minLength:0)
            arrow("arrow.left","Move left across paper",dx:-area.width*0.72,disabled:area.minX<=0.5)
            arrow("arrow.right","Move right across paper",dx:area.width*0.72,disabled:area.maxX>=paper.width-0.5)
            arrow("arrow.up","Previous writing line",dy:-row,disabled:area.minY<=0.5)
            arrow("arrow.down","Next writing line",dy:row,disabled:area.maxY>=paper.height-0.5)
            Spacer(minLength:0)
            Button(action:finish) {
                Image(systemName:"arrow.down.right.and.arrow.up.left").frame(width:44,height:44).contentShape(Rectangle())
            }
            .accessibilityLabel("Return to previous view")
            .keyboardShortcut("0",modifiers:[.command,.shift])
        }
        .buttonStyle(.plain).foregroundStyle(Color.pine).font(.body.weight(.medium))
        .frame(maxWidth:500).padding(.horizontal,8).padding(.vertical,5)
    }

    private func arrow(_ icon:String,_ title:LocalizedStringKey,dx:CGFloat=0,dy:CGFloat=0,disabled:Bool)->some View {
        Button {
            tools.surface?.moveWritingArea(to:CGPoint(x:area.midX+dx,y:area.midY+dy))
        } label:{
            Image(systemName:icon).frame(width:44,height:44).contentShape(Rectangle())
        }.accessibilityLabel(Text(title)).disabled(disabled)
    }

    private var overview:some View {
        GeometryReader { proxy in
            let scale=proxy.size.width/paper.width
            ZStack(alignment:.topLeading) {
                Color.white
                if !page.preview.isEmpty,let image=UIImage(data:page.preview) {
                    Image(uiImage:image).resizable().scaledToFit()
                }
                Rectangle().fill(Color.pine.opacity(0.15)).overlay(Rectangle().strokeBorder(Color.pine,lineWidth:1.5))
                    .frame(width:area.width*scale,height:area.height*scale)
                    .offset(x:area.minX*scale,y:area.minY*scale)
            }
            .overlay(Rectangle().strokeBorder(.secondary.opacity(0.4)))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:0).onEnded { event in
                tools.surface?.moveWritingArea(to:CGPoint(x:event.location.x/scale,y:event.location.y/scale))
            })
        }
        .frame(width:48,height:64)
        .environment(\.layoutDirection,.leftToRight)
        .accessibilityElement(children:.ignore)
        .accessibilityLabel("Writing area on page")
        .accessibilityValue("Across \(Int(area.midX*100/paper.width))%, down \(Int(area.midY*100/paper.height))%")
    }
}
