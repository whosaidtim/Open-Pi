#include "flutter_window.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>
#include <wincrypt.h>

#pragma comment(lib, "crypt32.lib")

#include <optional>
#include <string>
#include <vector>

#include "flutter/generated_plugin_registrant.h"

namespace {

const char kAlphabet[] =
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

std::string Base64Encode(const std::vector<BYTE>& data) {
  std::string out;
  size_t i = 0;
  while (i < data.size()) {
    unsigned int octet_a = data[i++];
    unsigned int octet_b = i < data.size() ? data[i++] : 0;
    unsigned int octet_c = i < data.size() ? data[i++] : 0;
    unsigned int triple = (octet_a << 16) | (octet_b << 8) | octet_c;
    out += kAlphabet[(triple >> 18) & 0x3F];
    out += kAlphabet[(triple >> 12) & 0x3F];
    out += kAlphabet[(triple >> 6) & 0x3F];
    out += kAlphabet[triple & 0x3F];
  }
  size_t padding = (3 - data.size() % 3) % 3;
  for (size_t p = 0; p < padding; ++p) {
    out[out.size() - 1 - p] = '=';
  }
  return out;
}

bool Base64Decode(const std::string& input, std::vector<BYTE>* out) {
  int table[256];
  for (int i = 0; i < 256; ++i) table[i] = -1;
  for (int i = 0; kAlphabet[i] != '\0'; ++i) {
    table[static_cast<unsigned char>(kAlphabet[i])] = i;
  }
  int value = 0;
  int bits = 0;
  for (char ch : input) {
    unsigned char c = static_cast<unsigned char>(ch);
    if (table[c] == -1) {
      if (ch == '=') break;
      continue;
    }
    value = (value << 6) | table[c];
    bits += 6;
    if (bits >= 8) {
      bits -= 8;
      out->push_back(static_cast<BYTE>((value >> bits) & 0xFF));
    }
  }
  return true;
}

bool DpapiEncrypt(const std::string& plain, std::string* encoded) {
  DATA_BLOB input{static_cast<DWORD>(plain.size()),
                    reinterpret_cast<BYTE*>(const_cast<char*>(plain.data()))};
  DATA_BLOB output{};
  if (!CryptProtectData(&input, nullptr, nullptr, nullptr, nullptr,
                        CRYPTPROTECT_UI_FORBIDDEN, &output)) {
    return false;
  }
  std::vector<BYTE> bytes(output.pbData, output.pbData + output.cbData);
  LocalFree(output.pbData);
  *encoded = Base64Encode(bytes);
  return true;
}

bool DpapiDecrypt(const std::string& encoded, std::string* plain) {
  std::vector<BYTE> bytes;
  if (!Base64Decode(encoded, &bytes)) return false;
  DATA_BLOB input{static_cast<DWORD>(bytes.size()), bytes.data()};
  DATA_BLOB output{};
  if (!CryptUnprotectData(&input, nullptr, nullptr, nullptr, nullptr,
                          CRYPTPROTECT_UI_FORBIDDEN, &output)) {
    return false;
  }
  plain->assign(reinterpret_cast<char*>(output.pbData), output.cbData);
  LocalFree(output.pbData);
  return true;
}

std::string ArgumentString(const flutter::MethodCall<flutter::EncodableValue>& call,
                           const char* key) {
  const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
  if (args == nullptr) return "";
  auto it = args->find(flutter::EncodableValue(key));
  if (it == args->end()) return "";
  const auto* value = std::get_if<std::string>(&it->second);
  return value == nullptr ? "" : *value;
}

// Bewusst ohne Besitzer: Der Kanal lebt bis zum Prozessende und wird
// deshalb absichtlich nie freigegeben.
void RegisterSecureCryptoChannel(flutter::BinaryMessenger* messenger) {
  auto* channel = new flutter::MethodChannel<flutter::EncodableValue>(
      messenger, "de.whosaidtim.openpi/crypto",
      &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        if (call.method_name() == "encrypt") {
          std::string encoded;
          if (DpapiEncrypt(ArgumentString(call, "text"), &encoded)) {
            result->Success(flutter::EncodableValue(encoded));
          } else {
            result->Error("encrypt_failed", "DPAPI-Verschlüsselung fehlgeschlagen.");
          }
        } else if (call.method_name() == "decrypt") {
          std::string plain;
          if (DpapiDecrypt(ArgumentString(call, "blob"), &plain)) {
            result->Success(flutter::EncodableValue(plain));
          } else {
            result->Error("decrypt_failed", "DPAPI-Entschlüsselung fehlgeschlagen.");
          }
        } else {
          result->NotImplemented();
        }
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
  RegisterSecureCryptoChannel(flutter_controller_->engine()->messenger());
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
