import SwiftUI

@main
struct OpalDeskIOSApp: App {
    @StateObject private var state = AppState()

    var body: some Scene {
        WindowGroup {
            if let session = state.activeSession {
                CastView(controller: session) {
                    state.disconnect()
                }
            } else {
                DeviceListView(state: state)
            }
        }
    }
}
