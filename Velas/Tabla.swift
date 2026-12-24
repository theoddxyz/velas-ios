import SwiftUI

/// La tabla de la web (sinFichas / #tabla.pn): pintada sobre el paño del gráfico, Bodoni dorado.
/// Mismo ranking que la web: GET/POST https://velas.odd-enterprises.com/api/tabla
struct Fila: Decodable { let n: String; let p: Int; let id: String? }

struct RespTabla: Decodable { let tabla: [Fila]; let id: String?; let puesto: Int? }

@MainActor
final class Ranking: ObservableObject {
    @Published var tabla: [Fila] = []
    @Published var miId: String?
    static let url = URL(string: "https://velas.odd-enterprises.com/api/tabla")!

    func leer() async {
        guard let (d, _) = try? await URLSession.shared.data(from: Ranking.url),
              let r = try? JSONDecoder().decode(RespTabla.self, from: d) else { return }
        tabla = r.tabla
    }
    func firmar(_ n: String, _ p: Int) async {
        var q = URLRequest(url: Ranking.url)
        q.httpMethod = "POST"
        q.setValue("application/json", forHTTPHeaderField: "content-type")
        q.httpBody = try? JSONSerialization.data(withJSONObject: ["n": n, "p": p])
        guard let (d, _) = try? await URLSession.shared.data(for: q),
              let r = try? JSONDecoder().decode(RespTabla.self, from: d) else { return }
        tabla = r.tabla
        miId = r.id
    }
}

struct TablaVista: View {
    @ObservedObject var mesa: Mesa
    @StateObject var rk = Ranking()
    @State var nombre = UserDefaults.standard.string(forKey: "velaNombre") ?? ""
    @State var firmado = false
    @State var ve = false
    let oro = Color(red: 0.886, green: 0.718, blue: 0.392), oroClaro = Color(red: 0.925, green: 0.769, blue: 0.431)

    var body: some View {
        let r = mesa.rectGrafico
        let alto = r.height > r.width, h = alto ? r.width * 1.05 : r.height
        let pico = max(mesa.pico, 1000)
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea().onTapGesture { salir() }
            let marca = VStack(alignment: .leading, spacing: 0) {
                Text("Tu mejor marca").font(.custom("BodoniSvtyTwoITCTT-BookIta", size: h * 0.045)).foregroundStyle(oro)
                Text(pico.formatted(.number.locale(Locale(identifier: "es_AR"))))
                    .font(.custom("BodoniSvtyTwoITCTT-Bold", size: h * (alto ? 0.18 : 0.26))).foregroundStyle(oroClaro)
                    .minimumScaleFactor(0.5).lineLimit(1)
                if !firmado {
                    HStack(alignment: .firstTextBaseline) {
                        TextField("", text: $nombre, prompt: Text("Tu nombre").foregroundStyle(oro.opacity(0.35)))
                            .font(.custom("BodoniSvtyTwoITCTT-Book", size: h * 0.065)).foregroundStyle(Color(red: 0.91, green: 0.77, blue: 0.48))
                            .textInputAutocapitalization(.words).submitLabel(.done).onSubmit { firmar(pico) }
                            .onChange(of: nombre) { _, v in if v.count > 12 { nombre = String(v.prefix(12)) } }
                        Button("firmar") { firmar(pico) }
                            .font(.custom("BodoniSvtyTwoITCTT-BookIta", size: h * 0.048)).foregroundStyle(oro)
                    }
                    .overlay(alignment: .bottom) { Rectangle().fill(Color(red: 0.84, green: 0.67, blue: 0.35).opacity(0.55)).frame(height: 1).offset(y: 4) }
                    .padding(.top, h * 0.03)
                }
            }
            let lista = VStack(alignment: .leading, spacing: h * 0.012) {
                if rk.tabla.isEmpty { Text("Nadie firmó todavía").opacity(0.55) }
                ForEach(Array(rk.tabla.prefix(5).enumerated()), id: \.offset) { i, f in
                    HStack(spacing: 0) {
                        Text(String(format: "%02d", i + 1)).frame(width: h * 0.09, alignment: .leading)
                        Text(f.n).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(f.p.formatted(.number.locale(Locale(identifier: "es_AR")))).monospacedDigit()
                    }
                    .fontWeight(f.id != nil && f.id == rk.miId ? .bold : .regular)
                }
            }
            .font(.custom("BodoniSvtyTwoITCTT-Book", size: h * 0.06)).foregroundStyle(oro)
            ZStack(alignment: .bottomTrailing) {
                Group {
                    if alto { VStack(alignment: .leading, spacing: h * 0.08) { marca; lista } }
                    else { HStack(alignment: .center, spacing: r.width * 0.06) { marca.frame(maxWidth: .infinity, alignment: .leading); lista.frame(maxWidth: .infinity) } }
                }
                .padding(.horizontal, r.width * 0.07).padding(.vertical, r.height * 0.1)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                Button("Jugar de nuevo con 1.000") { salir() }
                    .font(.custom("BodoniSvtyTwoITCTT-BookIta", size: h * 0.06)).underline().foregroundStyle(oro)
                    .padding(.trailing, r.width * 0.07).padding(.bottom, r.height * 0.09)
            }
            .shadow(color: .black.opacity(0.8), radius: 0.5, y: 1)
            .frame(width: r.width, height: r.height)
            .position(x: r.midX, y: r.midY)
        }
        .opacity(ve ? 1 : 0)
        .onAppear { withAnimation(.easeOut(duration: 0.6)) { ve = true } }
        .task { await rk.leer() }
    }

    func firmar(_ pico: Int) {
        let n = String(nombre.trimmingCharacters(in: .whitespaces).prefix(14))
        let nn = n.isEmpty ? "Anónimo" : n
        UserDefaults.standard.set(nn, forKey: "velaNombre")
        firmado = true
        Sonido.shared.elige()
        Task { await rk.firmar(nn, pico) }
    }
    func salir() {
        withAnimation(.easeOut(duration: 0.4)) { ve = false }
        Task { try? await Task.sleep(for: .milliseconds(420)); mesa.recargar() }
    }
}

/// El ticket de ayuda (web: ayuda()), con el estilo oscuro y dorado de los carteles.
struct AyudaVista: View {
    @ObservedObject var mesa: Mesa
    @AppStorage("velaHielo") var hielo = 0
    let oro = Color(red: 0.847, green: 0.698, blue: 0.353), texto = Color(red: 0.937, green: 0.902, blue: 0.812)

    var body: some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea().onTapGesture { mesa.ayuda = false }
            VStack(spacing: 22) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("VELAS").font(.custom("Georgia-Bold", size: 30)).tracking(12).foregroundStyle(oro).frame(maxWidth: .infinity)
                        cab("CÓMO SE JUEGA")
                        raya
                        p("Cada vela es un día de una acción real. La última está tapada: apostá si cerró verde o roja.")
                        raya
                        cab("LA VELA")
                        fila("Cuerpo", "de la apertura al cierre"); fila("Verde", "cerró más alto que abrió"); fila("Roja", "cerró más bajo"); fila("Mechas", "lo más alto y lo más bajo del día")
                        raya
                        cab("CÓMO SUENA")
                        fila("Altura", "más arriba, nota más aguda"); fila("Color", "verde en mayor, roja en menor"); fila("Cuerpo", "más largo, nota más larga"); fila("Mechas", "la nota se desliza arriba o abajo")
                        raya
                        cab("LA LUZ")
                        p("Tocá el reloj: 3 minutos y 7 tiradas. Tres toques seguidos para elegir cuánto vale cada ficha: ×1, ×3 o ×5.")
                        raya
                        cab("EL HIELO · ELEGÍ CÓMO SUENA")
                        HStack(spacing: 8) {
                            ForEach(1...5, id: \.self) { k in
                                Button("\(k)") { hielo = k; Sonido.shared.hielo(k) }
                                    .font(.system(size: 15, weight: .bold)).frame(width: 40, height: 40)
                                    .foregroundStyle(hielo == k ? Color.black : oro)
                                    .background(Circle().fill(hielo == k ? oro : .clear))
                                    .overlay(Circle().stroke(oro.opacity(0.6), lineWidth: 1))
                            }
                        }.frame(maxWidth: .infinity).padding(.top, 8)
                    }
                    .padding(.horizontal, 26).padding(.vertical, 30)
                }
                .frame(width: min(300, UIScreen.main.bounds.width * 0.88))
                .frame(maxHeight: UIScreen.main.bounds.height * 0.7)
                .fixedSize(horizontal: false, vertical: true)
                .background(RadialGradient(colors: [Color(red: 0.13, green: 0.11, blue: 0.08), Color(red: 0.05, green: 0.043, blue: 0.035)], center: .top, startRadius: 0, endRadius: 400))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(oro.opacity(0.25), lineWidth: 1))
                .padding(5).overlay(RoundedRectangle(cornerRadius: 9).stroke(oro, lineWidth: 1.5))
                .shadow(color: .black.opacity(0.7), radius: 30, y: 30)
                Button("Entendido") { mesa.ayuda = false }
                    .font(.system(size: 15, weight: .bold)).foregroundStyle(Color(white: 0.08))
                    .padding(.horizontal, 28).frame(minHeight: 46).background(Capsule().fill(.white))
            }
        }
        .transition(.opacity)
    }
    var raya: some View { Rectangle().fill(oro.opacity(0.35)).frame(height: 1).padding(.vertical, 12) }
    func cab(_ t: String) -> some View { Text(t).font(.system(size: 11, weight: .semibold)).tracking(2).foregroundStyle(oro.opacity(0.75)).frame(maxWidth: .infinity).padding(.top, 4) }
    func p(_ t: String) -> some View { Text(t).font(.custom("Georgia", size: 15)).foregroundStyle(texto).fixedSize(horizontal: false, vertical: true) }
    func fila(_ a: String, _ b: String) -> some View {
        HStack(alignment: .firstTextBaseline) { Text(a).foregroundStyle(oro); Spacer(); Text(b).multilineTextAlignment(.trailing) }
            .font(.custom("Georgia", size: 15)).foregroundStyle(texto).padding(.vertical, 1)
    }
}
