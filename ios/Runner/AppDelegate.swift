import CoreLocation
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, CLLocationManagerDelegate {
  private var windowControlChannel: FlutterMethodChannel?
  private var locationManager: CLLocationManager?
  private var pendingLocationResult: FlutterResult?

  func handleIncomingDeeplink(_ url: URL) {
    if url.scheme?.lowercased() == "whysignage" {
      windowControlChannel?.invokeMethod("onDeeplink", arguments: url.absoluteString)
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
      windowControlChannel?.invokeMethod("onDeeplink", arguments: url.absoluteString)
      return true
    }
    return super.application(app, open: url, options: options)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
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
