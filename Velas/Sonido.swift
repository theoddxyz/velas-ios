import AVFoundation

/// Sonido de la web (index.html, `son`, `toma`, `velaSon`, síntesis modal) en AVAudioEngine.
/// Cada gesto se mezcla entero en un buffer (síntesis + grabaciones de Kenney con su tono) y suena en una voz libre.
final class Sonido {
    static let shared = Sonido()
    let motor = AVAudioEngine()
    let sala = AVAudioUnitReverb()
    var voces: [AVAudioPlayerNode] = []
    let amb = AVAudioPlayerNode()
    let sr: Double = 44_100
    lazy var fmt = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 1)!
    var tomas: [String: [[Float]]] = [:]
    var ult: [String: Int] = [:]
    var siguiente = 0
    var listo = false

    static let TOMAS: [String: [String]] = [
        "atras": ["k-back_001", "k-back_002", "k-back_003", "k-back_004"],
        "tic": ["reloj-tic"], "bajar": ["k-switch_002", "k-switch_005", "k-switch_007"],
        "golpe": ["k-drop_002", "k-drop_003"], "suelta": ["k-click_002", "k-click_004", "k-toggle_002"],
        "revela": ["k-confirmation_002"], "gong": ["k-bong_001"], "gracias": ["gracias"],
        "lay": ["chip-lay-1", "chip-lay-2", "chip-lay-3"],
        "handle": (1...6).map { "chips-handle-\($0)" }, "stack": (1...6).map { "chips-stack-\($0)" },
        "collide": (1...4).map { "chips-collide-\($0)" }, "slide": (1...8).map { "card-slide-\($0)" },
        "place": (1...4).map { "card-place-\($0)" }, "brasa": ["brasa-1", "brasa-2", "brasa-3"],
        "hielo1": ["hielo-1"], "hielo2": ["hielo-2"], "hielo3": ["hielo-3"], "hielo4": ["hielo-4"], "hielo5": ["hielo-5"],
    ]

    /// en el simulador sin salida de audio el grafo queda suelto y play() tira una excepción de ObjC
    func conectado(_ n: AVAudioNode) -> Bool {
        let o = motor.outputNode.outputFormat(forBus: 0)
        guard o.channelCount > 0, o.sampleRate > 0, n.engine != nil else { return false }
        var x: AVAudioNode = n
        for _ in 0..<4 {
            guard let c = motor.outputConnectionPoints(for: x, outputBus: 0).first?.node else { return false }
            if c === motor.outputNode { return true }
            x = c
        }
        return false
    }

    func arrancar() {
        guard !listo else { return }
        listo = true
        try? AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        sala.loadFactoryPreset(.smallRoom)
        sala.wetDryMix = 15
        motor.attach(sala)
        motor.connect(sala, to: motor.mainMixerNode, format: fmt)
        for _ in 0..<12 {
            let p = AVAudioPlayerNode()
            motor.attach(p)
            motor.connect(p, to: sala, format: fmt)
            voces.append(p)
        }
        motor.attach(amb)
        motor.connect(amb, to: motor.mainMixerNode, format: fmt)
        motor.mainMixerNode.outputVolume = CommandLine.arguments.contains("-mudo") ? 0 : 1
        for (k, l) in Sonido.TOMAS { tomas[k] = l.compactMap(leer) }
        let cargadas = tomas.values.reduce(0) { $0 + $1.count }, total = Sonido.TOMAS.values.reduce(0) { $0 + $1.count }
        let faltan = Sonido.TOMAS.filter { (tomas[$0.key] ?? []).count < $0.value.count }.keys.sorted().joined(separator: ",")
        NSLog("Velas: tomas cargadas %d de %d, faltan: %@", cargadas, total, faltan)
        do { try motor.start() } catch { print("Velas: sin audio", error); return }
        guard motor.isRunning, conectado(voces[0]), conectado(amb) else { motor.stop(); return }
        voces.forEach { $0.play() }
        ambiente()
    }

    /// mp3 → muestras mono a 44,1 kHz
    func leer(_ n: String) -> [Float]? {
        guard let u = Bundle.main.url(forResource: n, withExtension: "mp3"), let f = try? AVAudioFile(forReading: u) else { return nil }
        let src = f.processingFormat
        guard let b = AVAudioPCMBuffer(pcmFormat: src, frameCapacity: AVAudioFrameCount(f.length)), (try? f.read(into: b)) != nil else { return nil }
        guard let conv = AVAudioConverter(from: src, to: fmt) else { return nil }
        let cap = AVAudioFrameCount(Double(b.frameLength) * sr / src.sampleRate) + 1024
        guard let o = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: cap) else { return nil }
        var dado = false
        conv.convert(to: o, error: nil) { _, st in
            if dado { st.pointee = .endOfStream; return nil }
            dado = true; st.pointee = .haveData; return b
        }
        return Array(UnsafeBufferPointer(start: o.floatChannelData![0], count: Int(o.frameLength)))
    }

    func ambiente() {
        guard let a = leer("ambiente") else { return }
        let n = min(a.count, Int(18.5 * sr)), cross = Int(sr)
        var d = Array(a[Int(sr)..<n])
        for i in 0..<cross { let u = Float(i) / Float(cross); d[i] = d[i] * sin(u * .pi / 2) + d[d.count - cross + i] * cos(u * .pi / 2) }
        d.removeLast(cross)
        guard let b = buffer(d.map { $0 * 0.12 }) else { return }
        amb.scheduleBuffer(b, at: nil, options: .loops)
        amb.play()
    }

    func buffer(_ m: [Float]) -> AVAudioPCMBuffer? {
        guard let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(m.count)) else { return nil }
        b.frameLength = AVAudioFrameCount(m.count)
        m.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress!, count: m.count) }
        return b
    }

    // ---------- mezcla de un gesto ----------
    final class Mix {
        var s: [Float]
        let sr: Float
        init(_ seg: Double, _ sr: Double) { s = [Float](repeating: 0, count: Int(seg * sr)); self.sr = Float(sr) }
        func add(_ x: [Float], en t: Double, vol: Float = 1) {
            let o = Int(Float(t) * sr)
            if o + x.count > s.count { s += [Float](repeating: 0, count: o + x.count - s.count) }
            for i in 0..<x.count { s[o + i] += x[i] * vol }
        }
    }
    static func rr(_ a: Double, _ b: Double) -> Double { .random(in: a...b) }

    func tocar(_ seg: Double = 2, _ f: (Mix) -> Void) {
        arrancar()
        guard motor.isRunning else { return }
        let m = Mix(seg, sr)
        f(m)
        var x = m.s
        var u = x.count
        while u > 0 && abs(x[u - 1]) < 1e-5 { u -= 1 }
        x = Array(x[0..<max(u, 1)]).map { 0.89 * tanh($0 * 1.6 * 1.3) / tanh(1.6) }
        guard let b = buffer(x) else { return }
        let p = voces[siguiente]
        siguiente = (siguiente + 1) % voces.count
        p.stop()
        p.scheduleBuffer(b, at: nil)
        p.play()
    }

    /// toma real: otra cada vez, tono y volumen al azar (web: toma)
    func toma(_ k: String, _ m: Mix, _ t: Double, _ vol: Float = 1, _ tono: Double = 1) -> Bool {
        guard let l = tomas[k], !l.isEmpty else { return false }
        var i = Int.random(in: 0..<l.count)
        if l.count > 1 && i == ult[k] { i = (i + 1) % l.count }
        ult[k] = i
        let r = k == "gracias" ? 1 : tono * Sonido.rr(0.94, 1.06), x = l[i]
        let n = Int(Double(x.count) / r)
        var y = [Float](repeating: 0, count: n)
        for j in 0..<n { let p = Double(j) * r, a = Int(p), f = Float(p - Double(a)); y[j] = a + 1 < x.count ? x[a] * (1 - f) + x[a + 1] * f : 0 }
        m.add(y, en: t, vol: vol * Float(Sonido.rr(0.8, 1.05)))
        return true
    }

    // ---------- síntesis (web: golpeS, tono, barre) ----------
    typealias Modos = [(Double, Double, Double)]
    static let FICHA: Modos = [(2950, 0.035, 1), (4400, 0.028, 0.7), (6500, 0.02, 0.45), (9100, 0.012, 0.25)]
    static let PANO: Modos = [(180, 0.03, 0.5), (420, 0.02, 0.35), (900, 0.012, 0.2)]
    static let LATON: Modos = [(1568, 0.9, 0.7), (3920, 0.5, 0.35), (5300, 0.3, 0.18), (7600, 0.15, 0.1)]
    static let BOTON: Modos = [(1150, 0.025, 0.8), (2600, 0.015, 0.5), (5200, 0.008, 0.3)]
    static let MADERA: Modos = [(620, 0.05, 0.7), (1350, 0.035, 0.45), (2900, 0.02, 0.25)]

    /// excitación corta de ruido → resonadores pasa-banda de la pieza
    func golpe(_ m: Mix, _ t: Double, _ modos: Modos, _ f: Double = 1, _ ms: Double = 2.5) {
        let ne = max(8, Int(ms / 1000 * sr))
        let ex = (0..<ne).map { i in Float.random(in: -1...1) * exp(-Float(i) / (Float(ne) * 0.25)) * Float(f) }
        let largo = Int((modos.map { $0.1 }.max() ?? 0.05) * 6 * sr) + ne
        var out = [Float](repeating: 0, count: largo)
        for (fr0, dec, ga) in modos {
            let fr = fr0 * Sonido.rr(0.97, 1.03)
            let q = min(400, max(1.5, .pi * fr * dec / 2.2))
            var bq = Biquad.bandpass(fr, q, sr)
            let g = Float(ga * sqrt(q) * 0.35)
            for i in 0..<largo { out[i] += bq.paso(i < ne ? ex[i] : 0) * g }
        }
        m.add(out, en: t)
    }

    enum Onda { case seno, triangulo }
    func tono(_ m: Mix, _ t: Double, _ f: Double, _ dur: Double, _ vol: Double, _ o: Onda = .seno, hasta f1: Double? = nil) {
        let n = Int((dur + 0.02) * sr)
        var y = [Float](repeating: 0, count: n), fase = 0.0
        for i in 0..<n {
            let tt = Double(i) / sr
            let fr = f1.map { f * pow($0 / f, min(1, tt / dur)) } ?? f
            fase += fr / sr
            let v = o == .seno ? sin(2 * .pi * fase) : 4 * abs(fase - floor(fase + 0.5)) - 1
            let env = tt < 0.004 ? tt / 0.004 * vol : vol * pow(0.0001 / vol, min(1, (tt - 0.004) / max(0.001, dur - 0.004)))
            y[i] = Float(v * env)
        }
        m.add(y, en: t)
    }

    func barre(_ m: Mix, _ t: Double, _ f0: Double, _ f1: Double, _ dur: Double, _ vol: Double, _ q: Double = 2) {
        let n = Int(dur * sr)
        var y = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let u = Double(i) / Double(n)
            y[i] = Float.random(in: -1...1) * Float(sin(.pi * u))
        }
        var bq = Biquad.bandpass(f0, q, sr)
        for i in 0..<n {
            if i % 64 == 0 { bq.ajustar(f0 * pow(f1 / f0, Double(i) / Double(n)), q, sr) }
            y[i] = bq.paso(y[i]) * Float(vol)
        }
        m.add(y, en: t)
    }

    // ---------- los gestos del juego (web: SON + REAL) ----------
    func ficha() { tocar(1) { m in if !toma("lay", m, 0, 0.9) { golpe(m, 0, Sonido.PANO, 0.5, 6); for (i, d) in [0, 0.045, 0.075].enumerated() { golpe(m, d, Sonido.FICHA, 0.55 - Double(i) * 0.15, 1.6) } } } }
    func elige() { tocar(1) { m in if !toma("handle", m, 0, 0.5 * 0.56) { golpe(m, 0, Sonido.FICHA, 0.25, 1) } } }
    func boton() { tocar(1) { m in if toma("bajar", m, 0, 1, Sonido.rr(0.95, 1.05)) { _ = toma("golpe", m, 0.03, 0.8, Sonido.rr(0.9, 1.05)); _ = toma("suelta", m, Sonido.rr(0.2, 0.26), 0.65, Sonido.rr(0.97, 1.04)) } else { golpe(m, 0, Sonido.BOTON, 0.7, 1.2) } } }
    func abre() { tocar(0.4) { m in barre(m, 0, 700, 2600, 0.16, 0.22, 1.5) } }
    func cierra() { tocar(0.4) { m in barre(m, 0, 2400, 600, 0.13, 0.18, 1.5) } }
    func compra() { tocar(1) { m in golpe(m, 0, Sonido.PANO, 0.4 * 3.2, 5); tono(m, 0.03, 1760, 0.5, 0.05 * 3.2); tono(m, 0.09, 2637, 0.6, 0.04 * 3.2) } }
    func reloj() { tocar(0.3) { m in golpe(m, 0, [(3400, 0.01, 0.6), (6100, 0.006, 0.3)], 0.06, 0.6) } }
    func ultimo(_ r: Double) {
        let n = r <= 3 ? 4 : r <= 6 ? 2 : 1
        tocar(1.2) { m in for i in 0..<n { let t = Double(i) / Double(n); if !toma("tic", m, t, Float(0.5 + 0.4 * (1 - r / 10)), 1 + (10 - r) * 0.03) { golpe(m, t, [(2200, 0.02, 0.8), (4800, 0.01, 0.4)], 0.18, 0.8) } } }
    }
    func apoyoTapa() { tocar(1) { m in _ = toma("place", m, 0, 0.28, 0.8) } }
    func sacudir() { tocar(1) { m in golpe(m, 0, Sonido.PANO, 0.6, 8); _ = toma("handle", m, 0, 0.8, Sonido.rr(0.9, 1.1)) } }

    /// web: velaSon — altura = nota, verde mayor / roja menor, cuerpo = largo, mechas = glissando
    func vela(_ v: [Double], lohi: (Double, Double), fuerte: Bool = false) {
        let (o, h, l, cl) = (v[1], v[2], v[3], v[4]), R = max(1e-9, lohi.1 - lohi.0), K = fuerte ? 1.8 : 1.0
        let cu = abs(cl - o) / R, ma = (h - max(o, cl)) / R, me = (min(o, cl) - l) / R, verde = cl >= o, niv = ((o + cl) / 2 - lohi.0) / R
        let esc = verde ? [0, 2, 4, 7, 9, 12, 14, 16] : [0, 2, 3, 7, 8, 12, 14, 15]
        let gr = esc[min(esc.count - 1, max(0, Int(niv * Double(esc.count))))]
        let f = (verde ? 261.6 : 220) * pow(2, Double(gr) / 12)
        let dur = (0.08 + cu * 2.2) * K, vol = min(0.09, (0.025 + cu * 0.5) * K)
        tocar(dur + 2) { m in
            tono(m, 0, f, dur, vol, verde ? .triangulo : .seno, hasta: f * (verde ? 1.03 : 0.97))
            tono(m, 0.01, f * pow(2, (verde ? 4.0 : 3.0) / 12), dur * 0.7, vol * 0.35)
            for (mm, arr) in [(ma, true), (me, false)] where mm >= 0.004 {
                let d = (0.04 + mm * 1.6) * K
                tono(m, 0, f * 2, d, vol * 0.3, hasta: f * 2 * pow(2, (arr ? 1 : -1) * min(12, mm * 60) / 12))
            }
        }
    }

    /// web: tension() + corte con toma revela/gong
    func revela() { tocar(2) { m in _ = toma("revela", m, 0, 0.9 * 7); _ = toma("gong", m, 0, 0.35 * 7) } }
    func tension() {
        tocar(1.4) { m in
            var tt = 0.0
            while tt < 1.1 { golpe(m, tt, Sonido.PANO, 0.35 + 0.75 * tt / 1.1, 4); tt += max(0.035, 0.16 * pow(1 - tt / 1.1, 1.4)) }
        }
    }
    var REV = 0
    func tramo() { let k = REV; REV += 1; tocar(0.3) { m in tono(m, 0, Sonido.rr(500, 560) * pow(1.06, Double(k)), 0.12, 0.03 * 7, .triangulo) } }

    var ESC0 = 0
    /// web: premio0 — más notas y más brillo cuanto más se gana
    func premio(_ monto: Int) {
        let niv = monto >= 500 ? 4 : monto >= 150 ? 3 : monto >= 50 ? 2 : 1
        ESC0 = (ESC0 + 1 + Int.random(in: 0...1)) % 4
        let PEN = [0, 2, 4, 7, 9], raiz = 261.6 * pow(2, Double([0, 2, 5, 7][ESC0]) / 12)
        let notas = [3, 5, 8, 13][niv - 1], paso = [0.11, 0.09, 0.075, 0.06][niv - 1], sube = Double.random(in: 0...1) < 0.7
        tocar(5) { m in
            for i in 0..<notas {
                let k = sube ? i : notas - 1 - i, o = k / 5
                let f = raiz * pow(2, Double(PEN[k % 5] + 12 * o) / 12) * (niv > 2 ? 2 : 1), t = Double(i) * paso + Sonido.rr(0, 0.008)
                tono(m, t, f, 0.35 + Double(niv) * 0.12, 0.05 + 0.012 * Double(niv), .triangulo)
                if niv >= 2 { tono(m, t + 0.003, f * 2, 0.25 + Double(niv) * 0.1, 0.015 * Double(niv)) }
                if niv >= 3 && i % 2 == 0 { golpe(m, t, Sonido.LATON, 0.15 + 0.05 * Double(niv), 3) }
            }
            let fin = Double(notas) * paso
            if niv >= 2 { for (j, x) in [0, 4, 7].enumerated() { tono(m, fin + Double(j) * 0.006, raiz * 2 * pow(2, Double(x) / 12), 0.9 + Double(niv) * 0.3, 0.03 + 0.01 * Double(niv), .triangulo) } }
            if niv >= 3 { golpe(m, fin, Sonido.LATON, 0.6, 4) }
            for i in 0..<[2, 5, 10, 18][niv - 1] { golpe(m, fin + 0.05 + Double(i) * Sonido.rr(0.03, 0.07), Sonido.FICHA, Sonido.rr(0.2, 0.5), 1.4) }
        }
    }
    /// web: fichaSuena — cada ficha del pago al caer
    func fichaPago(_ v: Int, _ n: Int) {
        let tonos: [Int: Double] = [5: 1.28, 25: 1.06, 100: 0.86, 500: 0.74]
        let kt: Double = tonos[v] ?? 1
        tocar(1) { m in
            _ = toma("lay", m, 0, Float(0.95 / sqrt(1 + Double(n) / 5) * Sonido.rr(0.8, 1.1)), kt * Sonido.rr(0.96, 1.04))
            if v >= 100 { tono(m, 0, v >= 500 ? 2350 : 1500, v >= 500 ? 0.7 : 0.25, v >= 500 ? 0.16 : 0.06) }
        }
    }
    func remate(_ tot: Int) {
        let k = min(4, 1 + Int(log10(max(1, Double(tot) / 5))))
        tocar(2) { m in for j in 0..<k { _ = toma("stack", m, Double(j) * 0.11, Float(0.55 + 0.1 * Double(j)), 1 - 0.06 * Double(j)) }; if k >= 3 { _ = toma("collide", m, Double(k) * 0.11, 0.5, 0.8) } }
    }
    func gana() { tocar(2) { m in if toma("stack", m, 0, 0.8) { _ = toma("collide", m, 0.12, 0.6); _ = toma("stack", m, 0.3, 0.6) } } }
    /// web: derrota — corta, grave y amable
    func derrota() {
        let k = Sonido.rr(0.94, 1.06), A = [[392, 349.2, 311.1], [440, 392, 349.2], [349.2, 311.1, 261.6]].randomElement()!
        tocar(2) { m in
            _ = toma("atras", m, 0, 1, Sonido.rr(0.92, 1.06))
            for (i, f) in A.enumerated() {
                tono(m, 0.05 + Double(i) * Sonido.rr(0.09, 0.12), f * k, 0.42, 0.16, .triangulo)
                tono(m, 0.05 + Double(i) * 0.1, f * k * 2, 0.25, 0.05)
            }
            golpe(m, 0, Sonido.MADERA, 0.9, 4)
        }
    }
    func recarga() { tocar(1.2) { m in for i in 0..<6 { golpe(m, Double(i) * 0.07, Sonido.FICHA, 0.45 * 3.2, 1.4) }; tono(m, 0.45, 1046, 0.6, 0.04 * 3.2) } }
    /// el hielo del vaso: la toma que eligió en la ayuda (0 = ninguna)
    func hielo(_ k: Int) { guard k > 0 else { return }; tocar(4) { m in _ = toma("hielo\(k)", m, 0, 1, 1) } }
    func pierde() { tocar(1.5) { m in _ = toma("collide", m, 0, 0.55, 0.85) } }
    func suave() { tocar(1) { m in _ = toma("slide", m, 0, 0.35) } }
}

/// Filtro pasa-banda (RBJ Audio EQ Cookbook), igual que BiquadFilter 'bandpass' de la web.
struct Biquad {
    var b0: Float = 0, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
    var x1: Float = 0, x2: Float = 0, y1: Float = 0, y2: Float = 0
    static func bandpass(_ f: Double, _ q: Double, _ sr: Double) -> Biquad { var b = Biquad(); b.ajustar(f, q, sr); return b }
    mutating func ajustar(_ f: Double, _ q: Double, _ sr: Double) {
        let w = 2 * .pi * min(f, sr * 0.45) / sr, al = sin(w) / (2 * q), a0 = 1 + al
        b0 = Float(al / a0); b1 = 0; b2 = Float(-al / a0); a1 = Float(-2 * cos(w) / a0); a2 = Float((1 - al) / a0)
    }
    mutating func paso(_ x: Float) -> Float {
        let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1; x1 = x; y2 = y1; y1 = y
        return y
    }
}
