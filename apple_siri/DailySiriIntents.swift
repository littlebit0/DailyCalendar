import AppIntents
import AVFoundation
import CoreSpotlight
import Foundation
import FoundationModels
import LocalAuthentication
import SQLite3
import Speech
import SwiftUI
#if os(iOS)
import Flutter
#elseif os(macOS)
import FlutterMacOS
#endif

private let dailySQLiteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

// BEGIN LMS VISIBILITY POLICY
// A stored LMS row alone is never permission to expose school data. The app
// grants visibility after checking the active account and source identity.
// Authentication freshness controls refreshing, not access to last-good rows.
struct DailySiriLmsVisibility: Equatable {
  let ownerID: String?
  let checkedAt: Double?
  let eventIDs: Set<String>

  init(ownerID: String?, snapshot: [String: Any]?, now: Date = Date()) {
    let owner = Self.normalizedOwner(ownerID)
    self.ownerID = owner
    guard let owner,
          let grant = snapshot?["lmsVisibility"] as? [String: Any],
          Self.normalizedOwner(grant["ownerId"] as? String) == owner,
          let ids = grant["eventIds"] as? [String] else {
      checkedAt = nil
      eventIDs = []
      return
    }
    if let checked = grant["checkedAt"] as? Double,
       checked.isFinite, checked > 0,
       now.timeIntervalSince1970 * 1000 >= checked {
      checkedAt = checked
    } else {
      checkedAt = nil
    }
    eventIDs = Set(ids)
  }

  static func normalizedOwner(_ value: String?) -> String? {
    guard let value else { return nil }
    let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return normalized.isEmpty ? nil : normalized
  }

  static func isLms(id: String, metadata: String?) -> Bool {
    id.hasPrefix("lms:") || metadata != nil
  }

  func allows(id: String, metadata: String?) -> Bool {
    guard Self.isLms(id: id, metadata: metadata) else { return true }
    guard let ownerID, eventIDs.contains(id),
          let data = metadata?.data(using: .utf8),
          let source = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          source["provider"] as? String == "coursemos",
          Self.normalizedOwner(source["ownerId"] as? String) == ownerID,
          let school = source["schoolId"] as? String, !school.isEmpty,
          let principal = source["lmsUserId"] as? String, !principal.isEmpty else {
      return false
    }
    return true
  }
}
// END LMS VISIBILITY POLICY

/// A failure already recorded by `loggedSiriOperation` during an in-app
/// Signal request.
struct DailySignalExecutionFailed: Error {
  let underlying: Error
}

struct DailySiriLogRecord: Codable, Sendable {
  let id: String
  let occurredAt: Date
  let action: String
  let summary: String
  let result: String
  let success: Bool
  let details: [String: String]?
}

// BEGIN DAILY SHARED STORE NAMESPACE
/// The App Store and test builds share one App Group. Each build passes its own
/// DailySharedStoreNamespace (empty for the App Store build, which keeps the
/// group root) so snapshots, queues, locks and notifications never cross (#388).
/// apple_widgets/DailyWidgets.swift resolves the same Info.plist key.
enum DailySharedStore {
  static let namespace =
    (Bundle.main.object(forInfoDictionaryKey: "DailySharedStoreNamespace") as? String)?
      .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

  static func directory(_ groupURL: URL?) -> URL? {
    guard let groupURL else { return nil }
    guard !namespace.isEmpty else { return groupURL }
    let directory = groupURL.appendingPathComponent(namespace, isDirectory: true)
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
  }

  static func notificationName(_ base: String) -> String {
    namespace.isEmpty ? base : "\(base).\(namespace)"
  }
}
// END DAILY SHARED STORE NAMESPACE

enum DailySiriLogStore {
  #if os(macOS)
  static let appGroup = "A6Y73X2ZLS.com.littlebit0.daily.widgets"
  #else
  static let appGroup = "group.com.littlebit0.daily.widgets"
  #endif
  static let fileName = "daily-siri-action-logs.json"
  private static let lock = NSLock()

  /// A missing file means no records; a file that cannot be read throws.
  static func load() throws -> [DailySiriLogRecord] {
    lock.lock()
    defer { lock.unlock() }
    return try readUnlocked()
  }

  /// A missing file is already cleared; a file that cannot be removed throws.
  static func clear() throws {
    lock.lock()
    defer { lock.unlock() }
    guard let url = fileURL(), FileManager.default.fileExists(atPath: url.path)
    else { return }
    try FileManager.default.removeItem(at: url)
  }

  private static func readUnlocked() throws -> [DailySiriLogRecord] {
    guard let url = fileURL(), FileManager.default.fileExists(atPath: url.path)
    else { return [] }
    let records = try JSONDecoder().decode(
      [DailySiriLogRecord].self, from: Data(contentsOf: url))
    return records.sorted { $0.occurredAt > $1.occurredAt }
  }

  private static func loadUnlocked() -> [DailySiriLogRecord] {
    (try? readUnlocked()) ?? []
  }

  static func append(
    action: String,
    summary: String,
    result: String,
    success: Bool,
    details: [String: String]? = nil
  ) {
    lock.lock()
    defer { lock.unlock() }
    guard let url = fileURL() else { return }
    var records = loadUnlocked()
    records.insert(
      DailySiriLogRecord(
        id: UUID().uuidString,
        occurredAt: Date(),
        action: action,
        summary: summary,
        result: result,
        success: success,
        details: details
      ),
      at: 0
    )
    if records.count > 1000 {
      records.removeSubrange(1000...)
    }
    if let data = try? JSONEncoder().encode(records) {
      try? data.write(to: url, options: .atomic)
    }
  }

  private static func fileURL() -> URL? {
    DailySharedStore.directory(FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: appGroup
    ))?.appendingPathComponent(fileName)
  }
}

final class DailySignalVoiceBridge: NSObject {
  static let channelName = "daily/signal_voice"

  private let channel: FlutterMethodChannel
  private let audioEngine = AVAudioEngine()
  private let synthesizer = AVSpeechSynthesizer()
  private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
  private var recognitionTask: SFSpeechRecognitionTask?
  private var silenceTimer: Timer?
  private var maximumTimer: Timer?
  private var pendingResult: FlutterResult?
  private var activeRequestID: Int?
  private var latestTranscript = ""
  private var inputTapInstalled = false

  init(binaryMessenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: Self.channelName,
      binaryMessenger: binaryMessenger
    )
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterError(code: "voice_unavailable", message: DailySiriText.voiceUnavailable, details: nil))
        return
      }
      switch call.method {
      case "startListening":
        guard let arguments = call.arguments as? [String: Any],
              let requestID = arguments["requestId"] as? Int else {
          result(FlutterError(code: "invalid_request", message: "Missing voice request ID", details: nil))
          return
        }
        self.requestPermissionsAndStart(requestID: requestID, result: result)
      case "finishListening":
        self.finishListening(requestID: (call.arguments as? [String: Any])?["requestId"] as? Int, cancelled: false)
        result(nil)
      case "cancelListening", "stopListening":
        self.finishListening(requestID: (call.arguments as? [String: Any])?["requestId"] as? Int, cancelled: true)
        result(nil)
      case "runSignal":
        guard let arguments = call.arguments as? [String: Any],
              let command = arguments["command"] as? String,
              !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
          result(FlutterError(code: "empty_command", message: DailySiriText.emptyCommand, details: nil))
          return
        }
        let confirmed = arguments["confirmed"] as? Bool ?? false
        self.runSignal(command: command, confirmed: confirmed, result: result)
      case "speak":
        guard let arguments = call.arguments as? [String: Any],
              let message = arguments["message"] as? String else {
          result(FlutterError(code: "empty_response", message: DailySiriText.emptyResponse, details: nil))
          return
        }
        self.speak(message)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func requestPermissionsAndStart(requestID: Int, result: @escaping FlutterResult) {
    guard activeRequestID == nil else {
      result(FlutterError(code: "already_listening", message: DailySiriText.alreadyListening, details: nil))
      return
    }
    // Reserve ownership before either asynchronous permission request.
    activeRequestID = requestID
    pendingResult = result
    latestTranscript = ""
    SFSpeechRecognizer.requestAuthorization { [weak self] speechStatus in
      DispatchQueue.main.async {
        guard let self, self.activeRequestID == requestID else { return }
        guard speechStatus == .authorized else {
          self.complete(requestID: requestID, value: FlutterError(code: "speech_denied", message: DailySiriText.speechPermissionRequired, details: nil))
          return
        }
        self.requestMicrophonePermission { [weak self] granted in
          DispatchQueue.main.async {
            guard let self, self.activeRequestID == requestID else { return }
            guard granted else {
              self.complete(requestID: requestID, value: FlutterError(code: "microphone_denied", message: DailySiriText.microphonePermissionRequired, details: nil))
              return
            }
            self.startListening(requestID: requestID)
          }
        }
      }
    }
  }

  private func requestMicrophonePermission(_ completion: @escaping (Bool) -> Void) {
    #if os(iOS)
    if #available(iOS 17.0, *) {
      AVAudioApplication.requestRecordPermission(completionHandler: completion)
    } else {
      AVAudioSession.sharedInstance().requestRecordPermission(completion)
    }
    #else
    AVCaptureDevice.requestAccess(for: .audio, completionHandler: completion)
    #endif
  }

  private func startListening(requestID: Int) {
    guard activeRequestID == requestID else { return }
    stopAudioSession()
    synthesizer.stopSpeaking(at: .immediate)
    guard let recognizer = SFSpeechRecognizer(locale: Locale.current), recognizer.isAvailable else {
      complete(requestID: requestID, value: FlutterError(code: "recognizer_unavailable", message: DailySiriText.recognizerUnavailable, details: nil))
      return
    }

    let request = SFSpeechAudioBufferRecognitionRequest()
    request.shouldReportPartialResults = true
    request.taskHint = .dictation
    recognitionRequest = request
    latestTranscript = ""

    #if os(iOS)
    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(
        .record,
        mode: .measurement,
        options: [.duckOthers, .allowBluetooth]
      )
      try session.setActive(true, options: .notifyOthersOnDeactivation)
    } catch {
      finishListening(requestID: requestID, error: error)
      return
    }
    #endif

    let inputNode = audioEngine.inputNode
    let format = inputNode.outputFormat(forBus: 0)
    inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
      request.append(buffer)
    }
    inputTapInstalled = true

    recognitionTask = recognizer.recognitionTask(with: request) { [weak self] recognitionResult, error in
      DispatchQueue.main.async {
        guard let self, self.activeRequestID == requestID else { return }
        if let recognitionResult {
          self.latestTranscript = recognitionResult.bestTranscription.formattedString
          self.channel.invokeMethod("transcriptChanged", arguments: ["requestId": requestID, "transcript": self.latestTranscript])
          self.scheduleSilenceFinish(requestID: requestID)
          if recognitionResult.isFinal {
            self.finishListening(requestID: requestID, cancelled: false)
          }
        } else if let error {
          self.finishListening(requestID: requestID, error: error)
        }
      }
    }

    do {
      audioEngine.prepare()
      try audioEngine.start()
      channel.invokeMethod("listeningStarted", arguments: ["requestId": requestID])
      maximumTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: false) { [weak self] _ in
        self?.finishListening(requestID: requestID, cancelled: false)
      }
    } catch {
      finishListening(requestID: requestID, error: error)
    }
  }

  private func scheduleSilenceFinish(requestID: Int) {
    silenceTimer?.invalidate()
    silenceTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: false) { [weak self] _ in
      self?.finishListening(requestID: requestID, cancelled: false)
    }
  }

  private func finishListening(requestID: Int?, cancelled: Bool) {
    guard let requestID, activeRequestID == requestID else { return }
    let transcript = latestTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
    if cancelled {
      complete(requestID: requestID, value: FlutterError(code: "listening_cancelled", message: DailySiriText.listeningCancelled, details: nil))
    } else if transcript.isEmpty {
      complete(requestID: requestID, value: FlutterError(code: "no_speech", message: DailySiriText.noSpeech, details: nil))
    } else {
      complete(requestID: requestID, value: transcript)
    }
  }

  private func finishListening(requestID: Int, error: Error) {
    complete(requestID: requestID, value: FlutterError(code: "recognition_failed", message: error.localizedDescription, details: nil))
  }

  private func complete(requestID: Int, value: Any) {
    guard activeRequestID == requestID else { return }
    let result = pendingResult
    // Invalidate before cancellation can deliver an old recognition callback.
    activeRequestID = nil
    pendingResult = nil
    stopAudioSession()
    result?(value)
  }

  private func stopAudioSession() {
    silenceTimer?.invalidate()
    maximumTimer?.invalidate()
    silenceTimer = nil
    maximumTimer = nil
    if audioEngine.isRunning {
      audioEngine.stop()
    }
    if inputTapInstalled {
      audioEngine.inputNode.removeTap(onBus: 0)
      inputTapInstalled = false
    }
    recognitionRequest?.endAudio()
    recognitionTask?.cancel()
    recognitionRequest = nil
    recognitionTask = nil
    #if os(iOS)
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    #endif
  }

  private func runSignal(
    command: String,
    confirmed: Bool,
    result: @escaping FlutterResult
  ) {
    #if os(iOS)
    guard #available(iOS 17.0, *) else {
      result(FlutterError(code: "signal_unavailable", message: DailySiriText.signalUnavailable, details: nil))
      return
    }
    #else
    guard #available(macOS 14.0, *) else {
      result(FlutterError(code: "signal_unavailable", message: DailySiriText.signalUnavailable, details: nil))
      return
    }
    #endif
    Task { @MainActor in
      self.runAvailableSignal(command: command, confirmed: confirmed, result: result)
    }
  }

  @available(iOS 17.0, macOS 14.0, *)
  @MainActor
  private func runAvailableSignal(
    command: String,
    confirmed: Bool,
    result: @escaping FlutterResult
  ) {
    Task { @MainActor in
      var intent = DailySignalCommandIntent()
      intent.spokenCommand = command
      intent.isBridgeExecution = true
      intent.confirmedInApp = confirmed
      do {
        let message = try await intent.execute()
        result(["message": message, "success": true])
      } catch {
        if let confirmation = error as? DailySignalConfirmationRequired {
          result(FlutterError(code: "signal_confirmation_required", message: confirmation.message, details: nil))
          return
        }
        if let localAuthenticationError = error as? LAError {
          let cancelledCodes: Set<LAError.Code> = [
            .appCancel, .systemCancel, .userCancel, .userFallback,
          ]
          let code = cancelledCodes.contains(localAuthenticationError.code)
            ? "signal_auth_cancelled"
            : "signal_auth_failed"
          result(FlutterError(code: code, message: error.localizedDescription, details: nil))
          return
        }
        if let failure = error as? DailySignalExecutionFailed {
          result(FlutterError(code: "signal_execution_failed", message: failure.underlying.localizedDescription, details: nil))
          return
        }
        result(FlutterError(code: "signal_needs_input", message: error.localizedDescription, details: nil))
      }
    }
  }

  private func speak(_ message: String) {
    synthesizer.stopSpeaking(at: .immediate)
    let utterance = AVSpeechUtterance(string: message)
    utterance.voice = AVSpeechSynthesisVoice(language: Locale.preferredLanguages.first)
    synthesizer.speak(utterance)
  }
}

// BEGIN SIRI CALENDAR
/// Stored day keys, date arithmetic and spoken years are Gregorian, as in the
/// app: with a Buddhist, Japanese or Minguo device calendar `Calendar.current`
/// counts other years (#1495). Only dates that are shown or read aloud follow
/// the device calendar.
enum DailySiriCalendar {
  static var gregorian: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = Calendar.current.timeZone
    return calendar
  }

  /// Dates between two moments, counted as dates. Where daylight saving starts
  /// at midnight the day begins at 01:00, and counting elapsed time from there
  /// loses a day (#1496).
  static func days(from start: Date, to end: Date) -> Int {
    var utc = Calendar(identifier: .gregorian)
    utc.timeZone = TimeZone(secondsFromGMT: 0)!
    let local = gregorian
    func date(_ value: Date) -> Date {
      utc.date(from: local.dateComponents([.year, .month, .day], from: value)) ?? value
    }
    return utc.dateComponents([.day], from: date(start), to: date(end)).day ?? 0
  }

  /// [date] moved by [days], keeping its time of day. The start of a day stays
  /// the start of a day, whichever hour that is.
  static func shift(_ date: Date, days: Int) -> Date {
    let calendar = gregorian
    let shifted = calendar.date(byAdding: .day, value: days, to: date) ?? date
    return date == calendar.startOfDay(for: date) ? calendar.startOfDay(for: shifted) : shifted
  }
}
// END SIRI CALENDAR

struct DailySpokenTemporalValues: Sendable {
  let startAt: Date
  let endAt: Date?
  let allDay: Bool?
}

enum DailySpokenTemporalParser {
  private enum ExplicitDate {
    case absent
    case invalid
    case valid(start: Date, end: Date?)
  }

  /// True when the command names a calendar date that does not exist
  /// (for example 2월 30일 or 13월 1일), so callers can ask for a new date
  /// instead of falling back to another source.
  static func containsInvalidExplicitDate(_ value: String?, now: Date = Date()) -> Bool {
    guard let value else { return false }
    if case .invalid = explicitDateRange(in: value, now: now, calendar: DailySiriCalendar.gregorian) {
      return true
    }
    return false
  }

  static func parse(_ spoken: String?, now: Date = Date()) -> DailySpokenTemporalValues? {
    guard let spoken else { return nil }
    // A length ("2시간", "30분 동안") is not a clock time: take it out before
    // reading clock times, so "3시부터 2시간" cannot end at 2 o'clock.
    let duration = spokenDuration(in: spoken)
    let value = duration?.remainder ?? spoken
    let calendar = DailySiriCalendar.gregorian
    let explicitRange: (start: Date, end: Date?)?
    switch explicitDateRange(in: value, now: now, calendar: calendar) {
    case .absent: explicitRange = nil
    case .invalid: return nil
    case let .valid(start, end): explicitRange = (start, end)
    }
    let baseDate: Date
    if let start = explicitRange?.start {
      baseDate = start
    } else {
      let dayOffset: Int
      if value.contains("모레") {
        dayOffset = 2
      } else if value.contains("내일") {
        dayOffset = 1
      } else if value.contains("오늘") {
        dayOffset = 0
      } else {
        return nil
      }
      baseDate = calendar.date(
        byAdding: .day,
        value: dayOffset,
        to: calendar.startOfDay(for: now)
      )!
    }
    let hasClockTime = firstMatch(
      #"(?:오전|오후)\s*\d{1,2}|\d{1,2}\s*시(?!간)|\d{1,2}:\d{2}|"# + namedTimePattern, in: value
    ) != nil
    if (value.contains("종일") || explicitRange?.end != nil) && !hasClockTime {
      return DailySpokenTemporalValues(
        startAt: calendar.startOfDay(for: baseDate),
        endAt: explicitRange?.end ?? calendar.date(byAdding: .day, value: 1, to: baseDate),
        allDay: true
      )
    }
    // The hour's own word is optional in a range ("3~5시"), so a number that
    // belongs to a date ("3시부터 1월 2일") must not be read as an hour. A clock
    // time may be followed by such a letter ("6시 30분 일정").
    let hour = #"(\d{1,2})(?:\s*시(?!간)"# + minutePattern
      + #"(?!\d|:)|:(\d{2})(?!\d|:)|(?!\d|:|\s*[년월일]))"#
    let time = "(?:(?:" + periodPattern + #"\s*)?"# + hour + "|" + namedTimePattern + ")"
    if let match = firstMatch(time + #"\s*(?:~|〜|–|—|-|부터)\s*"# + time, in: value),
       let startTime = spokenTime(1, match: match, source: value),
       let endTime = spokenTime(7, match: match, source: value),
       let start = date(on: baseDate, time: startTime, calendar: calendar),
       let end = endDate(endTime, on: baseDate, after: start, calendar: calendar) {
      return DailySpokenTemporalValues(startAt: start, endAt: end, allDay: false)
    }

    let singleHour = #"(\d{1,2})(?:\s*시(?!간)"# + minutePattern + #"|:(\d{2}))"#
    let singlePattern = "(?:(?:" + periodPattern + #"\s*)?"# + singleHour + "|" + namedTimePattern + ")"
    if let match = firstMatch(singlePattern, in: value),
       let time = spokenTime(1, match: match, source: value),
       let start = date(on: baseDate, time: time, calendar: calendar) {
      return DailySpokenTemporalValues(
        startAt: start,
        endAt: duration.map { start.addingTimeInterval($0.seconds) },
        allDay: false
      )
    }

    guard value.contains("종일") || explicitRange?.end != nil else { return nil }
    return DailySpokenTemporalValues(
      startAt: calendar.startOfDay(for: baseDate),
      endAt: explicitRange?.end ?? calendar.date(byAdding: .day, value: 1, to: baseDate),
      allDay: true
    )
  }

  /// "N시간", "N시간 M분", "N시간 반" or "N분 동안/간" as a length, with the command text
  /// left after removing it. "3시 30분 동안" keeps 30분 as part of the clock time.
  /// A length followed by 전/후/뒤 ("2시간 전에 알림") is an offset, not the
  /// event's length: it is skipped, and also removed so it is not read as 2시.
  private static func spokenDuration(in value: String) -> (seconds: TimeInterval, remainder: String)? {
    let pattern = #"(\d{1,2})\s*시간(?:\s*(\d{1,2})\s*분|\s*(반)(?=\s|$|동안|간))?(?:\s*(?:동안|간))?|(?<!시)(?<!시\s)(?<!\d)(\d{1,3})\s*분\s*(?:동안|간)"#
    guard let expression = try? NSRegularExpression(pattern: pattern) else { return nil }
    var seconds: TimeInterval?
    var removed: [Range<String.Index>] = []
    for match in expression.matches(in: value, range: NSRange(value.startIndex..., in: value)) {
      guard let range = Range(match.range, in: value) else { continue }
      let after = value[range.upperBound...].drop { $0 == " " }
      if after.hasPrefix("전") || after.hasPrefix("후") || after.hasPrefix("뒤") {
        removed.append(range)
        continue
      }
      guard seconds == nil else { continue }
      let hours = group(1, match: match, source: value).flatMap(Int.init) ?? 0
      let minutes = group(3, match: match, source: value) != nil ? 30
        : (group(2, match: match, source: value) ?? group(4, match: match, source: value))
          .flatMap(Int.init) ?? 0
      guard hours * 60 + minutes > 0 else { continue }
      seconds = TimeInterval(hours * 3600 + minutes * 60)
      removed.append(range)
    }
    guard let seconds else { return nil }
    var remainder = value
    for range in removed.reversed() {
      remainder.replaceSubrange(range, with: " ")
    }
    return (seconds, remainder)
  }

  /// A month and day said without a year. A date that passed a few days ago is
  /// this year's; one more than three months back means the coming one, so
  /// "1월 3일" in December is next January.
  private static func assumedYear(month: Int, day: Int, now: Date, calendar: Calendar) -> Int {
    let year = calendar.component(.year, from: now)
    guard let thisYear = calendar.date(from: DateComponents(year: year, month: month, day: day)),
          let oldest = calendar.date(byAdding: .month, value: -3, to: calendar.startOfDay(for: now)) else {
      return year
    }
    return thisYear < oldest ? year + 1 : year
  }

  private static func explicitDateRange(
    in value: String,
    now: Date,
    calendar: Calendar
  ) -> ExplicitDate {
    let pattern = #"(?:(\d{2,4})년\s*)?(\d{1,2})월\s*(\d{1,2})일(?:\s*(?:부터|~|〜|–|—|-)\s*(?:(\d{2,4})년\s*)?(?:(\d{1,2})월\s*)?(\d{1,2})일)?"#
    guard let match = firstMatch(pattern, in: value),
          let startMonth = group(2, match: match, source: value).flatMap(Int.init),
          let startDay = group(3, match: match, source: value).flatMap(Int.init) else {
      return .absent
    }
    let startYear = normalizedYear(group(1, match: match, source: value).flatMap(Int.init))
      ?? assumedYear(month: startMonth, day: startDay, now: now, calendar: calendar)
    guard let start = exactDate(year: startYear, month: startMonth, day: startDay, calendar: calendar) else {
      return .invalid
    }
    guard let endDay = group(6, match: match, source: value).flatMap(Int.init) else {
      return .valid(start: start, end: nil)
    }
    let spokenEndYear = normalizedYear(group(4, match: match, source: value).flatMap(Int.init))
    let spokenEndMonth = group(5, match: match, source: value).flatMap(Int.init)
    var endYear = spokenEndYear ?? startYear
    var endMonth = spokenEndMonth ?? startMonth
    // An end without a year or month that would come before the start is in the
    // next month ("1월 30일부터 2일") or year ("12월 30일부터 1월 2일").
    if spokenEndMonth == nil, endDay < startDay { endMonth += 1 }
    if endMonth == 13, spokenEndMonth == nil {
      endMonth = 1
      if spokenEndYear == nil { endYear += 1 }
    }
    if spokenEndYear == nil, let month = spokenEndMonth, (month, endDay) < (startMonth, startDay) {
      endYear += 1
    }
    guard let inclusiveEnd = exactDate(year: endYear, month: endMonth, day: endDay, calendar: calendar) else {
      return .invalid
    }
    guard inclusiveEnd >= start else {
      return .valid(start: start, end: nil)
    }
    return .valid(
      start: start,
      end: calendar.date(byAdding: .day, value: 1, to: inclusiveEnd)
    )
  }

  /// Calendar.date(from:) rolls 2월 30일 into March, so reject any date whose
  /// components change after construction.
  private static func exactDate(year: Int, month: Int, day: Int, calendar: Calendar) -> Date? {
    guard let date = calendar.date(from: DateComponents(
      timeZone: .current,
      year: year,
      month: month,
      day: day
    )) else { return nil }
    let resolved = calendar.dateComponents([.year, .month, .day], from: date)
    guard resolved.year == year, resolved.month == month, resolved.day == day else {
      return nil
    }
    return calendar.startOfDay(for: date)
  }

  private static func normalizedYear(_ value: Int?) -> Int? {
    guard let value else { return nil }
    return value < 100 ? 2000 + value : value
  }

  private static func firstMatch(
    _ pattern: String,
    in value: String
  ) -> NSTextCheckingResult? {
    guard let expression = try? NSRegularExpression(pattern: pattern) else {
      return nil
    }
    return expression.firstMatch(
      in: value,
      range: NSRange(value.startIndex..., in: value)
    )
  }

  private static func group(
    _ index: Int,
    match: NSTextCheckingResult,
    source: String
  ) -> String? {
    let range = match.range(at: index)
    guard range.location != NSNotFound,
          let swiftRange = Range(range, in: source) else {
      return nil
    }
    return String(source[swiftRange])
  }

  // Clock times follow the rules of the app's own sentence parser
  // (rule_based_schedule_parser.dart). Groups of one time: 1 period, 2 hour,
  // 3 minute, 4 half, 5 minute after a colon, 6 noon or midnight.
  private static let periodPattern = "(오전|오후|새벽|아침|점심|낮|저녁|밤)"
  /// "반" (half past) only as its own word, not the start of "반상회".
  private static let minutePattern = #"(?:\s*(\d{1,2})\s*분|\s*(반)(?=\s|$|에|부터|까지|[,，~〜–—-]))?"#
  private static let namedTimePattern =
    #"(?:(?<![가-힣])|(?<=오늘|내일|모레|\d일))(정오|자정)(?=\s|$|에|부터|까지|[,，~〜–—-])"#

  private struct SpokenTime {
    let period: String?
    let hour: Int
    let minute: Int
  }

  private static func spokenTime(
    _ first: Int, match: NSTextCheckingResult, source: String
  ) -> SpokenTime? {
    if let name = group(first + 5, match: match, source: source) {
      return SpokenTime(period: name == "정오" ? "오후" : "밤", hour: 12, minute: 0)
    }
    guard let hour = group(first + 1, match: match, source: source).flatMap(Int.init) else { return nil }
    let minute = (group(first + 2, match: match, source: source) ?? group(first + 4, match: match, source: source))
      .flatMap(Int.init)
    let half = group(first + 3, match: match, source: source) != nil
    return SpokenTime(
      period: group(first, match: match, source: source), hour: hour, minute: minute ?? (half ? 30 : 0)
    )
  }

  /// The end of a range, always after [start]. Without its own 오전/오후 it is
  /// the first such hour after the start: "오전 9시부터 6시" ends at 18:00 and
  /// "오후 11시부터 1시" at 01:00 the next day.
  private static func endDate(
    _ time: SpokenTime, on baseDate: Date, after start: Date, calendar: Calendar
  ) -> Date? {
    let hours = time.period == nil && (1...12).contains(time.hour)
      ? [time.hour % 12, time.hour % 12 + 12] : [time.hour]
    for offset in 0...2 {
      guard let day = calendar.date(byAdding: .day, value: offset, to: baseDate) else { return nil }
      for hour in hours {
        guard let end = date(
          on: day, time: SpokenTime(period: time.period, hour: hour, minute: time.minute), calendar: calendar
        ) else { return nil }
        if end > start { return end }
      }
    }
    return nil
  }

  private static func date(on baseDate: Date, time: SpokenTime, calendar: Calendar) -> Date? {
    var hour = time.hour
    guard (0...23).contains(hour), (0...59).contains(time.minute) else { return nil }
    var day = baseDate
    switch time.period {
    case "오전", "새벽", "아침":
      guard hour <= 12 || time.period != "오전" else { return nil }
      if hour == 12 { hour = 0 }
    case "오후", "저녁":
      guard hour <= 12 || time.period != "오후" else { return nil }
      if hour < 12 { hour += 12 }
    case "낮", "점심":
      // "점심 11시 반" is before noon.
      if hour < 7 { hour += 12 }
    case "밤":
      if hour == 12 || hour < 6 {
        // "밤 12시" is midnight at the end of that day, not noon.
        hour %= 12
        guard let next = calendar.date(byAdding: .day, value: 1, to: baseDate) else { return nil }
        day = next
      } else if hour < 12 {
        hour += 12
      }
    default:
      break
    }
    return calendar.date(bySettingHour: hour, minute: time.minute, second: 0, of: day)
  }
}

enum DailySiriLanguage: Equatable, Sendable {
  case korean
  case english
  case japanese
  case traditionalChinese

  static var system: DailySiriLanguage {
    resolve(Locale.preferredLanguages.first)
  }

  static func resolve(_ identifier: String?) -> DailySiriLanguage {
    guard let identifier else { return .english }
    let normalized = identifier.replacingOccurrences(of: "_", with: "-").lowercased()
    if normalized.hasPrefix("ko") { return .korean }
    if normalized.hasPrefix("ja") { return .japanese }
    if normalized.hasPrefix("zh-hant") || normalized.hasPrefix("zh-tw") ||
        normalized.hasPrefix("zh-hk") || normalized.hasPrefix("zh-mo") {
      return .traditionalChinese
    }
    return .english
  }

  var locale: Locale {
    switch self {
    case .korean: Locale(identifier: "ko_KR")
    case .english: Locale(identifier: "en_US")
    case .japanese: Locale(identifier: "ja_JP")
    case .traditionalChinese: Locale(identifier: "zh_Hant_TW")
    }
  }
}

private struct DailySiriCategory: Sendable {
  let id: String
  let label: String
  let colorValue: Int64
  var locked = false
}

private enum DailySiriPreferences {
  static var uses24HourTime: Bool {
    let defaults = UserDefaults.standard
    let key = "flutter.use24HourTime"
    return defaults.object(forKey: key) == nil ? true : defaults.bool(forKey: key)
  }

  static var categories: [DailySiriCategory] {
    let fallback = [
      DailySiriCategory(id: "basic", label: "기본", colorValue: 0xff2563eb),
      DailySiriCategory(id: "holiday", label: "공휴일", colorValue: 0xffef4444),
    ]
    guard let raw = UserDefaults.standard.string(forKey: "flutter.eventCategories"),
          let data = raw.data(using: .utf8),
          let values = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
      return fallback
    }
    let decoded = values.compactMap { value -> DailySiriCategory? in
      guard let id = value["id"] as? String, !id.isEmpty else { return nil }
      let label = (value["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
      let color = (value["colorValue"] as? NSNumber)?.int64Value ?? 0xff2563eb
      return DailySiriCategory(id: id, label: label?.isEmpty == false ? label! : id, colorValue: color,
                               locked: value["locked"] as? Bool ?? false)
    }
    return decoded.isEmpty ? fallback : decoded
  }

  /// The holiday category is locked to holidays, so no event is put into it.
  static var usableCategories: [DailySiriCategory] {
    categories.filter { $0.id != "holiday" }
  }

  static func category(matching value: String) -> DailySiriCategory? {
    let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
      .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    let aliases: [String: Set<String>] = [
      "basic": ["basic", "기본", "default", "標準", "基本"],
    ]
    return usableCategories.first { category in
      let candidates = [category.id, category.label] + Array(aliases[category.id] ?? [])
      return candidates.contains {
        $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current) == normalized
      }
    }
  }
}

private enum DailySiriText {
  private static var language: DailySiriLanguage { .system }

  private static func localized(_ ko: String, _ en: String, _ ja: String, _ zh: String) -> String {
    switch language {
    case .korean: ko
    case .english: en
    case .japanese: ja
    case .traditionalChinese: zh
    }
  }

  static func recurrenceScope(title: String, start: Date, entireSeries: Bool) -> String {
    let scope = entireSeries
      ? localized("전체 반복", "entire series", "繰り返し全体", "整個重複行程")
      : localized("이 회차만", "this occurrence only", "この回のみ", "僅這一次")
    return "\(title) · \(start.formatted(date: .abbreviated, time: .shortened)) · \(scope)"
  }

  static var voiceUnavailable: String { localized(
    "음성 서비스를 시작할 수 없습니다.", "Voice service could not be started.",
    "音声サービスを開始できません。", "無法啟動語音服務。"
  ) }
  static var emptyCommand: String { localized(
    "인식된 음성이 없습니다.", "No speech was recognized.",
    "音声を認識できませんでした。", "未辨識到語音。"
  ) }
  static var emptyResponse: String { localized(
    "읽을 응답이 없습니다.", "There is no response to read.",
    "読み上げる応答がありません。", "沒有可朗讀的回覆。"
  ) }
  static var alreadyListening: String { localized(
    "이미 음성을 듣고 있습니다.", "Daily is already listening.",
    "すでに音声を聞き取っています。", "Daily 已在聆聽。"
  ) }
  static var speechPermissionRequired: String { localized(
    "음성 인식 권한이 필요합니다.", "Speech recognition permission is required.",
    "音声認識の権限が必要です。", "需要語音辨識權限。"
  ) }
  static var microphonePermissionRequired: String { localized(
    "마이크 권한이 필요합니다.", "Microphone permission is required.",
    "マイクの権限が必要です。", "需要麥克風權限。"
  ) }
  static var recognizerUnavailable: String { localized(
    "현재 언어의 음성 인식을 사용할 수 없습니다.", "Speech recognition is unavailable for the current language.",
    "現在の言語では音声認識を利用できません。", "目前語言無法使用語音辨識。"
  ) }
  static var listeningCancelled: String { localized(
    "음성 듣기를 취소했습니다.", "Listening was cancelled.",
    "音声入力をキャンセルしました。", "已取消語音聆聽。"
  ) }
  static var noSpeech: String { localized(
    "음성을 인식하지 못했습니다. 다시 말씀해 주세요.", "I couldn't recognize the speech. Please try again.",
    "音声を認識できませんでした。もう一度お話しください。", "無法辨識語音，請再說一次。"
  ) }
  static var signalUnavailable: String { localized(
    "이 운영체제 버전에서는 Daily Signal을 사용할 수 없습니다.", "Daily Signal is unavailable on this operating system version.",
    "このOSバージョンではDaily Signalを利用できません。", "此作業系統版本無法使用 Daily Signal。"
  ) }

  static var databaseUnavailable: String {
    return switch language {
    case .korean: "Daily 캘린더 데이터를 사용할 수 없습니다. Daily를 한 번 연 후 다시 시도해 주세요."
    case .english: "Daily calendar data is unavailable. Open Daily once and try again."
    case .japanese: "Dailyのカレンダーデータを利用できません。Dailyを一度開いてから、もう一度お試しください。"
    case .traditionalChinese: "無法使用 Daily 行事曆資料。請先開啟一次 Daily，然後再試一次。"
    }
  }

  static var lmsOriginalReadOnly: String { localized(
    "학교에서 받은 일정은 Siri에서 변경하거나 삭제할 수 없습니다. 개인 메모·분류·알림은 Daily에서 수정해 주세요.",
    "School events cannot be changed or deleted with Siri. Edit personal notes, categories and reminders in Daily.",
    "大学から取得した予定はSiriで変更・削除できません。個人のメモ・分類・通知はDailyで編集してください。",
    "無法透過 Siri 變更或刪除學校行程。請在 Daily 編輯個人備註、分類及提醒。"
  ) }

  static var updateRequired: String { localized(
    "새 버전이 나왔습니다. 업데이트하기 전까지 Siri에서 일정을 추가·변경·삭제할 수 없습니다. 일정 조회는 계속 사용할 수 있습니다.",
    "A new version is available. Until you update, Siri cannot add, change or delete events. You can still look up events.",
    "新しいバージョンがあります。アップデートするまでSiriで予定の追加・変更・削除はできません。予定の確認は引き続き利用できます。",
    "已有新版本。更新前無法透過 Siri 新增、變更或刪除行程，但仍可查詢行程。"
  ) }

  static var lmsReadCompleted: String { localized(
    "학교 일정 조회 완료",
    "School event lookup completed",
    "大学の予定を取得しました",
    "已完成查詢學校行程"
  ) }

  static var eventNotFound: String {
    switch language {
    case .korean: "Daily에서 일치하는 일정을 찾지 못했습니다."
    case .english: "I couldn't find a matching event in Daily."
    case .japanese: "Dailyで一致する予定が見つかりませんでした。"
    case .traditionalChinese: "在 Daily 中找不到符合的行程。"
    }
  }

  static var invalidReminder: String { localized(
    "알림은 0분 전부터 2,147,483,647분 전까지로 정할 수 있어요. 저장하지 않았어요.",
    "Set the reminder from 0 to 2,147,483,647 minutes before. Nothing was saved.",
    "通知は0分前から2,147,483,647分前までで指定できます。保存していません。",
    "提醒可設定為 0 到 2,147,483,647 分鐘前。尚未儲存。"
  ) }

  static var occurrenceRequired: String { localized(
    "반복 일정입니다. 바꿀 회차를 선택하거나 범위를 '전체 반복'으로 지정해 주세요.",
    "This event repeats. Choose the occurrence to change, or set the scope to the entire series.",
    "繰り返しの予定です。変更する回を選ぶか、範囲を「繰り返し全体」にしてください。",
    "這是重複行程。請選擇要變更的那一次，或將範圍設為整個重複行程。"
  ) }

  static var ambiguousEvent: String {
    switch language {
    case .korean: "일치하는 일정이 여러 개 있습니다. 더 구체적인 제목을 사용해 주세요."
    case .english: "There is more than one matching event. Please use a more specific title."
    case .japanese: "一致する予定が複数あります。より具体的なタイトルを指定してください。"
    case .traditionalChinese: "有多個符合的行程。請使用更明確的標題。"
    }
  }

  static var invalidTime: String {
    switch language {
    case .korean: "종료 시각은 시작 시각보다 이후여야 합니다."
    case .english: "The end time must be later than the start time."
    case .japanese: "終了時刻は開始時刻より後に設定してください。"
    case .traditionalChinese: "結束時間必須晚於開始時間。"
    }
  }

  static var commandRequest: String {
    switch language {
    case .korean: "Daily에서 실행할 작업을 말해 주세요."
    case .english: "Tell me what you want to do in Daily."
    case .japanese: "Dailyで実行する操作を話してください。"
    case .traditionalChinese: "請說出要在 Daily 中執行的操作。"
    }
  }

  static var commandConfirmation: String {
    switch language {
    case .korean: "이 명령을 실행할까요?"
    case .english: "Would you like to run this command?"
    case .japanese: "このコマンドを実行しますか？"
    case .traditionalChinese: "要執行這個指令嗎？"
    }
  }

  static var supportedActionRequest: String {
    switch language {
    case .korean: "어제 일정, 오늘 일정, 내일 일정, 지정 날짜 일정, 다음 일정, 일정 검색, D-day, 일정 추가, 일정 수정, 일정 삭제 중 하나를 말해 주세요."
    case .english: "Ask for yesterday's, today's, or tomorrow's events, events on a date, the next event, search, D-day, add, update, or delete."
    case .japanese: "昨日、今日、明日の予定、指定日の予定、次の予定、予定の検索、D-day、追加、変更、削除のいずれかを話してください。"
    case .traditionalChinese: "請說出昨天、今天、明天、指定日期行程、下一個行程、搜尋、D-day、新增、修改或刪除。"
    }
  }

  static var dateRequest: String {
    switch language {
    case .korean: "어느 날짜의 일정을 확인할까요?"
    case .english: "Which date would you like to check?"
    case .japanese: "どの日付の予定を確認しますか？"
    case .traditionalChinese: "要查看哪一天的行程？"
    }
  }

  static var searchRequest: String {
    switch language {
    case .korean: "검색할 일정 제목이나 장소를 말해 주세요."
    case .english: "Tell me the event title or location to search for."
    case .japanese: "検索する予定のタイトルまたは場所を話してください。"
    case .traditionalChinese: "請說出要搜尋的行程標題或地點。"
    }
  }

  static var addTitleRequest: String {
    switch language {
    case .korean: "추가할 일정 제목을 말해 주세요."
    case .english: "What is the title of the event?"
    case .japanese: "追加する予定のタイトルを話してください。"
    case .traditionalChinese: "請說出要新增的行程標題。"
    }
  }

  static var startRequest: String {
    switch language {
    case .korean: "일정 시작 날짜와 시간을 말해 주세요."
    case .english: "Tell me the event's start date and time."
    case .japanese: "予定の開始日時を話してください。"
    case .traditionalChinese: "請說出行程的開始日期與時間。"
    }
  }

  static var invalidDateRequest: String {
    switch language {
    case .korean: "말씀하신 날짜가 달력에 없어요. 일정 시작 날짜와 시간을 다시 말해 주세요."
    case .english: "That date doesn't exist. Tell me the event's start date and time again."
    case .japanese: "その日付は存在しません。予定の開始日時をもう一度話してください。"
    case .traditionalChinese: "這個日期不存在。請重新說出行程的開始日期與時間。"
    }
  }

  static var endRequest: String {
    switch language {
    case .korean: "일정 종료 날짜와 시간을 말해 주세요."
    case .english: "Tell me the event's end date and time."
    case .japanese: "予定の終了日時を話してください。"
    case .traditionalChinese: "請說出行程的結束日期與時間。"
    }
  }

  static var allDayRequest: String {
    switch language {
    case .korean: "이 일정은 종일 일정인가요?"
    case .english: "Is this an all-day event?"
    case .japanese: "この予定は終日ですか？"
    case .traditionalChinese: "這是全天行程嗎？"
    }
  }

  static var categoryRequest: String {
    let labels = DailySiriPreferences.usableCategories.map(\.label).joined(separator: listSeparator)
    return switch language {
    case .korean: "일정 분류를 말해 주세요. 사용할 수 있는 분류는 \(labels)입니다."
    case .english: "Tell me the event category. Available categories are \(labels)."
    case .japanese: "予定の分類を話してください。利用できる分類は\(labels)です。"
    case .traditionalChinese: "請說出行程分類。可用分類為\(labels)。"
    }
  }

  static var updateTargetRequest: String {
    switch language {
    case .korean: "수정할 일정을 선택해 주세요."
    case .english: "Choose the event you want to update."
    case .japanese: "変更する予定を選択してください。"
    case .traditionalChinese: "請選擇要修改的行程。"
    }
  }

  static var updateValueRequest: String {
    switch language {
    case .korean: "일정의 새 제목이나 변경할 시간을 말해 주세요."
    case .english: "Tell me the new title or time for the event."
    case .japanese: "予定の新しいタイトルまたは変更する時刻を話してください。"
    case .traditionalChinese: "請說出行程的新標題或要變更的時間。"
    }
  }

  static var deleteTargetRequest: String {
    switch language {
    case .korean: "삭제할 일정을 선택해 주세요."
    case .english: "Choose the event you want to delete."
    case .japanese: "削除する予定を選択してください。"
    case .traditionalChinese: "請選擇要刪除的行程。"
    }
  }

  static var updateAuthentication: String {
    switch language {
    case .korean: "Daily 일정 수정을 승인해 주세요."
    case .english: "Authenticate to update the Daily event."
    case .japanese: "Dailyの予定を変更するために認証してください。"
    case .traditionalChinese: "請驗證以修改 Daily 行程。"
    }
  }

  static var deleteAuthentication: String {
    switch language {
    case .korean: "Daily 일정 삭제를 승인해 주세요."
    case .english: "Authenticate to delete the Daily event."
    case .japanese: "Dailyの予定を削除するために認証してください。"
    case .traditionalChinese: "請驗證以刪除 Daily 行程。"
    }
  }

  static func todayLabel() -> String {
    switch language {
    case .korean: "오늘"
    case .english: "today"
    case .japanese: "今日"
    case .traditionalChinese: "今天"
    }
  }

  static func yesterdayLabel() -> String {
    switch language {
    case .korean: "어제"
    case .english: "yesterday"
    case .japanese: "昨日"
    case .traditionalChinese: "昨天"
    }
  }

  static func tomorrowLabel() -> String {
    switch language {
    case .korean: "내일"
    case .english: "tomorrow"
    case .japanese: "明日"
    case .traditionalChinese: "明天"
    }
  }

  static func date(_ date: Date, includeTime: Bool) -> String {
    let formatter = DateFormatter()
    formatter.locale = language.locale
    formatter.calendar = .current
    formatter.timeZone = .current
    formatter.dateStyle = .medium
    formatter.timeStyle = includeTime ? .short : .none
    return formatter.string(from: date)
  }

  /// Says the saved date and time too: Siri does not ask before adding, so
  /// this is where a misheard time can be noticed.
  static func added(_ event: DailySiriEvent) -> String {
    let value = spokenDetailedEvent(event)
    return switch language {
    case .korean: "Daily에 \(value) 일정을 추가했습니다."
    case .english: "Added \(value) to Daily."
    case .japanese: "Dailyに\(value)の予定を追加しました。"
    case .traditionalChinese: "已將\(value)新增至 Daily。"
    }
  }

  static func updated(_ title: String) -> String {
    switch language {
    case .korean: "Daily에서 \(title) 일정을 수정했습니다."
    case .english: "Updated \(title) in Daily."
    case .japanese: "Dailyで\(title)の予定を変更しました。"
    case .traditionalChinese: "已在 Daily 中修改「\(title)」。"
    }
  }

  /// The event with its date, so that one of several with the same name can be
  /// told apart before it is deleted.
  static func deleteTarget(title: String, start: Date, allDay: Bool) -> String {
    "\(title) · \(date(start, includeTime: !allDay))"
  }

  static func deleteConfirmation(_ title: String) -> String {
    switch language {
    case .korean: "\(title) 일정을 삭제할까요?"
    case .english: "Do you want to delete \(title)?"
    case .japanese: "\(title)の予定を削除しますか？"
    case .traditionalChinese: "要刪除「\(title)」嗎？"
    }
  }

  static func deleted(_ title: String) -> String {
    switch language {
    case .korean: "Daily에서 \(title) 일정을 삭제했습니다."
    case .english: "Deleted \(title) from Daily."
    case .japanese: "Dailyから\(title)の予定を削除しました。"
    case .traditionalChinese: "已從 Daily 刪除「\(title)」。"
    }
  }

  static func nextEvent(_ event: DailySiriEvent?) -> String {
    guard let event else {
      switch language {
      case .korean: return "예정된 다음 일정이 없습니다."
      case .english: return "There are no upcoming events in Daily."
      case .japanese: return "Dailyに今後の予定はありません。"
      case .traditionalChinese: return "Daily 中沒有接下來的行程。"
      }
    }
    let value = spokenDetailedEvent(event)
    switch language {
    case .korean: return "다음 일정은 \(value)입니다."
    case .english: return "Your next event is \(value)."
    case .japanese: return "次の予定は\(value)です。"
    case .traditionalChinese: return "下一個行程是\(value)。"
    }
  }

  static var noSearchResults: String {
    switch language {
    case .korean: "일치하는 일정을 찾지 못했습니다."
    case .english: "No matching events were found in Daily."
    case .japanese: "Dailyで一致する予定が見つかりませんでした。"
    case .traditionalChinese: "在 Daily 中找不到符合的行程。"
    }
  }

  static var noDdayEvents: String {
    switch language {
    case .korean: "등록된 D-day 일정이 없습니다."
    case .english: "There are no D-day events in Daily."
    case .japanese: "Dailyに登録されたD-dayの予定はありません。"
    case .traditionalChinese: "Daily 中沒有已登錄的 D-day 行程。"
    }
  }

  static func holidayTitle(_ title: String) -> String {
    title
      .components(separatedBy: " · ")
      .map(holidayPart)
      .joined(separator: " · ")
  }

  static func holidayMatches(_ title: String, query: String) -> Bool {
    let normalizedQuery = query.folding(
      options: [.caseInsensitive, .diacriticInsensitive],
      locale: language.locale
    )
    let categoryAliases = ["공휴일", "holiday", "holidays", "祝日", "國定假日"]
    if categoryAliases.contains(where: {
      $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: language.locale)
        .contains(normalizedQuery)
    }) {
      return true
    }
    return title.components(separatedBy: " · ").contains { part in
      holidayTranslations(part).contains { candidate in
        candidate.folding(
          options: [.caseInsensitive, .diacriticInsensitive],
          locale: language.locale
        ).contains(normalizedQuery)
      }
    }
  }

  private static func holidayPart(_ value: String) -> String {
    let translations = holidayTranslations(value)
    switch language {
    case .korean: return translations[0]
    case .english: return translations[1]
    case .japanese: return translations[2]
    case .traditionalChinese: return translations[3]
    }
  }

  private static func holidayTranslations(_ value: String) -> [String] {
    switch value {
    case "신정": ["신정", "New Year's Day", "元日", "元旦"]
    case "삼일절": ["삼일절", "March 1st Movement Day", "三一節", "三一節"]
    case "노동절": ["노동절", "Labor Day", "労働節", "勞動節"]
    case "어린이날": ["어린이날", "Children's Day", "こどもの日", "兒童節"]
    case "현충일": ["현충일", "Memorial Day", "顕忠日", "顯忠日"]
    case "제헌절": ["제헌절", "Constitution Day", "制憲節", "制憲節"]
    case "광복절": ["광복절", "Liberation Day", "光復節", "光復節"]
    case "개천절": ["개천절", "National Foundation Day", "開天節", "開天節"]
    case "한글날": ["한글날", "Hangeul Day", "ハングルの日", "韓文日"]
    // Index 4 keeps the former name searchable; holidayPart reads only 0...3.
    case "성탄절": ["성탄절", "Christmas Day", "クリスマス", "聖誕節", "기독탄신일"]
    case "설날 연휴": ["설날 연휴", "Seollal Holiday", "旧正月連休", "春節連假"]
    case "설날": ["설날", "Seollal", "旧正月", "春節"]
    case "부처님 오신 날": ["부처님 오신 날", "Buddha's Birthday", "釈迦誕生日", "佛誕日"]
    case "추석 연휴": ["추석 연휴", "Chuseok Holiday", "秋夕連休", "秋夕連假"]
    case "추석": ["추석", "Chuseok", "秋夕", "秋夕"]
    case "대체공휴일": ["대체공휴일", "Substitute Holiday", "振替休日", "補假"]
    default: [value, value, value, value]
    }
  }

  static func noEvents(_ label: String) -> String {
    switch language {
    case .korean: "\(label) Daily 일정이 없습니다."
    case .english: "There are no events in Daily for \(label)."
    case .japanese: "\(label)のDailyの予定はありません。"
    case .traditionalChinese: "Daily 在\(label)沒有行程。"
    }
  }

  static func scheduleSummary(
    for date: Date,
    events: [DailySiriEvent]
  ) -> String {
    let holidays = events.filter(\.isHoliday)
    let schedules = events.filter { !$0.isHoliday }
    var lines = [scheduleIntroduction(date)]

    if !holidays.isEmpty {
      let titles = holidays.map(\.title).joined(separator: listSeparator)
      switch language {
      case .korean:
        let subject = Calendar.current.isDateInToday(date) ? "오늘은" : "이날은"
        lines.append("\(subject) 공휴일로 \(titles)입니다.")
      case .english: lines.append("The public holiday is \(titles).")
      case .japanese: lines.append("この日の祝日は\(titles)です。")
      case .traditionalChinese: lines.append("這天的國定假日是\(titles)。")
      }
    }

    if schedules.isEmpty {
      switch language {
      case .korean: lines.append("등록된 일정은 없습니다.")
      case .english: lines.append("There are no other events.")
      case .japanese: lines.append("ほかに登録された予定はありません。")
      case .traditionalChinese: lines.append("沒有其他已登錄的行程。")
      }
    } else {
      for (index, event) in schedules.enumerated() {
        lines.append(spokenScheduleLine(
          event,
          followsHoliday: !holidays.isEmpty && index == 0
        ))
      }
    }
    // Siri can visually collapse a single newline. A blank separator preserves
    // one clearly separated block per event while keeping every event isolated.
    return lines.joined(separator: "\n\n")
  }

  private static func scheduleIntroduction(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = language.locale
    formatter.calendar = .current
    formatter.timeZone = .current
    switch language {
    case .korean:
      formatter.dateFormat = "yyyy년 M월 d일 EEEE"
      let descriptor = Calendar.current.isDateInToday(date)
        ? "오늘 일정"
        : Calendar.current.isDateInTomorrow(date) ? "내일 일정" : "일정"
      return "\(formatter.string(from: date)) \(descriptor)입니다."
    case .english:
      formatter.dateFormat = "EEEE, MMMM d, yyyy"
      return "Here is your schedule for \(formatter.string(from: date))."
    case .japanese:
      formatter.dateFormat = "yyyy年M月d日EEEE"
      return "\(formatter.string(from: date))の予定です。"
    case .traditionalChinese:
      formatter.dateFormat = "yyyy年M月d日 EEEE"
      return "以下是\(formatter.string(from: date))的行程。"
    }
  }

  private static func spokenScheduleLine(
    _ event: DailySiriEvent,
    followsHoliday: Bool
  ) -> String {
    if event.allDay {
      let calendar = Calendar.current
      let inclusiveEnd = calendar.date(byAdding: .day, value: -1, to: event.endAt) ?? event.endAt
      let sameDay = calendar.isDate(event.startAt, inSameDayAs: inclusiveEnd)
      let range = sameDay
        ? spokenDate(event.startAt)
        : "\(spokenDate(event.startAt))~\(spokenDate(inclusiveEnd))"
      switch language {
      case .korean:
        return "\(followsHoliday ? "또한 " : "")\(range) 종일 \(event.title) 일정이 있습니다."
      case .english:
        return "\(followsHoliday ? "Also, " : "")\(event.title) is an all-day event on \(range)."
      case .japanese:
        return "\(followsHoliday ? "また、" : "")\(range)に終日予定「\(event.title)」があります。"
      case .traditionalChinese:
        return "\(followsHoliday ? "另外，" : "")\(range)有全天行程「\(event.title)」。"
      }
    }
    let range = "\(spokenTime(event.startAt))~\(spokenTime(event.endAt))"
    switch language {
    case .korean:
      return "\(followsHoliday ? "또한 " : "")\(range)에 \(event.title) 일정이 있습니다."
    case .english:
      return "\(followsHoliday ? "Also, " : "")\(event.title) is scheduled from \(range)."
    case .japanese:
      return "\(followsHoliday ? "また、" : "")\(range)に「\(event.title)」の予定があります。"
    case .traditionalChinese:
      return "\(followsHoliday ? "另外，" : "")\(range)有「\(event.title)」行程。"
    }
  }

  private static func spokenDate(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = language.locale
    formatter.calendar = .current
    formatter.timeZone = .current
    formatter.dateFormat = switch language {
    case .korean: "M월 d일"
    case .english: "MMM d"
    case .japanese: "M月d日"
    case .traditionalChinese: "M月d日"
    }
    return formatter.string(from: date)
  }

  private static func spokenTime(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = language.locale
    formatter.calendar = .current
    formatter.timeZone = .current
    if DailySiriPreferences.uses24HourTime {
      formatter.dateFormat = "HH:mm"
    } else {
      formatter.dateFormat = language == .korean ? "a h:mm" : "h:mm a"
    }
    return formatter.string(from: date)
  }

  static func eventList(_ events: [DailySiriEvent], empty: String) -> String {
    guard !events.isEmpty else { return empty }
    let shown = events.prefix(5).map(spokenDetailedEvent).joined(separator: listSeparator)
    let remaining = events.count - min(events.count, 5)
    guard remaining > 0 else { return shown + sentenceTerminator }
    switch language {
    case .korean: return "\(shown), 그 외 \(remaining)개가 더 있습니다."
    case .english: return "\(shown), and \(remaining) more."
    case .japanese: return "\(shown)、ほかに\(remaining)件あります。"
    case .traditionalChinese: return "\(shown)，另外還有 \(remaining) 個。"
    }
  }

  private static func spokenDetailedEvent(_ event: DailySiriEvent) -> String {
    let calendar = Calendar.current
    if event.allDay {
      let inclusiveEnd = calendar.date(byAdding: .day, value: -1, to: event.endAt) ?? event.endAt
      let range = calendar.isDate(event.startAt, inSameDayAs: inclusiveEnd)
        ? spokenFullDate(event.startAt)
        : "\(spokenFullDate(event.startAt))~\(spokenFullDate(inclusiveEnd))"
      switch language {
      case .korean: return "\(range) 종일 \(event.title)"
      case .english: return "\(event.title), all day on \(range)"
      case .japanese: return "\(range)終日の「\(event.title)」"
      case .traditionalChinese: return "\(range)全天的「\(event.title)」"
      }
    }
    let crossesDate = !calendar.isDate(event.startAt, inSameDayAs: event.endAt)
    let end = crossesDate
      ? "\(spokenFullDate(event.endAt)) \(spokenTime(event.endAt))"
      : spokenTime(event.endAt)
    let range = "\(spokenFullDate(event.startAt)) \(spokenTime(event.startAt))~\(end)"
    switch language {
    case .korean: return "\(range) \(event.title)"
    case .english: return "\(event.title), \(range)"
    case .japanese: return "\(range)の「\(event.title)」"
    case .traditionalChinese: return "\(range)的「\(event.title)」"
    }
  }

  private static func spokenFullDate(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = language.locale
    formatter.calendar = .current
    formatter.timeZone = .current
    formatter.dateFormat = switch language {
    case .korean: "yyyy년 M월 d일 EEEE"
    case .english: "EEEE, MMM d, yyyy"
    case .japanese: "yyyy年M月d日EEEE"
    case .traditionalChinese: "yyyy年M月d日 EEEE"
    }
    return formatter.string(from: date)
  }

  private static var listSeparator: String {
    switch language {
    case .japanese: "、"
    case .traditionalChinese: "，"
    default: ", "
    }
  }

  private static var sentenceTerminator: String {
    switch language {
    case .japanese, .traditionalChinese: "。"
    default: "."
    }
  }
}

private func siriEventDetails(_ event: DailySiriEvent) -> [String: String] {
  var details = [
    "eventId": event.id,
    "title": event.title,
    "startAtMillis": String(Int64(event.startAt.timeIntervalSince1970 * 1000)),
    "endAtMillis": String(Int64(event.endAt.timeIntervalSince1970 * 1000)),
    "allDay": event.allDay ? "true" : "false",
  ]
  if let location = event.location, !location.isEmpty {
    details["location"] = location
  }
  if let memo = event.memo, !memo.isEmpty {
    details["memo"] = memo
  }
  return details
}

struct DailySiriEventChange: Codable, Sendable {
  let token: String
  let eventID: String
  let action: String
  let reminderMinutesBefore: [Int]
}

enum DailySiriEventChangeSignal {
  static let notificationName = DailySharedStore.notificationName(
    "com.littlebit0.daily.siri.events-changed"
  )
  private static let fileName = "daily-siri-pending-event-changes.json"
  private static let lock = NSLock()

  #if os(macOS)
  private static let appGroup = "A6Y73X2ZLS.com.littlebit0.daily.widgets"
  #else
  private static let appGroup = "group.com.littlebit0.daily.widgets"
  #endif

  static func pending() -> [DailySiriEventChange] {
    lock.lock()
    defer { lock.unlock() }
    return loadUnlocked()
  }

  static func acknowledge(tokens: [String]) {
    guard !tokens.isEmpty else { return }
    lock.lock()
    defer { lock.unlock() }
    let acknowledged = Set(tokens)
    saveUnlocked(loadUnlocked().filter { !acknowledged.contains($0.token) })
  }

  static func post(eventID: String, action: String, reminderMinutesBefore: [Int]) {
    lock.lock()
    var changes = loadUnlocked()
    changes.append(DailySiriEventChange(
      token: UUID().uuidString,
      eventID: eventID,
      action: action,
      reminderMinutesBefore: reminderMinutesBefore
    ))
    saveUnlocked(changes)
    lock.unlock()
    CFNotificationCenterPostNotification(
      CFNotificationCenterGetDarwinNotifyCenter(),
      CFNotificationName(notificationName as CFString),
      nil,
      nil,
      true
    )
  }

  private static func loadUnlocked() -> [DailySiriEventChange] {
    guard let url = fileURL(),
          let data = try? Data(contentsOf: url),
          let changes = try? JSONDecoder().decode([DailySiriEventChange].self, from: data) else {
      return []
    }
    return changes
  }

  private static func saveUnlocked(_ changes: [DailySiriEventChange]) {
    guard let url = fileURL(), let data = try? JSONEncoder().encode(changes) else { return }
    try? data.write(to: url, options: .atomic)
  }

  private static func fileURL() -> URL? {
    DailySharedStore.directory(FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: appGroup
    ))?.appendingPathComponent(fileName)
  }
}

private struct DailySignalConfirmationRequired: Error {
  var message: String = DailySiriText.commandConfirmation
}

@available(iOS 16.0, macOS 13.0, *)
private struct DailyGenerativeUnderstanding: Sendable {
  let action: DailySiriAction
  let eventReference: String?
  let searchText: String?
  let eventTitle: String?
  let startAt: Date?
  let endAt: Date?
  let allDay: Bool?
  let category: String?
  let location: String?
  let memo: String?
  let url: String?
  let weather: String?
  let reminderRequested: Bool?
  let reminderMinutesBefore: Int?
  let alarmEnabled: Bool?
  let showDday: Bool?
  let newTitle: String?
  let newStartAt: Date?
  let newEndAt: Date?
  let newAllDay: Bool?
  let newCategory: String?
}

@available(iOS 26.0, macOS 26.0, *)
@Generable(description: "A supported action in the Daily personal calendar app.")
private enum DailyGeneratedAction {
  case yesterday
  case today
  case tomorrow
  case date
  case next
  case search
  case dday
  case add
  case update
  case delete
  case unknown

  var siriAction: DailySiriAction? {
    switch self {
    case .yesterday: .yesterday
    case .today: .today
    case .tomorrow: .tomorrow
    case .date: .date
    case .next: .next
    case .search: .search
    case .dday: .dday
    case .add: .add
    case .update: .update
    case .delete: .delete
    case .unknown: nil
    }
  }
}

@available(iOS 26.0, macOS 26.0, *)
@Generable(description: "A strictly structured interpretation of one Daily calendar command.")
private struct DailyGeneratedCommand {
  @Guide(description: "The single Daily action requested by the person. Use unknown for unrelated or ambiguous text.")
  var action: DailyGeneratedAction

  @Guide(description: "The existing event title, place, or identifying phrase. Omit when the person did not identify an event.")
  var eventReference: String?

  @Guide(description: "Only the meaningful event title, place, or phrase to search for. Remove words that merely ask to search.")
  var searchText: String?

  @Guide(description: "The title of a new event. Omit unless the person clearly supplied a title for an add request.")
  var eventTitle: String?

  @Guide(description: "The new event start as an ISO 8601 timestamp with UTC offset. Set it only when the person supplied both a date and time, or explicitly requested an all-day event. Omit when any required date or time detail is missing.")
  var startAtISO8601: String?

  @Guide(description: "The new event end as an ISO 8601 timestamp with UTC offset. Omit unless the person explicitly supplied an end or duration. For an all-day date range, encode the exclusive end at midnight after the last spoken date.")
  var endAtISO8601: String?

  @Guide(description: "True only when the person explicitly requested an all-day event, false when they explicitly supplied a clock time, otherwise omit.")
  var allDay: Bool?

  @Guide(description: "The event category exactly as supplied by the person. This is required for add and update. Never infer it from the title.")
  var category: String?

  @Guide(description: "The new event location exactly as supplied by the person. Omit when absent.")
  var location: String?

  @Guide(description: "The new event notes exactly as supplied by the person. Omit when absent.")
  var memo: String?

  @Guide(description: "The event link exactly as supplied by the person. Omit when absent.")
  var url: String?

  @Guide(description: "Weather information exactly as supplied by the person. Omit when absent.")
  var weather: String?

  @Guide(description: "True only when the person explicitly requested a normal notification, false only when they explicitly rejected one, otherwise omit.")
  var reminderRequested: Bool?

  @Guide(description: "How many minutes before the event to notify. Omit when the person did not specify an offset.")
  var reminderMinutesBefore: Int?

  @Guide(description: "True only when the person explicitly requested an alarm, false only when explicitly disabled, otherwise omit.")
  var alarmEnabled: Bool?

  @Guide(description: "True only when the person explicitly requested D-day display, false only when explicitly disabled, otherwise omit.")
  var showDday: Bool?

  @Guide(description: "The replacement event title for an update request. Omit unless the person clearly supplied a new title.")
  var newTitle: String?

  @Guide(description: "The replacement start as an ISO 8601 timestamp with UTC offset. Omit unless the person clearly supplied it.")
  var newStartAtISO8601: String?

  @Guide(description: "The replacement end as an ISO 8601 timestamp with UTC offset. Omit unless the person clearly supplied it. For an all-day date range, encode the exclusive end at midnight after the last spoken date.")
  var newEndAtISO8601: String?

  @Guide(description: "For an update, true only when the replacement event is explicitly all-day and false when a replacement clock time was explicitly supplied. Otherwise omit.")
  var newAllDay: Bool?

  @Guide(description: "The replacement category exactly as supplied for an update. Never infer it.")
  var newCategory: String?
}

@available(iOS 26.0, macOS 26.0, *)
private enum DailyAppleIntelligenceInterpreter {
  static func interpret(_ command: String) async -> DailyGenerativeUnderstanding? {
    let model = SystemLanguageModel.default
    guard model.availability == .available,
          model.supportsLocale(.current) else {
      return nil
    }

    let session = LanguageModelSession(instructions: """
      You interpret a single spoken command for the Daily personal calendar app.
      The command may be in Korean, English, Japanese, or Traditional Chinese.
      Select only one supported action: yesterday, today, tomorrow, date, next, search,
      dday, add, update, or delete. Use unknown for unrelated text, general web
      questions, requests for another app, or ambiguous commands.

      Never invent an event, title, location, date, time, note, or requested
      change. Preserve identifying words from the person's command. A request to
      cancel or remove an existing calendar event is delete. A request to
      reschedule, rename, or move an event is update. Merely mentioning a date
      does not mean add. For an add request, leave startAtISO8601 empty unless a
      complete date and clock time were supplied, or the person explicitly said
      the event is all-day. A timed add or update needs both a start and an end.
      An all-day request needs an explicit date and may include a multi-day date
      range. Category is required for add and update and must never be guessed.
      Extract notification, alarm, D-day, location, link, weather, and notes only
      when the person explicitly mentions them. Never invent optional values.
      Use the current time and time zone supplied with the command only to
      resolve relative expressions such as yesterday, today, or tomorrow.
      """
    )

    do {
      let formatter = ISO8601DateFormatter()
      formatter.timeZone = .current
      formatter.formatOptions = [.withInternetDateTime]
      let context = "Current local time: \(formatter.string(from: Date())). Time zone: \(TimeZone.current.identifier)."
      let response = try await session.respond(
        to: "\(context) Interpret this Daily command exactly as spoken: \(command)",
        generating: DailyGeneratedCommand.self
      )
      guard let action = response.content.action.siriAction else { return nil }
      return DailyGenerativeUnderstanding(
        action: action,
        eventReference: normalizedGeneratedValue(response.content.eventReference),
        searchText: normalizedGeneratedValue(response.content.searchText),
        eventTitle: normalizedGeneratedValue(response.content.eventTitle),
        startAt: parsedDate(response.content.startAtISO8601),
        endAt: parsedDate(response.content.endAtISO8601),
        allDay: response.content.allDay,
        category: normalizedGeneratedValue(response.content.category),
        location: normalizedGeneratedValue(response.content.location),
        memo: normalizedGeneratedValue(response.content.memo),
        url: normalizedGeneratedValue(response.content.url),
        weather: normalizedGeneratedValue(response.content.weather),
        reminderRequested: response.content.reminderRequested,
        reminderMinutesBefore: response.content.reminderMinutesBefore,
        alarmEnabled: response.content.alarmEnabled,
        showDday: response.content.showDday,
        newTitle: normalizedGeneratedValue(response.content.newTitle),
        newStartAt: parsedDate(response.content.newStartAtISO8601),
        newEndAt: parsedDate(response.content.newEndAtISO8601),
        newAllDay: response.content.newAllDay,
        newCategory: normalizedGeneratedValue(response.content.newCategory)
      )
    } catch {
      NSLog("[DailySiri] Apple Intelligence interpretation failed: \(error.localizedDescription)")
      return nil
    }
  }

  private static func normalizedGeneratedValue(_ value: String?) -> String? {
    guard let value else { return nil }
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }

  private static func parsedDate(_ value: String?) -> Date? {
    guard let value = normalizedGeneratedValue(value) else { return nil }
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = formatter.date(from: value) {
      return date
    }
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.date(from: value)
  }
}

@available(iOS 26.0, macOS 26.0, *)
private enum DailyAppleIntelligenceNarrator {
  static func narrate(
    _ factualMessage: String,
    events: [DailySiriEvent]
  ) async -> String? {
    let model = SystemLanguageModel.default
    guard model.availability == .available,
          model.supportsLocale(.current) else {
      return nil
    }
    let session = LanguageModelSession(instructions: """
      You edit a factual Daily calendar response so it sounds natural when Siri
      reads it aloud. Never add, remove, reinterpret, translate, or change any
      date, weekday, time, event title, holiday, or count. Keep the first line as
      the date introduction. Keep every calendar event on its own separate line.
      Use a connective equivalent to 'also' only when an event line follows a
      holiday line. Do not use bullets, markdown, headings, or extra commentary.
      """)
    do {
      let response = try await session.respond(to: """
        Rewrite only the phrasing of this response while preserving every fact
        and every newline exactly as instructed:

        \(factualMessage)
        """)
      let candidate = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
      return validatesNarration(candidate, factualMessage: factualMessage, events: events)
        ? candidate
        : nil
    } catch {
      NSLog("[DailySiri] Apple Intelligence narration failed: \(error.localizedDescription)")
      return nil
    }
  }

  private static func validatesNarration(
    _ candidate: String,
    factualMessage: String,
    events: [DailySiriEvent]
  ) -> Bool {
    DailySiriNarrationValidator.isFaithful(
      candidate,
      to: factualMessage,
      titles: events.map(\.title)
    )
  }
}

// BEGIN SIRI NARRATION VALIDATOR
/// A rewritten response is only spoken when every line still states the same
/// facts as the original line: which events it names, its numbers, its
/// weekdays and whether it says an event exists. Anything else falls back to
/// the original message.
enum DailySiriNarrationValidator {
  static func isFaithful(_ candidate: String, to factual: String, titles: [String]) -> Bool {
    let candidateLines = candidate.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    let factualLines = factual.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    guard !candidate.isEmpty, candidateLines.count == factualLines.count else { return false }
    for (candidateLine, factualLine) in zip(candidateLines, factualLines) {
      // Blank separator lines stay blank, and text never turns into a blank.
      let factualBlank = factualLine.trimmingCharacters(in: .whitespaces).isEmpty
      let candidateBlank = candidateLine.trimmingCharacters(in: .whitespaces).isEmpty
      guard factualBlank == candidateBlank else { return false }
      if factualBlank { continue }
      guard numbers(in: candidateLine) == numbers(in: factualLine),
            weekdays(in: candidateLine) == weekdays(in: factualLine),
            months(in: candidateLine) == months(in: factualLine),
            keepsDayPeriods(candidateLine, factual: factualLine),
            mentionedTitles(in: candidateLine, titles) == mentionedTitles(in: factualLine, titles),
            negates(candidateLine) == negates(factualLine),
            statesAllDay(candidateLine) == statesAllDay(factualLine),
            titlesKeepTheirExactSpan(in: candidateLine, factual: factualLine, titles) else {
        return false
      }
    }
    // Every event must still be named somewhere (also covers repeated titles).
    return titles.allSatisfy { candidate.contains($0) }
  }

  private static func numbers(in value: String) -> [String] {
    guard let expression = try? NSRegularExpression(pattern: #"\d+"#) else { return [] }
    return expression.matches(in: value, range: NSRange(value.startIndex..., in: value)).compactMap { match in
      Range(match.range, in: value).map { String(value[$0]) }
    }
  }

  private static let weekdayNames = [
    "월요일", "화요일", "수요일", "목요일", "금요일", "토요일", "일요일",
    "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
    "月曜日", "火曜日", "水曜日", "木曜日", "金曜日", "土曜日", "日曜日",
    "星期一", "星期二", "星期三", "星期四", "星期五", "星期六", "星期日", "星期天",
  ]

  private static func weekdays(in value: String) -> [String] {
    let lowered = value.lowercased()
    return weekdayNames.filter { lowered.contains($0) }.sorted()
  }

  private static func matches(_ pattern: String, in value: String) -> [(text: String, range: Range<String.Index>)] {
    guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
    return expression.matches(in: value, range: NSRange(value.startIndex..., in: value)).compactMap { match in
      Range(match.range, in: value).map { (String(value[$0]), $0) }
    }
  }

  /// English month names; other languages write the month as a number.
  private static func months(in value: String) -> [String] {
    matches(
      #"\b(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\b"#,
      in: value.lowercased()
    ).map { String($0.text.prefix(3)) }.sorted()
  }

  /// AM/PM markers in reading order, each with the clock hour it belongs to
  /// (after the marker, or before it for the English "9:00 AM" form).
  private static func dayPeriods(in value: String) -> [(afternoon: Bool, hour: Int?)] {
    let lowered = value.lowercased()
    let times = matches(#"\d{1,2}:\d{2}"#, in: lowered)
    func hour(_ time: String) -> Int? { Int(time.prefix { $0 != ":" }) }
    return matches(#"오전|오후|午前|午後|上午|下午|(?<=\d)\s*(?:a\.?m|p\.?m)\b"#, in: lowered).map { marker in
      let text = marker.text.trimmingCharacters(in: .whitespaces)
      let english = text.hasPrefix("a") || text.hasPrefix("p")
      let time = english
        ? times.last { $0.range.upperBound <= marker.range.upperBound }
        : times.first { $0.range.lowerBound >= marker.range.upperBound }
      return (["오후", "午後", "下午"].contains(text) || text.hasPrefix("p"), time.flatMap { hour($0.text) })
    }
  }

  /// A 12-hour line keeps its AM/PM markers. A 24-hour line may gain one only
  /// when it agrees with the hour it is attached to ("오전 09:00").
  private static func keepsDayPeriods(_ candidate: String, factual: String) -> Bool {
    let expected = dayPeriods(in: factual)
    let actual = dayPeriods(in: candidate)
    if !expected.isEmpty { return actual.map(\.afternoon) == expected.map(\.afternoon) }
    return actual.allSatisfy { period in
      guard let hour = period.hour else { return false }
      return period.afternoon == (hour >= 12)
    }
  }

  /// Titles named in the line, ignoring a short title that only occurs inside a longer one.
  private static func mentionedTitles(in value: String, _ titles: [String]) -> [String] {
    let found = Set(titles.filter { !$0.isEmpty && value.contains($0) })
    return found.filter { title in
      !found.contains { $0 != title && $0.contains(title) }
    }.sorted()
  }

  private static let negations = [
    "없", "않", "못", "ない", "ません", "没有", "沒有", "无", "無", "不存在", "不是", "沒", "没",
    " no ", "not", "none", "nothing", "without", "n't",
  ]

  private static func negates(_ value: String) -> Bool {
    // Typographic apostrophes (isn’t) must match the ASCII "n't" form.
    var normalized = value.lowercased()
    for apostrophe in ["\u{2019}", "\u{2018}", "\u{02BC}", "\u{FF07}"] {
      normalized = normalized.replacingOccurrences(of: apostrophe, with: "'")
    }
    let padded = " " + normalized + " "
    return negations.contains { padded.contains($0) }
  }

  private static let allDayMarkers = ["종일", "all-day", "all day", "終日", "全天", "整天"]

  /// Whether the line states that an event lasts all day, so "all-day" cannot
  /// become "half-day" (or the reverse) without falling back.
  private static func statesAllDay(_ value: String) -> Bool {
    let lowered = value.lowercased()
    return allDayMarkers.contains { lowered.contains($0) }
  }

  /// Words that may precede a Latin title without becoming part of its name.
  private static let titleLeadWords: Set<String> = [
    "a", "an", "the", "your", "my", "this", "that", "its", "also", "and", "then",
    "at", "on", "in", "for", "of", "with", "from", "to", "is", "are", "there",
  ]

  /// Every title named in the candidate must keep its exact span: no letters
  /// glued before it ("정기회의"), none after a Latin title ("Meetings"), and no
  /// new word in front of a Latin title ("Project Meeting").
  private static func titlesKeepTheirExactSpan(in candidate: String, factual: String, _ titles: [String]) -> Bool {
    let factualWords = Set(
      factual.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    )
    for title in Set(titles) where !title.isEmpty && factual.contains(title) {
      var searchRange = candidate.startIndex..<candidate.endIndex
      while let found = candidate.range(of: title, range: searchRange) {
        searchRange = found.upperBound..<candidate.endIndex
        if found.lowerBound > candidate.startIndex {
          let before = candidate[candidate.index(before: found.lowerBound)]
          if before.isLetter || before.isNumber { return false }
        }
        let latin = title.last.map { $0.isASCII && ($0.isLetter || $0.isNumber) } ?? false
        if latin, found.upperBound < candidate.endIndex {
          let after = candidate[found.upperBound]
          // A CJK particle after a Latin title ("A가") is grammar, not part of the name.
          if after.isASCII, after.isLetter || after.isNumber { return false }
        }
        if title.first.map({ $0.isASCII && ($0.isLetter || $0.isNumber) }) == true {
          let head = candidate[candidate.startIndex..<found.lowerBound]
          let trimmed = head.trimmingCharacters(in: .whitespaces)
          if head.last == " ", let word = trimmed.components(separatedBy: .whitespaces).last,
             let last = word.last, last.isLetter {
            let lowered = word.lowercased()
            if !titleLeadWords.contains(lowered), !factualWords.contains(lowered) { return false }
          }
        }
      }
    }
    return true
  }
}
// END SIRI NARRATION VALIDATOR

// BEGIN SIRI OCCURRENCE IDENTITY
struct DailySiriOccurrenceIdentity {
  static func make(sourceID: String, start: Date) -> String {
    "daily-occurrence:" + Data(sourceID.utf8).base64EncodedString() + ":" + String(Int64(start.timeIntervalSince1970))
  }
  static func parse(_ id: String) -> (sourceID: String, start: Date)? {
    let parts = id.split(separator: ":", omittingEmptySubsequences: false)
    guard parts.count == 3, parts[0] == "daily-occurrence",
          let data = Data(base64Encoded: String(parts[1])),
          let source = String(data: data, encoding: .utf8), !source.isEmpty,
          let seconds = Int64(parts[2]) else { return nil }
    return (source, Date(timeIntervalSince1970: TimeInterval(seconds)))
  }
}
// END SIRI OCCURRENCE IDENTITY

struct DailySiriEvent: Sendable {
  let id: String
  let title: String
  let memo: String?
  let location: String?
  let url: String?
  let weather: String?
  let startAt: Date
  let endAt: Date
  let allDay: Bool
  let categoryID: String
  let colorValue: Int64
  let reminderMinutesBefore: [Int]
  let showDday: Bool
  let alarmEnabled: Bool
  let allDayAlarmMinutes: Int
  let isHoliday: Bool
  let isLms: Bool
  let recurrenceFrequency: String
  let recurrenceInterval: Int
  let recurrenceUntil: Date?
  let recurrenceCount: Int?
  let recurrenceAnchorDay: Int?
  let recurrenceDetails: String?
  let recurrenceExcludedDates: Set<String>

  init(
    id: String,
    title: String,
    memo: String?,
    location: String?,
    url: String? = nil,
    weather: String? = nil,
    startAt: Date,
    endAt: Date,
    allDay: Bool,
    categoryID: String = "basic",
    colorValue: Int64 = 0xff2563eb,
    reminderMinutesBefore: [Int] = [],
    showDday: Bool,
    alarmEnabled: Bool = false,
    allDayAlarmMinutes: Int = 540,
    isHoliday: Bool = false,
    isLms: Bool = false,
    recurrenceFrequency: String = "none",
    recurrenceInterval: Int = 1,
    recurrenceUntil: Date? = nil,
    recurrenceCount: Int? = nil,
    recurrenceAnchorDay: Int? = nil,
    recurrenceDetails: String? = nil,
    recurrenceExcludedDates: Set<String> = []
  ) {
    self.id = id
    self.title = title
    self.memo = memo
    self.location = location
    self.url = url
    self.weather = weather
    self.startAt = startAt
    self.endAt = endAt
    self.allDay = allDay
    self.categoryID = categoryID
    self.colorValue = colorValue
    self.reminderMinutesBefore = reminderMinutesBefore
    self.showDday = showDday
    self.alarmEnabled = alarmEnabled
    self.allDayAlarmMinutes = allDayAlarmMinutes
    self.isHoliday = isHoliday
    self.isLms = isLms
    self.recurrenceFrequency = recurrenceFrequency
    self.recurrenceInterval = recurrenceInterval
    self.recurrenceUntil = recurrenceUntil
    self.recurrenceCount = recurrenceCount
    self.recurrenceAnchorDay = recurrenceAnchorDay
    self.recurrenceDetails = recurrenceDetails
    self.recurrenceExcludedDates = recurrenceExcludedDates
  }
}

#if os(iOS)
@available(iOS 16.0, *)
enum DailyWallpaperDataSource {
  static func events(from start: Date, to end: Date) throws -> [DailyWallpaperEvent] {
    try DailySiriDatabase.wallpaperEvents(from: start, to: end)
  }
}

@available(iOS 16.0, *)
private extension DailySiriDatabase {
  static func wallpaperEvents(from start: Date, to end: Date) throws -> [DailyWallpaperEvent] {
    let defaults = UserDefaults.standard
    let hidden = Set((defaults.string(forKey: "flutter.hiddenCategoryIds") ?? "[]")
      .data(using: .utf8).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? [])
    let colors = Dictionary(DailySiriPreferences.categories.map { ($0.id, $0.colorValue) },
                            uniquingKeysWith: { _, latest in latest })
    let completed = try completedSourceIDs()
    let startDayOnly = try startDayOnlySourceIDs()
    return try events(from: start, to: end).filter { !hidden.contains($0.categoryID) }.map {
      let sourceID = DailySiriOccurrenceIdentity.parse($0.id)?.sourceID ?? $0.id
      return DailyWallpaperEvent(id: "\($0.id):\($0.startAt.timeIntervalSince1970)", title: $0.title,
        start: $0.startAt,
        end: DailyWallpaperEvent.displayEnd(start: $0.startAt, end: $0.endAt, allDay: $0.allDay,
          showOnFollowingDays: !startDayOnly.contains(sourceID), calendar: .current),
        color: colors[$0.categoryID] ?? $0.colorValue,
        completed: isCompleted($0.id, completedSourceIDs: completed), holiday: $0.isHoliday)
    }
  }
}
#endif

enum DailyKoreanHolidayService {
  static func events(
    from start: Date,
    to end: Date,
    respectVisibilitySetting: Bool = true
  ) -> [DailySiriEvent] {
    guard end > start,
          !respectVisibilitySetting || holidaysAreVisible else {
      return []
    }
    let calendar = localGregorianCalendar
    let startYear = calendar.component(.year, from: start) - 1
    let endYear = calendar.component(.year, from: end) + 1
    return (startYear...endYear)
      .flatMap(holidays(for:))
      .filter { $0.date >= calendar.startOfDay(for: start) && $0.date < calendar.startOfDay(for: end) }
      .map { holiday in
        DailySiriEvent(
          id: "kr-holiday-\(dayKey(holiday.date))-\(holiday.title)",
          title: DailySiriText.holidayTitle(holiday.title),
          memo: nil,
          location: nil,
          startAt: holiday.date,
          endAt: calendar.date(byAdding: .day, value: 1, to: holiday.date)!,
          allDay: true,
          categoryID: "holiday",
          colorValue: 0xffef4444,
          showDday: false,
          isHoliday: true
        )
      }
      .sorted { $0.startAt < $1.startAt }
  }

  static func search(_ query: String, from start: Date, to end: Date) -> [DailySiriEvent] {
    guard holidaysAreVisible else { return [] }
    return events(from: start, to: end, respectVisibilitySetting: false).filter { event in
      let rawTitle = rawHolidayTitle(from: event.id) ?? event.title
      return DailySiriText.holidayMatches(rawTitle, query: query)
    }
  }

  private struct Holiday {
    let date: Date
    let title: String
  }

  private static var holidaysAreVisible: Bool {
    let defaults = UserDefaults.standard
    let key = "flutter.calendarShowHolidays"
    return defaults.object(forKey: key) == nil || defaults.bool(forKey: key)
  }

  private static func holidays(for year: Int) -> [Holiday] {
    let calendar = localGregorianCalendar
    var byDate: [Date: [String]] = [:]
    var substituteGroups: [[Date]] = []
    var singleSubstituteDates = Set<Date>()

    func add(_ date: Date, _ title: String) {
      let day = calendar.startOfDay(for: date)
      if !(byDate[day] ?? []).contains(title) {
        byDate[day, default: []].append(title)
      }
    }

    // 관공서의 공휴일에 관한 규정 제3조 대체공휴일 시행일: 설·추석·어린이날 대통령령 제24828호(2013. 11. 5.), 국경일 제31930호(2021. 8. 4.), 부처님 오신 날·기독탄신일 제33448호(2023. 5. 4.).
    let lunarAndChildrenSince = localDate(year: 2013, month: 11, day: 5)!
    let nationalDaySince = localDate(year: 2021, month: 8, day: 4)!
    let buddhaAndChristmasSince = localDate(year: 2023, month: 5, day: 4)!

    func fixed(_ month: Int, _ day: Int, _ title: String, substituteSince: Date? = nil) {
      guard let date = localDate(year: year, month: month, day: day) else { return }
      add(date, title)
      if let since = substituteSince, date >= since { singleSubstituteDates.insert(date) }
    }

    fixed(1, 1, "신정")
    fixed(3, 1, "삼일절", substituteSince: nationalDaySince)
    if year >= 2027 { fixed(5, 1, "노동절", substituteSince: localDate(year: 2026, month: 5, day: 1)) }
    fixed(5, 5, "어린이날", substituteSince: lunarAndChildrenSince)
    fixed(6, 6, "현충일")
    if year >= 2026 { fixed(7, 17, "제헌절", substituteSince: localDate(year: 2026, month: 5, day: 11)) }
    fixed(8, 15, "광복절", substituteSince: nationalDaySince)
    fixed(10, 3, "개천절", substituteSince: nationalDaySince)
    fixed(10, 9, "한글날", substituteSince: nationalDaySince)
    fixed(12, 25, "성탄절", substituteSince: buddhaAndChristmasSince)

    if let lunarNewYear = lunarHoliday(.newYear, in: year),
       let previous = calendar.date(byAdding: .day, value: -1, to: lunarNewYear),
       let next = calendar.date(byAdding: .day, value: 1, to: lunarNewYear) {
      let group = [previous, lunarNewYear, next]
      add(previous, "설날 연휴")
      add(lunarNewYear, "설날")
      add(next, "설날 연휴")
      substituteGroups.append(group)
    }
    if let buddhaBirthday = lunarHoliday(.buddhaBirthday, in: year) {
      add(buddhaBirthday, "부처님 오신 날")
      if buddhaBirthday >= buddhaAndChristmasSince { singleSubstituteDates.insert(buddhaBirthday) }
    }
    if let chuseok = lunarHoliday(.chuseok, in: year),
       let previous = calendar.date(byAdding: .day, value: -1, to: chuseok),
       let next = calendar.date(byAdding: .day, value: 1, to: chuseok) {
      let group = [previous, chuseok, next]
      add(previous, "추석 연휴")
      add(chuseok, "추석")
      add(next, "추석 연휴")
      substituteGroups.append(group)
    }

    var occupied = Set(byDate.keys)
    for date in singleSubstituteDates.sorted() {
      let day = calendar.startOfDay(for: date)
      if isWeekend(day) || (byDate[day]?.count ?? 0) > 1 {
        let substitute = nextAvailableBusinessDay(
          after: calendar.date(byAdding: .day, value: 1, to: day)!,
          occupied: occupied
        )
        add(substitute, "대체공휴일")
        occupied.insert(substitute)
      }
    }
    for group in substituteGroups where group.first.map({ $0 >= lunarAndChildrenSince }) ?? false {
      let needsSubstitute = group.contains { date in
        calendar.component(.weekday, from: date) == 1 ||
          (byDate[calendar.startOfDay(for: date)]?.count ?? 0) > 1
      }
      if needsSubstitute, let last = group.last {
        let substitute = nextAvailableBusinessDay(
          after: calendar.date(byAdding: .day, value: 1, to: last)!,
          occupied: occupied
        )
        add(substitute, "대체공휴일")
        occupied.insert(substitute)
      }
    }

    return byDate.map { date, titles in
      Holiday(date: date, title: titles.joined(separator: " · "))
    }.sorted { $0.date < $1.date }
  }

  /// Solar dates of lunar 1/1, 4/8 and 8/15 as month * 100 + day, for 1900-2050.
  /// They are the app's Korean lunar table (`KoreanLunarCalendar`), which also
  /// ends in 2050. The system's Chinese calendar can be a day early, because the
  /// new moon can fall on the day before in China (2027, 2028, 2040; #1493).
  private static let lunarHolidays: [Int] = [
    // BEGIN LUNAR HOLIDAYS
    131, 506, 908, 219, 525, 927, 208, 515, 916, 129, 504, 1005, 216, 522, 924,  // 1900
    204, 511, 913, 125, 501, 1002, 213, 519, 922, 202, 507, 910, 122, 526, 928,  // 1905
    210, 516, 918, 130, 506, 1006, 218, 524, 925, 206, 513, 915, 126, 502, 1004,  // 1910
    214, 521, 923, 204, 509, 912, 123, 528, 930, 211, 517, 919, 201, 507, 1008,  // 1915
    220, 525, 926, 208, 515, 916, 128, 504, 1005, 216, 523, 925, 205, 511, 913,  // 1920
    124, 430, 1002, 213, 519, 921, 202, 508, 910, 123, 526, 928, 210, 516, 917,  // 1925
    130, 506, 1006, 217, 525, 926, 206, 513, 915, 126, 502, 1004, 214, 520, 923,  // 1930
    204, 510, 912, 124, 528, 930, 211, 517, 919, 131, 507, 1008, 219, 526, 927,  // 1935
    208, 514, 916, 127, 503, 1005, 215, 522, 925, 205, 511, 914, 126, 430, 1001,  // 1940
    213, 519, 920, 202, 508, 910, 122, 527, 929, 210, 516, 917, 129, 505, 1006,  // 1945
    217, 524, 926, 206, 513, 915, 127, 501, 1003, 214, 520, 922, 204, 510, 911,  // 1950
    124, 529, 930, 212, 517, 919, 131, 507, 908, 219, 526, 927, 208, 515, 917,  // 1955
    128, 503, 1005, 215, 522, 924, 205, 511, 913, 125, 501, 1002, 213, 519, 920,  // 1960
    202, 508, 910, 122, 527, 929, 209, 516, 918, 130, 505, 1006, 217, 523, 926,  // 1965
    206, 512, 915, 127, 502, 1003, 215, 520, 922, 203, 510, 911, 123, 429, 930,  // 1970
    211, 518, 920, 131, 506, 908, 218, 525, 927, 207, 514, 917, 128, 503, 1005,  // 1975
    216, 521, 923, 205, 511, 912, 125, 501, 1001, 213, 520, 921, 202, 508, 910,  // 1980
    220, 527, 929, 209, 516, 918, 129, 505, 1007, 218, 523, 925, 206, 512, 914,  // 1985
    127, 502, 1003, 215, 521, 922, 204, 510, 911, 123, 528, 930, 210, 518, 920,  // 1990
    131, 507, 909, 219, 524, 927, 208, 514, 916, 128, 503, 1005, 216, 522, 924,  // 1995
    205, 511, 912, 124, 501, 1001, 212, 519, 921, 201, 508, 911, 122, 526, 928,  // 2000
    209, 515, 918, 129, 505, 1006, 218, 524, 925, 207, 512, 914, 126, 502, 1003,  // 2005
    214, 521, 922, 203, 510, 912, 123, 528, 930, 210, 517, 919, 131, 506, 908,  // 2010
    219, 525, 927, 208, 514, 915, 128, 503, 1004, 216, 522, 924, 205, 512, 913,  // 2015
    125, 430, 1001, 212, 519, 921, 201, 508, 910, 122, 527, 929, 210, 515, 917,  // 2020
    129, 505, 1006, 217, 524, 925, 207, 513, 915, 127, 502, 1003, 213, 520, 922,  // 2025
    203, 509, 912, 123, 528, 1001, 211, 516, 919, 131, 506, 908, 219, 525, 927,  // 2030
    208, 515, 916, 128, 503, 1004, 215, 522, 924, 204, 511, 913, 124, 430, 1002,  // 2035
    212, 518, 921, 201, 507, 910, 122, 526, 928, 210, 516, 917, 130, 505, 1005,  // 2040
    217, 524, 925, 206, 513, 915, 126, 502, 1004, 214, 520, 922, 202, 509, 911,  // 2045
    123, 528, 930,  // 2050
    // END LUNAR HOLIDAYS
  ]

  private enum LunarHoliday: Int { case newYear, buddhaBirthday, chuseok }

  private static func lunarHoliday(_ holiday: LunarHoliday, in year: Int) -> Date? {
    let index = (year - 1900) * 3 + holiday.rawValue
    guard lunarHolidays.indices.contains(index) else { return nil }
    return localDate(year: year, month: lunarHolidays[index] / 100, day: lunarHolidays[index] % 100)
  }

  private static func localDate(year: Int, month: Int, day: Int) -> Date? {
    localGregorianCalendar.date(
      from: DateComponents(year: year, month: month, day: day)
    )
  }

  private static func nextAvailableBusinessDay(after start: Date, occupied: Set<Date>) -> Date {
    let calendar = localGregorianCalendar
    var candidate = calendar.startOfDay(for: start)
    while isWeekend(candidate) || occupied.contains(candidate) {
      candidate = calendar.date(byAdding: .day, value: 1, to: candidate)!
    }
    return candidate
  }

  private static func isWeekend(_ date: Date) -> Bool {
    let weekday = localGregorianCalendar.component(.weekday, from: date)
    return weekday == 1 || weekday == 7
  }

  private static func dayKey(_ date: Date) -> String {
    let components = localGregorianCalendar.dateComponents([.year, .month, .day], from: date)
    return String(
      format: "%04d-%02d-%02d",
      components.year ?? 0,
      components.month ?? 0,
      components.day ?? 0
    )
  }

  private static func rawHolidayTitle(from identifier: String) -> String? {
    let components = identifier.split(separator: "-", maxSplits: 5, omittingEmptySubsequences: false)
    guard components.count == 6 else { return nil }
    return String(components[5])
  }

  private static var localGregorianCalendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    return calendar
  }
}

/// Native side of UpdateRequirementController. The stored version is compared
/// here too because Siri can run after an update, before Flutter clears it.
enum DailySiriUpdateRequirement {
  static let storedVersionKey = "flutter.update.requiredVersion"

  static var isActive: Bool {
    #if DEBUG
    return false
    #else
    guard let stored = UserDefaults.standard.string(forKey: storedVersionKey),
          let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else {
      return false
    }
    return isNewer(stored, than: current)
    #endif
  }

  static func isNewer(_ candidate: String, than current: String) -> Bool {
    let candidateParts = parts(candidate)
    let currentParts = parts(current)
    for index in 0..<3 where candidateParts[index] != currentParts[index] {
      return candidateParts[index] > currentParts[index]
    }
    return false
  }

  private static func parts(_ version: String) -> [Int] {
    var parsed = version.split(separator: ".", omittingEmptySubsequences: false).prefix(3).map { part in
      Int(part.prefix { $0.isNumber && $0.isASCII }) ?? 0
    }
    parsed += Array(repeating: 0, count: 3 - parsed.count)
    return parsed
  }
}

@available(iOS 16.0, macOS 13.0, *)
private enum DailySiriError: Error, CustomLocalizedStringResourceConvertible {
  case databaseUnavailable
  case eventNotFound
  case ambiguousEvent
  case occurrenceRequired
  case invalidTime
  case invalidReminder
  case lmsOriginalReadOnly
  case updateRequired

  var localizedStringResource: LocalizedStringResource {
    switch self {
    case .databaseUnavailable:
      LocalizedStringResource(stringLiteral: DailySiriText.databaseUnavailable)
    case .eventNotFound:
      LocalizedStringResource(stringLiteral: DailySiriText.eventNotFound)
    case .ambiguousEvent:
      LocalizedStringResource(stringLiteral: DailySiriText.ambiguousEvent)
    case .occurrenceRequired:
      LocalizedStringResource(stringLiteral: DailySiriText.occurrenceRequired)
    case .invalidTime:
      LocalizedStringResource(stringLiteral: DailySiriText.invalidTime)
    case .invalidReminder:
      LocalizedStringResource(stringLiteral: DailySiriText.invalidReminder)
    case .lmsOriginalReadOnly:
      LocalizedStringResource(stringLiteral: DailySiriText.lmsOriginalReadOnly)
    case .updateRequired:
      LocalizedStringResource(stringLiteral: DailySiriText.updateRequired)
    }
  }
}

@available(iOS 16.0, macOS 13.0, *)
private enum DailySiriDatabase {
  // Completion lives on the stored row, so an expanded occurrence resolves to its source id.
  static func isCompleted(_ eventID: String, completedSourceIDs: Set<String>) -> Bool {
    completedSourceIDs.contains(DailySiriOccurrenceIdentity.parse(eventID)?.sourceID ?? eventID)
  }

  static func completedSourceIDs() throws -> Set<String> {
    try withDatabase { database in
      var statement: OpaquePointer?
      guard sqlite3_prepare_v2(database,
        "SELECT id FROM event_records WHERE deleted_at IS NULL AND completed = 1", -1, &statement, nil) == SQLITE_OK else {
        throw DailySiriError.databaseUnavailable
      }
      defer { sqlite3_finalize(statement) }
      var ids = Set<String>()
      var status = sqlite3_step(statement)
      while status == SQLITE_ROW {
        ids.insert(string(statement, 0))
        status = sqlite3_step(statement)
      }
      guard status == SQLITE_DONE else { throw DailySiriError.databaseUnavailable }
      return ids
    }
  }

  /// Events whose per-event "다음 날에도 표시" is off (#791). A database the app
  /// has not upgraded yet has no column and keeps every event on.
  static func startDayOnlySourceIDs() throws -> Set<String> {
    try withDatabase { database in
      guard try hasEventColumn(database, name: "show_overnight_on_following_days") else { return [] }
      var statement: OpaquePointer?
      guard sqlite3_prepare_v2(database,
        "SELECT id FROM event_records WHERE deleted_at IS NULL AND show_overnight_on_following_days = 0",
        -1, &statement, nil) == SQLITE_OK else {
        throw DailySiriError.databaseUnavailable
      }
      defer { sqlite3_finalize(statement) }
      var ids = Set<String>()
      var status = sqlite3_step(statement)
      while status == SQLITE_ROW {
        ids.insert(string(statement, 0))
        status = sqlite3_step(statement)
      }
      guard status == SQLITE_DONE else { throw DailySiriError.databaseUnavailable }
      return ids
    }
  }

  /// The stored end of an all-day event whose last day is the date a person
  /// picked: that day is included, as in the app's editor, so the exclusive end
  /// is the next midnight (#1343). A spoken or generated end already is one.
  static func allDayEnd(including lastDay: Date) -> Date {
    let calendar = DailySiriCalendar.gregorian
    return calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: lastDay))!
  }

  /// What the app stores beside the category id (`encodeSyncTimestamps`), and
  /// needs to read an imported or renamed category back with its id and name.
  private static func categoryIdentity(_ category: DailySiriCategory) throws -> String {
    let identity: [String: Any] = [
      "id": category.id, "label": category.label, "colorValue": category.colorValue, "locked": category.locked,
    ]
    let data = try JSONSerialization.data(withJSONObject: ["categoryIdentity": identity], options: [.sortedKeys])
    return String(data: data, encoding: .utf8)!
  }

  static func add(
    title: String,
    startAt: Date,
    endAt: Date,
    allDay: Bool,
    category: DailySiriCategory,
    location: String?,
    memo: String?,
    url: String? = nil,
    weather: String? = nil,
    reminderMinutesBefore: Int? = nil,
    showDday: Bool = false,
    alarmEnabled: Bool = false,
    allDayAlarmMinutes: Int = 540
  ) throws -> DailySiriEvent {
    try requireNoUpdate()
    try requireValidReminder(reminderMinutesBefore)
    guard endAt > startAt else { throw DailySiriError.invalidTime }
    let id = UUID().uuidString
    let now = Int64(Date().timeIntervalSince1970)
    try withDatabase { database in
      let storesIdentity = try hasEventColumn(database, name: "sync_timestamp_details")
      let sql = """
        INSERT INTO event_records (
          id, title, memo, location, url, weather, start_at, end_at, all_day,
          category, color_value, reminder_minutes_before,
          reminder_minutes_before_list, recurrence_frequency,
          recurrence_interval, recurrence_until, recurrence_count,
          recurrence_excluded_dates, created_at, updated_at, deleted_at,
          device_id, sync_status, show_dday, alarm_enabled,
          all_day_alarm_minutes\(storesIdentity ? ", sync_timestamp_details" : "")
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'none', 1,
          NULL, NULL, '[]', ?, ?, NULL, 'siri', 'pending', ?, ?, ?\(storesIdentity ? ", ?" : ""))
        """
      var statement: OpaquePointer?
      guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else {
        throw DailySiriError.databaseUnavailable
      }
      defer { sqlite3_finalize(statement) }
      bind(id, to: 1, in: statement)
      bind(title, to: 2, in: statement)
      bind(location: memo, to: 3, in: statement)
      bind(location: location, to: 4, in: statement)
      bind(location: url, to: 5, in: statement)
      bind(location: weather, to: 6, in: statement)
      sqlite3_bind_int64(statement, 7, Int64(startAt.timeIntervalSince1970))
      sqlite3_bind_int64(statement, 8, Int64(endAt.timeIntervalSince1970))
      sqlite3_bind_int(statement, 9, allDay ? 1 : 0)
      bind(category.id, to: 10, in: statement)
      sqlite3_bind_int64(statement, 11, category.colorValue)
      if let reminderMinutesBefore {
        sqlite3_bind_int64(statement, 12, Int64(reminderMinutesBefore))
        bind("[\(reminderMinutesBefore)]", to: 13, in: statement)
      } else {
        sqlite3_bind_null(statement, 12)
        bind("[]", to: 13, in: statement)
      }
      sqlite3_bind_int64(statement, 14, now)
      sqlite3_bind_int64(statement, 15, now)
      sqlite3_bind_int(statement, 16, showDday ? 1 : 0)
      sqlite3_bind_int(statement, 17, alarmEnabled ? 1 : 0)
      sqlite3_bind_int(statement, 18, Int32(min(max(allDayAlarmMinutes, 0), 1439)))
      if storesIdentity { bind(try categoryIdentity(category), to: 19, in: statement) }
      guard sqlite3_step(statement) == SQLITE_DONE else {
        throw DailySiriError.databaseUnavailable
      }
    }
    if #available(iOS 18.0, macOS 15.0, *) {
      DailySiriSearchIndexer.scheduleRefresh()
    }
    DailySiriEventChangeSignal.post(
      eventID: id,
      action: "add",
      reminderMinutesBefore: reminderMinutesBefore.map { [$0] } ?? []
    )
    return DailySiriEvent(
      id: id,
      title: title,
      memo: memo,
      location: location,
      url: url,
      weather: weather,
      startAt: startAt,
      endAt: endAt,
      allDay: allDay,
      categoryID: category.id,
      colorValue: category.colorValue,
      reminderMinutesBefore: reminderMinutesBefore.map { [$0] } ?? [],
      showDday: showDday,
      alarmEnabled: alarmEnabled,
      allDayAlarmMinutes: allDayAlarmMinutes
    )
  }

  static func events(from start: Date, to end: Date) throws -> [DailySiriEvent] {
    let storedEvents = try storedEvents(from: start, to: end)
    return (storedEvents + DailyKoreanHolidayService.events(from: start, to: end))
      .sorted { left, right in
        if left.startAt != right.startAt { return left.startAt < right.startAt }
        return left.title < right.title
      }
  }

  private static func storedEvents(from start: Date, to end: Date) throws -> [DailySiriEvent] {
    let baseEvents = try query(
      whereClause: """
        deleted_at IS NULL AND start_at < ? AND (
          (recurrence_frequency = 'none' AND (end_at > ? OR (end_at = start_at AND start_at >= ?))) OR
          (recurrence_frequency != 'none' AND (recurrence_until IS NULL OR
            recurrence_until + 172800 + (end_at - start_at) > ?))
        )
        """,
      bindings: [
        .integer(Int64(end.timeIntervalSince1970)),
        .integer(Int64(start.timeIntervalSince1970)),
        .integer(Int64(start.timeIntervalSince1970)),
        .integer(Int64(start.timeIntervalSince1970)),
      ]
    )
    // The SQL above only pre-selects: the until day is inclusive and its last
    // occurrence can run past it, so keep a two-day margin (DST, time zones)
    // and let occurrences() decide exactly.
    return baseEvents
      .flatMap { occurrences(of: $0, from: start, to: end) }
      .sorted { $0.startAt < $1.startAt }
  }

  /// The first of the person's own events that starts after [date]. One already
  /// running and public holidays are not "next" (#1342).
  static func nextEvent(after date: Date) throws -> DailySiriEvent? {
    let calendar = DailySiriCalendar.gregorian
    // Widening windows, so a daily series is not expanded over ten years.
    for days in [1, 31, 366, 3660] {
      guard let end = calendar.date(byAdding: .day, value: days, to: date) else { break }
      if let next = try storedEvents(from: date, to: end).first(where: { $0.startAt > date }) {
        return next
      }
    }
    return nil
  }

  static func search(_ queryText: String) throws -> [DailySiriEvent] {
    let calendar = DailySiriCalendar.gregorian
    let now = Date()
    let holidayStart = calendar.date(byAdding: .year, value: -1, to: now) ?? now
    let holidayEnd = calendar.date(byAdding: .year, value: 10, to: now) ?? now
    let holidays = DailyKoreanHolidayService.search(
      queryText,
      from: holidayStart,
      to: holidayEnd
    )
    return Array(nearestFirst(try allMatches(queryText, now: now) + holidays, now: now).prefix(10))
  }

  static func searchEditable(_ queryText: String, now: Date = Date()) throws -> [DailySiriEvent] {
    Array(try allMatches(queryText, now: now).prefix(10))
  }

  /// The one event a spoken name stands for, or nil when the person has to
  /// choose. Looks at every match, not only the ten a list shows (#1476).
  static func uniqueMatch(_ reference: String, now: Date = Date()) throws -> DailySiriEvent? {
    let matches = try allMatches(reference, now: now)
    let exact = matches.filter {
      $0.title.compare(reference, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }
    if !exact.isEmpty { return exact.count == 1 ? exact[0] : nil }
    return matches.count == 1 ? matches[0] : nil
  }

  /// Every event matching the text. A series is its next occurrence, so that
  /// the date shown is the one "this occurrence only" changes (#927).
  private static func allMatches(_ queryText: String, now: Date) throws -> [DailySiriEvent] {
    let pattern = "%\(queryText)%"
    let today = DailySiriCalendar.gregorian.startOfDay(for: now)
    let matches = try query(
      whereClause: "deleted_at IS NULL AND (title LIKE ? OR memo LIKE ? OR location LIKE ?)",
      bindings: [.text(pattern), .text(pattern), .text(pattern)]
    ).map { nearestOccurrence(of: $0, on: today) }
    return nearestFirst(matches, now: now)
  }

  /// Today's and coming events by date, then past ones from the most recent.
  private static func nearestFirst(_ events: [DailySiriEvent], now: Date) -> [DailySiriEvent] {
    let today = DailySiriCalendar.gregorian.startOfDay(for: now)
    func isPast(_ event: DailySiriEvent) -> Bool { event.startAt < today && event.endAt <= today }
    return events.sorted { left, right in
      if isPast(left) != isPast(right) { return !isPast(left) }
      if left.startAt != right.startAt { return (left.startAt < right.startAt) != isPast(left) }
      return left.title < right.title
    }
  }

  static func events(withIDs identifiers: [String], database: OpaquePointer? = nil) throws -> [DailySiriEvent] {
    guard !identifiers.isEmpty else { return [] }
    let sourceIDs = identifiers.map { DailySiriOccurrenceIdentity.parse($0)?.sourceID ?? $0 }
    let placeholders = Array(repeating: "?", count: sourceIDs.count).joined(separator: ", ")
    let stored = try query(
      whereClause: "deleted_at IS NULL AND id IN (\(placeholders))",
      bindings: sourceIDs.map(Binding.text), database: database
    )
    return identifiers.compactMap { id in
      guard let identity = DailySiriOccurrenceIdentity.parse(id) else {
        return stored.first { $0.id == id }
      }
      guard let source = stored.first(where: { $0.id == identity.sourceID }),
            source.recurrenceFrequency != "none" else { return nil }
      return occurrences(of: source, from: identity.start, to: identity.start.addingTimeInterval(1))
        .first { $0.startAt == identity.start }
    }
  }

  /// Events from today on. Each series gives a few occurrences, so a daily one
  /// cannot fill the list by itself.
  static func suggestedEvents(now: Date = Date()) throws -> [DailySiriEvent] {
    let calendar = DailySiriCalendar.gregorian
    let start = calendar.startOfDay(for: now)
    let end = calendar.date(byAdding: .year, value: 1, to: start) ?? start
    var shown: [String: Int] = [:]
    return Array(try storedEvents(from: start, to: end).filter { event in
      let sourceID = DailySiriOccurrenceIdentity.parse(event.id)?.sourceID ?? event.id
      shown[sourceID, default: 0] += 1
      return shown[sourceID]! <= 3
    }.prefix(50))
  }

  static func indexableEvents() throws -> [DailySiriEvent] {
    try query(
      whereClause: "deleted_at IS NULL",
      bindings: []
    ).filter { !$0.isLms }
  }

  private static func requireNoUpdate() throws {
    guard !DailySiriUpdateRequirement.isActive else { throw DailySiriError.updateRequired }
  }

  /// A negative time would be dropped by the app and never ring (#1558).
  private static func requireValidReminder(_ minutes: Int?) throws {
    guard let minutes else { return }
    guard (0...Int(Int32.max)).contains(minutes) else { throw DailySiriError.invalidReminder }
  }

  static func requireEditable(id: String) throws {
    try requireNoUpdate()
    guard !id.hasPrefix("lms:") else { throw DailySiriError.lmsOriginalReadOnly }
    guard let event = try events(withIDs: [id]).first else { throw DailySiriError.eventNotFound }
    guard !event.isLms else { throw DailySiriError.lmsOriginalReadOnly }
  }

  static func mutationScopeLabel(id: String, entireSeries: Bool) throws -> String? {
    guard let event = try events(withIDs: [id]).first else { throw DailySiriError.eventNotFound }
    guard event.recurrenceFrequency != "none" else { return nil }
    try requireOccurrence(id: id, entireSeries: entireSeries)
    return DailySiriText.recurrenceScope(title: event.title, start: event.startAt, entireSeries: entireSeries)
  }

  /// A series found by name is its stored row, whose start is the first
  /// occurrence. "This occurrence only" needs an occurrence the user chose (#927).
  private static func requireOccurrence(id: String, entireSeries: Bool) throws {
    guard entireSeries || DailySiriOccurrenceIdentity.parse(id) != nil else {
      throw DailySiriError.occurrenceRequired
    }
  }

  /// The occurrence a repeating event stands for on [day]: the next one that
  /// starts that day or later, or the last one of a series that already ended.
  /// Same rule as `ddayTarget` in calendar_widget_service.dart.
  private static func nearestOccurrence(of event: DailySiriEvent, on day: Date) -> DailySiriEvent {
    guard event.recurrenceFrequency != "none" else { return event }
    let calendar = DailySiriCalendar.gregorian
    // Widening windows; the last one spans eight repeats of the longest period
    // (a 29 February yearly rule needs up to eight years per interval).
    for days in [1, 31, 366, 366 * 8 * max(event.recurrenceInterval, 1)] {
      guard let end = calendar.date(byAdding: .day, value: days, to: day) else { break }
      if let next = occurrences(of: event, from: day, to: end)
        .first(where: { calendar.startOfDay(for: $0.startAt) >= day }) {
        return next
      }
    }
    return occurrences(of: event, from: event.startAt.addingTimeInterval(-1), to: day).last ?? event
  }

  /// D-days nearest to today first, as the widgets show them (#1475).
  static func ddayEvents(now: Date = Date()) throws -> [DailySiriEvent] {
    let calendar = DailySiriCalendar.gregorian
    let today = calendar.startOfDay(for: now)
    func distance(_ event: DailySiriEvent) -> Int {
      abs(DailySiriCalendar.days(from: today, to: event.startAt))
    }
    let targets = try query(whereClause: "deleted_at IS NULL AND show_dday = 1", bindings: [])
      .map { nearestOccurrence(of: $0, on: today) }
      .map { (event: $0, distance: distance($0)) }
      .sorted { left, right in
        left.distance != right.distance
          ? left.distance < right.distance : left.event.startAt < right.event.startAt
      }
    return targets.prefix(10).map(\.event)
  }

  static func update(
    matching title: String,
    newTitle: String?,
    newStartAt: Date?,
    newEndAt: Date?,
    newAllDay: Bool? = nil,
    newCategory: DailySiriCategory? = nil,
    newLocation: String? = nil,
    newMemo: String? = nil,
    newURL: String? = nil,
    newWeather: String? = nil,
    reminderMinutesBefore: Int? = nil,
    showDday: Bool? = nil,
    alarmEnabled: Bool? = nil,
    entireSeries: Bool = false
  ) throws -> DailySiriEvent {
    let matches = try exactMatches(title)
    guard let event = matches.first else { throw DailySiriError.eventNotFound }
    guard matches.count == 1 else { throw DailySiriError.ambiguousEvent }
    return try update(
      event: event,
      newTitle: newTitle,
      newStartAt: newStartAt,
      newEndAt: newEndAt,
      newAllDay: newAllDay,
      newCategory: newCategory,
      newLocation: newLocation,
      newMemo: newMemo,
      newURL: newURL,
      newWeather: newWeather,
      reminderMinutesBefore: reminderMinutesBefore,
      showDday: showDday,
      alarmEnabled: alarmEnabled,
      entireSeries: entireSeries
    )
  }

  static func update(
    id: String,
    newTitle: String?,
    newStartAt: Date?,
    newEndAt: Date?,
    newAllDay: Bool? = nil,
    newCategory: DailySiriCategory? = nil,
    newLocation: String? = nil,
    newMemo: String? = nil,
    newURL: String? = nil,
    newWeather: String? = nil,
    reminderMinutesBefore: Int? = nil,
    showDday: Bool? = nil,
    alarmEnabled: Bool? = nil,
    entireSeries: Bool = false
  ) throws -> DailySiriEvent {
    guard let event = try events(withIDs: [id]).first else {
      throw DailySiriError.eventNotFound
    }
    return try update(
      event: event,
      newTitle: newTitle,
      newStartAt: newStartAt,
      newEndAt: newEndAt,
      newAllDay: newAllDay,
      newCategory: newCategory,
      newLocation: newLocation,
      newMemo: newMemo,
      newURL: newURL,
      newWeather: newWeather,
      reminderMinutesBefore: reminderMinutesBefore,
      showDday: showDday,
      alarmEnabled: alarmEnabled,
      entireSeries: entireSeries
    )
  }

  private static func update(
    event: DailySiriEvent,
    newTitle: String?,
    newStartAt: Date?,
    newEndAt: Date?,
    newAllDay: Bool?,
    newCategory: DailySiriCategory?,
    newLocation: String?,
    newMemo: String?,
    newURL: String?,
    newWeather: String?,
    reminderMinutesBefore: Int?,
    showDday: Bool?,
    alarmEnabled: Bool?,
    entireSeries: Bool = false
  ) throws -> DailySiriEvent {
    try requireNoUpdate()
    guard !event.isLms else { throw DailySiriError.lmsOriginalReadOnly }
    try requireValidReminder(reminderMinutesBefore)
    let sourceID = DailySiriOccurrenceIdentity.parse(event.id)?.sourceID ?? event.id
    let base: DailySiriEvent
    if entireSeries {
      guard let source = try events(withIDs: [sourceID]).first else { throw DailySiriError.eventNotFound }
      base = source
    } else {
      base = event
    }
    let updatedTitle = normalized(newTitle) ?? base.title
    // "Entire series" keeps the series start. Only the day difference between
    // the chosen occurrence and the new start moves it, with the new time, as
    // the app's all-occurrences edit does (#930).
    let calendar = DailySiriCalendar.gregorian
    var dayShift = 0
    let updatedStart: Date
    if entireSeries, let newStartAt {
      dayShift = DailySiriCalendar.days(from: event.startAt, to: newStartAt)
      let day = DailySiriCalendar.shift(calendar.startOfDay(for: base.startAt), days: dayShift)
      if newAllDay ?? event.allDay, newStartAt == calendar.startOfDay(for: newStartAt) {
        // That day may begin at 01:00 (#1496); the series start has its own midnight.
        updatedStart = day
      } else {
        let time = calendar.dateComponents([.hour, .minute, .second], from: newStartAt)
        updatedStart = calendar.date(
          bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: time.second ?? 0, of: day
        ) ?? newStartAt
      }
    } else {
      updatedStart = newStartAt ?? base.startAt
    }
    typealias SeriesFields = (until: Date?, exclusions: Set<String>, details: String?)
    func shiftedSeriesFields(_ source: DailySiriEvent) -> SeriesFields {
      guard dayShift != 0 else {
        return (source.recurrenceUntil, source.recurrenceExcludedDates, source.recurrenceDetails)
      }
      let limits = movedSeriesLimits(source, days: dayShift)
      return (
        limits.until,
        limits.exclusions,
        shiftedRecurrenceDetails(source.recurrenceDetails, frequency: source.recurrenceFrequency, days: dayShift)
      )
    }
    // The event keeps the length of [from, to]. An all-day event keeps its
    // calendar days: elapsed seconds differ across a daylight-saving change,
    // and a time of day on either side must not shorten the span. The days
    // are counted between dates, as the app's all-day bounds are.
    func keptEnd(lengthFrom from: Date, to: Date) -> Date {
      guard newAllDay ?? event.allDay else {
        return updatedStart.addingTimeInterval(to.timeIntervalSince(from))
      }
      let days = DailySiriCalendar.days(from: from, to: to)
      return DailySiriCalendar.shift(calendar.startOfDay(for: updatedStart), days: max(days, 1))
    }
    let updatedEnd: Date
    if let newEndAt, entireSeries, let newStartAt {
      updatedEnd = keptEnd(lengthFrom: newStartAt, to: newEndAt)
    } else if let newEndAt {
      updatedEnd = newEndAt
    } else if newStartAt != nil {
      updatedEnd = keptEnd(lengthFrom: base.startAt, to: base.endAt)
    } else {
      updatedEnd = base.endAt
    }
    guard updatedEnd > updatedStart else { throw DailySiriError.invalidTime }
    let resolvedReminders = reminderMinutesBefore.map { [$0] } ?? event.reminderMinutesBefore
    let (mutationID, series): (String, SeriesFields) = try withDatabase { database in
      try beginMutation(database)
      var committed = false
      defer { if !committed { sqlite3_exec(database, "ROLLBACK", nil, nil, nil) } }
      let target = try prepareMutation(database, event: event, entireSeries: entireSeries, deleting: false)
      // A series moved to another day moves its conditions, end and
      // exclusions by the same days; an unmoved one keeps them. They are read
      // again under the write lock so a change made meanwhile is not lost.
      let current = entireSeries ? try events(withIDs: [sourceID], database: database).first ?? base : base
      let (shiftedUntil, shiftedExclusions, shiftedDetails) = shiftedSeriesFields(current)
      var extraUpdate = ""
      var extraBindings: [Binding] = []
      if dayShift != 0 {
        if try hasEventColumn(database, name: "recurrence_anchor_day") {
          extraUpdate += ", recurrence_anchor_day = NULL"
        }
        if try hasEventColumn(database, name: "recurrence_details") {
          if let shiftedDetails {
            extraUpdate += ", recurrence_details = ?"
            extraBindings.append(.text(shiftedDetails))
          } else {
            extraUpdate += ", recurrence_details = NULL"
          }
        }
        if let shiftedUntil {
          extraUpdate += ", recurrence_until = ?"
          extraBindings.append(.integer(Int64(shiftedUntil.timeIntervalSince1970)))
        }
        extraUpdate += ", recurrence_excluded_dates = ?"
        extraBindings.append(.text(String(data: try JSONEncoder().encode(shiftedExclusions.sorted()), encoding: .utf8)!))
      }
      if let newCategory, try hasEventColumn(database, name: "sync_timestamp_details") {
        extraUpdate += ", sync_timestamp_details = ?"
        extraBindings.append(.text(try categoryIdentity(newCategory)))
      }
      let sql = """
        UPDATE event_records SET title = ?, start_at = ?, end_at = ?, all_day = ?,
          category = ?, color_value = ?, location = ?, memo = ?, url = ?, weather = ?,
          reminder_minutes_before = ?, reminder_minutes_before_list = ?,
          show_dday = ?, alarm_enabled = ?, \(nextUpdatedAt), sync_status = 'pending'\(extraUpdate)
        WHERE id = ? AND id NOT LIKE 'lms:%' \(try lmsMutationPredicate(database))
        """
      var statement: OpaquePointer?
      guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else {
        throw DailySiriError.databaseUnavailable
      }
      defer { sqlite3_finalize(statement) }
      bind(updatedTitle, to: 1, in: statement)
      sqlite3_bind_int64(statement, 2, Int64(updatedStart.timeIntervalSince1970))
      sqlite3_bind_int64(statement, 3, Int64(updatedEnd.timeIntervalSince1970))
      sqlite3_bind_int(statement, 4, (newAllDay ?? event.allDay) ? 1 : 0)
      bind(newCategory?.id ?? event.categoryID, to: 5, in: statement)
      sqlite3_bind_int64(statement, 6, newCategory?.colorValue ?? event.colorValue)
      bind(location: newLocation ?? event.location, to: 7, in: statement)
      bind(location: newMemo ?? event.memo, to: 8, in: statement)
      bind(location: newURL ?? event.url, to: 9, in: statement)
      bind(location: newWeather ?? event.weather, to: 10, in: statement)
      if let first = resolvedReminders.first {
        // The app accepts longer times than a shortcut does; keep a stored one.
        sqlite3_bind_int64(statement, 11, Int64(first))
      } else {
        sqlite3_bind_null(statement, 11)
      }
      let reminderData = try? JSONEncoder().encode(resolvedReminders)
      bind(String(data: reminderData ?? Data("[]".utf8), encoding: .utf8) ?? "[]", to: 12, in: statement)
      sqlite3_bind_int(statement, 13, (showDday ?? event.showDday) ? 1 : 0)
      sqlite3_bind_int(statement, 14, (alarmEnabled ?? event.alarmEnabled) ? 1 : 0)
      sqlite3_bind_int64(statement, 15, Int64(Date().timeIntervalSince1970))
      for (offset, binding) in extraBindings.enumerated() {
        switch binding {
        case .integer(let value): sqlite3_bind_int64(statement, Int32(16 + offset), value)
        case .text(let value): bind(value, to: Int32(16 + offset), in: statement)
        }
      }
      bind(target, to: Int32(16 + extraBindings.count), in: statement)
      guard sqlite3_step(statement) == SQLITE_DONE else { throw DailySiriError.databaseUnavailable }
      guard sqlite3_changes(database) == 1 else { throw DailySiriError.eventNotFound }
      try commitMutation(database)
      committed = true
      return (target, (shiftedUntil, shiftedExclusions, shiftedDetails))
    }
    if #available(iOS 18.0, macOS 15.0, *) {
      DailySiriSearchIndexer.scheduleRefresh()
    }
    DailySiriEventChangeSignal.post(
      eventID: mutationID,
      action: "update",
      reminderMinutesBefore: Array(Set(event.reminderMinutesBefore + resolvedReminders))
    )
    let originalID = DailySiriOccurrenceIdentity.parse(event.id)?.sourceID ?? event.id
    if originalID != mutationID {
      DailySiriEventChangeSignal.post(eventID: originalID, action: "update", reminderMinutesBefore: event.reminderMinutesBefore)
    }
    return DailySiriEvent(
      id: mutationID,
      title: updatedTitle,
      memo: newMemo ?? event.memo,
      location: newLocation ?? event.location,
      url: newURL ?? event.url,
      weather: newWeather ?? event.weather,
      startAt: updatedStart,
      endAt: updatedEnd,
      allDay: newAllDay ?? event.allDay,
      categoryID: newCategory?.id ?? event.categoryID,
      colorValue: newCategory?.colorValue ?? event.colorValue,
      reminderMinutesBefore: reminderMinutesBefore.map { [$0] } ?? event.reminderMinutesBefore,
      showDday: showDday ?? event.showDday,
      alarmEnabled: alarmEnabled ?? event.alarmEnabled,
      allDayAlarmMinutes: event.allDayAlarmMinutes,
      recurrenceFrequency: entireSeries ? event.recurrenceFrequency : "none",
      recurrenceInterval: event.recurrenceInterval,
      recurrenceUntil: entireSeries ? series.until : nil,
      recurrenceCount: entireSeries ? event.recurrenceCount : nil,
      recurrenceAnchorDay: entireSeries && dayShift == 0 ? base.recurrenceAnchorDay : nil,
      recurrenceDetails: entireSeries ? series.details : nil,
      recurrenceExcludedDates: entireSeries ? series.exclusions : []
    )
  }

  /// Exclusions and end of a series that moves by [days], as the app's
  /// `recurrenceRuleForMovedSeries`. Short months clamp a monthly or yearly
  /// date, so an excluded occurrence stays excluded in its own month or year
  /// and the last occurrence stays the last one (#1499). Everything else, and
  /// exclusions that match no occurrence, shift by [days].
  private static func movedSeriesLimits(
    _ source: DailySiriEvent, days: Int
  ) -> (until: Date?, exclusions: Set<String>) {
    let calendar = DailySiriCalendar.gregorian
    let shiftedUntil = source.recurrenceUntil.map { calendar.date(byAdding: .day, value: days, to: $0) ?? $0 }
    let shiftedExclusions = Set(source.recurrenceExcludedDates.map { shiftedDayKey($0, days: days) })
    let unit: Calendar.Component = source.recurrenceFrequency == "monthly" ? .month : .year
    let firstDay = calendar.startOfDay(for: source.startAt)
    let limits = source.recurrenceExcludedDates.compactMap { day(fromKey: $0) }
      + (source.recurrenceUntil.map { [calendar.startOfDay(for: $0)] } ?? [])
    guard days != 0,
          source.recurrenceFrequency == "monthly" || source.recurrenceFrequency == "yearly",
          let latest = limits.max(),
          let firstPeriod = calendar.dateInterval(of: unit, for: firstDay)?.start,
          let horizon = calendar.dateInterval(of: unit, for: latest)?.end,
          let newStart = calendar.date(byAdding: .day, value: days, to: firstDay) else {
      return (shiftedUntil, shiftedExclusions)
    }
    func series(startAt: Date, details: String?, anchorDay: Int?) -> DailySiriEvent {
      DailySiriEvent(
        id: source.id, title: source.title, memo: nil, location: nil, startAt: startAt,
        endAt: startAt.addingTimeInterval(source.endAt.timeIntervalSince(source.startAt)),
        allDay: source.allDay, showDday: false,
        recurrenceFrequency: source.recurrenceFrequency, recurrenceInterval: source.recurrenceInterval,
        recurrenceAnchorDay: anchorDay, recurrenceDetails: details
      )
    }
    let moved = series(startAt: newStart, details: nil, anchorDay: nil)
    func period(of day: Date) -> Int {
      let start = calendar.dateInterval(of: unit, for: day)?.start ?? day
      let elapsed = calendar.dateComponents([unit], from: firstPeriod, to: start)
      return ((unit == .month ? elapsed.month : elapsed.year) ?? 0) / max(source.recurrenceInterval, 1)
    }
    func newDay(_ period: Int) -> Date {
      period == 0 ? newStart : nextOccurrence(index: period, event: moved, calendar: calendar) ?? newStart
    }
    func dayDistance(_ from: Date, _ to: Date) -> Int {
      abs(DailySiriCalendar.days(from: from, to: to))
    }
    // The occurrences before the move, whole periods at a time.
    let unlimited = series(
      startAt: source.startAt, details: source.recurrenceDetails, anchorDay: source.recurrenceAnchorDay
    )
    let oldDays = occurrences(of: unlimited, from: firstDay, to: horizon)
      .map { calendar.startOfDay(for: $0.startAt) }
    let byPeriod = Dictionary(grouping: oldDays, by: period(of:))
    var exclusions = Set<String>()
    for key in source.recurrenceExcludedDates {
      guard let excluded = day(fromKey: key), byPeriod[period(of: excluded)]?.contains(excluded) == true else {
        exclusions.insert(shiftedDayKey(key, days: days))
        continue
      }
      // The moved series has one date per period. It stands for the old date
      // it is closest to once the move is undone.
      let target = newDay(period(of: excluded))
      let origin = calendar.date(byAdding: .day, value: -days, to: target) ?? target
      let nearest = byPeriod[period(of: excluded)]!.map { dayDistance($0, origin) }.min() ?? 0
      if dayDistance(excluded, origin) <= nearest { exclusions.insert(dayKey(target)) }
    }
    guard let oldUntil = source.recurrenceUntil, let shiftedUntil,
          let last = oldDays.last(where: { $0 <= calendar.startOfDay(for: oldUntil) }) else {
      return (shiftedUntil, exclusions)
    }
    let lastPeriod = period(of: last)
    let untilDay = calendar.startOfDay(for: shiftedUntil)
    let keepsLast = untilDay >= newDay(lastPeriod) && untilDay < newDay(lastPeriod + 1)
    return (keepsLast ? shiftedUntil : newDay(lastPeriod), exclusions)
  }

  private static func day(fromKey key: String) -> Date? {
    let parts = key.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return nil }
    return DailySiriCalendar.gregorian.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
  }

  private static func shiftedDayKey(_ key: String, days: Int) -> String {
    guard let date = day(fromKey: key),
          let shifted = DailySiriCalendar.gregorian.date(byAdding: .day, value: days, to: date) else { return key }
    return dayKey(shifted)
  }

  /// Detail conditions after the series moves by [days], as the app's
  /// `shiftRecurrenceRuleByDays`: weekly and daily weekday lists rotate, and
  /// month positions and month days go back to repeating on the new date.
  static func shiftedRecurrenceDetails(_ json: String?, frequency: String, days: Int) -> String? {
    guard let json, let data = json.data(using: .utf8),
          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          frequency == "weekly" || frequency == "daily" else { return nil }
    let codes = ["MO", "TU", "WE", "TH", "FR", "SA", "SU"]
    func rotated(_ token: String) -> String? {
      codes.firstIndex(of: String(token.uppercased().filter { $0 >= "A" && $0 <= "Z" }))
        .map { codes[((($0 + days) % 7) + 7) % 7] }
    }
    var shifted: [String: Any] = [:]
    let byDay = (object["byDay"] as? [String] ?? []).compactMap(rotated)
    if !byDay.isEmpty { shifted["byDay"] = byDay }
    if frequency == "daily", let byMonth = object["byMonth"] as? [Any], !byMonth.isEmpty {
      shifted["byMonth"] = byMonth
    }
    // A week start alone is not a condition.
    guard !shifted.isEmpty else { return nil }
    if frequency == "weekly", let weekStart = (object["weekStart"] as? String).flatMap(rotated) {
      shifted["weekStart"] = weekStart
    }
    return (try? JSONSerialization.data(withJSONObject: shifted, options: [.sortedKeys]))
      .flatMap { String(data: $0, encoding: .utf8) }
  }

  static func delete(matching title: String, entireSeries: Bool = false) throws -> DailySiriEvent {
    let matches = try exactMatches(title)
    guard let event = matches.first else { throw DailySiriError.eventNotFound }
    guard matches.count == 1 else { throw DailySiriError.ambiguousEvent }
    return try delete(event: event, entireSeries: entireSeries)
  }

  static func delete(id: String, entireSeries: Bool = false) throws -> DailySiriEvent {
    guard let event = try events(withIDs: [id]).first else {
      throw DailySiriError.eventNotFound
    }
    return try delete(event: event, entireSeries: entireSeries)
  }

  private static func delete(event: DailySiriEvent, entireSeries: Bool = false) throws -> DailySiriEvent {
    try requireNoUpdate()
    guard !event.isLms else { throw DailySiriError.lmsOriginalReadOnly }
    let sourceID = DailySiriOccurrenceIdentity.parse(event.id)?.sourceID ?? event.id
    let singleOccurrence = event.recurrenceFrequency != "none" && !entireSeries
    try withDatabase { database in
      try beginMutation(database)
      var committed = false
      defer { if !committed { sqlite3_exec(database, "ROLLBACK", nil, nil, nil) } }
      let target = try prepareMutation(database, event: event, entireSeries: entireSeries, deleting: true)
      if singleOccurrence {
        try commitMutation(database)
        committed = true
        return
      }
      let sql = "UPDATE event_records SET deleted_at = ?, \(nextUpdatedAt), sync_status = 'pending_delete' WHERE id = ? AND id NOT LIKE 'lms:%' \(try lmsMutationPredicate(database))"
      var statement: OpaquePointer?
      guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else {
        throw DailySiriError.databaseUnavailable
      }
      defer { sqlite3_finalize(statement) }
      let now = Int64(Date().timeIntervalSince1970)
      sqlite3_bind_int64(statement, 1, now)
      sqlite3_bind_int64(statement, 2, now)
      bind(target, to: 3, in: statement)
      guard sqlite3_step(statement) == SQLITE_DONE else { throw DailySiriError.databaseUnavailable }
      guard sqlite3_changes(database) == 1 else { throw DailySiriError.eventNotFound }
      try commitMutation(database)
      committed = true
    }
    if #available(iOS 18.0, macOS 15.0, *) {
      DailySiriSearchIndexer.scheduleRefresh()
    }
    DailySiriEventChangeSignal.post(
      eventID: sourceID,
      action: singleOccurrence ? "update" : "delete",
      reminderMinutesBefore: event.reminderMinutesBefore
    )
    return event
  }

  /// Now, or just after what is stored when that came from a device whose clock
  /// is ahead, as the app's `nextEventChange` (#1433).
  private static let nextUpdatedAt = "updated_at = MAX(?, updated_at + 1, created_at + 1)"

  private static func beginMutation(_ database: OpaquePointer) throws {
    guard sqlite3_exec(database, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK else {
      throw DailySiriError.databaseUnavailable
    }
  }

  private static func commitMutation(_ database: OpaquePointer) throws {
    guard sqlite3_exec(database, "COMMIT", nil, nil, nil) == SQLITE_OK else {
      throw DailySiriError.databaseUnavailable
    }
  }

  private static func prepareMutation(
    _ database: OpaquePointer, event: DailySiriEvent, entireSeries: Bool, deleting: Bool
  ) throws -> String {
    let sourceID = DailySiriOccurrenceIdentity.parse(event.id)?.sourceID ?? event.id
    guard let source = try events(withIDs: [sourceID], database: database).first,
          !source.isLms, !source.isHoliday else { throw DailySiriError.eventNotFound }
    if source.recurrenceFrequency == "none" {
      guard event.id == sourceID else { throw DailySiriError.eventNotFound }
      return sourceID
    }
    try requireOccurrence(id: event.id, entireSeries: entireSeries)
    if entireSeries { return sourceID }
    let occurrenceID = DailySiriOccurrenceIdentity.make(sourceID: sourceID, start: event.startAt)
    guard let occurrence = try events(withIDs: [occurrenceID], database: database).first else {
      throw DailySiriError.eventNotFound
    }
    var exclusions = source.recurrenceExcludedDates
    exclusions.insert(dayKey(occurrence.startAt))
    let encoded = String(data: try JSONEncoder().encode(exclusions.sorted()), encoding: .utf8)!
    var statement: OpaquePointer?
    let sql = "UPDATE event_records SET recurrence_excluded_dates = ?, \(nextUpdatedAt), sync_status = 'pending' WHERE id = ? AND deleted_at IS NULL"
    guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { throw DailySiriError.databaseUnavailable }
    bind(encoded, to: 1, in: statement)
    sqlite3_bind_int64(statement, 2, Int64(Date().timeIntervalSince1970))
    bind(sourceID, to: 3, in: statement)
    let status = sqlite3_step(statement)
    sqlite3_finalize(statement)
    guard status == SQLITE_DONE, sqlite3_changes(database) == 1 else { throw DailySiriError.databaseUnavailable }
    let isEmpty = !hasOccurrence(source, excluding: exclusions)
    // After the clone below, which copies this row.
    func deleteIfEmpty() throws {
      guard isEmpty else { return }
      let sql = "UPDATE event_records SET deleted_at = ?, sync_status = 'pending_delete' WHERE id = ?"
      guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { throw DailySiriError.databaseUnavailable }
      sqlite3_bind_int64(statement, 1, Int64(Date().timeIntervalSince1970))
      bind(sourceID, to: 2, in: statement)
      let status = sqlite3_step(statement)
      sqlite3_finalize(statement)
      guard status == SQLITE_DONE else { throw DailySiriError.databaseUnavailable }
    }
    if deleting {
      try deleteIfEmpty()
      return sourceID
    }

    // Copy all native/Flutter fields (including completion and future columns).
    var columns: [String] = []
    guard sqlite3_prepare_v2(database, "PRAGMA table_info(event_records)", -1, &statement, nil) == SQLITE_OK else { throw DailySiriError.databaseUnavailable }
    var schemaStatus = sqlite3_step(statement)
    while schemaStatus == SQLITE_ROW {
      columns.append(string(statement, 1))
      schemaStatus = sqlite3_step(statement)
    }
    sqlite3_finalize(statement)
    guard schemaStatus == SQLITE_DONE else { throw DailySiriError.databaseUnavailable }
    func quoted(_ column: String) -> String { "\"" + column.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
    let newID = UUID().uuidString
    let copied = columns.map { column -> String in
      switch column {
      case "id": return "?"
      case "start_at": return String(Int64(occurrence.startAt.timeIntervalSince1970))
      case "end_at": return String(Int64(occurrence.endAt.timeIntervalSince1970))
      case "recurrence_frequency": return "'none'"
      case "recurrence_interval": return "1"
      case "recurrence_until", "recurrence_count": return "NULL"
      case "recurrence_excluded_dates": return "'[]'"
      case "sync_status": return "'pending'"
      default: return quoted(column)
      }
    }
    let clone = "INSERT INTO event_records (" + columns.map(quoted).joined(separator: ",") + ") SELECT " + copied.joined(separator: ",") + " FROM event_records WHERE id = ?"
    guard sqlite3_prepare_v2(database, clone, -1, &statement, nil) == SQLITE_OK else { throw DailySiriError.databaseUnavailable }
    bind(newID, to: 1, in: statement)
    bind(sourceID, to: 2, in: statement)
    let inserted = sqlite3_step(statement)
    sqlite3_finalize(statement)
    guard inserted == SQLITE_DONE, sqlite3_changes(database) == 1 else { throw DailySiriError.databaseUnavailable }
    try deleteIfEmpty()
    return newID
  }

  /// Whether a series still has a date that is not excluded, as the app's
  /// `seriesHasOccurrence` (#1501).
  private static func hasOccurrence(_ source: DailySiriEvent, excluding exclusions: Set<String>) -> Bool {
    if source.recurrenceCount == nil && source.recurrenceUntil == nil { return true }
    // One date more than there are exclusions settles it.
    let first = DailySiriEvent(
      id: source.id, title: source.title, memo: nil, location: nil, startAt: source.startAt,
      endAt: source.endAt, allDay: source.allDay, showDday: false,
      recurrenceFrequency: source.recurrenceFrequency, recurrenceInterval: source.recurrenceInterval,
      recurrenceUntil: source.recurrenceUntil,
      recurrenceCount: min(source.recurrenceCount ?? .max, exclusions.count + 1),
      recurrenceAnchorDay: source.recurrenceAnchorDay, recurrenceDetails: source.recurrenceDetails,
      recurrenceExcludedDates: exclusions
    )
    let end = source.recurrenceUntil.flatMap { Calendar.current.date(byAdding: .day, value: 1, to: $0) } ?? .distantFuture
    return !occurrences(of: first, from: .distantPast, to: end).isEmpty
  }

  private enum Binding {
    case integer(Int64)
    case text(String)
  }

  private static func exactMatches(_ title: String) throws -> [DailySiriEvent] {
    try query(
      whereClause: "deleted_at IS NULL AND title = ? COLLATE NOCASE",
      bindings: [.text(title)],
      limit: 2
    )
  }

  private static func query(
    whereClause: String,
    bindings: [Binding],
    limit: Int? = nil,
    database: OpaquePointer? = nil
  ) throws -> [DailySiriEvent] {
    try withDatabase(database) { database in
      let visibility = lmsVisibility()
      let metadataColumn = try hasLmsMetadataColumn(database) ? "lms_metadata" : "NULL"
      let anchorColumn = try hasEventColumn(database, name: "recurrence_anchor_day") ? "recurrence_anchor_day" : "NULL"
      let detailsColumn = try hasEventColumn(database, name: "recurrence_details") ? "recurrence_details" : "NULL"
      let sql = """
        SELECT id, title, memo, location, url, weather, start_at, end_at,
          all_day, category, color_value, reminder_minutes_before_list,
          show_dday, alarm_enabled, all_day_alarm_minutes,
          recurrence_frequency, recurrence_interval, recurrence_until,
          recurrence_count, recurrence_excluded_dates, \(metadataColumn), \(anchorColumn), \(detailsColumn)
        FROM event_records WHERE \(whereClause) ORDER BY start_at ASC
        """
      var statement: OpaquePointer?
      guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else {
        throw DailySiriError.databaseUnavailable
      }
      defer { sqlite3_finalize(statement) }
      for (offset, binding) in bindings.enumerated() {
        switch binding {
        case .integer(let value): sqlite3_bind_int64(statement, Int32(offset + 1), value)
        case .text(let value): bind(value, to: Int32(offset + 1), in: statement)
        }
      }
      var events: [DailySiriEvent] = []
      var stepStatus = SQLITE_DONE
      var reachedLimit = false
      while true {
        stepStatus = sqlite3_step(statement)
        if stepStatus != SQLITE_ROW { break }
        let id = string(statement, 0)
        let metadata = optionalString(statement, 20)
        guard visibility.allows(id: id, metadata: metadata) else { continue }
        events.append(
          DailySiriEvent(
            id: id,
            title: string(statement, 1),
            memo: optionalString(statement, 2),
            location: optionalString(statement, 3),
            url: optionalString(statement, 4),
            weather: optionalString(statement, 5),
            startAt: Date(timeIntervalSince1970: TimeInterval(sqlite3_column_int64(statement, 6))),
            endAt: Date(timeIntervalSince1970: TimeInterval(sqlite3_column_int64(statement, 7))),
            allDay: sqlite3_column_int(statement, 8) == 1,
            categoryID: string(statement, 9),
            colorValue: sqlite3_column_int64(statement, 10),
            reminderMinutesBefore: integerList(optionalString(statement, 11)),
            showDday: sqlite3_column_int(statement, 12) == 1,
            alarmEnabled: sqlite3_column_int(statement, 13) == 1,
            allDayAlarmMinutes: Int(sqlite3_column_int(statement, 14)),
            isLms: DailySiriLmsVisibility.isLms(id: id, metadata: metadata),
            recurrenceFrequency: string(statement, 15),
            recurrenceInterval: max(Int(sqlite3_column_int(statement, 16)), 1),
            recurrenceUntil: optionalDate(statement, 17),
            recurrenceCount: optionalInt(statement, 18),
            recurrenceAnchorDay: optionalInt(statement, 21),
            recurrenceDetails: optionalString(statement, 22),
            recurrenceExcludedDates: excludedDates(optionalString(statement, 19))
          )
        )
        // Apply limits after authorization, so hidden LMS rows cannot consume
        // the ordinary event search result limit.
        if let limit, events.count >= limit { reachedLimit = true; break }
      }
      // A failed step (BUSY, IOERR, ...) is not "no more rows": never hand back
      // an empty or partial list as if the whole table had been read.
      guard reachedLimit || stepStatus == SQLITE_DONE else { throw DailySiriError.databaseUnavailable }
      if visibility != lmsVisibility() { events.removeAll { $0.isLms } }
      return events
    }
  }

  private static func hasLmsMetadataColumn(_ database: OpaquePointer) throws -> Bool {
    try hasEventColumn(database, name: "lms_metadata")
  }

  private static func hasEventColumn(_ database: OpaquePointer, name: String) throws -> Bool {
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(database, "PRAGMA table_info(event_records)", -1, &statement, nil) == SQLITE_OK else {
      throw DailySiriError.databaseUnavailable
    }
    defer { sqlite3_finalize(statement) }
    var status = sqlite3_step(statement)
    while status == SQLITE_ROW {
      if string(statement, 1) == name { return true }
      status = sqlite3_step(statement)
    }
    // A failed schema read must not be reported as "column does not exist".
    guard status == SQLITE_DONE else { throw DailySiriError.databaseUnavailable }
    return false
  }

  private static func lmsMutationPredicate(_ database: OpaquePointer) throws -> String {
    try hasLmsMetadataColumn(database) ? "AND lms_metadata IS NULL" : ""
  }

  private static func lmsVisibility() -> DailySiriLmsVisibility {
    var owner: String?
    if let accountJSON = UserDefaults.standard.string(forKey: "flutter.dailyAccount"),
       let data = accountJSON.data(using: .utf8),
       let account = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
       let google = account["googleAccount"] as? [String: Any] {
      owner = google["email"] as? String
    }
    var snapshot: [String: Any]?
    if let url = DailySharedStore.directory(FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: DailySiriLogStore.appGroup
    ))?.appendingPathComponent("daily-widget-snapshot.json"),
       let data = try? Data(contentsOf: url) {
      snapshot = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
    return DailySiriLmsVisibility(ownerID: owner, snapshot: snapshot)
  }

  private static func withDatabase<T>(_ existing: OpaquePointer? = nil, _ operation: (OpaquePointer) throws -> T) throws -> T {
    if let existing { return try operation(existing) }
    guard let url = databaseURL(), FileManager.default.fileExists(atPath: url.path) else {
      throw DailySiriError.databaseUnavailable
    }
    var database: OpaquePointer?
    guard sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
          let database else {
      throw DailySiriError.databaseUnavailable
    }
    defer { sqlite3_close(database) }
    sqlite3_busy_timeout(database, 5000)
    return try operation(database)
  }

  private static func databaseURL() -> URL? {
    guard var directory = FileManager.default.urls(
      for: .applicationSupportDirectory,
      in: .userDomainMask
    ).first else { return nil }
    #if os(macOS)
    directory.appendPathComponent(Bundle.main.bundleIdentifier ?? "com.littlebit0.daily", isDirectory: true)
    #endif
    return directory.appendingPathComponent("daily.sqlite")
  }

  private static func normalized(_ value: String?) -> String? {
    guard let value else { return nil }
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }

  private static func bind(_ value: String, to index: Int32, in statement: OpaquePointer?) {
    sqlite3_bind_text(statement, index, value, -1, dailySQLiteTransient)
  }

  private static func bind(location value: String?, to index: Int32, in statement: OpaquePointer?) {
    if let value { bind(value, to: index, in: statement) } else { sqlite3_bind_null(statement, index) }
  }

  private static func string(_ statement: OpaquePointer?, _ column: Int32) -> String {
    guard let value = sqlite3_column_text(statement, column) else { return "" }
    return String(cString: value)
  }

  private static func optionalString(_ statement: OpaquePointer?, _ column: Int32) -> String? {
    sqlite3_column_type(statement, column) == SQLITE_NULL ? nil : string(statement, column)
  }

  private static func optionalDate(_ statement: OpaquePointer?, _ column: Int32) -> Date? {
    guard sqlite3_column_type(statement, column) != SQLITE_NULL else { return nil }
    return Date(timeIntervalSince1970: TimeInterval(sqlite3_column_int64(statement, column)))
  }

  private static func optionalInt(_ statement: OpaquePointer?, _ column: Int32) -> Int? {
    guard sqlite3_column_type(statement, column) != SQLITE_NULL else { return nil }
    return Int(sqlite3_column_int(statement, column))
  }

  private static func excludedDates(_ json: String?) -> Set<String> {
    guard let json, let data = json.data(using: .utf8),
          let values = try? JSONDecoder().decode([String].self, from: data) else {
      return []
    }
    return Set(values.compactMap { value in
      guard value.count >= 10 else { return nil }
      return String(value.prefix(10))
    })
  }

  private static func integerList(_ json: String?) -> [Int] {
    guard let json, let data = json.data(using: .utf8),
          let values = try? JSONDecoder().decode([Int].self, from: data) else {
      return []
    }
    return values
  }

  private static func occurrences(
    of event: DailySiriEvent,
    from rangeStart: Date,
    to rangeEnd: Date
  ) -> [DailySiriEvent] {
    guard event.recurrenceFrequency != "none" else {
      // A deadline has no length: due at 00:00 it belongs to that day, while an
      // event that merely ends at 00:00 does not (#1418).
      let isDeadline = event.startAt == event.endAt && event.startAt >= rangeStart
      return event.startAt < rangeEnd && (event.endAt > rangeStart || isDeadline) ? [event] : []
    }
    let calendar = DailySiriCalendar.gregorian
    let duration = event.endAt.timeIntervalSince(event.startAt)
    var start = event.startAt
    var occurrenceIndex = 0
    var result: [DailySiriEvent] = []
    // Rules with BYDAY/BYMONTHDAY/BYMONTH/BYSETPOS list their dates period by period.
    let detailedStarts = recurrenceDetails(event.recurrenceDetails).map {
      detailedOccurrenceStarts(of: event, details: $0, before: rangeEnd, calendar: calendar)
    }
    while start < rangeEnd && occurrenceIndex < 100_000 {
      if let count = event.recurrenceCount, occurrenceIndex >= count { break }
      if let until = event.recurrenceUntil, calendar.startOfDay(for: start) > calendar.startOfDay(for: until) { break }
      // An all-day occurrence keeps its calendar days, as the app does: a day of
      // 23 or 25 hours (daylight saving) is still one day (#1349).
      let occurrenceEnd = event.allDay
        ? DailySiriCalendar.shift(event.endAt, days: DailySiriCalendar.days(from: event.startAt, to: start))
        : start.addingTimeInterval(duration)
      if occurrenceEnd > rangeStart &&
          !event.recurrenceExcludedDates.contains(dayKey(start)) {
        result.append(
          DailySiriEvent(
            id: DailySiriOccurrenceIdentity.make(sourceID: event.id, start: start),
            title: event.title,
            memo: event.memo,
            location: event.location,
            url: event.url,
            weather: event.weather,
            startAt: start,
            endAt: occurrenceEnd,
            allDay: event.allDay,
            categoryID: event.categoryID,
            colorValue: event.colorValue,
            reminderMinutesBefore: event.reminderMinutesBefore,
            showDday: event.showDday,
            alarmEnabled: event.alarmEnabled,
            allDayAlarmMinutes: event.allDayAlarmMinutes,
            isHoliday: event.isHoliday,
            isLms: event.isLms,
            recurrenceFrequency: event.recurrenceFrequency,
            recurrenceInterval: event.recurrenceInterval,
            recurrenceUntil: event.recurrenceUntil,
            recurrenceCount: event.recurrenceCount,
            recurrenceAnchorDay: event.recurrenceAnchorDay,
            recurrenceDetails: event.recurrenceDetails,
            recurrenceExcludedDates: event.recurrenceExcludedDates
          )
        )
      }
      occurrenceIndex += 1
      let nextStart: Date? = detailedStarts == nil
        ? nextOccurrence(index: occurrenceIndex, event: event, calendar: calendar)
        : (occurrenceIndex < detailedStarts!.count ? detailedStarts![occurrenceIndex] : nil)
      guard let next = nextStart, next > start else { break }
      start = next
    }
    return result
  }

  // MARK: Rules with BYDAY / BYMONTHDAY / BYMONTH / BYSETPOS
  // Must produce the same dates as Dart's RecurrenceExpander (shared fixture
  // test/fixtures/recurrence_detail_cases.json).

  private struct RecurrenceDetails {
    var byDay: [(ordinal: Int?, weekday: Int)]
    var byMonthDay: [Int]
    var byMonth: [Int]
    var bySetPos: [Int]
    /// Calendar weekday a weekly period begins on; nil means the start weekday.
    var weekStart: Int?
  }

  private static func recurrenceDetails(_ json: String?) -> RecurrenceDetails? {
    guard let json = json, let data = json.data(using: .utf8),
          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      return nil
    }
    // Calendar weekday numbers: 1 = Sunday ... 7 = Saturday.
    let codes: [String: Int] = ["SU": 1, "MO": 2, "TU": 3, "WE": 4, "TH": 5, "FR": 6, "SA": 7]
    var days: [(ordinal: Int?, weekday: Int)] = []
    for token in (object["byDay"] as? [String] ?? []) {
      let upper = token.uppercased()
      guard upper.count >= 2, let weekday = codes[String(upper.suffix(2))] else { continue }
      let prefix = String(upper.dropLast(2))
      days.append((prefix.isEmpty ? nil : Int(prefix), weekday))
    }
    func ints(_ key: String) -> [Int] {
      (object[key] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.intValue }
    }
    let details = RecurrenceDetails(
      byDay: days, byMonthDay: ints("byMonthDay"), byMonth: ints("byMonth"), bySetPos: ints("bySetPos"),
      weekStart: (object["weekStart"] as? String).flatMap { codes[$0.uppercased()] }
    )
    return days.isEmpty && details.byMonthDay.isEmpty && details.byMonth.isEmpty && details.bySetPos.isEmpty
      ? nil : details
  }

  /// Occurrence starts, oldest first; the event start is always the first one.
  private static func detailedOccurrenceStarts(
    of event: DailySiriEvent,
    details: RecurrenceDetails,
    before rangeEnd: Date,
    calendar: Calendar
  ) -> [Date] {
    // Held to a size that can be multiplied below: ten thousand years of days.
    let interval = min(max(event.recurrenceInterval, 1), 3_700_000)
    let start = event.startAt
    let startParts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .nanosecond], from: start)
    let startDay = calendar.startOfDay(for: start)
    func firstOfMonth(_ year: Int, _ month: Int) -> Date {
      calendar.date(from: DateComponents(year: year, month: month, day: 1))!
    }
    func daysIn(_ year: Int, _ month: Int) -> Int {
      calendar.range(of: .day, in: .month, for: firstOfMonth(year, month))!.count
    }
    func weekday(_ year: Int, _ month: Int, _ day: Int) -> Int {
      calendar.component(.weekday, from: calendar.date(from: DateComponents(year: year, month: month, day: day))!)
    }
    func at(_ year: Int, _ month: Int, _ day: Int) -> Date? {
      var parts = startParts
      parts.year = year; parts.month = month; parts.day = day
      return calendar.date(from: parts)
    }
    func monthDays(_ year: Int, _ month: Int, applySetPos: Bool = true) -> [Int] {
      let length = daysIn(year, month)
      var fromMonthDay: Set<Int>?
      if !details.byMonthDay.isEmpty {
        fromMonthDay = Set(details.byMonthDay.compactMap { day -> Int? in
          if day > 0 && day <= length { return day }
          if day < 0 && length + day + 1 >= 1 { return length + day + 1 }
          return nil
        })
      }
      var fromWeekday: Set<Int>?
      if !details.byDay.isEmpty {
        var days = Set<Int>()
        for token in details.byDay {
          let matching = (1...length).filter { weekday(year, month, $0) == token.weekday }
          if let ordinal = token.ordinal {
            if ordinal > 0 && ordinal <= matching.count { days.insert(matching[ordinal - 1]) }
            else if ordinal < 0 && -ordinal <= matching.count { days.insert(matching[matching.count + ordinal]) }
          } else {
            days.formUnion(matching)
          }
        }
        fromWeekday = days
      }
      var days: Set<Int>
      if let a = fromMonthDay, let b = fromWeekday { days = a.intersection(b) }
      else if let a = fromMonthDay ?? fromWeekday { days = a }
      else {
        let day = event.recurrenceAnchorDay ?? startParts.day!
        days = day <= length ? [day] : []
      }
      let sorted = days.sorted()
      if !applySetPos || details.bySetPos.isEmpty { return sorted }
      var picked = Set<Int>()
      for position in details.bySetPos {
        if position > 0 && position <= sorted.count { picked.insert(sorted[position - 1]) }
        else if position < 0 && -position <= sorted.count { picked.insert(sorted[sorted.count + position]) }
      }
      return picked.sorted()
    }
    // BYSETPOS selects within a whole week or year, not within each month.
    func selectPositions(_ dates: [(Int, Int, Int)]) -> [(Int, Int, Int)] {
      if details.bySetPos.isEmpty { return dates }
      var picked = Set<Int>()
      for position in details.bySetPos {
        if position > 0 && position <= dates.count { picked.insert(position - 1) }
        else if position < 0 && -position <= dates.count { picked.insert(dates.count + position) }
      }
      return picked.sorted().map { dates[$0] }
    }
    let wantedWeekdays = Set(details.byDay.map { $0.weekday })
    var result = [start]
    for period in 0..<20_000 {
      var candidates: [(Int, Int, Int)] = []
      var periodStart: Date
      switch event.recurrenceFrequency {
      case "daily":
        guard let day = calendar.date(byAdding: .day, value: period * interval, to: startDay) else { return result }
        periodStart = day
        let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: day)
        let monthMatches = details.byMonth.isEmpty || details.byMonth.contains(parts.month!)
        let weekdayMatches = wantedWeekdays.isEmpty || wantedWeekdays.contains(parts.weekday!)
        var dayMatches = true
        if !details.byMonthDay.isEmpty {
          let length = daysIn(parts.year!, parts.month!)
          dayMatches = details.byMonthDay.contains { ($0 > 0 ? $0 : length + $0 + 1) == parts.day! }
        }
        if monthMatches && weekdayMatches && dayMatches { candidates.append((parts.year!, parts.month!, parts.day!)) }
      case "weekly":
        // A week runs from the rule's week start (default: the start weekday),
        // matching the Dart expander.
        let startWeekday = calendar.component(.weekday, from: start)
        // Apps up to 4.1.0 drop weekStart; a split also excludes its first
        // period day before the start (Dart RecurrenceRule.weekStartFor).
        let markedWeekStart = (1..<7).lazy.compactMap { back -> Int? in
          guard let day = calendar.date(byAdding: .day, value: -back, to: startDay),
                event.recurrenceExcludedDates.contains(dayKey(day)) else { return nil }
          return calendar.component(.weekday, from: day)
        }.first
        let backDays = (startWeekday - (details.weekStart ?? markedWeekStart ?? startWeekday) + 7) % 7
        guard let weekStart = calendar.date(byAdding: .day, value: -backDays + 7 * interval * period, to: startDay) else { return result }
        periodStart = weekStart
        let wanted = wantedWeekdays.isEmpty ? [calendar.component(.weekday, from: start)] : wantedWeekdays
        for offset in 0..<7 {
          guard let day = calendar.date(byAdding: .day, value: offset, to: weekStart) else { continue }
          let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: day)
          if wanted.contains(parts.weekday!) && (details.byMonth.isEmpty || details.byMonth.contains(parts.month!)) {
            candidates.append((parts.year!, parts.month!, parts.day!))
          }
        }
        candidates = selectPositions(candidates)
      case "monthly":
        guard let month = calendar.date(byAdding: .month, value: period * interval, to: firstOfMonth(startParts.year!, startParts.month!)) else { return result }
        periodStart = month
        let parts = calendar.dateComponents([.year, .month], from: month)
        if details.byMonth.isEmpty || details.byMonth.contains(parts.month!) {
          for day in monthDays(parts.year!, parts.month!) { candidates.append((parts.year!, parts.month!, day)) }
        }
      case "yearly":
        let year = startParts.year! + period * interval
        periodStart = firstOfMonth(year, 1)
        // BYMONTHDAY alone (RFC 5545) applies to every month of the year.
        let months = !details.byMonth.isEmpty ? details.byMonth.sorted()
          : !details.byMonthDay.isEmpty ? Array(1...12) : [startParts.month!]
        for month in months where month >= 1 && month <= 12 {
          for day in monthDays(year, month, applySetPos: false) { candidates.append((year, month, day)) }
        }
        candidates = selectPositions(candidates)
      default:
        return result
      }
      if periodStart >= rangeEnd { break }
      for (year, month, day) in candidates {
        guard let date = at(year, month, day), calendar.startOfDay(for: date) > startDay else { continue }
        result.append(date)
      }
    }
    return result
  }

  private static func nextOccurrence(
    index: Int,
    event: DailySiriEvent,
    calendar: Calendar
  ) -> Date? {
    let product = max(event.recurrenceInterval, 1).multipliedReportingOverflow(by: index)
    guard !product.overflow else { return nil }
    let interval = product.partialValue
    let date = event.startAt
    switch event.recurrenceFrequency {
    case "daily": return calendar.date(byAdding: .day, value: interval, to: date)
    case "weekly": return calendar.date(byAdding: .weekOfYear, value: interval, to: date)
    case "monthly", "yearly":
      let component: Calendar.Component = event.recurrenceFrequency == "monthly" ? .month : .year
      guard let target = calendar.date(byAdding: component, value: interval, to: date),
            let days = calendar.range(of: .day, in: .month, for: target) else { return nil }
      var parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .nanosecond], from: target)
      parts.day = min(max(event.recurrenceAnchorDay ?? calendar.component(.day, from: date), 1), days.count)
      return calendar.date(from: parts)
    default: return nil
    }
  }

  private static func dayKey(_ date: Date) -> String {
    let parts = DailySiriCalendar.gregorian.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
  }
}

@available(iOS 16.0, macOS 13.0, *)
struct DailyEventQuery: EntityStringQuery {
  func entities(for identifiers: [DailyEventEntity.ID]) async throws -> [DailyEventEntity] {
    try DailySiriDatabase.events(withIDs: identifiers).map(DailyEventEntity.init)
  }

  func entities(matching string: String) async throws -> [DailyEventEntity] {
    try DailySiriDatabase.searchEditable(string).map(DailyEventEntity.init)
  }

  func suggestedEntities() async throws -> [DailyEventEntity] {
    try DailySiriDatabase.suggestedEvents().map(DailyEventEntity.init)
  }
}

@available(iOS 16.0, macOS 13.0, *)
struct DailyEventEntity: AppEntity {
  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Daily event"
  static var defaultQuery = DailyEventQuery()

  let id: String
  @Property(title: "Title") var title: String
  @Property(title: "Start") var startAt: Date
  @Property(title: "End") var endAt: Date
  @Property(title: "Location") var location: String?
  @Property(title: "Notes") var memo: String?
  @Property(title: "All-day") var allDay: Bool

  var displayRepresentation: DisplayRepresentation {
    DisplayRepresentation(
      title: "\(title)",
      subtitle: "\(startAt.formatted(date: .abbreviated, time: .shortened))"
    )
  }

  fileprivate init(_ event: DailySiriEvent) {
    id = event.id
    title = event.title
    startAt = event.startAt
    endAt = event.endAt
    location = event.location
    memo = event.memo
    allDay = event.allDay
  }
}

@available(iOS 18.0, macOS 15.0, *)
extension DailyEventEntity: IndexedEntity {
  var attributeSet: CSSearchableItemAttributeSet {
    let attributes = defaultAttributeSet
    attributes.title = title
    attributes.contentDescription = [memo, location]
      .compactMap { $0 }
      .filter { !$0.isEmpty }
      .joined(separator: " · ")
    attributes.startDate = startAt
    attributes.endDate = endAt
    attributes.allDay = NSNumber(value: allDay)
    attributes.namedLocation = location
    attributes.keywords = [
      "Daily", "DailyCalendar", "calendar", "event", "일정", "캘린더",
    ]
    return attributes
  }
}

@available(iOS 18.0, macOS 15.0, *)
actor DailySiriSearchIndexer {
  static let shared = DailySiriSearchIndexer()

  private let index = CSSearchableIndex(name: "com.littlebit0.daily.events")
  private var pendingRefresh: Task<Void, Never>?

  nonisolated static func scheduleRefresh() {
    Task { await shared.schedule() }
  }

  private func schedule() {
    pendingRefresh?.cancel()
    pendingRefresh = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(500))
      guard !Task.isCancelled else { return }
      await self?.refresh()
    }
  }

  private func refresh() async {
    do {
      let entities = try DailySiriDatabase.indexableEvents().map(DailyEventEntity.init)
      try await index.deleteAppEntities(ofType: DailyEventEntity.self)
      if !entities.isEmpty {
        try await index.indexAppEntities(entities, priority: 5)
      }
    } catch {
      NSLog("[DailySiri] Spotlight event indexing failed: \(error.localizedDescription)")
    }
  }
}

@available(iOS 16.0, macOS 13.0, *)
enum DailySiriAction: String, AppEnum {
  case yesterday
  case today
  case tomorrow
  case date
  case next
  case search
  case dday
  case add
  case update
  case delete

  static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Daily action")
  static var caseDisplayRepresentations: [DailySiriAction: DisplayRepresentation] = [
    .yesterday: DisplayRepresentation(title: "Yesterday's events"),
    .today: DisplayRepresentation(title: "Today's events"),
    .tomorrow: DisplayRepresentation(title: "Tomorrow's events"),
    .date: DisplayRepresentation(title: "Events on a date"),
    .next: DisplayRepresentation(title: "Next event"),
    .search: DisplayRepresentation(title: "Search events"),
    .dday: DisplayRepresentation(title: "D-day events"),
    .add: DisplayRepresentation(title: "Add an event"),
    .update: DisplayRepresentation(title: "Update an event"),
    .delete: DisplayRepresentation(title: "Delete an event"),
  ]
}

// BEGIN SIRI COMMAND CLASSIFIER
@available(iOS 16.0, macOS 13.0, *)
enum DailySiriCommandClassifier {
  static func classify(_ value: String?) -> DailySiriAction? {
    guard let command = value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
          !command.isEmpty else { return nil }

    // Mutating actions take precedence so a phrase such as "내일 일정 삭제" can
    // never be downgraded to a read-only tomorrow query.
    // A refused verb ("삭제하지 마", "don't delete") or one that only describes
    // an event ("취소된 수업", "등록금") is not a request to change anything.
    // Nor is one inside a question ("내일 추가 근무 있어?") (#1494).
    var refused = false
    func requests(_ verbs: [String]) -> Bool {
      let found = requestedVerb(in: command, verbs)
      refused = refused || found.refused
      return found.requested
    }
    if requests(["삭제", "지워", "지우기", "없애", "취소", "delete", "remove"]) {
      return .delete
    }
    // "reschedule" changes an existing event; it must not match the verb "schedule".
    if requests(["수정", "변경", "바꿔", "고쳐", "update", "edit", "change", "reschedule"]) {
      return .update
    }
    if requests(["추가", "등록", "만들", "생성", "잡아", "add", "create"]) || schedulesSomething(command) {
      return .add
    }
    // Japanese and Traditional Chinese are only read here. A request to change
    // something must not be answered with a list of events (#1498).
    if asksForUnsupportedChange(command) { return nil }
    if containsAny(command, [
      "검색", "찾아", "찾기", "search", "find", "検索", "探し", "探す", "搜尋", "搜索", "查找", "尋找",
    ]) {
      return .search
    }
    // "내일 일정 삭제하지 마" must not turn into reading tomorrow's events.
    if refused { return nil }
    if containsAny(command, ["d-day", "d day", "dday", "디데이"]) {
      return .dday
    }
    if containsAny(command, ["다음 일정", "가장 가까운", "다가오는", "예정된 다음", "next event", "what's next",
                             "次の予定", "次の用事", "次の日程", "次のスケジュール", "次のイベント", "直近の予定",
                             "下一個行程", "下個行程", "下一項行程", "下一個日程", "下一個活動", "接下來的行程"]) {
      return .next
    }
    if containsAny(command, ["어제", "yesterday", "昨日", "きのう", "昨天"]) {
      return .yesterday
    }
    if containsAny(command, ["내일", "tomorrow", "明日", "あした", "明天"]) {
      return .tomorrow
    }
    if containsAny(command, ["오늘", "today", "今日", "本日", "きょう", "今天"]) {
      return .today
    }
    if containsAny(command, ["지정 날짜", "특정 날짜", "날짜별", "그날", "on a date", "specific date"]) {
      return .date
    }
    return nil
  }

  private static let mutationWordsNotSupported = [
    "削除", "消して", "消す", "取り消", "取消", "キャンセル", "追加", "登録", "作成", "作って", "入れて",
    "変更", "修正", "編集", "更新", "移動", "ずらし",
    "刪除", "刪掉", "移除", "新增", "加入", "增加", "添加", "建立", "修改", "更改", "變更", "編輯",
    "改到", "改成", "移到", "調整",
  ]

  /// Whether a Japanese or Chinese sentence asks for a change. A word that is
  /// part of a name does not: 昨日の登録説明会, キャンセル料の予定を検索,
  /// 搜尋取消費的行程. In doubt it does, so that no list answers a request.
  private static func asksForUnsupportedChange(_ command: String) -> Bool {
    func matches(_ text: String, _ pattern: String) -> Bool {
      text.range(of: pattern, options: .regularExpression) != nil
    }
    let isJapanese = matches(command, #"[ぁ-ゖァ-ヺ]|検索"#)
    let namedByWhatFollows = isJapanese
      ? #"^(?:[\p{Han}ァ-ヺー]|の(?!お願|依頼|希望))(?<!^[今明昨来午])(?<!^[一二三四五六七八九十月火水木金土日])"#
      : #"^\p{Han}(?<!^[掉吧了到成為给給])"#
    for word in mutationWordsNotSupported {
      var searchRange = command.startIndex..<command.endIndex
      while let found = command.range(of: word, range: searchRange) {
        searchRange = found.upperBound..<command.endIndex
        let before = String(command[..<found.lowerBound])
        let after = String(command[found.upperBound...])
        let isName: Bool
        if !matches(after, namedByWhatFollows) {
          isName = false
        } else if isJapanese {
          isName = !matches(before, #"[をにへ]\s*$"#) && !matches(after, #"^(?:希望|依頼|可能|必要)"#)
        } else {
          // 刪除今天的行程 has the same shape as a name, so it needs a word
          // before it that takes a name.
          isName = !matches(before, "[把將]") && !matches(after, "^一下") &&
            matches(before, #"(?:的|(?:搜尋|搜索|查找|尋找)(?:[^並并再後后和,，、]*))$"#)
        }
        if !isName { return true }
      }
    }
    return false
  }

  /// What to look for, without the words that ask for a search.
  static func searchQuery(from value: String?) -> String? {
    guard var command = value else { return nil }
    let removable = [
      "시그널", "데일리", "daily", "일정", "스케줄", "검색해줘", "검색", "찾아줘", "찾아", "찾기",
      "search", "find", "please", "해줘", "해주세요",
    ]
    for token in removable {
      command = command.replacingOccurrences(of: token, with: "", options: [.caseInsensitive])
    }
    for pattern in [
      // 歯医者の予定を検索して, 予定から歯医者を探してください
      #"(?:の)?(?:(?:予定|スケジュール|イベント|日程)(?:を|の|で)?|を)?\s*(?:検索|探し|探す)(?:を)?(?:して|て)?(?:ください|下さい|ほしい|欲しい)?[。！!？?]*\s*$"#,
      #"^\s*(?:予定|スケジュール|イベント|日程)(?:の中)?(?:から|で)\s*"#,
      // 請幫我搜尋牙醫的行程, 在行程中尋找牙醫
      #"^\s*(?:請)?(?:幫我)?(?:在)?(?:行程|日程|活動)?(?:中|裡)?\s*(?:搜尋|搜索|查找|尋找)(?:一下)?"#,
      #"[。！!？?]+\s*$"#,
      #"(?:的)?(?:行程|日程|活動)\s*$"#,
    ] {
      command = command.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
    }
    command = command.trimmingCharacters(in: .whitespacesAndNewlines)
    return command.isEmpty ? nil : command
  }

  /// "schedule" is a verb in "schedule a meeting" but a noun in "show today's
  /// schedule", so only an imperative start or a verb + object counts as adding.
  private static func schedulesSomething(_ command: String) -> Bool {
    if command.hasPrefix("schedule ") { return true }
    if command.range(
      of: "\\bschedule\\s+(a|an|the|my|me|this|that|it|another|new)\\b",
      options: .regularExpression
    ) != nil { return true }
    // A polite or desiring lead-in makes "schedule" a verb even before a bare
    // object ("Please schedule lunch at noon"), unless it is followed by a
    // word that makes it a noun ("what to schedule for today" stays a query).
    return command.range(
      of: "\\b(please|could you|can you|would you|will you|let's|lets|i want to|i need to|i'd like to|i would like to|need to|want to|help me)\\s+(please\\s+)?schedule\\s+(?!(for|on|of|today|tomorrow|yesterday|is|was|and|that|here)\\b)\\w",
      options: .regularExpression
    ) != nil
  }

  private static func containsAny(_ value: String, _ candidates: [String]) -> Bool {
    candidates.contains { value.contains($0) }
  }

  private static let refusalAfterVerb = #"^[은는을를]?\s*(?:(?:하지는?|하진)\s*(?:마|말|않)|말고|말아)"#
  private static let refusalBeforeVerb = #"(?:don't|dont|do not|never)\s+$"#
  private static let descriptionAfterVerb = #"^(?:된|됐|되었|되어|돼)"#

  /// A sentence that ends by asking what there is, or when, where or what it is.
  private static let questionEnding = [
    #"(?:있|없)(?:어|어요|니|나|나요|냐|습니까|을까|을까요|는지|지|지요|죠|던가)[\s?!.~]*$"#,
    #"(?:언제|뭐|무엇|어디|누구|몇\s*시|며칠|몇\s*일)(?:야|이야|예요|에요|이에요|인가|인가요|입니까|지|이지|니|이니|더라|였지|였더라)?[\s?!.~]*$"#,
    #"(?:언제|뭐|무엇|어디|누구|몇\s*시|며칠|몇\s*일).*\?\s*$"#,
  ].joined(separator: "|")
  /// What follows a verb that is still asked for in such a sentence:
  /// "추가해 줄 수 있어?", "만들 수 있어?", "추가해 줘, 그리고 내일 뭐 있어?".
  private static let requestAfterVerb = [
    #"^\s*수\s*(?:가|는|도)?\s*[있없]"#,
    #"^.{0,8}[할줄들울앨꿀칠될]\s*수\s*(?:가|는|도)?\s*[있없]"#,
    #"^(?:해|어|하고)?\s*(?:좀\s*)?(?:줘|주세|주시|주실|줄래|놔|둬|싶)"#,
    #"^\s*(?:좀\s*)?부탁(?:해|해요|드려|드려요|드립니다|합니다|할게|할게요)(?![가-힣])"#,
  ].joined(separator: "|")

  /// Whether one of the verbs is asked for, and whether one was refused. Each
  /// sentence is read on its own, so that the question in "내일 회의 삭제.
  /// 오늘 뭐 있어?" does not undo the request before it.
  private static func requestedVerb(in command: String, _ verbs: [String]) -> (requested: Bool, refused: Bool) {
    var refused = false
    // Typographic apostrophes (don’t) must match the ASCII form.
    // A line break is only a space: "삭제\n하지 마" is still a refusal.
    for sentence in command.replacingOccurrences(of: "\u{2019}", with: "'")
      .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
      .replacingOccurrences(of: #"([?!]|(?<!\.)\.)\s+"#, with: "$1\n", options: .regularExpression)
      .components(separatedBy: "\n") {
      let found = requestedVerb(inSentence: sentence, verbs)
      refused = refused || found.refused
      if found.requested { return (true, refused) }
    }
    return (false, refused)
  }

  private static func requestedVerb(inSentence command: String, _ verbs: [String]) -> (requested: Bool, refused: Bool) {
    let asksAboutEvents = command.range(of: questionEnding, options: .regularExpression) != nil
    func isEnglishLetter(_ character: Character?) -> Bool {
      character.map { $0.isASCII && $0.isLetter } ?? false
    }
    var refused = false
    for verb in verbs {
      let isEnglish = isEnglishLetter(verb.first)
      var searchRange = command.startIndex..<command.endIndex
      while let found = command.range(of: verb, range: searchRange) {
        searchRange = found.upperBound..<command.endIndex
        let after = String(command[found.upperBound...])
        let before = String(command[..<found.lowerBound])
        if after.range(of: descriptionAfterVerb, options: .regularExpression) != nil ||
            (verb == "등록" && after.hasPrefix("금")) {
          continue
        }
        // "add" is not asked for in "address", nor "edit" in "credit".
        if isEnglish, isEnglishLetter(before.last) || isEnglishLetter(after.first) { continue }
        if after.range(of: refusalAfterVerb, options: .regularExpression) != nil ||
            before.range(of: refusalBeforeVerb, options: .regularExpression) != nil {
          refused = true
          continue
        }
        if !isEnglish, asksAboutEvents,
           after.range(of: requestAfterVerb, options: .regularExpression) == nil {
          continue
        }
        return (true, refused)
      }
    }
    return (false, refused)
  }
}
// END SIRI COMMAND CLASSIFIER


@available(iOS 16.0, macOS 13.0, *)
struct AddDailyEventIntent: AppIntent {
  static var title: LocalizedStringResource = "Add Daily Event"
  static var description = IntentDescription("Adds one event to Daily.")
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  @Parameter(title: "Title") var eventTitle: String
  @Parameter(title: "Start") var startAt: Date
  @Parameter(title: "End") var endAt: Date?
  @Parameter(title: "All-day") var allDay: Bool
  @Parameter(title: "Category") var category: String
  @Parameter(title: "Location") var location: String?
  @Parameter(title: "Notes") var memo: String?
  @Parameter(title: "Link") var url: String?
  @Parameter(title: "Weather") var weather: String?
  @Parameter(title: "Notify minutes before") var reminderMinutesBefore: Int?
  @Parameter(title: "Alarm") var alarmEnabled: Bool?
  @Parameter(title: "D-day") var showDday: Bool?

  static var parameterSummary: some ParameterSummary {
    Summary("Add \(\.$eventTitle) at \(\.$startAt)")
  }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    guard !eventTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw $eventTitle.requestValue(IntentDialog(stringLiteral: DailySiriText.addTitleRequest))
    }
    let calendar = DailySiriCalendar.gregorian
    let start = allDay ? calendar.startOfDay(for: startAt) : startAt
    if !allDay && endAt == nil {
      throw $endAt.requestValue(IntentDialog(stringLiteral: DailySiriText.endRequest))
    }
    guard let resolvedCategory = DailySiriPreferences.category(matching: category) else {
      throw $category.requestValue(IntentDialog(stringLiteral: DailySiriText.categoryRequest))
    }
    let resolvedEnd = allDay ? DailySiriDatabase.allDayEnd(including: endAt ?? start) : endAt!
    let event = try loggedSiriOperation(action: "add", summary: eventTitle) {
      try DailySiriDatabase.add(
        title: eventTitle,
        startAt: start,
        endAt: resolvedEnd,
        allDay: allDay,
        category: resolvedCategory,
        location: location,
        memo: memo,
        url: url,
        weather: weather,
        reminderMinutesBefore: reminderMinutesBefore,
        showDday: showDday ?? false,
        alarmEnabled: alarmEnabled ?? false
      )
    }
    let summary = "\(event.title) · \(DailySiriText.date(event.startAt, includeTime: true))"
    DailySiriLogStore.append(
      action: "add",
      summary: summary,
      result: "completed",
      success: true,
      details: siriEventDetails(event)
    )
    return .result(dialog: IntentDialog(stringLiteral: DailySiriText.added(event)))
  }
}

@available(iOS 16.0, macOS 13.0, *)
struct GetTodayDailyEventsIntent: AppIntent {
  static var title: LocalizedStringResource = "Get Today's Daily Events"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
    let start = DailySiriCalendar.gregorian.startOfDay(for: Date())
    let response = try await eventDialog(action: "today", label: DailySiriText.todayLabel(), from: start, to: DailySiriCalendar.gregorian.date(byAdding: .day, value: 1, to: start)!)
    return .result(dialog: response.dialog, view: DailySiriSnippetView(message: response.message))
  }
}

@available(iOS 16.0, macOS 13.0, *)
struct GetTomorrowDailyEventsIntent: AppIntent {
  static var title: LocalizedStringResource = "Get Tomorrow's Daily Events"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
    let today = DailySiriCalendar.gregorian.startOfDay(for: Date())
    let start = DailySiriCalendar.gregorian.date(byAdding: .day, value: 1, to: today)!
    let response = try await eventDialog(action: "tomorrow", label: DailySiriText.tomorrowLabel(), from: start, to: DailySiriCalendar.gregorian.date(byAdding: .day, value: 1, to: start)!)
    return .result(dialog: response.dialog, view: DailySiriSnippetView(message: response.message))
  }
}

@available(iOS 16.0, macOS 13.0, *)
struct GetDailyEventsOnDateIntent: AppIntent {
  static var title: LocalizedStringResource = "Get Daily Events on Date"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
  @Parameter(title: "Date") var date: Date
  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
    let start = DailySiriCalendar.gregorian.startOfDay(for: date)
    let response = try await eventDialog(action: "date", label: DailySiriText.date(date, includeTime: false), from: start, to: DailySiriCalendar.gregorian.date(byAdding: .day, value: 1, to: start)!)
    return .result(dialog: response.dialog, view: DailySiriSnippetView(message: response.message))
  }
}

@available(iOS 16.0, macOS 13.0, *)
struct GetNextDailyEventIntent: AppIntent {
  static var title: LocalizedStringResource = "Get Next Daily Event"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let event = try loggedSiriOperation(action: "next", summary: "Next event") {
      try DailySiriDatabase.nextEvent(after: Date())
    }
    let message = DailySiriText.nextEvent(event)
    logSiriRead(action: "next", summary: "Next event", result: message, events: event.map { [$0] } ?? [])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 16.0, macOS 13.0, *)
struct SearchDailyEventsIntent: AppIntent {
  static var title: LocalizedStringResource = "Search Daily Events"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
  @Parameter(title: "Search text") var query: String
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let events = try loggedSiriOperation(action: "search", summary: query) {
      try DailySiriDatabase.search(query)
    }
    let message = summaryMessage(events, empty: DailySiriText.noSearchResults)
    logSiriRead(action: "search", summary: query, result: message, events: events)
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 16.0, macOS 13.0, *)
enum DailyRecurringMutationScope: String, AppEnum {
  case occurrence
  case entireSeries
  static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Repeat scope")
  static var caseDisplayRepresentations: [DailyRecurringMutationScope: DisplayRepresentation] = [
    .occurrence: DisplayRepresentation(title: "This occurrence only"),
    .entireSeries: DisplayRepresentation(title: "Entire series"),
  ]
}

@available(iOS 16.0, macOS 13.0, *)
struct UpdateDailyEventIntent: AppIntent {
  static var title: LocalizedStringResource = "Update Daily Event"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
  @Parameter(title: "Event") var event: DailyEventEntity
  @Parameter(title: "Repeat scope", default: .occurrence) var repeatScope: DailyRecurringMutationScope
  @Parameter(title: "New title") var newTitle: String?
  @Parameter(title: "New start") var newStartAt: Date?
  @Parameter(title: "New end") var newEndAt: Date?
  @Parameter(title: "All-day") var newAllDay: Bool?
  @Parameter(title: "Category") var newCategory: String?
  @Parameter(title: "Location") var newLocation: String?
  @Parameter(title: "Notes") var newMemo: String?
  @Parameter(title: "Link") var newURL: String?
  @Parameter(title: "Weather") var newWeather: String?
  @Parameter(title: "Notify minutes before") var reminderMinutesBefore: Int?
  @Parameter(title: "Alarm") var alarmEnabled: Bool?
  @Parameter(title: "D-day") var showDday: Bool?

  func perform() async throws -> some IntentResult & ProvidesDialog {
    try DailySiriDatabase.requireEditable(id: event.id)
    // Before the value prompts, so a series row without an occurrence fails first.
    let scope = try DailySiriDatabase.mutationScopeLabel(id: event.id, entireSeries: repeatScope == .entireSeries)
    guard let newTitle, !newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw $newTitle.requestValue(IntentDialog(stringLiteral: DailySiriText.addTitleRequest))
    }
    guard let newStartAt else {
      throw $newStartAt.requestValue(IntentDialog(stringLiteral: DailySiriText.startRequest))
    }
    guard let newAllDay else {
      throw $newAllDay.requestValue(IntentDialog(stringLiteral: DailySiriText.allDayRequest))
    }
    if !newAllDay && newEndAt == nil {
      throw $newEndAt.requestValue(IntentDialog(stringLiteral: DailySiriText.endRequest))
    }
    guard let newCategory,
          let resolvedCategory = DailySiriPreferences.category(matching: newCategory) else {
      throw $newCategory.requestValue(IntentDialog(stringLiteral: DailySiriText.categoryRequest))
    }
    let resolvedStart = newAllDay ? DailySiriCalendar.gregorian.startOfDay(for: newStartAt) : newStartAt
    let resolvedEnd = newAllDay ? DailySiriDatabase.allDayEnd(including: newEndAt ?? newStartAt) : newEndAt!
    if let scope {
      try await requestConfirmation(result: .result(dialog: IntentDialog(stringLiteral: scope + " · " + DailySiriText.commandConfirmation)))
    }
    let updatedEvent = try loggedSiriOperation(action: "update", summary: event.title) {
      try DailySiriDatabase.update(
        id: event.id,
        newTitle: newTitle,
        newStartAt: resolvedStart,
        newEndAt: resolvedEnd,
        newAllDay: newAllDay,
        newCategory: resolvedCategory,
        newLocation: newLocation,
        newMemo: newMemo,
        newURL: newURL,
        newWeather: newWeather,
        reminderMinutesBefore: reminderMinutesBefore,
        showDday: showDday,
        alarmEnabled: alarmEnabled,
        entireSeries: repeatScope == .entireSeries
      )
    }
    DailySiriLogStore.append(
      action: "update",
      summary: event.title,
      result: updatedEvent.title,
      success: true,
      details: siriEventDetails(updatedEvent)
    )
    return .result(dialog: IntentDialog(stringLiteral: DailySiriText.updated(updatedEvent.title)))
  }
}

@available(iOS 16.0, macOS 13.0, *)
struct DeleteDailyEventIntent: AppIntent {
  static var title: LocalizedStringResource = "Delete Daily Event"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
  @Parameter(title: "Event") var event: DailyEventEntity
  @Parameter(title: "Repeat scope", default: .occurrence) var repeatScope: DailyRecurringMutationScope

  func perform() async throws -> some IntentResult & ProvidesDialog {
    try DailySiriDatabase.requireEditable(id: event.id)
    let scope = try DailySiriDatabase.mutationScopeLabel(id: event.id, entireSeries: repeatScope == .entireSeries)
    do {
      try await requestConfirmation(result: .result(
        dialog: IntentDialog(stringLiteral: DailySiriText.deleteConfirmation(
          scope ?? DailySiriText.deleteTarget(title: event.title, start: event.startAt, allDay: event.allDay)
        ))
      ))
    } catch {
      DailySiriLogStore.append(
        action: "delete",
        summary: event.title,
        result: "cancelled",
        success: false
      )
      throw error
    }
    let deletedEvent = try loggedSiriOperation(action: "delete", summary: event.title) {
      try DailySiriDatabase.delete(id: event.id, entireSeries: repeatScope == .entireSeries)
    }
    DailySiriLogStore.append(
      action: "delete",
      summary: deletedEvent.title,
      result: "completed",
      success: true,
      details: siriEventDetails(deletedEvent)
    )
    return .result(dialog: IntentDialog(stringLiteral: DailySiriText.deleted(deletedEvent.title)))
  }
}

@available(iOS 16.0, macOS 13.0, *)
struct GetDailyDdayEventsIntent: AppIntent {
  static var title: LocalizedStringResource = "Get Daily D-day Events"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let events = try loggedSiriOperation(action: "dday", summary: "D-day") {
      try DailySiriDatabase.ddayEvents()
    }
    let message = summaryMessage(events, empty: DailySiriText.noDdayEvents)
    logSiriRead(action: "dday", summary: "D-day", result: message, events: events)
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 16.0, macOS 13.0, *)
struct OpenDailyCalendarIntent: AppIntent {
  static var title: LocalizedStringResource = "Open Daily Calendar"
  static var openAppWhenRun = true
  func perform() async throws -> some IntentResult {
    DailySiriLogStore.append(action: "open", summary: "Daily calendar", result: "completed", success: true)
    return .result()
  }
}

@available(iOS 16.0, macOS 13.0, *)
struct DailySignalCommandIntent: AppIntent {
  static var title: LocalizedStringResource = "Daily Signal"
  static var description = IntentDescription("Interprets a captured Signal phrase as one of Daily's supported calendar actions.")
  // Read-only Signal requests respect the user's Siri/Shortcuts permission.
  // Sensitive mutations request device-owner authentication at execution time.
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  @Parameter(
    title: "Signal phrase",
    requestValueDialog: IntentDialog(stringLiteral: DailySiriText.commandRequest)
  )
  var spokenCommand: String?

  @Parameter(title: "Daily action") var action: DailySiriAction?

  @Parameter(title: "Date") var date: Date?
  @Parameter(title: "Search text") var query: String?
  @Parameter(title: "Event") var event: DailyEventEntity?
  @Parameter(title: "Repeat scope", default: .occurrence) var repeatScope: DailyRecurringMutationScope
  @Parameter(title: "Title") var eventTitle: String?
  @Parameter(title: "Start") var startAt: Date?
  @Parameter(title: "End") var endAt: Date?
  @Parameter(title: "All-day") var allDay: Bool?
  @Parameter(title: "Category") var category: String?
  @Parameter(title: "Location") var location: String?
  @Parameter(title: "Notes") var memo: String?
  @Parameter(title: "Link") var url: String?
  @Parameter(title: "Weather") var weather: String?
  @Parameter(title: "Notify minutes before") var reminderMinutesBefore: Int?
  @Parameter(title: "Alarm") var alarmEnabled: Bool?
  @Parameter(title: "D-day") var showDday: Bool?
  @Parameter(title: "New title") var newTitle: String?
  @Parameter(title: "New start") var newStartAt: Date?
  @Parameter(title: "New end") var newEndAt: Date?
  @Parameter(title: "New all-day") var newAllDay: Bool?
  @Parameter(title: "New category") var newCategory: String?

  // These values are set only by Daily's in-app bridge and are intentionally
  // scoped to this intent value so concurrent Siri requests cannot share state.
  var isBridgeExecution = false
  var confirmedInApp = false

  static var parameterSummary: some ParameterSummary {
    Summary("Run \(\.$spokenCommand) in Daily")
  }

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
    let message = try await execute()
    return .result(
      dialog: IntentDialog(stringLiteral: message),
      view: DailySiriSnippetView(message: message)
    )
  }

  /// Returns this request's live answer. The in-app bridge uses it directly
  /// because the shared action history is redacted for LMS reads and may hold
  /// records from concurrent Siri requests.
  @MainActor
  func execute() async throws -> String {
    let ruleBasedAction = classify(spokenCommand)
    let spokenTemporal = DailySpokenTemporalParser.parse(spokenCommand)
    let hasInvalidSpokenDate = DailySpokenTemporalParser.containsInvalidExplicitDate(spokenCommand)
    var generatedUnderstanding: DailyGenerativeUnderstanding?
    if action == nil, let command = normalized(spokenCommand) {
      if #available(iOS 26.0, macOS 26.0, *) {
        generatedUnderstanding = await DailyAppleIntelligenceInterpreter.interpret(command)
      }
    }

    let resolvedAction: DailySiriAction
    if let action {
      resolvedAction = action
    } else if let ruleBasedAction, isMutating(ruleBasedAction) {
      resolvedAction = ruleBasedAction
    } else if let generatedUnderstanding {
      resolvedAction = generatedUnderstanding.action
    } else if let ruleBasedAction {
      resolvedAction = ruleBasedAction
    } else {
      throw $action.requestValue(IntentDialog(stringLiteral: DailySiriText.supportedActionRequest))
    }

    switch resolvedAction {
    case .yesterday:
      let today = DailySiriCalendar.gregorian.startOfDay(for: Date())
      let start = DailySiriCalendar.gregorian.date(byAdding: .day, value: -1, to: today)!
      let response = try await executing { try await eventDialog(
        action: "signal-yesterday",
        label: DailySiriText.yesterdayLabel(),
        from: start,
        to: today
      ) }
      return response.message
    case .today:
      let start = DailySiriCalendar.gregorian.startOfDay(for: Date())
      let response = try await executing { try await eventDialog(
        action: "signal-today",
        label: DailySiriText.todayLabel(),
        from: start,
        to: DailySiriCalendar.gregorian.date(byAdding: .day, value: 1, to: start)!
      ) }
      return response.message
    case .tomorrow:
      let today = DailySiriCalendar.gregorian.startOfDay(for: Date())
      let start = DailySiriCalendar.gregorian.date(byAdding: .day, value: 1, to: today)!
      let response = try await executing { try await eventDialog(
        action: "signal-tomorrow",
        label: DailySiriText.tomorrowLabel(),
        from: start,
        to: DailySiriCalendar.gregorian.date(byAdding: .day, value: 1, to: start)!
      ) }
      return response.message
    case .date:
      guard let date = date ?? generatedUnderstanding?.startAt else {
        throw $date.requestValue(IntentDialog(stringLiteral: DailySiriText.dateRequest))
      }
      let start = DailySiriCalendar.gregorian.startOfDay(for: date)
      let response = try await executing { try await eventDialog(
        action: "signal-date",
        label: DailySiriText.date(date, includeTime: false),
        from: start,
        to: DailySiriCalendar.gregorian.date(byAdding: .day, value: 1, to: start)!
      ) }
      return response.message
    case .next:
      let nextEvent = try loggedOperation(action: "signal-next", summary: "Next event") {
        try DailySiriDatabase.nextEvent(after: Date())
      }
      let message = DailySiriText.nextEvent(nextEvent)
      logSiriRead(
        action: "signal-next",
        summary: "Next event",
        result: message,
        events: nextEvent.map { [$0] } ?? []
      )
      return message
    case .search:
      guard let query = normalized(query) ??
          generatedUnderstanding?.searchText ??
          generatedUnderstanding?.eventReference ??
          DailySiriCommandClassifier.searchQuery(from: spokenCommand) else {
        throw $query.requestValue(IntentDialog(stringLiteral: DailySiriText.searchRequest))
      }
      let events = try loggedOperation(action: "signal-search", summary: query) {
        try DailySiriDatabase.search(query)
      }
      let message = summaryMessage(events, empty: DailySiriText.noSearchResults)
      logSiriRead(
        action: "signal-search",
        summary: query,
        result: message,
        events: events
      )
      return message
    case .dday:
      let events = try loggedOperation(action: "signal-dday", summary: "D-day") {
        try DailySiriDatabase.ddayEvents()
      }
      let message = summaryMessage(events, empty: DailySiriText.noDdayEvents)
      logSiriRead(
        action: "signal-dday",
        summary: "D-day",
        result: message,
        events: events
      )
      return message
    case .add:
      guard let eventTitle = normalized(eventTitle) ??
          generatedUnderstanding?.eventTitle ??
          generatedUnderstanding?.eventReference else {
        throw $eventTitle.requestValue(IntentDialog(stringLiteral: DailySiriText.addTitleRequest))
      }
      if startAt == nil && hasInvalidSpokenDate {
        throw $startAt.requestValue(IntentDialog(stringLiteral: DailySiriText.invalidDateRequest))
      }
      guard let startAt = startAt ??
          spokenTemporal?.startAt ??
          generatedUnderstanding?.startAt else {
        throw $startAt.requestValue(IntentDialog(stringLiteral: DailySiriText.startRequest))
      }
      guard let isAllDay = allDay ??
          spokenTemporal?.allDay ??
          generatedUnderstanding?.allDay else {
        throw $allDay.requestValue(IntentDialog(stringLiteral: DailySiriText.allDayRequest))
      }
      guard let categoryName = normalized(category) ?? generatedUnderstanding?.category,
            let resolvedCategory = DailySiriPreferences.category(matching: categoryName) else {
        throw $category.requestValue(IntentDialog(stringLiteral: DailySiriText.categoryRequest))
      }
      let calendar = DailySiriCalendar.gregorian
      let start = isAllDay ? calendar.startOfDay(for: startAt) : startAt
      let suppliedEnd = endAt.map { isAllDay ? DailySiriDatabase.allDayEnd(including: $0) : $0 } ??
        spokenTemporal?.endAt ?? generatedUnderstanding?.endAt
      if !isAllDay && suppliedEnd == nil {
        throw $endAt.requestValue(IntentDialog(stringLiteral: DailySiriText.endRequest))
      }
      let fallbackEnd = calendar.date(byAdding: .day, value: 1, to: start)!
      let resolvedReminder = reminderMinutesBefore ??
        generatedUnderstanding?.reminderMinutesBefore ??
        (generatedUnderstanding?.reminderRequested == true ? 60 : nil)
      if isBridgeExecution && !confirmedInApp {
        throw DailySignalConfirmationRequired()
      }
      let addedEvent = try loggedOperation(action: "signal-add", summary: eventTitle) {
        try DailySiriDatabase.add(
          title: eventTitle,
          startAt: start,
          endAt: suppliedEnd ?? fallbackEnd,
          allDay: isAllDay,
          category: resolvedCategory,
          location: normalized(location) ?? generatedUnderstanding?.location,
          memo: normalized(memo) ?? generatedUnderstanding?.memo,
          url: normalized(url) ?? generatedUnderstanding?.url,
          weather: normalized(weather) ?? generatedUnderstanding?.weather,
          reminderMinutesBefore: resolvedReminder,
          showDday: showDday ?? generatedUnderstanding?.showDday ?? false,
          alarmEnabled: alarmEnabled ?? generatedUnderstanding?.alarmEnabled ?? false
        )
      }
      DailySiriLogStore.append(
        action: "signal-add",
        summary: addedEvent.title,
        result: "completed",
        success: true,
        details: siriEventDetails(addedEvent)
      )
      let message = DailySiriText.added(addedEvent)
      return message
    case .update:
      guard let event = event ?? resolvedEvent(from: generatedUnderstanding?.eventReference) else {
        throw $event.requestValue(IntentDialog(stringLiteral: DailySiriText.updateTargetRequest))
      }
      try DailySiriDatabase.requireEditable(id: event.id)
      let scopeLabel = try DailySiriDatabase.mutationScopeLabel(id: event.id, entireSeries: repeatScope == .entireSeries)
      guard let resolvedNewTitle = normalized(newTitle) ?? generatedUnderstanding?.newTitle else {
        throw $newTitle.requestValue(IntentDialog(stringLiteral: DailySiriText.addTitleRequest))
      }
      if newStartAt == nil && hasInvalidSpokenDate {
        throw $newStartAt.requestValue(IntentDialog(stringLiteral: DailySiriText.invalidDateRequest))
      }
      guard let resolvedNewStartAt = newStartAt ??
          spokenTemporal?.startAt ??
          generatedUnderstanding?.newStartAt else {
        throw $newStartAt.requestValue(IntentDialog(stringLiteral: DailySiriText.startRequest))
      }
      guard let resolvedNewAllDay = newAllDay ??
          spokenTemporal?.allDay ??
          generatedUnderstanding?.newAllDay else {
        throw $newAllDay.requestValue(IntentDialog(stringLiteral: DailySiriText.allDayRequest))
      }
      let suppliedNewEnd = newEndAt.map {
        resolvedNewAllDay ? DailySiriDatabase.allDayEnd(including: $0) : $0
      } ??
        spokenTemporal?.endAt ??
        generatedUnderstanding?.newEndAt
      if !resolvedNewAllDay && suppliedNewEnd == nil {
        throw $newEndAt.requestValue(IntentDialog(stringLiteral: DailySiriText.endRequest))
      }
      guard let categoryName = normalized(newCategory) ?? generatedUnderstanding?.newCategory,
            let resolvedNewCategory = DailySiriPreferences.category(matching: categoryName) else {
        throw $newCategory.requestValue(IntentDialog(stringLiteral: DailySiriText.categoryRequest))
      }
      let resolvedNewEnd = suppliedNewEnd ?? DailySiriDatabase.allDayEnd(including: resolvedNewStartAt)
      if isBridgeExecution && !confirmedInApp {
        throw DailySignalConfirmationRequired(message: scopeLabel.map { $0 + " · " + DailySiriText.commandConfirmation } ?? DailySiriText.commandConfirmation)
      }
      if !isBridgeExecution, let scopeLabel {
        try await requestConfirmation(result: .result(dialog: IntentDialog(stringLiteral: scopeLabel + " · " + DailySiriText.commandConfirmation)))
      }
      try await authenticateMutation(DailySiriText.updateAuthentication)
      let updatedEvent = try loggedOperation(action: "signal-update", summary: event.title) {
        try DailySiriDatabase.update(
          id: event.id,
          newTitle: resolvedNewTitle,
          newStartAt: resolvedNewAllDay
            ? DailySiriCalendar.gregorian.startOfDay(for: resolvedNewStartAt) : resolvedNewStartAt,
          newEndAt: resolvedNewEnd,
          newAllDay: resolvedNewAllDay,
          newCategory: resolvedNewCategory,
          newLocation: normalized(location) ?? generatedUnderstanding?.location,
          newMemo: normalized(memo) ?? generatedUnderstanding?.memo,
          newURL: normalized(url) ?? generatedUnderstanding?.url,
          newWeather: normalized(weather) ?? generatedUnderstanding?.weather,
          reminderMinutesBefore: reminderMinutesBefore ?? generatedUnderstanding?.reminderMinutesBefore,
          showDday: showDday ?? generatedUnderstanding?.showDday,
          alarmEnabled: alarmEnabled ?? generatedUnderstanding?.alarmEnabled,
          entireSeries: repeatScope == .entireSeries
        )
      }
      DailySiriLogStore.append(
        action: "signal-update",
        summary: event.title,
        result: updatedEvent.title,
        success: true,
        details: siriEventDetails(updatedEvent)
      )
      let message = DailySiriText.updated(updatedEvent.title)
      return message
    case .delete:
      guard let event = event ?? resolvedEvent(from: generatedUnderstanding?.eventReference) else {
        throw $event.requestValue(IntentDialog(stringLiteral: DailySiriText.deleteTargetRequest))
      }
      try DailySiriDatabase.requireEditable(id: event.id)
      let scopeLabel = try DailySiriDatabase.mutationScopeLabel(id: event.id, entireSeries: repeatScope == .entireSeries)
      let deleteTarget = scopeLabel ??
        DailySiriText.deleteTarget(title: event.title, start: event.startAt, allDay: event.allDay)
      try await authenticateMutation(DailySiriText.deleteAuthentication)
      if isBridgeExecution && !confirmedInApp {
        throw DailySignalConfirmationRequired(message: DailySiriText.deleteConfirmation(deleteTarget))
      }
      if !confirmedInApp {
        do {
          try await requestConfirmation(result: .result(
            dialog: IntentDialog(stringLiteral: DailySiriText.deleteConfirmation(deleteTarget))
          ))
        } catch {
          DailySiriLogStore.append(action: "signal-delete", summary: event.title, result: "cancelled", success: false)
          throw error
        }
      }
      let deletedEvent = try loggedOperation(action: "signal-delete", summary: event.title) {
        try DailySiriDatabase.delete(id: event.id, entireSeries: repeatScope == .entireSeries)
      }
      DailySiriLogStore.append(
        action: "signal-delete",
        summary: deletedEvent.title,
        result: "completed",
        success: true,
        details: siriEventDetails(deletedEvent)
      )
      let message = DailySiriText.deleted(deletedEvent.title)
      return message
    }
  }

  /// Runs an operation that logs its own failure and tags that failure for
  /// the in-app bridge, so it never has to infer it from shared history.
  private func loggedOperation<T>(
    action: String,
    summary: String,
    operation: () throws -> T
  ) throws -> T {
    do {
      return try loggedSiriOperation(action: action, summary: summary, operation: operation)
    } catch {
      throw isBridgeExecution ? DailySignalExecutionFailed(underlying: error) : error
    }
  }

  private func executing<T>(_ operation: () async throws -> T) async throws -> T {
    do {
      return try await operation()
    } catch {
      throw isBridgeExecution ? DailySignalExecutionFailed(underlying: error) : error
    }
  }

  private func normalized(_ value: String?) -> String? {
    guard let value else { return nil }
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }

  private func classify(_ value: String?) -> DailySiriAction? {
    DailySiriCommandClassifier.classify(normalized(value))
  }

  private func isMutating(_ action: DailySiriAction?) -> Bool {
    action == .add || action == .update || action == .delete
  }

  private func resolvedEvent(from reference: String?) -> DailyEventEntity? {
    guard let reference = normalized(reference),
          let match = try? DailySiriDatabase.uniqueMatch(reference) else {
      return nil
    }
    return DailyEventEntity(match)
  }

  private func authenticateMutation(_ reason: String) async throws {
    let context = LAContext()
    try await context.evaluatePolicy(
      .deviceOwnerAuthentication,
      localizedReason: reason
    )
  }
}

@available(iOS 16.0, macOS 13.0, *)
struct DailyAppShortcuts: AppShortcutsProvider {
  // Development-language (English) wording only. The Korean, Japanese and
  // Traditional Chinese phrases and titles are in AppShortcuts.xcstrings (#958).
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: AddDailyEventIntent(),
      phrases: [
        "Add an event in \(.applicationName)",
        "Create an event with \(.applicationName)",
      ],
      shortTitle: "Add Event",
      systemImageName: "calendar.badge.plus"
    )
    AppShortcut(
      intent: GetTodayDailyEventsIntent(),
      phrases: [
        "Show today's events in \(.applicationName)",
        "Check today's schedule in \(.applicationName)",
      ],
      shortTitle: "Today's Events",
      systemImageName: "calendar"
    )
    AppShortcut(
      intent: GetTomorrowDailyEventsIntent(),
      phrases: [
        "Show tomorrow's events in \(.applicationName)",
        "Check tomorrow's schedule in \(.applicationName)",
      ],
      shortTitle: "Tomorrow's Events",
      systemImageName: "calendar"
    )
    AppShortcut(
      intent: GetDailyEventsOnDateIntent(),
      phrases: [
        "Show events on a date in \(.applicationName)",
        "Check events by date in \(.applicationName)",
      ],
      shortTitle: "Events on Date",
      systemImageName: "calendar.badge.clock"
    )
    AppShortcut(
      intent: GetNextDailyEventIntent(),
      phrases: [
        "What's next in \(.applicationName)",
        "Show my nearest event in \(.applicationName)",
      ],
      shortTitle: "Next Event",
      systemImageName: "clock"
    )
    AppShortcut(
      intent: SearchDailyEventsIntent(),
      phrases: [
        "Search events in \(.applicationName)",
        "Find an event in \(.applicationName)",
      ],
      shortTitle: "Search Events",
      systemImageName: "magnifyingglass"
    )
    AppShortcut(
      intent: UpdateDailyEventIntent(),
      phrases: [
        "Update an event in \(.applicationName)",
        "Change an event in \(.applicationName)",
      ],
      shortTitle: "Update Event",
      systemImageName: "calendar.badge.exclamationmark"
    )
    AppShortcut(
      intent: DeleteDailyEventIntent(),
      phrases: [
        "Delete an event in \(.applicationName)",
        "Remove an event from \(.applicationName)",
      ],
      shortTitle: "Delete Event",
      systemImageName: "calendar.badge.minus"
    )
    AppShortcut(
      intent: GetDailyDdayEventsIntent(),
      phrases: [
        "Show D-day events in \(.applicationName)",
        "Check D-days in \(.applicationName)",
      ],
      shortTitle: "D-day Events",
      systemImageName: "flag"
    )
    AppShortcut(
      intent: DailySignalCommandIntent(),
      phrases: [
        "Run Signal in \(.applicationName)",
        "\(.applicationName) Signal",
      ],
      shortTitle: "Signal",
      systemImageName: "waveform"
    )
  }
}

@available(iOS 16.0, macOS 13.0, *)
private struct DailySiriSnippetView: View {
  let paragraphs: [String]

  init(message: String) {
    paragraphs = message
      .components(separatedBy: "\n\n")
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, paragraph in
        Text(paragraph)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .padding()
  }
}

@available(iOS 16.0, macOS 13.0, *)
private struct DailyScheduleResponse {
  let dialog: IntentDialog
  let message: String
}

@available(iOS 16.0, macOS 13.0, *)
private func eventDialog(
  action: String,
  label: String,
  from start: Date,
  to end: Date
) async throws -> DailyScheduleResponse {
  let events = try loggedSiriOperation(action: action, summary: label) {
    try DailySiriDatabase.events(from: start, to: end)
  }
  let factualMessage = DailySiriText.scheduleSummary(for: start, events: events)
  let message: String
  if #available(iOS 26.0, macOS 26.0, *),
     let narrated = await DailyAppleIntelligenceNarrator.narrate(
       factualMessage,
       events: events
     ) {
    message = narrated
  } else {
    message = factualMessage
  }
  logSiriRead(action: action, summary: label, result: message, events: events)
  return DailyScheduleResponse(
    dialog: IntentDialog(stringLiteral: message),
    message: message
  )
}

@available(iOS 16.0, macOS 13.0, *)
private func logSiriRead(action: String, summary: String, result: String, events: [DailySiriEvent]) {
  // The action history outlives account switches; do not persist LMS titles,
  // source details, or the matching search phrase in that unscoped history.
  let containsLms = events.contains { $0.isLms }
  DailySiriLogStore.append(
    action: action,
    summary: containsLms ? DailySiriText.lmsReadCompleted : summary,
    result: containsLms ? DailySiriText.lmsReadCompleted : result,
    success: true
  )
}

@available(iOS 16.0, macOS 13.0, *)
private func loggedSiriOperation<T>(
  action: String,
  summary: String,
  operation: () throws -> T
) throws -> T {
  do {
    return try operation()
  } catch {
    DailySiriLogStore.append(
      action: action,
      summary: summary,
      result: String(describing: error),
      success: false
    )
    throw error
  }
}

@available(iOS 16.0, macOS 13.0, *)
private func summaryMessage(_ events: [DailySiriEvent], empty: String) -> String {
  DailySiriText.eventList(events, empty: empty)
}
