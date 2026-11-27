import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var windowControlChannel: FlutterMethodChannel?
  private var baseWindowTitle: String = "WhySignage Player"
  private var isBorderlessFullscreen = false
  private var isKioskActive = false
  private var isCursorHidden = false
  private var savedNormalFrame: NSRect?
  private var savedNormalStyleMask: NSWindow.StyleMask?
  private var savedNormalCollectionBehavior: NSWindow.CollectionBehavior?

  // Allow borderless fullscreen / kiosk windows to stay key & receive ESC presses.
  override var canBecomeKey: Bool {
    return true
  }

  override var canBecomeMain: Bool {
    return true
  }

  // Prevent AppKit from beeping or intercepting ESC while Dart tracks ESC x10 escape bursts.
  override func cancelOperation(_ sender: Any?) {}

  override func awakeFromNib() {
    let project = FlutterDartProject()
    let cliArgs = Array(CommandLine.arguments.dropFirst())
    project.dartEntrypointArguments = cliArgs
    let flutterViewController = FlutterViewController(project: project)
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()

    var profile = ""
    for arg in cliArgs where arg.hasPrefix("--profile=") {
      profile = String(arg.dropFirst("--profile=".count)).trimmingCharacters(in: .whitespacesAndNewlines)
      break
    }
    if profile.isEmpty, let envProfile = ProcessInfo.processInfo.environment["WHYSIGNAGE_PROFILE"] {
      profile = envProfile.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    if !profile.isEmpty {
      self.title = "WhySignage Player (\(profile))"
    }
    self.baseWindowTitle = self.title

    let channel = FlutterMethodChannel(
      name: "whysignage/window_control",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(false)
        return
      }
      if call.method == "setWindowMode" {
        let args = call.arguments as? [String: Any] ?? [:]
        let fullscreen = args["fullscreen"] as? Bool ?? false
        let alwaysOnTop = args["always_on_top"] as? Bool ?? false
        let kioskMode = args["kiosk_mode"] as? Bool ?? false
        let allowLocalEscape = args["allow_local_escape"] as? Bool ?? true
        DispatchQueue.main.async {
          self.applyWindowMode(
            fullscreen: fullscreen,
            alwaysOnTop: alwaysOnTop,
            kioskMode: kioskMode,
            allowLocalEscape: allowLocalEscape
          )
          result(true)
        }
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
    self.windowControlChannel = channel
  }

  private func applyWindowMode(
    fullscreen: Bool,
    alwaysOnTop: Bool,
    kioskMode: Bool,
    allowLocalEscape: Bool
  ) {
    let effectiveFullscreen = fullscreen || kioskMode
    let effectiveAlwaysOnTop = alwaysOnTop || kioskMode

    if effectiveFullscreen && !isBorderlessFullscreen {
      if self.styleMask.contains(.fullScreen) {
        self.toggleFullScreen(nil)
      }
      savedNormalFrame = self.frame
      savedNormalStyleMask = self.styleMask
      savedNormalCollectionBehavior = self.collectionBehavior

      self.styleMask = [.borderless]
      self.isMovable = false
      self.hasShadow = false
      self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
      if let targetScreen = self.screen ?? NSScreen.main {
        self.setFrame(targetScreen.frame, display: true, animate: false)
      }
      isBorderlessFullscreen = true
    } else if !effectiveFullscreen && isBorderlessFullscreen {
      self.styleMask = savedNormalStyleMask ?? [.titled, .closable, .miniaturizable, .resizable]
      self.isMovable = true
      self.hasShadow = true
      self.collectionBehavior = savedNormalCollectionBehavior ?? []
      self.title = baseWindowTitle
      if let frame = savedNormalFrame {
        self.setFrame(frame, display: true, animate: false)
      }
      isBorderlessFullscreen = false
    }

    if kioskMode {
      self.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 1)
    } else if effectiveAlwaysOnTop {
      self.level = .floating
    } else {
      self.level = .normal
    }

    if kioskMode {
      if allowLocalEscape {
        NSApp.presentationOptions = [.hideDock, .hideMenuBar]
      } else {
        NSApp.presentationOptions = [
          .hideDock,
          .hideMenuBar,
          .disableHideApplication,
          .disableProcessSwitching,
          .disableForceQuit,
          .disableSessionTermination,
        ]
      }
      isKioskActive = true
    } else if isKioskActive {
      NSApp.presentationOptions = []
      isKioskActive = false
    }

    if kioskMode && !isCursorHidden {
      NSCursor.hide()
      isCursorHidden = true
    } else if !kioskMode && isCursorHidden {
      NSCursor.unhide()
      isCursorHidden = false
    }

    if effectiveFullscreen || effectiveAlwaysOnTop || kioskMode {
      NSApp.activate(ignoringOtherApps: true)
      self.makeKeyAndOrderFront(nil)
    }
  }
}
