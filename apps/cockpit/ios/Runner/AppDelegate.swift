import AVFoundation
import CoreHaptics
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let speech = AVSpeechSynthesizer()

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let channel = FlutterMethodChannel(
      name: "vega/local-alerts", binaryMessenger: engineBridge.applicationRegistrar.messenger())
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(false) }
      let active = UIApplication.shared.applicationState == .active
      switch call.method {
      case "speak":
        speech.stopSpeaking(at: .immediate)
        guard let text = call.arguments as? String else { return result(true) }
        // Only installed system voices. Don't fall back to a third-party provider.
        guard active, let voice = AVSpeechSynthesisVoice.speechVoices().first(where: {
          $0.language == "zh-CN" && $0.identifier.hasPrefix("com.apple.")
        }) else { return result(false) }
        let alert = AVSpeechUtterance(string: text)
        alert.voice = voice
        speech.speak(alert)
        result(true)
      case "vibrate":
        guard let ms = call.arguments as? Int, ms > 0 else { return result(true) }
        guard active, CHHapticEngine.capabilitiesForHardware().supportsHaptics else {
          return result(false)
        }
        // One local impact per edge; UIKit does not expose pulse duration.
        UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: min(CGFloat(ms) / 160, 1))
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  func stopAlerts() {
    speech.stopSpeaking(at: .immediate)
  }
}
