import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  override func applicationWillTerminate(_ notification: Notification) {
    NSApp.presentationOptions = []
    for win in NSApp.windows {
      if let mainWin = win as? MainFlutterWindow {
        mainWin.restoreDisplayModeIfNeeded()
      }
    }
    super.applicationWillTerminate(notification)
  }
}
