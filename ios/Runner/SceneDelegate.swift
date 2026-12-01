import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    super.scene(scene, openURLContexts: URLContexts)
    for ctx in URLContexts {
      if ctx.url.scheme?.lowercased() == "whysignage" {
        (UIApplication.shared.delegate as? AppDelegate)?.handleIncomingDeeplink(ctx.url)
      }
    }
  }
}
