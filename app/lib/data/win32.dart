import 'dart:ffi';

import 'package:ffi/ffi.dart';

final _kernel = DynamicLibrary.open('kernel32.dll');
final _user = DynamicLibrary.open('user32.dll');

final _openProcess = _kernel
    .lookupFunction<IntPtr Function(Uint32, Int32, Uint32), int Function(int, int, int)>('OpenProcess');
final _closeHandle = _kernel.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
final _getExitCode = _kernel
    .lookupFunction<Int32 Function(IntPtr, Pointer<Uint32>), int Function(int, Pointer<Uint32>)>('GetExitCodeProcess');
final _getTimes = _kernel.lookupFunction<
  Int32 Function(IntPtr, Pointer<Int64>, Pointer<Int64>, Pointer<Int64>, Pointer<Int64>),
  int Function(int, Pointer<Int64>, Pointer<Int64>, Pointer<Int64>, Pointer<Int64>)
>('GetProcessTimes');
final _findWindow = _user
    .lookupFunction<IntPtr Function(Pointer<Utf16>, Pointer<Utf16>), int Function(Pointer<Utf16>, Pointer<Utf16>)>(
      'FindWindowW',
    );
final _flashWindow = _user
    .lookupFunction<Int32 Function(Pointer<_FlashInfo>), int Function(Pointer<_FlashInfo>)>('FlashWindowEx');

final class _FlashInfo extends Struct {
  @Uint32()
  external int size;
  @IntPtr()
  external int window;
  @Uint32()
  external int flags;
  @Uint32()
  external int count;
  @Uint32()
  external int timeout;
}

final _terminate = _kernel.lookupFunction<Int32 Function(IntPtr, Uint32), int Function(int, int)>('TerminateProcess');
final _currentProcess = _kernel.lookupFunction<IntPtr Function(), int Function()>('GetCurrentProcess');

/// Ilovani darhol yopadi. windowManager.destroy() yopilish paytida flutter_windows.dll ichida qulaydi va
/// jarayon bir necha soniya osilib, yangilangan nusxaning ochilishiga xalaqit beradi.
/// Saqlanmagan ma'lumot yo'q: belgilar bosilgan zahoti diskka yoziladi.
void quitNow() => _terminate(_currentProcess(), 0);

const windowTitle = 'Sessiya monitori';

/// Jarayon tirikmi. [startTime] (FILETIME) berilsa, pid boshqa dasturga o'tib ketmaganini ham tekshiradi.
bool isProcessAlive(int pid, {int? startTime}) {
  const queryLimited = 0x1000, stillActive = 259, tenSeconds = 100000000;
  final h = _openProcess(queryLimited, 0, pid);
  if (h == 0) return false;
  return using((a) {
    final code = a<Uint32>();
    final times = a<Int64>(4);
    try {
      if (_getExitCode(h, code) == 0 || code.value != stillActive) return false;
      if (startTime == null || _getTimes(h, times, times + 1, times + 2, times + 3) == 0) return true;
      return (times.value - startTime).abs() < tenSeconds;
    } finally {
      _closeHandle(h);
    }
  });
}

/// Oyna oldinda bo'lmasa, taskbar'dagi belgisini yondiradi.
void flashTaskbar() => using((a) {
  const tray = 2, untilForeground = 12;
  final hwnd = _findWindow('FLUTTER_RUNNER_WIN32_WINDOW'.toNativeUtf16(allocator: a), windowTitle.toNativeUtf16(allocator: a));
  if (hwnd == 0) return;
  final info = a<_FlashInfo>();
  info.ref
    ..size = sizeOf<_FlashInfo>()
    ..window = hwnd
    ..flags = tray | untilForeground
    ..count = 3
    ..timeout = 0;
  _flashWindow(info);
});
