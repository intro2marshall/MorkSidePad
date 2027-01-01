import Foundation
import CoreGraphics

/// Pixel-independent coordinates match the Xiaomi Pad in landscape (1152 x 720 dp).
/// The same geometry draws and hit-tests the board. No fixed display IDs or scale
/// assumptions enter the input path.
struct PadKeyboardDock {
    static let width:CGFloat=1152
    static let standardHeight:CGFloat=375
    let top:CGFloat
    let height:CGFloat
    init(tapY:UInt16){
        let y=CGFloat(tapY)/65535*720
        // Leave the touched control visible. At mid-screen a slightly shorter
        // board still provides at least 48 dp per row.
        if y<=360 {
            height=min(Self.standardHeight,720-y-19)
            top=720-height
        } else {
            top=30
            height=min(Self.standardHeight,y-top-12)
        }
    }
    var usbRows:ClosedRange<UInt16> {
        let first=Int(ceil(top*65535/720))
        let last=Int(ceil((top+height)*65535/720))-1
        return UInt16(clamping:first)...UInt16(clamping:last)
    }
    func position(_ x:UInt16,_ y:UInt16)->CGPoint {
        CGPoint(x:CGFloat(x)*Self.width/65535,y:CGFloat(y)*720/65535-top)
    }
    func covers(_ x:UInt16,_ y:UInt16)->Bool {
        let p=position(x,y)
        return p.y>=0 && p.y<height
    }
    func panelFrame(screen:CGRect)->CGRect {
        CGRect(x:screen.minX,y:screen.maxY-(top+height)*screen.height/720,
               width:screen.width,height:height*screen.height/720)
    }
}

struct PadKeyFace:Equatable {
    enum Style {case letter, modifier, space, item, selected, tool, toggle}
    let key:PadKey
    let label:String
    let hint:String
    let icon:String
    let rect:CGRect
    let style:Style
    init(_ key:PadKey,_ label:String,_ rect:CGRect,_ style:Style = .letter,
         hint:String="",icon:String="") {
        self.key=key;self.label=label;self.rect=rect;self.style=style;self.hint=hint;self.icon=icon
    }
}

struct PadKeyGrid {
    let height:CGFloat
    let deck:CGRect
    private(set) var faces=[PadKeyFace]()
    private(set) var pages=1
    let stripTop,rowTop,rowHeight:CGFloat
    private let margin:CGFloat=35, step:CGFloat=81
    func hit(_ point:CGPoint)->PadKeyFace?{faces.first{$0.rect.contains(point)}}
    static let w:CGFloat=1152
    init(_ state:PadComposition,height:CGFloat) {
        self.height=height
        let compact=max(0,min(1,(375-height)/57))
        stripTop=0
        deck=CGRect(x:0,y:0,width:Self.w,height:height)
        rowTop=70-compact*9
        rowHeight=max(48,(height-rowTop-25+compact*12)/4)
        if !state.raw.isEmpty {
            candidateStrip(state)
            if state.expanded && !state.choices.isEmpty {return}
        }else{idleStrip(state)}
        switch state.page {
        case .letters:
            if state.isNine{nineRows()}else{letters(state)}
        case .numbers: numbers(state)
        case .symbols: symbols(state)
        case .emoji: emoji(state)
        }
        bottom(state)
    }
    private mutating func idleStrip(_ state:PadComposition) {
        let y=stripTop+1,h=rowTop-y-1
        func cell(_ x:CGFloat,_ w:CGFloat)->CGRect{CGRect(x:x,y:y,width:w,height:h)}
        faces.append(.init(.layout,state.layout.title,cell(33,158),.toggle,icon:"keyboard"))
        let suggested=state.suggestions
        let symbols = state.chinese ? ["。","，","？","！","、","：","…","～"] : [".",",","?","!","@","/",":","-"]
        let marks=suggested+symbols.prefix(8-suggested.count)
        for (idx,c) in marks.enumerated(){
            faces.append(.init(.character(c),c,cell(215+82*CGFloat(idx),82),.tool))
        }
        faces.append(.init(.left,"光标左移",cell(889,69),.tool,icon:"chevron.left"))
        faces.append(.init(.right,"光标右移",cell(958,69),.tool,icon:"chevron.right"))
        faces.append(.init(.cancel,"收起键盘",cell(1041,79),.tool,icon:"keyboard.chevron.compact.down"))
    }
    private mutating func candidateStrip(_ s:PadComposition){
        let y=stripTop+1,h=rowTop-y-1
        let side=CGRect(x:979,y:y,width:70,height:h)
        faces.append(.init(.cancel,"收起键盘",CGRect(x:1053,y:y,width:72,height:h),.tool,icon:"keyboard.chevron.compact.down"))
        if s.choices.isEmpty {
            faces.append(.init(.literal,"输入原文  "+s.raw,CGRect(x:32,y:y,width:937,height:h),.item))
            faces.append(.init(.erase,"删除",side,.tool,icon:"delete.left"))
            return
        }
        faces.append(.init(.expand,s.expanded ? "收起候选":"展开候选",side,.tool,icon:s.expanded ? "chevron.up":"chevron.down"))
        func cellWidth(_ text:String)->CGFloat{min(998,max(77,CGFloat(text.count)*26+32))}
        if !s.expanded {
            var x:CGFloat=33
            for (i,c) in s.choices.enumerated(){
                let w=cellWidth(c.text)
                if x+w>975{break}
                faces.append(.init(.choose(i),c.text,CGRect(x:x,y:y,width:w,height:h),i==0 ? .selected:.item))
                x+=w
            }
        }else{
            faces.append(.init(.literal,"输入原文",CGRect(x:35,y:y,width:168,height:h),.item))
            var groups=[[PadKeyFace]()]
            var x:CGFloat=35,r=0
            for (i,c) in s.choices.enumerated(){
                let w=cellWidth(c.text)
                if x+w>1027 {x=35;r+=1}
                if r==4{r=0;groups.append([])}
                let rect=CGRect(x:x,y:rowTop+CGFloat(r)*rowHeight,width:min(w,992),height:rowHeight)
                groups[groups.count-1].append(.init(.choose(i),c.text,rect,i==0 ? .selected:.item))
                x+=w
            }
            pages=groups.count
            let index=min(pages-1,s.candidatePage)
            faces+=groups[index]
            if index>0 {faces.append(.init(.previous,"上一页",CGRect(x:1040,y:rowTop,width:78,height:rowHeight*2),.modifier,icon:"arrow.up"))}
            if index+1<pages {faces.append(.init(.next,"下一页",CGRect(x:1040,y:rowTop+rowHeight*2,width:78,height:rowHeight*2),.modifier,icon:"arrow.down"))}
        }
    }
    private func rect(_ x:CGFloat,_ row:Int,_ width:CGFloat)->CGRect{
        CGRect(x:x,y:rowTop+CGFloat(row)*rowHeight,width:width,height:rowHeight)
    }
    private mutating func letters(_ s:PadComposition){
        let split=s.layout == .split
        let pitch=split ? step:(Self.w-2*margin)/10
        let hints=["q":"1","w":"2","e":"3","r":"4","t":"5","y":"6","u":"7","i":"8","o":"9","p":"0",
                   "a":"-","s":"/","d":":","f":";","g":"(","h":")","j":"~","k":"“","l":"”",
                   "z":"@","x":"!","c":"#","v":"、","b":"?","n":"…","m":"."]
        let rows=split ? [("qwert","yuiop"),("asdfg","ghjkl"),("zxcv","vbnm")]:
                         [("qwertyuiop",""),("asdfghjkl",""),("zxcvbnm","")]
        for (row,pair) in rows.enumerated(){
            let inset:CGFloat=[0,0.5,1.5][row]
            for (right,chars) in [pair.0,pair.1].enumerated() {
                let first=right==0 ? margin+inset*pitch:Self.w-margin-(CGFloat(chars.count)+inset)*pitch
                for (idx,letter) in chars.enumerated() {
                    let text=String(letter)
                    let cap=(s.chinese || s.shift != .off) ? text.uppercased():text
                    faces.append(.init(.character(text),cap,rect(first+CGFloat(idx)*pitch,row,pitch),.letter,hint:hints[text] ?? ""))
                }
            }
        }
        special(.shift,s.shift == .locked ? "锁定大写":"切换大写",margin,2,pitch*1.5,
                s.shift == .off ? "shift":s.shift == .locked ? "capslock.fill":"shift.fill")
        special(.erase,"删除",Self.w-margin-1.5*pitch,2,pitch*1.5,"delete.left")
    }
    private mutating func nineRows(){
        let groups=["","ABC","DEF","GHI","JKL","MNO","PQRS","TUV","WXYZ"]
        for n in 0..<9{
            let x=CGFloat(n%3)*197+280
            let face=rect(x,n/3,197)
            if n==0 {faces.append(.init(.apostrophe,"分词",face,.modifier,hint:"1"))}
            else {faces.append(.init(.character(String(n+1)),groups[n],face,hint:String(n+1)))}
        }
        for (row,text) in ["，","。","？"].enumerated(){
            faces.append(.init(.character(text),text,rect(115,row,149)))
        }
        special(.erase,"删除",888,0,149,"delete.left")
        special(.literal,"原文",888,1,149)
        special(.layout,"分离键盘",888,2,149)
    }
    private mutating func special(_ key:PadKey,_ text:String,_ x:CGFloat,_ row:Int,_ w:CGFloat,_ icon:String=""){
        faces.append(.init(key,text,rect(x,row,w),.modifier,icon:icon))
    }
    private mutating func basicRow(_ list:[String],_ row:Int,side:Bool=false){
        let w=(Self.w-2*margin)/10
        for (idx,text) in list.enumerated(){
            let start=side ? 1.5:CGFloat(10-list.count)/2
            faces.append(.init(.character(text),text,rect(margin+(start+CGFloat(idx))*w,row,w)))
        }
    }
    private mutating func numbers(_ s:PadComposition){
        basicRow(Array("1234567890").map(String.init),0)
        basicRow(["-","/",":",";","(",")","¥","@","&","\""],1)
        symbolBottom(.symbols,"#+=",[".",",","?","!","'","%","+"])
    }
    private mutating func symbols(_ s:PadComposition){
        basicRow(["[","]","{","}","#","%","^","*","+","="],0)
        basicRow(["_","\\","|","~","<",">","$","€","£","·"],1)
        symbolBottom(.numbers,"123",["…","—","「","」","《","》","、"])
    }
    private mutating func symbolBottom(_ key:PadKey,_ label:String,_ chars:[String]) {
        let w=(Self.w-2*margin)/10
        special(key,label,margin,2,w*1.5)
        basicRow(chars,2,side:true)
        special(.erase,"删除",Self.w-margin-w*1.5,2,w*1.5,"delete.left")
    }
    private mutating func emoji(_ s:PadComposition){
        let items=PadComposition.emojiPages[s.emojiPage]
        for row in 0..<3 {basicRow(Array(items[(row*10)..<(row*10+10)]),row)}
    }
    private mutating func bottom(_ s:PadComposition){
        let split=s.layout == .split && s.page == .letters
        special(s.page == .letters ? .numbers:.letters,s.page == .letters ? "123":"ABC",margin,3,160)
        let em=s.page == .emoji
        special(em ? .moreEmoji:.emoji,em ? "更多表情":"表情",195,3,81,em ? "arrow.right.circle":"face.smiling")
        let comma=s.chinese ? "，":","
        let segment=s.chinese && !s.raw.isEmpty && s.page == .letters
        faces.append(.init(segment ? .apostrophe:.character(comma),segment ? "分词":comma,rect(276,3,81),.letter,hint:segment ? "":"。"))
        if split {
            faces.append(.init(.space,"空格",rect(357,3,122),.space,icon:"space"))
            faces.append(.init(.space,"空格",rect(673,3,203),.space,icon:"space"))
        }else{
            faces.append(.init(.space,"空格",rect(357,3,em ? 415:519),.space,icon:"space"))
        }
        if em {special(.erase,"删除",772,3,104,"delete.left")}
        faces.append(.init(.language,s.chinese ? "中 / 英":"英 / 中",rect(876,3,81),.letter))
        special(.enter,s.raw.isEmpty ? "回车":"原文",957,3,160,s.raw.isEmpty ? "return":"")
    }
}
