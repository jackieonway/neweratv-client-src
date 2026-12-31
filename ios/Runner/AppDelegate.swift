import AVFoundation
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var media: FlutterMethodChannel?
  private var immersive: FlutterMethodChannel?
  private var previousIdleTimerDisabled = false

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    media = FlutterMethodChannel(name: "neweratv/audio", binaryMessenger: engineBridge.applicationRegistrar.messenger())
    immersive = FlutterMethodChannel(name: "neweratv/immersive_playback", binaryMessenger: engineBridge.applicationRegistrar.messenger())
    immersive?.setMethodCallHandler { [weak self] call, result in
      guard let self else { return }
      switch call.method {
      case "enter":
        previousIdleTimerDisabled = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        result(nil)
      case "leave":
        UIApplication.shared.isIdleTimerDisabled = previousIdleTimerDisabled
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    NotificationCenter.default.addObserver(self, selector: #selector(audioInterrupted),
      name: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance())
  }

  @objc private func audioInterrupted(_ notification: Notification) {
    guard let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
          type == AVAudioSession.InterruptionType.began.rawValue else { return }
    DispatchQueue.main.async { [weak self] in
      self?.media?.invokeMethod("interrupted", arguments: nil)
    }
  }
}
