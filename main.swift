import SwiftUI
import AppKit
typealias ViewState<T> = SwiftUI.State<T>

let dim = Color(white:0.68)
let line = Color(white:0.19)
let small = Font.system(size:11,weight:.medium,design:.monospaced)
func freq(_ hz:Int)->String {hz>=1000 ? "\(hz/1000)k" : "\(hz)"}
func db(_ gain:Int)->String {gain>0 ? "+\(gain)" : "\(gain)"}
struct Choice:View {
    let title:String
    let selected:Bool
    let action:()->Void
    @ViewState private var hovering=false
    var body:some View {
        Button(action:action){
            Text(title).font(.system(size:12,weight:.medium))
                .foregroundStyle(selected ? .black : .white)
                .frame(maxWidth:.infinity).frame(height:30)
                .background(selected ? Color.white : Color(white:hovering ? 0.19 : 0.09),in:RoundedRectangle(cornerRadius:7))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover{hovering=$0}
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct Fader:View {
    @Binding var gain:Int
    let hz:Int
    @ViewState private var hover=false
    var body:some View {
        VStack(spacing:7) {
            Text(db(gain)).foregroundStyle(gain==0 ? dim : .white)
            GeometryReader { g in
                let h = g.size.height-14, x = g.size.width/2
                let mid = g.size.height/2, y = 7+h*CGFloat(6-gain)/12
                ZStack {
                    Capsule().fill(Color(white:0.24)).frame(width:3,height:h+4)
                    Capsule().fill(.white).frame(width:3,height:abs(y-mid)).position(x:x,y:(y+mid)/2)
                    Circle().fill(.white).frame(width:hover ? 15 : 12,height:hover ? 15 : 12).position(x:x,y:y)
                }.frame(maxWidth:.infinity,maxHeight:.infinity).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:0).onChanged { v in
                    gain = max(-6,min(6,Int((6-12*(v.location.y-7)/h).rounded())))
                }).onHover{hover=$0}
            }.frame(height:88)
            Text(freq(hz))
        }.font(small).help("\(hz) Hz  ·  \(db(gain)) dB")
            .accessibilityElement(children:.ignore).accessibilityLabel("\(hz) Hz")
            .accessibilityValue("\(gain) dB").accessibilityAdjustableAction{d in gain = min(6,max(-6,gain+(d == .increment ? 1 : -1)))}
    }
}
struct Graph:View {
    let bands:[Int]
    let show:Bool
    let cutoff:Int
    let steep:Bool
    let rate:Double
    @ViewState private var hover:CGFloat?
    var body:some View {
        Canvas { ctx,size in
            let w = size.width-59, h = size.height-32
            let lo = show ? -24.0 : -6.0
            let hi = 6.0
            func x(_ f:Double)->Double {34+w*log10(f/20)/3}
            func y(_ v:Double)->Double {9+h*(hi-v)/(hi-lo)}
            func gain(_ f:Double)->Double {
                Response.gain(f,bands)+(show ? Response.hpf(f,cutoff:cutoff,steep:steep,rate:rate) : 0)
            }
            func label(_ text:String,_ xx:Double,_ yy:Double,_ align:UnitPoint = .center) {
                ctx.draw(Text(text).font(.system(size:10,design:.monospaced)).foregroundStyle(dim),at:CGPoint(x:xx,y:yy),anchor:align)
            }
            func rule(_ a:CGPoint,_ b:CGPoint,_ opacity:Double,_ dash:[CGFloat]=[]) {
                var p=Path();p.move(to:a);p.addLine(to:b)
                ctx.stroke(p,with:.color(.white.opacity(opacity)),style:StrokeStyle(lineWidth:1,dash:dash))
            }
            for f in [20,50,100,200,500,1000,2000,5000,10000,20000] {
                let xx=x(Double(f))
                rule(.init(x:xx,y:9),.init(x:xx,y:h+9),0.1)
                label(freq(f),xx,h+23)
            }
            for tick in (show ? [6,0,-6,-12,-18,-24] : [6,3,0,-3,-6]) {
                let yy=y(Double(tick))
                rule(.init(x:34,y:yy),.init(x:34+w,y:yy),tick==0 ? 0.32 : 0.1)
                label(db(tick),25,yy,.trailing)
            }
            if show {
                let xx=x(Double(cutoff))
                rule(.init(x:xx,y:9),.init(x:xx,y:h+9),0.7,[3,4])
            }
            var trace=Path()
            for i in 0...600 {
                let f=20*pow(1000,Double(i)/600)
                let pt=CGPoint(x:x(f),y:y(gain(f)))
                if i==0 {trace.move(to:pt)} else {trace.addLine(to:pt)}
            }
            var plot=ctx
            plot.clip(to:Path(CGRect(x:33,y:4,width:w+2,height:h+5)))
            plot.stroke(trace,with:.color(.white),style:StrokeStyle(lineWidth:1.9,lineJoin:.round))
            for hz in EQ.hz {
                let f=Double(hz), v=gain(f)
                if v<lo {continue}
                let p=Path(ellipseIn:CGRect(x:x(f)-3.4,y:y(v)-3.4,width:6.8,height:6.8))
                ctx.fill(p,with:.color(.black));ctx.stroke(p,with:.color(.white),lineWidth:1.6)
            }
            if let xx=hover,xx>=34,xx<=34+w {
                let f=20*pow(1000,(xx-34)/w), v=gain(f)
                rule(.init(x:xx,y:9),.init(x:xx,y:h+9),0.55)
                let box=CGRect(x:max(34,min(34+w-143,xx-71)),y:y(v)<h/2 ? h-20 : 10,width:143,height:24)
                ctx.fill(Path(roundedRect:box,cornerRadius:5),with:.color(.white))
                ctx.draw(Text(String(format:"%.0f Hz  %+.1f dB",f,v)).font(small).foregroundStyle(.black),at:.init(x:box.midX,y:box.midY))
            }
        }.frame(height:155).onContinuousHover{ phase in
            switch phase { case .active(let p): hover=p.x;case .ended:hover=nil }
        }.accessibilityLabel("Estimated frequency response from 20 Hz to 20 kHz")
    }
}
struct HighPass:View {
    @ObservedObject var audio:AudioFilter
    @Binding var preview:Bool
    var body:some View {
        VStack(spacing:8) {
            HStack(spacing:14) {
                Button {
                    if audio.enabled {audio.stop()} else {audio.start()}
                    preview=false
                } label:{
                    HStack(spacing:9) {
                        ZStack(alignment:audio.enabled ? .trailing : .leading){
                            Capsule().fill(audio.enabled ? .white : Color(white:0.26)).frame(width:33,height:19)
                            Circle().fill(audio.enabled ? .black : .white).frame(width:13,height:13).padding(3)
                        }
                        Text("High-pass").fontWeight(.semibold)
                    }
                }.buttonStyle(.plain).accessibilityValue(audio.enabled ? "On" : "Off")
                GeometryReader { proxy in
                    let w=proxy.size.width-14
                    let u=CGFloat(audio.hz-20)/280
                    ZStack(alignment:.leading){
                        Capsule().fill(line).frame(height:3)
                        Capsule().fill(.white).frame(width:7+w*u,height:3)
                        Circle().fill(.white).frame(width:14,height:14).offset(x:w*u)
                    }.frame(height:30).contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0).onChanged{value in
                        audio.hz=min(300,max(20,20+Int(((value.location.x-7)/w*280).rounded())))
                    })
                }.frame(height:30).accessibilityElement().accessibilityLabel("Cutoff frequency").accessibilityValue("\(audio.hz) Hz")
                    .accessibilityAdjustableAction{ d in audio.hz=min(300,max(20,audio.hz+(d == .increment ? 1 : -1))) }
                Text("\(audio.hz) Hz").font(.system(size:13,weight:.medium,design:.monospaced)).frame(width:53,alignment:.trailing)
                HStack(spacing:4) {
                    Choice(title:"12 dB/oct",selected:!audio.steep){audio.steep=false}
                    Choice(title:"24 dB/oct",selected:audio.steep){audio.steep=true}
                }.frame(width:174)
            }
            HStack {
                Text(audio.message.isEmpty ? (audio.enabled ? "Mac playback  ·  \(Int(audio.rate)) Hz stereo" : "Mac playback only. Enabling requires system audio access.") : audio.message)
                    .foregroundStyle(dim).font(.system(size:11)).lineLimit(2)
                Spacer()
                if audio.enabled && !audio.diagnostics.isEmpty {
                    Text(audio.diagnostics).font(small).foregroundStyle(dim)
                }
                if !audio.enabled {
                    Button(preview ? "End preview" : "Preview filter"){ preview.toggle() }.buttonStyle(.plain)
                        .font(.system(size:12,weight:.medium))
                }
            }
        }
    }
}
struct ControlView:View {
    @ObservedObject var link:Link
    @ObservedObject var audio:AudioFilter
    @ViewState private var preview=false
    let modes=["Off","Noise Cancellation","Transparency"]
    var body:some View {
        VStack(alignment:.leading,spacing:15) {
            HStack(spacing:13) {
                Image(systemName:"earbuds").font(.system(size:27))
                VStack(alignment:.leading,spacing:3){
                    Text("REDMI Buds 8 Lite").font(.system(size:20,weight:.semibold))
                    Text(link.status).font(.system(size:12)).foregroundStyle(dim).help(link.details)
                }
                Spacer()
                if link.ready && link.battery.count==3 {
                    ForEach(0..<3,id:\.self) { i in
                        let b = link.battery[i]
                        VStack(spacing:4) {
                            Text(["Left","Right","Case"][i]).font(.caption).foregroundStyle(dim)
                            Text(b&127>100 ? "—" : (b>127 ? "ϟ" : "")+"\(b&127)%").monospacedDigit()
                        }.frame(width:46)
                    }
                } else if !link.ready {
                    Button("Bluetooth Settings"){NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.BluetoothSettings")!)}.buttonStyle(.plain)
                }
                Button {if link.ready {link.refresh()} else {link.connect()}} label:{
                    Image(systemName:"arrow.clockwise").frame(width:26,height:26)
                }.buttonStyle(.plain).help("Refresh").accessibilityLabel("Refresh connection")
            }
            Rectangle().fill(line).frame(height:1)
            HStack {
                Text("Noise Control").fontWeight(.semibold).frame(width:126,alignment:.leading)
                ForEach(0..<3,id:\.self){ i in Choice(title:modes[i],selected:link.anc==UInt8(i)){link.mode(UInt8(i))} }
            }.disabled(!link.ready || link.pending)
            HStack {
                Text("Equalizer").fontWeight(.semibold).frame(width:126,alignment:.leading)
                ForEach(EQ.profiles,id:\.self){ v in Choice(title:EQ.labels[v]!,selected:link.eq==v){link.preset(v)} }
            }.disabled(!link.ready || link.pending)
            Rectangle().fill(line).frame(height:1)
            HStack {
                Text("Custom EQ").font(.system(size:16,weight:.semibold))
                if link.edited { Text("Draft").foregroundStyle(dim) }
                Spacer()
                Text(preview ? "Filter preview · No audio change" : (audio.enabled ? "Estimated EQ + high-pass" : "Estimated custom curve"))
                    .foregroundStyle(dim).font(.system(size:12))
                Text("dB / Hz").font(small).foregroundStyle(dim)
            }
            Graph(bands:link.gains,show:audio.enabled || preview,cutoff:audio.hz,steep:audio.steep,rate:audio.rate)
                .help("Estimated custom EQ only. Factory preset curves are unavailable.")
            HStack(spacing:0){
                ForEach(EQ.hz.indices,id:\.self){i in
                    Fader(gain:Binding(get:{link.gains[i]},set:{v in
                        var values=link.gains; values[i]=v;link.draft(values)
                    }),hz:EQ.hz[i])
                }
            }.background(Rectangle().fill(.white.opacity(0.1)).frame(height:1)).disabled(link.pending)
            HStack(spacing:20) {
                Text(link.note.isEmpty ? "Earbud preset: "+(link.eq.flatMap { EQ.labels[$0] } ?? "Unknown") : link.note)
                    .foregroundStyle(dim).font(.system(size:12))
                Spacer()
                Button("Reset bands"){link.draft(Array(repeating:0,count:10))}.buttonStyle(.plain).disabled(link.pending)
                Button {link.apply()} label:{
                    Text("Apply EQ").fontWeight(.semibold).foregroundStyle(.black)
                        .padding(.horizontal,21).frame(height:31).background(.white,in:RoundedRectangle(cornerRadius:7))
                }.buttonStyle(.plain).disabled(!link.ready || link.pending).opacity(link.ready && !link.pending ? 1 : 0.45)
            }
            Rectangle().fill(line).frame(height:1)
            HighPass(audio:audio,preview:$preview)
        }.padding(.horizontal,26).padding(.vertical,20).frame(width:714).background(.black)
            .foregroundStyle(.white).preferredColorScheme(.dark)
    }
}
final class AppDelegate:NSObject,NSApplicationDelegate {
    let link = Link()
    let audio = AudioFilter()
    var window:NSWindow!
    func applicationDidFinishLaunching(_ notification:Notification) {
        let menu = NSMenu()
        let main = NSMenu()
        let item = NSMenuItem(); menu.addItem(item); item.submenu = main
        main.addItem(withTitle:"Hide Redmi Control",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        main.addItem(withTitle:"Close Window",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        main.addItem(withTitle:"Quit Redmi Control",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        NSApp.mainMenu = menu
        let height = min(694,(NSScreen.screens.first?.visibleFrame.height ?? 755)-42)
        let view = NSHostingController(rootView:ScrollView(.vertical){ControlView(link:link,audio:audio)}.frame(width:714,height:height).background(.black).environment(\.locale,Locale(identifier:"en_US")))
        window = NSWindow(contentViewController:view)
        window.styleMask = [.titled,.closable,.miniaturizable]
        window.title="Redmi Control";window.titlebarAppearsTransparent=true;window.backgroundColor = .black
        window.appearance = NSAppearance(named:.darkAqua)
        window.isReleasedWhenClosed=false
        window.setContentSize(NSSize(width:714,height:height))
        if let screen = NSScreen.screens.first {
            let frame = screen.visibleFrame
            window.setFrameOrigin(NSPoint(x:frame.midX-357,y:max(frame.minY,frame.midY-window.frame.height/2)))
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        DispatchQueue.main.async {self.link.start()}
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool {true}
    func applicationWillTerminate(_ notification:Notification) {audio.stop();link.stop()}
}
let app = NSApplication.shared
let delegate = AppDelegate()
app.setActivationPolicy(.regular)
app.delegate = delegate
app.run()
