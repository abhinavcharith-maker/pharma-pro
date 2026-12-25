import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import '../providers/app_providers.dart';

/// Tracks whether the active in-memory session has unlocked the password-protected application.
final authUnlockedProvider = StateProvider<bool>((ref) => false);

/// State provider for whether password protection is currently enabled in persistent storage.
final passwordProtectionEnabledProvider = StateProvider<bool>((ref) => false);

/// State provider for recovery information cache.
final recoveryInfoProvider =
    StateProvider<({String? email, String? phone})>(
      (ref) => (email: null, phone: null),
    );

class AuthService {
  static bool isValidEmail(String email) {
    final trimmed = email.trim();
    final emailRegex = RegExp(
      r'^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$',
    );
    return emailRegex.hasMatch(trimmed);
  }

  static bool isValidPhone(String phone) {
    final cleaned = phone.trim().replaceAll(RegExp(r'[^0-9]'), '');
    return cleaned.length >= 10 && cleaned.length <= 15;
  }

  static bool isValidPassword(String password) {
    return password.trim().isNotEmpty;
  }

  static String maskEmail(String? email) {
    if (email == null || email.trim().isEmpty) return '';
    final parts = email.trim().split('@');
    if (parts.length != 2) return email;
    final name = parts[0];
    final domain = parts[1];
    if (name.length <= 2) {
      return '$name***@$domain';
    }
    return '${name.substring(0, 2)}***${name.substring(name.length - 1)}@$domain';
  }

  static String maskPhone(String? phone) {
    if (phone == null || phone.trim().isEmpty) return '';
    final cleaned = phone.trim();
    if (cleaned.length <= 4) return '****';
    return '******${cleaned.substring(cleaned.length - 4)}';
  }

  /// Refreshes security providers from SQLite.
  static Future<void> refreshSecurityState(WidgetRef ref) async {
    final db = ref.read(databaseProvider);
    final isEnabled = await db.isPasswordProtectionEnabled();
    final rec = await db.getRecoveryInfo();
    ref.read(passwordProtectionEnabledProvider.notifier).state = isEnabled;
    ref.read(recoveryInfoProvider.notifier).state = rec;
  }
}
