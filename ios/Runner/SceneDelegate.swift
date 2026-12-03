import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  // A link that launches the app arrives here, not in openURLContexts.
  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    for ctx in connectionOptions.urlContexts {
      (UIApplication.shared.delegate as? AppDelegate)?.handleIncomingDeeplink(ctx.url)
    }
  }

  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    super.scene(scene, openURLContexts: URLContexts)
    for ctx in URLContexts {
      if ctx.url.scheme?.lowercased() == "whysignage" {
        (UIApplication.shared.delegate as? AppDelegate)?.handleIncomingDeeplink(ctx.url)
      }
    }
  }
}
