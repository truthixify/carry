// Run together with the unit tests' stroke sample on the local Mac.
import AppKit
let sample=SampleHandwriting.river(y:620)
let rect=CGRect(x:0,y:0,width:768,height:1024)
let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:1152,pixelsHigh:1536,bitsPerSample:8,
                           samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,
                           bytesPerRow:0,bitsPerPixel:0)!
bitmap.size=rect.size
let context=NSGraphicsContext(bitmapImageRep:bitmap)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current=context
NSColor.white.setFill()
rect.fill()
sample.image(from:rect,scale:1.5).draw(in:rect)
NSGraphicsContext.restoreGraphicsState()
let preview=bitmap.representation(using:.png,properties:[:])!
let data=try JSONEncoder().encode(["preview":preview,"drawing":sample.dataRepresentation()])
FileHandle.standardOutput.write(data)
