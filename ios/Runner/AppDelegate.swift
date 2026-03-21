import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    if #available(iOS 10.0, *) {
      UNUserNotificationCenter.current().delegate = self as UNUserNotificationCenterDelegate

      // Register the "Dismiss" action so it appears on prayer notifications
      let dismissAction = UNNotificationAction(
        identifier: "dismiss",
        title: "Dismiss",
        options: [.destructive]
      )
      let prayerCategory = UNNotificationCategory(
        identifier: "prayer_category",
        actions: [dismissAction],
        intentIdentifiers: [],
        options: []
      )
      UNUserNotificationCenter.current().setNotificationCategories([prayerCategory])
    }
    GeneratedPluginRegistrant.register(with: self)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}
