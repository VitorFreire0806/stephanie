#ifndef RUNNER_WIDGET_WINDOW_H_
#define RUNNER_WIDGET_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>
#include <string>

#include "win32_window.h"

// Widgets na área de trabalho: uma janela transparente do tamanho da área útil
// do monitor principal, sempre atrás dos programas. O Flutter (outro ponto de
// entrada, "widgetsMain") desenha os cards, e o recorte da janela
// (SetWindowRgn) deixa só os cards para o mouse: no resto, os cliques vão para
// a área de trabalho.
class WidgetWindow : public Win32Window {
 public:
  // |owner|: a janela principal, noutro processo (ver widget_host.h).
  explicit WidgetWindow(HWND owner);
  ~WidgetWindow() override;

  bool Open();

 protected:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  void SetupChannel();
  void PlaceOnDesktop();

  // Os dados que os widgets mostram (JSON montado pela janela principal).
  void SetState(const std::string& json);

  HWND owner_;
  std::unique_ptr<flutter::FlutterViewController> controller_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  std::string state_;
  bool ready_ = false;
};

#endif  // RUNNER_WIDGET_WINDOW_H_
