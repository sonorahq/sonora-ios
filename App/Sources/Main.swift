import SwiftUI

@main
struct Main: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var app: AppModel

    init() {
        Theme.install()
        BackgroundDownloads.register()
        let app = AppModel()
        AppDelegate.app = app
        _app = State(initialValue: app)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .environment(app.player)
                .environment(app.shell)
        }
    }
}
