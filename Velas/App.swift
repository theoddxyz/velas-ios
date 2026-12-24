import SwiftUI

@main
struct VelasApp: App {
    var body: some Scene {
        WindowGroup {
            MesaVista()
                .ignoresSafeArea()
                .statusBarHidden(true)
                .persistentSystemOverlays(.hidden)
                .background(Color.black)
        }
    }
}
