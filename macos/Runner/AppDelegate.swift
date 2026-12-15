import AVFoundation
import Cocoa
import FlutterMacOS
import EventKit
import Speech
import UserNotifications
import WebKit

@main
class AppDelegate: FlutterAppDelegate, UNUserNotificationCenterDelegate {
  private let eventStore = EKEventStore()
  private let speech = SpeechRecognitionController()
  private var channel: FlutterMethodChannel?
  private var speechChannel: FlutterMethodChannel?
  private var pdfWebView: WKWebView?
  private var pdfWindow: NSWindow?
  private var pdfDelegate: PdfNavigationDelegate?
  private var pdfPath: String?
  private var pdfResult: FlutterResult?
  private var pdfTimeout: DispatchWorkItem?

  override func applicationWillFinishLaunching(_ notification: Notification) {
    super.applicationWillFinishLaunching(notification)
    // Pick the policy before the window server commits the launch so a login
    // launch does not briefly add a Dock tile that immediately disappears.
    if ProcessInfo.processInfo.arguments.contains("--hidden") {
      NSApp.setActivationPolicy(.accessory)
    }
  }

  override func applicationDidFinishLaunching(_ notification: Notification) {
    // A normal launch owns a Dock tile while its window is open. Closing the
    // window switches to .accessory (done by window_manager.setSkipTaskbar);
    // only the tray remains until the user reopens the window or quits. A
    // login launch with --hidden starts there directly.
    let startsHidden = ProcessInfo.processInfo.arguments.contains("--hidden")
    NSApp.setActivationPolicy(startsHidden ? .accessory : .regular)
    if startsHidden {
      mainFlutterWindow?.alphaValue = 0
      mainFlutterWindow?.ignoresMouseEvents = true
      // The nib window can be ordered by AppKit just after this delegate call.
      // Hide it now and once more on the next run-loop turn so a hidden login
      // launch never leaves a visible or click-blocking window behind.
      mainFlutterWindow?.orderOut(nil)
      DispatchQueue.main.async { [weak self] in
        self?.mainFlutterWindow?.orderOut(nil)
      }
    }

    // Spawning a missing binary can raise SIGPIPE on the platform thread and
    // kill the app without a crash report. Ignore it at the native layer.
    signal(SIGPIPE, SIG_IGN)

    UNUserNotificationCenter.current().delegate = self

    guard
      let window = mainFlutterWindow,
      let controller = window.contentViewController as? FlutterViewController
    else { return }

    channel = FlutterMethodChannel(
      name: "net.zsdn.opennote/system",
      binaryMessenger: controller.engine.binaryMessenger
    )
    channel?.setMethodCallHandler { [weak self] call, result in
      guard let self else { return }
      self.handle(call: call, result: result)
    }

    speechChannel = FlutterMethodChannel(
      name: "net.zsdn.opennote/speech",
      binaryMessenger: controller.engine.binaryMessenger
    )
    speechChannel?.setMethodCallHandler { [weak self] call, result in
      guard let self else { return }
      switch call.method {
      case "startSpeech":
        let locale = (call.arguments as? [String: Any])?["locale"] as? String ?? "zh-CN"
        self.speech.start(locale: locale) { payload in
          DispatchQueue.main.async { result(payload) }
        }
      case "pollSpeech":
        result(self.speech.poll())
      case "stopSpeech":
        self.speech.stop { payload in
          DispatchQueue.main.async { result(payload) }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// The stock About panel has no separate publisher field. Route its menu
  /// action here and use the credits area for the publisher line while keeping
  /// the system-provided name, version and copyright.
  @IBAction func showAboutPanel(_ sender: Any?) {
    let credits = NSAttributedString(
      string: "发行者：OpenNote",
      attributes: [
        .font: NSFont.systemFont(ofSize: 11),
        .foregroundColor: NSColor.secondaryLabelColor,
      ]
    )
    NSApp.orderFrontStandardAboutPanel(options: [
      .credits: credits,
    ])
  }

  private func handle(call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "requestPermissions":
      requestPermissions { granted in
        DispatchQueue.main.async { result(granted) }
      }
    case "scheduleReminder":
      scheduleReminder(args: call.arguments as? [String: Any] ?? [:], result: result)
    case "scheduleEvent":
      scheduleEvent(args: call.arguments as? [String: Any] ?? [:], result: result)
    case "notify":
      let args = call.arguments as? [String: Any] ?? [:]
      notify(
        title: args["title"] as? String ?? "OpenNote",
        body: args["body"] as? String ?? "",
        result: result
      )
    case "permissionStatus":
      permissionStatus(result: result)
    case "listCalendars":
      listCalendars(result: result)
    case "exportPdf":
      exportPdf(args: call.arguments as? [String: Any] ?? [:], result: result)
    case "readClipboard":
      result(readClipboard())
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// Returns images copied as pixels and image files copied in Finder.
  ///
  /// Flutter's own clipboard channel only carries plain text, so paste was
  /// unable to see a screenshot or a copied image file. Pixel data is
  /// normalised to PNG; file URLs keep their original path so the Dart side can
  /// copy them into the note's attachment folder.
  private func readClipboard() -> [String: Any] {
    let pasteboard = NSPasteboard.general
    let imageExtensions: Set<String> = [
      "png", "jpg", "jpeg", "gif", "webp", "bmp", "tif", "tiff",
      "heic", "heif", "svg", "avif",
    ]

    var files: [String] = []
    if let urls = pasteboard.readObjects(
      forClasses: [NSURL.self],
      options: [.urlReadingFileURLsOnly: true]
    ) as? [URL] {
      for url in urls where url.isFileURL {
        if imageExtensions.contains(url.pathExtension.lowercased()) {
          files.append(url.path)
        }
      }
    }

    var images: [[String: Any]] = []
    if files.isEmpty {
      let types: [(NSPasteboard.PasteboardType, String)] = [
        (.png, "image/png"),
        (.tiff, "image/png"),
        (NSPasteboard.PasteboardType("public.jpeg"), "image/png"),
        (NSPasteboard.PasteboardType("public.heic"), "image/png"),
      ]
      for (type, mimeType) in types {
        guard let data = pasteboard.data(forType: type) else { continue }
        var png: Data?
        if type == .png {
          png = data
        } else if let image = NSImage(data: data),
                  let tiff = image.tiffRepresentation,
                  let bitmap = NSBitmapImageRep(data: tiff) {
          png = bitmap.representation(using: .png, properties: [:])
        }
        guard let png else { continue }
        images.append([
          "bytes": png,
          "name": "pasted-image-\(Int(Date().timeIntervalSince1970)).png",
          "mimeType": mimeType,
        ])
        break
      }
    }

    return ["images": images, "files": files]
  }

  /// Reports what the system currently allows without prompting, so settings
  /// can show "已授权" instead of asking the user to remember.
  private func permissionStatus(result: @escaping FlutterResult) {
    let calendar = entityStatus(.event)
    let reminders = entityStatus(.reminder)
    UNUserNotificationCenter.current().getNotificationSettings { settings in
      let notifications: String
      switch settings.authorizationStatus {
      case .authorized, .provisional:
        notifications = "granted"
      case .denied:
        notifications = "denied"
      case .notDetermined:
        notifications = "notDetermined"
      @unknown default:
        notifications = "unknown"
      }
      self.finishOnMain(result, [
        "calendar": calendar,
        "reminders": reminders,
        "notifications": notifications,
      ])
    }
  }

  private func entityStatus(_ entity: EKEntityType) -> String {
    let status = EKEventStore.authorizationStatus(for: entity)
    switch status {
    case .notDetermined:
      return "notDetermined"
    case .restricted:
      return "restricted"
    case .denied:
      return "denied"
    default:
      // Deployment target is macOS 14, so only the modern access levels exist.
      return status == .fullAccess || status == .writeOnly ? "granted" : "denied"
    }
  }

  private func requestPermissions(completion: @escaping (Bool) -> Void) {
    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { _, _ in
      if #available(macOS 14.0, *) {
        self.eventStore.requestFullAccessToEvents { eventsGranted, _ in
          self.eventStore.requestFullAccessToReminders { remindersGranted, _ in
            completion(eventsGranted || remindersGranted)
          }
        }
      } else {
        self.eventStore.requestAccess(to: .event) { eventsGranted, _ in
          self.eventStore.requestAccess(to: .reminder) { remindersGranted, _ in
            completion(eventsGranted || remindersGranted)
          }
        }
      }
    }
  }

  private func scheduleReminder(args: [String: Any], result: @escaping FlutterResult) {
    guard let title = args["title"] as? String, !title.isEmpty else {
      result(FlutterError(code: "invalid_title", message: "标题不能为空", details: nil))
      return
    }
    guard let millis = args["at"] as? NSNumber else {
      result(["ok": true, "provider": "system", "message": "没有时间，仅保存在应用内"])
      return
    }
    requestAccessIfNeeded(for: .reminder) { [weak self] granted in
      guard let self else { return }
      guard granted else {
        self.finishOnMain(result, [
          "ok": false,
          "provider": "system",
          "message": "未获得提醒事项权限，请在「系统设置 › 隐私与安全性 › 提醒事项」中允许 OpenNote",
        ])
        return
      }
      DispatchQueue.main.async {
        self.writeReminder(title: title, millis: millis, args: args, result: result)
      }
    }
  }

  private func writeReminder(
    title: String,
    millis: NSNumber,
    args: [String: Any],
    result: @escaping FlutterResult
  ) {
    let date = Date(timeIntervalSince1970: millis.doubleValue / 1000.0)
    guard let calendar = eventStore.defaultCalendarForNewReminders() else {
      finishOnMain(result, [
        "ok": false,
        "provider": "system",
        "message": "没有可写的提醒列表，请先在「提醒事项」中创建一个列表",
      ])
      return
    }
    let reminder = EKReminder(eventStore: eventStore)
    reminder.title = title
    reminder.notes = args["notes"] as? String
    reminder.calendar = calendar
    reminder.dueDateComponents = Calendar.current.dateComponents(
      [.year, .month, .day, .hour, .minute], from: date
    )
    reminder.addAlarm(EKAlarm(absoluteDate: date))
    do {
      try eventStore.save(reminder, commit: true)
      finishOnMain(result, [
        "ok": true,
        "provider": "system",
        "id": reminder.calendarItemIdentifier,
        "message": "已写入系统提醒",
      ])
    } catch {
      finishOnMain(result, [
        "ok": false,
        "provider": "system",
        "message": error.localizedDescription,
      ])
    }
  }

  private func scheduleEvent(args: [String: Any], result: @escaping FlutterResult) {
    guard let title = args["title"] as? String, !title.isEmpty else {
      result(FlutterError(code: "invalid_title", message: "标题不能为空", details: nil))
      return
    }
    guard let startMillis = args["start"] as? NSNumber else {
      result(FlutterError(code: "invalid_start", message: "缺少开始时间", details: nil))
      return
    }
    requestAccessIfNeeded(for: .event) { [weak self] granted in
      guard let self else { return }
      guard granted else {
        self.finishOnMain(result, [
          "ok": false,
          "provider": "system",
          "message": "未获得日历权限，请在「系统设置 › 隐私与安全性 › 日历」中允许 OpenNote",
        ])
        return
      }
      DispatchQueue.main.async {
        self.writeEvent(
          title: title,
          startMillis: startMillis,
          args: args,
          result: result
        )
      }
    }
  }

  private func writeEvent(
    title: String,
    startMillis: NSNumber,
    args: [String: Any],
    result: @escaping FlutterResult
  ) {
    let start = Date(timeIntervalSince1970: startMillis.doubleValue / 1000.0)
    let endMillis = args["end"] as? NSNumber
    let end = endMillis.map { Date(timeIntervalSince1970: $0.doubleValue / 1000.0) }
      ?? start.addingTimeInterval(3600)
    guard let calendar = eventStore.defaultCalendarForNewEvents else {
      finishOnMain(result, [
        "ok": false,
        "provider": "system",
        "message": "没有可写的日历，请先在「日历」中创建一个日历",
      ])
      return
    }
    let event = EKEvent(eventStore: eventStore)
    event.title = title
    event.notes = args["notes"] as? String
    event.location = args["location"] as? String
    event.startDate = start
    event.endDate = end
    event.calendar = calendar
    event.addAlarm(EKAlarm(relativeOffset: -15 * 60))
    do {
      try eventStore.save(event, span: .thisEvent, commit: true)
      finishOnMain(result, [
        "ok": true,
        "provider": "system",
        "id": event.eventIdentifier ?? "",
        "message": "已写入系统日历",
      ])
    } catch {
      finishOnMain(result, [
        "ok": false,
        "provider": "system",
        "message": error.localizedDescription,
      ])
    }
  }

  /// Asks for calendar/reminder access the first time the app actually writes
  /// something. Previously the permission was only requested from a settings
  /// button, so every reminder silently stayed inside the app.
  private func requestAccessIfNeeded(
    for entity: EKEntityType,
    completion: @escaping (Bool) -> Void
  ) {
    let status = EKEventStore.authorizationStatus(for: entity)
    if #available(macOS 14.0, *) {
      if status == .fullAccess || status == .writeOnly {
        completion(true)
        return
      }
    } else if status == .authorized {
      completion(true)
      return
    }
    guard status == .notDetermined else {
      completion(false)
      return
    }
    if #available(macOS 14.0, *) {
      if entity == .event {
        eventStore.requestFullAccessToEvents { granted, _ in completion(granted) }
      } else {
        eventStore.requestFullAccessToReminders { granted, _ in completion(granted) }
      }
    } else if entity == .event {
      eventStore.requestAccess(to: .event) { granted, _ in completion(granted) }
    } else {
      eventStore.requestAccess(to: .reminder) { granted, _ in completion(granted) }
    }
  }

  private func finishOnMain(_ result: @escaping FlutterResult, _ value: Any?) {
    DispatchQueue.main.async { result(value) }
  }

  /// Sends a regular system notification.
  ///
  /// macOS decides whether a notification uses the banner or alert style from
  /// the user's notification settings, and an app cannot force the persistent
  /// "alert" style. OpenNote therefore leaves delivery and presentation to the
  /// system instead of drawing its own card.
  private func notify(title: String, body: String, result: @escaping FlutterResult) {
    let center = UNUserNotificationCenter.current()
    center.requestAuthorization(options: [.alert, .badge, .sound]) { granted, _ in
      if !granted {
        self.finishOnMain(result, false)
        return
      }
      let content = UNMutableNotificationContent()
      content.title = title
      content.body = body
      content.sound = .default
      let request = UNNotificationRequest(
        identifier: "opennote-\(UUID().uuidString)",
        content: content,
        trigger: nil
      )
      center.add(request) { error in
        self.finishOnMain(result, error == nil)
      }
    }
  }

  private func exportPdf(args: [String: Any], result: @escaping FlutterResult) {
    guard pdfResult == nil else {
      result(FlutterError(code: "pdf_busy", message: "已有 PDF 正在导出", details: nil))
      return
    }
    guard
      let html = args["html"] as? String,
      !html.isEmpty,
      let path = args["path"] as? String,
      !path.isEmpty
    else {
      result(FlutterError(code: "pdf_invalid", message: "缺少 HTML 或输出路径", details: nil))
      return
    }

    let frame = NSRect(x: 0, y: 0, width: 794, height: 1123)
    let webView = WKWebView(frame: frame, configuration: WKWebViewConfiguration())
    // An offscreen window gives WebKit a real layout host for pagination.
    let window = NSWindow(
      contentRect: frame,
      styleMask: [.borderless],
      backing: .buffered,
      defer: false
    )
    window.contentView = webView

    let delegate = PdfNavigationDelegate()
    delegate.owner = self
    webView.navigationDelegate = delegate

    pdfWebView = webView
    pdfWindow = window
    pdfDelegate = delegate
    pdfPath = path
    pdfResult = result

    let timeout = DispatchWorkItem { [weak self] in
      self?.failPdf("导出超时，请稍后重试")
    }
    pdfTimeout = timeout
    DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: timeout)

    let baseURL = URL(fileURLWithPath: path).deletingLastPathComponent()
    webView.loadHTMLString(html, baseURL: baseURL)
  }

  fileprivate func pdfDidLoad() {
    // Give WebKit one run-loop turn to lay out fonts and embedded images.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
      guard let self, let webView = self.pdfWebView, let path = self.pdfPath else {
        return
      }
      guard #available(macOS 11.0, *) else {
        self.failPdf("当前系统版本不支持 PDF 导出（需要 macOS 11 或更高）")
        return
      }
      webView.createPDF(configuration: WKPDFConfiguration()) { result in
        switch result {
        case .success(let data):
          if self.writePaginatedPdf(data: data, to: path) {
            self.completePdf(error: nil)
          } else {
            self.failPdf("PDF 分页写入失败")
          }
        case .failure(let error):
          self.failPdf("PDF 渲染失败：\(error.localizedDescription)")
        }
      }
    }
  }

  fileprivate func failPdf(_ message: String) {
    completePdf(error: message)
  }

  /// WebKit produces one very tall vector page. Re-flow it into A4 pages by
  /// scanning the rendered page for blank horizontal bands, so page breaks do
  /// not cut through a line of text. If no blank band is available we fall back
  /// to the exact page boundary.
  private func writePaginatedPdf(data: Data, to path: String) -> Bool {
    guard
      let provider = CGDataProvider(data: data as CFData),
      let source = CGPDFDocument(provider),
      let page = source.page(at: 1)
    else { return false }

    let box = page.getBoxRect(.mediaBox)
    guard box.width > 0, box.height > 0 else { return false }
    let outputWidth: CGFloat = 595.2
    let outputHeight: CGFloat = 841.8
    let topMargin: CGFloat = 36
    let bottomMargin: CGFloat = 36
    let scale = outputWidth / box.width
    let sourcePageHeight = (outputHeight - topMargin - bottomMargin) / scale
    let blankRows = blankRows(in: page, width: box.width, height: box.height)

    let outputURL = URL(fileURLWithPath: path)
    guard
      let consumer = CGDataConsumer(url: outputURL as CFURL)
    else { return false }
    var mediaBox = CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight)
    guard
      let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil)
    else { return false }

    var offset: CGFloat = 0
    var pages = 0
    while offset < box.height - 0.5 && pages < 400 {
      var end = min(offset + sourcePageHeight, box.height)
      if end < box.height - 0.5 {
        // Prefer a blank row in the last 180px before the boundary.
        let minimum = offset + sourcePageHeight * 0.55
        var candidate = end
        var found: CGFloat?
        while candidate >= minimum {
          let row = Int(candidate)
          if row >= 0, row < blankRows.count, blankRows[row] {
            var start = candidate
            while start > minimum {
              let previous = Int(start) - 1
              if previous < 0 || previous >= blankRows.count || !blankRows[previous] {
                break
              }
              start -= 1
            }
            found = (start + candidate) / 2
            break
          }
          candidate -= 1
        }
        if let found, found > offset + 1 {
          end = found
        }
      }

      context.beginPDFPage(nil)
      context.saveGState()
      context.clip(
        to: CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight)
      )
      context.scaleBy(x: scale, y: scale)
      // Map source y=box.height-offset to the top of the content area.
      context.translateBy(
        x: 0,
        y: (outputHeight - topMargin) / scale - (box.height - offset)
      )
      // Draw only the chosen source slice. Without this clip the rest of the
      // tall page would continue below the slice and overlap the next page.
      context.clip(
        to: CGRect(
          x: 0,
          y: box.height - end,
          width: box.width,
          height: max(1, end - offset)
        )
      )
      context.drawPDFPage(page)
      context.restoreGState()
      context.endPDFPage()

      offset = end
      pages += 1
    }
    context.closePDF()
    return pages > 0 && FileManager.default.fileExists(atPath: path)
  }

  private func blankRows(
    in page: CGPDFPage,
    width: CGFloat,
    height: CGFloat
  ) -> [Bool] {
    let pixelWidth = Int(ceil(width))
    let pixelHeight = Int(ceil(height))
    guard pixelWidth > 0, pixelHeight > 0 else { return [] }
    let colorSpace = CGColorSpaceCreateDeviceGray()
    guard
      let bitmap = CGContext(
        data: nil,
        width: pixelWidth,
        height: pixelHeight,
        bitsPerComponent: 8,
        bytesPerRow: pixelWidth,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.none.rawValue
      )
    else { return [] }

    bitmap.setFillColor(gray: 1, alpha: 1)
    bitmap.fill(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
    bitmap.translateBy(x: 0, y: CGFloat(pixelHeight))
    bitmap.scaleBy(x: 1, y: -1)
    bitmap.drawPDFPage(page)
    guard let raw = bitmap.data else { return [] }
    let pixels = raw.assumingMemoryBound(to: UInt8.self)

    var result = [Bool](repeating: false, count: pixelHeight)
    let left = min(max(Int(width * 0.08), 1), pixelWidth - 1)
    let right = min(max(Int(width * 0.92), left + 1), pixelWidth - 1)
    for row in 0..<pixelHeight {
      var blank = true
      let base = row * pixelWidth
      var column = left
      while column < right {
        if pixels[base + column] < 246 {
          blank = false
          break
        }
        column += 2
      }
      result[row] = blank
    }
    // CGBitmapContext stores row 0 at the bottom, while page offsets are
    // measured from the top. Reverse so callers can index by top offset.
    return Array(result.reversed())
  }

  private func completePdf(error: String?) {
    pdfTimeout?.cancel()
    pdfTimeout = nil
    pdfDelegate?.owner = nil
    pdfWebView?.navigationDelegate = nil
    pdfWebView?.stopLoading()
    pdfWindow?.contentView = nil
    pdfWebView = nil
    pdfWindow = nil
    pdfDelegate = nil

    let callback = pdfResult
    pdfResult = nil
    let path = pdfPath
    pdfPath = nil

    if let error {
      if let path, FileManager.default.fileExists(atPath: path) {
        try? FileManager.default.removeItem(atPath: path)
      }
      callback?(FlutterError(code: "pdf_export_failed", message: error, details: nil))
      return
    }
    guard let path, FileManager.default.fileExists(atPath: path) else {
      callback?(FlutterError(code: "pdf_export_failed", message: "PDF 文件不存在", details: nil))
      return
    }
    callback?(true)
  }

  private func listCalendars(result: @escaping FlutterResult) {
    let calendars = eventStore.calendars(for: .event).map { calendar -> [String: Any] in
      return [
        "id": calendar.calendarIdentifier,
        "title": calendar.title,
        "source": calendar.source.title,
        "allowsModifications": calendar.allowsContentModifications,
      ]
    }
    result(calendars)
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if #available(macOS 11.0, *) {
      completionHandler([.banner, .sound])
    } else {
      completionHandler([.alert, .sound])
    }
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    // Closing the window only hides it. The tray and background services must
    // stay alive until the user explicitly chooses "Quit OpenNote".
    return false
  }

  override func applicationShouldHandleReopen(
    _ sender: NSApplication,
    hasVisibleWindows flag: Bool
  ) -> Bool {
    // Reopening from Finder/Spotlight also leaves background mode: restore
    // the Dock tile, the regular activation policy and the window's visibility
    // before showing. A login launch keeps the window ordered out and fully
    // transparent, so this must run even if AppKit thinks a window exists.
    NSApp.setActivationPolicy(.regular)
    mainFlutterWindow?.alphaValue = 1
    mainFlutterWindow?.ignoresMouseEvents = false
    if mainFlutterWindow?.isMiniaturized == true {
      mainFlutterWindow?.deminiaturize(nil)
    }
    mainFlutterWindow?.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    return true
  }

  override func applicationWillTerminate(_ notification: Notification) {
    speech.abort()
    super.applicationWillTerminate(notification)
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}

/// Small wrapper around SFSpeechRecognizer + AVAudioEngine. It keeps the
/// longest live hypothesis; the UI is a live view, not a scrollback browser,
/// and the permanent copy is created only on stop.
private final class SpeechRecognitionController {
  private var engine: AVAudioEngine?
  private var request: SFSpeechAudioBufferRecognitionRequest?
  private var task: SFSpeechRecognitionTask?
  private var recognizer: SFSpeechRecognizer?
  private var state = "idle"
  private var liveText = ""
  // Live microphone recognition reports only the current phrase, not the whole
  // session. Keep the merged phrases so earlier speech is never replaced by the
  // newest partial hypothesis.
  private var phrases: [String] = []
  private var error: String?
  private var onDevice = false
  private var stopping = false
  private var startedAt: Date?

  func poll() -> [String: Any] {
    return [
      "state": state,
      "text": liveText,
      "error": error ?? "",
      "onDevice": onDevice,
    ]
  }

  private func ingest(_ result: SFSpeechRecognitionResult) {
    let text = result.bestTranscription.formattedString
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return }
    if let previous = phrases.last {
      if Self.shouldReplace(previous, with: text) {
        phrases[phrases.count - 1] = text
      } else if !Self.isCovered(text, by: previous) {
        phrases.append(text)
      }
    } else {
      phrases.append(text)
    }
    liveText = phrases.joined(separator: "\n")
  }

  /// True when `text` is a longer/newer version of `previous`.
  private static func shouldReplace(_ previous: String, with text: String) -> Bool {
    if text == previous { return true }
    if text.hasPrefix(previous) || text.contains(previous) { return true }
    if previous.hasPrefix(text) || previous.contains(text) { return false }

    let shortest = min(text.count, previous.count)
    if shortest >= 3 {
      let prefix = commonPrefix(text, previous)
      if Double(prefix) / Double(shortest) >= 0.7 { return true }
    }
    if shortest >= 4 {
      let longest = max(text.count, previous.count)
      let distance = editDistance(text, previous)
      if 1.0 - Double(distance) / Double(longest) >= 0.62 { return true }
    }
    return false
  }

  /// True when the new phrase is already a shorter part of the previous one.
  private static func isCovered(_ text: String, by previous: String) -> Bool {
    previous.contains(text)
  }

  private static func commonPrefix(_ left: String, _ right: String) -> Int {
    var count = 0
    for (a, b) in zip(left, right) {
      if a != b { break }
      count += 1
    }
    return count
  }

  private static func editDistance(_ left: String, _ right: String) -> Int {
    let a = Array(left)
    let b = Array(right)
    guard !a.isEmpty else { return b.count }
    guard !b.isEmpty else { return a.count }
    var previous = Array(0...b.count)
    var current = [Int](repeating: 0, count: b.count + 1)
    for i in 1...a.count {
      current[0] = i
      for j in 1...b.count {
        let cost = a[i - 1] == b[j - 1] ? 0 : 1
        current[j] = min(
          previous[j] + 1,
          current[j - 1] + 1,
          previous[j - 1] + cost
        )
      }
      swap(&previous, &current)
    }
    return previous[b.count]
  }

  func start(locale: String, completion: @escaping ([String: Any]) -> Void) {
    if state == "listening" {
      completion(["ok": true, "onDevice": onDevice])
      return
    }
    error = nil
    liveText = ""
    phrases.removeAll()
    stopping = false
    state = "starting"
    SFSpeechRecognizer.requestAuthorization { [weak self] status in
      guard status == .authorized else {
        DispatchQueue.main.async {
          self?.fail("未获得语音识别权限，请在系统设置中允许 OpenNote 使用语音识别")
          completion(["ok": false, "error": self?.error ?? "未获得语音识别权限"])
        }
        return
      }
      AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
        guard granted else {
          DispatchQueue.main.async {
            self?.fail("未获得麦克风权限，请在系统设置中允许 OpenNote 使用麦克风")
            completion(["ok": false, "error": self?.error ?? "未获得麦克风权限"])
          }
          return
        }
        DispatchQueue.main.async {
          self?.begin(locale: locale, completion: completion)
        }
      }
    }
  }

  private func begin(locale: String, completion: @escaping ([String: Any]) -> Void) {
    guard !stopping else {
      completion(["ok": false, "error": "实时转录已取消"])
      return
    }
    guard AVCaptureDevice.default(for: .audio) != nil else {
      fail("没有检测到麦克风，无法开始实时转录")
      completion(["ok": false, "error": error ?? "没有检测到麦克风"])
      return
    }
    guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale)) else {
      fail("系统不支持 \(locale) 的语音识别")
      completion(["ok": false, "error": error ?? "系统不支持该语言"])
      return
    }
    guard recognizer.isAvailable else {
      fail("系统语音识别不可用。请检查「系统设置 › 键盘 › 听写」是否已开启，或稍后重试。")
      completion(["ok": false, "error": error ?? "系统语音识别不可用"])
      return
    }
    let request = SFSpeechAudioBufferRecognitionRequest()
    request.shouldReportPartialResults = true
    request.taskHint = .dictation
    onDevice = recognizer.supportsOnDeviceRecognition
    request.requiresOnDeviceRecognition = onDevice

    let engine = AVAudioEngine()
    let input = engine.inputNode
    let format = input.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0 else {
      fail("没有可用的麦克风输入")
      completion(["ok": false, "error": error ?? "没有可用的麦克风输入"])
      return
    }

    input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
      request.append(buffer)
    }
    engine.prepare()
    do {
      try engine.start()
    } catch {
      input.removeTap(onBus: 0)
      fail("无法启动麦克风：\(error.localizedDescription)")
      completion(["ok": false, "error": self.error ?? "无法启动麦克风"])
      return
    }

    self.engine = engine
    self.request = request
    self.recognizer = recognizer
    state = "listening"
    startedAt = Date()
    task = recognizer.recognitionTask(with: request) { [weak self] result, taskError in
      guard let self else { return }
      DispatchQueue.main.async {
        if let result {
          self.ingest(result)
        }
        if let taskError, !self.stopping {
          self.fail(self.speechFailure(taskError.localizedDescription))
        }
      }
    }
    completion(["ok": true, "onDevice": onDevice])
  }

  func stop(completion: @escaping ([String: Any]) -> Void) {
    guard state == "listening" || state == "starting" else {
      completion(["ok": true, "text": liveText])
      return
    }
    stopping = true
    state = "stopping"
    engine?.stop()
    if let engine {
      engine.inputNode.removeTap(onBus: 0)
    }
    request?.endAudio()
    // Give the recognizer a moment to deliver the final hypothesis before we
    // cancel the task; the method result is what becomes the note.
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
      guard let self else { return }
      self.task?.cancel()
      self.task = nil
      self.engine = nil
      self.request = nil
      self.recognizer = nil
      self.state = "idle"
      self.error = nil
      completion(["ok": true, "text": self.liveText])
    }
  }

  func abort() {
    task?.cancel()
    task = nil
    engine?.stop()
    if let engine {
      engine.inputNode.removeTap(onBus: 0)
    }
    engine = nil
    request = nil
    recognizer = nil
    state = "idle"
  }

  /// Speech.framework reports the system-level "Siri and Dictation are
  /// disabled" condition as a generic task error. Turn it into an instruction
  /// the user can act on instead of a transient technical message.
  private func speechFailure(_ raw: String) -> String {
    let lower = raw.lowercased()
    if lower.contains("siri") || lower.contains("dictation") || lower.contains("听写") {
      return "系统听写未开启。请到「系统设置 › 键盘 › 听写」开启听写（或启用 Siri）后重试。"
    }
    return "系统语音识别中断：\(raw)"
  }

  private func fail(_ message: String) {
    error = message
    state = "error"
    stopping = true
    engine?.stop()
    if let engine {
      engine.inputNode.removeTap(onBus: 0)
    }
    task?.cancel()
    engine = nil
    request = nil
    task = nil
  }
}

private final class PdfNavigationDelegate: NSObject, WKNavigationDelegate {
  weak var owner: AppDelegate?

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    owner?.pdfDidLoad()
  }

  func webView(
    _ webView: WKWebView,
    didFail navigation: WKNavigation!,
    withError error: Error
  ) {
    owner?.failPdf("页面加载失败：\(error.localizedDescription)")
  }

  func webView(
    _ webView: WKWebView,
    didFailProvisionalNavigation navigation: WKNavigation!,
    withError error: Error
  ) {
    owner?.failPdf("页面加载失败：\(error.localizedDescription)")
  }
}
