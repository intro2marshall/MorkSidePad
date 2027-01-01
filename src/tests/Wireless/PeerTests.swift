let prefixBytes=Array("PAD1".utf8)
let pinBytes=[UInt8](repeating:0x02,count:32)
let destination:[UInt8]=[192,168,1,3,186,230]
let baseline=prefixBytes+pinBytes+destination
let example=try LANPeer.unpack(baseline)
precondition(example.address=="192.168.1.3" && example.port==47846 && example.service=="padside-020202020202")
var checks=1
for i in 0...80 where i != baseline.count {
    let bytes=Array(baseline.prefix(i))+[UInt8](repeating:0,count:max(0,i-baseline.count))
    precondition((try? LANPeer.unpack(bytes)) == nil)
    checks+=1
}
for range in [0..<4,4..<36,36..<40,40..<42]{
    var bytes=baseline
    bytes.replaceSubrange(range,with:[UInt8](repeating:0,count:range.count))
    precondition((try? LANPeer.unpack(bytes)) == nil)
    checks+=1
}
for item in ["8.8.8.8","172.32.0.1","224.0.0.1","127.0.0.1","192.168.0.001","10.0.0.0.1","10.0.0.a","10.0.0.256","localhost","example.local","::1","0.0.0.0"]{
    precondition(!LANPeer(address:item,port:47846,fingerprint:Data(pinBytes)).valid)
    checks+=1
}
print("PASS USB pairing packet and private-address validation:",checks)
