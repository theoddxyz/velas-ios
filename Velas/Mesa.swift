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
}

/// Perillas para comparar fotos sin recompilar: -luz K multiplica todas las luces.
enum Arg {
    static func f(_ n: String, _ d: Float) -> Float {
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: n), i + 1 < a.count, let v = Float(a[i + 1]) { return v }
        return d
    }
}

struct MesaVista: UIViewRepresentable {
    func makeUIView(context: Context) -> ARView {
        let v = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        v.environment.background = .color(.black)
        v.renderOptions = [.disableMotionBlur, .disableDepthOfField, .disableGroundingShadows, .disableCameraGrain]
        v.environment.lighting.intensityExponent = Arg.f("-ibl", -3)
        context.coordinator.armar(en: v)
        return v
    }
    func updateUIView(_ v: ARView, context: Context) { context.coordinator.encuadrar(v) }
    func makeCoordinator() -> Mesa { Mesa() }
}

final class Mesa {
    let raiz = AnchorEntity(world: .zero)
    let cam = PerspectiveCamera()
    var velas: [Entity] = []
    var lohi: (Float, Float) = (0, 1)
    var escZ: Float = 1
    var tamanio: CGSize = .zero

    func armar(en v: ARView) {
        v.scene.addAnchor(raiz)
        raiz.addChild(cam)
        ponerMesa()
        ponerLuces()
        let (_, vel) = Datos.tirada(n: L.N)
        ponerVelas(vel)
        NotificationCenter.default.addObserver(forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main) { [weak self, weak v] _ in
            if let v { self?.encuadrar(v) }
        }
        DispatchQueue.main.async { [weak self, weak v] in if let v { self?.encuadrar(v) } }
    }

    // ---------- cámara: la de Blender (36 arriba), encuadra con el lente; entra el marco entero ----------
    func encuadrar(_ v: ARView) {
        let s = v.bounds.size
        guard s.width > 0, s != tamanio else { return }
        tamanio = s
        let a = Float(s.width / s.height), vert = a < 1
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
        guard let img = UIImage(named: "mesa.jpg") ?? Bundle.main.path(forResource: "mesa", ofType: "jpg").flatMap(UIImage.init(contentsOfFile:)),
              let cg = img.cgImage,
              let tex = try? TextureResource(image: cg, options: .init(semantic: .color)) else { return }
        var m = UnlitMaterial()
        m.color = .init(tint: .white, texture: .init(tex))
        let tb = ModelEntity(mesh: .generatePlane(width: L.mesaW, depth: L.mesaH), materials: [m])
        tb.position.y = 0.006
        raiz.addChild(tb)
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

    static func laca(_ hex: UInt32) -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: UIColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1))
        m.roughness = 0.6
        m.metallic = 0.0
        m.clearcoat = 0.15
        m.clearcoatRoughness = 0.5
        return m
    }
    let verde = Mesa.laca(0x157a55), roja = Mesa.laca(0xa5222f)

    lazy var texSombra: TextureResource? = {
        let n = 128
        let r = UIGraphicsImageRenderer(size: CGSize(width: n, height: n))
        let img = r.image { c in
            let cs = CGColorSpaceCreateDeviceRGB()
            let g = CGGradient(colorsSpace: cs, colors: [UIColor(white: 0, alpha: 1).cgColor, UIColor(white: 0, alpha: 0.75).cgColor, UIColor(white: 0, alpha: 0).cgColor] as CFArray, locations: [0, 0.55, 1])!
            c.cgContext.drawRadialGradient(g, startCenter: CGPoint(x: 64, y: 64), startRadius: 0, endCenter: CGPoint(x: 64, y: 64), endRadius: 64, options: [])
        }
        return img.cgImage.flatMap { try? TextureResource(image: $0, options: .init(semantic: .color)) }
    }()

    func sombraDe(_ w: Float, _ d: Float, _ op: Float) -> ModelEntity {
        var m = UnlitMaterial()
        if let t = texSombra { m.color = .init(tint: .black, texture: .init(t)) }
        m.blending = .transparent(opacity: .init(floatLiteral: op))
        return ModelEntity(mesh: .generatePlane(width: w, depth: d), materials: [m])
    }

    func ponerVelas(_ vel: [[Double]]) {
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
            let zb = min(Zc(o), Zc(c)), lb = max(0.06, abs(Zc(o) - Zc(c)))
            let cu = ModelEntity(mesh: .generateBox(width: bw, height: 0.55, depth: lb, cornerRadius: min(0.03, lb / 2 - 0.001)), materials: [m])
            cu.position = [0, 0.26, zb + lb / 2]
            let lm = max(0.06, Zc(l) - Zc(h))
            let me = ModelEntity(mesh: .generateCylinder(height: lm, radius: 0.034), materials: [m])
            me.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
            me.position = [0, 0.26, (Zc(h) + Zc(l)) / 2]
            let so = sombraDe(bw * 2.1, lb + 0.42, 0.75)
            so.position = [0.16, 0.012, zb + lb / 2 + 0.2]
            g.addChild(so); g.addChild(me); g.addChild(cu)
            g.position.x = XV(i)
            g.isEnabled = i < L.N - 1   // la última está tapada
            raiz.addChild(g)
            velas.append(g)
        }
    }
}
