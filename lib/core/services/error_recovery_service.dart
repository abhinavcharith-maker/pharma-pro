import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme/app_theme.dart';

enum AppErrorCategory {
  databaseOperations,
  serviceLoading,
  network,
  uiRendering,
  validation,
  storage,
  unknown,
}

class AppDiagnosticEntry {
  final DateTime timestamp;
  final AppErrorCategory category;
  final String message;
  final String? stackTrace;
  final String? context;

  const AppDiagnosticEntry({
    required this.timestamp,
    required this.category,
    required this.message,
    this.stackTrace,
    this.context,
  });
}

/// Lightweight in-memory diagnostics log buffer used across startup, POS,
/// purchases, and async error recovery boundaries.
class AppDiagnosticsLogger {
  static const int _maxEntries = 200;
  static final List<AppDiagnosticEntry> _entries = [];

  static List<AppDiagnosticEntry> get entries => List.unmodifiable(_entries);

  static void log({
    required AppErrorCategory category,
    required String message,
    String? stackTrace,
    String? context,
  }) {
    if (_entries.length >= _maxEntries) {
      _entries.removeAt(0);
    }
    _entries.add(
      AppDiagnosticEntry(
        timestamp: DateTime.now(),
        category: category,
        message: message,
        stackTrace: stackTrace,
        context: context,
      ),
    );
    debugPrint(
      '[AppDiagnostics][${category.name}]${context != null ? '($context) ' : ' '}$message',
    );
  }

  static void clear() {
    _entries.clear();
  }
}

/// Prevents rapid double-taps from opening duplicate confirmation dialogs or
/// triggering concurrent sales/purchase transactions.
class DebounceLock {
  static final Map<String, DateTime> _locks = {};

  /// Attempts to acquire a debounce lock for [key] for [duration].
  /// Returns `true` if acquired, or `false` if already locked.
  static bool acquire(
    String key, {
    Duration duration = const Duration(milliseconds: 800),
  }) {
    final now = DateTime.now();
    final expiresAt = _locks[key];
    if (expiresAt != null && now.isBefore(expiresAt)) {
      return false;
    }
    _locks[key] = now.add(duration);
    return true;
  }

  /// Releases the lock for [key] immediately.
  static void release(String key) {
    _locks.remove(key);
  }

  /// Releases all active debounce locks.
  static void releaseAll() {
    _locks.clear();
  }
}

/// Centralized runtime error categorization & global hook registration.
class ErrorRecoveryService {
  static bool _initialized = false;

  static void initialize() {
    if (_initialized) return;
    _initialized = true;

    final previousOnError = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      AppDiagnosticsLogger.log(
        category: categorize(details.exception),
        message: details.exceptionAsString(),
        stackTrace: details.stack?.toString(),
        context: details.context?.toDescription() ?? 'FlutterError.onError',
      );
      if (previousOnError != null) {
        previousOnError(details);
      } else {
        FlutterError.presentError(details);
      }
    };

    PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
      AppDiagnosticsLogger.log(
        category: categorize(error),
        message: 'Uncaught platform error: $error',
        stackTrace: stack.toString(),
        context: 'PlatformDispatcher.onError',
      );
      return true;
    };
  }

  static AppErrorCategory categorize(Object error) {
    final msg = error.toString().toLowerCase();
    if (error is SocketException ||
        error is TimeoutException ||
        error is HandshakeException ||
        error is HttpException ||
        msg.contains('socketexception') ||
        msg.contains('connection') ||
        msg.contains('network')) {
      return AppErrorCategory.network;
    }
    if (msg.contains('sqlite') ||
        msg.contains('drift') ||
        msg.contains('database') ||
        msg.contains('sql')) {
      return AppErrorCategory.databaseOperations;
    }
    if (error is FileSystemException ||
        msg.contains('file') ||
        msg.contains('permission')) {
      return AppErrorCategory.storage;
    }
    if (error is FormatException ||
        error is ArgumentError ||
        msg.contains('invalid') ||
        msg.contains('insufficient stock')) {
      return AppErrorCategory.validation;
    }
    if (error is FlutterError ||
        msg.contains('renderflex') ||
        msg.contains('widget')) {
      return AppErrorCategory.uiRendering;
    }
    return AppErrorCategory.serviceLoading;
  }
}

/// Top-level error boundary wrapper installed around the MaterialApp router child.
class AppErrorBoundary extends StatefulWidget {
  final Widget child;

  const AppErrorBoundary({super.key, required this.child});

  @override
  State<AppErrorBoundary> createState() => _AppErrorBoundaryState();
}

class _AppErrorBoundaryState extends State<AppErrorBoundary> {
  @override
  void initState() {
    super.initState();
    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      ErrorWidget.builder = (FlutterErrorDetails details) {
        return Material(
          color: AppColors.background,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Container(
                constraints: const BoxConstraints(maxWidth: 360),
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(AppRadii.lg),
                  border: Border.all(color: AppColors.border),
                  boxShadow: AppShadows.soft,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      LucideIcons.alertTriangle,
                      color: AppColors.warning,
                      size: 36,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Something went wrong',
                      style: GoogleFonts.outfit(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'A display issue occurred. Your pharmacy data is safe. Please navigate back or reopen this screen.',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      };
    }
  }

  @override
  Widget build(BuildContext context) {
    return widget.child;
  }
}
