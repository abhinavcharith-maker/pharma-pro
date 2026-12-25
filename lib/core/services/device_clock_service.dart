import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Snapshot of device monotonic & wall-clock timestamps used for anti-tamper
/// licensing verification and reboot boundary detection.
class DeviceClockInfo {
  final int elapsedRealtimeMs;
  final int currentTimeMs;
  final int bootTimeMs;

  const DeviceClockInfo({
    required this.elapsedRealtimeMs,
    required this.currentTimeMs,
    required this.bootTimeMs,
  });
}

/// Bridges Android's `SystemClock.elapsedRealtime()` exposed on
/// `MainActivity.kt` (`com.pharmacy.pro/storage` -> `getClockInfo`), with a
/// deterministic process-lifetime monotonic fallback for tests & non-Android platforms.
class DeviceClockService {
  static const MethodChannel _channel = MethodChannel(
    'com.pharmacy.pro/storage',
  );

  /// Optional test hook allowing deterministic simulation of monotonic clock / reboot.
  static Future<DeviceClockInfo> Function()? testClockOverride;

  static final Stopwatch _fallbackStopwatch = Stopwatch()..start();
  static final int _fallbackBootTimeMs =
      DateTime.now().millisecondsSinceEpoch - 60000;

  static Future<DeviceClockInfo> getClockInfo() async {
    if (testClockOverride != null) {
      return testClockOverride!();
    }

    if (!kIsWeb &&
        Platform.isAndroid &&
        !Platform.environment.containsKey('FLUTTER_TEST')) {
      try {
        final raw = await _channel.invokeMapMethod<String, dynamic>(
          'getClockInfo',
        );
        if (raw != null) {
          final elapsed = (raw['elapsedRealtimeMs'] as num?)?.toInt();
          final current = (raw['currentTimeMs'] as num?)?.toInt();
          final boot = (raw['bootTimeMs'] as num?)?.toInt();
          if (elapsed != null && current != null && boot != null) {
            return DeviceClockInfo(
              elapsedRealtimeMs: elapsed,
              currentTimeMs: current,
              bootTimeMs: boot,
            );
          }
        }
      } catch (e) {
        debugPrint('DeviceClockService native getClockInfo fallback: $e');
      }
    }

    final elapsedMs = 60000 + _fallbackStopwatch.elapsedMilliseconds;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    return DeviceClockInfo(
      elapsedRealtimeMs: elapsedMs,
      currentTimeMs: nowMs,
      bootTimeMs: _fallbackBootTimeMs,
    );
  }
}
