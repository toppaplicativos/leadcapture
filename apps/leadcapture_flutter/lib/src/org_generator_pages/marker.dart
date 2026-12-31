import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../workspace/api.dart';

abstract interface class GeneratorPendingStore {
  Future<JsonMap?> read(String scope);
  Future<void> write(String scope, JsonMap value);
  Future<void> clear(String scope);
}

class SecureGeneratorPendingStore implements GeneratorPendingStore {
  const SecureGeneratorPendingStore();
  static const _store = FlutterSecureStorage();
  String key(String scope) =>
      'leadcapture.generator.pending.v1.${Uri.encodeComponent(scope)}';
  @override
  Future<JsonMap?> read(String scope) async {
    final v = await _store.read(key: key(scope));
    if (v == null) return null;
    if (v.length > 50000) throw const FormatException('Marcador inválido.');
    final j = jsonDecode(v);
    if (j is! Map) throw const FormatException('Marcador inválido.');
    return Map<String, dynamic>.from(j);
  }

  @override
  Future<void> write(String scope, JsonMap value) =>
      _store.write(key: key(scope), value: jsonEncode(value));
  @override
  Future<void> clear(String scope) => _store.delete(key: key(scope));
}
