import AppKit
let url=URL(fileURLWithPath:"src/repeat.svg")
guard let picture = NSImage(contentsOf:url) else {exit(1)}
let size=NSSize(width:1440,height:675)
guard let target=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:1440,pixelsHigh:675,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0), let context=NSGraphicsContext(bitmapImageRep:target) else {exit(2)}
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current=context
picture.draw(in:NSRect(origin:.zero,size:size))
NSGraphicsContext.restoreGraphicsState()
try target.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"dist/curves.png"))
