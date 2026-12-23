#ifndef RUNNER_WIDGET_HOST_H_
#define RUNNER_WIDGET_HOST_H_

#include <windows.h>

#include <functional>
#include <string>

// O processo dos widgets da área de trabalho, visto pela janela principal.
//
// Os widgets rodam noutra cópia do programa ("stephanie.exe --widgets <janela>")
// porque dois motores do Flutter no mesmo processo quebram ao desenhar. As duas
// partes trocam textos por WM_COPYDATA, e o "job" do Windows garante que os
// widgets fecham junto com a Stephanie, aconteça o que acontecer.
namespace widget_ipc {
constexpr ULONG_PTR kReady = 0x57470001;
constexpr ULONG_PTR kAction = 0x57470002;
constexpr ULONG_PTR kState = 0x57470003;

bool Send(HWND to, HWND from, ULONG_PTR kind, const std::string& text);
}  // namespace widget_ipc

class WidgetHost {
 public:
  WidgetHost(HWND owner, std::function<void(const std::string&)> on_action);
  ~WidgetHost();

  bool Start();
  void Stop();
  void SetState(const std::string& json);

  // Trata WM_COPYDATA vindo dos widgets. Falso se não veio deles.
  bool HandleCopyData(HWND from, const COPYDATASTRUCT* data);

 private:
  HWND owner_;
  std::function<void(const std::string&)> on_action_;
  HWND window_ = nullptr;
  HANDLE job_ = nullptr;
  HANDLE process_ = nullptr;
  DWORD pid_ = 0;
  std::string state_;
  int restarts_ = 0;
};

#endif  // RUNNER_WIDGET_HOST_H_
