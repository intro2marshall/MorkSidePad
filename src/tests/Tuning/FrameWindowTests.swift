import Foundation

@main enum FrameWindowTests {
    static func main() {
        var two = FrameWindow<Int>()
        precondition(two.push(1)==1 && two.push(2)==2)
        for i in 3...1000 { precondition(two.push(i)==nil) }
        precondition(two.replaced==997 && two.inFlight==2)
        precondition(two.finished()==1000)
        precondition(two.finished()==nil && two.finished()==nil && two.inFlight==0)
        precondition(two.push(1001)==1001)
        precondition(two.push(1002)==1002 && two.push(1003)==nil)
        two.close()
        precondition(two.finished()==nil && two.finished()==nil && two.push(1004)==nil)
        for capacity in 1...4 {
            var gate = FrameWindow<Int>(capacity:capacity)
            var last = 0, encoded = 0
            func accept(_ next: Int?) {
                guard let next else { return }
                precondition(next > last && gate.inFlight <= capacity)
                last = next; encoded += 1
            }
            for i in 1...50000 {
                if i%3 != 0 { accept(gate.finished()) }
                if i%7 == 0 { accept(gate.finished()) }
                accept(gate.push(i))
            }
            while gate.inFlight > 0 { accept(gate.finished()) }
            precondition(last==50000 && encoded + gate.replaced == last)
        }
        print("PASS 200000 input frames, ordered output, bounded pipeline and last change kept after saturation, stop cancels pending work")
    }
}
