import Foundation

// Only fed from AppKit direct touches on the tablet panel. Normalized axes
// have the top-left corner at (0,0), the same convention as the Android view.
struct TouchProof {
    static let marks=[CGPoint(x:0.395,y:0.414),CGPoint(x:0.605,y:0.586)]
    var aspect:CGFloat=1.6
    private(set) var step=0
    private var tap=false
    private var spread:CGFloat?
    private var expanded=false
    private var reject=false
    private(set) var peak=0
    var complete:Bool{step==3}
    var instruction:String{
        switch step {
        case 0:return "轻点左上方的圆点"
        case 1:return "轻点右下方的圆点"
        case 2:return "两指按住圆点，向两侧拉开再松手"
        default:return "测试通过，请在 Mac 上确认启用"
        }
    }
    private func close(_ a:CGPoint,_ b:CGPoint)->Bool{hypot((a.x-b.x)*aspect,a.y-b.y)<0.055}
    mutating func receive(_ fingers:[CGPoint],began:Bool=false,cancelled:Bool=false){
        guard !complete else{return}
        if cancelled || fingers.isEmpty {
            if !cancelled && !reject && ((step<2 && tap)||(step==2 && expanded)){step+=1}
            reject=false;tap=false;expanded=false;spread=nil
            return
        }
        peak=max(peak,fingers.count)
        guard fingers.allSatisfy({$0.x.isFinite && $0.y.isFinite && (0.32...0.68).contains($0.x) && (0.31...0.69).contains($0.y)}) else{reject=true;return}
        if step<2 {
            if fingers.count != 1 || !close(fingers[0],Self.marks[step]){reject=true}
            else if began {tap=true}
            return
        }
        if fingers.count>2{reject=true}
        guard fingers.count==2 else{return}
        let a=fingers[0],b=fingers[1]
        let gap=hypot(a.x-b.x,(a.y-b.y)/aspect)
        if !close(CGPoint(x:(a.x+b.x)/2,y:(a.y+b.y)/2),CGPoint(x:0.5,y:0.5)){reject=true}
        if let start=spread {
            if gap>start+0.048{expanded=true}
        }else if began{
            if !(0.04...0.185).contains(gap){reject=true}
            spread=gap
        }
    }
}
