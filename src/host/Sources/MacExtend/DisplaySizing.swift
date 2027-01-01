import Foundation
import CoreGraphics

// A screen's logical points per physical mm are independent of HiDPI backing,
// Android's density override and the encoder resolution.
struct PadDesktop:Equatable, Hashable {
    let width:Int, height:Int
    init(_ width:Int,_ height:Int){self.width=width;self.height=height}
    // CoreGraphics may report a slightly different physical width for
    // different scaled modes on the same built-in display. This can move
    // the rounded tablet size by a point. Prefer the exact available size.
    func nearestRegistered(in sizes:[Self])->Self? {
        if sizes.contains(self){return self}
        return sizes.filter{
            abs($0.width-width)<=1 && abs($0.height-height)<=1 &&
            abs(Double($0.width)/Double(width)-1)<0.0011 &&
            abs(Double($0.height)/Double(height)-1)<0.0011
        }.min {a,b in
            let x=abs(a.width-width)+abs(a.height-height), y=abs(b.width-width)+abs(b.height-height)
            return x==y ? (a.width,a.height)<(b.width,b.height):x<y
        }
    }
    func oriented(_ portrait:Bool)->(Int,Int) {
        portrait ? (height,width):(width,height)
    }
}

enum DisplaySizing {
    // The Pad 6 Pro panel reports its dpi in portrait order (x=short, y=long).
    // Using the two measured axes avoids rounding the entire panel to 309 dpi.
    static let panelMM=CGSize(width:25.4*2880/309.049,height:25.4*1800/308.918)
    static let pixels=PadDesktop(2880,1800)
    static func isPanel(_ w:Int,_ h:Int)->Bool {max(w,h)==pixels.width && min(w,h)==pixels.height}

    static func desktop(pointsPerMM value:Double)->PadDesktop? {
        guard value.isFinite,value>0,value<=12 else{return nil}
        let x=Int((panelMM.width*value).rounded()),y=Int((panelMM.height*value).rounded())
        // Keep the desktop usable even on a large, low-density external monitor.
        guard x>=768,y>=480,x<=pixels.width,y<=pixels.height else{return nil}
        return PadDesktop(x,y)
    }

    // At the 2x reference setting the two PROLED XDR panels are 127 pt/inch.
    static let touch=desktop(pointsPerMM:254/2/25.4)!
    static func referenceDisplay()->CGDirectDisplayID? {
        var list=[CGDirectDisplayID](repeating:0,count:32), count:UInt32=0
        guard CGGetActiveDisplayList(UInt32(list.count),&list,&count) == .success else{return nil}
        let active=list.prefix(Int(count))
        if let builtin=active.first(where:{CGDisplayIsBuiltin($0) != 0}) {return builtin}
        let main=CGMainDisplayID()
        guard active.contains(main),CGDisplayIsInMirrorSet(main)==0,
              !(CGDisplayVendorNumber(main)==0x4D45 && CGDisplayModelNumber(main)==0x0606) else{return nil}
        return main
    }
    static func match(_ logicalWidth:Int,_ widthMM:Double)->PadDesktop? {
        guard widthMM.isFinite,widthMM>0,logicalWidth>0 else{return nil}
        // Width also works when a menu-bar/notch strip is excluded from a mode.
        return desktop(pointsPerMM:Double(logicalWidth)/widthMM)
    }
    static var current:PadDesktop? {
        guard let id=referenceDisplay(),let m=CGDisplayCopyDisplayMode(id) else{return nil}
        return match(m.width,CGDisplayScreenSize(id).width)
    }
    static func candidates()->[PadDesktop] {
        var sizes=[touch]
        guard let id=referenceDisplay() else{return sizes}
        let width=CGDisplayScreenSize(id).width
        if let m=CGDisplayCopyDisplayMode(id),let same=match(m.width,width),!sizes.contains(same){sizes.append(same)}
        // Register each MacBook UI size once so a change only needs a short
        // mode switch, without disconnecting USB or moving other displays.
        if CGDisplayIsBuiltin(id) != 0 {
            let opts=[kCGDisplayShowDuplicateLowResolutionModes:true] as CFDictionary
            let modes=CGDisplayCopyAllDisplayModes(id,opts) as? [CGDisplayMode] ?? []
            for m in modes where sizes.count<16 {
                if let choice=match(m.width,width),!sizes.contains(choice){sizes.append(choice)}
            }
        }
        return sizes
    }
}

/// Dimensions are negotiated by the receiver, independent of Android's UI density.
/// The validated Xiaomi panel retains its measured two-axis calibration.
struct PadPanel: Equatable {
    let pixels: PadDesktop
    let dpi: Int
    let millimeters: CGSize
    static let xiaomi = PadPanel(width:2880,height:1800,dpi:309)!

    init?(width:Int,height:Int,dpi:Int) {
        guard (320...4096).contains(width),(320...4096).contains(height),
              width*height<=4096*2560,width.isMultiple(of:2),height.isMultiple(of:2),
              (70...1000).contains(dpi) else{return nil}
        self.dpi=dpi
        pixels=PadDesktop(max(width,height),min(width,height))
        if DisplaySizing.isPanel(width,height) && dpi==309 {
            millimeters=DisplaySizing.panelMM
        } else {
            let mm=25.4/Double(dpi)
            millimeters=CGSize(width:Double(pixels.width)*mm,height:Double(pixels.height)*mm)
        }
    }

    func logical(pointsPerMM:Double)->PadDesktop? {
        guard pointsPerMM.isFinite,pointsPerMM>0,pointsPerMM<=12 else{return nil}
        let w=Int((millimeters.width*pointsPerMM).rounded())
        let h=Int((millimeters.height*pointsPerMM).rounded())
        guard w>=640,h>=360,w<=pixels.width,h<=pixels.height else{return nil}
        return PadDesktop(w,h)
    }
    func scaled(_ factor:Double)->PadDesktop {
        PadDesktop(Int((Double(pixels.width)/factor).rounded()),Int((Double(pixels.height)/factor).rounded()))
    }
    var touch:PadDesktop {logical(pointsPerMM:5) ?? scaled(1.5)}
    func match(_ width:Int,_ mm:Double)->PadDesktop? {
        guard mm.isFinite,mm>0,width>0 else{return nil}
        return logical(pointsPerMM:Double(width)/mm)
    }
    var current:PadDesktop? {
        guard let id=DisplaySizing.referenceDisplay(),let m=CGDisplayCopyDisplayMode(id) else{return nil}
        return match(m.width,CGDisplayScreenSize(id).width)
    }
    func candidates()->[PadDesktop] {
        var sizes=[touch]
        guard let id=DisplaySizing.referenceDisplay() else{return sizes}
        let width=CGDisplayScreenSize(id).width
        if let current,!sizes.contains(current){sizes.append(current)}
        if CGDisplayIsBuiltin(id) != 0 {
            let opts=[kCGDisplayShowDuplicateLowResolutionModes:true] as CFDictionary
            for mode in CGDisplayCopyAllDisplayModes(id,opts) as? [CGDisplayMode] ?? [] where sizes.count<16 {
                if let sized=match(mode.width,width),!sizes.contains(sized){sizes.append(sized)}
            }
        }
        return sizes
    }
}
