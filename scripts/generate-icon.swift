// Vector-drawn app icon. AppKit only; no design tools or downloaded assets needed.
// Usage: xcrun swift scripts/generate-icon.swift OUTPUT_DIRECTORY
import AppKit

let output = URL(fileURLWithPath:CommandLine.arguments[1], isDirectory:true)
let iconset = output.appendingPathComponent("AppIcon.iconset", isDirectory:true)
try FileManager.default.createDirectory(at:iconset, withIntermediateDirectories:true)

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed:CGFloat((hex >> 16) & 255) / 255,
            green:CGFloat((hex >> 8) & 255) / 255,
            blue:CGFloat(hex & 255) / 255, alpha:alpha)
}
func rounded(_ rect: NSRect, _ radius: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect:rect, xRadius:radius, yRadius:radius)
}
func gradient(_ path: NSBezierPath, _ top: UInt32, _ bottom: UInt32) {
    NSGradient(starting:color(bottom), ending:color(top))!.draw(in:path, angle:90)
}
func stroke(_ points: [NSPoint], _ width: CGFloat, _ ink: NSColor) {
    let path = NSBezierPath()
    path.move(to:points[0])
    for point in points.dropFirst() { path.line(to:point) }
    path.lineWidth = width
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    ink.setStroke()
    path.stroke()
}

let canvas = NSImage(size:NSSize(width:1024, height:1024))
canvas.lockFocus()
NSGraphicsContext.current!.imageInterpolation = .high

// Inset silhouette and restrained depth match the proportions of native Mac icons.
NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = color(0x030F20, 0.30)
shadow.shadowBlurRadius = 22
shadow.shadowOffset = NSSize(width:0, height:-10)
shadow.set()
let tile = rounded(NSRect(x:64, y:64, width:896, height:896), 200)
gradient(tile, 0x263B53, 0x101B2C)
NSGraphicsContext.restoreGraphicsState()

// Thin top edge; no lettering, so the silhouette still reads at small sizes.
NSGraphicsContext.saveGraphicsState()
tile.addClip()
let sheen = rounded(NSRect(x:66, y:66, width:892, height:892), 198)
sheen.lineWidth = 3
color(0xB8E6F5, 0.16).setStroke()
sheen.stroke()
NSGraphicsContext.restoreGraphicsState()

// A broad-shouldered, cowled figure: the face is negative space, never a mask.
// Large cloth planes, rather than fine texture, keep it legible at 16–32 px.
NSGraphicsContext.saveGraphicsState()
tile.addClip()

let shoulders = NSBezierPath()
shoulders.move(to:NSPoint(x:162, y:143))
shoulders.curve(to:NSPoint(x:338, y:399), controlPoint1:NSPoint(x:170, y:273), controlPoint2:NSPoint(x:236, y:351))
shoulders.curve(to:NSPoint(x:512, y:456), controlPoint1:NSPoint(x:404, y:428), controlPoint2:NSPoint(x:466, y:451))
shoulders.curve(to:NSPoint(x:686, y:399), controlPoint1:NSPoint(x:558, y:451), controlPoint2:NSPoint(x:620, y:428))
shoulders.curve(to:NSPoint(x:862, y:143), controlPoint1:NSPoint(x:788, y:351), controlPoint2:NSPoint(x:854, y:273))
shoulders.close()
gradient(shoulders, 0x6E8BA5, 0x263A52)

let figureShadow = NSShadow()
figureShadow.shadowColor = color(0x050B16, 0.5)
figureShadow.shadowBlurRadius = 24
figureShadow.shadowOffset = NSSize(width:0, height:-12)
NSGraphicsContext.saveGraphicsState()
figureShadow.set()
let hood = NSBezierPath()
hood.move(to:NSPoint(x:512, y:864))
hood.curve(to:NSPoint(x:289, y:610), controlPoint1:NSPoint(x:379, y:853), controlPoint2:NSPoint(x:302, y:733))
hood.curve(to:NSPoint(x:275, y:432), controlPoint1:NSPoint(x:284, y:546), controlPoint2:NSPoint(x:267, y:474))
hood.curve(to:NSPoint(x:512, y:284), controlPoint1:NSPoint(x:291, y:354), controlPoint2:NSPoint(x:426, y:293))
hood.curve(to:NSPoint(x:749, y:432), controlPoint1:NSPoint(x:598, y:293), controlPoint2:NSPoint(x:733, y:354))
hood.curve(to:NSPoint(x:735, y:610), controlPoint1:NSPoint(x:757, y:474), controlPoint2:NSPoint(x:740, y:546))
hood.curve(to:NSPoint(x:512, y:864), controlPoint1:NSPoint(x:722, y:733), controlPoint2:NSPoint(x:645, y:853))
hood.close()
gradient(hood, 0xADC4D2, 0x536C85)
NSGraphicsContext.restoreGraphicsState()

// A quieter shadow plane gives the fabric volume without costume-like details.
let rightDrape = NSBezierPath()
rightDrape.move(to:NSPoint(x:512, y:864))
rightDrape.curve(to:NSPoint(x:735, y:610), controlPoint1:NSPoint(x:645, y:853), controlPoint2:NSPoint(x:722, y:733))
rightDrape.curve(to:NSPoint(x:749, y:432), controlPoint1:NSPoint(x:740, y:546), controlPoint2:NSPoint(x:757, y:474))
rightDrape.curve(to:NSPoint(x:512, y:284), controlPoint1:NSPoint(x:733, y:354), controlPoint2:NSPoint(x:598, y:293))
rightDrape.line(to:NSPoint(x:570, y:450))
rightDrape.curve(to:NSPoint(x:512, y:864), controlPoint1:NSPoint(x:697, y:601), controlPoint2:NSPoint(x:614, y:773))
rightDrape.close()
gradient(rightDrape, 0x8EAABD, 0x3B526D)

// The hood opening is completely dark: no eyes, face, skin, or glowing elements.
let face = NSBezierPath()
face.move(to:NSPoint(x:512, y:766))
face.curve(to:NSPoint(x:371, y:560), controlPoint1:NSPoint(x:422, y:734), controlPoint2:NSPoint(x:377, y:658))
face.curve(to:NSPoint(x:512, y:363), controlPoint1:NSPoint(x:366, y:463), controlPoint2:NSPoint(x:428, y:397))
face.curve(to:NSPoint(x:653, y:560), controlPoint1:NSPoint(x:596, y:397), controlPoint2:NSPoint(x:658, y:463))
face.curve(to:NSPoint(x:512, y:766), controlPoint1:NSPoint(x:647, y:658), controlPoint2:NSPoint(x:602, y:734))
face.close()
gradient(face, 0x101A28, 0x04080F)

// The left rolled edge catches the light. Its taper reads as cloth, not a visor.
let rim = NSBezierPath()
rim.move(to:NSPoint(x:512, y:812))
rim.curve(to:NSPoint(x:334, y:552), controlPoint1:NSPoint(x:394, y:763), controlPoint2:NSPoint(x:335, y:659))
rim.curve(to:NSPoint(x:467, y:372), controlPoint1:NSPoint(x:334, y:465), controlPoint2:NSPoint(x:392, y:399))
rim.curve(to:NSPoint(x:371, y:560), controlPoint1:NSPoint(x:403, y:429), controlPoint2:NSPoint(x:366, y:488))
rim.curve(to:NSPoint(x:512, y:766), controlPoint1:NSPoint(x:377, y:658), controlPoint2:NSPoint(x:422, y:734))
rim.close()
gradient(rim, 0xE0EAF0, 0x7D9AAF)

// A single overlapping fold closes the cowl across the chest.
let collar = NSBezierPath()
collar.move(to:NSPoint(x:303, y:406))
collar.curve(to:NSPoint(x:717, y:294), controlPoint1:NSPoint(x:412, y:311), controlPoint2:NSPoint(x:600, y:278))
collar.line(to:NSPoint(x:773, y:185))
collar.curve(to:NSPoint(x:294, y:308), controlPoint1:NSPoint(x:570, y:201), controlPoint2:NSPoint(x:374, y:232))
collar.close()
gradient(collar, 0x8AA6BB, 0x405A75)

let fold = NSBezierPath()
fold.move(to:NSPoint(x:328, y:352))
fold.curve(to:NSPoint(x:695, y:253), controlPoint1:NSPoint(x:439, y:278), controlPoint2:NSPoint(x:572, y:252))
fold.lineWidth = 5
fold.lineCapStyle = .round
color(0xD2E1EB, 0.24).setStroke()
fold.stroke()

NSGraphicsContext.restoreGraphicsState()

canvas.unlockFocus()

func png(_ pixels: Int) throws -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil, pixelsWide:pixels, pixelsHigh:pixels,
        bitsPerSample:8, samplesPerPixel:4, hasAlpha:true, isPlanar:false,
        colorSpaceName:.deviceRGB, bytesPerRow:0, bitsPerPixel:0)!
    bitmap.size = NSSize(width:pixels, height:pixels)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:bitmap)
    NSGraphicsContext.current!.imageInterpolation = .high
    canvas.draw(in:NSRect(x:0,y:0,width:pixels,height:pixels),
                from:.zero, operation:.copy, fraction:1)
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using:.png, properties:[:])!
}
for size in [16, 32, 128, 256, 512] {
    try png(size).write(to:iconset.appendingPathComponent("icon_\(size)x\(size).png"))
    try png(size * 2).write(to:iconset.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
try png(1024).write(to:output.appendingPathComponent("AppIcon.png"))
print("Rendered \(output.appendingPathComponent("AppIcon.png").path)")
