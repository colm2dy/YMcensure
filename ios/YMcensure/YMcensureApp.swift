import SwiftUI
import AVFoundation

@main
struct YMcensureApp: App {
    init() {
        // звук продолжает играть при свёрнутом приложении и заблокированном экране
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    var body: some Scene {
        WindowGroup {
            PlayerView()
                .ignoresSafeArea(.keyboard)
        }
    }
}
