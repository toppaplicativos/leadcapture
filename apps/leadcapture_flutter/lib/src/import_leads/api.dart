import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../workspace/api.dart';

const maxImportBytes = 10 * 1024 * 1024;
const maxImportText = 100000;
const maxImportRows = 500;
const maxImportFiles = 20;

enum ImportSource { text, sheet, documents, camera }

enum ImportStage { input, processing, review, confirming, done, uncertain }

const importFields = <String, String>{
  'name': 'Nome',
  'phone': 'Telefone',
  'email': 'E-mail',
  'company': 'Empresa',
  'city': 'Cidade',
  'state': 'UF',
  'interest': 'Interesse',
  'notes': 'Observações',
};

class ImportFile {
  const ImportFile({
    required this.name,
    required this.size,
    required this.mimeType,
    required this.read,
  });
  final String name, mimeType;
  final int size;
  final Future<Uint8List> Function() read;
  String get extension =>
      name.contains('.') ? name.split('.').last.toLowerCase() : '';
  bool get sheet => const {'csv', 'xls', 'xlsx', 'xlsm'}.contains(extension);
  bool get document => const {
    'jpg',
    'jpeg',
    'png',
    'webp',
    'gif',
    'pdf',
    'heic',
    'heif',
  }.contains(extension);
  String get displaySize => size >= 1024 * 1024
      ? '${(size / (1024 * 1024)).toStringAsFixed(1)} MB'
      : '${(size / 1024).ceil()} KB';
  String get inferredMime =>
      const {
        'csv': 'text/csv',
        'xls': 'application/vnd.ms-excel',
        'xlsx':
            'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        'xlsm': 'application/vnd.ms-excel.sheet.macroEnabled.12',
        'jpg': 'image/jpeg',
        'jpeg': 'image/jpeg',
        'png': 'image/png',
        'webp': 'image/webp',
        'gif': 'image/gif',
        'pdf': 'application/pdf',
        'heic': 'image/heic',
        'heif': 'image/heif',
      }[extension] ??
      mimeType;
}

class ImportPayload {
  const ImportPayload._(
    this.mode,
    this.payload, {
    this.fileName,
    this.mimeType,
  });
  final String mode, payload;
  final String? fileName, mimeType;
  factory ImportPayload.text(String input) {
    final value = input.trim();
    if (value.isEmpty || value.length > maxImportText) {
      throw const ApiFailure('Informe um texto de até 100 mil caracteres.');
    }
    return ImportPayload._('text', value);
  }
  static Future<ImportPayload> file(ImportFile source) async {
    if (source.size <= 0 ||
        source.size > maxImportBytes ||
        (!source.sheet && !source.document)) {
      throw const ApiFailure('Arquivo inválido ou maior que 10 MB.');
    }
    final bytes = await source.read();
    if (bytes.isEmpty || bytes.length > maxImportBytes) {
      throw const ApiFailure('Arquivo vazio ou maior que 10 MB.');
    }
    return ImportPayload._(
      source.sheet ? 'file' : 'image',
      base64Encode(bytes),
      fileName: source.name,
      mimeType: source.inferredMime,
    );
  }

  JsonMap toJson() => {
    'mode': mode,
    'payload': payload,
    if (fileName != null) 'fileName': fileName,
    if (mimeType != null) 'mimeType': mimeType,
  };
}

class ImportLead {
  ImportLead({
    required this.index,
    required Map<String, String> fields,
    required this.tags,
    required this.warnings,
    this.temperature,
    this.duplicateOf,
    this.allowDuplicate = false,
  }) : fields = Map.unmodifiable(fields);
  final int index;
  final Map<String, String> fields;
  final List<String> tags, warnings;
  final String? temperature;
  final JsonMap? duplicateOf;
  final bool allowDuplicate;
  String get name => fields['name'] ?? '';
  String get phone => fields['phone'] ?? '';
  String get email => fields['email'] ?? '';
  bool get valid =>
      name.trim().isNotEmpty ||
      phone.trim().isNotEmpty ||
      email.trim().isNotEmpty;
  bool get duplicate => duplicateOf != null && !allowDuplicate;
  String get phoneKey {
    final digits = phone.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 8) return '';
    if (!phone.trim().startsWith('+') &&
        (digits.length == 10 || digits.length == 11)) {
      return '55$digits';
    }
    return digits;
  }

  String get emailKey => email.trim().toLowerCase();

  factory ImportLead.from(JsonMap raw, int localIndex) {
    final dup = object(raw['duplicateOf']);
    final t = str(raw['temperature']);
    return ImportLead(
      index: localIndex,
      fields: {for (final k in importFields.keys) k: str(raw[k])},
      tags: _strings(raw['tags']),
      warnings: _strings(raw['warnings']),
      temperature: const ['frio', 'morno', 'quente'].contains(t) ? t : null,
      duplicateOf: dup.isEmpty
          ? null
          : {
              'id': str(dup['id']),
              'name': str(dup['name']),
              'phone': dup['phone'],
            },
    );
  }
  ImportLead update({
    Map<String, String>? fields,
    List<String>? tags,
    String? temperature,
    bool setTemperature = false,
    JsonMap? duplicateOf,
    bool clearDuplicate = false,
    bool? allowDuplicate,
  }) {
    return ImportLead(
      index: index,
      fields: fields ?? this.fields,
      tags: tags ?? this.tags,
      warnings: warnings,
      temperature: setTemperature ? temperature : this.temperature,
      duplicateOf: clearDuplicate ? null : duplicateOf ?? this.duplicateOf,
      allowDuplicate: allowDuplicate ?? this.allowDuplicate,
    );
  }

  JsonMap toJson() => {
    'index': index,
    for (final entry in fields.entries)
      entry.key: entry.value.trim().isEmpty ? null : entry.value.trim(),
    'tags': tags,
    'warnings': warnings,
    'temperature': temperature,
    'duplicateOf': allowDuplicate ? null : duplicateOf,
    if (allowDuplicate) 'allowDuplicate': true,
  };
}

List<String> _strings(dynamic raw) => raw is List
    ? raw
          .whereType<String>()
          .where((s) => s.trim().isNotEmpty)
          .toList(growable: false)
    : [];

class ImportPreview {
  const ImportPreview(this.leads, this.warnings);
  final List<JsonMap> leads;
  final List<String> warnings;
  factory ImportPreview.from(JsonMap j) {
    if (j['leads'] is! List ||
        j['pipelineWarnings'] is! List ||
        (j['leads'] as List).any((x) => x is! Map)) {
      throw const ApiFailure(
        'O servidor não confirmou o resultado da análise.',
      );
    }
    return ImportPreview(objects(j['leads']), _strings(j['pipelineWarnings']));
  }
}

class ImportReceipt {
  const ImportReceipt({
    required this.total,
    required this.imported,
    required this.skipped,
    required this.errors,
  });
  final int total, imported, skipped;
  final List<JsonMap> errors;
  factory ImportReceipt.from(JsonMap j, int expected) {
    int? n(String k) => j[k] is int ? j[k] as int : int.tryParse(str(j[k]));
    final total = n('total'), imported = n('imported'), skipped = n('skipped');
    final errors = objects(j['errors']);
    if (j['errors'] is! List ||
        total != expected ||
        imported == null ||
        skipped == null ||
        imported < 0 ||
        skipped < 0 ||
        imported + skipped + errors.length != total) {
      throw const ApiFailure('O servidor não confirmou o total importado.');
    }
    return ImportReceipt(
      total: total!,
      imported: imported,
      skipped: skipped,
      errors: errors,
    );
  }
}

abstract interface class SmartImportBackend {
  Future<ImportPreview> parse(
    Session session,
    String brand,
    ImportPayload payload,
  );
  Future<ImportReceipt> confirm(
    Session session,
    String brand,
    List<ImportLead> leads, {
    required bool skipDuplicates,
  });
}

class HttpSmartImportBackend implements SmartImportBackend {
  HttpSmartImportBackend({http.Client? client, String origin = apiOrigin})
    : _client = client ?? http.Client(),
      _origin = Uri.parse(origin) {
    final local = ['localhost', '127.0.0.1'].contains(_origin.host);
    if ((_origin.scheme != 'https' && !(local && _origin.scheme == 'http')) ||
        _origin.userInfo.isNotEmpty ||
        _origin.hasQuery ||
        _origin.hasFragment ||
        !['', '/'].contains(_origin.path)) {
      throw ArgumentError('Origem API inválida.');
    }
  }
  final http.Client _client;
  final Uri _origin;
  void close() => _client.close();
  Future<JsonMap> _post(
    Session s,
    String brand,
    String path,
    JsonMap body,
  ) async {
    if (brand.isEmpty) throw const ApiFailure('Organização não confirmada.');
    final request = http.Request('POST', _origin.resolve(path))
      ..followRedirects = false
      ..headers.addAll({
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        'Authorization': 'Bearer ${s.token}',
        'x-brand-id': brand,
      })
      ..body = jsonEncode(body);
    try {
      final response = await http.Response.fromStream(
        await _client.send(request).timeout(const Duration(seconds: 120)),
      ).timeout(const Duration(seconds: 30));
      JsonMap j = {};
      try {
        j = object(jsonDecode(response.body));
      } catch (_) {}
      final code = str(j['code']);
      const safeMessages = {
        'AI_AUTH': 'Chave de IA inválida ou não configurada.',
        'AI_QUOTA': 'Limite de uso da IA atingido. Aguarde e tente novamente.',
        'AI_MODEL_UNAVAILABLE': 'Modelo de IA indisponível.',
        'AI_TIMEOUT': 'A análise excedeu o tempo de resposta.',
        'AI_PARSE': 'A IA não retornou um resultado utilizável.',
        'FILE_TOO_LARGE': 'Arquivo maior que 10 MB.',
        'FILE_UNSUPPORTED': 'Formato não suportado para análise.',
      };
      if (response.statusCode < 200 ||
          response.statusCode >= 300 ||
          j['success'] != true) {
        if (safeMessages.containsKey(code)) {
          throw ApiFailure(safeMessages[code]!);
        }
        if (response.statusCode == 401) {
          throw const ApiFailure(
            'Sua sessão expirou. Entre novamente.',
            status: 401,
          );
        }
        if ([402, 403].contains(response.statusCode)) {
          throw ApiFailure(
            'Importação indisponível para esta organização ou plano.',
            status: response.statusCode,
          );
        }
        if (response.statusCode == 429) {
          throw const ApiFailure(
            'Limite de solicitações atingido. Aguarde antes de tentar novamente.',
            status: 429,
          );
        }
        if (response.statusCode == 413) {
          throw const ApiFailure(
            'Arquivo maior que o limite aceito pelo servidor.',
            status: 413,
          );
        }
        throw ApiFailure(
          'O serviço não confirmou a solicitação.',
          status: response.statusCode,
        );
      }
      return j;
    } on ApiFailure {
      rethrow;
    } on TimeoutException {
      throw const ApiFailure('O servidor demorou a responder.');
    } catch (_) {
      throw const ApiFailure('Não foi possível conectar ao LeadCapture.');
    }
  }

  @override
  Future<ImportPreview> parse(
    Session session,
    String brand,
    ImportPayload payload,
  ) async => ImportPreview.from(
    object(
      (await _post(
        session,
        brand,
        '/api/lead-import/parse',
        payload.toJson(),
      ))['preview'],
    ),
  );
  @override
  Future<ImportReceipt> confirm(
    Session session,
    String brand,
    List<ImportLead> leads, {
    required bool skipDuplicates,
  }) async {
    if (leads.isEmpty || leads.length > maxImportRows) {
      throw const ApiFailure('Revise entre 1 e 500 contatos por vez.');
    }
    final body = {
      'leads': leads.map((l) => l.toJson()).toList(),
      'skipDuplicates': skipDuplicates,
      'recheckDuplicates': true,
    };
    return ImportReceipt.from(
      await _post(session, brand, '/api/lead-import/confirm', body),
      leads.length,
    );
  }
}
