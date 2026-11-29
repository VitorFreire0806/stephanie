#include "flutter_window.h"

#include <flutter/standard_method_codec.h>
#include <objidl.h>
#include <gdiplus.h>
#include <shlwapi.h>

#include <algorithm>
#include <vector>

#include <optional>
#include <string>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {

ULONG_PTR g_gdiplus_token = 0;

// Codificador JPEG do GDI+.
bool JpegEncoder(CLSID* clsid) {
  UINT count = 0, size = 0;
  Gdiplus::GetImageEncodersSize(&count, &size);
  if (size == 0) return false;
  std::vector<BYTE> buffer(size);
  auto* codecs = reinterpret_cast<Gdiplus::ImageCodecInfo*>(buffer.data());
  Gdiplus::GetImageEncoders(count, size, codecs);
  for (UINT i = 0; i < count; ++i) {
    if (wcscmp(codecs[i].MimeType, L"image/jpeg") == 0) {
      *clsid = codecs[i].Clsid;
      return true;
    }
  }
  return false;
}

// Print de todos os monitores, reduzido para no máximo max_width de largura.
std::vector<uint8_t> CaptureScreenJpeg(int max_width) {
  std::vector<uint8_t> out;
  const int x = GetSystemMetrics(SM_XVIRTUALSCREEN);
  const int y = GetSystemMetrics(SM_YVIRTUALSCREEN);
  const int w = GetSystemMetrics(SM_CXVIRTUALSCREEN);
  const int h = GetSystemMetrics(SM_CYVIRTUALSCREEN);
  if (w <= 0 || h <= 0) return out;
  HDC screen = GetDC(nullptr);
  HDC mem = CreateCompatibleDC(screen);
  HBITMAP bmp = CreateCompatibleBitmap(screen, w, h);
  HGDIOBJ old = SelectObject(mem, bmp);
  BitBlt(mem, 0, 0, w, h, screen, x, y, SRCCOPY | CAPTUREBLT);
  SelectObject(mem, old);
  {
    Gdiplus::Bitmap src(bmp, nullptr);
    const int tw = (std::min)(max_width, w);
    const int th = static_cast<int>(static_cast<long long>(h) * tw / w);
    Gdiplus::Bitmap dst(tw, th, PixelFormat24bppRGB);
    {
      Gdiplus::Graphics g(&dst);
      g.SetInterpolationMode(Gdiplus::InterpolationModeHighQualityBicubic);
      g.DrawImage(&src, 0, 0, tw, th);
    }
    CLSID jpeg;
    IStream* stream = SHCreateMemStream(nullptr, 0);
    if (stream && JpegEncoder(&jpeg)) {
      Gdiplus::EncoderParameters params;
      ULONG quality = 82;
      params.Count = 1;
      params.Parameter[0].Guid = Gdiplus::EncoderQuality;
      params.Parameter[0].Type = Gdiplus::EncoderParameterValueTypeLong;
      params.Parameter[0].NumberOfValues = 1;
      params.Parameter[0].Value = &quality;
      if (dst.Save(stream, &jpeg, &params) == Gdiplus::Ok) {
        STATSTG stat = {};
        stream->Stat(&stat, STATFLAG_NONAME);
        out.resize(static_cast<size_t>(stat.cbSize.QuadPart));
        LARGE_INTEGER zero = {};
        stream->Seek(zero, STREAM_SEEK_SET, nullptr);
        ULONG read = 0;
        stream->Read(out.data(), static_cast<ULONG>(out.size()), &read);
        out.resize(read);
      }
    }
    if (stream) stream->Release();
  }
  DeleteObject(bmp);
  DeleteDC(mem);
  ReleaseDC(nullptr, screen);
  return out;
}

constexpr UINT kTrayMessage = WM_APP + 1;
constexpr UINT kTrayId = 1;
constexpr int kHotkeyId = 1;

// Itens do menu da bandeja.
constexpr UINT kMenuOpen = 1001;
constexpr UINT kMenuListen = 1002;
constexpr UINT kMenuBriefing = 1003;
constexpr UINT kMenuQuit = 1004;

std::wstring Widen(const std::string& s) {
  if (s.empty()) return std::wstring();
  int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), nullptr, 0);
  std::wstring out(n, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), out.data(), n);
  return out;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             bool start_hidden)
    : project_(project), start_hidden_(start_hidden) {}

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
  Gdiplus::GdiplusStartupInput gdiplus_input;
  Gdiplus::GdiplusStartup(&g_gdiplus_token, &gdiplus_input, nullptr);
  SetupDesktopChannel();
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    // Ao iniciar com o Windows, fica só na bandeja.
    if (!start_hidden_) this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  RemoveTrayIcon();
  if (hotkey_registered_) {
    UnregisterHotKey(GetHandle(), kHotkeyId);
    hotkey_registered_ = false;
  }
  channel_ = nullptr;
  if (g_gdiplus_token) {
    Gdiplus::GdiplusShutdown(g_gdiplus_token);
    g_gdiplus_token = 0;
  }
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::SetupDesktopChannel() {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "stephanie/desktop",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const auto& name = call.method_name();
        const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
        auto get = [&](const char* key) -> const flutter::EncodableValue* {
          if (!args) return nullptr;
          auto it = args->find(flutter::EncodableValue(std::string(key)));
          return it == args->end() ? nullptr : &it->second;
        };
        if (name == "setupTray") {
          std::string tip = "Stephanie";
          if (auto v = get("tooltip")) {
            if (auto s = std::get_if<std::string>(v)) tip = *s;
          }
          AddTrayIcon(Widen(tip));
          result->Success(flutter::EncodableValue(tray_added_));
        } else if (name == "removeTray") {
          RemoveTrayIcon();
          result->Success();
        } else if (name == "setCloseToTray") {
          if (auto v = get("enabled")) {
            if (auto b = std::get_if<bool>(v)) close_to_tray_ = *b;
          }
          result->Success();
        } else if (name == "registerHotkey") {
          int mods = 0, key = 0;
          if (auto v = get("modifiers")) {
            if (auto i = std::get_if<int32_t>(v)) mods = *i;
          }
          if (auto v = get("key")) {
            if (auto i = std::get_if<int32_t>(v)) key = *i;
          }
          if (hotkey_registered_) {
            UnregisterHotKey(GetHandle(), kHotkeyId);
            hotkey_registered_ = false;
          }
          if (key != 0) {
            hotkey_registered_ = RegisterHotKey(GetHandle(), kHotkeyId,
                                                mods | MOD_NOREPEAT, key) != 0;
          }
          result->Success(flutter::EncodableValue(hotkey_registered_));
        } else if (name == "show") {
          BringToFront();
          result->Success();
        } else if (name == "hide") {
          ShowWindow(GetHandle(), SW_HIDE);
          result->Success();
        } else if (name == "isVisible") {
          result->Success(
              flutter::EncodableValue(IsWindowVisible(GetHandle()) != 0));
        } else if (name == "captureScreen") {
          int max_width = 1600;
          if (auto v = get("maxWidth")) {
            if (auto i = std::get_if<int32_t>(v)) max_width = *i;
          }
          // A janela da assistente sai da frente durante o print.
          HWND hwnd = GetHandle();
          const bool visible = IsWindowVisible(hwnd) != 0;
          if (visible) {
            ShowWindow(hwnd, SW_HIDE);
            Sleep(280);
          }
          auto jpeg = CaptureScreenJpeg(max_width);
          if (visible) ShowWindow(hwnd, SW_SHOW);
          if (jpeg.empty()) {
            result->Error("capture", "Falha ao capturar a tela.");
          } else {
            result->Success(flutter::EncodableValue(jpeg));
          }
        } else if (name == "quit") {
          close_to_tray_ = false;
          PostMessage(GetHandle(), WM_CLOSE, 0, 0);
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
}

void FlutterWindow::AddTrayIcon(const std::wstring& tooltip) {
  tray_.cbSize = sizeof(NOTIFYICONDATA);
  tray_.hWnd = GetHandle();
  tray_.uID = kTrayId;
  tray_.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  tray_.uCallbackMessage = kTrayMessage;
  tray_.hIcon = static_cast<HICON>(LoadImage(
      GetModuleHandle(nullptr), MAKEINTRESOURCE(IDI_APP_ICON), IMAGE_ICON,
      GetSystemMetrics(SM_CXSMICON), GetSystemMetrics(SM_CYSMICON), 0));
  wcsncpy_s(tray_.szTip, tooltip.c_str(), _TRUNCATE);
  if (tray_added_) {
    Shell_NotifyIcon(NIM_MODIFY, &tray_);
  } else {
    tray_added_ = Shell_NotifyIcon(NIM_ADD, &tray_) != 0;
  }
}

void FlutterWindow::RemoveTrayIcon() {
  if (!tray_added_) return;
  Shell_NotifyIcon(NIM_DELETE, &tray_);
  if (tray_.hIcon) DestroyIcon(tray_.hIcon);
  tray_.hIcon = nullptr;
  tray_added_ = false;
}

void FlutterWindow::ShowTrayMenu() {
  HMENU menu = CreatePopupMenu();
  AppendMenu(menu, MF_STRING, kMenuOpen, L"Abrir");
  AppendMenu(menu, MF_STRING, kMenuListen, L"Ouvir agora");
  AppendMenu(menu, MF_STRING, kMenuBriefing, L"Resumo do dia");
  AppendMenu(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenu(menu, MF_STRING, kMenuQuit, L"Sair");
  POINT pt;
  GetCursorPos(&pt);
  // Necessário para o menu fechar ao clicar fora dele.
  SetForegroundWindow(GetHandle());
  UINT cmd = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_NONOTIFY,
                            pt.x, pt.y, 0, GetHandle(), nullptr);
  DestroyMenu(menu);
  switch (cmd) {
    case kMenuOpen:
      BringToFront();
      break;
    case kMenuListen:
      BringToFront();
      Notify("tray", "listen");
      break;
    case kMenuBriefing:
      BringToFront();
      Notify("tray", "briefing");
      break;
    case kMenuQuit:
      close_to_tray_ = false;
      PostMessage(GetHandle(), WM_CLOSE, 0, 0);
      break;
  }
}

void FlutterWindow::BringToFront() {
  HWND hwnd = GetHandle();
  if (IsIconic(hwnd)) {
    ShowWindow(hwnd, SW_RESTORE);
  } else {
    ShowWindow(hwnd, SW_SHOW);
  }
  // Truque para o Windows deixar a janela vir para a frente.
  DWORD fg = GetWindowThreadProcessId(GetForegroundWindow(), nullptr);
  DWORD me = GetCurrentThreadId();
  if (fg != me) AttachThreadInput(fg, me, TRUE);
  SetForegroundWindow(hwnd);
  BringWindowToTop(hwnd);
  if (fg != me) AttachThreadInput(fg, me, FALSE);
}

void FlutterWindow::Notify(const std::string& method, const std::string& arg) {
  if (!channel_) return;
  channel_->InvokeMethod(method, std::make_unique<flutter::EncodableValue>(arg));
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
    case WM_CLOSE:
      if (close_to_tray_ && tray_added_) {
        ShowWindow(hwnd, SW_HIDE);
        Notify("hidden");
        return 0;
      }
      break;
    case WM_HOTKEY:
      if (wparam == kHotkeyId) {
        if (IsWindowVisible(hwnd) && GetForegroundWindow() == hwnd) {
          ShowWindow(hwnd, SW_HIDE);
        } else {
          BringToFront();
          Notify("hotkey");
        }
        return 0;
      }
      break;
    case WM_STEPHANIE_SHOW:
      BringToFront();
      return 0;
    case kTrayMessage:
      switch (LOWORD(lparam)) {
        case WM_LBUTTONUP:
          if (IsWindowVisible(hwnd) && GetForegroundWindow() == hwnd) {
            ShowWindow(hwnd, SW_HIDE);
          } else {
            BringToFront();
          }
          return 0;
        case WM_RBUTTONUP:
        case WM_CONTEXTMENU:
          ShowTrayMenu();
          return 0;
      }
      return 0;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
