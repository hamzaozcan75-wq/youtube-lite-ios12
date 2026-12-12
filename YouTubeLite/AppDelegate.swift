import UIKit
import AVFoundation

@main
class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        // Keep audio audible with the iPad silent switch and allow background
        // audio. `.defaultToSpeaker` is only valid with `.playAndRecord`, so it
        // is intentionally not used here.
        activateAudioSession()

        window = UIWindow(frame: UIScreen.main.bounds)
        window?.backgroundColor = .black

        let mainVC = YouTubePlayerViewController()
        let navController = UINavigationController(rootViewController: mainVC)
        navController.navigationBar.barStyle = .black
        navController.navigationBar.isTranslucent = false
        navController.navigationBar.barTintColor = UIColor(white: 0.07, alpha: 1.0)
        navController.navigationBar.tintColor = UIColor(red: 1.0, green: 0.22, blue: 0.22, alpha: 1.0)
        navController.navigationBar.titleTextAttributes = [.foregroundColor: UIColor.white]

        window?.rootViewController = navController
        window?.makeKeyAndVisible()
        return true
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        // Keep the audio session active for background playback.
        activateAudioSession()
    }

    func applicationWillEnterForeground(_ application: UIApplication) {
        activateAudioSession()
    }

    func applicationDidBecomeActive(_ application: UIApplication) {
        activateAudioSession()
    }

    private func activateAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [])
        try? session.setActive(true)
    }
}
