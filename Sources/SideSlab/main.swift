import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var drawer: Drawer?

    @MainActor func applicationDidFinishLaunching(_ notification: Notification) {
        drawer = Drawer()
        // Open once at launch so it is obvious the app is running.
        drawer?.show()
    }

    @MainActor func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        drawer?.show()
        return false
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
