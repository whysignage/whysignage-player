import Cocoa
import CoreLocation
import FlutterMacOS

private final class MacGeolocationProvider: NSObject, CLLocationManagerDelegate {
  private var manager: CLLocationManager?
  private var pendingCompletions: [([String: Any]) -> Void] = []
  private var bestLocation: CLLocation?
  private var targetAccuracyMeters: Double = 150.0
  private var timeoutTimer: Timer?
  private var isRunning = false

  func requestCurrentLocation(
    maxAccuracyMeters: Double,
    timeoutSeconds: Double,
    completion: @escaping ([String: Any]) -> Void
  ) {
    DispatchQueue.main.async {
      self.targetAccuracyMeters = maxAccuracyMeters > 0 ? maxAccuracyMeters : 150.0
      self.pendingCompletions.append(completion)

      if !CLLocationManager.locationServicesEnabled() {
        self.finish(with: [
          "status": "disabled",
          "source": "macos_corelocation",
        ])
        return
      }

      let mgr = self.manager ?? CLLocationManager()
      mgr.delegate = self
      mgr.desiredAccuracy = kCLLocationAccuracyBest
      mgr.distanceFilter = kCLDistanceFilterNone
      self.manager = mgr

      let status = mgr.authorizationStatus
      if status == .denied || status == .restricted {
        self.finish(with: [
          "status": "denied",
          "source": "macos_corelocation",
        ])
        return
      }

      if self.isRunning {
        return
      }
      self.isRunning = true
      self.bestLocation = nil

      let effectiveTimeout = status == .notDetermined ? max(timeoutSeconds, 18.0) : max(timeoutSeconds, 4.0)
      self.timeoutTimer?.invalidate()
      self.timeoutTimer = Timer.scheduledTimer(withTimeInterval: effectiveTimeout, repeats: false) { [weak self] _ in
        self?.handleTimeout()
      }

      mgr.startUpdatingLocation()
    }
  }

  private func finish(with payload: [String: Any]) {
    timeoutTimer?.invalidate()
    timeoutTimer = nil
    isRunning = false
    manager?.stopUpdatingLocation()
    bestLocation = nil
    let completions = pendingCompletions
    pendingCompletions.removeAll()
    for cb in completions {
      cb(payload)
    }
  }

  private func payloadForLocation(_ loc: CLLocation) -> [String: Any] {
    return [
      "status": "ok",
      "lat": loc.coordinate.latitude,
      "lng": loc.coordinate.longitude,
      "accuracy_meters": loc.horizontalAccuracy,
      "source": "macos_corelocation",
    ]
  }

  private func handleTimeout() {
    if let best = bestLocation {
      finish(with: payloadForLocation(best))
      return
    }
    let status = manager?.authorizationStatus ?? .notDetermined
    if status == .denied || status == .restricted {
      finish(with: [
        "status": "denied",
        "source": "macos_corelocation",
      ])
    } else {
      finish(with: [
        "status": "timeout",
        "source": "macos_corelocation",
      ])
    }
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    guard isRunning else { return }
    let status = manager.authorizationStatus
    if status == .denied || status == .restricted {
      finish(with: [
        "status": "denied",
        "source": "macos_corelocation",
      ])
    } else if status == .authorizedAlways {
      manager.startUpdatingLocation()
    }
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    guard isRunning else { return }
    for loc in locations {
      if loc.horizontalAccuracy <= 0 {
        continue
      }
      if abs(loc.timestamp.timeIntervalSinceNow) > 60 {
        continue
      }
      if bestLocation == nil || loc.horizontalAccuracy < bestLocation!.horizontalAccuracy {
        bestLocation = loc
      }
      if loc.horizontalAccuracy <= targetAccuracyMeters {
        finish(with: payloadForLocation(loc))
        return
      }
    }
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    guard isRunning else { return }
    let nsErr = error as NSError
    if nsErr.domain == kCLErrorDomain {
      if nsErr.code == CLError.denied.rawValue {
        finish(with: [
          "status": "denied",
          "source": "macos_corelocation",
        ])
        return
      }
      if nsErr.code == CLError.locationUnknown.rawValue {
        return
      }
    }
    if let best = bestLocation {
      finish(with: payloadForLocation(best))
    } else {
      finish(with: [
        "status": "unavailable",
        "error": error.localizedDescription,
        "source": "macos_corelocation",
      ])
    }
  }
}

class MainFlutterWindow: NSWindow {
  private var windowControlChannel: FlutterMethodChannel?
  private var geolocationChannel: FlutterMethodChannel?
  private let geolocationProvider = MacGeolocationProvider()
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

    let geoChannel = FlutterMethodChannel(
      name: "whysignage/geolocation",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    geoChannel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(["status": "unavailable", "source": "macos_corelocation"])
        return
      }
      if call.method == "getCurrentLocation" {
        let args = call.arguments as? [String: Any] ?? [:]
        let maxAcc = (args["max_accuracy_meters"] as? NSNumber)?.doubleValue ?? 150.0
        let timeoutSec = (args["timeout_sec"] as? NSNumber)?.doubleValue ?? 10.0
        self.geolocationProvider.requestCurrentLocation(
          maxAccuracyMeters: maxAcc,
          timeoutSeconds: timeoutSec
        ) { payload in
          result(payload)
        }
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
    self.geolocationChannel = geoChannel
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
