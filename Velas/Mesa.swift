import SwiftUI
import RealityKit
import UIKit

/// Medidas de la web (index.html, objeto L y CAMB), mismas unidades y ejes: x derecha, y arriba, z hacia el jugador.
enum L {
    static let chart: (x: Float, z: Float, w: Float, h: Float) = (-2.113, -1.806, 15.53, 4.44)
    static let camAlto: Float = 54.76
    static var mesaW: Float { 2 * camAlto * 18 / 80 }
    static var mesaH: Float { mesaW * 2 / 3 }
    static let N = 22
    static let reloj: SIMD2<Float> = [8.349, 1.191]
    static let pilas: [SIMD2<Float>] = [[4.859, 1.98], [4.859, 2.63], [4.859, 3.28], [4.859, 3.93]]
    static let zona: [Character: SIMD2<Float>] = ["r": [-7.22, 2.807], "g": [-0.734, 2.807]]
    static let zw: SIMD2<Float> = [5.97, 3.1]
    static let RR: Float = 1.191 / 1.272
}

/// Perillas para comparar fotos sin recompilar: -luz K multiplica todas las luces.
enum Arg {
    static func f(_ n: String, _ d: Float) -> Float {
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: n), i + 1 < a.count, let v = Float(a[i + 1]) { return v }
        return d
    }
    static func tiene(_ n: String) -> Bool { CommandLine.arguments.contains(n) }
}

final class VistaMesa: ARView {
    var alCambiar: ((ARView) -> Void)?
    override func layoutSubviews() { super.layoutSubviews(); alCambiar?(self) }
}

struct MesaVista: UIViewRepresentable {
    let mesa: Mesa
    func makeUIView(context: Context) -> VistaMesa {
        let v = VistaMesa(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        v.environment.background = .color(.black)
        v.renderOptions = [.disableMotionBlur, .disableDepthOfField, .disableGroundingShadows, .disableCameraGrain]
        v.environment.lighting.intensityExponent = Arg.f("-ibl", -3)
        mesa.armar(en: v)
        v.alCambiar = { [weak mesa] v in mesa?.encuadrar(v) }
        v.addGestureRecognizer(UITapGestureRecognizer(target: mesa, action: #selector(Mesa.toco(_:))))
        return v
    }
    func updateUIView(_ v: VistaMesa, context: Context) {}
}

enum Fase { case inicio, dibuja, apuesta, revela, sinTiempo }

@MainActor
final class Mesa: NSObject, ObservableObject {
    // ---------- estado del juego (web: let fichas, fin, valor, fase, lado, apuesta, ses) ----------
    @Published var fichas: Int = UserDefaults.standard.object(forKey: "velaFichas") as? Int ?? 1000
    @Published var cartel: String?
    @Published var tabla = false
    @Published var ayuda = false
    @Published var rectGrafico = CGRect.zero
    @Published var pico: Int = UserDefaults.standard.object(forKey: "velaPico") as? Int ?? 1000
    var fichasIni: Int?
    let carta = Entity(), frente = ModelEntity(), dorso = ModelEntity()
    static let DEN = [5, 25, 100, 500]
    static let PRECIO = [1: 50, 3: 130, 5: 200]
    static let TURNOS = 7, SESION: TimeInterval = 180
    var fin = Date.distantPast, pausa: Date?
    var valor = 25, fase = Fase.inicio, lado: Character?, apuesta = 0, luz = 1
    var ses: [Bool] = []
    var stock: [Int: Int] = [:]
    var tiempoAbierto = false, toquesR = 0, tR: Task<Void, Never>?
    var vel: [[Double]] = [], empresa = ""

    // ---------- escena ----------
    let raiz = AnchorEntity(world: .zero)
    let cam = PerspectiveCamera()
    var velas: [Entity] = []
    var lohi: (Float, Float) = (0, 1)
    var escZ: Float = 1
    var tamanio: CGSize = .zero
    weak var vista: ARView?
    let grupo = Entity(), tapa = Entity(), reloj = Entity(), caraReloj = ModelEntity()
    var pilas: [Int: Entity] = [:]
    var pilaZona: [Character: [Entity]] = ["r": [], "g": []]
    var opT: [Entity] = []

    func armar(en v: ARView) {
        vista = v
        v.scene.addAnchor(raiz)
        raiz.addChild(cam)
        raiz.addChild(grupo)
        ponerMesa()
        ponerLuces()
        ponerTapa()
        ponerReloj()
        ponerPilasYZonas()
        ponerCarta()
        ponerVaso()
        dibujarBanca()
        Sonido.shared.arrancar()
        Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.cadaCuarto() }
        }
        Task { try? await Task.sleep(for: .milliseconds(500)); await nueva() }
        if Arg.tiene("-prueba") { Task { await pruebaSola() } }
        if Arg.tiene("-ayuda") { Task { try? await Task.sleep(for: .seconds(3)); ayuda = true } }
    }

    // ---------- cámara: la de Blender (36 arriba), encuadra con el lente; entra el marco entero ----------
    func encuadrar(_ v: ARView) {
        let s = v.bounds.size
        guard s.width > 0, s != tamanio else { return }
        tamanio = s
        let a = Float(s.width / s.height), vert = false
        let MW: Float = 23.2 * 1.1, MH: Float = 11 * 1.25
        let (AW, AH) = vert ? (MH, MW) : (MW, MH)
        let hc = L.camAlto
        let tv = max(AH / 2 / hc, AW / 2 / (hc * a))
        cam.camera.fieldOfViewInDegrees = 2 * atan(tv) * 180 / .pi
        cam.camera.near = 20
        cam.camera.far = 120
        cam.look(at: .zero, from: [0, hc, 0.001], upVector: vert ? [-1, 0, 0] : [0, 0, -1], relativeTo: nil)
    }

    // ---------- mesa horneada (Cycles, blender/tablero.py): una foto sin luz encima ----------
    func ponerMesa() {
        guard let tex = Mesa.textura("mesa", "jpg") else { return }
        var m = UnlitMaterial()
        m.color = .init(tint: .white, texture: .init(tex))
        let tb = ModelEntity(mesh: .generatePlane(width: L.mesaW, depth: L.mesaH), materials: [m])
        tb.position.y = 0.006
        raiz.addChild(tb)
    }

    static func textura(_ n: String, _ ext: String) -> TextureResource? {
        guard let p = Bundle.main.path(forResource: n, ofType: ext), let img = UIImage(contentsOfFile: p), let cg = img.cgImage else { return nil }
        return try? TextureResource(image: cg, options: .init(semantic: .color))
    }
    static func textura(_ img: UIImage) -> TextureResource? {
        img.cgImage.flatMap { try? TextureResource(image: $0, options: .init(semantic: .color)) }
    }

    // ---------- luces copiadas de blender/tablero_luces_mitad.blend (como en la web) ----------
    func ponerLuces() {
        let k = Arg.f("-luz", 1)
        let lampara = Entity()
        var p = PointLightComponent(color: UIColor(red: 1, green: 0.93, blue: 0.82, alpha: 1),
                                    intensity: 26_000 * k, attenuationRadius: 60)
        p.attenuationFalloffExponent = 2
        lampara.components.set(p)
        lampara.position = [0.168, 18, -6.108]
        raiz.addChild(lampara)

        for (c, pos, d, P) in [(UIColor(red: 1, green: 0.0342, blue: 0, alpha: 1), SIMD3<Float>(25.5, 5.645, 9.711), SIMD3<Float>(-0.9149, 0, -0.4037), Float(200.75)),
                               (UIColor(red: 0, green: 0.106, blue: 1, alpha: 1), SIMD3<Float>(-18.09, 1.078, -3.386), SIMD3<Float>(0.68, 0, 0.7332), Float(176.25))] {
            let e = Entity()
            e.components.set(SpotLightComponent(color: c, intensity: P * 60 * k, innerAngleInDegrees: 60, outerAngleInDegrees: 88, attenuationRadius: 60))
            e.look(at: pos + d * 10, from: pos, relativeTo: nil)
            raiz.addChild(e)
        }

        let ras = Entity()
        var dl = DirectionalLightComponent(color: UIColor(red: 1, green: 0.886, blue: 0.75, alpha: 1), intensity: 400 * k)
        dl.isRealWorldProxy = false
        ras.components.set(dl)
        ras.look(at: .zero, from: [-9, 5, -4], relativeTo: nil)
        raiz.addChild(ras)
    }

    // ---------- velas (web: velaObj / armar) ----------
    func Zp(_ p: Float) -> Float { L.chart.z + L.chart.h / 2 - (p - lohi.0) * escZ }
    func Zc(_ p: Float) -> Float {
        let ZM: Float = 0.1
        return min(L.chart.z + L.chart.h / 2 - ZM, max(L.chart.z - L.chart.h / 2 + ZM, Zp(p)))
    }
    func XV(_ i: Int) -> Float { L.chart.x - L.chart.w / 2 + (Float(i) + 0.5) * L.chart.w / Float(L.N) }

    static func pbr(_ hex: UInt32, rough: Float = 0.6, cc: Float = 0.15, metal: Float = 0) -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: color(hex))
        m.roughness = .init(floatLiteral: rough)
        m.metallic = .init(floatLiteral: metal)
        m.clearcoat = .init(floatLiteral: cc)
        m.clearcoatRoughness = 0.5
        return m
    }
    static func color(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
    let verde = Mesa.pbr(0x157a55), roja = Mesa.pbr(0xa5222f)

    lazy var texSombra: TextureResource? = {
        let r = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 128))
        let img = r.image { c in
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [UIColor(white: 0, alpha: 1).cgColor, UIColor(white: 0, alpha: 0.75).cgColor, UIColor(white: 0, alpha: 0).cgColor] as CFArray, locations: [0, 0.55, 1])!
            c.cgContext.drawRadialGradient(g, startCenter: CGPoint(x: 64, y: 64), startRadius: 0, endCenter: CGPoint(x: 64, y: 64), endRadius: 64, options: [])
        }
        return Mesa.textura(img)
    }()

    func sombraDe(_ w: Float, _ d: Float, _ op: Float) -> ModelEntity {
        var m = UnlitMaterial()
        if let t = texSombra {
            m.color = .init(tint: .black, texture: .init(t))
            m.blending = .transparent(opacity: .init(floatLiteral: op))
        }
        return ModelEntity(mesh: .generatePlane(width: w, depth: d), materials: [m])
    }

    /// Cada vela es un grupo con el pivote en su apertura: crece desde ahí escalando z (web: crece()).
    func armarVelas() {
        grupo.children.removeAll()
        velas = []
        guard vel.count == L.N else { return }
        let kn = vel.prefix(L.N - 1)
        let lo0 = Float(kn.map { $0[3] }.min()!), hi0 = Float(kn.map { $0[2] }.max()!)
        let pad = (hi0 - lo0) * 0.42
        lohi = (lo0 - pad, hi0 + pad)
        escZ = L.chart.h / (lohi.1 - lohi.0)
        let bw = min(0.36, L.chart.w / Float(L.N) * 0.6)
        for (i, v) in vel.enumerated() {
            let o = Float(v[1]), h = Float(v[2]), l = Float(v[3]), c = Float(v[4])
            let g = Entity()
            let m = c >= o ? verde : roja
            let zo = Zc(o)
            let zb = min(Zc(o), Zc(c)), lb = max(0.06, abs(Zc(o) - Zc(c)))
            let cu = ModelEntity(mesh: .generateBox(width: bw, height: 0.55, depth: lb, cornerRadius: min(0.03, lb / 2 - 0.001)), materials: [m])
            cu.position = [0, 0.26, zb + lb / 2 - zo]
            let lm = max(0.06, Zc(l) - Zc(h))
            let me = ModelEntity(mesh: .generateCylinder(height: lm, radius: 0.034), materials: [m])
            me.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
            me.position = [0, 0.26, (Zc(h) + Zc(l)) / 2 - zo]
            let so = sombraDe(bw * 2.1, lb + 0.42, 0.75)
            so.position = [0.16, 0.012, zb + lb / 2 + 0.2 - zo]
            g.addChild(so); g.addChild(me); g.addChild(cu)
            g.position = [XV(i), 0, zo]
            g.scale = [1, 1, 0.02]
            g.isEnabled = false
            grupo.addChild(g)
            velas.append(g)
        }
    }

    // ---------- tapa: tapa la última vela ----------
    func ponerTapa() {
        let tw = L.chart.w / Float(L.N) * 1.1
        let tb = ModelEntity(mesh: .generateBox(width: tw, height: 0.1, depth: L.chart.h + 0.11, cornerRadius: 0.06), materials: [Mesa.pbr(0x050505, rough: 0.78, cc: 0.06)])
        tb.position.y = 0.05
        tb.generateCollisionShapes(recursive: false)
        tb.name = "tapa"
        tapa.addChild(tb)
        tapa.position = [XV(L.N - 1), 0, L.chart.z]
        tapa.isEnabled = false
        raiz.addChild(tapa)
    }

    // ---------- reloj-botón: la foto horneada del botón y el aro del tiempo encima ----------
    func ponerReloj() {
        if let t = Mesa.textura("boton", "png") {
            var m = UnlitMaterial()
            m.color = .init(tint: .white, texture: .init(t))
            m.blending = .transparent(opacity: .init(floatLiteral: 1))
            let s = ModelEntity(mesh: .generatePlane(width: 3.4, depth: 3.4), materials: [m])
            s.position.y = 0.003
            reloj.addChild(s)
        }
        caraReloj.model = ModelComponent(mesh: .generatePlane(width: L.RR * 2, depth: L.RR * 2), materials: [UnlitMaterial()])
        caraReloj.position.y = 0.21
        reloj.addChild(caraReloj)
        let hit = Entity()
        hit.name = "reloj"
        hit.components.set(CollisionComponent(shapes: [.generateBox(size: [L.RR * 2.2, 0.6, L.RR * 2.2])]))
        hit.position.y = 0.3
        reloj.addChild(hit)
        reloj.position = [L.reloj.x, 0, L.reloj.y]
        raiz.addChild(reloj)
        pintarReloj(0)
    }

    var ultF = -1, ultS = 0, esperaTabla = false
    let S = Sonido.shared
    var lh: (Double, Double) { (Double(lohi.0), Double(lohi.1)) }
    /// web: cara.userData.pinta — doce marcas y un aro ámbar que se va vaciando.
    func pintarReloj(_ f: Double) {
        let q = Int(f * 360)
        guard q != ultF else { return }
        ultF = q
        let n: CGFloat = 256, u = n / CGFloat(L.RR * 2)
        let img = UIGraphicsImageRenderer(size: CGSize(width: n, height: n)).image { c in
            let x = c.cgContext, ce = n / 2, r = ce * 0.86
            x.setLineCap(.round)
            x.setStrokeColor(UIColor(red: 214 / 255, green: 165 / 255, blue: 52 / 255, alpha: 0.9).cgColor)
            x.setLineWidth(0.028 * u)
            for i in 0..<12 {
                let a = CGFloat(i) / 12 * .pi * 2
                x.move(to: CGPoint(x: ce + sin(a) * r * 1.02, y: ce - cos(a) * r * 1.02))
                x.addLine(to: CGPoint(x: ce + sin(a) * r * 1.12, y: ce - cos(a) * r * 1.12))
            }
            x.strokePath()
            x.setStrokeColor(UIColor(red: 254 / 255, green: 198 / 255, blue: 46 / 255, alpha: 0.12).cgColor)
            x.setLineWidth(0.09 * u)
            x.addArc(center: CGPoint(x: ce, y: ce), radius: r, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            x.strokePath()
            if f > 0 {
                x.setStrokeColor(UIColor(red: 254 / 255, green: 198 / 255, blue: 46 / 255, alpha: 1).cgColor)
                x.addArc(center: CGPoint(x: ce, y: ce), radius: r, startAngle: -.pi / 2, endAngle: -.pi / 2 + CGFloat(f) * .pi * 2, clockwise: false)
                x.strokePath()
            }
        }
        guard let t = Mesa.textura(img) else { return }
        var m = UnlitMaterial()
        m.color = .init(tint: .white, texture: .init(t))
        m.blending = .transparent(opacity: .init(floatLiteral: 1))
        caraReloj.model?.materials = [m]
    }

    // ---------- fichas ----------
    static let fondoF: [Int: UInt32] = [5: 0xe9e3d6, 25: 0xfec62e, 100: 0x151515, 500: 0x5a0f1e]
    var mallaF: MeshResource = .generateCylinder(height: 0.075, radius: 0.3)
    var caraF: MeshResource = .generatePlane(width: 0.6, depth: 0.6, cornerRadius: 0.3)
    var matF: [Int: (PhysicallyBasedMaterial, PhysicallyBasedMaterial)] = [:]

    func materialesFicha(_ v: Int) -> (PhysicallyBasedMaterial, PhysicallyBasedMaterial) {
        if let m = matF[v] { return m }
        let fondo = Mesa.color(Mesa.fondoF[v]!)
        let tinta: UIColor = v >= 100 ? Mesa.color(0xfec62e) : Mesa.color(0x141414)
        let img = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256)).image { c in
            let x = c.cgContext
            fondo.setFill(); x.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
            tinta.setFill()
            for i in 0..<8 {
                x.saveGState(); x.translateBy(x: 128, y: 128); x.rotate(by: CGFloat(i) / 8 * .pi * 2)
                x.fill(CGRect(x: -9, y: -124, width: 18, height: 26)); x.restoreGState()
            }
            x.setStrokeColor(tinta.withAlphaComponent(0.5).cgColor); x.setLineWidth(3)
            x.addArc(center: CGPoint(x: 128, y: 128), radius: 80, startAngle: 0, endAngle: .pi * 2, clockwise: false); x.strokePath()
            let s = NSAttributedString(string: "\(v)", attributes: [.font: UIFont.systemFont(ofSize: 62, weight: .heavy), .foregroundColor: tinta])
            let b = s.size(); s.draw(at: CGPoint(x: 128 - b.width / 2, y: 134 - b.height / 2))
        }
        var cara = PhysicallyBasedMaterial()
        if let t = Mesa.textura(img) { cara.baseColor = .init(tint: .white, texture: .init(t)) }
        cara.roughness = 0.45; cara.clearcoat = 0.3
        var canto = PhysicallyBasedMaterial()
        canto.baseColor = .init(tint: fondo)
        canto.roughness = 0.45; canto.clearcoat = 0.3
        if v == 25 { cara.metallic = 0.7; canto.metallic = 0.7; cara.roughness = 0.32; canto.roughness = 0.32 }
        if v == 100 { cara.roughness = 0.6; canto.roughness = 0.6; cara.clearcoat = 0.7; canto.clearcoat = 0.7 }
        if v == 500 { cara.roughness = 0.3; canto.roughness = 0.3; cara.clearcoat = 1.0; canto.clearcoat = 1.0 }
        matF[v] = (canto, cara)
        return (canto, cara)
    }

    func fichaObj(_ v: Int) -> Entity {
        let (canto, cara) = materialesFicha(v)
        let e = Entity()
        let c = ModelEntity(mesh: mallaF, materials: [canto])
        let t = ModelEntity(mesh: caraF, materials: [cara])
        t.position.y = 0.0376
        e.addChild(c); e.addChild(t)
        e.orientation = simd_quatf(angle: .random(in: 0...6), axis: [0, 1, 0])
        e.name = "f\(v)"
        return e
    }

    func ponerPilasYZonas() {
        for (i, v) in Mesa.DEN.enumerated() {
            let g = Entity()
            g.position = [L.pilas[i].x, 0.1, L.pilas[i].y]
            let hit = Entity()
            hit.name = "pila-\(v)"
            hit.components.set(CollisionComponent(shapes: [.generateBox(size: [1.5, 1.4, 0.62])]))
            hit.position.y = 0.7
            g.addChild(hit)
            raiz.addChild(g)
            pilas[v] = g
        }
        for (k, p) in L.zona {
            let z = Entity()
            z.name = "zona-\(k)"
            z.components.set(CollisionComponent(shapes: [.generateBox(size: [L.zw.x, 0.3, L.zw.y])]))
            z.position = [p.x, 0.15, p.y]
            raiz.addChild(z)
        }
    }

    // web: repartir() / stockDe()
    static func repartir(_ f: Int) -> [Int: Int] {
        var d = [5: 0, 25: 0, 100: 0, 500: 0], r = f
        let res = [5: 10, 25: 8, 100: 8]
        for v in [5, 25, 100] { let n = min(res[v]!, r / v); d[v] = n; r -= n * v }
        for v in [500, 100, 25, 5] { let n = r / v; d[v]! += n; r -= n * v }
        return d
    }
    func stockDe() -> [Int: Int] {
        if Mesa.DEN.reduce(0, { $0 + $1 * (stock[$1] ?? 0) }) != fichas { stock = Mesa.repartir(fichas) }
        return stock
    }

    /// web: dibujarBanca — pilas de cada valor (una columna hasta 16), la elegida levantada.
    func dibujarBanca() {
        UserDefaults.standard.set(fichas, forKey: "velaFichas")
        if fichas > pico { pico = fichas; UserDefaults.standard.set(pico, forKey: "velaPico") }
        let c = stockDe()
        for v in Mesa.DEN {
            guard let g = pilas[v] else { continue }
            for o in g.children where o.name.hasPrefix("f") { o.removeFromParent() }
            let n = min(c[v] ?? 0, 32), izq = min(n, 16)
            for i in 0..<n {
                let d = i < izq, k = d ? i : i - izq
                let o = fichaObj(v)
                let dx: Float = n > 16 ? (d ? -0.31 : 0.31) : 0
                let dy: Float = i == n - 1 && v == valor ? 0.32 : 0
                o.position = SIMD3<Float>(dx + Float.random(in: -0.0125...0.0125), 0.04 + Float(k) * 0.078 + dy, Float.random(in: -0.01...0.01))
                g.addChild(o)
            }
            var t = g.transform
            t.translation.y = v == valor ? 0.24 : 0.1
            g.move(to: t, relativeTo: g.parent, duration: 0.2, timingFunction: .easeOut)
        }
    }

    // ---------- toques ----------
    @objc func toco(_ r: UITapGestureRecognizer) {
        guard let v = vista else { return }
        let p = r.location(in: v)
        let nombres = v.hitTest(p, query: .all, mask: .all).map { $0.entity.name }
        let n = nombres.first { $0.hasPrefix("op-") } ?? nombres.first ?? ""
        if tabla || ayuda { return }
        if n.hasPrefix("op-"), let m = Int(n.dropFirst(3)) { comprar(m); return }
        if tiempoAbierto && n != "reloj" { cerrarTiempo(); return }
        switch n {
        case "reloj": tocaReloj()
        case "vaso": S.hielo(UserDefaults.standard.integer(forKey: "velaHielo")); hapL.impactOccurred(); ayuda = true
        case "carta": if fase == .apuesta { S.suave() }
        case "tapa": if fase == .apuesta && apuesta > 0 { Task { await girar() } } else { sacudir(tapa) }
        case let s where s.hasPrefix("pila-"): if let v = Int(s.dropFirst(5)) { elegir(v) }
        case let s where s.hasPrefix("zona-"): tocaCasillero(s.last!)
        default: break
        }
    }

    let hapL = UIImpactFeedbackGenerator(style: .light), hapM = UIImpactFeedbackGenerator(style: .medium), hapN = UINotificationFeedbackGenerator()

    func resto() -> TimeInterval { max(0, fin.timeIntervalSince(pausa ?? Date())) }
    func puedeApostar() -> Bool { (fase == .apuesta || fase == .dibuja) && resto() > 0 }

    func cadaCuarto() {
        let r = resto()
        pintarReloj(r > 0 ? r / Mesa.SESION : 0)
        let sg = Int(ceil(r))
        if r > 0 && sg != ultS { ultS = sg; if sg <= 10 { S.ultimo(r) } else { S.reloj() } }
        if r <= 0 && fase == .apuesta && apuesta == 0 { fase = .sinTiempo }
        if apuesta == 0, !tabla, !esperaTabla, fase == .sinTiempo || fase == .apuesta || fase == .inicio,
           fichas < Mesa.DEN[0] || (fichas < 2 * Mesa.DEN[0] && r <= 0) {
            esperaTabla = true
            Task {
                try? await Task.sleep(for: .milliseconds(1300))
                esperaTabla = false
                if apuesta == 0 && (fichas < Mesa.DEN[0] || (fichas < 2 * Mesa.DEN[0] && resto() <= 0)) { sinFichas() }
            }
        }
    }

    func sacudir(_ o: Entity) {
        S.sacudir()
        hapL.impactOccurred(intensity: 0.5)
        let x0 = o.position.x
        Task {
            for i in 0..<8 {
                o.position.x = x0 + sin(Float(i + 1) / 8 * .pi * 6) * 0.07 * (1 - Float(i) / 8)
                try? await Task.sleep(for: .milliseconds(40))
            }
            o.position.x = x0
        }
    }

    func elegir(_ v: Int) { guard v != valor else { return }; valor = v; S.elige(); hapL.impactOccurred(intensity: 0.4); dibujarBanca() }

    func posPila(_ k: Character, _ n: Int) -> SIMD3<Float> {
        let z = L.zona[k]!
        return [z.x + Float((n % 5) - 2) * 0.64 + .random(in: -0.03...0.03), 0.075 + Float(n / 5) * 0.078, z.y + .random(in: -0.03...0.03)]
    }

    func vuela(_ o: Entity, a: SIMD3<Float>, dur: Double) {
        var t = o.transform; t.translation = a
        o.move(to: t, relativeTo: raiz, duration: dur, timingFunction: .easeInOut)
    }

    func tocaCasillero(_ k: Character) {
        if let l = lado, l != k, fase == .apuesta { moverLado(k); return }
        ponerFicha(k, valor)
    }

    func moverLado(_ k: Character) {
        let ot = pilaZona[lado!]!
        pilaZona[lado!] = []
        lado = k
        hapL.impactOccurred()
        for (i, o) in ot.enumerated() {
            let b = posPila(k, pilaZona[k]!.count)
            pilaZona[k]!.append(o)
            Task { try? await Task.sleep(for: .milliseconds(i * 35)); vuela(o, a: b, dur: 0.34) }
        }
    }

    func ponerFicha(_ k: Character, _ v: Int) {
        guard puedeApostar() else { sacudir(reloj); return }
        guard fichas >= v * luz, (stockDe()[v] ?? 0) >= luz else { if let p = pilas[v] { sacudir(p) }; return }
        if let l = lado, l != k { moverLado(k) }
        lado = k
        stock[v]! -= luz; fichas -= v * luz; apuesta += v * luz
        let o = fichaObj(v)
        let p = pilas[v]!.position
        o.position = [p.x, 0.9, p.z]
        raiz.addChild(o)
        let b = posPila(k, pilaZona[k]!.count)
        pilaZona[k]!.append(o)
        vuela(o, a: b, dur: 0.34)
        dibujarBanca()
        S.ficha()
        hapM.impactOccurred()
    }

    // ---------- la luz: un toque = luz chica; tres toques seguidos = elegir ×1 ×3 ×5 ----------
    func tocaReloj() {
        apretarBoton()
        if fase == .apuesta && apuesta > 0 { Task { await girar() }; return }
        if tiempoAbierto { cerrarTiempo(); return }
        toquesR += 1
        tR?.cancel()
        if toquesR >= 3 { toquesR = 0; abrirTiempo(); return }
        tR = Task {
            try? await Task.sleep(for: .milliseconds(420))
            guard !Task.isCancelled else { return }
            toquesR = 0
            if resto() <= 0 {
                if fichas < Mesa.PRECIO[1]! || fichas - Mesa.PRECIO[1]! < Mesa.DEN[0] { sacudir(reloj) } else { comprar(1) }
            }
        }
    }

    func apretarBoton() {
        S.boton()
        hapL.impactOccurred()
        Task {
            var t = reloj.transform; t.scale = [0.96, 1, 0.96]
            reloj.move(to: t, relativeTo: raiz, duration: 0.09)
            try? await Task.sleep(for: .milliseconds(160))
            t.scale = [1, 1, 1]
            reloj.move(to: t, relativeTo: raiz, duration: 0.25, timingFunction: .easeOut)
        }
    }

    func discoTiempo(_ m: Int) -> Entity {
        let g = Entity()
        var negro = PhysicallyBasedMaterial(); negro.baseColor = .init(tint: Mesa.color(0x040404)); negro.roughness = 0.18; negro.clearcoat = 1.0
        let d = ModelEntity(mesh: .generateCylinder(height: 0.09, radius: 0.42), materials: [negro])
        d.position.y = 0.045
        g.addChild(d)
        let ok = fichas >= Mesa.PRECIO[m]!
        let img = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256)).image { c in
            let x = c.cgContext
            x.setStrokeColor((ok ? Mesa.color(0xfec62e) : Mesa.color(0xfec62e).withAlphaComponent(0.25)).cgColor)
            x.setLineWidth(6); x.addArc(center: CGPoint(x: 128, y: 128), radius: 112, startAngle: 0, endAngle: .pi * 2, clockwise: false); x.strokePath()
            let s = NSAttributedString(string: "\(Mesa.PRECIO[m]!)", attributes: [.font: UIFont.systemFont(ofSize: 80, weight: .heavy), .foregroundColor: ok ? Mesa.color(0xece6da) : Mesa.color(0xece6da).withAlphaComponent(0.3)])
            let b = s.size(); s.draw(at: CGPoint(x: 128 - b.width / 2, y: 128 - b.height / 2))
        }
        if let t = Mesa.textura(img) {
            var mm = UnlitMaterial(); mm.color = .init(tint: .white, texture: .init(t)); mm.blending = .transparent(opacity: .init(floatLiteral: 1))
            let cara = ModelEntity(mesh: .generatePlane(width: 0.84, depth: 0.84), materials: [mm])
            cara.position.y = 0.095
            g.addChild(cara)
        }
        let hit = Entity(); hit.name = "op-\(m)"
        hit.components.set(CollisionComponent(shapes: [.generateBox(size: [0.9, 0.4, 0.9])]))
        g.addChild(hit)
        g.scale = [0.72, 0.72, 0.72]
        return g
    }

    func abrirTiempo() {
        guard fase != .revela && fase != .dibuja else { return }
        tiempoAbierto = true
        S.abre()
        hapL.impactOccurred()
        opT.forEach { $0.removeFromParent() }
        opT = [1, 3, 5].map(discoTiempo)
        for (i, g) in opT.enumerated() {
            g.position = [L.reloj.x - 0.6, 0.02, L.reloj.y]
            raiz.addChild(g)
            let an = -Float.pi / 2 + Float(i) * .pi * 2 / 3
            let b: SIMD3<Float> = [L.reloj.x + cos(an) * 1.85, 0.3, L.reloj.y + sin(an) * 1.85]
            Task { try? await Task.sleep(for: .milliseconds(i * 140)); vuela(g, a: b, dur: 0.3) }
        }
    }

    func cerrarTiempo() {
        tiempoAbierto = false
        S.cierra()
        let os = opT; opT = []
        for g in os {
            vuela(g, a: [L.reloj.x - 0.6, 0.02, L.reloj.y], dur: 0.2)
            Task { try? await Task.sleep(for: .milliseconds(220)); g.removeFromParent() }
        }
    }

    func comprar(_ m: Int) {
        let p = Mesa.PRECIO[m]!
        guard fichas >= p, fichas - p >= Mesa.DEN[0] else { sacudir(reloj); return }
        fichas -= p
        fichasIni = fichas
        ses = []
        luz = m
        fin = (pausa ?? Date()).addingTimeInterval(Mesa.SESION)
        cerrarTiempo()
        dibujarBanca()
        S.compra()
        hapN.notificationOccurred(.success)
        if fase == .sinTiempo || fase == .inicio { fase = .apuesta }
    }

    // ---------- tirada nueva: el gráfico se dibuja y el reloj espera ----------
    func nueva() async {
        (empresa, vel) = Datos.tirada(n: L.N)
        armarVelas()
        let antes = fase
        fase = .dibuja
        if fin > Date() { pausa = Date() }
        tapa.isEnabled = true
        tapa.position = [XV(L.N - 1), 0.5, L.chart.z]
        tapa.orientation = simd_quatf(angle: 0, axis: [0, 0, 1])
        vuela(tapa, a: [XV(L.N - 1), 0, L.chart.z], dur: 0.22)
        try? await Task.sleep(for: .milliseconds(220))
        S.apoyoTapa()
        for i in 0..<(L.N - 1) {
            S.vela(vel[i], lohi: lh)
            crecer(velas[i])
            try? await Task.sleep(for: .milliseconds(95))
        }
        try? await Task.sleep(for: .milliseconds(320))
        if let p = pausa { fin = fin.addingTimeInterval(Date().timeIntervalSince(p)); pausa = nil }
        fase = resto() > 0 ? .apuesta : (antes == .inicio ? .inicio : .sinTiempo)
    }

    func crecer(_ g: Entity, dur: Double = 0.32) {
        g.isEnabled = true
        var t = g.transform; t.scale = [1, 1, 1]
        g.move(to: t, relativeTo: g.parent, duration: dur, timingFunction: .easeOut)
    }

    // ---------- destapar (web: girar) ----------
    func girar() async {
        guard fase == .apuesta, apuesta > 0, let lado else { return }
        fase = .revela
        S.tension()
        hapM.impactOccurred(intensity: 1)
        let u = vel[L.N - 1], esV = u[4] >= u[1], gana = lado == (esV ? "g" : "r")
        let x0 = tapa.position.x
        for i in 0..<10 {
            tapa.position.x = x0 + sin(Float(i) / 10 * .pi * 10) * 0.025 * Float(i) / 10
            try? await Task.sleep(for: .milliseconds(42))
        }
        var t = tapa.transform
        t.translation = [x0 + 0.9, 1.8, L.chart.z]
        t.rotation = simd_quatf(angle: -0.25, axis: [0, 0, 1])
        tapa.move(to: t, relativeTo: raiz, duration: 0.48, timingFunction: .easeInOut)
        try? await Task.sleep(for: .milliseconds(480))
        tapa.isEnabled = false
        S.revela()
        S.vela(u, lohi: lh, fuerte: true)
        S.REV = 0
        crecer(velas[L.N - 1], dur: 0.7)
        for _ in 0..<8 { S.tramo(); hapL.impactOccurred(intensity: 0.2); try? await Task.sleep(for: .milliseconds(84)) }
        try? await Task.sleep(for: .milliseconds(130))
        ses.append(gana)
        if ses.count >= Mesa.TURNOS { fin = Date() }
        let ch = (u[4] / u[1] - 1) * 100
        pintarCarta(empresa, String(format: "%@%.2f%%", ch >= 0 ? "+" : "", ch).replacingOccurrences(of: ".", with: ","), esV)
        girarCarta(arriba: true)
        let pila = pilaZona[lado]!
        if gana {
            hapN.notificationOccurred(.success)
            S.premio(apuesta)
            var premio: [Int] = [], resta = apuesta
            for d in [500, 100, 25, 5] { while resta >= d && premio.count < 30 { premio.append(d); resta -= d } }
            var llegadas: [Entity] = []
            for (i, d) in premio.enumerated() {
                let o = fichaObj(d)
                o.position = [L.chart.x, 2.5, L.chart.z - L.chart.h]
                raiz.addChild(o)
                vuela(o, a: posPila(lado, pila.count + i), dur: 0.38)
                llegadas.append(o)
                hapL.impactOccurred(intensity: 0.3)
                S.fichaPago(d, premio.count)
                try? await Task.sleep(for: .milliseconds(Int(max(26, 95 * pow(0.9, Double(i))))))
            }
            try? await Task.sleep(for: .milliseconds(900))
            fichas += apuesta * 2
            S.suave()
            for (i, o) in (pila + llegadas).enumerated() {
                let v = Int(o.name.dropFirst()) ?? 5
                let p = pilas[v]!.position
                vuela(o, a: [p.x, 0.6, p.z], dur: 0.42)
                Task { try? await Task.sleep(for: .milliseconds(440)); o.removeFromParent() }
                if i % 2 == 0 { try? await Task.sleep(for: .milliseconds(28)) }
            }
        } else {
            hapN.notificationOccurred(.error)
            S.derrota()
            for o in pila {
                vuela(o, a: [L.chart.x + .random(in: -1.5...1.5), 0.4, L.chart.z - L.chart.h - 4], dur: 0.52)
                Task { try? await Task.sleep(for: .milliseconds(540)); o.removeFromParent() }
                try? await Task.sleep(for: .milliseconds(30))
            }
        }
        if gana { S.gana(); S.remate(apuesta) } else { S.pierde() }
        pilaZona = ["r": [], "g": []]
        apuesta = 0
        self.lado = nil
        try? await Task.sleep(for: .milliseconds(500))
        dibujarBanca()
        try? await Task.sleep(for: .milliseconds(1100))
        girarCarta(arriba: false)
        try? await Task.sleep(for: .milliseconds(400))
        if resto() > 0 && ses.count < Mesa.TURNOS { await nueva() } else { fase = .sinTiempo; netoRonda() }
    }


    // ---------- carteles (paso 4) ----------
    static let card: SIMD2<Float> = [8.479, -2.51], vaso: SIMD2<Float> = [9.3, 3.75]

    func ponerVaso() {
        let h = Entity(); h.name = "vaso"
        h.components.set(CollisionComponent(shapes: [.generateBox(size: [1.4, 0.6, 1.4])]))
        h.position = [Mesa.vaso.x, 0.3, Mesa.vaso.y]
        raiz.addChild(h)
    }

    /// carta boca abajo hasta que se resuelve (web: carta, frente, dorso)
    func ponerCarta() {
        let cw: Float = 3.0, chh: Float = 1.9
        let cuerpo = ModelEntity(mesh: .generateBox(width: cw, height: 0.03, depth: chh, cornerRadius: 0.012), materials: [Mesa.pbr(0xf6f2ea, rough: 0.78, cc: 0.06)])
        cuerpo.name = "carta"
        cuerpo.generateCollisionShapes(recursive: false)
        carta.addChild(cuerpo)
        frente.model = ModelComponent(mesh: .generatePlane(width: cw - 0.1, depth: chh - 0.1, cornerRadius: 0.17), materials: [UnlitMaterial(color: Mesa.color(0xf6f2ea))])
        frente.position.y = 0.016
        carta.addChild(frente)
        dorso.model = ModelComponent(mesh: .generatePlane(width: cw - 0.1, depth: chh - 0.1, cornerRadius: 0.17), materials: [UnlitMaterial()])
        dorso.position.y = -0.016
        dorso.orientation = simd_quatf(angle: .pi, axis: [1, 0, 0])
        carta.addChild(dorso)
        pintarDorso()
        carta.position = [Mesa.card.x, 0.03, Mesa.card.y]
        carta.orientation = simd_quatf(angle: .pi, axis: [0, 0, 1])
        raiz.addChild(carta)
    }

    func texto(_ w: CGFloat, _ h: CGFloat, _ dibujo: (CGContext, CGFloat, CGFloat) -> Void) -> TextureResource? {
        let px: CGFloat = 200
        let img = UIGraphicsImageRenderer(size: CGSize(width: w * px, height: h * px)).image { c in dibujo(c.cgContext, w * px, h * px) }
        return Mesa.textura(img)
    }
    static func txt(_ x: CGContext, _ s: String, _ alto: CGFloat, _ cx: CGFloat, _ cy: CGFloat, _ col: UIColor) {
        let a = NSAttributedString(string: s, attributes: [.font: UIFont.systemFont(ofSize: alto, weight: .heavy), .foregroundColor: col])
        let b = a.size(); a.draw(at: CGPoint(x: cx - b.width / 2, y: cy - b.height / 2))
    }

    func pintarDorso() {
        guard let t = texto(2.9, 1.8, { x, w, h in
            let u = w / 2.9
            Mesa.color(0x1a1a18).setFill(); UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: w, height: h), cornerRadius: 0.17 * u).fill()
            x.setStrokeColor(UIColor(red: 246 / 255, green: 242 / 255, blue: 234 / 255, alpha: 0.55).cgColor); x.setLineWidth(0.014 * u)
            x.addPath(UIBezierPath(roundedRect: CGRect(x: 0.13 * u, y: 0.13 * u, width: w - 0.26 * u, height: h - 0.26 * u), cornerRadius: 0.1 * u).cgPath); x.strokePath()
            x.setStrokeColor(UIColor(red: 246 / 255, green: 242 / 255, blue: 234 / 255, alpha: 0.3).cgColor)
            x.strokeEllipse(in: CGRect(x: w / 2 - 0.9 * u, y: h / 2 - 0.52 * u, width: 1.8 * u, height: 1.04 * u))
            Mesa.txt(x, "ODD", 0.42 * u, w / 2, h / 2, Mesa.color(0xf6f2ea))
        }) else { return }
        var m = UnlitMaterial(); m.color = .init(tint: .white, texture: .init(t))
        dorso.model?.materials = [m]
    }

    func pintarCarta(_ t: String, _ r: String, _ verde: Bool) {
        guard let tx = texto(2.9, 1.8, { x, w, h in
            let u = w / 2.9
            Mesa.color(0xf6f2ea).setFill(); x.fill(CGRect(x: 0, y: 0, width: w, height: h))
            Mesa.txt(x, t, 0.6 * u, w / 2, h * 0.42, Mesa.color(0x141414))
            Mesa.txt(x, r, 0.24 * u, w / 2, h * 0.74, Mesa.color(verde ? 0x3d9a68 : 0xc9463f))
        }) else { return }
        var m = UnlitMaterial(); m.color = .init(tint: .white, texture: .init(tx))
        frente.model?.materials = [m]
    }

    func girarCarta(arriba: Bool) {
        S.suave()
        var t = carta.transform
        t.rotation = simd_quatf(angle: arriba ? 0 : .pi, axis: [0, 0, 1])
        t.translation.y = 0.6
        carta.move(to: t, relativeTo: raiz, duration: 0.26, timingFunction: .easeIn)
        var t2 = t
        t2.translation.y = 0.03
        let fin = t2
        Task {
            try? await Task.sleep(for: .milliseconds(260))
            carta.move(to: fin, relativeTo: raiz, duration: 0.26, timingFunction: .easeOut)
        }
    }

    /// web: netoRonda
    func netoRonda() {
        guard let ini = fichasIni else { return }
        let n = fichas - ini
        cartel = (n >= 0 ? "+" : "−") + abs(n).formatted(.number.locale(Locale(identifier: "es_AR"))) + " en la ronda"
        Task { try? await Task.sleep(for: .milliseconds(4200)); cartel = nil }
    }

    /// la tabla se pinta sobre el paño del gráfico: su rectángulo en pantalla
    func medirGrafico() {
        guard let v = vista else { return }
        let c = L.chart
        let esq: [(Float, Float)] = [(-1, -1), (1, -1), (1, 1), (-1, 1)]
        let ps = esq.compactMap { e in v.project(SIMD3<Float>(c.x + e.0 * c.w / 2, 0.01, c.z + e.1 * c.h / 2)) }
        guard ps.count == 4 else { return }
        let xs = ps.map(\.x), ys = ps.map(\.y)
        rectGrafico = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }

    func sinFichas() {
        guard !tabla else { return }
        grupo.isEnabled = false
        tapa.isEnabled = false
        medirGrafico()
        tabla = true
    }

    func recargar() {
        tabla = false
        fichas = 1000
        pico = 1000
        UserDefaults.standard.set(1000, forKey: "velaPico")
        dibujarBanca()
        S.recarga()
        grupo.isEnabled = true
        Task { await nueva() }
    }

    // ---------- prueba sola para las fotos del simulador (-prueba) ----------
    func pruebaSola() async {
        try? await Task.sleep(for: .seconds(12))
        comprar(1)
        try? await Task.sleep(for: .seconds(1))
        for _ in 0..<4 { ponerFicha("g", 25); try? await Task.sleep(for: .milliseconds(300)) }
        ponerFicha("g", 100)
        try? await Task.sleep(for: .seconds(4))   // foto: fichas apostadas
        await girar()
        try? await Task.sleep(for: .seconds(1))
        try? await Task.sleep(for: .seconds(8))
        sinFichas()                                 // foto: la tabla
    }
}
