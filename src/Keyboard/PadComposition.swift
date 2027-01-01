import Foundation

enum PadKeyboardLayout:String,CaseIterable {
    case split, full, nine
    var title:String {
        switch self {case .split:return "左右分离";case .full:return "全键盘";case .nine:return "九宫格"}
    }
    static let preference="padside.keyboardLayout"
    static let source="padside.keyboardSource"
    static var preferred:Self {Self(rawValue:UserDefaults.standard.string(forKey:preference) ?? "") ?? .split}
    static var onMac:Bool {UserDefaults.standard.string(forKey:source) != "tablet"}
}

enum PadKey:Equatable {
    case character(String), choose(Int), next, previous, expand, literal
    case space, erase, shift, language, numbers, symbols, emoji, moreEmoji, letters
    case apostrophe, layout, left, right, cancel, enter
}

/// Only unconverted phonetics live on the keyboard. Each accepted candidate
/// or literal produces a single operation on the original Mac editor.
struct PadComposition {
    enum Page {case letters, numbers, symbols, emoji}
    enum Effect:Equatable {case paint, cancel, edit(PadEdit)}
    enum Shift {case off, once, locked}
    let lexicon:PadPinyin
    private(set) var layout:PadKeyboardLayout
    private(set) var chinese=true, shift=Shift.off, page=Page.letters
    private(set) var raw=""
    private var context="",emission=""
    private(set) var choices=[PadPinyin.Choice]()
    private(set) var expanded=false, candidatePage=0, emojiPage=0
    private(set) var warning=""
    private var lastShift:TimeInterval = -.infinity
    mutating func discardWithMessage(_ message:String) {
        context="";emission="";raw="";choices=[];expanded=false
        candidatePage=0;warning=message
    }
    static let emojiPages=[
        ["😀","😄","😁","😂","🥹","😊","😅","🤣","🙂","🙃","😉","🥰","😘","😍","😎","😭","😢","😔","🤔","🙄","🤗","😴","😳","😮","🥳","👍","🙏","👏","👌","👋"],
        ["❤️","💙","💚","🧡","💜","✨","🔥","🎉","💪","🤝","💯","✅","👏🏻","🌷","☀️","🌙","☕️","🍎","🍰","🎂","💡","💻","📱","🎧","🐱","🐶","🐼","🚀","✈️","🌏"]
    ]
    init(lexicon:PadPinyin,layout:PadKeyboardLayout = .split) {
        self.lexicon=lexicon;self.layout=layout
    }
    // Only the last two committed characters feed local suggestions.
    // Never read the destination control, learn from input or persist a history.
    private static let following:[String:[String]]=[
        "你好":["呀","啊","👋"],"谢谢":["你","大家","🙏"],"收到":["了","谢谢","👌"],
        "今天":["晚上","下午","天气"],"明天":["早上","上午","见"],"晚上":["好","见","有空"],
        "早上":["好","见","几点"],"下午":["好","见","几点"],"我们":["一起","可以","明天"],
        "帮我":["看看","打开","测试"],"小米":["平板","手机","电脑"],"无线":["连接","副屏","网络"],
        "有线":["连接","模式","网络"],"键盘":["布局","输入","设置"],"拼音":["输入法","键盘","选词"],
        "副屏":["上","显示","连接"],"输入":["法","框","中文"],"触控":["板","设置","模式"]
    ]
    var suggestions:[String] {
        guard chinese,page == .letters,raw.isEmpty,context.count==2 else{return []}
        return Self.following[context] ?? []
    }
    var isNine:Bool {chinese && layout == .nine && shift == .off}
    var reading:String {
        guard !raw.isEmpty,let first=choices.first,first.used==raw.utf8.count else{return raw}
        let flat=first.reading.replacingOccurrences(of:"'",with:"")
        if raw.first?.isNumber==true {return first.reading+"   "+raw}
        let typed=raw.replacingOccurrences(of:"'",with:"")
        guard flat.hasPrefix(typed),!raw.hasSuffix("'") else{return raw}
        var seen=0, display=""
        for c in first.reading {
            if seen>=typed.count {break}
            display.append(c)
            if c != "'" {seen+=1}
        }
        return display
    }
    private mutating func update(){
        choices=raw.isEmpty ? [] : lexicon.candidates(raw)
        expanded=false;candidatePage=0
    }
    @discardableResult private mutating func append(_ text:String)->Bool {
        let next=emission+text
        guard !text.isEmpty,next.utf16.count<=1024,next.utf8.count<=4096,
              !text.unicodeScalars.contains(where:{ $0.value<32 || (127...159).contains($0.value) }) else {
            warning="这段文字太长"
            return false
        }
        emission=next
        return true
    }
    private mutating func pick(_ index:Int)->Bool {
        guard choices.indices.contains(index) else{return false}
        let choice=choices[index]
        guard append(choice.text) else{return false}
        raw.removeFirst(choice.used)
        update()
        return true
    }
    private mutating func finish(literal:Bool=false)->Bool {
        if raw.isEmpty{return true}
        if literal || choices.first?.used != raw.utf8.count {
            guard append(raw) else{return false}
            raw="";update()
            return true
        }
        return pick(0)
    }
    private mutating func compose(_ s:String) {
        guard raw.utf8.count+s.utf8.count<=PadPinyin.maxKeys else{
            warning="请先选择候选词";return
        }
        raw+=s;update()
    }
    private mutating func returnToLetters(){
        expanded=false;candidatePage=0;page = .letters;shift = .off
    }
    mutating func apply(_ key:PadKey,time:TimeInterval=ProcessInfo.processInfo.systemUptime)->Effect {
        warning=""
        switch key {
        case .cancel: return .cancel
        case .enter:
            // Return with a pending spelling only accepts that spelling.
            // Never dispatch a Return as a side effect of selecting a word.
            if raw.isEmpty {context="";return .edit(.enter)}
            _=finish(literal:true)
        case .choose(let idx): _=pick(idx)
        case .literal: _=finish(literal:true)
        case .expand:
            if !choices.isEmpty {expanded.toggle();candidatePage=0}
        case .next: if expanded {candidatePage+=1}
        case .previous: candidatePage=max(0,candidatePage-1)
        case .space:
            if !raw.isEmpty {_=finish()}else{append(" ")}
        case .erase:
            if !raw.isEmpty {raw.removeLast();update()}
            else {context="";return .edit(.erase)}
        case .left,.right:
            guard raw.isEmpty else{return .paint}
            context=""
            return .edit(key == .left ? .left:.right)
        case .shift:
            guard finish() else{break}
            switch shift {
            case .off: shift = .once
            case .once: shift = time-lastShift<=0.42 ? .locked:.off
            case .locked: shift = .off
            }
            lastShift=time
        case .language:
            guard finish(literal:true) else{break}
            chinese.toggle();returnToLetters()
        case .layout:
            guard finish() else{break}
            layout=layout == .split ? .full : layout == .full ? .nine:.split
            chinese=true;returnToLetters()
        case .numbers,.symbols,.emoji:
            guard finish() else{break}
            page=key == .numbers ? .numbers : key == .symbols ? .symbols:.emoji
            emojiPage=0;shift = .off
        case .moreEmoji: emojiPage=(emojiPage+1)%Self.emojiPages.count
        case .letters: returnToLetters()
        case .apostrophe:
            if chinese && !raw.isEmpty {if !raw.hasSuffix("'"){compose("'")}}
            else {append("'")}
        case .character(let s):
            guard let b=s.utf8.first,!s.isEmpty else{break}
            if page == .letters && chinese && shift == .off && s.utf8.count==1 &&
                (isNine ? (50...57).contains(b) : (97...122).contains(b)){
                compose(s)
            }else{
                guard finish() else{break}
                if append(shift == .off ? s : s.uppercased()),shift == .once {shift = .off}
            }
        }
        guard !emission.isEmpty else{return .paint}
        let text=emission
        emission=""
        context=String((context+text).suffix(2))
        return .edit(.text(text))
    }
}
