import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  private func applyWhySignageDockIcon() {
    let iconImage: NSImage? =
      NSImage(named: NSImage.Name("AppIcon"))
      ?? Bundle.main.url(forResource: "AppIcon", withExtension: "icns").flatMap { NSImage(contentsOf: $0) }
    if let icon = iconImage {
      NSApp.applicationIconImage = icon
      NSApp.dockTile.display()
    }
  }

  override func applicationWillFinishLaunching(_ notification: Notification) {
    super.applicationWillFinishLaunching(notification)
    applyWhySignageDockIcon()
  }

  override func applicationDidFinishLaunching(_ notification: Notification) {
    super.applicationDidFinishLaunching(notification)
    applyWhySignageDockIcon()
  }

  override func applicationDidBecomeActive(_ notification: Notification) {
    super.applicationDidBecomeActive(notification)
    applyWhySignageDockIcon()
  }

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
