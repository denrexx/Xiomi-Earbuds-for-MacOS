import AppKit
let dir = URL(fileURLWithPath:CommandLine.arguments[1])
for size in [16,32,128,256,512] {
    for scale in [1,2] {
        let n = size*scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGraphicsContext.current!.cgContext.scaleBy(x:CGFloat(n)/1024,y:CGFloat(n)/1024)
        let base = NSBezierPath(roundedRect:NSRect(x:96,y:96,width:832,height:832),xRadius:192,yRadius:192)
        NSColor.black.setFill(); base.fill()
        NSColor.white.setFill()
        for (i,h) in [160,350,530,290,170].enumerated() {
            NSBezierPath(roundedRect:NSRect(x:234+i*118,y:512-h/2,width:84,height:h),xRadius:42,yRadius:42).fill()
        }
        let suffix = scale==1 ? "" : "@2x"
        try bitmap.representation(using:.png,properties:[:])!.write(to:dir.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
    }
}
func chunk(_ code:String,_ data:Data)->Data {
    var size = UInt32(data.count+8).bigEndian
    return Data(code.utf8) + withUnsafeBytes(of:&size){ Data($0) } + data
}
var payload = Data()
for (code,name) in [("icp4","16x16"),("ic11","16x16@2x"),("icp5","32x32"),("ic12","32x32@2x"),("ic07","128x128"),("ic13","128x128@2x"),("ic08","256x256"),("ic14","256x256@2x"),("ic09","512x512"),("ic10","512x512@2x")] {
    payload += chunk(code,try Data(contentsOf:dir.appendingPathComponent("icon_\(name).png")))
}
try chunk("icns",payload).write(to:URL(fileURLWithPath:CommandLine.arguments[2]))
