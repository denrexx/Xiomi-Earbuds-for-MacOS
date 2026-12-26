import Foundation
import Combine
import IOBluetooth
import CoreBluetooth

final class Link: NSObject, ObservableObject, IOBluetoothRFCOMMChannelDelegate {
    @Published var status = "Finding earbuds…"
    @Published var ready = false
    @Published var pending = false
    @Published var anc: UInt8?
    @Published var eq: UInt8?
    @Published var battery = Bytes()
    @Published var gains = UserDefaults.standard.array(forKey:"draft") as? [Int] ?? Array(repeating:0,count:10)
    @Published var note = ""
    @Published var details = ""
    @Published var edited = UserDefaults.standard.bool(forKey:"draftPending")
    private var device: IOBluetoothDevice?
    private var channel: IOBluetoothRFCOMMChannel?
    private var decoder = Decoder()
    private var sequence: UInt8 = 0
    private var expected = Bytes()
    private var peerAnswered = false, verified = false
    private var generation = 0
    private var attempt = 0
    private var lastPacket = Date()
    private var wanted: (UInt8,UInt8)?
    private var writeSeq: UInt8?
    private var submitted: [Int]?
    private var timer: Timer?
    private var started = false
    private var confirmedCurve = false
    private var confirmedPreset = false
    private var queryIDs = [UInt8:UInt8]()
    private var handshakeSeq: UInt8 = 0
    private var confirmSeq: UInt8?
    func start() {
        guard !started else { return }
        started = true
        connect()
        timer = Timer.scheduledTimer(withTimeInterval: 25, repeats: true) { [weak self] _ in
            guard let self else { return }
            if self.ready {
                if Date().timeIntervalSince(self.lastPacket)>55 { self.fail("Earbuds not responding") }
                else if !self.pending { self.refresh() }
            } else if self.channel == nil && CBManager.authorization == .allowedAlways {
                self.connect()
            }
        }
    }
    func stop() {
        generation += 1
        let old = channel
        channel = nil
        _ = old?.setDelegate(nil)
        _ = old?.close()
        device = nil
        ready = false; pending = false; wanted = nil; submitted = nil; writeSeq = nil
        battery = []; anc = nil; eq = nil
        decoder = Decoder(); sequence = 0; queryIDs = [:]
        verified = false; peerAnswered = false; confirmSeq = nil
    }
    func fail(_ message:String) {
        stop()
        status = message
    }
    func later(_ seconds:Double,_ block:@escaping (Link)->Void) {
        let token = generation
        DispatchQueue.main.asyncAfter(deadline:.now()+seconds) { [weak self] in
            if let self, self.generation == token { block(self) }
        }
    }
    func connect() {
        stop()
        note = ""; details = ""; status = "Finding earbuds…"
        if CBManager.authorization == .denied || CBManager.authorization == .restricted {
            fail("Allow Bluetooth in Privacy & Security"); return
        }
        let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? [])
        guard let d = paired.first(where: { ($0.name ?? "").lowercased().filter{$0.isLetter || $0.isNumber} == "redmibuds8lite" && $0.isConnected() }) else {
            fail("Connect your earbuds to this Mac")
            details = "Paired devices: \(paired.count)"
            return
        }
        device = d
        status = "Finding controls…"
        later(15) { if !$0.ready { $0.fail("Connection timed out") } }
        if !openService(d) {
            let code = d.performSDPQuery(self)
            if code != 0 { fail("Service lookup failed (\(code))") }
        }
    }
    @objc func sdpQueryComplete(_ d:IOBluetoothDevice!,status code:IOReturn) {
        guard d === device, channel == nil else { return }
        if !openService(d) { fail("Control service unavailable") }
    }
    private func openService(_ d:IOBluetoothDevice) -> Bool {
        var id: BluetoothRFCOMMChannelID = 0
        guard let uuid = IOBluetoothSDPUUID(uuid16:0xfd2d),
              let service = d.getServiceRecord(for:uuid),service.getRFCOMMChannelID(&id)==0,id>0 else {return false}
        status = "Connecting…"
        details = "FD2D · RFCOMM \(id)"
        var ref: IOBluetoothRFCOMMChannel?
        let code = d.openRFCOMMChannelAsync(&ref,withChannelID:id,delegate:self)
        if code != 0 { fail("Control channel busy (\(code))") }
        else { channel = ref }
        return true
    }
    func rfcommChannelOpenComplete(_ c:IOBluetoothRFCOMMChannel!,status code:IOReturn) {
        guard c === channel else { return }
        guard code==0 else {fail("Connection failed (\(code))"); return}
        status = "Verifying connection…"
        let challenge = (0..<16).map { _ in UInt8.random(in:0...255) }
        expected = [1]+BudsAuth.response(challenge)
        handshakeSeq = sequence
        let frame = command(80,[1]+challenge)
        for t in [3.0,7.0] {later(t){if !$0.verified { $0.send(frame) }}}
    }
    func rfcommChannelClosed(_ c:IOBluetoothRFCOMMChannel!) {
        if c === channel { fail("Disconnected") }
    }
    func rfcommChannelData(_ c:IOBluetoothRFCOMMChannel!,data p:UnsafeMutableRawPointer!, length n:Int) {
        guard c === channel, let p, n>0 else {return}
        let data = Array(UnsafeRawBufferPointer(start:p,count:n))
        for f in decoder.push(data) where c === channel { receive(f) }
    }
    private func send(_ frame:Packet) {
        guard let ch = channel else {return}
        var bytes = frame.bytes
        let code = bytes.withUnsafeMutableBytes { ch.writeSync($0.baseAddress,length:UInt16($0.count)) }
        if code != 0 { fail("Transfer failed (\(code))") }
    }
    @discardableResult private func command(_ op:UInt8,_ body:Bytes)->Packet {
        let frame = Packet(flags:196, op:op, seq:sequence, body:body)
        sequence &+= 1
        send(frame)
        return frame
    }
    func refresh() {
        guard ready else {return}
        command(2,[255,255,255,255])
        command(9,[255,255,255,255])
        query(7)
        query(11)
        query(55)
    }
    private func query(_ id:UInt8) {
        queryIDs[sequence] = id
        command(243,[0,id])
    }
    func mode(_ v:UInt8) {if v<3 { change(8,[2,4,v],11,v) }}
    func preset(_ v:UInt8) {if EQ.profiles.contains(v) {change(242,[3,0,7,v],7,v)}}
    func draft(_ values:[Int]) {
        gains = values; edited = true; note = ""
        UserDefaults.standard.set(true,forKey:"draftPending")
        UserDefaults.standard.set(values,forKey:"draft")
    }
    func apply() {
        guard ready,!pending else {return}
        submitted = gains
        change(242,EQ.curve(gains),7,10)
    }
    private func change(_ op:UInt8,_ body:Bytes,_ id:UInt8,_ v:UInt8) {
        guard ready,!pending else {return}
        attempt += 1
        let a = attempt
        wanted = (id,v); pending = true; note = "Checking settings…"
        confirmedCurve = false; confirmedPreset = false
        writeSeq = sequence
        command(op,body)
        later(0.35){ s in
            guard a == s.attempt,s.pending else {return}
            if id==11 {s.command(9,[255,255,255,255])}
            s.query(id)
            if s.submitted != nil {s.query(55)}
        }
        later(4){ s in
            if a == s.attempt && s.pending { s.finish("No confirmation. Refresh to check.") }
        }
    }
    private func finish(_ message:String) {
        pending = false; submitted = nil; writeSeq = nil; wanted = nil; note = message
    }
    private func update(_ id:UInt8,_ v:UInt8) {
        if id==11 && v<=2 {anc=v}
        if id==7 {eq=v}
        guard let goal = wanted, goal == (id,v) else {return}
        confirmedPreset = true
        if submitted == nil || confirmedCurve {finish("Confirmed by earbuds")}
    }
    private func receive(_ f:Packet) {
        lastPacket = Date()
        let b = f.body
        func reply(_ data:Bytes) {
            send(Packet(flags:4,op:f.op,seq:f.seq,body:data))
        }
        if f.status != 0 {
            if f.op==80 || f.op==81 { fail("Connection rejected (\(f.status))") }
            else if f.seq == writeSeq { finish("Setting rejected (\(f.status))") }
            return
        }
        switch f.op {
        case 80:
            if f.isRequest {
                guard b.count==17,b.first==1 else {return}
                peerAnswered = true
                reply([1]+BudsAuth.response(Array(b.dropFirst())))
            } else if !verified && f.seq==handshakeSeq {
                guard b==expected else {fail("Could not verify earbuds"); return}
                verified = true
                confirmSeq = sequence
                command(81,[1,0])
            }
        case 81:
            if f.isRequest {
                reply([1])
                if b.count>1 && b[1] != 0 {fail("Connection declined"); return}
            }
            guard verified,peerAnswered,!ready,(f.isRequest || f.seq == confirmSeq) else {return}
            ready = true; status = "Connected"
            refresh()
        case 2,9,14:
            if f.isRequest && f.flags & 64 != 0 {reply([])}
            guard ready else {return}
            var i = 0
            while i+1<b.count {
                let end = i+Int(b[i])+1
                guard end<=b.count,end>=i+3 else {break}
                let type = b[i+1]
                if (f.op==2 && type==7 || f.op==14 && type==0) && end>=i+5 {
                    battery = Array(b[i+2...i+4])
                }
                if f.op==9 && type==9 || f.op==14 && type==4 {update(11,b[i+2])}
                i=end
            }
        case 243,244:
            if f.isRequest && f.flags & 64 != 0 { reply([]) }
            guard ready,b.count>=4 else {return}
            if f.op==243,let id = queryIDs.removeValue(forKey:f.seq), b[2] != id {return}
            if b[2] != 55 {
                var off = 0
                while off+3<b.count {
                    let end = off+1+Int(b[off])
                    guard end<=b.count,end>=off+4 else {break}
                    if b[off+1]==0 { update(b[off+2],b[off+3]) }
                    off = end
                }
            } else if let read = EQ.parse(b) {
                if read==submitted {
                    confirmedCurve = true; edited = false
                    UserDefaults.standard.set(false,forKey:"draftPending")
                    if confirmedPreset {finish("Curve confirmed")}
                }
                if !edited {gains=read; UserDefaults.standard.set(read,forKey:"draft")}
            }
        default: break
        }
    }
}
