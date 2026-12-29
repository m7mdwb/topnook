//
//  LivingLight.swift
//  Topnook
//
//  Adapted from Veylit (github.com/code-savan/veylit), MIT, Copyright (c) 2026
//  Veylit contributors. See LICENSE-Veylit.txt.
//
//  Plug in and a light runs from the charger's side, along the edge of the
//  screen, into the notch. Unplug and it runs back out. A soft glow marks
//  headphones connecting and a low battery.
//
//  Left out on purpose: Veylit's wake-up scenes, which cover the whole screen
//  in black while the Mac sleeps.
//
//  Nothing runs between reactions. Clicks pass through, and each one is over in
//  under a second and a half. Reduce Motion gets the soft glow instead.
//

import AppKit
import Defaults
import IOKit
import Metal
import QuartzCore

extension Defaults.Keys {
    static let chargingLight = Key<Bool>("chargingLight", default: true)
    static let momentLight = Key<Bool>("momentLight", default: true)
}

// MARK: - Charger side

enum ChargerSide: Float {
    case left = 0, right = 1
    /// Not sure which side: the light comes up both.
    case both = 2
}

/// Knows which side of the Mac the charger is on. macOS labels each port "left-front",
/// "left-rear" or "right", and says whether something is in it.
struct ChargerPorts {
    struct Port: Equatable {
        var name: String
        var side: ChargerSide
        var inUse: Bool
    }

    private var since: [String: Date] = [:]
    private var sides: [String: ChargerSide] = [:]
    private var last: ChargerSide?
    private var emptied: [String: Date] = [:]

    /// Called every second or two, so it's known which port was filled last.
    mutating func look(_ ports: [Port], now: Date) {
        for port in ports {
            sides[port.name] = port.side
            if port.inUse {
                if since[port.name] == nil { since[port.name] = now }
            } else if since.removeValue(forKey: port.name) != nil {
                emptied[port.name] = now
            }
        }
    }

    /// The charger is what was plugged in last.
    mutating func pluggedIn(_ ports: [Port], now: Date) -> ChargerSide {
        look(ports, now: now)
        let newest = since.values.max()
        let candidates = Set(since.filter { $0.value == newest }.compactMap { sides[$0.key] })
        let side = candidates.count == 1 ? candidates.first! : .both
        last = side
        return side
    }

    /// Back out the way it came in. If the app wasn't running then, the port that was just emptied tells.
    mutating func unplugged(_ ports: [Port], now: Date) -> ChargerSide {
        look(ports, now: now)
        defer { last = nil }
        if let last, last != .both { return last }
        // The port is often seen empty a moment before the power report arrives.
        let recent = Set(emptied.filter { now.timeIntervalSince($0.value) < 6 }.compactMap { sides[$0.key] })
        return recent.count == 1 ? recent.first! : .both
    }

    static func current() -> [Port] {
        var found: [Port] = []
        for kind in ["AppleHPMInterfaceType10", "AppleHPMInterfaceType11"] {
            var list: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(kind), &list) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(list) }
            while case let port = IOIteratorNext(list), port != 0 {
                defer { IOObjectRelease(port) }
                func value(_ key: String) -> Any? { IORegistryEntryCreateCFProperty(port, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
                let place = IORegistryEntrySearchCFProperty(port, kIOServicePlane, "port-location" as CFString, kCFAllocatorDefault,
                                                            IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)) as? Data
                let label = place.map { String(decoding: $0, as: UTF8.self) } ?? ""
                let type = value("PortTypeDescription") as? String ?? "?"
                // MagSafe has no label, and is on the left of every MacBook that has it.
                let side: ChargerSide = type.contains("MagSafe") || label.hasPrefix("left") ? .left : label.hasPrefix("right") ? .right : .both
                found.append(Port(name: "\(type) \(value("PortNumber") ?? 0)", side: side, inUse: value("ConnectionActive") as? Bool == true))
            }
        }
        return found
    }
}

// MARK: - Drawing

/// Matches `U` in the shader: floats only, same order.
struct LightUniforms {
    var t: Float = 0
    var plug: Float = 0, plugA: Float = 0, tail: Float = 420   // head position along the edge, brightness, tail length
    var hit: Float = 0, hitA: Float = 0                        // the splash as it lands on the island
    var unplug: Float = 0, unplugA: Float = 0
    var wake: Float = 1, wakeOn: Float = 0, style: Float = 0   // 0 = covers the screen, 1 = clear
    var halo: Float = 0, warm: Float = 0
    var pillX: Float = 0, pillY: Float = 0, pillW: Float = 0, pillH: Float = 0, pillR: Float = 0
    var W: Float = 0, H: Float = 0, scale: Float = 1
    var ox: Float = 0, oy: Float = 0                           // where this layer sits on the screen
    var side: Float = 0
    var peak: Float = 1                                        // brightest value the display can show; 1 is white
}

final class LightRenderer: @unchecked Sendable {
    let device: MTLDevice
    let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState

    /// Half floats let the brightest parts go past white on displays that can.
    static let format = MTLPixelFormat.rgba16Float

    init?(format: MTLPixelFormat = LightRenderer.format) {
        // Prefer the low-power GPU so Intel Macs with two don't switch for this.
        guard let d = MTLCopyAllDevices().first(where: \.isLowPower) ?? MTLCreateSystemDefaultDevice(),
              let q = d.makeCommandQueue(),
              let lib = try? d.makeLibrary(source: Self.source, options: nil) else { return nil }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = lib.makeFunction(name: "lightVertex")
        desc.fragmentFunction = lib.makeFunction(name: "lightFragment")
        desc.colorAttachments[0].pixelFormat = format
        guard let p = try? d.makeRenderPipelineState(descriptor: desc) else { return nil }
        device = d; queue = q; pipeline = p
    }

    func encode(_ u: LightUniforms, into texture: MTLTexture, _ buffer: MTLCommandBuffer) {
        var u = u
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .dontCare      // every pixel is written
        pass.colorAttachments[0].storeAction = .store
        guard let e = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        e.setRenderPipelineState(pipeline)
        e.setFragmentBytes(&u, length: MemoryLayout<LightUniforms>.stride, index: 0)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct U { float t,plug,plugA,tail,hit,hitA,unplug,unplugA,wake,wakeOn,style,halo,warm,pillX,pillY,pillW,pillH,pillR,W,H,scale,ox,oy,side,peak; };
    struct V { float4 p [[position]]; };
    vertex V lightVertex(uint i [[vertex_id]]) { float2 q=float2((i<<1)&2,i&2); return { float4(q*2-1,0,1) }; }

    constant float3 mint=float3(0.36,0.98,0.68), pearl=float3(0.96,0.99,1.0), sky=float3(0.42,0.70,1.0), amber=float3(1.0,0.60,0.20);

    static float hash(float n){ return fract(sin(n)*43758.5453); }
    static float n1(float x){ float i=floor(x), f=fract(x); f=f*f*(3-2*f); return mix(hash(i),hash(i+1),f); }
    static float box(float2 p, float2 b, float r){ float2 q=abs(p)-b+r; return length(max(q,0.0))+min(max(q.x,q.y),0.0)-r; }
    static float glow(float d, float w){ return exp(-abs(d)/w); }
    static float3 film(float x){ return mix(pearl, 0.5+0.5*cos(6.2832*(x+float3(0.0,0.33,0.62))), 0.72); }   // soap-bubble colours

    // Distance from the screen edge (x) and along it (y): up the side, round the corner, along the top.
    static float2 rail(float2 p, float H){
      const float r=26; float a=H-r;
      if(p.x<r&&p.y<r){ float2 v=float2(r)-p; return float2(r-length(v), a+atan2(v.y,v.x)*r); }
      float d=min(p.x,p.y), k=smoothstep(-1.0-d,1.0+d,p.x-p.y);                                   // soft join, or the glow shows a seam
      return float2(d,mix(H-p.y,a+1.5708*r+(p.x-r),k)); }

    // Specks thrown off as the head passes, drifting in from the edge as they die.
    static float specks(float2 ds, float along, float life, float drift, float seed){
      float sum=0;
      for(int k=-1;k<=1;k++){
        float id=floor(ds.y/19.0)+k, h=hash(id*1.7+seed), h2=hash(id*3.1+seed+4.0);
        float at=(id+h)*19.0, age=(along+(ds.y-at)*sign(drift))/life;
        if(h2<0.42||age<0||age>1) continue;
        float2 q=float2(ds.x-(5.0+h*10.0+age*(26.0+58.0*h2)), ds.y-at+age*abs(drift)*(h-0.3));
        float r=0.8+1.1*h; sum+=exp(-dot(q,q)/(r*r))*(1-age)*(1-age)*(0.6+0.4*sin(age*30+h*40)); }
      return sum; }

    // A bright head with three braided threads behind it. `along` above 0 is behind the head.
    static float3 current(float2 ds, float along, float tail, float t, float peak, bool warm){
      float b=max(along,0.0), k=b/tail, body=exp(-k), open=smoothstep(0.0,90.0,b);
      float ahead = along<0 ? exp(-along*along/90.0) : 1.0;
      float bow=smoothstep(-14.0,60.0,along-ds.x*1.1);                                            // glow further in trails further back
      float threads=0;
      for(int i=0;i<3;i++){
        float f=i, off=2.5+f*5.0*open+(2.0+3.2*f)*open*sin(ds.y*(0.041-0.009*f)-t*(15+5*f)+f*2.1);
        float w=0.9+0.35*f; float d=ds.x-off; threads+=(exp(-d*d/(w*w))+0.22*exp(-abs(d)/5.0))*(1.0-0.24*f); }
      float flow=0.55+0.9*n1(ds.y*0.021+t*6.0)*n1(ds.y*0.057-t*4.0+9.0);
      float2 hd=float2(ds.x-2.0,along*(along>0?0.16:0.6)); float r2=dot(hd,hd);
      float head=exp(-r2/26.0)*1.5+exp(-sqrt(r2)/13.0)*0.55;
      float3 near=warm?float3(1.0,0.72,0.34):mint, mid=warm?float3(1.0,0.42,0.14):float3(0.08,0.80,0.86), far=warm?float3(0.80,0.12,0.16):float3(0.36,0.34,1.0);
      float3 c=mix(near,mid,smoothstep(0.05,0.7,k)); c=mix(c,far,smoothstep(0.6,2.0,k+ds.x*0.008));
      float3 L=c*body*(ahead*threads*0.95+bow*flow*(0.62*exp(-ds.x/14.0)+0.26*exp(-ds.x/42.0)));
      L+=pearl*body*ahead*exp(-ds.x/1.5)*0.7*exp(-k*1.5);
      return L+mix(near,pearl,0.8)*head*peak; }

    fragment float4 lightFragment(V in [[stage_in]], constant U& u [[buffer(0)]]) {
      float2 p=in.p.xy/u.scale+float2(u.ox,u.oy), q=p-float2(u.pillX,u.pillY+u.pillH*0.5);
      float3 L=float3(0); float dark=0;
      {
        float2 e=p; if(u.side>1.5) e.x=min(p.x,u.W-p.x); else if(u.side>0.5) e.x=u.W-p.x;
        // Glow has to be gone by the inner edge of the strips it's drawn in.
        float2 ds=rail(e,u.H); float edge=smoothstep(108.0,55.0,ds.x);
        if(u.plugA>0){ float b=u.plug-ds.y; L+=(current(ds,b,u.tail,u.t,u.peak,false)+specks(ds,b+max(u.t-0.4,0.0)*900.0,620,40,1.0)*mix(mint,pearl,0.5)*1.3)*u.plugA*edge; }
        if(u.unplugA>0){ float b=ds.y-u.unplug; L+=current(ds,b,u.tail,u.t,1.0,true)*u.unplugA*0.9*edge; }
        if(u.unplug>0&&u.warm>0){ float b=ds.y-u.unplug; b+=max(u.t-0.95,0.0)*2200.0; float s=specks(ds,b,2300,-60,7.0); L+=s*1.7*mix(amber,float3(1.0,0.25,0.10),saturate(b/1500.0))*u.warm*edge; }
      }
      if(u.halo>0||u.hitA>0){
        float d=max(box(q,float2(u.pillW,u.pillH)*0.5,u.pillR),0.0), low=smoothstep(108.0,55.0,p.y), an=atan2(q.x,q.y+u.pillH);
        float3 tone=mix(mix(mint,float3(0.20,0.72,1.0),saturate(d/34.0)),amber,saturate(u.warm));
        L+=(0.85*exp(-d/2.4)*mix(tone,pearl,0.45)+(0.42*exp(-d/13.0)+0.14*exp(-d/36.0))*tone*(0.75+0.5*n1(an*4.0+u.t*3.0)))*u.halo*low;
        if(u.hitA>0){ float R=66.0*u.hit, k=u.hitA*low; float3 dd=abs(d-R+float3(-0.6,0.0,0.6));
          L+=(exp(-dd/1.8)*0.85+exp(-dd/9.0)*0.30*tone+exp(-abs(d-R*0.55)/3.0)*0.35*tone)*k;
          float c=(an+3.2)*7.0, id=floor(c), h=hash(id*5.1); float2 dr=float2((fract(c)-0.5)*(d+30.0)/7.0,d-R*(0.7+0.75*h));
          L+=mix(tone,pearl,0.6)*exp(-dot(dr,dr)/3.0)*step(0.35,h)*1.4*k; } }
      L=min(max(L,0.0),u.peak);
      // A little noise hides banding in the soft glow.
      float n=(hash(dot(in.p.xy,float2(12.9898,78.233)))-0.5)/255.0; float m=max(L.r,max(L.g,L.b)); if(m>0.004) L=max(L+n,0.0);
      return float4(L,max(dark,saturate(m*0.8))); }
    """
}

// MARK: - Timing

/// What each reaction looks like at a moment in time. No state, so tests can
/// step through it.
enum LightScore {
    enum Reaction: Equatable {
        case plugIn, unplug, glow(warm: Bool)
    }

    /// When the light reaches the island and the battery should appear.
    static let arrival = 0.4
    /// How long the light takes to run back out.
    static let leaving = 0.95

    static func duration(_ r: Reaction) -> Double {
        switch r {
        case .plugIn: 1.2
        case .unplug: 1.6
        case .glow: 0.9
        }
    }

    /// How far the light travels: up the side, round the corner, to the island.
    static func railLength(_ u: LightUniforms) -> Float {
        let toIsland = u.side == ChargerSide.right.rawValue ? u.W - u.pillX : u.pillX
        return u.H - 26 + 1.5708 * 26 + max(0, toIsland - u.pillW / 2 - 26)
    }

    static func ramp(_ a: Double, _ b: Double, _ x: Double) -> Float {
        let k = min(max((x - a) / (b - a), 0), 1); return Float(k * k * (3 - 2 * k))
    }

    static func apply(_ r: Reaction, at t: Double, to u: inout LightUniforms) {
        u.t = Float(t)
        switch r {
        case .plugIn:
            // Gathers speed, as if the island is pulling it in, then the tail follows it through.
            u.plug = railLength(u) * Float(pow(min(t / arrival, 1), 1.5))
            u.tail = 420 - 360 * ramp(arrival - 0.05, arrival + 0.3, t)
            u.plugA = ramp(0, 0.06, t) * (1 - ramp(arrival + 0.05, arrival + 0.4, t))
            let k = min(max((t - arrival) / 0.55, 0), 1)
            u.hit = Float(1 - pow(1 - k, 2.6))
            u.hitA = t < arrival ? 0 : Float(pow(1 - k, 1.6))
            u.halo = ramp(arrival - 0.04, arrival + 0.08, t) * (1 - ramp(0.72, 1.17, t))
        case .unplug:
            let k = min(t / leaving, 1)
            u.unplug = railLength(u) * Float(1 - pow(k, 1.7) * 0.99)
            u.tail = 190
            u.unplugA = ramp(0, 0.08, t) * (1 - ramp(leaving - 0.12, leaving + 0.12, t))
            u.warm = 1 - ramp(leaving - 0.05, 1.57, t)
            u.halo = 0.7 * (1 - ramp(0.05, 0.5, t))
        case .glow(let warm):
            u.warm = warm ? 1 : 0
            u.halo = ramp(0, 0.3, t) * (1 - ramp(0.4, 0.88, t)) * 0.8
        }
    }
}

// MARK: - Window

private final class LightPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class LivingLight: NSObject {
    static let shared = LivingLight()

    private var renderer: LightRenderer?
    private var preparing = false
    private var panel: LightPanel?
    private var strips: [CAMetalLayer] = []
    private var link: CADisplayLink?
    private var started: CFTimeInterval?
    private var reaction: LightScore.Reaction?
    private var base = LightUniforms()
    private var run = 0
    private var awake: NSObjectProtocol?
    private var ports = ChargerPorts()
    private var side = ChargerSide.both

    private static let stripDepth: CGFloat = 112
    private static var gentle: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Compiles the shader off the main thread so the first reaction is instant.
    func prepare() {
        guard renderer == nil, !preparing else { return }
        preparing = true
        DispatchQueue.global(qos: .utility).async {
            let made = LightRenderer()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    LivingLight.shared.renderer = made
                    LivingLight.shared.preparing = false
                }
            }
        }
    }

    // MARK: Reactions

    func watchPorts() { ports.look(ChargerPorts.current(), now: Date()) }

    func powerChanged(plugged: Bool) {
        let now = Date(), found = ChargerPorts.current()
        side = plugged ? ports.pluggedIn(found, now: now) : ports.unplugged(found, now: now)
        guard Defaults[.chargingLight] else { return }
        play(Self.gentle ? .glow(warm: !plugged) : (plugged ? .plugIn : .unplug))
    }

    /// Headphones connected, or the battery is low.
    func moment(warm: Bool) {
        guard Defaults[.momentLight], panel == nil else { return }
        play(.glow(warm: warm))
    }

    // MARK: The notch it plays around

    private struct Target {
        let screen: NSScreen
        let size: CGSize
        let radius: CGFloat
    }

    private static func target() -> Target? {
        guard let vm = PinPresenter.viewModel(), !vm.hideOnClosed,
              let screen = vm.screenUUID.flatMap({ NSScreen.screen(withUUID: $0) }) ?? NSScreen.main else { return nil }
        if vm.notchState == .open { return Target(screen: screen, size: openNotchSize, radius: cornerRadiusInsets.opened.bottom) }
        var size = getClosedNotchSize(screenUUID: vm.screenUUID)
        let showing = BoringViewCoordinator.shared.expandingView
        if showing.show, showing.type == .battery, Defaults[.showPowerStatusNotifications] {
            size.width = 640
        } else if MusicManager.shared.isPlaying || !MusicManager.shared.isPlayerIdle {
            // The cover on one side and the waveform on the other make the closed notch wider.
            size.width += 2 * max(0, size.height - 12) + 20 + 2 * liveActivityEdgeMargin + 2
        }
        return Target(screen: screen, size: size, radius: cornerRadiusInsets.closed.bottom)
    }

    // MARK: Drawing

    @discardableResult
    func play(_ next: LightScore.Reaction) -> Bool {
        guard let renderer else {
            prepare()
            return false
        }
        guard let target = Self.target() else { return false }
        finish()
        let screen = target.screen, size = screen.frame.size
        let panel = makePanel(on: screen)
        guard let view = panel.contentView, let root = view.layer else {
            finish()
            return false
        }

        // macOS naps an idle background app, which could hold back the first frames.
        awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "Notch light")
        base = LightUniforms()
        base.W = Float(size.width)
        base.H = Float(size.height)
        base.pillX = Float(size.width / 2)
        base.pillY = 0
        base.pillW = Float(target.size.width)
        base.pillH = Float(target.size.height)
        base.pillR = Float(min(target.radius, target.size.height / 2))
        // On another screen there's no charger side to come from.
        base.side = (screen.safeAreaInsets.top > 0 ? side : .both).rawValue
        base.peak = Float(pow(min(max(screen.maximumPotentialExtendedDynamicRangeColorComponentValue, 1), 3), 1 / 2.2))

        // Only strips along the edges are drawn. Measured from the top left, in points.
        let depth = Self.stripDepth
        let top = CGRect(x: 0, y: 0, width: size.width, height: depth)
        let left = CGRect(x: 0, y: depth, width: depth, height: size.height - depth)
        let right = CGRect(x: size.width - depth, y: depth, width: depth, height: size.height - depth)
        var areas = [top]
        if next == .plugIn || next == .unplug {
            if base.side != ChargerSide.right.rawValue { areas.append(left) }
            if base.side != ChargerSide.left.rawValue { areas.append(right) }
        }
        let scale = screen.backingScaleFactor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        strips = areas.map { area in
            let layer = CAMetalLayer()
            layer.device = renderer.device
            layer.pixelFormat = LightRenderer.format
            layer.colorspace = CGColorSpace(name: CGColorSpace.extendedDisplayP3)
            layer.wantsExtendedDynamicRangeContent = base.peak > 1
            layer.isOpaque = false
            layer.framebufferOnly = true
            layer.contentsScale = scale
            layer.frame = CGRect(x: area.minX, y: size.height - area.maxY, width: area.width, height: area.height)
            layer.drawableSize = CGSize(width: (area.width * scale).rounded(), height: (area.height * scale).rounded())
            root.addSublayer(layer)
            return layer
        }
        CATransaction.commit()

        reaction = next
        started = nil
        panel.orderFrontRegardless()
        let display = view.displayLink(target: self, selector: #selector(tick(_:)))
        display.add(to: .main, forMode: .common)
        link = display
        // If the display never asks for frames, don't leave anything on screen.
        run += 1
        let mine = run
        DispatchQueue.main.asyncAfter(deadline: .now() + LightScore.duration(next) + 1) {
            MainActor.assumeIsolated {
                if LivingLight.shared.run == mine, LivingLight.shared.reaction != nil { LivingLight.shared.finish() }
            }
        }
        return true
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let reaction, let renderer else { return finish() }
        let now = link.targetTimestamp
        let begin = started ?? now
        started = begin
        let time = now - begin
        guard time < LightScore.duration(reaction) else { return finish() }
        // Follow the notch as it grows, so the glow keeps to its edge.
        if let target = Self.target() {
            base.pillW += (Float(target.size.width) - base.pillW) * 0.2
            base.pillH += (Float(target.size.height) - base.pillH) * 0.2
        }
        LightScore.apply(reaction, at: time, to: &base)
        guard let buffer = renderer.queue.makeCommandBuffer() else { return }
        for layer in strips {
            guard let drawable = layer.nextDrawable() else { continue }
            var uniforms = base
            uniforms.scale = Float(layer.contentsScale)
            uniforms.ox = Float(layer.frame.minX)
            uniforms.oy = base.H - Float(layer.frame.maxY)
            renderer.encode(uniforms, into: drawable.texture, buffer)
            buffer.present(drawable)
        }
        buffer.commit()
    }

    private func makePanel(on screen: NSScreen) -> LightPanel {
        let made = LightPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        made.level = .statusBar                       // over the menu bar, just under the notch
        made.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        made.isOpaque = false
        made.backgroundColor = .clear
        made.hasShadow = false
        made.ignoresMouseEvents = true
        made.hidesOnDeactivate = false
        made.isReleasedWhenClosed = false
        made.animationBehavior = .none
        made.setAccessibilityElement(false)
        made.contentView?.wantsLayer = true
        made.setFrame(screen.frame, display: false)
        panel = made
        return made
    }

    /// Takes everything down. Nothing of this is left running.
    func finish() {
        link?.invalidate()
        link = nil
        if let awake { ProcessInfo.processInfo.endActivity(awake) }
        awake = nil
        strips.forEach { $0.removeFromSuperlayer() }
        strips = []
        reaction = nil
        panel?.orderOut(nil)
        panel = nil
    }
}
