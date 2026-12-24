import Foundation

/// Una vela: [tiempo, apertura, máximo, mínimo, cierre], igual que DATOS de la web (armar_datos.py).
struct Empresa: Decodable {
    let t: String
    let v: [[Double]]
}

enum Datos {
    static let empresas: [Empresa] = {
        guard let url = Bundle.main.url(forResource: "datos", withExtension: "json"),
              let d = try? Data(contentsOf: url),
              let e = try? JSONDecoder().decode([Empresa].self, from: d) else { return [] }
        return e
    }()

    /// N velas seguidas de una empresa al azar (web: nueva()). Con -semilla K se repite la misma tirada.
    static func tirada(n: Int) -> (String, [[Double]]) {
        var g: RandomNumberGenerator = SystemRandomNumberGenerator()
        if let i = CommandLine.arguments.firstIndex(of: "-semilla"), i + 1 < CommandLine.arguments.count,
           let k = UInt64(CommandLine.arguments[i + 1]) { g = Semilla(k) }
        guard !empresas.isEmpty else { return ("", []) }
        let e = empresas[Int.random(in: 0..<empresas.count, using: &g)]
        let i = Int.random(in: 0..<(e.v.count - n), using: &g)
        return (e.t, Array(e.v[i..<i + n]))
    }
}

struct Semilla: RandomNumberGenerator {
    var s: UInt64
    init(_ k: UInt64) { s = k &+ 0x9E3779B97F4A7C15 }
    mutating func next() -> UInt64 {
        s &+= 0x9E3779B97F4A7C15
        var z = s
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
