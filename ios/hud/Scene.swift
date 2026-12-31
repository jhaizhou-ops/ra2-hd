import UIKit

// The app adopts the UIScene life cycle (ios/Info.plist's
// UIApplicationSceneManifest): UIKit stops an app built with the iOS 27 SDK
// without it, and only an app built with that SDK fills a newer screen such as
// an iPhone Duo's inner one instead of running in a box at the old size.
//
// winit 0.30 knows nothing of scenes. It makes its UIWindow at launch, and the
// window shows only once it belongs to the scene, so whichever of the two comes
// second puts the game's window on the scene. winit keeps following the app
// through UIApplication's notifications, which UIKit still posts.

@MainActor private var connectedScene: UIWindowScene?

@objc(VeraSceneDelegate)
final class VeraSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let scene = scene as? UIWindowScene else { return }
        connectedScene = scene
        // A fold can move the app to a new scene on the other screen: the
        // window follows it.
        for window in GameWindow.known where window.windowScene !== scene {
            GameWindow.place(window, on: scene)
        }
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        if connectedScene === scene { connectedScene = nil }
    }
}

@MainActor enum GameWindow {
    /// The game's windows seen so far (winit makes one).
    private(set) static var known: [UIWindow] = []

    /// The game's window, each frame: it joins the scene once there is one.
    static func adopt(_ window: UIWindow) {
        if !known.contains(where: { $0 === window }) { known.append(window) }
        if let scene = connectedScene, window.windowScene !== scene {
            place(window, on: scene)
        }
    }

    static func place(_ window: UIWindow, on scene: UIWindowScene) {
        window.windowScene = scene
        WindowFit.apply(window)
        window.makeKeyAndVisible()
        // winit's view controller hides the status bar; ask again now that it
        // is on screen.
        window.rootViewController?.setNeedsStatusBarAppearanceUpdate()
    }
}
