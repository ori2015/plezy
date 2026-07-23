import Flutter
import UIKit
import AVFoundation
import MediaPlayer
import UniformTypeIdentifiers

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var deviceAdjustmentChannel: FlutterMethodChannel?
  private var originalBrightness: CGFloat?
  private var volumeView: MPVolumeView?
  private weak var volumeSlider: UISlider?
  private var localMediaPicker: LocalMediaPicker?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Configure audio session for media playback. Not activated here: the
    // session is non-mixing, so activation stops other apps' audio — it is
    // claimed when playback actually starts.
    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playback, mode: .default)
    } catch {
      print("Failed to configure audio session: \(error)")
    }

    application.beginReceivingRemoteControlEvents()

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    // Register MPV player plugin
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MpvPlayerPlugin") {
      MpvPlayerPlugin.register(with: registrar)
    }

    // Register the audio-only MPV player plugin (music playback)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MpvAudioPlayerPlugin") {
      MpvAudioPlayerPlugin.register(with: registrar)
    }

    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AtmosProbePlugin") {
      AtmosProbePlugin.register(with: registrar)
    }

    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "DeviceAdjustmentChannel") {
      registerDeviceAdjustmentChannel(messenger: registrar.messenger())
    }

    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "LocalMediaPicker") {
      let picker = LocalMediaPicker(messenger: registrar.messenger()) { [weak self] in
        self?.topViewController
      }
      localMediaPicker = picker
    }
  }

  private func registerDeviceAdjustmentChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "com.plezy/device_adjustment", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      DispatchQueue.main.async {
        self?.handleDeviceAdjustmentCall(call, result: result)
      }
    }
    deviceAdjustmentChannel = channel
  }

  private func handleDeviceAdjustmentCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "getBrightness":
      result(Double(UIScreen.main.brightness))
    case "setBrightness":
      guard let value = normalizedArgument(call.arguments, result: result) else { return }
      if originalBrightness == nil {
        originalBrightness = UIScreen.main.brightness
      }
      UIScreen.main.brightness = CGFloat(value)
      result(nil)
    case "restoreBrightness":
      if let originalBrightness = originalBrightness {
        UIScreen.main.brightness = originalBrightness
        self.originalBrightness = nil
      }
      result(nil)
    case "getMediaVolume":
      result(Double(AVAudioSession.sharedInstance().outputVolume))
    case "setMediaVolume":
      guard let value = normalizedArgument(call.arguments, result: result) else { return }
      if setMediaVolume(value) {
        result(nil)
      } else {
        result(
          FlutterError(code: "DEVICE_ADJUSTMENT_UNAVAILABLE", message: "System volume slider unavailable", details: nil)
        )
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func normalizedArgument(_ arguments: Any?, result: @escaping FlutterResult) -> Double? {
    guard let value = arguments as? NSNumber else {
      result(FlutterError(code: "INVALID_ARGUMENT", message: "Expected a numeric value", details: nil))
      return nil
    }
    let doubleValue = value.doubleValue
    guard doubleValue.isFinite else {
      result(FlutterError(code: "INVALID_ARGUMENT", message: "Expected a finite numeric value", details: nil))
      return nil
    }
    return min(1.0, max(0.0, doubleValue))
  }

  private func setMediaVolume(_ value: Double) -> Bool {
    guard let slider = ensureVolumeSlider() else { return false }
    slider.setValue(Float(value), animated: false)
    slider.sendActions(for: .valueChanged)
    slider.sendActions(for: .touchUpInside)
    return true
  }

  private func ensureVolumeSlider() -> UISlider? {
    if let volumeSlider = volumeSlider { return volumeSlider }

    let volumeView = self.volumeView ?? MPVolumeView(frame: CGRect(x: -1000, y: -1000, width: 1, height: 1))
    volumeView.showsRouteButton = false
    volumeView.showsVolumeSlider = true
    volumeView.alpha = 0.01
    volumeView.isUserInteractionEnabled = false

    if volumeView.superview == nil {
      activeWindow?.addSubview(volumeView)
    }
    volumeView.layoutIfNeeded()

    self.volumeView = volumeView
    let slider = findVolumeSlider(in: volumeView)
    volumeSlider = slider
    return slider
  }

  private func findVolumeSlider(in view: UIView) -> UISlider? {
    if let slider = view as? UISlider { return slider }
    for subview in view.subviews {
      if let slider = findVolumeSlider(in: subview) { return slider }
    }
    return nil
  }

  private var activeWindow: UIWindow? {
    if #available(iOS 13.0, *) {
      for scene in UIApplication.shared.connectedScenes {
        guard let windowScene = scene as? UIWindowScene else { continue }
        if let keyWindow = windowScene.windows.first(where: { $0.isKeyWindow }) {
          return keyWindow
        }
      }
      for scene in UIApplication.shared.connectedScenes {
        guard let windowScene = scene as? UIWindowScene, let window = windowScene.windows.first else { continue }
        return window
      }
      return nil
    }

    return UIApplication.shared.windows.first(where: { $0.isKeyWindow }) ?? UIApplication.shared.windows.first
  }

  private var topViewController: UIViewController? {
    var controller = activeWindow?.rootViewController
    while let presented = controller?.presentedViewController {
      controller = presented
    }
    if let navigation = controller as? UINavigationController {
      return navigation.visibleViewController ?? navigation
    }
    if let tabs = controller as? UITabBarController {
      return tabs.selectedViewController ?? tabs
    }
    return controller
  }
}

private final class LocalMediaPicker: NSObject, UIDocumentPickerDelegate {
  private enum SelectionKind {
    case video
    case folder
  }

  private struct ScopedResource {
    let url: URL
    let didStartAccessing: Bool
  }

  private static let foldersDefaultsKey = "com.plezy.local_media.folders"
  private static let videoExtensions: Set<String> = [
    "mp4", "m4v", "mkv", "mov", "avi", "webm", "ts", "m2ts", "mts",
    "mpg", "mpeg", "vob", "wmv", "asf", "flv", "f4v", "3gp", "ogv",
    "divx", "rm", "rmvb",
  ]

  private let channel: FlutterMethodChannel
  private let presenter: () -> UIViewController?
  private let scanQueue = DispatchQueue(label: "com.plezy.local_media.scan", qos: .userInitiated)
  private var pendingResult: FlutterResult?
  private var pendingSelectionKind: SelectionKind?
  private var resources: [String: ScopedResource] = [:]
  private var folderResources: [String: ScopedResource] = [:]

  init(messenger: FlutterBinaryMessenger, presenter: @escaping () -> UIViewController?) {
    channel = FlutterMethodChannel(name: "com.plezy/local_media", binaryMessenger: messenger)
    self.presenter = presenter
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      DispatchQueue.main.async {
        self?.handle(call, result: result)
      }
    }
  }

  deinit {
    for resource in resources.values where resource.didStartAccessing {
      resource.url.stopAccessingSecurityScopedResource()
    }
    for resource in folderResources.values where resource.didStartAccessing {
      resource.url.stopAccessingSecurityScopedResource()
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "pickVideo":
      presentPicker(result: result)
    case "pickFolder":
      presentFolderPicker(result: result)
    case "loadLibrary":
      loadLibrary { library in result(library) }
    case "removeFolder":
      guard
        let arguments = call.arguments as? [String: Any],
        let folderId = arguments["folderId"] as? String
      else {
        result(FlutterError(code: "INVALID_ARGUMENT", message: "Missing folder id", details: nil))
        return
      }
      removeFolder(folderId)
      result(nil)
    case "release":
      guard
        let arguments = call.arguments as? [String: Any],
        let token = arguments["accessToken"] as? String
      else {
        result(FlutterError(code: "INVALID_ARGUMENT", message: "Missing access token", details: nil))
        return
      }
      release(token)
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func presentPicker(result: @escaping FlutterResult) {
    guard pendingResult == nil else {
      result(FlutterError(code: "PICKER_ACTIVE", message: "A media picker is already open", details: nil))
      return
    }
    guard let presenter = presenter() else {
      result(FlutterError(code: "NO_PRESENTER", message: "Unable to present the media picker", details: nil))
      return
    }

    var contentTypes = [UTType.movie, UTType.video]
    contentTypes.append(contentsOf: Self.videoExtensions.compactMap { UTType(filenameExtension: $0) })
    contentTypes = contentTypes.reduce(into: []) { types, type in
      if !types.contains(where: { $0.identifier == type.identifier }) {
        types.append(type)
      }
    }

    let picker = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: false)
    picker.delegate = self
    picker.allowsMultipleSelection = false
    picker.shouldShowFileExtensions = true
    pendingResult = result
    pendingSelectionKind = .video
    presenter.present(picker, animated: true)
  }

  private func presentFolderPicker(result: @escaping FlutterResult) {
    guard pendingResult == nil else {
      result(FlutterError(code: "PICKER_ACTIVE", message: "A media picker is already open", details: nil))
      return
    }
    guard let presenter = presenter() else {
      result(FlutterError(code: "NO_PRESENTER", message: "Unable to present the folder picker", details: nil))
      return
    }

    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
    picker.delegate = self
    picker.allowsMultipleSelection = false
    pendingResult = result
    pendingSelectionKind = .folder
    presenter.present(picker, animated: true)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    completePending(with: nil)
  }

  func documentPicker(
    _ controller: UIDocumentPickerViewController,
    didPickDocumentsAt urls: [URL]
  ) {
    guard let originalURL = urls.first else {
      completePending(with: nil)
      return
    }

    if pendingSelectionKind == .folder {
      addFolder(originalURL)
      return
    }

    let didStartAccessing = originalURL.startAccessingSecurityScopedResource()
    var coordinatedURL = originalURL
    var coordinationError: NSError?
    NSFileCoordinator().coordinate(
      readingItemAt: originalURL,
      options: .withoutChanges,
      error: &coordinationError
    ) { url in
      coordinatedURL = url
    }

    if let coordinationError {
      if didStartAccessing {
        originalURL.stopAccessingSecurityScopedResource()
      }
      completePending(
        with: FlutterError(
          code: "FILE_ACCESS_FAILED",
          message: coordinationError.localizedDescription,
          details: nil
        )
      )
      return
    }

    let token = UUID().uuidString
    resources[token] = ScopedResource(url: originalURL, didStartAccessing: didStartAccessing)
    completePending(
      with: [
        "uri": coordinatedURL.absoluteString,
        "name": coordinatedURL.lastPathComponent,
        "accessToken": token,
      ]
    )
  }

  private func release(_ token: String) {
    guard let resource = resources.removeValue(forKey: token), resource.didStartAccessing else { return }
    resource.url.stopAccessingSecurityScopedResource()
  }

  private func addFolder(_ url: URL) {
    let didStartAccessing = url.startAccessingSecurityScopedResource()
    do {
      let bookmark = try url.bookmarkData(
        options: .minimalBookmark,
        includingResourceValuesForKeys: nil,
        relativeTo: nil
      )
      var records = folderRecords
      if records.contains(where: { record in
        guard
          let bookmarkString = record["bookmark"] as? String,
          let data = Data(base64Encoded: bookmarkString),
          let resolved = try? resolveBookmark(data)
        else { return false }
        return resolved.url.standardizedFileURL.path == url.standardizedFileURL.path
      }) {
        if didStartAccessing {
          url.stopAccessingSecurityScopedResource()
        }
        loadLibrary { [weak self] library in self?.completePending(with: library) }
        return
      }

      let folderId = UUID().uuidString
      records.append([
        "id": folderId,
        "name": url.lastPathComponent,
        "bookmark": bookmark.base64EncodedString(),
      ])
      folderRecords = records
      folderResources[folderId] = ScopedResource(url: url, didStartAccessing: didStartAccessing)
      loadLibrary { [weak self] library in self?.completePending(with: library) }
    } catch {
      if didStartAccessing {
        url.stopAccessingSecurityScopedResource()
      }
      completePending(
        with: FlutterError(code: "BOOKMARK_FAILED", message: error.localizedDescription, details: nil)
      )
    }
  }

  private var folderRecords: [[String: Any]] {
    get {
      UserDefaults.standard.array(forKey: Self.foldersDefaultsKey) as? [[String: Any]] ?? []
    }
    set {
      UserDefaults.standard.set(newValue, forKey: Self.foldersDefaultsKey)
    }
  }

  private func resolveBookmark(_ data: Data) throws -> (url: URL, stale: Bool) {
    var isStale = false
    let url = try URL(
      resolvingBookmarkData: data,
      options: .withoutUI,
      relativeTo: nil,
      bookmarkDataIsStale: &isStale
    )
    return (url, isStale)
  }

  private func loadLibrary(completion: @escaping ([String: Any]) -> Void) {
    var folders: [[String: Any]] = []
    var roots: [(folderId: String, url: URL)] = []
    var records = folderRecords
    var recordsChanged = false

    for index in records.indices {
      guard
        let folderId = records[index]["id"] as? String,
        let name = records[index]["name"] as? String,
        let bookmarkString = records[index]["bookmark"] as? String,
        let bookmark = Data(base64Encoded: bookmarkString)
      else { continue }

      do {
        let resolved = try resolveBookmark(bookmark)
        let resource: ScopedResource
        if let existing = folderResources[folderId], existing.didStartAccessing {
          resource = existing
        } else {
          let didStartAccessing = resolved.url.startAccessingSecurityScopedResource()
          resource = ScopedResource(url: resolved.url, didStartAccessing: didStartAccessing)
          folderResources[folderId] = resource
        }

        var isDirectory: ObjCBool = false
        guard
          FileManager.default.fileExists(atPath: resource.url.path, isDirectory: &isDirectory),
          isDirectory.boolValue
        else {
          folders.append(["id": folderId, "name": name, "isAvailable": false])
          continue
        }

        if resolved.stale {
          let refreshed = try resolved.url.bookmarkData(
            options: .minimalBookmark,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
          )
          records[index]["bookmark"] = refreshed.base64EncodedString()
          recordsChanged = true
        }

        folders.append(["id": folderId, "name": name, "isAvailable": true])
        roots.append((folderId: folderId, url: resource.url))
      } catch {
        folders.append(["id": folderId, "name": name, "isAvailable": false])
      }
    }

    if recordsChanged {
      folderRecords = records
    }
    let folderSnapshot = folders
    let rootsToScan = roots
    scanQueue.async { [weak self] in
      guard let self else { return }
      var videos: [[String: Any]] = []
      for root in rootsToScan {
        videos.append(contentsOf: self.scanVideos(folderId: root.folderId, folderURL: root.url))
      }
      let videoSnapshot = videos
      DispatchQueue.main.async {
        completion(["folders": folderSnapshot, "videos": videoSnapshot])
      }
    }
  }

  private func scanVideos(folderId: String, folderURL: URL) -> [[String: Any]] {
    let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
    guard
      let enumerator = FileManager.default.enumerator(
        at: folderURL,
        includingPropertiesForKeys: keys,
        options: [.skipsHiddenFiles, .skipsPackageDescendants]
      )
    else { return [] }

    var videoFiles: [(url: URL, size: Int?)] = []
    var subtitlesByCompanionKey: [String: URL] = [:]
    var subtitlesByEpisodeKey: [String: [URL]] = [:]
    for case let fileURL as URL in enumerator {
      let values = try? fileURL.resourceValues(forKeys: Set(keys))
      guard values?.isRegularFile == true else { continue }

      let fileExtension = fileURL.pathExtension.lowercased()
      if fileExtension == "srt" {
        subtitlesByCompanionKey[companionKey(for: fileURL)] = fileURL
        if let key = episodeKey(for: fileURL) {
          subtitlesByEpisodeKey[key, default: []].append(fileURL)
        }
      } else if Self.videoExtensions.contains(fileExtension) {
        videoFiles.append((url: fileURL, size: values?.fileSize))
      }
    }

    var videos: [[String: Any]] = []
    for file in videoFiles {
      let fileURL = file.url
      let relativePath = String(fileURL.path.dropFirst(folderURL.path.count))
        .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
      guard !relativePath.isEmpty else { continue }

      var video: [String: Any] = [
        "id": "\(folderId):\(relativePath)",
        "folderId": folderId,
        "uri": fileURL.absoluteString,
        "name": fileURL.lastPathComponent,
        "relativePath": relativePath,
      ]
      if let fileSize = file.size {
        video["sizeBytes"] = fileSize
      }
      var subtitleURL = subtitlesByCompanionKey[companionKey(for: fileURL)]
      if subtitleURL == nil,
         let key = episodeKey(for: fileURL),
         let candidates = subtitlesByEpisodeKey[key],
         candidates.count == 1 {
        subtitleURL = candidates[0]
      }
      if let subtitleURL {
        video["subtitleUri"] = subtitleURL.absoluteString
        video["subtitleName"] = subtitleURL.lastPathComponent
      }
      videos.append(video)
    }
    return videos
  }

  private func companionKey(for url: URL) -> String {
    let directory = url.deletingLastPathComponent().standardizedFileURL.path
    let baseName = url.deletingPathExtension().lastPathComponent
    return "\(directory)/\(baseName)"
      .precomposedStringWithCanonicalMapping
      .lowercased()
  }

  private func episodeKey(for url: URL) -> String? {
    let baseName = url.deletingPathExtension().lastPathComponent
      .precomposedStringWithCanonicalMapping
      .lowercased()
    guard
      let match = baseName.range(
        of: #"s\d{1,2}e\d{1,3}"#,
        options: .regularExpression
      )
    else { return nil }
    let directory = url.deletingLastPathComponent().standardizedFileURL.path
      .precomposedStringWithCanonicalMapping
      .lowercased()
    return "\(directory)/\(baseName[match])"
  }

  private func removeFolder(_ folderId: String) {
    if let resource = folderResources.removeValue(forKey: folderId), resource.didStartAccessing {
      resource.url.stopAccessingSecurityScopedResource()
    }
    folderRecords = folderRecords.filter { $0["id"] as? String != folderId }
  }

  private func completePending(with value: Any?) {
    let result = pendingResult
    pendingResult = nil
    pendingSelectionKind = nil
    result?(value)
  }
}
