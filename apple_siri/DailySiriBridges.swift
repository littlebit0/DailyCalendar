import Foundation
#if os(iOS)
import Flutter
import UIKit
#elseif os(macOS)
import FlutterMacOS
#endif

final class DailySiriLogsBridge {
  static func register(with binaryMessenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "daily/siri_logs", binaryMessenger: binaryMessenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "listLogs":
        do {
          result(
            try DailySiriLogStore.load().map { record in
              [
                "id": record.id,
                "occurredAt": Int64(record.occurredAt.timeIntervalSince1970 * 1000),
                "action": record.action,
                "summary": record.summary,
                "result": record.result,
                "success": record.success,
                "details": record.details ?? [:],
              ] as [String: Any]
            })
        } catch {
          result(
            FlutterError(code: "siri_log_read_failed", message: nil, details: nil))
        }
      case "clearLogs":
        do {
          try DailySiriLogStore.clear()
          result(nil)
        } catch {
          result(
            FlutterError(code: "siri_log_clear_failed", message: nil, details: nil))
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

final class DailySiriEventChangesBridge {
  private let channel: FlutterMethodChannel
  #if os(iOS)
  private var followUp = UIBackgroundTaskIdentifier.invalid
  #endif

  init(binaryMessenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: "daily/siri_event_changes",
      binaryMessenger: binaryMessenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "pendingChanges":
        result(DailySiriEventChangeSignal.pending().map {
          [
            "token": $0.token,
            "eventId": $0.eventID,
            "action": $0.action,
            "reminderMinutesBefore": $0.reminderMinutesBefore,
          ]
        })
      case "acknowledgeChanges":
        let arguments = call.arguments as? [String: Any]
        DailySiriEventChangeSignal.acknowledge(tokens: arguments?["tokens"] as? [String] ?? [])
        if DailySiriEventChangeSignal.pending().isEmpty { self?.endFollowUp() }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    CFNotificationCenterAddObserver(
      CFNotificationCenterGetDarwinNotifyCenter(),
      Unmanaged.passUnretained(self).toOpaque(),
      { _, observer, _, _, _ in
        guard let observer else { return }
        let bridge = Unmanaged<DailySiriEventChangesBridge>
          .fromOpaque(observer)
          .takeUnretainedValue()
        DispatchQueue.main.async {
          bridge.beginFollowUp()
          bridge.channel.invokeMethod("eventsChanged", arguments: nil)
        }
      },
      DailySiriEventChangeSignal.notificationName as CFString,
      nil,
      .deliverImmediately
    )
  }

  /// iOS suspends an app it started for a shortcut right after the answer. This
  /// keeps it running until Dart has updated the reminders (#1477).
  private func beginFollowUp() {
    #if os(iOS)
    guard followUp == .invalid else { return }
    followUp = UIApplication.shared.beginBackgroundTask(withName: "Siri event follow-up") {
      [weak self] in self?.endFollowUp()
    }
    #endif
  }

  private func endFollowUp() {
    #if os(iOS)
    guard followUp != .invalid else { return }
    UIApplication.shared.endBackgroundTask(followUp)
    followUp = .invalid
    #endif
  }

  deinit {
    CFNotificationCenterRemoveObserver(
      CFNotificationCenterGetDarwinNotifyCenter(),
      Unmanaged.passUnretained(self).toOpaque(),
      CFNotificationName(DailySiriEventChangeSignal.notificationName as CFString),
      nil
    )
  }
}
