#include "widget_window.h"

#include "widget_host.h"

#include <dwmapi.h>
#include <flutter/standard_method_codec.h>

#include <cmath>
#include <optional>
#include <utility>

WidgetWindow::WidgetWindow(HWND owner) : owner_(owner) {}

WidgetWindow::~WidgetWindow() {}

bool WidgetWindow::Open() {
  return Create(L"Stephanie Widgets", Win32Window::Point(0, 0), Win32Window::Size(800, 600));
}

bool WidgetWindow::OnCreate() {
  if (!Win32Window::OnCreate()) return false;
  HWND hwnd = GetHandle();
  SetWindowLongPtr(hwnd, GWL_STYLE, WS_POPUP | WS_CLIPCHILDREN);
  // Fora da barra de tarefas e do Alt+Tab, e sem nunca roubar o foco.
  SetWindowLongPtr(hwnd, GWL_EXSTYLE, WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE);
  // Dona: a área de trabalho. Assim "Mostrar área de trabalho" não a esconde.
  if (HWND desktop = FindWindow(L"Progman", nullptr)) {
    SetWindowLongPtr(hwnd, GWLP_HWNDPARENT, reinterpret_cast<LONG_PTR>(desktop));
  }
  const DWORD corner = 1;  // DWMWCP_DONOTROUND
  DwmSetWindowAttribute(hwnd, 33 /* DWMWA_WINDOW_CORNER_PREFERENCE */, &corner, sizeof(corner));
  const COLORREF border = 0xFFFFFFFE;  // DWMWA_COLOR_NONE
  DwmSetWindowAttribute(hwnd, 34 /* DWMWA_BORDER_COLOR */, &border, sizeof(border));
  MARGINS glass = {-1, -1, -1, -1};
  DwmExtendFrameIntoClientArea(hwnd, &glass);

  flutter::DartProject project(L"data");
  project.set_dart_entrypoint("widgetsMain");
  RECT frame = GetClientArea();
  controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project);
  if (!controller_->engine() || !controller_->view()) return false;
  SetupChannel();
  SetChildContent(controller_->view()->GetNativeWindow());
  // Nada existe para o mouse até o Flutter dizer onde estão os cards.
  SetWindowRgn(hwnd, CreateRectRgn(0, 0, 0, 0), FALSE);
  controller_->engine()->SetNextFrameCallback([this]() { PlaceOnDesktop(); });
  controller_->ForceRedraw();
  return true;
}

void WidgetWindow::OnDestroy() {
  channel_ = nullptr;
  controller_ = nullptr;
  Win32Window::OnDestroy();
}

void WidgetWindow::SetupChannel() {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      controller_->engine()->messenger(), "stephanie/widgets",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        if (call.method_name() == "ready") {
          ready_ = true;
          widget_ipc::Send(owner_, GetHandle(), widget_ipc::kReady, "");
          result->Success(flutter::EncodableValue(state_));
        } else if (call.method_name() == "shape") {
          // Lista plana de pixels lógicos: x, y, largura e altura de cada card.
          HRGN all = CreateRectRgn(0, 0, 0, 0);
          if (auto list = std::get_if<std::vector<double>>(call.arguments())) {
            const double s = GetDpiForWindow(GetHandle()) / 96.0;
            for (size_t i = 0; i + 3 < list->size(); i += 4) {
              const double x = (*list)[i], y = (*list)[i + 1];
              HRGN one = CreateRectRgn(static_cast<int>(std::floor(x * s)), static_cast<int>(std::floor(y * s)),
                                       static_cast<int>(std::ceil((x + (*list)[i + 2]) * s)),
                                       static_cast<int>(std::ceil((y + (*list)[i + 3]) * s)));
              CombineRgn(all, all, one, RGN_OR);
              DeleteObject(one);
            }
          }
          SetWindowRgn(GetHandle(), all, TRUE);
          result->Success();
        } else if (call.method_name() == "action") {
          if (auto text = std::get_if<std::string>(call.arguments())) {
            widget_ipc::Send(owner_, GetHandle(), widget_ipc::kAction, *text);
          }
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
}

void WidgetWindow::SetState(const std::string& json) {
  state_ = json;
  if (ready_ && channel_) {
    channel_->InvokeMethod("state", std::make_unique<flutter::EncodableValue>(json));
  }
}

// Ocupa a área útil do monitor principal (sem a barra de tarefas).
void WidgetWindow::PlaceOnDesktop() {
  RECT work;
  SystemParametersInfo(SPI_GETWORKAREA, 0, &work, 0);
  SetWindowPos(GetHandle(), HWND_BOTTOM, work.left, work.top, work.right - work.left,
               work.bottom - work.top, SWP_NOACTIVATE | SWP_SHOWWINDOW | SWP_FRAMECHANGED);
}

LRESULT WidgetWindow::MessageHandler(HWND hwnd, UINT const message, WPARAM const wparam,
                                     LPARAM const lparam) noexcept {
  switch (message) {
    case WM_WINDOWPOSCHANGING: {
      // Clicar num widget não o traz para a frente dos programas.
      auto pos = reinterpret_cast<WINDOWPOS*>(lparam);
      pos->hwndInsertAfter = HWND_BOTTOM;
      pos->flags &= ~SWP_NOZORDER;
      break;
    }
    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;
    case WM_CLOSE:
      return 0;  // quem fecha é a janela principal
    case WM_COPYDATA: {
      auto data = reinterpret_cast<const COPYDATASTRUCT*>(lparam);
      if (reinterpret_cast<HWND>(wparam) == owner_ && data->dwData == widget_ipc::kState) {
        SetState(std::string(static_cast<const char*>(data->lpData), data->cbData));
        return TRUE;
      }
      return FALSE;
    }
    case WM_DISPLAYCHANGE:
      PlaceOnDesktop();
      break;
    case WM_SETTINGCHANGE:
      if (wparam == SPI_SETWORKAREA) PlaceOnDesktop();
      break;
    case WM_DPICHANGED:
      PlaceOnDesktop();
      return 0;
  }
  if (controller_) {
    std::optional<LRESULT> result = controller_->HandleTopLevelWindowProc(hwnd, message, wparam, lparam);
    if (result) return *result;
  }
  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
