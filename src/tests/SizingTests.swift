import Foundation
import CoreGraphics

@main struct SizingTests {
    static func main() {
        let base=290.5284237303463
        let current=DisplaySizing.match(1710,base)!
        let settled=DisplaySizing.match(1470,290.5680890213191)!
        let before=DisplaySizing.match(1470,base)!
        precondition(settled==PadDesktop(1197,749) && before==PadDesktop(1198,749))
        precondition(settled.nearestRegistered(in:[before,current])==before)
        precondition(settled.nearestRegistered(in:[before,current,settled])==settled)
        precondition(settled.nearestRegistered(in:[current,PadDesktop(1199,749)])==nil)
        precondition(PadDesktop(800,450).nearestRegistered(in:[PadDesktop(801,451)])==nil)
        precondition(current==PadDesktop(1393,871))
        precondition(current.oriented(true)==(871,1393))
        precondition(DisplaySizing.touch==PadDesktop(1184,740))
        precondition(DisplaySizing.touch.oriented(true)==(740,1184))
        precondition(DisplaySizing.match(0,base)==nil && DisplaySizing.match(1710,0)==nil)
        precondition(DisplaySizing.match(1710,.nan)==nil)
        precondition(DisplaySizing.match(1710,.infinity)==nil)
        precondition(DisplaySizing.desktop(pointsPerMM:.infinity)==nil)
        precondition(DisplaySizing.isPanel(2880,1800) && DisplaySizing.isPanel(1800,2880))
        precondition(!DisplaySizing.isPanel(1920,1200))
        precondition(Config.parse(["--touch-reference"]).sizing == .touch)
        precondition(Config.parse(["--match-main"]).sizing == .main)
        precondition(Config.parse(["--scale","1.5"]).sizing == .manual)
        precondition(Config.parse(["--native-points"]).nativePoints)
        for w in [960,1024,1280,1470,1710,1920,2048,2560] {
            let m=DisplaySizing.match(w,base)!
            let r=base/Double(w)
            let deltaX=64*abs(DisplaySizing.panelMM.width/Double(m.width)-r)
            let deltaY=64*abs(DisplaySizing.panelMM.height/Double(m.height)-r)
            precondition(deltaX<0.021 && deltaY<0.021)
            print("Mac width \(w) → \(m.width) × \(m.height), maximum 64 pt difference \(String(format:"%.4f",max(deltaX,deltaY))) mm")
        }
        let modes=DisplaySizing.candidates()
        print("Available",modes.map{"\($0.width)×\($0.height)"})
        precondition(Set(modes).count==modes.count && modes.contains(DisplaySizing.touch))
        if let reference=DisplaySizing.current{precondition(modes.contains(reference))}
        print("PASS matching, orientation, all built-in widths, invalid metrics, profile flags.")
    }
}
