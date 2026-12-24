#include "flutter_window.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <sapi.h>
#include <wrl/client.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"

namespace {
using Microsoft::WRL::ComPtr;

// SAPI desktop tokens are installed locally. Do not use the default voice
// when an installed Mandarin voice is unavailable. COM is initialized in main.
ComPtr<ISpVoice> MandarinVoice() {
  ComPtr<ISpObjectTokenCategory> category;
  ComPtr<IEnumSpObjectTokens> voices;
  ComPtr<ISpObjectToken> token;
  ComPtr<ISpVoice> speaker;
  if (FAILED(CoCreateInstance(CLSID_SpObjectTokenCategory, nullptr,
                              CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&category))) ||
      FAILED(category->SetId(SPCAT_VOICES, FALSE)) ||
      FAILED(category->EnumTokens(L"Language=804", nullptr, &voices)) ||
      voices->Next(1, &token, nullptr) != S_OK ||
      FAILED(CoCreateInstance(CLSID_SpVoice, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(&speaker))) ||
      FAILED(speaker->SetVoice(token.Get()))) {
    return {};
  }
  return speaker;
}

void RegisterAlerts(flutter::BinaryMessenger* messenger) {
  using Value = flutter::EncodableValue;
  flutter::MethodChannel<Value> channel(messenger, "vega/local-alerts",
                                         &flutter::StandardMethodCodec::GetInstance());
  channel.SetMethodCallHandler(
      [voice = ComPtr<ISpVoice>()](const flutter::MethodCall<Value>& call,
          std::unique_ptr<flutter::MethodResult<Value>> result) mutable {
        if (call.method_name() != "speak") {
          result->NotImplemented();
          return;
        }
        const auto* text = std::get_if<std::string>(call.arguments());
        const DWORD flags = SPF_ASYNC | SPF_PURGEBEFORESPEAK | SPF_IS_NOT_XML;
        if (!text) {
          const bool stopped = !voice || SUCCEEDED(voice->Speak(nullptr, flags, nullptr));
          if (!stopped) voice.Reset();
          result->Success(Value(stopped));
          return;
        }
        if (!voice) voice = MandarinVoice();
        int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text->c_str(),
                                    -1, nullptr, 0);
        std::wstring message(n, L'\0');
        bool ok = voice && n > 0 &&
            MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text->c_str(),
                                -1, message.data(), n) &&
            SUCCEEDED(voice->Speak(message.c_str(), flags, nullptr));
        if (!ok) voice.Reset();
        result->Success(Value(ok));
      });
}
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  RegisterAlerts(flutter_controller_->engine()->messenger());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
