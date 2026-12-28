#include "flutter_window.h"

#include <flutter/standard_method_codec.h>
#include <dwmapi.h>
#include <objidl.h>
#include <gdiplus.h>
#include <shlwapi.h>

#include <algorithm>
#include <cmath>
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
constexpr int kDictationHotkeyId = 2;
constexpr UINT_PTR kDictationTimer = 7;
constexpr ULONGLONG kDictationHoldMs = 200;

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
  DragAcceptFiles(GetHandle(), TRUE);
  DragAcceptFiles(flutter_controller_->view()->GetNativeWindow(), TRUE);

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
  widgets_ = nullptr;
  RemoveTrayIcon();
  if (hotkey_registered_) {
    UnregisterHotKey(GetHandle(), kHotkeyId);
    hotkey_registered_ = false;
  }
  SetDictationKey(0, false);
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
          if (auto v = get("labels")) {
            if (auto l = std::get_if<flutter::EncodableList>(v)) {
              std::vector<std::wstring> labels;
              for (const auto& e : *l) {
                if (auto s = std::get_if<std::string>(&e)) labels.push_back(Widen(*s));
              }
              if (labels.size() == 4) menu_labels_ = labels;
            }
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
        } else if (name == "toast") {
          std::string title, body;
          if (auto v = get("title")) {
            if (auto s = std::get_if<std::string>(v)) title = *s;
          }
          if (auto v = get("body")) {
            if (auto s = std::get_if<std::string>(v)) body = *s;
          }
          ShowToast(Widen(title), Widen(body));
          result->Success(flutter::EncodableValue(tray_added_));
        } else if (name == "setMini") {
          bool on = false;
          if (auto v = get("on")) {
            if (auto b = std::get_if<bool>(v)) on = *b;
          }
          SetMini(on);
          result->Success();
        } else if (name == "setNotch") {
          bool on = false, expanded = false;
          if (auto v = get("on")) {
            if (auto b = std::get_if<bool>(v)) on = *b;
          }
          if (auto v = get("expanded")) {
            if (auto b = std::get_if<bool>(v)) expanded = *b;
          }
          SetNotch(on, expanded);
          result->Success();
        } else if (name == "setIslandShape") {
          auto num = [&](const char* key) {
            if (auto v = get(key)) {
              if (auto d = std::get_if<double>(v)) return *d;
              if (auto i = std::get_if<int32_t>(v)) return static_cast<double>(*i);
            }
            return 0.0;
          };
          SetIslandShape(num("x"), num("y"), num("w"), num("h"), num("radius"));
          result->Success();
        } else if (name == "setWidgets") {
          bool on = false;
          if (auto v = get("on")) {
            if (auto b = std::get_if<bool>(v)) on = *b;
          }
          if (!on) {
            widgets_ = nullptr;
          } else if (!widgets_) {
            widgets_ = std::make_unique<WidgetHost>(
                GetHandle(), [this](const std::string& action) { Notify("widgetAction", action); });
            widgets_->SetState(widgets_state_);
            if (!widgets_->Start()) widgets_ = nullptr;
          }
          result->Success(flutter::EncodableValue(widgets_ != nullptr));
        } else if (name == "widgetsState") {
          if (auto v = get("json")) {
            if (auto s = std::get_if<std::string>(v)) widgets_state_ = *s;
          }
          if (widgets_) widgets_->SetState(widgets_state_);
          result->Success();
        } else if (name == "setDictationKey") {
          int key = 0;
          bool swallow = false;
          if (auto v = get("key")) {
            if (auto i = std::get_if<int32_t>(v)) key = *i;
          }
          if (auto v = get("swallow")) {
            if (auto b = std::get_if<bool>(v)) swallow = *b;
          }
          result->Success(flutter::EncodableValue(SetDictationKey(key, swallow)));
        } else if (name == "typeText") {
          std::string text, target;
          if (auto v = get("text")) {
            if (auto s = std::get_if<std::string>(v)) text = *s;
          }
          if (auto v = get("target")) {
            if (auto s = std::get_if<std::string>(v)) target = *s;
          }
          HWND hwnd = reinterpret_cast<HWND>(
              static_cast<UINT_PTR>(_strtoui64(target.c_str(), nullptr, 10)));
          result->Success(flutter::EncodableValue(TypeText(Widen(text), hwnd)));
        } else if (name == "close") {
          // O mesmo que o X da janela: esconde na bandeja ou fecha de vez.
          PostMessage(GetHandle(), WM_CLOSE, 0, 0);
          result->Success();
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
  AppendMenu(menu, MF_STRING, kMenuOpen, menu_labels_[0].c_str());
  AppendMenu(menu, MF_STRING, kMenuListen, menu_labels_[1].c_str());
  AppendMenu(menu, MF_STRING, kMenuBriefing, menu_labels_[2].c_str());
  AppendMenu(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenu(menu, MF_STRING, kMenuQuit, menu_labels_[3].c_str());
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

// Aviso no canto da tela (vira notificação do Windows 10/11). Precisa do
// ícone na bandeja.
void FlutterWindow::ShowToast(const std::wstring& title, const std::wstring& body) {
  if (!tray_added_) return;
  NOTIFYICONDATA n = tray_;
  n.uFlags = NIF_INFO;
  n.dwInfoFlags = NIIF_USER | NIIF_LARGE_ICON;
  n.hBalloonIcon = tray_.hIcon;
  wcsncpy_s(n.szInfoTitle, title.c_str(), _TRUNCATE);
  wcsncpy_s(n.szInfo, body.empty() ? L" " : body.c_str(), _TRUNCATE);
  Shell_NotifyIcon(NIM_MODIFY, &n);
}

// Modo mini: janela pequena no canto inferior direito, sempre por cima.
void FlutterWindow::SetMini(bool on) {
  HWND hwnd = GetHandle();
  if (on == mini_) return;
  if (on) {
    GetWindowRect(hwnd, &normal_rect_);
    if (IsZoomed(hwnd)) ShowWindow(hwnd, SW_RESTORE);
    RECT work;
    SystemParametersInfo(SPI_GETWORKAREA, 0, &work, 0);
    const UINT dpi = GetDpiForWindow(hwnd);
    const int w = MulDiv(440, dpi, 96), h = MulDiv(620, dpi, 96);
    const int margin = MulDiv(16, dpi, 96);
    SetWindowPos(hwnd, HWND_TOPMOST, work.right - w - margin,
                 work.bottom - h - margin, w, h, SWP_SHOWWINDOW);
  } else {
    SetWindowPos(hwnd, HWND_NOTOPMOST, normal_rect_.left, normal_rect_.top,
                 normal_rect_.right - normal_rect_.left,
                 normal_rect_.bottom - normal_rect_.top, SWP_SHOWWINDOW);
  }
  mini_ = on;
}

// Modo notch (beta): a janela vira uma pílula sem moldura no topo, no centro
// da tela onde está, sempre por cima. Encolhida mostra só a rede e o nome;
// crescida mostra a conversa. Ao sair, volta a moldura, o tamanho e o lugar.
namespace {

// Tamanho fixo da janela da ilha, em pixels lógicos: cabe a ilha aberta.
constexpr int kIslandWindowW = 720;
constexpr int kIslandWindowH = 520;

}  // namespace

void FlutterWindow::SetNotch(bool on, bool /*expanded*/) {
  HWND hwnd = GetHandle();
  if (!on) {
    if (!notch_) return;
    notch_ = false;
    SetWindowRgn(hwnd, nullptr, FALSE);
    MARGINS none = {0, 0, 0, 0};
    DwmExtendFrameIntoClientArea(hwnd, &none);
    const DWORD corner = 0;  // DWMWCP_DEFAULT
    DwmSetWindowAttribute(hwnd, 33 /* DWMWA_WINDOW_CORNER_PREFERENCE */, &corner, sizeof(corner));
    const COLORREF border = 0xFFFFFFFF;  // DWMWA_COLOR_DEFAULT
    DwmSetWindowAttribute(hwnd, 34 /* DWMWA_BORDER_COLOR */, &border, sizeof(border));
    // A barra de tarefas só nota a troca de estilo com a janela escondida.
    ShowWindow(hwnd, SW_HIDE);
    SetWindowLongPtr(hwnd, GWL_STYLE, notch_saved_style_);
    SetWindowLongPtr(hwnd, GWL_EXSTYLE, notch_saved_exstyle_);
    SetWindowPos(hwnd, HWND_NOTOPMOST, notch_saved_rect_.left, notch_saved_rect_.top,
                 notch_saved_rect_.right - notch_saved_rect_.left,
                 notch_saved_rect_.bottom - notch_saved_rect_.top,
                 SWP_FRAMECHANGED | SWP_SHOWWINDOW);
    SetForegroundWindow(hwnd);
    return;
  }
  if (!notch_) {
    if (mini_) SetMini(false);
    if (IsZoomed(hwnd)) ShowWindow(hwnd, SW_RESTORE);
    GetWindowRect(hwnd, &notch_saved_rect_);
    notch_saved_style_ = GetWindowLongPtr(hwnd, GWL_STYLE);
    notch_saved_exstyle_ = GetWindowLongPtr(hwnd, GWL_EXSTYLE);
    ShowWindow(hwnd, SW_HIDE);
    SetWindowLongPtr(hwnd, GWL_STYLE,
                     (notch_saved_style_ & ~(WS_CAPTION | WS_THICKFRAME | WS_MINIMIZEBOX |
                                             WS_MAXIMIZEBOX | WS_SYSMENU)) |
                         WS_POPUP);
    // Fora da barra de tarefas e do Alt+Tab, como uma peça da tela.
    SetWindowLongPtr(hwnd, GWL_EXSTYLE,
                     (notch_saved_exstyle_ | WS_EX_TOOLWINDOW) & ~WS_EX_APPWINDOW);
    const DWORD corner = 1;  // DWMWCP_DONOTROUND: quem desenha a forma é a ilha
    DwmSetWindowAttribute(hwnd, 33, &corner, sizeof(corner));
    const COLORREF border = 0xFFFFFFFE;  // DWMWA_COLOR_NONE
    DwmSetWindowAttribute(hwnd, 34, &border, sizeof(border));
    // Vidro na janela inteira: onde o Flutter não desenha (fora da ilha e nos
    // cantos suavizados dela) aparece o que está atrás.
    MARGINS glass = {-1, -1, -1, -1};
    DwmExtendFrameIntoClientArea(hwnd, &glass);
    notch_ = true;
  }
  // Colada na borda de cima do monitor; com a barra de tarefas no topo, logo
  // abaixo dela.
  MONITORINFO mi = {sizeof(mi)};
  GetMonitorInfo(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST), &mi);
  const RECT mon = mi.rcMonitor;
  const UINT dpi = GetDpiForWindow(hwnd);
  const int w = MulDiv(kIslandWindowW, dpi, 96);
  const int h = MulDiv(kIslandWindowH, dpi, 96);
  const int x = mon.left + ((mon.right - mon.left) - w) / 2;
  const int y = mi.rcWork.top > mon.top ? mi.rcWork.top : mon.top;
  // Até o Flutter dizer onde está a ilha, a janela não pega cliques em lugar
  // nenhum além de uma faixa pequena no centro do topo.
  const int strip = MulDiv(240, dpi, 96);
  SetWindowRgn(hwnd, CreateRectRgn((w - strip) / 2, 0, (w + strip) / 2, MulDiv(30, dpi, 96)), FALSE);
  SetWindowPos(hwnd, HWND_TOPMOST, x, y, w, h,
               SWP_FRAMECHANGED | SWP_SHOWWINDOW | SWP_NOACTIVATE);
}

// Recorta a janela no retângulo da ilha (com os "ombros" do notch e uma
// margem de 2 px para a borda suavizada). Fora dele, a janela não existe para
// o mouse: os cliques vão para os programas de baixo.
void FlutterWindow::SetIslandShape(double x, double y, double w, double h, double radius) {
  if (!notch_) return;
  HWND hwnd = GetHandle();
  const double s = GetDpiForWindow(hwnd) / 96.0;
  const int l = static_cast<int>(std::floor(x * s)) - 2;
  const int t = static_cast<int>(std::floor(y * s));
  const int r = static_cast<int>(std::ceil((x + w) * s)) + 2;
  const int b = static_cast<int>(std::ceil((y + h) * s)) + 2;
  (void)radius;
  SetWindowRgn(hwnd, CreateRectRgn(l, t, r, b), TRUE);
}

// Liga (ou desliga, com vk = 0) a tecla do ditado. F8 e F9 são reservadas, para
// não acionarem nada no programa da frente; o Ctrl direito não é.
bool FlutterWindow::SetDictationKey(int vk, bool swallow) {
  HWND hwnd = GetHandle();
  KillTimer(hwnd, kDictationTimer);
  if (dictation_hotkey_) UnregisterHotKey(hwnd, kDictationHotkeyId);
  dictation_hotkey_ = false;
  if (dictation_state_ == 2) Notify("dictationCancel");
  dictation_state_ = 0;
  dictation_vk_ = 0;
  if (vk == 0) return true;
  if (swallow) {
    dictation_hotkey_ = RegisterHotKey(hwnd, kDictationHotkeyId, MOD_NOREPEAT, vk) != 0;
    if (!dictation_hotkey_) return false;
  }
  dictation_vk_ = vk;
  return SetTimer(hwnd, kDictationTimer, 30, nullptr) != 0;
}

// A cada 30 ms olha só a tecla do ditado. As outras teclas só são conferidas
// enquanto ela está segurada, para saber se era um atalho (Ctrl+C); qual tecla
// foi não é guardado nem enviado.
void FlutterWindow::PollDictationKey() {
  auto down = [](int vk) { return (GetAsyncKeyState(vk) & 0x8000) != 0; };
  if (!down(dictation_vk_)) {
    const int was = dictation_state_;
    dictation_state_ = 0;
    if (was == 2) Notify("dictationUp");
    return;
  }
  if (dictation_state_ == 3) return;
  bool other = false;
  // Com o mouse (Ctrl+clique) só importa antes de começar a ditar.
  for (int vk = dictation_state_ == 2 ? 0x08 : 0x01; vk < 0xFF && !other; vk++) {
    if (vk == dictation_vk_ || (vk == VK_CONTROL && dictation_vk_ == VK_RCONTROL)) continue;
    other = down(vk);
  }
  if (other) {
    if (dictation_state_ == 2) Notify("dictationCancel");
    dictation_state_ = 3;
    return;
  }
  if (dictation_state_ == 0) {
    dictation_state_ = 1;
    dictation_since_ = GetTickCount64();
  } else if (dictation_state_ == 1 && GetTickCount64() - dictation_since_ >= kDictationHoldMs) {
    dictation_state_ = 2;
    Notify("dictationDown",
           std::to_string(static_cast<unsigned long long>(
               reinterpret_cast<UINT_PTR>(GetForegroundWindow()))));
  }
}

// Escreve o texto onde está o cursor, como se fosse digitado (a área de
// transferência não é tocada). Se a janela da frente não é mais a de quando a
// pessoa começou a falar, copia em vez de escrever no lugar errado.
std::string FlutterWindow::TypeText(const std::wstring& text, HWND target) {
  if (text.empty()) return "failed";
  if (!target || GetForegroundWindow() != target) {
    if (!OpenClipboard(GetHandle())) return "failed";
    EmptyClipboard();
    const size_t bytes = (text.size() + 1) * sizeof(wchar_t);
    HGLOBAL mem = GlobalAlloc(GMEM_MOVEABLE, bytes);
    bool ok = false;
    if (mem) {
      if (void* p = GlobalLock(mem)) {
        memcpy(p, text.c_str(), bytes);
        GlobalUnlock(mem);
        ok = SetClipboardData(CF_UNICODETEXT, mem) != nullptr;
      }
      if (!ok) GlobalFree(mem);
    }
    CloseClipboard();
    return ok ? "copied" : "failed";
  }
  // Com Ctrl, Alt, Shift ou Win apertados, as letras virariam atalhos.
  for (int vk : {VK_CONTROL, VK_MENU, VK_SHIFT, VK_LWIN, VK_RWIN}) {
    if (GetAsyncKeyState(vk) & 0x8000) return "busy";
  }
  std::vector<INPUT> keys;
  keys.reserve(text.size() * 2);
  for (wchar_t c : text) {
    INPUT i = {};
    i.type = INPUT_KEYBOARD;
    i.ki.wScan = c;
    i.ki.dwFlags = KEYEVENTF_UNICODE;
    keys.push_back(i);
    i.ki.dwFlags |= KEYEVENTF_KEYUP;
    keys.push_back(i);
  }
  const UINT sent = SendInput(static_cast<UINT>(keys.size()), keys.data(), sizeof(INPUT));
  return sent == keys.size() ? "typed" : "failed";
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
    case WM_TIMER:
      if (wparam == kDictationTimer) {
        PollDictationKey();
        return 0;
      }
      break;
    case WM_COPYDATA:
      return widgets_ && widgets_->HandleCopyData(reinterpret_cast<HWND>(wparam),
                                                 reinterpret_cast<const COPYDATASTRUCT*>(lparam));
    case WM_STEPHANIE_SHOW:
      BringToFront();
      return 0;
    case WM_DROPFILES: {
      // Arquivos soltos na janela: manda os caminhos (um por linha).
      HDROP drop = reinterpret_cast<HDROP>(wparam);
      const UINT count = DragQueryFile(drop, 0xFFFFFFFF, nullptr, 0);
      std::string paths;
      for (UINT i = 0; i < count; i++) {
        const UINT len = DragQueryFile(drop, i, nullptr, 0);
        std::wstring w(len + 1, L'\0');
        DragQueryFile(drop, i, w.data(), len + 1);
        w.resize(len);
        const int n = WideCharToMultiByte(CP_UTF8, 0, w.data(), (int)w.size(), nullptr, 0, nullptr, nullptr);
        std::string u(n, '\0');
        WideCharToMultiByte(CP_UTF8, 0, w.data(), (int)w.size(), u.data(), n, nullptr, nullptr);
        if (!paths.empty()) paths += "\n";
        paths += u;
      }
      DragFinish(drop);
      Notify("filesDropped", paths);
      return 0;
    }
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
