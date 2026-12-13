import Security
import AVFoundation
import CoreLocation
import Flutter
import UIKit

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
      kSecAttrSynchronizable as String: false,
    ]
    #if os(macOS)
    query[kSecUseDataProtectionKeychain as String] = true
    #endif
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
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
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

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, CLLocationManagerDelegate {
  private var windowControlChannel: FlutterMethodChannel?
  private var qrChannel: FlutterMethodChannel?
  private var pendingDeeplink: String?
  private var locationManager: CLLocationManager?
  private var pendingLocationResult: FlutterResult?

  func handleIncomingDeeplink(_ url: URL) {
    guard url.scheme?.lowercased() == "whysignage" else { return }
    if let channel = windowControlChannel {
      channel.invokeMethod("onDeeplink", arguments: url.absoluteString)
    } else {
      pendingDeeplink = url.absoluteString
    }
  }

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UIApplication.shared.isIdleTimerDisabled = true
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func application(
    _ app: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    if url.scheme?.lowercased() == "whysignage" {
      handleIncomingDeeplink(url)
      return true
    }
    return super.application(app, open: url, options: options)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    registerWhySignageIdentityVault(engineBridge.applicationRegistrar.messenger())
    let channel = FlutterMethodChannel(
      name: "whysignage/window_control",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      if call.method == "getDisplayInfo" {
        let scr = UIScreen.main
        let w = Int(round(scr.nativeBounds.width))
        let h = Int(round(scr.nativeBounds.height))
        result([
          "width": w,
          "height": h,
          "scale": Double(scr.scale),
          "resolution": "\(w)x\(h)",
        ])
      } else if call.method == "getDisplayOutputs" {
        let screens = UIScreen.screens
        var list: [[String: Any]] = []
        for (idx, scr) in screens.enumerated() {
          let w = Int(round(scr.nativeBounds.width))
          let h = Int(round(scr.nativeBounds.height))
          list.append([
            "output_port": idx == 0 ? "INTERNAL-1" : "HDMI-\(idx)",
            "connected": true,
            "primary": scr == UIScreen.main,
            "width": w,
            "height": h,
            "detected_resolution": "\(w)x\(h)",
          ])
        }
        result(list)
      } else if call.method == "getCurrentLocation" {
        self.pendingLocationResult = result
        let mgr = self.locationManager ?? CLLocationManager()
        mgr.delegate = self
        mgr.desiredAccuracy = kCLLocationAccuracyHundredMeters
        self.locationManager = mgr
        mgr.requestWhenInUseAuthorization()
        mgr.requestLocation()
      } else if call.method == "setWindowMode" || call.method == "setCursorVisible" {
        UIApplication.shared.isIdleTimerDisabled = true
        result(true)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
    self.windowControlChannel = channel
    if let pending = pendingDeeplink {
      pendingDeeplink = nil
      channel.invokeMethod("onDeeplink", arguments: pending)
    }

    let qr = FlutterMethodChannel(
      name: "com.whysignage.player/qr",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    qr.setMethodCallHandler { [weak self] call, result in
      if call.method == "scanQr" {
        self?.startQrScan(result)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
    self.qrChannel = qr
  }

  private func startQrScan(_ result: @escaping FlutterResult) {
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
        let root = UIApplication.shared.connectedScenes
          .compactMap { ($0 as? UIWindowScene)?.windows.first(where: { $0.isKeyWindow }) }
          .first?.rootViewController
        guard let host = root, host.presentedViewController == nil else {
          result(FlutterError(code: "SCAN_IN_PROGRESS", message: "Cannot open the scanner now", details: nil))
          return
        }
        let scanner = QrScannerViewController(completion: result)
        scanner.modalPresentationStyle = .fullScreen
        host.present(scanner, animated: true)
      }
    }
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    guard let loc = locations.last, let cb = pendingLocationResult else { return }
    pendingLocationResult = nil
    cb([
      "lat": loc.coordinate.latitude,
      "lng": loc.coordinate.longitude,
      "accuracy": loc.horizontalAccuracy,
    ])
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    guard let cb = pendingLocationResult else { return }
    pendingLocationResult = nil
    cb(FlutterError(code: "LOCATION_ERROR", message: error.localizedDescription, details: nil))
  }
}

/// Full-screen camera that returns the first QR code it sees, or nil when closed.
final class QrScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
  private let session = AVCaptureSession()
  private let sessionQueue = DispatchQueue(label: "com.whysignage.player.qr")
  private var preview: AVCaptureVideoPreviewLayer?
  private var completion: FlutterResult?

  init(completion: @escaping FlutterResult) {
    self.completion = completion
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not supported")
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .black
    addCloseButton()

    let output = AVCaptureMetadataOutput()
    guard let camera = AVCaptureDevice.default(for: .video),
      let input = try? AVCaptureDeviceInput(device: camera),
      session.canAddInput(input), session.canAddOutput(output)
    else {
      finish(FlutterError(code: "NO_CAMERA", message: "Camera not usable", details: nil))
      return
    }
    session.addInput(input)
    session.addOutput(output)
    output.setMetadataObjectsDelegate(self, queue: .main)
    output.metadataObjectTypes = [.qr]

    let layer = AVCaptureVideoPreviewLayer(session: session)
    layer.videoGravity = .resizeAspectFill
    view.layer.insertSublayer(layer, at: 0)
    preview = layer
    sessionQueue.async { [session] in session.startRunning() }
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    preview?.frame = view.bounds
    guard let connection = preview?.connection, connection.isVideoOrientationSupported else { return }
    switch view.window?.windowScene?.interfaceOrientation {
    case .landscapeLeft: connection.videoOrientation = .landscapeLeft
    case .landscapeRight: connection.videoOrientation = .landscapeRight
    case .portraitUpsideDown: connection.videoOrientation = .portraitUpsideDown
    default: connection.videoOrientation = .portrait
    }
  }

  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)
    finish(nil)
  }

  func metadataOutput(
    _ output: AVCaptureMetadataOutput,
    didOutput metadataObjects: [AVMetadataObject],
    from connection: AVCaptureConnection
  ) {
    guard let code = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
      let value = code.stringValue
    else { return }
    finish(value)
  }

  private func addCloseButton() {
    let close = UIButton(type: .close, primaryAction: UIAction { [weak self] _ in self?.finish(nil) })
    close.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(close)
    NSLayoutConstraint.activate([
      close.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
      close.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
      close.widthAnchor.constraint(equalToConstant: 44),
      close.heightAnchor.constraint(equalToConstant: 44),
    ])
  }

  private func finish(_ value: Any?) {
    guard let done = completion else { return }
    completion = nil
    sessionQueue.async { [session] in session.stopRunning() }
    done(value)
    // Not presented yet when setup fails in viewDidLoad, so wait one turn.
    DispatchQueue.main.async { [weak self] in
      self?.presentingViewController?.dismiss(animated: true)
    }
  }
}
