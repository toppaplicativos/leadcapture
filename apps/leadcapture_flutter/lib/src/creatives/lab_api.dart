import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart' as crypto;
import '../backend.dart';

typedef LabMap = Map<String, dynamic>;
LabMap lm(dynamic x) => Map<String, dynamic>.from(x as Map);
const badLab = ApiFailure('Resposta do laboratório não confirmada.');
bool hexLab(dynamic x, int n) =>
    x is String && RegExp('^[a-f0-9]{$n}\$').hasMatch(x);
void synthetic(LabMap j) {
  if (j['mode'] != 'synthetic' || j['charged_credits'] != 0) {
    throw badLab;
  }
}

class LabBalance {
  LabBalance.from(LabMap j)
    : period = j['period'] as String,
      quota = j['quota'] as int,
      reserved = j['reserved'] as int,
      used = j['used'] as int,
      available = j['available'] as int {
    synthetic(j);
    if (!RegExp(r'^\d{4}-\d{2}$').hasMatch(period) ||
        quota < 1 ||
        quota > 200 ||
        reserved < 0 ||
        used < 0 ||
        available < 0 ||
        reserved + used + available != quota) {
      throw badLab;
    }
  }
  final String period;
  final int quota, reserved, used, available;
}

class LabOutput {
  LabOutput.from(LabMap j, {bool planned = false})
    : ordinal = j['ordinal'] as int,
      format = j['format'] as String,
      variation = j['variation'] as int,
      withText = j['with_text'] as bool,
      status = planned ? 'planned' : j['status'] as String,
      receipt = j['receipt'] as String?,
      reason = j['reason'] as String?,
      attempts = planned ? 0 : j['attempts'] as int {
    if (ordinal < 1 ||
        ordinal > 32 ||
        variation < 1 ||
        variation > 4 ||
        !['1:1', '4:5', '9:16', '16:9'].contains(format) ||
        ![
          'planned',
          'reserved',
          'accepted',
          'completed',
          'rejected',
          'uncertain',
        ].contains(status) ||
        attempts < 0 ||
        attempts > 1 ||
        (['accepted', 'completed'].contains(status)
            ? !(receipt?.startsWith('qa-') ?? false) || attempts != 1
            : receipt != null)) {
      throw badLab;
    }
  }
  final int ordinal, variation, attempts;
  final String format, status;
  final bool withText;
  final String? receipt, reason;
}

List<LabOutput> readOutputs(dynamic raw, {bool planned = false}) {
  final v = (raw as List)
      .map((x) => LabOutput.from(lm(x), planned: planned))
      .toList();
  if (v.isEmpty ||
      v.length > 32 ||
      v.asMap().entries.any((x) => x.value.ordinal != x.key + 1)) {
    throw badLab;
  }
  return v;
}

List<LabMap> readModels(dynamic raw) {
  final v = (raw as List).map(lm).toList();
  if (v.length != 2 ||
      v.any(
        (x) =>
            x['provider'] != 'atlas' ||
            x['model'] is! String ||
            (x['model'] as String).isEmpty,
      ) ||
      !v.any((x) => x['function_key'] == 'image.product.studio') ||
      !v.any((x) => x['function_key'] == 'text.composition.director')) {
    throw badLab;
  }
  return v;
}

class LabQuote {
  LabQuote.from(LabMap j)
    : fingerprint = j['fingerprint'] as String,
      draftId = j['draft_id'] as String,
      revision = j['draft_revision'] as int,
      title = j['title'] as String,
      period = j['period'] as String,
      models = readModels(j['models']),
      outputs = readOutputs(j['outputs'], planned: true),
      units = j['units'] as int,
      balance = LabBalance.from(lm(j['balance'])) {
    synthetic(j);
    if (!hexLab(fingerprint, 64) ||
        !hexLab(draftId, 40) ||
        revision < 1 ||
        units != outputs.length ||
        period != balance.period) {
      throw badLab;
    }
  }
  final String fingerprint, draftId, title, period;
  final int revision, units;
  final List<LabMap> models;
  final List<LabOutput> outputs;
  final LabBalance balance;
}

class LabJob {
  LabJob.from(LabMap j)
    : id = j['id'] as String,
      operation = j['operation_id'] as String,
      fingerprint = j['fingerprint'] as String,
      draftId = j['draft_id'] as String,
      revision = j['draft_revision'] as int,
      title = j['title'] as String,
      period = j['period'] as String,
      status = j['status'] as String,
      models = readModels(j['models']),
      outputs = readOutputs(j['outputs']) {
    synthetic(j);
    if (!hexLab(id, 40) ||
        !hexLab(operation, 32) ||
        !hexLab(fingerprint, 64) ||
        !hexLab(draftId, 40) ||
        revision < 1 ||
        ![
          'queued',
          'accepted',
          'completed',
          'partial',
          'uncertain',
          'cancelled',
          'stale',
        ].contains(status)) {
      throw badLab;
    }
  }
  final String id, operation, fingerprint, draftId, title, period, status;
  final int revision;
  final List<LabMap> models;
  final List<LabOutput> outputs;
  int get done => outputs.where((x) => x.status == 'completed').length;
}

class LabSnapshot {
  LabSnapshot.from(LabMap j)
    : balance = LabBalance.from(lm(j['balance'])),
      jobs = (j['jobs'] as List).map((x) => LabJob.from(lm(x))).toList(),
      more = j['more'] == true {
    synthetic(j);
    if (jobs.length > 50 ||
        jobs.map((x) => x.id).toSet().length != jobs.length) {
      throw badLab;
    }
  }
  final LabBalance balance;
  final List<LabJob> jobs;
  final bool more;
}

abstract interface class CreativeLabBackend {
  Future<LabSnapshot> labList(Session s, String brand);
  Future<LabQuote> labQuote(
    Session s,
    String brand,
    String draft,
    int revision,
  );
  Future<LabJob> labPrepare(
    Session s,
    String brand,
    LabQuote quote,
    String operation,
  );
  Future<LabJob> labRun(Session s, String brand, String id, String scenario);
}

class LabResult {
  LabResult.from(LabMap j, LabJob job, LabOutput output)
    : jobId = j['job_id'] as String,
      ordinal = j['ordinal'] as int,
      receipt = j['receipt'] as String,
      sha = j['sha256'] as String,
      width = j['width'] as int,
      height = j['height'] as int,
      bytes = _bytes(j) {
    synthetic(j);
    const sizes = {
      '1:1': (960, 960),
      '4:5': (768, 960),
      '9:16': (540, 960),
      '16:9': (960, 540),
    };
    if (jobId != job.id ||
        ordinal != output.ordinal ||
        output.status != 'completed' ||
        receipt != output.receipt ||
        !RegExp(r"^qa-[a-f0-9]{24}$").hasMatch(receipt) ||
        j['source'] != 'local_qa_fixture' ||
        j['mime'] != 'image/webp' ||
        j['format'] != output.format ||
        sizes[output.format] != (width, height) ||
        !hexLab(sha, 64) ||
        j['size'] != bytes.length ||
        crypto.sha256.convert(bytes).toString() != sha) {
      throw badLab;
    }
  }
  static Uint8List _bytes(LabMap j) {
    final raw = j['base64'];
    if (raw is! String || raw.length > 349528) throw badLab;
    final bytes = base64Decode(raw);
    if (bytes.length < 16 ||
        bytes.length > 262144 ||
        ascii.decode(bytes.sublist(0, 4), allowInvalid: true) != 'RIFF' ||
        ascii.decode(bytes.sublist(8, 12), allowInvalid: true) != 'WEBP' ||
        base64Encode(bytes) != raw) {
      throw badLab;
    }
    return bytes;
  }

  final String jobId, receipt, sha;
  final int ordinal, width, height;
  final Uint8List bytes;
}

abstract interface class CreativeLabResultsBackend {
  Future<LabResult> labResult(
    Session s,
    String brand,
    LabJob job,
    LabOutput output,
  );
}
