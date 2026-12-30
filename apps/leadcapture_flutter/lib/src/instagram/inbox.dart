import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../design.dart';
import 'composer_api.dart' show composerOperation, ComposerMap;

class InboxThread {
  InboxThread.from(ComposerMap j)
    : id = j['id'] as String,
      label = j['label'] as String,
      last = j['last'] as String,
      date = j['date'] as String,
      count = j['count'] as int,
      hasDraft = j['has_draft'] == true {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(id) ||
        count < 1 ||
        count > 500 ||
        DateTime.tryParse(date) == null)
      throw const ApiFailure('Conversa não confirmada.');
  }
  final String id, label, last, date;
  final int count;
  final bool hasDraft;
}

class InboxConversation {
  InboxConversation.from(ComposerMap j, String expected)
    : id = j['id'] as String,
      label = j['label'] as String,
      messages = (j['messages'] as List)
          .map((v) => Map<String, dynamic>.from(v as Map))
          .toList(),
      limited = j['limited'] == true,
      revision = j['reply']['revision'] as int,
      body = j['reply']['body'] as String {
    if (id != expected ||
        messages.length > 50 ||
        revision < 0 ||
        body.length > 4000 ||
        messages.any(
          (v) =>
              !['incoming', 'outgoing'].contains(v['direction']) ||
              v['text'] is! String ||
              DateTime.tryParse(v['date'].toString()) == null,
        ))
      throw const ApiFailure('Conversa não confirmada.');
  }
  final String id, label, body;
  final bool limited;
  final int revision;
  final List<ComposerMap> messages;
}

class InboxListing {
  InboxListing.from(ComposerMap j)
    : threads = (j['threads'] as List)
          .map((v) => InboxThread.from(Map<String, dynamic>.from(v as Map)))
          .toList(),
      limited = j['limited'] == true {
    if (j['source'] != 'recorded' ||
        threads.length > 50 ||
        threads.map((v) => v.id).toSet().length != threads.length)
      throw const ApiFailure('Caixa de entrada não confirmada.');
  }
  final List<InboxThread> threads;
  final bool limited;
}

abstract interface class InstagramInboxBackend {
  Future<InboxListing> list(Session s, String brand);
  Future<InboxConversation> thread(Session s, String brand, String id);
  Future<ComposerMap> save(Session s, String brand, ComposerMap body);
}

class HttpInstagramInboxBackend implements InstagramInboxBackend {
  HttpInstagramInboxBackend({http.Client? client, String origin = apiOrigin})
    : client = client ?? http.Client(),
      origin = Uri.parse(origin) {
    if (this.origin.userInfo.isNotEmpty ||
        this.origin.hasQuery ||
        this.origin.hasFragment ||
        !['', '/'].contains(this.origin.path) ||
        !(this.origin.scheme == 'https' ||
            this.origin.scheme == 'http' &&
                ['localhost', '127.0.0.1'].contains(this.origin.host)))
      throw ArgumentError('Origem inválida');
  }
  final http.Client client;
  final Uri origin;
  Future<ComposerMap> request(
    Session s,
    String brand,
    String path, [
    ComposerMap? body,
  ]) async {
    final req =
        http.Request(
            body == null ? 'GET' : 'POST',
            origin.resolve('/api/instagram-studio-native/inbox$path'),
          )
          ..followRedirects = false
          ..headers.addAll({
            'Authorization': 'Bearer ${s.token}',
            'X-Brand-Id': brand,
            'Content-Type': 'application/json',
            'Cache-Control': 'no-store',
            'Accept': 'application/json',
          });
    if (body != null) req.body = jsonEncode(body);
    final resp = await http.Response.fromStream(
      await client.send(req).timeout(const Duration(seconds: 12)),
    ).timeout(const Duration(seconds: 12));
    if (resp.bodyBytes.length > 1500000)
      throw const ApiFailure('Resposta da caixa de entrada excede o limite.');
    final j = Map<String, dynamic>.from(
      jsonDecode(utf8.decode(resp.bodyBytes)) as Map,
    );
    if (resp.statusCode != 200 ||
        j['success'] != true ||
        j['brand_id'] != brand)
      throw ApiFailure(switch (j['error']) {
        'inbox_disabled' => 'Caixa de entrada ainda não habilitada.',
        'connection_review' => 'Revise o vínculo da conta Instagram.',
        'revision_conflict' => 'A resposta foi alterada. Reabra a conversa.',
        _ => 'Caixa de entrada não confirmada.',
      }, status: resp.statusCode);
    return j;
  }

  @override
  Future<InboxListing> list(Session s, String brand) async =>
      InboxListing.from(await request(s, brand, ''));
  @override
  Future<InboxConversation> thread(Session s, String b, String id) async {
    final j = await request(s, b, '/thread', {'id': id});
    return InboxConversation.from(
      Map<String, dynamic>.from(j['thread'] as Map),
      id,
    );
  }

  @override
  Future<ComposerMap> save(Session s, String b, ComposerMap body) async {
    final j = await request(s, b, '/reply-draft', body);
    if (j['thread_id'] != body['thread_id'] ||
        j['operation_id'] != body['operation_id'] ||
        j['reply']['revision'] != (body['revision'] as int) + 1 ||
        j['reply']['body'] != body['body'])
      throw const ApiFailure('Recibo da resposta não confirmado.');
    return Map<String, dynamic>.from(j['reply'] as Map);
  }
}

class InstagramInboxPanel extends StatefulWidget {
  const InstagramInboxPanel({
    super.key,
    required this.backend,
    required this.session,
    required this.brand,
    required this.back,
    required this.onWork,
  });
  final InstagramInboxBackend backend;
  final Session session;
  final String brand;
  final VoidCallback back;
  final ValueChanged<bool> onWork;
  @override
  State<InstagramInboxPanel> createState() => _InstagramInboxPanelState();
}

class _InstagramInboxPanelState extends State<InstagramInboxPanel> {
  InboxListing? listing;
  InboxConversation? current;
  String? selected, error, replyError;
  bool loading = true, threadLoading = false, saving = false, dirty = false;
  final search = TextEditingController(), reply = TextEditingController();
  int epoch = 0, revision = 0;
  ComposerMap? pending;
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    search.dispose();
    reply.dispose();
    super.dispose();
  }

  Future<bool> confirmDiscard() async {
    if (!dirty && pending == null) return true;
    return await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('Descartar resposta não confirmada?'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Continuar'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('Descartar'),
              ),
            ],
          ),
        ) ==
        true;
  }

  Future<void> leave() async {
    if (await confirmDiscard() && mounted) {
      widget.onWork(false);
      widget.back();
    }
  }

  Future<void> load() async {
    if (!await confirmDiscard() || !mounted) return;
    final n = ++epoch;
    setState(() {
      loading = true;
      listing = null;
      current = null;
      selected = null;
      error = null;
      dirty = false;
      pending = null;
    });
    widget.onWork(false);
    try {
      final r = await widget.backend.list(widget.session, widget.brand);
      if (mounted && epoch == n) setState(() => listing = r);
    } catch (e) {
      if (mounted && epoch == n)
        setState(
          () => error = e is ApiFailure ? e.message : 'Histórico indisponível.',
        );
    } finally {
      if (mounted && epoch == n) setState(() => loading = false);
    }
  }

  Future<void> open(InboxThread item) async {
    if (saving || !await confirmDiscard() || !mounted) return;
    final n = ++epoch;
    setState(() {
      selected = item.id;
      current = null;
      threadLoading = true;
      replyError = null;
      reply.clear();
      dirty = false;
      pending = null;
    });
    widget.onWork(false);
    try {
      final d = await widget.backend.thread(
        widget.session,
        widget.brand,
        item.id,
      );
      if (mounted && epoch == n)
        setState(() {
          current = d;
          reply.text = d.body;
          revision = d.revision;
        });
    } catch (e) {
      if (mounted && epoch == n) setState(() => replyError = e.toString());
    } finally {
      if (mounted && epoch == n) setState(() => threadLoading = false);
    }
  }

  Future<void> closeThread() async {
    if (saving || !await confirmDiscard() || !mounted) return;
    ++epoch;
    setState(() {
      selected = null;
      current = null;
      threadLoading = false;
      dirty = false;
      pending = null;
    });
    widget.onWork(false);
  }

  Future<void> save() async {
    if (saving || current == null) return;
    final id = current!.id, n = epoch;
    pending ??= {
      'thread_id': id,
      'operation_id': composerOperation(),
      'revision': revision,
      'body': reply.text,
    };
    setState(() => saving = true);
    widget.onWork(true);
    try {
      final r = await widget.backend.save(
        widget.session,
        widget.brand,
        pending!,
      );
      if (mounted && epoch == n) {
        setState(() {
          revision = r['revision'] as int;
          final items = listing?.threads;
          if (items != null) {
            final i = items.indexWhere((x) => x.id == id);
            if (i >= 0) {
              final x = items[i];
              items[i] = InboxThread.from({
                'id': x.id,
                'label': x.label,
                'last': x.last,
                'date': x.date,
                'count': x.count,
                'has_draft': reply.text.isNotEmpty,
              });
            }
          }
          pending = null;
          dirty = false;
          replyError =
              'Resposta salva como rascunho. Nenhuma mensagem enviada.';
        });
        widget.onWork(false);
      }
    } catch (e) {
      if (mounted && epoch == n) {
        final status = e is ApiFailure ? e.status : null;
        if (status != null && [400, 403, 404, 409].contains(status))
          pending = null;
        setState(
          () => replyError = pending != null
              ? 'Recibo não confirmado. Repita para recuperar.'
              : e.toString(),
        );
      }
    } finally {
      if (mounted && epoch == n) setState(() => saving = false);
    }
  }

  Widget panel(Widget child) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: const Color(0xffdfe7df)),
    ),
    child: child,
  );
  String time(String date) {
    final d = DateTime.parse(date).toUtc().subtract(const Duration(hours: 3));
    return '${d.day}/${d.month} • ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  Widget contacts() {
    final list =
        listing?.threads
            .where(
              (t) => ('${t.label} ${t.last}').toLowerCase().contains(
                search.text.toLowerCase(),
              ),
            )
            .toList() ??
        [];
    return panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Conversas',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: search,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Buscar conversa',
            ),
          ),
          if (list.isEmpty)
            const Padding(
              padding: EdgeInsets.all(20),
              child: Text('Nenhuma conversa registrada.'),
            )
          else
            for (final t in list)
              ListTile(
                key: ValueKey('ig-thread-${t.id}'),
                contentPadding: EdgeInsets.zero,
                selected: selected == t.id,
                leading: const CircleAvatar(
                  backgroundColor: Color(0xffe5f4ea),
                  child: Icon(Icons.person_outline, color: emerald),
                ),
                title: Text(
                  t.label,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  t.last.isEmpty ? 'Conteúdo sem texto' : t.last,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      time(t.date),
                      style: const TextStyle(fontSize: 10, color: muted),
                    ),
                    if (t.hasDraft)
                      const Text(
                        'Rascunho',
                        style: TextStyle(fontSize: 10, color: emerald),
                      ),
                  ],
                ),
                onTap: () => open(t),
              ),
          if (listing?.limited == true)
            const Text(
              'Histórico registrado parcial.',
              style: TextStyle(color: muted, fontSize: 11),
            ),
        ],
      ),
    );
  }

  Widget conversation(bool mobile) {
    final c = current;
    return panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (mobile)
                IconButton(
                  tooltip: 'Voltar às conversas',
                  onPressed: closeThread,
                  icon: const Icon(Icons.arrow_back),
                ),
              Expanded(
                child: Text(
                  c?.label ?? 'Conversa',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const Icon(
                Icons.verified_user_outlined,
                color: emerald,
                size: 18,
              ),
            ],
          ),
          const Text(
            'Histórico registrado • conta não verificada ao vivo',
            style: TextStyle(fontSize: 11, color: muted),
          ),
          const Divider(),
          if (threadLoading)
            const Center(child: CircularProgressIndicator())
          else if (c == null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(replyError ?? 'Selecione uma conversa para abrir.'),
            )
          else ...[
            if (c.limited)
              const Text(
                'Últimas 50 mensagens registradas.',
                style: TextStyle(fontSize: 11, color: muted),
              ),
            for (final m in c.messages)
              Align(
                alignment: m['direction'] == 'outgoing'
                    ? Alignment.centerRight
                    : Alignment.centerLeft,
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 480),
                  margin: const EdgeInsets.symmetric(vertical: 5),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: m['direction'] == 'outgoing'
                        ? const Color(0xffe5f4ea)
                        : const Color(0xfff0f2f0),
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        m['text'].toString().isEmpty
                            ? 'Conteúdo sem texto registrado'
                            : m['text'].toString(),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        time(m['date'].toString()),
                        style: const TextStyle(color: muted, fontSize: 10),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 10),
            const Divider(),
            const Text(
              'Preparar resposta',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('ig-reply'),
              controller: reply,
              readOnly: saving || pending != null,
              maxLength: 2000,
              maxLines: 3,
              onChanged: (_) {
                dirty = true;
                widget.onWork(true);
              },
              decoration: const InputDecoration(
                hintText: 'Escreva um rascunho privado...',
              ),
            ),
            Wrap(
              spacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: saving ? null : save,
                  icon: const Icon(Icons.save_outlined),
                  label: Text(
                    saving
                        ? 'Salvando…'
                        : pending != null
                        ? 'Recuperar recibo'
                        : 'Salvar resposta',
                  ),
                ),
                const OutlinedButton(
                  onPressed: null,
                  child: Text('Enviar (não habilitado)'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              replyError ??
                  'O rascunho não envia mensagens nem ativa respostas automáticas.',
              style: const TextStyle(color: muted, fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, b) {
      final mobile = b.maxWidth < 720;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconButton(
                tooltip: 'Voltar à visão geral',
                onPressed: leave,
                icon: const Icon(Icons.arrow_back),
              ),
              const Expanded(
                child: Text(
                  'Mensagens',
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                tooltip: 'Recarregar histórico',
                onPressed: loading || saving ? null : load,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          const Text(
            'Caixa de entrada privada • mensagens já registradas',
            style: TextStyle(color: muted, fontSize: 12),
          ),
          const SizedBox(height: 12),
          if (loading)
            panel(
              const SizedBox(
                height: 100,
                child: Center(child: CircularProgressIndicator()),
              ),
            )
          else if (error != null)
            panel(
              Column(
                children: [
                  Text(error!),
                  TextButton(
                    onPressed: load,
                    child: const Text('Tentar novamente'),
                  ),
                ],
              ),
            )
          else if (mobile) ...[
            selected == null ? contacts() : conversation(true),
          ] else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 4, child: contacts()),
                const SizedBox(width: 12),
                Expanded(flex: 6, child: conversation(false)),
              ],
            ),
        ],
      );
    },
  );
}
