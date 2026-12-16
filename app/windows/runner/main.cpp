#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Faqat bitta nusxa: ilova ochiq bo'lsa, o'sha oynani oldinga chiqaramiz.
  // Oynasi yo'q nusxa yopilayotgan bo'ladi (masalan, yangilanishda), uni 10 soniyagacha kutamiz.
#ifdef _DEBUG
  // Ishlab chiqilayotgan nusxa o'rnatilgan ilova bilan yonma-yon ochiladi
  constexpr wchar_t kMutex[] = L"uz.alfraganus.session_monitor.debug";
#else
  constexpr wchar_t kMutex[] = L"uz.alfraganus.session_monitor";
#endif
  for (int attempt = 0;; ++attempt) {
    HANDLE mutex = ::CreateMutexW(nullptr, FALSE, kMutex);
    if (::GetLastError() != ERROR_ALREADY_EXISTS) {
      break;
    }
    if (HWND existing = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW",
                                      L"Sessiya monitori")) {
      if (::IsIconic(existing)) {
        ::ShowWindow(existing, SW_RESTORE);
      }
      ::SetForegroundWindow(existing);
      return EXIT_SUCCESS;
    }
    if (attempt == 40) {
      return EXIT_SUCCESS;
    }
    if (mutex) {
      ::CloseHandle(mutex);
    }
    ::Sleep(250);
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

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1120, 760);
  if (!window.Create(L"Sessiya monitori", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
