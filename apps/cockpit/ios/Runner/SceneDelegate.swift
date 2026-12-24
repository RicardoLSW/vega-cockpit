import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  // UIKit can take its switcher snapshot before Flutter paints the cleared frame.
  private let cover = UIView()

  override func sceneWillResignActive(_ scene: UIScene) {
    if let window {
      cover.backgroundColor = .black
      cover.frame = window.bounds
      cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      window.addSubview(cover)
    }
    (UIApplication.shared.delegate as? AppDelegate)?.stopAlerts()
    super.sceneWillResignActive(scene)
  }

  override func sceneDidBecomeActive(_ scene: UIScene) {
    super.sceneDidBecomeActive(scene)
    cover.removeFromSuperview()
  }
}
