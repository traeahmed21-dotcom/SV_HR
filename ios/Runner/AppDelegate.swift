import Flutter
import UIKit
import UserNotifications
import CoreLocation

/// تشخيص الإقلاع على المستوى الناتيفي (قبل تشغيل Dart).
/// يكتب ملفاً نصياً في مجلد Documents نفسه الذي يكتب فيه Flutter،
/// ليظهر للمستخدم في تطبيق "الملفات" (On My iPhone → SV HR).
/// الهدف: التقاط الانهيارات التي تحدث قبل/أثناء تحميل إطارات iOS
/// (مثل مشكلة dyld على الأجهزة الأقدم) والتي لا يلتقطها كود Dart.
enum NativeDiagnostics {
  static var logURL: URL? = {
    guard let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
      return nil
    }
    return dir.appendingPathComponent("native_launch_log.txt")
  }()

  static func log(_ message: String) {
    let line = "[\(ISO8601DateFormatter().string(from: Date()))] \(message)\n"
    NSLog("[NativeLaunch] %@", message)
    guard let url = logURL, let data = line.data(using: .utf8) else { return }
    if let handle = try? FileHandle(forWritingTo: url) {
      handle.seekToEndOfFile()
      handle.write(data)
      try? handle.close()
    } else {
      try? data.write(to: url, options: .atomic)
    }
  }
}

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {

    // تثبيت معالج الاستثناءات غير الملتقطة لتسجيل أي انهيار ناتيفي.
    NSSetUncaughtExceptionHandler { exception in
      NativeDiagnostics.log("UNCAUGHT EXCEPTION: \(exception.name.rawValue) — \(exception.reason ?? "no reason")")
      NativeDiagnostics.log("Stack: \(exception.callStackSymbols.joined(separator: "\n"))")
    }

    let device = UIDevice.current
    NativeDiagnostics.log("didFinishLaunching: device=\(device.model) system=\(device.systemName) \(device.systemVersion)")
    NativeDiagnostics.log("bundle=\(Bundle.main.bundleIdentifier ?? "?") version=\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?") build=\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?")")

    // Register the notification-center delegate only.
    // لا نطلب أذونات الإشعارات هنا: طلبها يتم من جهة Flutter عبر
    // flutter_local_notifications (NotificationService.initialize) بعد إقلاع
    // الواجهة، وتكرار الطلب هنا يجعل نافذة الأذونات تظهر في توقيت غير مناسب
    // ويضيف عملاً غير ضروري في مسار الإقلاع.
    UNUserNotificationCenter.current().delegate = self

    // Configure background app refresh
    application.setMinimumBackgroundFetchInterval(UIApplication.backgroundFetchIntervalMinimum)

    // ملاحظة: بعد ترحيل دورة حياة UIScene لم يعد تسجيل الإضافات يتم هنا، لأن
    // FlutterViewController يُنشأ من داخل المشهد (Scene) لا من الـ AppDelegate.
    // انتقل التسجيل إلى didInitializeImplicitFlutterEngine أدناه.
    let result = super.application(application, didFinishLaunchingWithOptions: launchOptions)
    NativeDiagnostics.log("didFinishLaunching done (result=\(result))")
    return result
  }

  /// يُستدعى من محرك Flutter بعد إنشاء المحرك الضمني الخاص بمعالج المشهد (Scene).
  /// هنا نُسجّل الإضافات كما كان يحدث سابقاً في didFinishLaunchingWithOptions.
  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    NativeDiagnostics.log("registering plugins...")
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    NativeDiagnostics.log("plugins registered")
  }

  // Handle remote notification registration
  override func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    let tokenParts = deviceToken.map { data in String(format: "%02.2hhx", data) }
    let token = tokenParts.joined()
    print("Device Token: \(token)")
  }

  override func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
    print("Failed to register for remote notifications: \(error)")
  }

  // Handle background fetch
  override func application(_ application: UIApplication, performFetchWithCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
    // Handle background fetch here
    completionHandler(.newData)
  }

  // Handle background processing
  override func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
    super.application(application, handleEventsForBackgroundURLSession: identifier, completionHandler: completionHandler)
  }

  // Handle notification when app is in foreground
  override func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
    completionHandler([.alert, .sound, .badge])
  }

  // Handle notification tap
  override func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
    completionHandler()
  }
}
