#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <algorithm>

#include "flutter_window.h"
#include "utils.h"
#include "widget_window.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // "--widgets <janela>": este é o processo dos widgets (ver widget_host.h).
  if (wcsncmp(command_line, L"--widgets ", 10) == 0) {
    ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    HWND owner = reinterpret_cast<HWND>(static_cast<ULONG_PTR>(wcstoull(command_line + 10, nullptr, 10)));
    {
      WidgetWindow widgets(owner);
      if (!::IsWindow(owner) || !widgets.Open()) return EXIT_FAILURE;
      widgets.SetQuitOnClose(true);
      ::MSG msg;
      while (::GetMessage(&msg, nullptr, 0, 0)) {
        ::TranslateMessage(&msg);
        ::DispatchMessage(&msg);
      }
    }
    ::CoUninitialize();
    return EXIT_SUCCESS;
  }

  // Uma cópia só: se a Stephanie já está aberta (ex.: na bandeja), traz a
  // janela para a frente e sai.
  HANDLE mutex = ::CreateMutex(nullptr, TRUE, L"TechLab.Stephanie.Instance");
  if (mutex && ::GetLastError() == ERROR_ALREADY_EXISTS) {
    HWND other = ::FindWindow(L"FLUTTER_RUNNER_WIN32_WINDOW", L"Stephanie");
    if (other) {
      ::AllowSetForegroundWindow(ASFW_ANY);
      ::PostMessage(other, WM_STEPHANIE_SHOW, 0, 0);
    }
    ::CloseHandle(mutex);
    return EXIT_SUCCESS;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();
  // "--hidden": aberto junto com o Windows, começa só na bandeja.
  const bool start_hidden =
      std::find(command_line_arguments.begin(), command_line_arguments.end(),
                "--hidden") != command_line_arguments.end();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project, start_hidden);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1440, 900);
  if (!window.Create(L"Stephanie", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  if (mutex) ::CloseHandle(mutex);
  return EXIT_SUCCESS;
}
