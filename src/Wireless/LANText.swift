import Foundation

/// Only the authenticated LAN bridge and the separate verified USB
/// channel handle these messages. The video host never interprets text. An offer is scoped to a single finger tap and connection.
protocol LANTextTarget:AnyObject {
    func begin(x:UInt16, y:UInt16, reply:@escaping (Bool)->Void)
    func insert(_ text:String, reply:@escaping (Bool)->Void)
    func dismiss()
}

/// One direct edit, bound to the field confirmed by a real tablet tap.
/// No general keycodes or modifiers are accepted from the receiver.
enum PadEdit:Equatable {
    case text(String), erase, left, right, enter

    static func decode(_ payload:Data)->PadEdit? {
        guard let kind=payload.first else{return nil}
        if kind==0 {
            guard let value=LANTextWire.validText(Data(payload.dropFirst())),
                  !value.contains("\n") else{return nil}
            return .text(value)
        }
        guard payload.count==1 else{return nil}
        switch kind {
        case 1:return .erase
        case 2:return .left
        case 3:return .right
        case 4:return .enter
        default:return nil
        }
    }
}

protocol PadDirectTarget:LANTextTarget {
    func directEdit(_ edit:PadEdit,reply:@escaping(Bool)->Void)
}

/// The optional Mac-hosted keyboard keeps the version-1 receiver. A hide reply
/// acknowledges every finger ticket without waking the Android input method.
/// Only the original, pinned Mac target may receive committed text.
protocol MacKeyboardTarget:LANTextTarget {
    var usesMacKeyboard:Bool {get}
    func beginKeyboard(x:UInt16,y:UInt16,finished:@escaping ()->Void)
    func coversKey(x:UInt16,y:UInt16)->Bool
    func pressKey(x:UInt16,y:UInt16)
}

enum LANTextWire {
    // Older tablets ignore PONG payloads. Send the capability indication
    // only after their first rendered frame so their normal video stays compatible.
    static let capability=Data([0x85,0,0,0,8])+Data("PSIME001".utf8)
    enum ResultCode:UInt8 {case hide=0, open=1, inserted=2, failed=3, direct=4}
    static func reply(_ id:UInt32,_ code:ResultCode)->Data {
        var value=id.bigEndian
        return Data([0x87,0,0,0,5])+withUnsafeBytes(of:&value){Data($0)}+Data([code.rawValue])
    }
    static func id(_ data:Data)->UInt32 {data.prefix(4).reduce(0){$0<<8 | UInt32($1)}}
    static func validText(_ bytes:Data)->String? {
        guard (1...4096).contains(bytes.count),let s=String(data:bytes,encoding:.utf8),
              s.utf16.count<=1024, !s.unicodeScalars.contains(where:{($0.value < 32 && $0.value != 10) || (127...159).contains($0.value)}) else{return nil}
        return s
    }
}

/// Check the request against the actual preceding one-finger tap. A mouse
/// click on the Mac never passes this path. No input content is logged.
struct LANFingerTap {
    private var start:TimeInterval?
    private var origin:(Int,Int)?
    private var up:Data?
    private var pressed:(UInt16,UInt16)?
    private var time:TimeInterval=0
    mutating func touch(_ body:Data,now:TimeInterval){
        up=nil;pressed=nil
        guard body.count==7,body[body.startIndex+2]==1 else { start=nil;origin=nil;return }
        let pos=body.suffix(4)
        let x=pos.prefix(2).reduce(0){$0<<8|Int($1)},y=pos.suffix(2).reduce(0){$0<<8|Int($1)}
        let action=body[body.startIndex]
        if action==0 {start=now; origin=(x,y);return}
        guard (action==1 || action==2), let began=start, let anchor=origin,
              now>=began, now-began<0.65,abs(x-anchor.0)<1250, abs(y-anchor.1)<1800 else {
            start=nil;origin=nil;return
        }
        if action==2 {
            start=nil;origin=nil;up=Data(pos);time=now
            pressed=(UInt16(anchor.0),UInt16(anchor.1))
        }
    }
    mutating func take(_ body:Data,now:TimeInterval)->(UInt16,UInt16)? {
        defer{up=nil;pressed=nil}
        guard body.count==8,LANTextWire.id(body)>0, let up,body.suffix(4)==up,now>=time,now-time<0.55 else{return nil}
        // Match the verified release on the wire, but probe the press
        // position used for the actual click by FingerMotion.tap.
        return pressed
    }
}

/// Used by both transports. A single offer can insert at most once. A late
/// callback from a different tap or link must not reopen a dismissed editor.
final class PadTextSession {
    private let queue:DispatchQueue
    private let textInput:LANTextTarget
    private let sendControl:(Data)->Void
    private var closed=false
    private var offerID:UInt32?
    private var opened=false
    private var committing=false
    private var editSerial:UInt32=0
    private var hosted=false
    private var consuming=false
    private var cycle:UInt64=0
    private var previousTicket:UInt32?
    private var sentRegion=false

    /// USB only. The paired receiver consumes contacts before native HID
    /// delivery. Keep the lease short so a dead host cannot strand the Pad.
    func updateUSBRegion(_ range:ClosedRange<UInt16>?) {
        guard !closed else{return}
        let enabled=hosted && offerID != nil && range != nil
        guard enabled || sentRegion else{return}
        sentRegion=enabled
        var id:UInt32=(enabled ? (offerID ?? 0):0).bigEndian
        var lo:UInt16=(enabled ? (range?.lowerBound ?? 0):0).bigEndian
        var hi:UInt16=(enabled ? (range?.upperBound ?? 0):0).bigEndian
        var frame=Data([0x88,0,0,0,8])
        withUnsafeBytes(of:&id){frame.append(contentsOf:$0)}
        withUnsafeBytes(of:&lo){frame.append(contentsOf:$0)}
        withUnsafeBytes(of:&hi){frame.append(contentsOf:$0)}
        sendControl(frame)
    }

    init(target:LANTextTarget,queue:DispatchQueue,send:@escaping (Data)->Void){
        self.textInput=target
        self.queue=queue
        self.sendControl=send
    }
    func stop(){closed=true;consuming=false;clearOffer()}

    // Capture the *entire* contact beginning on the keyboard. Never hand an
    // unmatched mouse-up, drag, or second-finger frame to the desktop. A tap
    // is still required separately via LANFingerTap.take on the release.
    func consumeContact(_ body:Data)->Bool {
        guard !closed,body.count==7,let action=body.first else{return false}
        if action==0 {
            let pos=body.suffix(4)
            let x=pos.prefix(2).reduce(UInt16(0)){$0<<8|UInt16($1)}
            let y=pos.suffix(2).reduce(UInt16(0)){$0<<8|UInt16($1)}
            consuming=hosted && (textInput as? MacKeyboardTarget)?.coversKey(x:x,y:y)==true
            if !consuming {newTouch()}
        }
        let captured=consuming
        if action==2 || action==3 {consuming=false}
        return captured
    }
    func newTouch(){
        guard !closed,let id=offerID else{return}
        clearOffer()
        sendControl(LANTextWire.reply(id,.hide))
    }
    private func clearOffer(){
        cycle &+= 1;hosted=false
        offerID=nil;opened=false;committing=false;editSerial=0
        textInput.dismiss()
    }

    func handle(_ type:UInt8,_ body:Data,press:(UInt16,UInt16)?=nil){
        guard !closed else{return}
        let id=LANTextWire.id(body)
        if type==11 {
            // Only the verified USB link accepts this exact 12-byte packet.
            // Never reinterpret a stale keyboard contact as a desktop tap.
            guard body.count==12,id != 0 else{return}
            let pos=body.dropFirst(4).prefix(4)
            let x=pos.prefix(2).reduce(UInt16(0)){$0<<8|UInt16($1)}
            let y=pos.suffix(2).reduce(UInt16(0)){$0<<8|UInt16($1)}
            guard hosted,offerID==LANTextWire.id(Data(body.suffix(4))),
                  let keyboard=textInput as? MacKeyboardTarget,keyboard.usesMacKeyboard,
                  keyboard.coversKey(x:x,y:y) else{
                sendControl(LANTextWire.reply(id,.hide));return
            }
            if let last=previousTicket {
                let distance=id &- last
                guard distance>0,distance<0x8000_0000 else{return}
            }
            previousTicket=id
            sendControl(LANTextWire.reply(id,.hide))
            keyboard.pressKey(x:x,y:y)
            return
        }
        if type==7 {
            guard body.count==8,id>0 else{return}
            let x=body.suffix(4).prefix(2).reduce(UInt16(0)){$0<<8|UInt16($1)}
            let y=body.suffix(2).reduce(UInt16(0)){$0<<8|UInt16($1)}
            let keyX=press?.0 ?? x,keyY=press?.1 ?? y
            if let keyboard=textInput as? MacKeyboardTarget,keyboard.usesMacKeyboard {
                if let last=previousTicket {
                    let distance=id &- last
                    guard distance>0,distance<0x8000_0000 else{return}
                }
                previousTicket=id
                sendControl(LANTextWire.reply(id,.hide))
                if hosted && keyboard.coversKey(x:keyX,y:keyY) {
                    keyboard.pressKey(x:keyX,y:keyY)
                    return
                }
                clearOffer()
                let stamp=cycle
                hosted=true;offerID=id
                keyboard.beginKeyboard(x:keyX,y:keyY){[weak self] in
                    self?.queue.async{[weak self] in
                        guard let self,!closed,hosted,cycle==stamp else{return}
                        clearOffer()
                    }
                }
                return
            }
            clearOffer()
            offerID=id
            textInput.begin(x:press?.0 ?? x,y:press?.1 ?? y){[weak self] active in
                self?.queue.async{[weak self] in
                    guard let self,!closed,offerID==id,!committing else{return}
                    opened=active
                    if !active {clearOffer()}
                    let mode:LANTextWire.ResultCode = textInput is PadDirectTarget ? .direct:.open
                    sendControl(LANTextWire.reply(id,active ? mode:.hide))
                }
            }
        } else if type==9 {
            // A v1 receiver can send Cancel for a just-acknowledged tap
            // while the next finger is already down. Host lifetime is instead
            // bound to focus, validated contacts, the pointer and the link.
            if !hosted && id==offerID {clearOffer()}
        } else if type==13 {
            guard !hosted,opened,id==offerID,body.count>=9,body.count<=4105,
                  let direct=textInput as? PadDirectTarget else{return}
            let serial=LANTextWire.id(Data(body.dropFirst(4)))
            guard serial>0,serial>editSerial else{return}
            guard serial==editSerial &+ 1,let edit=PadEdit.decode(Data(body.dropFirst(8))) else{
                clearOffer();sendControl(LANTextWire.reply(id,.failed));return
            }
            editSerial=serial
            let stamp=cycle
            direct.directEdit(edit){[weak self] ok in
                if !ok { self?.queue.async{[weak self] in
                    guard let self,!closed,cycle==stamp,id==offerID else{return}
                    clearOffer();sendControl(LANTextWire.reply(id,.failed))
                }}
            }
        } else if type==8 {
            guard !(textInput is PadDirectTarget),!hosted,id==offerID,opened,!committing else{return}
            guard let text=LANTextWire.validText(Data(body.dropFirst(4))) else {
                clearOffer();sendControl(LANTextWire.reply(id,.failed));return
            }
            committing=true
            textInput.insert(text){[weak self] accepted in
                self?.queue.async{[weak self] in
                    guard let self,!closed,id==offerID,committing else{return}
                    clearOffer()
                    sendControl(LANTextWire.reply(id,accepted ? .inserted:.failed))
                }
            }
        }
    }

}
