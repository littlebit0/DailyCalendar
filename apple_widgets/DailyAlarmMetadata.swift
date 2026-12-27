#if os(iOS)
import AlarmKit
import CryptoKit
import Foundation

@available(iOS 26.0, *)
struct DailyAlarmMetadata: AlarmMetadata {
  let title: String
  let memo: String?
  // Absent on alarms scheduled by earlier versions (#921).
  var snoozeMinutes: Int? = nil
  var localeTag: String? = nil
}

// BEGIN ALARM RECORDS
/// What the app remembers about the alarms it scheduled.
enum DailyAlarmRecords {
  static let idsPrefix = "daily.alarm.ids."
  static let fingerprintPrefix = "daily.alarm.source."

  /// Cancels [alarms] and then removes every record (#1424). The records stay
  /// while an alarm is left, so it can still be found and cancelled.
  static func cancelAll(_ alarms: [UUID], cancel: (UUID) throws -> Void, in defaults: UserDefaults) {
    var cancelled = true
    for id in alarms {
      do { try cancel(id) } catch { cancelled = false }
    }
    guard cancelled else { return }
    for key in defaults.dictionaryRepresentation().keys
    where key.hasPrefix(idsPrefix) || key.hasPrefix(fingerprintPrefix) {
      defaults.removeObject(forKey: key)
    }
  }

  /// Cancels the alarms of one event and forgets them. AlarmKit removes completed
  /// one-shot alarms, so an absent ID is already cancelled.
  static func cancel(eventID: String, cancel: (UUID) throws -> Void, in defaults: UserDefaults) {
    for id in storedIDs(for: eventID, in: defaults).union([alarmID(for: eventID)]) {
      try? cancel(id)
      defaults.removeObject(forKey: fingerprintKey(id))
    }
    setStoredIDs([], for: eventID, in: defaults)
  }

  static func fingerprintKey(_ id: UUID) -> String { fingerprintPrefix + id.uuidString }

  static func idsKey(_ eventID: String) -> String { idsPrefix + eventID }

  /// The per-time alarm IDs of an event (the legacy event-id UUID is implied).
  static func storedIDs(for eventID: String, in defaults: UserDefaults) -> Set<UUID> {
    Set((defaults.stringArray(forKey: idsKey(eventID)) ?? []).compactMap(UUID.init(uuidString:)))
  }

  static func setStoredIDs(_ ids: Set<UUID>, for eventID: String, in defaults: UserDefaults) {
    if ids.isEmpty {
      defaults.removeObject(forKey: idsKey(eventID))
    } else {
      defaults.set(ids.map(\.uuidString).sorted(), forKey: idsKey(eventID))
    }
  }

  static func alarmID(for eventID: String) -> UUID {
    if let id = UUID(uuidString: eventID) {
      return id
    }
    var bytes = Array(SHA256.hash(data: Data(eventID.utf8)).prefix(16))
    bytes[6] = (bytes[6] & 0x0f) | 0x50
    bytes[8] = (bytes[8] & 0x3f) | 0x80
    return UUID(uuid: (
      bytes[0], bytes[1], bytes[2], bytes[3],
      bytes[4], bytes[5], bytes[6], bytes[7],
      bytes[8], bytes[9], bytes[10], bytes[11],
      bytes[12], bytes[13], bytes[14], bytes[15]
    ))
  }
}
// END ALARM RECORDS
#endif
