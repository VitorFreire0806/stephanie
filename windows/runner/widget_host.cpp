#include "widget_host.h"

#include <utility>
#include <vector>

bool widget_ipc::Send(HWND to, HWND from, ULONG_PTR kind, const std::string& text) {
  if (!to) return false;
  COPYDATASTRUCT data = {kind, static_cast<DWORD>(text.size()),
                         const_cast<char*>(text.data())};
  DWORD_PTR result = 0;
  return SendMessageTimeout(to, WM_COPYDATA, reinterpret_cast<WPARAM>(from),
                            reinterpret_cast<LPARAM>(&data), SMTO_ABORTIFHUNG, 500, &result) != 0;
}

WidgetHost::WidgetHost(HWND owner, std::function<void(const std::string&)> on_action)
    : owner_(owner), on_action_(std::move(on_action)) {}

WidgetHost::~WidgetHost() { Stop(); }

bool WidgetHost::Start() {
  Stop();
  wchar_t exe[MAX_PATH];
  if (!GetModuleFileName(nullptr, exe, MAX_PATH)) return false;
  std::wstring command = L"\"" + std::wstring(exe) + L"\" --widgets " +
                         std::to_wstring(reinterpret_cast<ULONG_PTR>(owner_));
  std::vector<wchar_t> line(command.begin(), command.end());
  line.push_back(0);

  job_ = CreateJobObject(nullptr, nullptr);
  JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits = {};
  limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
  if (!job_ || !SetInformationJobObject(job_, JobObjectExtendedLimitInformation, &limits, sizeof(limits))) {
    Stop();
    return false;
  }
  STARTUPINFO si = {sizeof(si)};
  PROCESS_INFORMATION pi = {};
  // Começa suspenso para já nascer dentro do job.
  if (!CreateProcess(exe, line.data(), nullptr, nullptr, FALSE, CREATE_SUSPENDED, nullptr, nullptr, &si, &pi)) {
    Stop();
    return false;
  }
  process_ = pi.hProcess;
  pid_ = pi.dwProcessId;
  if (!AssignProcessToJobObject(job_, process_)) {
    TerminateProcess(process_, 0);
    CloseHandle(pi.hThread);
    Stop();
    return false;
  }
  ResumeThread(pi.hThread);
  CloseHandle(pi.hThread);
  return true;
}

void WidgetHost::Stop() {
  window_ = nullptr;
  pid_ = 0;
  if (job_) CloseHandle(job_);  // fecha os widgets
  if (process_) CloseHandle(process_);
  job_ = process_ = nullptr;
}

void WidgetHost::SetState(const std::string& json) {
  state_ = json;
  // Se os widgets caíram, abre de novo (poucas vezes, para não insistir).
  if (process_ && WaitForSingleObject(process_, 0) == WAIT_OBJECT_0 && restarts_ < 3) {
    restarts_++;
    Start();
    return;
  }
  widget_ipc::Send(window_, owner_, widget_ipc::kState, state_);
}

bool WidgetHost::HandleCopyData(HWND from, const COPYDATASTRUCT* data) {
  DWORD pid = 0;
  GetWindowThreadProcessId(from, &pid);
  if (!pid_ || pid != pid_ || !data) return false;
  if (data->dwData == widget_ipc::kReady) {
    window_ = from;
    widget_ipc::Send(window_, owner_, widget_ipc::kState, state_);
    return true;
  }
  if (data->dwData == widget_ipc::kAction) {
    if (on_action_) on_action_(std::string(static_cast<const char*>(data->lpData), data->cbData));
    return true;
  }
  return false;
}
