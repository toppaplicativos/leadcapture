import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../design.dart';
import 'composer_api.dart';

class PublishLabJob {
  PublishLabJob.from(ComposerMap j)
    : id = j['id'] as String,
      draftId = j['draft_id'] as String,
      revision = j['draft_revision'] as int,
      caption = j['caption'] as String,
      status = j['status'] as String,
      attempts = j['attempts'] as int,
      receipt = j['receipt'] as String? {
    if (!RegExp(r'^[a-f0-9]{40}$').hasMatch(id) ||
        revision < 1 ||
        ![
          'queued',
          'accepted',
          'confirmed',
          'uncertain',
          'stale',
          'cancelled',
        ].contains(status) ||
        attempts < 0 ||
        attempts > 1 ||
        j['mode'] != 'synthetic' ||
        j['external_actions'] != 0)
      throw const ApiFailure('Recibo de teste inválido.');
  }
  final String id, draftId, caption, status;
  final int revision, attempts;
  final String? receipt;
}

abstract interface class InstagramPublishLabBackend {
  Future<List<PublishLabJob>> list(Session s, String b);
  Future<PublishLabJob> prepare(Session s, String b, InstagramDraft d);
  Future<PublishLabJob> run(Session s, String b, String id, String scenario);
}

class HttpInstagramPublishLabBackend implements InstagramPublishLabBackend {
  HttpInstagramPublishLabBackend({
    http.Client? client,
    String origin = apiOrigin,
  }) : client = client ?? http.Client(),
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
    String b,
    String path, [
    ComposerMap? body,
  ]) async {
    final req =
        http.Request(
            body == null ? 'GET' : 'POST',
            origin.resolve('/api/instagram-studio-native/publish-lab$path'),
          )
          ..followRedirects = false
          ..headers.addAll({
            'Authorization': 'Bearer ${s.token}',
            'X-Brand-Id': b,
            'Content-Type': 'application/json',
            'Cache-Control': 'no-store',
          });
    if (body != null) req.body = jsonEncode(body);
    final r = await http.Response.fromStream(
      await client.send(req).timeout(const Duration(seconds: 12)),
    ).timeout(const Duration(seconds: 12));
    if (r.bodyBytes.length > 500000)
      throw const ApiFailure('Resposta inválida.');
    final j = Map<String, dynamic>.from(
      jsonDecode(utf8.decode(r.bodyBytes)) as Map,
    );
    if (r.statusCode != 200 || j['brand_id'] != b || j['success'] != true)
      throw ApiFailure(switch (j['error']) {
        'publish_lab_disabled' =>
          'Laboratório de publicação ainda não habilitado.',
        'media_incomplete' => 'Preencha as mídias obrigatórias do formato.',
        'media_unavailable' => 'Uma mídia não está mais confirmada.',
        'draft_revision_changed' =>
          'O rascunho mudou. Reabra a revisão mais recente.',
        _ => 'Não foi possível confirmar a fila de teste.',
      }, status: r.statusCode);
    return j;
  }

  @override
  Future<List<PublishLabJob>> list(Session s, String b) async {
    final r = await request(s, b, '');
    final j = r['jobs'];
    if (j is! List || j.length > 100) throw const ApiFailure('Fila inválida.');
    return j
        .map((v) => PublishLabJob.from(Map<String, dynamic>.from(v as Map)))
        .toList();
  }

  @override
  Future<PublishLabJob> prepare(Session s, String b, InstagramDraft d) async {
    final r = await request(s, b, '/prepare', {
      'draft_id': d.id,
      'revision': d.revision,
      'confirm_synthetic': true,
    });
    final j = PublishLabJob.from(Map<String, dynamic>.from(r['job'] as Map));
    if (j.draftId != d.id || j.revision != d.revision)
      throw const ApiFailure('Revisão de teste inválida.');
    return j;
  }

  @override
  Future<PublishLabJob> run(
    Session s,
    String b,
    String id,
    String scenario,
  ) async {
    final r = await request(s, b, '/run', {'id': id, 'scenario': scenario});
    final j = PublishLabJob.from(Map<String, dynamic>.from(r['job'] as Map));
    if (j.id != id) throw const ApiFailure('Recibo de teste inválido.');
    return j;
  }
}

class InstagramPublishLabPanel extends StatefulWidget {
  const InstagramPublishLabPanel({
    super.key,
    required this.backend,
    required this.session,
    required this.brand,
    required this.drafts,
    required this.back,
  });
  final InstagramPublishLabBackend backend;
  final Session session;
  final String brand;
  final List<InstagramDraft> drafts;
  final VoidCallback back;
  @override
  State<InstagramPublishLabPanel> createState() =>
      _InstagramPublishLabPanelState();
}

class _InstagramPublishLabPanelState extends State<InstagramPublishLabPanel> {
  List<PublishLabJob> jobs = [];
  InstagramDraft? selected;
  bool busy = false;
  String? error;
  bool available = false;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() => busy = true);
    try {
      final r = await widget.backend.list(widget.session, widget.brand);
      if (mounted)
        setState(() {
          jobs = r;
          available = true;
          error = null;
        });
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void insert(PublishLabJob j) {
    jobs.removeWhere((x) => x.id == j.id);
    jobs.insert(0, j);
  }

  Future<void> prepare() async {
    final d = selected;
    if (d == null || busy) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Preparar teste privado?'),
        content: const Text(
          'A fila de laboratório não envia mídias à Meta nem publica conteúdo.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Preparar teste'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    setState(() => busy = true);
    try {
      final j = await widget.backend.prepare(widget.session, widget.brand, d);
      if (mounted)
        setState(() {
          insert(j);
          error = null;
        });
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> run(PublishLabJob job, String scenario) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final j = await widget.backend.run(
        widget.session,
        widget.brand,
        job.id,
        scenario,
      );
      if (mounted)
        setState(() {
          insert(j);
          error = null;
        });
    } catch (e) {
      if (mounted)
        setState(
          () => error =
              'Não confirmado. Recarregue a fila; não repita como publicação real.',
        );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String state(String s) => switch (s) {
    'queued' => 'Preparada',
    'accepted' => 'Aceita • falta recibo',
    'confirmed' => 'Recibo confirmado',
    'uncertain' => 'Incerta • revisão manual',
    'stale' => 'Revisão alterada',
    'cancelled' => 'Cancelada',
    _ => 'Revisar',
  };
  Widget box(Widget child) => Container(
    padding: const EdgeInsets.all(15),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: const Color(0xffdfe7df)),
    ),
    child: child,
  );
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          IconButton(
            tooltip: 'Voltar às publicações',
            onPressed: widget.back,
            icon: const Icon(Icons.arrow_back),
          ),
          const Expanded(
            child: Text(
              'Laboratório de publicação',
              style: TextStyle(fontSize: 23, fontWeight: FontWeight.w700),
            ),
          ),
          IconButton(
            tooltip: 'Atualizar fila de teste',
            onPressed: busy ? null : load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      const Text(
        'Fila privada • recepção e recuperação simuladas • zero ações externas',
        style: TextStyle(color: muted, fontSize: 12),
      ),
      const SizedBox(height: 12),
      if (busy) const LinearProgressIndicator(),
      if (error != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(error!, style: const TextStyle(color: Colors.deepOrange)),
        ),
      if (available) ...[
        box(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Escolher revisão do rascunho',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              if (widget.drafts.isEmpty)
                const Text(
                  'Crie e salve um rascunho com mídia para testar a fila.',
                )
              else
                DropdownButtonFormField<String>(
                  initialValue: selected?.id,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Rascunho salvo',
                  ),
                  items: [
                    for (final d in widget.drafts)
                      DropdownMenuItem(
                        value: d.id,
                        child: Text(
                          '${d.caption.isEmpty ? 'Sem legenda' : d.caption} · rev. ${d.revision}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: busy
                      ? null
                      : (id) => setState(
                          () => selected = widget.drafts
                              .where((d) => d.id == id)
                              .firstOrNull,
                        ),
                ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: busy || selected == null ? null : prepare,
                icon: const Icon(Icons.fact_check_outlined),
                label: const Text('Preparar fila de teste'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        box(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Fila de teste • ${jobs.length}',
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              for (final j in jobs) ...[
                const Divider(),
                Text(
                  j.caption.isEmpty ? 'Sem legenda' : j.caption,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                Text(
                  '${state(j.status)} · revisão ${j.revision} · ${j.attempts} tentativa(s) sintética(s)',
                  style: TextStyle(
                    color: j.status == 'uncertain' || j.status == 'stale'
                        ? Colors.deepOrange
                        : emerald,
                    fontSize: 12,
                  ),
                ),
                if (j.receipt != null)
                  Text(
                    j.receipt!,
                    style: const TextStyle(color: muted, fontSize: 11),
                  ),
                if (j.status == 'queued')
                  Wrap(
                    spacing: 6,
                    children: [
                      TextButton(
                        onPressed: busy ? null : () => run(j, 'normal'),
                        child: const Text('Simular aceite'),
                      ),
                      TextButton(
                        onPressed: busy ? null : () => run(j, 'lost_ack'),
                        child: const Text('Simular perda de confirmação'),
                      ),
                      TextButton(
                        onPressed: busy ? null : () => run(j, 'unknown'),
                        child: const Text('Simular resultado incerto'),
                      ),
                      TextButton(
                        onPressed: busy ? null : () => run(j, 'cancel'),
                        child: const Text('Cancelar teste'),
                      ),
                    ],
                  ),
                if (j.status == 'accepted')
                  FilledButton.icon(
                    onPressed: busy ? null : () => run(j, 'recover'),
                    icon: const Icon(Icons.receipt_long_outlined),
                    label: const Text('Recuperar mesmo recibo'),
                  ),
                if (j.status == 'uncertain')
                  const Text(
                    'Repetição bloqueada. Uma tentativa incerta requer reconciliação, não nova publicação.',
                    style: TextStyle(color: muted, fontSize: 12),
                  ),
              ],
              if (jobs.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text('Nenhum teste preparado.'),
                ),
            ],
          ),
        ),
      ],
    ],
  );
}
