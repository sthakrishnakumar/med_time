import Flutter
import UIKit
import UniformTypeIdentifiers
import UserNotifications
import SwiftUI
#if canImport(AlarmKit)
import AlarmKit

@available(iOS 26.0, *)
private struct DoseMetadata: AlarmMetadata {}
#endif

/// Native scheduling stays independent of the Flutter engine after registration.
/// The queue contains only timestamps and sound preferences, never health data.
@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let documents = BackupDocuments()
  private let center = UNUserNotificationCenter.current()
  private let testID = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    center.delegate = self
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func userNotificationCenter(_ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
    if #available(iOS 14, *) { completionHandler([.banner, .sound]) }
    else { completionHandler([.alert, .sound]) }
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MedTimeAlarms") else { return }
    let files = FlutterMethodChannel(name: "app.medtime/backups", binaryMessenger: registrar.messenger())
    files.setMethodCallHandler { [documents] call, result in
      Task { @MainActor in documents.present(call, result: result) }
    }
    let channel = FlutterMethodChannel(name: "app.medtime/alarms", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { [weak self] call, result in
      Task { @MainActor in
        guard let self else { result(FlutterError(code: "closed", message: nil, details: nil)); return }
        do { result(try await self.handle(call)) }
        catch { result(FlutterError(code: "alarm", message: error.localizedDescription, details: nil)) }
      }
    }
  }

  @MainActor
  private func handle(_ call: FlutterMethodCall) async throws -> String {
    switch call.method {
    case "directory":
      var root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
        appropriateFor: nil, create: true).appendingPathComponent("MedTime", isDirectory: true)
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try root.setResourceValues(values)
      return root.path
    case "settings":
      if let url = URL(string: UIApplication.openSettingsURLString) { await UIApplication.shared.open(url) }
      return ""
    case "authorize", "notify":
      #if canImport(AlarmKit)
      if #available(iOS 26.0, *), call.method == "authorize" {
        if try await AlarmManager.shared.requestAuthorization() == .authorized { return "" }
      }
      #endif
      return try await center.requestAuthorization(options: [.alert, .sound]) ? "" : "Notifications disabled."
    case "sync", "test":
      let testing = call.method == "test"
      let items = call.arguments as? [[String: Any]] ?? []
      var requested: [(Date, Bool)] = []
      for row in items {
        guard let time = row["time"] as? NSNumber else { continue }
        let date = Date(timeIntervalSince1970: time.doubleValue / 1000)
        if date > Date() { requested.append((date, row["alarm"] as? Bool ?? true)) }
      }
      if testing { requested = [(Date().addingTimeInterval(10), true)] }
      return try await replace(requested, testing: testing)
    default: return "Unsupported setting"
    }
  }

  /// Reconcile by timestamp. Keeping matching alarms prevents a foreground
  /// refresh from briefly cancelling the dose that is just about to ring.
  @MainActor
  private func replace(_ requested: [(Date, Bool)], testing: Bool) async throws -> String {
    var notifications = requested
    var warnings: [String] = []
    let title = testing ? "MedTime test" : "Medicine reminder"
    #if canImport(AlarmKit)
    if #available(iOS 26.0, *), AlarmManager.shared.authorizationState == .authorized {
      let manager = AlarmManager.shared
      let wanted = requested.filter { $0.1 }
      notifications = requested.filter { !$0.1 }
      let ids = Set(wanted.map { testing ? testID : alarmID($0.0) })
      var existing = Set<UUID>()
      for alarm in try manager.alarms where (alarm.id == testID) == testing {
        if testing || (!ids.contains(alarm.id) && alarm.state == .scheduled) {
          try manager.cancel(id: alarm.id)
        } else { existing.insert(alarm.id) }
      }
      let stop = AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.circle")
      let alert = AlarmPresentation.Alert(title: "\(title)", stopButton: stop)
      let attrs = AlarmAttributes<DoseMetadata>(presentation: AlarmPresentation(alert: alert), tintColor: .teal)
      var last: Date?
      for (time, _) in wanted {
        let id = testing ? testID : alarmID(time)
        if !existing.contains(id) {
          do {
            _ = try await manager.schedule(id: id, configuration: .alarm(schedule: .fixed(time), attributes: attrs))
          } catch {
            if let last {
              warnings.append("Alarm limit reached. Reopen before \(last.formatted()) to extend reminders.")
            } else { warnings.append("Could not schedule the alarm. Check alarm access.") }
            break
          }
        }
        last = time
      }
    } else if requested.contains(where: { $0.1 }) {
      warnings.append("Alarm access unavailable. Standard notifications may be silent.")
    }
    #else
    if requested.contains(where: { $0.1 }) { warnings.append("Only standard notifications are available.") }
    #endif

    // Reserve capacity for the separate diagnostic request. A settings test
    // must never delete upcoming medicine alerts, and vice versa.
    let prefix = testing ? "test-" : "dose-"
    let pending = await center.pendingNotificationRequests()
    let old = pending.map(\.identifier).filter { $0.hasPrefix(prefix) }
    let dates = notifications.prefix(60).map { $0.0 }
    let desired = Set(dates.map { prefix + String($0.timeIntervalSince1970) })
    center.removePendingNotificationRequests(withIdentifiers: old.filter { !desired.contains($0) })
    if !dates.isEmpty {
      let settings = await center.notificationSettings()
      guard settings.authorizationStatus == .authorized else { return "Notifications disabled. Allow alerts in Settings." }
      if settings.soundSetting != .enabled { warnings.append("Notification sounds are disabled.") }
      for date in dates {
        let key = prefix + String(date.timeIntervalSince1970)
        if old.contains(key) { continue }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = "Open MedTime to review your schedule."
        content.sound = .default
        let components = Calendar.current.dateComponents([.year,.month,.day,.hour,.minute,.second], from: date)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        try await center.add(UNNotificationRequest(identifier: key, content: content, trigger: trigger))
      }
      if notifications.count > dates.count, let last = dates.last {
        warnings.append("Reopen before \(DateFormatter.localizedString(from: last, dateStyle: .medium, timeStyle: .short)) to extend notifications.")
      }
    }
    if testing && warnings.isEmpty { return "Test scheduled for 10 seconds from now." }
    return warnings.joined(separator: " ")
  }

  /// One ID per grouped instant. Milliseconds fit in the last 48 UUID bits.
  private func alarmID(_ date: Date) -> UUID {
    let stamp = Int64((date.timeIntervalSince1970 * 1000).rounded())
    return UUID(uuidString: String(format: "00000000-0000-4000-8001-%012llx", stamp))!
  }
}

/// UIDocumentPicker needs a local source URL for exports. Use a private
/// temporary directory and remove the staged copy on success or cancellation.
private final class BackupDocuments: NSObject, UIDocumentPickerDelegate {
  // Keep the Flutter completion until UIKit finishes the picker interaction.
  // A staged directory identifies an export. For imports the delegate reads
  // the selected file directly and returns its bytes to the Dart validator.
  private var reply: FlutterResult?
  private var staged: URL?
  private var limit = 0

  /// Present from the active scene and reject overlapping requests so a
  /// second call cannot replace the first caller's completion handler.
  @MainActor
  func present(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard reply == nil else {
      result(FlutterError(code: "busy", message: nil, details: nil))
      return
    }
    guard let presenter = UIApplication.shared.connectedScenes
      .compactMap({ $0 as? UIWindowScene })
      .first(where: { $0.activationState == .foregroundActive })?
      .windows.first(where: { $0.isKeyWindow })?.rootViewController,
      presenter.presentedViewController == nil else {
      result(FlutterError(code: "picker", message: nil, details: nil))
      return
    }

    reply = result
    let picker: UIDocumentPickerViewController
    if call.method == "save", let args = call.arguments as? [String: Any],
      let name = args["name"] as? String, let bytes = args["bytes"] as? FlutterStandardTypedData {
      let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      let file = directory.appendingPathComponent((name as NSString).lastPathComponent)
      // Keep cleanup scoped to this request, including partially written
      // files. The picker copies the source to the chosen destination, so
      // deleting the staging directory leaves the exported backup intact.
      staged = directory
      do {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try bytes.data.write(to: file, options: [.atomic, .completeFileProtection])
      } catch {
        finish(FlutterError(code: "io", message: nil, details: nil))
        return
      }
      picker = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
    } else if call.method == "pick", let size = call.arguments as? Int {
      limit = size
      picker = UIDocumentPickerViewController(forOpeningContentTypes: [.json], asCopy: false)
    } else {
      finish(FlutterMethodNotImplemented)
      return
    }
    picker.delegate = self
    picker.modalPresentationStyle = .fullScreen
    presenter.present(picker, animated: true)
  }

  /// Complete cancellation, failure and success through one cleanup path.
  /// Clear the callback before calling Flutter so a subsequent picker request
  /// can acquire the slot immediately.
  private func finish(_ value: Any?) {
    if let staged { try? FileManager.default.removeItem(at: staged) }
    staged = nil
    let complete = reply
    reply = nil
    complete?(value)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish(nil) }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let url = urls.first else { finish(nil); return }
    if staged != nil { finish(true); return }

    // Read under the provider's security scope without retaining a bookmark.
    // Coordinating off the main thread also handles files stored in iCloud.
    let maxBytes = limit
    DispatchQueue.global(qos: .userInitiated).async {
      // Balance each successful access grant on every exit path, including
      // oversized input and errors while coordinating a provider download.
      let scoped = url.startAccessingSecurityScopedResource()
      defer { if scoped { url.stopAccessingSecurityScopedResource() } }
      var error: NSError?
      // Coordination can fail before the reader block runs. Default to an
      // error and publish bytes only after reaching the end of the file.
      var value: Any = FlutterError(code: "io", message: nil, details: nil)
      NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { source in
        do {
          let handle = try FileHandle(forReadingFrom: source)
          defer { try? handle.close() }
          var data = Data()
          while let chunk = try handle.read(upToCount: 32768), !chunk.isEmpty {
            guard data.count + chunk.count <= maxBytes else {
              value = FlutterError(code: "too_large", message: nil, details: nil)
              return
            }
            data.append(chunk)
          }
          value = FlutterStandardTypedData(bytes: data)
        } catch { return }
      }
      DispatchQueue.main.async { [value] in self.finish(value) }
    }
  }
}
