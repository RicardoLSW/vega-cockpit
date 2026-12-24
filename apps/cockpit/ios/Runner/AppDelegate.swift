import AVFoundation
import CoreHaptics
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var speech: AVSpeechSynthesizer?
  private lazy var impact = UIImpactFeedbackGenerator(style: .medium)

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let channel = FlutterMethodChannel(
      name: "vega/local-alerts", binaryMessenger: engineBridge.applicationRegistrar.messenger())
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(false) }
      let active = UIApplication.shared.applicationState == .active
      switch call.method {
      case "speak":
        stopAlerts()
        guard let text = call.arguments as? String else { return result(true) }
        // Only installed system voices. Don't fall back to a third-party provider.
        // A late edge is discarded, not a permanent loss of device capability.
        guard active else { return result(true) }
        guard let voice = AVSpeechSynthesisVoice.speechVoices().first(where: {
          $0.language == "zh-CN" && $0.identifier.hasPrefix("com.apple.")
        }) else { return result(false) }
        let alert = AVSpeechUtterance(string: text)
        alert.voice = voice
        // Never queue an alert behind an utterance still being cancelled.
        speech = AVSpeechSynthesizer()
        speech?.speak(alert)
        result(true)
      case "vibrate":
        guard let ms = call.arguments as? Int, ms > 0 else { return result(true) }
        guard active else { return result(true) }
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else {
          return result(false)
        }
        // One local impact per edge; UIKit does not expose pulse duration.
        impact.impactOccurred(intensity: min(CGFloat(ms) / 160, 1))
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  func stopAlerts() {
    speech?.stopSpeaking(at: .immediate)
    speech = nil
  }
}
