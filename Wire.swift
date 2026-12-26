// MIT adaptations of XiaomayEarbudsWin and redmi-buds-linux. See LICENSE-*.txt.
import Foundation
typealias Bytes = [UInt8]

enum BudsAuth {
    private static let matrix: [[Int]] = [
    [2,1,1,1,4,2,1,1,2,2,4,2,4,4,16,8],
    [2,1,1,1,4,2,1,1,1,1,2,1,2,2,8,4],
    [1,1,4,2,2,2,4,2,16,8,4,4,2,1,1,1],
    [1,1,4,2,1,1,2,1,8,4,2,2,2,1,1,1],
    [16,8,2,2,4,2,4,4,1,1,4,2,1,1,2,1],
    [8,4,1,1,2,1,2,2,1,1,4,2,1,1,2,1],
    [2,2,4,2,4,4,16,8,2,1,1,1,4,2,1,1],
    [1,1,2,1,2,2,8,4,2,1,1,1,4,2,1,1],
    [4,2,4,4,16,8,2,2,1,1,2,1,1,1,4,2],
    [2,1,2,2,8,4,1,1,1,1,2,1,1,1,4,2],
    [4,4,16,8,1,1,2,1,4,2,1,1,4,2,2,2],
    [2,2,8,4,1,1,2,1,4,2,1,1,2,1,1,1],
    [1,1,2,1,1,1,4,2,4,4,16,8,2,2,4,2],
    [1,1,2,1,1,1,4,2,2,2,8,4,1,1,2,1],
    [4,2,1,1,2,1,1,1,4,2,2,2,16,8,4,4],
    [4,2,1,1,2,1,1,1,2,1,1,1,8,4,2,2],
    ]
    private static let exp: Bytes = {
        var n = 1
        return (0..<256).map { _ in
            defer { n = n * 45 % 257 }
            return UInt8(truncatingIfNeeded: n)
        }
    }()
    private static let log: Bytes = {
        var t = Bytes(repeating: 0, count: 256)
        for (i,b) in exp.enumerated() { t[Int(b)] = UInt8(i) }
        return t
    }()
    private static func bias(_ n: Int) -> UInt8 {
        let v = Int(exp[n % 256])
        return exp[v == 0 ? 0 : v]
    }
    static func response(_ challenge: Bytes) -> Bytes {
        precondition(challenge.count == 16)
        var register = challenge
        register[15] ^= 6
        var keys = [register]
        register.append(register.reduce(0,^))
        for r in 1...16 {
            register = register.map { ($0 >> 5) | ($0 << 3) }
            var key = Bytes()
            for i in 0..<16 {
                key.append(register[(r+i)%17] &+ bias(17*(r+1)+i+1))
            }
            keys.append(key)
        }
        let block: Bytes = [17,34,51,51,34,17,17,34,51,51,34,17,17,34,51,51]
        var state = block
        func mix(_ key: Bytes) {
            for i in 0..<16 {
                state[i] = (0x9999 & (1<<i)) != 0 ? state[i] ^ key[i] : state[i] &+ key[i]
            }
        }
        for r in 0..<8 {
            if r == 2 { mix(block) }
            mix(keys[2*r])
            for i in 0..<16 {
                let v = Int(state[i]), k = keys[2*r+1][i]
                state[i] = (0x9999 & (1<<i)) != 0 ? exp[v] &+ k : log[v] ^ k
            }
            let copy = state
            for i in 0..<16 {
                var sum = 0
                for j in 0..<16 { sum += matrix[i][j]*Int(copy[j]) }
                state[i] = UInt8(truncatingIfNeeded: sum)
            }
        }
        mix(keys[16])
        return state
    }
}

struct Packet {
    let flags, op, seq: UInt8
    let body: Bytes
    var status: UInt8 = 0
    var isRequest: Bool { flags & 128 != 0 }
    var bytes: Bytes {
        let b = (isRequest ? Bytes() : [status]) + [seq] + body
        let header: Bytes = [254,220,186,flags,op,UInt8(b.count >> 8),UInt8(b.count & 255)]
        return header + b + [239]
    }
}
struct Decoder {
    private var buffer = Bytes()
    mutating func push(_ data: Bytes) -> [Packet] {
        buffer += data
        var frames = [Packet]()
        while buffer.count >= 8 {
            guard buffer.starts(with: [254,220,186]) else { buffer.removeFirst(); continue }
            let size = Int(buffer[5])*256 + Int(buffer[6])
            let request = buffer[3] & 128 != 0
            let h = request ? 1 : 2
            guard (h...4096).contains(size) else { buffer.removeFirst(); continue }
            if buffer.count < 8+size { break }
            guard buffer[7+size] == 239 else { buffer.removeFirst(); continue }
            frames.append(Packet(flags:buffer[3], op:buffer[4], seq:buffer[6+h],
                body:Array(buffer[(7+h)..<(7+size)]),status: request ? 0 : buffer[7]))
            buffer.removeFirst(8+size)
        }
        return frames
    }
}
enum EQ {
    static let hz = [62,125,250,500,1000,2000,4000,8000,12000,16000]
    static let profiles: [UInt8] = [21,5,6,1,7]
    static let labels: [UInt8:String] = [21:"Balanced",5:"Bass",6:"Treble",1:"Voice",7:"Volume",10:"Custom"]
    static func curve(_ gains:[Int]) -> Bytes {
        precondition(gains.count == 10 && gains.allSatisfy{ abs($0) <= 6 })
        var b: Bytes = [36,0,55,5,1,1,10]
        for (hz,g) in zip(hz,gains) { b += [UInt8(hz>>8),UInt8(hz&255),UInt8(bitPattern:Int8(g))] }
        return b
    }
    static func parse(_ body:Bytes) -> [Int]? {
        guard body.count >= 37, body[1]==0,body[2]==55 else { return nil }
        let tail = Array(body.suffix(30))
        var gains = [Int]()
        for i in hz.indices {
            guard Int(tail[i*3])*256+Int(tail[i*3+1]) == hz[i] else {return nil}
            let gain = Int(Int8(bitPattern:tail[i*3+2]))
            guard (-6...6).contains(gain) else {return nil}
            gains.append(gain)
        }
        return gains
    }
}
