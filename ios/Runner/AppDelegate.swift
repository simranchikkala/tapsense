import Flutter
import UIKit
import AppIntents
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }
}


/// Shortcuts action "Payment app opened" (TapSense).
/// The user makes a Shortcuts automation: When <bank app> is opened → run this.
/// It only records the time (and an optional name) — TapSense's Dart code
/// (PaymentDetector) matches it against the wallet's scan-pose event.
/// shared_preferences reads UserDefaults keys with the "flutter." prefix.
@available(iOS 16.0, *)
struct PaymentAppOpenedIntent: AppIntent {
    static var title: LocalizedStringResource = "Payment app opened"
    static var description = IntentDescription(
        "Tells TapSense a bank or payment app was just opened, so a QR scan sensed by your wallet can be logged.")

    // Run in the background — don't bring TapSense to the front.
    static var openAppWhenRun: Bool = false

    @Parameter(title: "App name", default: "Payment app")
    var appName: String

    func perform() async throws -> some IntentResult {
        let defaults = UserDefaults.standard
        let nowMs = Int(Date().timeIntervalSince1970 * 1000)
        defaults.set(nowMs, forKey: "flutter.tapsense_ios_payapp_opened_ms")
        defaults.set(appName, forKey: "flutter.tapsense_ios_payapp_name")
        return .result()
    }
}
