import Foundation
import Combine
import CoreAudio

private struct AudioFailure: Error {
    let message: String
    init(_ reason:String) { message = reason }
}
private func check(_ code:OSStatus,_ operation:String) throws {
    if code != noErr { throw AudioFailure("\(operation) (\(code))") }
}
private let system = AudioObjectID(kAudioObjectSystemObject)
private func property<T>(_ id:AudioObjectID,_ selector:AudioObjectPropertySelector,_ initial:T,
                         scope:AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) throws -> T {
    var a = AudioObjectPropertyAddress(mSelector:selector,mScope:scope,mElement:0)
    var value = initial
    var length = UInt32(MemoryLayout<T>.size)
    try withUnsafeMutableBytes(of:&value) { raw in
        try check(AudioObjectGetPropertyData(id,&a,0,nil,&length,raw.baseAddress!),"Audio device unavailable")
    }
    return value
}
private func stringProperty(_ id:AudioObjectID,_ selector:AudioObjectPropertySelector) throws -> String {
    let ref = try property(id,selector,Optional<Unmanaged<CFString>>.none)
    guard let ref else { throw AudioFailure("No audio device selected.") }
    return ref.takeRetainedValue() as String
}
private func outputID() throws -> AudioObjectID {
    try property(system,kAudioHardwarePropertyDefaultOutputDevice,AudioObjectID(0))
}
private func processID() throws -> AudioObjectID {
    var address = AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyTranslatePIDToProcessObject,mScope:kAudioObjectPropertyScopeGlobal,mElement:0)
    var pid = getpid(), object:AudioObjectID=0, size:UInt32=4
    try check(AudioObjectGetPropertyData(system,&address,4,&pid,&size,&object),"Could not isolate audio")
    guard object != 0 else {throw AudioFailure("Unable to exclude Redmi Control from the audio mix.")}
    return object
}

final class AudioFilter:ObservableObject {
    @Published var enabled = false
    @Published var message = ""
    @Published var rate = 48000.0
    @Published var hz = UserDefaults.standard.object(forKey:"cutoff") as? Int ?? 90 {
        didSet { adjust(); UserDefaults.standard.set(hz,forKey:"cutoff") }
    }
    @Published var steep = UserDefaults.standard.bool(forKey:"steep") {
        didSet { adjust(); UserDefaults.standard.set(steep,forKey:"steep") }
    }
    private var tap:AudioObjectID=0, group:AudioObjectID=0, output:AudioObjectID=0
    private var proc:AudioDeviceIOProcID?
    private var dsp:OpaquePointer?
    private var timer:Timer?
    private var ticks = 0
    private var stalled = 0
    private var previous:UInt32 = 0
    @Published var diagnostics = ""
    private func adjust() {
        if let dsp {RCSet(dsp,Int32(hz),steep ? 4 : 2)}
    }
    func stop(_ explanation:String = "") {
        timer?.invalidate(); timer=nil
        if let proc {
            AudioDeviceStop(group,proc)
            AudioDeviceDestroyIOProcID(group,proc)
        }
        proc=nil
        if group != 0 { AudioHardwareDestroyAggregateDevice(group);group=0 }
        if tap != 0 {AudioHardwareDestroyProcessTap(tap);tap=0}
        if let dsp {RCFree(dsp);self.dsp=nil}
        enabled=false; message=explanation
    }
    func start() {
        stop()
        do {
            output = try outputID()
            let name = try stringProperty(output,kAudioObjectPropertyName)
            guard name.lowercased().filter({$0.isNumber || $0.isLetter}).contains("redmibuds8lite") else {
                throw AudioFailure("Select REDMI Buds 8 Lite in Sound → Output first.")
            }
            let uid = try stringProperty(output,kAudioDevicePropertyDeviceUID)
            let desc = CATapDescription(excludingProcesses:[try processID()],deviceUID:uid,stream:0)
            desc.name = "Redmi Control • High-pass"
            desc.isPrivate = true
            desc.muteBehavior = .mutedWhenTapped
            try check(AudioHardwareCreateProcessTap(desc,&tap),"Allow System Audio Recording in Privacy & Security")
            let config:[String:Any] = [
                kAudioAggregateDeviceNameKey:"Redmi Control EQ",
                kAudioAggregateDeviceUIDKey:UUID().uuidString,
                kAudioAggregateDeviceIsPrivateKey:true,
                kAudioAggregateDeviceIsStackedKey:false,
                kAudioAggregateDeviceMainSubDeviceKey:uid,
                kAudioAggregateDeviceSubDeviceListKey:[[kAudioSubDeviceUIDKey:uid]],
                kAudioAggregateDeviceTapAutoStartKey:false,
                kAudioAggregateDeviceTapListKey:[[kAudioSubTapUIDKey:desc.uuid.uuidString,kAudioSubTapDriftCompensationKey:true]]
            ]
            try check(AudioHardwareCreateAggregateDevice(config as CFDictionary,&group),"Could not set up stereo output")
            rate = try property(output,kAudioDevicePropertyNominalSampleRate,Double(0))
            guard (32000...192000).contains(rate) else {throw AudioFailure("Switch to stereo playback and turn off the earbud mic.")}
            for scope in [kAudioObjectPropertyScopeInput,kAudioObjectPropertyScopeOutput] {
                let f = try property(group,kAudioDevicePropertyStreamFormat,AudioStreamBasicDescription(),scope:scope)
                guard f.mFormatID==kAudioFormatLinearPCM,f.mFormatFlags & kAudioFormatFlagIsFloat != 0,
                      f.mBitsPerChannel==32,f.mChannelsPerFrame==2,abs(f.mSampleRate-rate)<1 else {
                    throw AudioFailure("Stereo output required. Try using the Mac microphone.")
                }
            }
            guard let state = RCNew(rate,Int32(hz),steep ? 4 : 2) else {throw AudioFailure("Unable to allocate filter.")}
            dsp=state
            try check(AudioDeviceCreateIOProcID(group,{ RCRender($0,$1,$2,$3,$4,$5,$6) },UnsafeMutableRawPointer(state),&proc),"Could not attach filter")
            try check(AudioDeviceStart(group,proc),"Check System Audio Recording permission")
            enabled=true; ticks=0; stalled=0; previous=0; diagnostics=""; message="Starting…"
            timer = Timer.scheduledTimer(withTimeInterval:0.25,repeats:true){ [weak self] _ in self?.monitor() }
        } catch {stop((error as? AudioFailure)?.message ?? "Could not start the filter.")}
    }
    private func monitor() {
        guard let dsp else {return}
        ticks += 1
        let live = RCHealth(dsp)
        let blocks = RCBlocks(dsp)
        let skips = RCEmpty(dsp)
        if blocks != previous {
            stalled = 0
            if !message.isEmpty {message=""}
        } else {
            stalled += 1
            if stalled == 2 { message="Waiting for stereo playback…" }
        }
        previous = blocks
        if ticks%4 == 0 || stalled>0 {
            diagnostics = "\(blocks) stereo blocks · \(skips) skipped"
        }
        if stalled >= 8 && live < 0 {
            let reason = [-1:"Tap is not stereo", -2:"Output is not stereo", -3:"No input frames", -4:"No output frames", -5:"Frame counts differ"]
            stop((reason[Int(live)] ?? "Stream unavailable") + " · " + diagnostics)
            return
        }
        if stalled>=16 && (blocks>0 || live==0) {
            stop("Core Audio stopped sending buffers. Try restarting playback.")
            return
        }
        if ticks%4 == 0 {
            let current = try? property(output,kAudioDevicePropertyNominalSampleRate,Double(0))
            if (try? outputID()) != output || current != rate {stop("Output changed. Turn high-pass on again.")}
        }
    }
}
