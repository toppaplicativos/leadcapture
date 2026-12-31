import 'dart:convert';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../workspace/api.dart';

const noticeFilters = ['all', 'unread', 'critical', 'action', 'archived'];
const noticeCategories = {
  '': 'Todas as categorias',
  'leads': 'Captação',
  'clients': 'Clientes',
  'commissions': 'Comissões',
  'orders': 'Pedidos e vendas',
  'inventory': 'Estoque',
  'support': 'Suporte',
  'system': 'Sistema',
  'whatsapp': 'WhatsApp',
  'campaigns': 'Campanhas',
  'catalog': 'Catálogo',
  'tasks': 'Tarefas',
  'reports': 'Relatórios',
  'onboarding': 'Relacionamento',
};
const noticeRoutes = {
  '/pedidos',
  '/whatsapp',
  '/mensagens',
  '/leads',
  '/clientes',
  '/estoque',
  '/produtos',
};
final _noticeId = RegExp(r'^[a-zA-Z0-9_-]{1,64}$');

class Notice {
  Notice(JsonMap j)
    : source = str(j['source']),
      id = str(j['id']),
      title = str(j['title']),
      message = str(j['message']),
      category = str(j['category']),
      priority = str(j['priority']),
      createdAt = DateTime.tryParse(str(j['created_at'])),
      read = j['read'] == true,
      archived = j['archived'] == true,
      actionRequired = j['action_required'] == true,
      route = noticeRoutes.contains(j['route']) ? j['route'] as String : null {
    if (!['legacy', 'order'].contains(source) ||
        !_noticeId.hasMatch(id) ||
        title.isEmpty ||
        title.length > 190 ||
        message.length > 2000 ||
        createdAt == null ||
        !['low', 'medium', 'high', 'critical'].contains(priority) ||
        j['read'] is! bool ||
        j['archived'] is! bool ||
        j['action_required'] is! bool) {
      throw const ApiFailure('Notificação não confirmada.');
    }
  }
  final String source, id, title, message, category, priority;
  final DateTime? createdAt;
  final bool read, archived, actionRequired;
  final String? route;
  String get key => '$source:$id';
}

class NoticeSnapshot {
  NoticeSnapshot(JsonMap data, String filter, [String category = ''])
    : items = objects(data['items']).map(Notice.new).toList(),
      counts = object(
        data['counts'],
      ).map((k, v) => MapEntry(k, v is int && v >= 0 ? v : -1)),
      sources = object(data['sources']).map((k, v) => MapEntry(k, str(v))),
      asOf = str(data['as_of']),
      mutationEnabled = data['mutation_enabled'] == true,
      next = data['next_cursor'] is String
          ? data['next_cursor'] as String
          : null {
    if (data['filter'] != filter ||
        str(data['category']) != category ||
        data['items'] is! List ||
        items.length != (data['items'] as List).length ||
        items.length > 25 ||
        items.map((i) => i.key).toSet().length != items.length ||
        !noticeFilters.every((k) => counts.containsKey(k) && counts[k]! >= 0) ||
        DateTime.tryParse(asOf) == null ||
        !RegExp(
          r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{6}Z$',
        ).hasMatch(asOf) ||
        !['available', 'unavailable'].contains(sources['legacy']) ||
        ![
          'available',
          'unavailable',
          'module_disabled',
        ].contains(sources['order']) ||
        data['mutation_enabled'] is! bool ||
        data['next_cursor'] != null && data['next_cursor'] is! String ||
        next != null && (!RegExp(r'^[a-zA-Z0-9_-]{1,300}$').hasMatch(next!))) {
      throw const ApiFailure('Consulta de notificações não confirmada.');
    }
  }
  final List<Notice> items;
  final Map<String, int> counts;
  final Map<String, String> sources;
  final String asOf;
  final bool mutationEnabled;
  final String? next;
  bool get partial => sources.values.contains('unavailable');
}

abstract interface class NotificationsBackend {
  Future<NoticeSnapshot> list(
    Session s,
    String brand, {
    required String filter,
    required String search,
    String category = '',
    String? cursor,
  });
  Future<void> change(Session s, String brand, Notice notice, String action);
  Future<int> readAll(Session s, String brand, String before);
}

class HttpNotificationsBackend implements NotificationsBackend {
  HttpNotificationsBackend({http.Client? client, String origin = apiOrigin})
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
  Future<JsonMap> _post(
    Session s,
    String brand,
    String path,
    JsonMap body,
  ) async {
    if (!_noticeId.hasMatch(brand)) {
      throw const ApiFailure('Selecione uma organização.');
    }
    try {
      final req =
          http.Request('POST', origin.resolve('/api/notifications-native$path'))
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
        await client.send(req).timeout(const Duration(seconds: 16)),
      ).timeout(const Duration(seconds: 12));
      if (res.bodyBytes.length > 300000) {
        throw const ApiFailure('Resposta muito extensa.');
      }
      final j = object(jsonDecode(utf8.decode(res.bodyBytes)));
      if (res.statusCode != 200 ||
          j['success'] != true ||
          j['brand_id'] != brand) {
        throw ApiFailure(switch (res.statusCode) {
          401 => 'Sua sessão expirou.',
          403 => 'Acesso ou edição indisponível nesta organização.',
          404 => 'Notificação não encontrada.',
          400 => 'Confira a consulta ou atualize a confirmação.',
          _ => 'Não foi possível confirmar as notificações.',
        }, status: res.statusCode);
      }
      return j;
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw const ApiFailure('Confira a conexão e atualize as notificações.');
    }
  }

  @override
  Future<NoticeSnapshot> list(
    Session s,
    String brand, {
    required String filter,
    required String search,
    String category = '',
    String? cursor,
  }) async {
    if (!noticeFilters.contains(filter) ||
        !noticeCategories.containsKey(category) ||
        search.length > 120) {
      throw const ApiFailure('Filtro inválido.');
    }
    final j = await _post(s, brand, '/list', {
      'filter': filter,
      'search': search,
      'category': category,
      if (cursor != null) 'cursor': cursor,
    });
    return NoticeSnapshot(j, filter, category);
  }

  @override
  Future<void> change(
    Session s,
    String brand,
    Notice notice,
    String action,
  ) async {
    if (!['read', 'unread', 'archive', 'restore'].contains(action)) {
      throw const ApiFailure('Ação inválida.');
    }
    final j = await _post(s, brand, '/${notice.source}/${notice.id}/state', {
      'action': action,
    });
    if (j['source'] != notice.source ||
        j['id'] != notice.id ||
        j['action'] != action ||
        j['updated'] != true) {
      throw const ApiFailure('Alteração não confirmada.');
    }
  }

  @override
  Future<int> readAll(Session s, String brand, String before) async {
    final j = await _post(s, brand, '/read-all', {
      'confirm': true,
      'before': before,
    });
    if (j['before'] != before || j['affected'] is! int || j['affected'] < 0) {
      throw const ApiFailure('Leitura não confirmada.');
    }
    return j['affected'] as int;
  }
}
