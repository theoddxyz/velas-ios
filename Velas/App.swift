import SwiftUI

@main
struct VelasApp: App {
    @StateObject var mesa = Mesa()
    var body: some Scene {
        WindowGroup {
            ZStack(alignment: .bottom) {
                MesaVista(mesa: mesa).ignoresSafeArea()
                // total de fichas: número blanco chico abajo al centro (web: #tot)
                Text(mesa.cartel ?? mesa.fichas.formatted(.number.locale(Locale(identifier: "es_AR"))))
                    .font(.system(size: 15, weight: .semibold).monospacedDigit())
                    .tracking(0.6)
                    .foregroundStyle(mesa.fichas < 10 ? Color(red: 0.996, green: 0.776, blue: 0.18) : .white)
                    .opacity(0.82)
                    .shadow(color: .black.opacity(0.55), radius: 2, y: 1)
                    .padding(.bottom, 14)
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.65), value: mesa.fichas)
                    .allowsHitTesting(false)
                if mesa.tabla { TablaVista(mesa: mesa).ignoresSafeArea() }
                if mesa.ayuda { AyudaVista(mesa: mesa) }
            }
            .animation(.easeOut(duration: 0.35), value: mesa.ayuda)
            .background(Color.black)
            .statusBarHidden(true)
            .persistentSystemOverlays(.hidden)
        }
    }
}
