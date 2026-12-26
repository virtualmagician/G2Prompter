import AppKit
let dir = URL(fileURLWithPath:CommandLine.arguments[1])
try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)

func color(_ r:Double,_ g:Double,_ b:Double) -> NSColor { NSColor(srgbRed:r,green:g,blue:b,alpha:1) }
for base in [16,32,128,256,512] {
    for mul in 1...2 {
        let px = base * mul
        let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:px,pixelsHigh:px,bitsPerSample:8,
            samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        let context = NSGraphicsContext(bitmapImageRep:bitmap)!
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x:CGFloat(px)/1024,y:CGFloat(px)/1024)
        let badge = NSBezierPath(roundedRect:NSRect(x:90,y:90,width:844,height:844),xRadius:196,yRadius:196)
        NSGradient(starting:color(0.025,0.055,0.06), ending:color(0.12,0.22,0.20))!.draw(in:badge,angle:80)
        color(0.32,0.48,0.42).setStroke()
        badge.lineWidth = 7
        badge.stroke()
        let mint = color(0.5,1,0.75)
        mint.setStroke()
        let glasses = NSBezierPath()
        glasses.lineWidth = 46
        glasses.lineCapStyle = .round
        glasses.lineJoinStyle = .round
        glasses.move(to:NSPoint(x:210,y:491))
        glasses.line(to:NSPoint(x:244,y:491))
        glasses.curve(to:NSPoint(x:469,y:462),controlPoint1:NSPoint(x:265,y:512),controlPoint2:NSPoint(x:428,y:510))
        glasses.curve(to:NSPoint(x:245,y:483),controlPoint1:NSPoint(x:460,y:224),controlPoint2:NSPoint(x:219,y:257))
        glasses.move(to:NSPoint(x:469,y:455))
        glasses.curve(to:NSPoint(x:512,y:477),controlPoint1:NSPoint(x:481,y:466),controlPoint2:NSPoint(x:492,y:477))
        glasses.stroke()
        var mirror = AffineTransform.identity
        mirror.translate(x:1024,y:0)
        mirror.scale(x:-1,y:1)
        glasses.transform(using:mirror)
        glasses.stroke()
        let chevron = NSBezierPath()
        chevron.lineWidth = 43
        chevron.lineCapStyle = .round
        chevron.lineJoinStyle = .round
        chevron.move(to:NSPoint(x:276,y:739))
        chevron.line(to:NSPoint(x:340,y:681))
        chevron.line(to:NSPoint(x:276,y:623))
        chevron.stroke()
        mint.setFill()
        NSBezierPath(roundedRect:NSRect(x:410,y:689,width:350,height:43),xRadius:22,yRadius:22).fill()
        mint.withAlphaComponent(0.55).setFill()
        NSBezierPath(roundedRect:NSRect(x:410,y:602,width:229,height:43),xRadius:22,yRadius:22).fill()
        NSGraphicsContext.restoreGraphicsState()
        let stem = "icon_\(base)x\(base)" + (mul == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using:.png,properties:[:])!.write(to:dir.appendingPathComponent(stem))
    }
}
