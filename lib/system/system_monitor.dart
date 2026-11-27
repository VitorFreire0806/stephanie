import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Uma leitura dos parâmetros e sensores do computador onde a Stephanie roda.
/// Qualquer campo pode ser null quando o sistema não fornece aquele dado.
class PcSnapshot {
  const PcSnapshot({
    this.machine,
    this.os,
    this.cpuName,
    this.cpu,
    this.memUsed,
    this.memTotal,
    this.diskLabel,
    this.diskUsed,
    this.diskTotal,
    this.tempC,
    this.battery,
    this.charging,
    this.uptime,
  });

  final String? machine;
  final String? os;
  final String? cpuName;

  /// Uso de CPU, 0..100.
  final double? cpu;
  final int? memUsed;
  final int? memTotal;
  final String? diskLabel;
  final int? diskUsed;
  final int? diskTotal;
  final double? tempC;

  /// Bateria 0..100 (null em desktops).
  final int? battery;
  final bool? charging;
  final Duration? uptime;
}

/// Lê os sensores do sistema. Escolhe a implementação pelo sistema operacional,
/// então funciona em qualquer PC Windows ou Linux, não só neste.
abstract class SystemMonitor {
  factory SystemMonitor() {
    if (Platform.isWindows) return _WindowsMonitor();
    if (Platform.isLinux) return _LinuxMonitor();
    return _BasicMonitor();
  }

  Future<PcSnapshot> sample();
  void dispose();
}

// ---------------------------------------------------------------------------
// Windows: API do kernel32 por FFI (sem processos externos a cada leitura).

final class _FileTime extends Struct {
  @Uint32()
  external int low;
  @Uint32()
  external int high;

  int get value => (high << 32) | low;
}

final class _MemoryStatusEx extends Struct {
  @Uint32()
  external int length;
  @Uint32()
  external int memoryLoad;
  @Uint64()
  external int totalPhys;
  @Uint64()
  external int availPhys;
  @Uint64()
  external int totalPageFile;
  @Uint64()
  external int availPageFile;
  @Uint64()
  external int totalVirtual;
  @Uint64()
  external int availVirtual;
  @Uint64()
  external int availExtendedVirtual;
}

final class _PowerStatus extends Struct {
  @Uint8()
  external int acLineStatus;
  @Uint8()
  external int batteryFlag;
  @Uint8()
  external int batteryLifePercent;
  @Uint8()
  external int systemStatusFlag;
  @Uint32()
  external int batteryLifeTime;
  @Uint32()
  external int batteryFullLifeTime;
}

typedef _GetSystemTimesC = Int32 Function(
    Pointer<_FileTime>, Pointer<_FileTime>, Pointer<_FileTime>);
typedef _GetSystemTimesD = int Function(
    Pointer<_FileTime>, Pointer<_FileTime>, Pointer<_FileTime>);
typedef _GetDiskFreeC = Int32 Function(
    Pointer<Utf16>, Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>);
typedef _GetDiskFreeD = int Function(
    Pointer<Utf16>, Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>);

class _WindowsMonitor implements SystemMonitor {
  _WindowsMonitor() {
    final k32 = DynamicLibrary.open('kernel32.dll');
    _getSystemTimes = k32
        .lookupFunction<_GetSystemTimesC, _GetSystemTimesD>('GetSystemTimes');
    _memStatus = k32.lookupFunction<Int32 Function(Pointer<_MemoryStatusEx>),
        int Function(Pointer<_MemoryStatusEx>)>('GlobalMemoryStatusEx');
    _diskFree =
        k32.lookupFunction<_GetDiskFreeC, _GetDiskFreeD>('GetDiskFreeSpaceExW');
    _tick =
        k32.lookupFunction<Uint64 Function(), int Function()>('GetTickCount64');
    _power = k32.lookupFunction<Int32 Function(Pointer<_PowerStatus>),
        int Function(Pointer<_PowerStatus>)>('GetSystemPowerStatus');
    _loadStatic();
  }

  late final _GetSystemTimesD _getSystemTimes;
  late final int Function(Pointer<_MemoryStatusEx>) _memStatus;
  late final _GetDiskFreeD _diskFree;
  late final int Function() _tick;
  late final int Function(Pointer<_PowerStatus>) _power;

  int? _prevIdle, _prevTotal;
  String? _os, _cpuName;
  double? _temp;
  bool _tempAvailable = true;
  DateTime _lastTemp = DateTime.fromMillisecondsSinceEpoch(0);

  final String _drive = '${Platform.environment['SystemDrive'] ?? 'C:'}\\';

  /// Nome do Windows, do processador e temperatura: uma consulta CIM em segundo plano.
  Future<void> _loadStatic() async {
    final r = await _cim(r'''
$o = Get-CimInstance Win32_OperatingSystem
$c = Get-CimInstance Win32_Processor | Select-Object -First 1
@{ os = $o.Caption; cpu = $c.Name } | ConvertTo-Json -Compress''');
    if (r is Map) {
      _os = (r['os'] as String?)?.replaceFirst('Microsoft ', '').trim();
      _cpuName = (r['cpu'] as String?)?.trim();
    }
    _readTemp();
  }

  /// A temperatura no Windows vem da ACPI e nem todo PC a expõe sem permissão
  /// de administrador. Se falhar uma vez, paramos de tentar.
  Future<void> _readTemp() async {
    if (!_tempAvailable) return;
    _lastTemp = DateTime.now();
    final r = await _cim(r'''
$t = Get-CimInstance -Namespace root/wmi -ClassName MSAcpi_ThermalZoneTemperature -ErrorAction Stop |
  Select-Object -First 1
[math]::Round($t.CurrentTemperature / 10 - 273.15, 1)''');
    if (r is num && r > 0 && r < 130) {
      _temp = r.toDouble();
    } else {
      _tempAvailable = false;
    }
  }

  Future<Object?> _cim(String script) async {
    try {
      final p = await Process.run(
        'powershell',
        ['-NoProfile', '-NonInteractive', '-Command', script],
      ).timeout(const Duration(seconds: 15));
      if (p.exitCode != 0) return null;
      final out = (p.stdout as String).trim();
      if (out.isEmpty) return null;
      return jsonDecode(out);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<PcSnapshot> sample() async {
    if (_tempAvailable &&
        DateTime.now().difference(_lastTemp) > const Duration(seconds: 30)) {
      _readTemp();
    }
    return using((arena) {
      // CPU: diferença entre duas leituras de GetSystemTimes.
      double? cpu;
      final idle = arena<_FileTime>(),
          kernel = arena<_FileTime>(),
          user = arena<_FileTime>();
      if (_getSystemTimes(idle, kernel, user) != 0) {
        final i = idle.ref.value, total = kernel.ref.value + user.ref.value;
        if (_prevIdle != null && total > _prevTotal!) {
          final dt = total - _prevTotal!, di = i - _prevIdle!;
          cpu = ((dt - di) / dt * 100).clamp(0, 100).toDouble();
        }
        _prevIdle = i;
        _prevTotal = total;
      }

      final mem = arena<_MemoryStatusEx>();
      mem.ref.length = sizeOf<_MemoryStatusEx>();
      int? memTotal, memUsed;
      if (_memStatus(mem) != 0) {
        memTotal = mem.ref.totalPhys;
        memUsed = memTotal - mem.ref.availPhys;
      }

      final free = arena<Uint64>(),
          total = arena<Uint64>(),
          totalFree = arena<Uint64>();
      int? diskTotal, diskUsed;
      if (_diskFree(
              _drive.toNativeUtf16(allocator: arena), free, total, totalFree) !=
          0) {
        diskTotal = total.value;
        diskUsed = total.value - totalFree.value;
      }

      final pw = arena<_PowerStatus>();
      int? battery;
      bool? charging;
      if (_power(pw) != 0 &&
          pw.ref.batteryFlag != 128 && // 128 = sem bateria
          pw.ref.batteryLifePercent <= 100) {
        battery = pw.ref.batteryLifePercent;
        charging = pw.ref.acLineStatus == 1;
      }

      return PcSnapshot(
        machine: Platform.localHostname,
        os: _os ?? 'Windows',
        cpuName: _cpuName,
        cpu: cpu,
        memUsed: memUsed,
        memTotal: memTotal,
        diskLabel: _drive.replaceAll('\\', ''),
        diskUsed: diskUsed,
        diskTotal: diskTotal,
        tempC: _temp,
        battery: battery,
        charging: charging,
        uptime: Duration(milliseconds: _tick()),
      );
    });
  }

  @override
  void dispose() {}
}

// ---------------------------------------------------------------------------
// Linux (inclui Raspberry Pi): /proc e /sys.

class _LinuxMonitor implements SystemMonitor {
  int? _prevIdle, _prevTotal;
  String? _os, _cpuName;

  Future<String?> _read(String path) async {
    try {
      return await File(path).readAsString();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<PcSnapshot> sample() async {
    if (_os == null) {
      final rel = await _read('/etc/os-release') ?? '';
      _os = RegExp(r'^PRETTY_NAME="?([^"\n]+)', multiLine: true)
              .firstMatch(rel)
              ?.group(1) ??
          'Linux';
      final info = await _read('/proc/cpuinfo') ?? '';
      _cpuName = RegExp(r'^(model name|Model)\s*:\s*(.+)$', multiLine: true)
          .firstMatch(info)
          ?.group(2);
    }

    double? cpu;
    final stat = (await _read('/proc/stat'))?.split('\n').first;
    if (stat != null && stat.startsWith('cpu ')) {
      final v = stat
          .split(RegExp(r'\s+'))
          .skip(1)
          .where((e) => e.isNotEmpty)
          .map(int.parse)
          .toList();
      final idle = v[3] + (v.length > 4 ? v[4] : 0);
      final total = v.fold<int>(0, (a, b) => a + b);
      if (_prevIdle != null && total > _prevTotal!) {
        final dt = total - _prevTotal!, di = idle - _prevIdle!;
        cpu = ((dt - di) / dt * 100).clamp(0, 100).toDouble();
      }
      _prevIdle = idle;
      _prevTotal = total;
    }

    int? memTotal, memUsed;
    final mem = await _read('/proc/meminfo');
    if (mem != null) {
      int? kb(String k) => int.tryParse(
          RegExp('^$k:\\s+(\\d+)', multiLine: true).firstMatch(mem)?.group(1) ??
              '');
      final t = kb('MemTotal'), a = kb('MemAvailable');
      if (t != null && a != null) {
        memTotal = t * 1024;
        memUsed = (t - a) * 1024;
      }
    }

    int? diskTotal, diskUsed;
    try {
      final df = await Process.run('df', ['-kP', '/']);
      final parts =
          (df.stdout as String).trim().split('\n').last.split(RegExp(r'\s+'));
      diskTotal = int.parse(parts[1]) * 1024;
      diskUsed = int.parse(parts[2]) * 1024;
    } catch (_) {}

    double? temp;
    final t = int.tryParse(
        (await _read('/sys/class/thermal/thermal_zone0/temp'))?.trim() ?? '');
    if (t != null) temp = t / 1000;

    int? battery;
    bool? charging;
    for (final b in ['BAT0', 'BAT1', 'battery']) {
      final cap = int.tryParse(
          (await _read('/sys/class/power_supply/$b/capacity'))?.trim() ?? '');
      if (cap != null) {
        battery = cap;
        charging = (await _read('/sys/class/power_supply/$b/status'))?.trim() ==
            'Charging';
        break;
      }
    }

    final up =
        double.tryParse((await _read('/proc/uptime'))?.split(' ').first ?? '');

    return PcSnapshot(
      machine: Platform.localHostname,
      os: _os,
      cpuName: _cpuName,
      cpu: cpu,
      memUsed: memUsed,
      memTotal: memTotal,
      diskLabel: '/',
      diskUsed: diskUsed,
      diskTotal: diskTotal,
      tempC: temp,
      battery: battery,
      charging: charging,
      uptime: up == null ? null : Duration(seconds: up.round()),
    );
  }

  @override
  void dispose() {}
}

// ---------------------------------------------------------------------------
// Outros sistemas (macOS ainda não tem leitura própria).

class _BasicMonitor implements SystemMonitor {
  @override
  Future<PcSnapshot> sample() async => PcSnapshot(
        machine: Platform.localHostname,
        os: Platform.operatingSystem,
      );

  @override
  void dispose() {}
}
