//  Copyright © 2019 Thomas Taschauer. All rights reserved.

import UIKit

@main
class AppDelegate: UIResponder, UIApplicationDelegate {

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        // does nothing unless this launch was asked for a screenshot, and has to
        // be ahead of anything that reads the defaults it settles
        ScreenshotMode.prepare()

        Checkpoints.shared.cleanUp()
        DocumentWebView.clearOldCache()
        StoreReviewHelper.incrementAppOpenedCount()
        WhatsNew.noteLaunch()
        ReadingSettings.followPhoneTextSize()

        // Lite only: the Pro trial's phase for this launch, read before any document
        Trial.shared.start()

        // Lite only: asks the App Store whether the yearly pass is active
        Pass.shared.start()

        return true
    }

    func application(
        _ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        return UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
    }
}
