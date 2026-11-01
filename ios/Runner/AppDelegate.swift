import Flutter
import UIKit
import GoogleMaps
import UserNotifications
import FirebaseMessaging

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {

    // Keep your existing Google Maps API key here.
    GMSServices.provideAPIKey("AIzaSyBPta20uGz3tVUTLLPWTQE-nPKOglUod_g")

    let result = super.application(
      application,
      didFinishLaunchingWithOptions: launchOptions
    )

    // Explicitly request an APNs device token.
    DispatchQueue.main.async {
      application.registerForRemoteNotifications()
      NSLog("[APNS] Requested remote notification registration")
    }

    return result
  }

  override func application(
    _ application: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    NSLog("[APNS] Device token received successfully")

    // Associate the APNs token with Firebase Messaging.
    Messaging.messaging().apnsToken = deviceToken

    // Forward the callback to Flutter and its plugins.
    super.application(
      application,
      didRegisterForRemoteNotificationsWithDeviceToken: deviceToken
    )
  }

  override func application(
    _ application: UIApplication,
    didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    NSLog("[APNS] Registration failed: \(error.localizedDescription)")

    super.application(
      application,
      didFailToRegisterForRemoteNotificationsWithError: error
    )
  }

  func didInitializeImplicitFlutterEngine(
    _ engineBridge: FlutterImplicitEngineBridge
  ) {
    GeneratedPluginRegistrant.register(
      with: engineBridge.pluginRegistry
    )
  }
}
