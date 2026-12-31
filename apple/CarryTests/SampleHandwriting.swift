import PencilKit

// A known word assembled from original strokes, independent of the user's notes.
enum SampleHandwriting {
    static func river(y:CGFloat)->PKDrawing {
        let r:[[CGPoint]]=[[.init(x:0,y:80),.zero,.init(x:38,y:0),.init(x:54,y:12),.init(x:54,y:30),
                            .init(x:38,y:42),.init(x:0,y:42)],[.init(x:20,y:42),.init(x:55,y:80)]]
        let i:[[CGPoint]]=[[.zero,.init(x:44,y:0)],[.init(x:22,y:0),.init(x:22,y:80)],[.init(x:0,y:80),.init(x:44,y:80)]]
        let v:[[CGPoint]]=[[.zero,.init(x:30,y:80),.init(x:60,y:0)]]
        let e:[[CGPoint]]=[[.init(x:54,y:0),.zero,.init(x:0,y:80),.init(x:54,y:80)],[.init(x:0,y:40),.init(x:48,y:40)]]
        var strokes=[PKStroke]()
        for (j,letter) in [r,i,v,e,r].enumerated() {
            for line in letter {
                let points=line.flatMap {[$0,$0,$0]}.enumerated().map { k,point in
                    let location=CGPoint(x:140+CGFloat(j)*80+point.x,y:y+point.y)
                    return PKStrokePoint(location:location,timeOffset:Double(k)*0.01,size:CGSize(width:7,height:7),
                                         opacity:1,force:0.4,azimuth:0,altitude:1)
                }
                strokes.append(PKStroke(ink:PKInk(.pen,color:.black),path:PKStrokePath(controlPoints:points,creationDate:Date())))
            }
        }
        return PKDrawing(strokes:strokes)
    }
}
