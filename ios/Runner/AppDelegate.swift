import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var windowControlChannel: FlutterMethodChannel?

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
      } else if call.method == "setWindowMode" || call.method == "setCursorVisible" {
        UIApplication.shared.isIdleTimerDisabled = true
        result(true)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
    self.windowControlChannel = channel
  }
}
