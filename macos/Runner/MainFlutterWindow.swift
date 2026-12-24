import Security
import AVFoundation
import Cocoa
import CoreLocation
import FlutterMacOS
import IOKit.pwr_mgt
import Vision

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
    DispatchQueue.main.async { [weak self] in
      guard let self = self else {
        completion(["status": "unavailable", "source": "macos_corelocation"])
        return
      }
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
  private var qrChannel: FlutterMethodChannel?
  private let geolocationProvider = MacGeolocationProvider()
  private var baseWindowTitle: String = "WhySignage Player"
  private var isBorderlessFullscreen = false
  private var isKioskActive = false
  private var isCursorHidden = false
  private var savedNormalFrame: NSRect?
  private var savedNormalStyleMask: NSWindow.StyleMask?
  private var savedNormalCollectionBehavior: NSWindow.CollectionBehavior?
  private var savedDisplayMode: CGDisplayMode?
  private var savedDisplayID: CGDirectDisplayID?
  private var prevCpuTicks: (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)?
  private var displaySleepAssertionID: IOPMAssertionID = 0
  private var hasDisplaySleepAssertion = false
  private var pendingDeeplinkUrl: String?

  // Allow borderless fullscreen / kiosk windows to stay key & receive ESC/K bursts.
  override var canBecomeKey: Bool {
    return true
  }

  override var canBecomeMain: Bool {
    return true
  }

  // Prevent AppKit from beeping or intercepting ESC while Dart tracks ESC x10 escape bursts.
  override func cancelOperation(_ sender: Any?) {}

  override func awakeFromNib() {
    #if DEBUG
    // Native unit tests use the app as a host only. Avoid starting a player
    // or loading a paired device identity during the test run.
    if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
      super.awakeFromNib()
      return
    }
    #endif
    let project = FlutterDartProject()
    let cliArgs = Array(CommandLine.arguments.dropFirst())
    project.dartEntrypointArguments = cliArgs
    let flutterViewController = FlutterViewController(project: project)
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    registerWhySignageIdentityVault(flutterViewController.engine.binaryMessenger)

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

    NotificationCenter.default.addObserver(
      forName: NSWindow.willCloseNotification,
      object: self,
      queue: .main
    ) { [weak self] _ in
      self?.restoreDisplayModeIfNeeded()
      self?.releaseDisplayWakeLock()
    }
    acquireDisplayWakeLock()
    NSAppleEventManager.shared().setEventHandler(
      self,
      andSelector: #selector(handleGetURLEvent(_:withReplyEvent:)),
      forEventClass: AEEventClass(kInternetEventClass),
      andEventID: AEEventID(kAEGetURL)
    )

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
        let targetWidth = (args["target_width"] as? NSNumber)?.intValue ?? 0
        let targetHeight = (args["target_height"] as? NSNumber)?.intValue ?? 0
        let transparentBg = args["transparent_background"] as? Bool ?? false
        DispatchQueue.main.async {
          self.applyWindowMode(
            fullscreen: fullscreen,
            alwaysOnTop: alwaysOnTop,
            kioskMode: kioskMode,
            allowLocalEscape: allowLocalEscape,
            targetWidth: targetWidth,
            targetHeight: targetHeight,
            transparentBackground: transparentBg
          )
          result(true)
        }
      } else if call.method == "getDisplayInfo" {
        DispatchQueue.main.async {
          result(self.currentDisplayInfo())
        }
      } else if call.method == "getDisplayOutputs" {
        DispatchQueue.main.async {
          result(self.enumerateDisplayOutputs())
        }
      } else if call.method == "getSystemTelemetry" {
        DispatchQueue.global(qos: .utility).async {
          let payload = self.collectSystemTelemetry()
          DispatchQueue.main.async {
            result(payload)
          }
        }
      } else if call.method == "setCursorVisible" {
        let args = call.arguments as? [String: Any] ?? [:]
        let visible = args["visible"] as? Bool ?? true
        DispatchQueue.main.async {
          if visible && self.isCursorHidden {
            NSCursor.unhide()
            self.isCursorHidden = false
          } else if !visible && !self.isCursorHidden {
            NSCursor.hide()
            self.isCursorHidden = true
          }
          result(true)
        }
      } else if call.method == "compositeWebViewSnapshots" {
        let args = call.arguments as? [String: Any] ?? [:]
        let pngTyped = args["flutter_png"] as? FlutterStandardTypedData
        let pngData = pngTyped?.data ?? (args["flutter_png"] as? Data)
        let boundaryDict = args["boundary_rect"] as? [String: Any] ?? [:]
        let pixelRatio = CGFloat((args["pixel_ratio"] as? NSNumber)?.doubleValue ?? 1.0)
        guard let basePng = pngData, !basePng.isEmpty else {
          result(nil)
          return
        }
        guard let boundary = MacWebViewSnapshotCompositor.BoundaryRect.from(dictionary: boundaryDict) else {
          result(FlutterStandardTypedData(bytes: basePng))
          return
        }
        DispatchQueue.main.async { [weak flutterViewController] in
          guard let rootView = flutterViewController?.view else {
            result(FlutterStandardTypedData(bytes: basePng))
            return
          }
          MacWebViewSnapshotCompositor.compositeVisibleWebViews(
            basePngData: basePng,
            rootView: rootView,
            boundary: boundary,
            pixelRatio: pixelRatio
          ) { composited in
            result(FlutterStandardTypedData(bytes: composited))
          }
        }
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
    self.windowControlChannel = channel
    if let pending = self.pendingDeeplinkUrl, !pending.isEmpty {
      self.pendingDeeplinkUrl = nil
      DispatchQueue.main.async {
        channel.invokeMethod("onDeeplink", arguments: pending)
      }
    }

    let qr = FlutterMethodChannel(
      name: "com.whysignage.player/qr",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    qr.setMethodCallHandler { [weak flutterViewController] call, result in
      guard call.method == "scanQr" else {
        result(FlutterMethodNotImplemented)
        return
      }
      MacQrScannerViewController.start(from: flutterViewController, result: result)
    }
    self.qrChannel = qr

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

  private func collectSystemTelemetry() -> [String: Any] {
    var cpuPercent: Double = 0.0
    var numCPUs: natural_t = 0
    var cpuInfo: processor_info_array_t?
    var numCpuInfo: mach_msg_type_number_t = 0
    let cpuRes = host_processor_info(
      mach_host_self(),
      PROCESSOR_CPU_LOAD_INFO,
      &numCPUs,
      &cpuInfo,
      &numCpuInfo
    )
    if cpuRes == KERN_SUCCESS, let info = cpuInfo {
      defer {
        vm_deallocate(
          mach_task_self_,
          vm_address_t(bitPattern: info),
          vm_size_t(numCpuInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
        )
      }
      var user: UInt64 = 0
      var system: UInt64 = 0
      var idle: UInt64 = 0
      var nice: UInt64 = 0
      for i in 0..<Int(numCPUs) {
        let base = i * Int(CPU_STATE_MAX)
        user += UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]))
        system += UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]))
        idle += UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]))
        nice += UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)]))
      }
      if let prev = prevCpuTicks {
        let du = user >= prev.user ? user - prev.user : 0
        let ds = system >= prev.system ? system - prev.system : 0
        let di = idle >= prev.idle ? idle - prev.idle : 0
        let dn = nice >= prev.nice ? nice - prev.nice : 0
        let total = du + ds + di + dn
        if total > 0 {
          cpuPercent = (Double(du + ds + dn) / Double(total)) * 100.0
        }
      } else {
        var loadAvg = [Double](repeating: 0.0, count: 3)
        if getloadavg(&loadAvg, 3) > 0 {
          cpuPercent = (loadAvg[0] / Double(max(1, Int(numCPUs)))) * 100.0
        }
      }
      prevCpuTicks = (user: user, system: system, idle: idle, nice: nice)
    }
    cpuPercent = (min(100.0, max(0.0, cpuPercent)) * 10.0).rounded() / 10.0

    var memoryFreeMb = 0
    var vmStats = vm_statistics64()
    var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
    let vmRes = withUnsafeMutablePointer(to: &vmStats) { ptr in
      ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
        host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
      }
    }
    if vmRes == KERN_SUCCESS {
      var pageSize: vm_size_t = 0
      host_page_size(mach_host_self(), &pageSize)
      let freePages = UInt64(vmStats.free_count) + UInt64(vmStats.inactive_count) + UInt64(vmStats.speculative_count)
      memoryFreeMb = Int((freePages * UInt64(pageSize)) / (1024 * 1024))
    }

    var diskFreeMb = 0
    if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory()),
       let freeNum = attrs[.systemFreeSize] as? NSNumber {
      diskFreeMb = Int(freeNum.uint64Value / (1024 * 1024))
    }

    let uptimeSec = max(0, Int(ProcessInfo.processInfo.systemUptime))
    return [
      "cpu_percent": cpuPercent,
      "memory_free_mb": memoryFreeMb,
      "disk_free_mb": diskFreeMb,
      "uptime_sec": uptimeSec,
    ]
  }

  @objc private func handleGetURLEvent(
    _ event: NSAppleEventDescriptor,
    withReplyEvent replyEvent: NSAppleEventDescriptor
  ) {
    guard let urlString = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
          urlString.lowercased().hasPrefix("whysignage://") else {
      return
    }
    if let channel = self.windowControlChannel {
      DispatchQueue.main.async {
        channel.invokeMethod("onDeeplink", arguments: urlString)
      }
    } else {
      self.pendingDeeplinkUrl = urlString
    }
  }

  private func acquireDisplayWakeLock() {
    guard !hasDisplaySleepAssertion else { return }
    var assertionID: IOPMAssertionID = 0
    let status = IOPMAssertionCreateWithName(
      kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
      IOPMAssertionLevel(kIOPMAssertionLevelOn),
      "WhySignage active playback display lock" as CFString,
      &assertionID
    )
    if status == kIOReturnSuccess {
      displaySleepAssertionID = assertionID
      hasDisplaySleepAssertion = true
    }
  }

  private func releaseDisplayWakeLock() {
    guard hasDisplaySleepAssertion else { return }
    IOPMAssertionRelease(displaySleepAssertionID)
    displaySleepAssertionID = 0
    hasDisplaySleepAssertion = false
  }

  private func enumerateDisplayOutputs() -> [[String: Any]] {
    let screens = NSScreen.screens
    if screens.isEmpty {
      return []
    }
    var outputs: [[String: Any]] = []
    for (index, scr) in screens.enumerated() {
      let logicalW = Int(round(scr.frame.width))
      let logicalH = Int(round(scr.frame.height))
      let scale = Double(scr.backingScaleFactor)
      var physW = Int(round(Double(logicalW) * scale))
      var physH = Int(round(Double(logicalH) * scale))
      if let screenNum = scr.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
        let dispID = CGDirectDisplayID(screenNum.uint32Value)
        if let mode = CGDisplayCopyDisplayMode(dispID), mode.pixelWidth >= 100, mode.pixelHeight >= 100 {
          physW = mode.pixelWidth
          physH = mode.pixelHeight
        }
      }
      outputs.append([
        "output_port": index == 0 ? "HDMI-1" : "HDMI-\(index + 1)",
        "name": scr.localizedName,
        "connected": true,
        "primary": scr == NSScreen.main || index == 0,
        "width": physW,
        "height": physH,
        "detected_resolution": "\(physW)x\(physH)",
      ])
    }
    return outputs
  }

  private func currentDisplayInfo() -> [String: Any] {
    let targetScreen = self.screen ?? NSScreen.main
    let logicalW = Int(round(targetScreen?.frame.width ?? self.frame.width))
    let logicalH = Int(round(targetScreen?.frame.height ?? self.frame.height))
    let scale = Double(targetScreen?.backingScaleFactor ?? 1.0)
    var physW = Int(round(Double(logicalW) * scale))
    var physH = Int(round(Double(logicalH) * scale))
    if let screenNum = targetScreen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
      let dispID = CGDirectDisplayID(screenNum.uint32Value)
      if let mode = CGDisplayCopyDisplayMode(dispID) {
        if mode.pixelWidth >= 100 && mode.pixelHeight >= 100 {
          physW = mode.pixelWidth
          physH = mode.pixelHeight
        }
      }
    }
    return [
      "width": physW,
      "height": physH,
      "logical_width": logicalW,
      "logical_height": logicalH,
      "scale": scale,
      "resolution": "\(physW)x\(physH)",
    ]
  }

  private func displayIDForWindow() -> CGDirectDisplayID {
    let targetScreen = self.screen ?? NSScreen.main
    if let num = targetScreen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
      return CGDirectDisplayID(num.uint32Value)
    }
    return CGMainDisplayID()
  }

  func restoreDisplayModeIfNeeded() {
    if let orig = savedDisplayMode, let dispID = savedDisplayID {
      CGDisplaySetDisplayMode(dispID, orig, nil)
    }
    savedDisplayMode = nil
    savedDisplayID = nil
  }

  private func applyHardwareResolutionIfAvailable(width: Int, height: Int) {
    guard width >= 100, height >= 100 else {
      restoreDisplayModeIfNeeded()
      return
    }
    let dispID = displayIDForWindow()
    if let cur = CGDisplayCopyDisplayMode(dispID) {
      if (cur.pixelWidth == width && cur.pixelHeight == height) || (cur.width == width && cur.height == height) {
        return
      }
      if savedDisplayMode == nil {
        savedDisplayMode = cur
        savedDisplayID = dispID
      }
    }
    guard let allModes = CGDisplayCopyAllDisplayModes(dispID, nil) as? [CGDisplayMode] else {
      return
    }
    if let match = allModes.first(where: {
      ($0.pixelWidth == width && $0.pixelHeight == height) || ($0.width == width && $0.height == height)
    }) {
      CGDisplaySetDisplayMode(dispID, match, nil)
    }
  }

  private func applyWindowTransparency(_ transparent: Bool) {
    self.contentView?.wantsLayer = true
    if transparent {
      self.isOpaque = false
      self.backgroundColor = .clear
      self.contentView?.layer?.backgroundColor = NSColor.clear.cgColor
    } else {
      self.isOpaque = true
      self.backgroundColor = .black
      self.contentView?.layer?.backgroundColor = NSColor.black.cgColor
    }
  }

  private func applyWindowMode(
    fullscreen: Bool,
    alwaysOnTop: Bool,
    kioskMode: Bool,
    allowLocalEscape: Bool,
    targetWidth: Int,
    targetHeight: Int,
    transparentBackground: Bool
  ) {
    let effectiveFullscreen = fullscreen || kioskMode
    let effectiveAlwaysOnTop = alwaysOnTop || kioskMode

    applyWindowTransparency(transparentBackground)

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
      if targetWidth >= 100 && targetHeight >= 100 && !allowLocalEscape {
        applyHardwareResolutionIfAvailable(width: targetWidth, height: targetHeight)
      }
      if let targetScreen = self.screen ?? NSScreen.main {
        self.setFrame(targetScreen.frame, display: true, animate: false)
      }
      isBorderlessFullscreen = true
    } else if !effectiveFullscreen && isBorderlessFullscreen {
      restoreDisplayModeIfNeeded()
      self.styleMask = savedNormalStyleMask ?? [.titled, .closable, .miniaturizable, .resizable]
      self.isMovable = true
      self.hasShadow = true
      self.collectionBehavior = savedNormalCollectionBehavior ?? []
      self.title = baseWindowTitle
      if let frame = savedNormalFrame {
        self.setFrame(frame, display: true, animate: false)
      }
      isBorderlessFullscreen = false
    } else if !effectiveFullscreen && targetWidth <= 0 && targetHeight <= 0 {
      restoreDisplayModeIfNeeded()
    }

    if !effectiveFullscreen && targetWidth >= 100 && targetHeight >= 100 {
      if let screen = self.screen ?? NSScreen.main {
        let vis = screen.visibleFrame
        let maxW = vis.width * 0.92
        let maxH = vis.height * 0.92
        let scale = min(1.0, min(maxW / CGFloat(targetWidth), maxH / CGFloat(targetHeight)))
        let contentW = floor(CGFloat(targetWidth) * scale)
        let contentH = floor(CGFloat(targetHeight) * scale)
        self.setContentSize(NSSize(width: contentW, height: contentH))
        let newX = vis.origin.x + (vis.width - self.frame.width) / 2.0
        let newY = vis.origin.y + (vis.height - self.frame.height) / 2.0
        self.setFrameOrigin(NSPoint(x: newX, y: newY))
      }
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

/// Camera sheet that returns the first QR code it sees, or nil when closed.
final class MacQrScannerViewController: NSViewController, AVCaptureVideoDataOutputSampleBufferDelegate {
  private let session = AVCaptureSession()
  private let sessionQueue = DispatchQueue(label: "com.whysignage.player.qr")
  private var completion: FlutterResult?

  static func start(from host: NSViewController?, result: @escaping FlutterResult) {
    guard AVCaptureDevice.default(for: .video) != nil else {
      result(FlutterError(code: "NO_CAMERA", message: "No camera available", details: nil))
      return
    }
    AVCaptureDevice.requestAccess(for: .video) { granted in
      DispatchQueue.main.async {
        guard granted else {
          result(FlutterError(code: "CAMERA_DENIED", message: "Camera permission not granted", details: nil))
          return
        }
        guard let host = host, host.presentedViewControllers?.isEmpty ?? true else {
          result(FlutterError(code: "SCAN_IN_PROGRESS", message: "Cannot open the scanner now", details: nil))
          return
        }
        let scanner = MacQrScannerViewController(nibName: nil, bundle: nil)
        guard scanner.configure(completion: result) else {
          result(FlutterError(code: "NO_CAMERA", message: "Camera not usable", details: nil))
          return
        }
        host.presentAsSheet(scanner)
      }
    }
  }

  private func configure(completion: @escaping FlutterResult) -> Bool {
    let output = AVCaptureVideoDataOutput()
    guard let camera = AVCaptureDevice.default(for: .video),
      let input = try? AVCaptureDeviceInput(device: camera),
      session.canAddInput(input), session.canAddOutput(output)
    else { return false }
    session.addInput(input)
    session.addOutput(output)
    output.alwaysDiscardsLateVideoFrames = true
    output.setSampleBufferDelegate(self, queue: sessionQueue)
    self.completion = completion
    return true
  }

  override func loadView() {
    let root = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 420))
    root.wantsLayer = true
    let layer = AVCaptureVideoPreviewLayer(session: session)
    layer.videoGravity = .resizeAspectFill
    layer.frame = NSRect(x: 0, y: 60, width: 640, height: 360)
    root.layer?.addSublayer(layer)
    let close = NSButton(title: "✕", target: self, action: #selector(closeTapped))
    close.bezelStyle = .rounded
    close.keyEquivalent = "\u{1b}"
    close.frame = NSRect(x: 280, y: 14, width: 80, height: 32)
    root.addSubview(close)
    view = root
  }

  override func viewDidAppear() {
    super.viewDidAppear()
    sessionQueue.async { [session] in session.startRunning() }
  }

  override func viewDidDisappear() {
    super.viewDidDisappear()
    finish(nil)
  }

  func captureOutput(
    _ output: AVCaptureOutput,
    didOutput sampleBuffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    guard let frame = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
    let request = VNDetectBarcodesRequest()
    request.symbologies = [.qr]
    try? VNImageRequestHandler(cvPixelBuffer: frame, options: [:]).perform([request])
    guard let value = request.results?.first?.payloadStringValue else { return }
    DispatchQueue.main.async { [weak self] in self?.finish(value) }
  }

  @objc private func closeTapped() {
    finish(nil)
  }

  private func finish(_ value: String?) {
    guard let done = completion else { return }
    completion = nil
    sessionQueue.async { [session] in session.stopRunning() }
    done(value)
    presentingViewController?.dismiss(self)
  }
}

private func registerWhySignageIdentityVault(_ messenger: FlutterBinaryMessenger) {
  let channel = FlutterMethodChannel(name: "whysignage/identity_vault", binaryMessenger: messenger)
  channel.setMethodCallHandler { call, result in
    guard let args = call.arguments as? [String: String], let key = args["key"],
          !key.isEmpty, key.count <= 255 else {
      result(FlutterError(code: "IDENTITY_KEY", message: "Invalid identity vault label", details: nil))
      return
    }
    var query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "com.whysignage.player.device-identity",
      kSecAttrAccount as String: key,
    ]
    // The GitHub archive uses the login Keychain, not entitlements for
    // the provisioned, data-protection Keychain. An OS authorization
    // request when replacing the binary is intentional.
    switch call.method {
    case "read":
      query[kSecReturnData as String] = true
      query[kSecMatchLimit as String] = kSecMatchLimitOne
      var raw: CFTypeRef?
      let status = SecItemCopyMatching(query as CFDictionary, &raw)
      if status == errSecItemNotFound {
        result(nil)
      } else if status == errSecSuccess, let bytes = raw as? Data,
                let value = String(data: bytes, encoding: .utf8) {
        result(value)
      } else {
        result(FlutterError(code: "IDENTITY_VAULT", message: "Identity Keychain unavailable", details: Int(status)))
      }
    case "write":
      guard let value = args["value"] else {
        result(FlutterError(code: "IDENTITY_VAULT", message: "Missing identity", details: nil))
        return
      }
      let update = [kSecValueData as String: Data(value.utf8)]
      var status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
      if status == errSecItemNotFound {
        query[kSecValueData as String] = Data(value.utf8)
        status = SecItemAdd(query as CFDictionary, nil)
      }
      if status == errSecSuccess {
        result(nil)
      } else {
        result(FlutterError(code: "IDENTITY_VAULT", message: "Identity Keychain unavailable", details: Int(status)))
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}
