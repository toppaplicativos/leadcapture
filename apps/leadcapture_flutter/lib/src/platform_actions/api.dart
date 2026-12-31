import 'dart:convert';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../workspace/api.dart';
import '../notifications/api.dart' show noticeRoutes;

const taskFilters = ['open', 'overdue', 'closed', 'all'];
const taskStatuses = [
  'open',
  'in_progress',
  'waiting',
  'escalated',
  'completed',
  'cancelled',
  'expired',
  'reassigned',
];
const taskTransitions = ['in_progress', 'waiting', 'completed', 'cancelled'];
final _id = RegExp(r'^[a-zA-Z0-9_-]{1,64}$'),
    _revision = RegExp(r'^[a-f0-9]{64}$'),
    _op = RegExp(r'^[a-f0-9]{32}$');

class PlatformTask {
  PlatformTask(JsonMap j)
    : id = str(j['id']),
      title = str(j['title']),
      description = str(j['description']),
      status = str(j['status']),
      priority = str(j['priority']),
      type = str(j['action_type']),
      created = DateTime.tryParse(str(j['created_at'])),
      due = DateTime.tryParse(str(j['due_at'])),
      completed = DateTime.tryParse(str(j['completed_at'])),
      overdue = j['overdue'] == true,
      requiresEvidence = j['requires_evidence'] == true,
      requiresConfirmation = j['requires_confirmation'] == true,
      revision = str(j['revision']),
      actions = j['actions'] is List
          ? List<String>.from((j['actions'] as List).whereType<String>())
          : [],
      completionNote = str(j['completion_note']),
      route = noticeRoutes.contains(j['route']) ? j['route'] as String : null {
    if (!_id.hasMatch(id) ||
        title.isEmpty ||
        title.length > 190 ||
        description.length > 2500 ||
        !taskStatuses.contains(status) ||
        !['low', 'normal', 'high', 'urgent', 'critical'].contains(priority) ||
        created == null ||
        !_revision.hasMatch(revision) ||
        j['actions'] is! List ||
        actions.length != (j['actions'] as List).length ||
        actions.any((x) => !taskTransitions.contains(x)) ||
        requiresEvidence &&
            actions.any((x) => x == 'completed' || x == 'cancelled') ||
        j['overdue'] is! bool ||
        j['requires_evidence'] is! bool ||
        j['requires_confirmation'] is! bool) {
      throw const ApiFailure('Tarefa não confirmada.');
    }
  }
  final String id,
      title,
      description,
      status,
      priority,
      type,
      revision,
      completionNote;
  final DateTime? created, due, completed;
  final bool overdue, requiresEvidence, requiresConfirmation;
  final List<String> actions;
  final String? route;
}

class TaskSnapshot {
  TaskSnapshot(JsonMap j, String filter, int offset)
    : items = objects(j['items']).map(PlatformTask.new).toList(),
      counts = object(
        j['counts'],
      ).map((k, v) => MapEntry(k, v is int && v >= 0 ? v : -1)),
      more = j['more'] == true,
      enabled = j['mutation_enabled'] == true {
    if (j['filter'] != filter ||
        j['offset'] != offset ||
        j['items'] is! List ||
        items.length != (j['items'] as List).length ||
        items.length > 25 ||
        items.map((t) => t.id).toSet().length != items.length ||
        ![
          'open',
          'overdue',
          'closed',
        ].every((k) => counts.containsKey(k) && counts[k]! >= 0) ||
        j['more'] is! bool ||
        j['mutation_enabled'] is! bool) {
      throw const ApiFailure('Consulta de tarefas não confirmada.');
    }
  }
  final List<PlatformTask> items;
  final Map<String, int> counts;
  final bool more, enabled;
}

class TaskReceipt {
  TaskReceipt(JsonMap j, String operation)
    : operationId = str(j['operation_id']),
      state = str(j['state']),
      task = j['task'] is Map ? PlatformTask(object(j['task'])) : null {
    if (operationId != operation ||
        !_op.hasMatch(operationId) ||
        !['committed', 'retired', 'unknown'].contains(state) ||
        state == 'committed' && task == null ||
        state != 'committed' && task != null) {
      throw const ApiFailure('Recibo não confirmado.');
    }
  }
  final String operationId, state;
  final PlatformTask? task;
}

abstract interface class PlatformActionsBackend {
  Future<TaskSnapshot> list(
    Session s,
    String brand, {
    required String filter,
    required String search,
    required int offset,
  });
  Future<TaskReceipt> transition(
    Session s,
    String brand,
    PlatformTask task,
    String target,
    String note,
    String operation,
  );
  Future<TaskReceipt> recover(
    Session s,
    String brand,
    String operation, {
    bool retire = false,
  });
}

class HttpPlatformActionsBackend implements PlatformActionsBackend {
  HttpPlatformActionsBackend({http.Client? client, String origin = apiOrigin})
    : client = client ?? http.Client(),
      origin = Uri.parse(origin) {
    if (this.origin.userInfo.isNotEmpty ||
        this.origin.hasQuery ||
        this.origin.hasFragment ||
        !['', '/'].contains(this.origin.path) ||
        !(this.origin.scheme == 'https' ||
            this.origin.scheme == 'http' &&
                ['127.0.0.1', 'localhost'].contains(this.origin.host))) {
      throw ArgumentError('Origem inválida');
    }
  }
  final http.Client client;
  final Uri origin;
  Future<JsonMap> post(
    Session s,
    String brand,
    String path,
    JsonMap body,
  ) async {
    if (!_id.hasMatch(brand)) {
      throw const ApiFailure('Organização não confirmada.');
    }
    try {
      final req =
          http.Request(
              'POST',
              origin.resolve('/api/platform-actions-native$path'),
            )
            ..followRedirects = false
            ..headers.addAll({
              'Accept': 'application/json',
              'Authorization': 'Bearer ${s.token}',
              'x-brand-id': brand,
              'Content-Type': 'application/json',
              'Cache-Control': 'no-store',
            })
            ..body = jsonEncode(body);
      final res = await http.Response.fromStream(
        await client.send(req).timeout(const Duration(seconds: 18)),
      ).timeout(const Duration(seconds: 12));
      if (res.bodyBytes.length > 300000) {
        throw const ApiFailure('Resposta muito extensa.');
      }
      final j = object(jsonDecode(utf8.decode(res.bodyBytes)));
      if (res.statusCode != 200 ||
          j['success'] != true ||
          j['brand_id'] != brand) {
        throw ApiFailure(switch (j['error']) {
          'evidence_required' =>
            'Esta tarefa exige uma evidência no fluxo original.',
          'revision_conflict' =>
            'A tarefa mudou. Consulte o estado atualizado.',
          'operation_conflict' => 'A operação já possui um recibo diferente.',
          'pilot_disabled' =>
            'Edição de tarefas ainda não habilitada nesta organização.',
          _ =>
            res.statusCode == 401
                ? 'Sua sessão expirou.'
                : 'Não foi possível confirmar a tarefa.',
        }, status: res.statusCode);
      }
      return j;
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw const ApiFailure('Confira a conexão e consulte a confirmação.');
    }
  }

  @override
  Future<TaskSnapshot> list(
    Session s,
    String b, {
    required String filter,
    required String search,
    required int offset,
  }) async {
    if (!taskFilters.contains(filter) ||
        search.length > 120 ||
        offset < 0 ||
        offset > 1000) {
      throw const ApiFailure('Filtro inválido.');
    }
    return TaskSnapshot(
      await post(s, b, '/list', {
        'filter': filter,
        'search': search,
        'offset': offset,
      }),
      filter,
      offset,
    );
  }

  @override
  Future<TaskReceipt> transition(
    Session s,
    String b,
    PlatformTask t,
    String target,
    String note,
    String operation,
  ) async {
    if (!t.actions.contains(target) ||
        !_op.hasMatch(operation) ||
        note.length > 400) {
      throw const ApiFailure('Alteração inválida.');
    }
    final r = TaskReceipt(
      await post(s, b, '/${t.id}/transition', {
        'operation_id': operation,
        'revision': t.revision,
        'status': target,
        'note': note,
        'confirm': true,
      }),
      operation,
    );
    if (r.state != 'committed' ||
        r.task?.id != t.id ||
        r.task?.status != target) {
      throw const ApiFailure('Alteração não confirmada.');
    }
    return r;
  }

  @override
  Future<TaskReceipt> recover(
    Session s,
    String b,
    String operation, {
    bool retire = false,
  }) async {
    if (!_op.hasMatch(operation)) throw const ApiFailure('Tentativa inválida.');
    return TaskReceipt(
      await post(s, b, '/recover', {
        'operation_id': operation,
        'retire': retire,
      }),
      operation,
    );
  }
}
