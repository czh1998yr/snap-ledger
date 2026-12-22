import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    if let url = connectionOptions.urlContexts.first?.url {
      (UIApplication.shared.delegate as? AppDelegate)?.handleIncomingUrl(url)
    }
  }

  override func scene(
    _ scene: UIScene,
    openURLContexts URLContexts: Set<UIOpenURLContext>
  ) {
    var handled = false
    for ctx in URLContexts {
      if (UIApplication.shared.delegate as? AppDelegate)?.handleIncomingUrl(ctx.url) == true {
        handled = true
      }
    }
    if !handled {
      super.scene(scene, openURLContexts: URLContexts)
    }
  }
}
