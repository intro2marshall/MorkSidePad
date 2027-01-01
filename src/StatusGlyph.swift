import AppKit

enum PadArtwork {
    static let device:NSImage=Bundle.main.url(forResource:"PadSide",withExtension:"icns")
        .flatMap { NSImage(contentsOf:$0) } ?? NSApp.applicationIconImage
}

// A template drawn at menu-bar scale. The adjacent tablet has its own bezel
// and home indicator so the silhouette remains clear at 1x and 2x.
enum StatusGlyph {
    static func image() -> NSImage {
        let image=NSImage(size:NSSize(width:19,height:16),flipped:false){ _ in
            NSColor.black.setStroke()
            NSColor.black.setFill()
            // Keep a clear one-point channel between the two silhouettes.
            let path=NSBezierPath()
            path.lineWidth=1.45
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.move(to:NSPoint(x:13.0,y:12.65))
            path.curve(to:NSPoint(x:11.65,y:13.75),controlPoint1:NSPoint(x:13.0,y:13.35),controlPoint2:NSPoint(x:12.5,y:13.75))
            path.line(to:NSPoint(x:2.9,y:13.75))
            path.curve(to:NSPoint(x:1.5,y:12.35),controlPoint1:NSPoint(x:2.05,y:13.75),controlPoint2:NSPoint(x:1.5,y:13.2))
            path.line(to:NSPoint(x:1.5,y:4.25))
            path.line(to:NSPoint(x:9.25,y:4.25))
            path.stroke()
            NSBezierPath(roundedRect:NSRect(x:0,y:1.9,width:10.0,height:1.65),xRadius:0.82,yRadius:0.82).fill()
            let tablet=NSBezierPath(roundedRect:NSRect(x:11.75,y:2.5,width:6.5,height:8.25),xRadius:1.3,yRadius:1.3)
            tablet.lineWidth=1.45
            tablet.stroke()
            NSBezierPath(roundedRect:NSRect(x:13.75,y:3.9,width:2.5,height:0.95),xRadius:0.475,yRadius:0.475).fill()
            return true
        }
        image.isTemplate=true
        image.accessibilityDescription="MorkSidePad 设置"
        return image
    }
}
