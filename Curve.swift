import Foundation

// Approximate the custom hardware EQ by interpolating between the ten user gains
// in log frequency. The app cannot read Xiaomi's factory preset transfer curves.
enum Response {
    static func gain(_ f:Double,_ bands:[Int])->Double {
        let frequencies = EQ.hz
        if f<=Double(frequencies[0]) {return Double(bands[0])}
        for i in 1..<frequencies.count where f<=Double(frequencies[i]) {
            let a = Double(frequencies[i-1]), b = Double(frequencies[i])
            let t = log(f/a)/log(b/a)
            return Double(bands[i-1])+Double(bands[i]-bands[i-1])*t
        }
        return Double(bands[9])
    }
    static func hpf(_ f:Double,cutoff:Int,steep:Bool,rate:Double)->Double {
        guard f<rate/2 else {return 0}
        let ratio = tan(.pi*Double(cutoff)/rate)/tan(.pi*f/rate)
        return -10*log10(1+pow(ratio,steep ? 8.0 : 4.0))
    }
}
