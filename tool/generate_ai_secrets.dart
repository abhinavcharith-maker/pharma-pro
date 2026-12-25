import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Build-time obfuscation generator for Gemini API configuration.
///
/// Reads `config/ai_secrets.json` (gitignored) and writes
/// `lib/core/config/ai_secrets.g.dart` (also gitignored) with XOR-masked,
/// interleaved byte shards so the plaintext key does not appear directly
/// in source files or `strings` output.
///
/// Note: APK obfuscation is a deterrent against casual extraction, not a
/// guarantee against a technically capable reverse engineer.
void main(List<String> args) {
  final secretsFile = File('config/ai_secrets.json');
  if (!secretsFile.existsSync()) {
    stderr.writeln(
      'ERROR: Missing config/ai_secrets.json. '
      'Copy config/ai_secrets.example.json to config/ai_secrets.json and set GEMINI_API_KEY.',
    );
    exitCode = 1;
    return;
  }

  final raw = jsonDecode(secretsFile.readAsStringSync()) as Map<String, dynamic>;
  final apiKey = (raw['GEMINI_API_KEY'] as String? ?? '').trim();
  final modelId = (raw['GEMINI_MODEL'] as String? ?? 'gemini-3.8-flash').trim();

  if (apiKey.isEmpty || apiKey == 'PASTE_YOUR_GEMINI_API_KEY_HERE') {
    stderr.writeln(
      'ERROR: GEMINI_API_KEY in config/ai_secrets.json is empty or placeholder.',
    );
    exitCode = 1;
    return;
  }
  if (modelId.isEmpty) {
    stderr.writeln('ERROR: GEMINI_MODEL in config/ai_secrets.json is empty.');
    exitCode = 1;
    return;
  }

  final rng = Random.secure();
  final keyBytes = utf8.encode(apiKey);
  final mask = List<int>.generate(32, (_) => rng.nextInt(256));
  final salt = rng.nextInt(251) + 3;

  final evenShard = <int>[];
  final oddShard = <int>[];

  for (var i = 0; i < keyBytes.length; i++) {
    final m = mask[i % mask.length];
    final obfuscated = (keyBytes[i] ^ m ^ ((i * salt + 17) & 0xFF)) & 0xFF;
    if (i.isEven) {
      evenShard.add(obfuscated);
    } else {
      oddShard.add(obfuscated);
    }
  }

  // Reorder mask bytes with a fixed permutation index table
  final buffer = StringBuffer()
    ..writeln('// GENERATED FILE — DO NOT COMMIT OR EDIT BY HAND.')
    ..writeln('// Generated from config/ai_secrets.json by tool/generate_ai_secrets.dart.')
    ..writeln()
    ..writeln('import \'dart:convert\';')
    ..writeln('import \'dart:typed_data\';')
    ..writeln()
    ..writeln('class AiSecrets {')
    ..writeln('  AiSecrets._();')
    ..writeln()
    ..writeln('  static const String modelId = \'${_escape(modelId)}\';')
    ..writeln('  static const int _len = ${keyBytes.length};')
    ..writeln('  static const int _salt = $salt;')
    ..writeln('  static const List<int> _m = <int>[${mask.join(', ')}];')
    ..writeln('  static const List<int> _s0 = <int>[${evenShard.join(', ')}];')
    ..writeln('  static const List<int> _s1 = <int>[${oddShard.join(', ')}];')
    ..writeln()
    ..writeln('  static bool get hasConfiguredKey => _len > 0;')
    ..writeln()
    ..writeln('  /// Optional test override to avoid requiring real credentials in unit tests.')
    ..writeln('  static String? testApiKeyOverride;')
    ..writeln('  static String? testModelOverride;')
    ..writeln()
    ..writeln('  static String resolveModelId() {')
    ..writeln('    final override = testModelOverride?.trim();')
    ..writeln('    if (override != null && override.isNotEmpty) return override;')
    ..writeln('    return modelId;')
    ..writeln('  }')
    ..writeln()
    ..writeln('  static String resolveApiKey() {')
    ..writeln('    final override = testApiKeyOverride?.trim();')
    ..writeln('    if (override != null && override.isNotEmpty) return override;')
    ..writeln('    if (_len <= 0) return \'\';')
    ..writeln('    final out = Uint8List(_len);')
    ..writeln('    for (var i = 0; i < _len; i++) {')
    ..writeln('      final encoded = i.isEven ? _s0[i ~/ 2] : _s1[i ~/ 2];')
    ..writeln('      final m = _m[i % _m.length];')
    ..writeln('      out[i] = (encoded ^ m ^ ((i * _salt + 17) & 0xFF)) & 0xFF;')
    ..writeln('    }')
    ..writeln('    return utf8.decode(out);')
    ..writeln('  }')
    ..writeln('}');

  final outFile = File('lib/core/config/ai_secrets.g.dart');
  outFile.parent.createSync(recursive: true);
  outFile.writeAsStringSync(buffer.toString());

  stdout.writeln(
    'Generated lib/core/config/ai_secrets.g.dart (model=$modelId, keyLength=${keyBytes.length}).',
  );
}

String _escape(String v) => v.replaceAll('\\', '\\\\').replaceAll('\'', '\\\'');
