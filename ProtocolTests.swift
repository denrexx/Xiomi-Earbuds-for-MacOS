import Foundation
func hex(_ s:String) -> Bytes { stride(from:0,to:s.count,by:2).map { UInt8(s.dropFirst($0).prefix(2),radix:16)! } }
for (input,expected) in [
("9762e8a1836d32cc4b7b8605c553545f","f7fe2d0211bab715efe4c33ac740574d"),
("385c2aecb03bfb32af3c54ec18db5c02","99a16782b8e05df000099bc2cb3417bf"),
("acbb8a57b2d58c8aa24d2fb232cbddb7","e696a4c36f460b55ca6f5b8fb0a4c7f8")] {
    precondition(BudsAuth.response(hex(input)) == hex(expected))
}
let curve = [-6,6,0,-1,2,3,1,0,5,-4]
precondition(EQ.parse(EQ.curve(curve)) == curve)
var d = Decoder()
let bytes = Packet(flags:196,op:8,seq:4,body:[2,4,1]).bytes
precondition(bytes == hex("fedcbac408000404020401ef"))
let stream = [0,12] + bytes + hex("fedcba04f30006000303000715ef")
let result = stream.flatMap { d.push([$0]) }
precondition(result.count==2 && result.last!.body == [3,0,7,21])
print("OK: 3 authentication vectors, EQ, ANC, stream framing")
if let file = CommandLine.arguments.dropFirst().first {
    let rows = try String(contentsOfFile:file,encoding:.utf8).split(separator:"\n")
    for row in rows {
        let v = row.split(separator:" ")
        precondition(BudsAuth.response(hex(String(v[0]))) == hex(String(v[1])))
    }
    print("OK: \(rows.count) Linux cross-platform tests")
}
for i in EQ.hz.indices {
    precondition(abs(Response.gain(Double(EQ.hz[i]),curve)-Double(curve[i]))<1e-8)
}
for steep in [false,true] {
    precondition(abs(Response.hpf(90,cutoff:90,steep:steep,rate:48000)+3.0103)<0.001)
}
print("OK: 10 band anchors and both cutoff responses")
