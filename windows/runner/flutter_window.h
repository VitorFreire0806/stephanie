#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <shellapi.h>

#include <memory>
#include <string>
#include <vector>

#include "widget_host.h"
#include "win32_window.h"

// Mensagem que outra cópia do app manda para esta aparecer.
#define WM_STEPHANIE_SHOW (WM_APP + 2)

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project,
                         bool start_hidden = false);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // Bandeja do sistema, atalho global e janela (canal "stephanie/desktop").
  void SetupDesktopChannel();
  void AddTrayIcon(const std::wstring& tooltip);
  void RemoveTrayIcon();
  void ShowTrayMenu();
  void BringToFront();
  void Notify(const std::string& method, const std::string& arg = "");
  void ShowToast(const std::wstring& title, const std::wstring& body);
  void SetMini(bool on);
  void SetNotch(bool on, bool expanded);
  // Ditado: vê só se a tecla escolhida está segurada (sem gancho de teclado).
  bool SetDictationKey(int vk, bool swallow);
  void PollDictationKey();
  std::string TypeText(const std::wstring& text, HWND target);
  void SetIslandShape(double x, double y, double w, double h, double radius);

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;

  // Widgets na área de trabalho (outro processo, aberto só quando ligados).
  std::unique_ptr<WidgetHost> widgets_;
  std::string widgets_state_;

  bool start_hidden_ = false;
  bool close_to_tray_ = false;
  bool tray_added_ = false;
  bool hotkey_registered_ = false;
  NOTIFYICONDATA tray_ = {};

  // Ditado: 0 parado, 1 apertou (esperando para ver se é atalho), 2 ditando,
  // 3 era um atalho (espera soltar).
  int dictation_vk_ = 0;
  bool dictation_hotkey_ = false;
  int dictation_state_ = 0;
  ULONGLONG dictation_since_ = 0;

  // Modo mini: janelinha sempre por cima; guarda o tamanho normal.
  bool mini_ = false;
  RECT normal_rect_ = {};

  // Modo notch (beta): uma janela transparente e fixa no topo da tela, sempre
  // por cima. A ilha é desenhada pelo Flutter dentro dela; o recorte da janela
  // (SetWindowRgn) acompanha a ilha, então fora dela os cliques passam para os
  // programas de baixo. Inspirado no Coucou (MIT), com código próprio.
  bool notch_ = false;
  LONG_PTR notch_saved_style_ = 0;
  LONG_PTR notch_saved_exstyle_ = 0;
  RECT notch_saved_rect_ = {};

  // Textos do menu da bandeja (no idioma do app).
  std::vector<std::wstring> menu_labels_ = {L"Abrir", L"Ouvir agora",
                                            L"Resumo do dia", L"Sair"};
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
