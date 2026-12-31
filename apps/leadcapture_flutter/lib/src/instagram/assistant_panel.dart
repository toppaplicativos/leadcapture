import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../design.dart';
import 'composer_api.dart' show ComposerMap, composerOperation;

const _titles = {
  'weekly-performance-report': 'Relatório semanal de performance',
  'profile-health-23h': 'Saúde do perfil',
  'auto-reply-comments-4h': 'Resposta a comentários',
  'mention-monitor-3h': 'Monitoramento de menções',
  'ig-webhook-dm-reply': 'Resposta a mensagem direta',
  'ig-webhook-comment-keyword': 'Comentário com palavra-chave',
  'ig-webhook-mention-thanks': 'Agradecimento por menção no Story',
};

abstract interface class InstagramAssistantBackend {
  Future<ComposerMap> load(Session s, String b);
  Future<ComposerMap> save(Session s, String b, ComposerMap data);
  Future<ComposerMap> simulate(Session s, String b, ComposerMap data);
}

class HttpInstagramAssistantBackend implements InstagramAssistantBackend {
  HttpInstagramAssistantBackend({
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
            origin.resolve('/api/instagram-studio-native/assistant$path'),
          )
          ..followRedirects = false
          ..headers.addAll({
            'Authorization': 'Bearer ${s.token}',
            'X-Brand-Id': b,
            'Content-Type': 'application/json',
            'Cache-Control': 'no-store',
            'Accept': 'application/json',
          });
    if (body != null) req.body = jsonEncode(body);
    final response = await http.Response.fromStream(
      await client.send(req).timeout(const Duration(seconds: 12)),
    ).timeout(const Duration(seconds: 12));
    if (response.bodyBytes.length > 500000)
      throw const ApiFailure('Resposta inválida.');
    final j = Map<String, dynamic>.from(
      jsonDecode(utf8.decode(response.bodyBytes)) as Map,
    );
    if (response.statusCode != 200 ||
        j['brand_id'] != b ||
        j['success'] != true)
      throw ApiFailure(switch (j['error']) {
        'assistant_disabled' => 'Laboratório ainda não habilitado.',
        'revision_conflict' =>
          'A configuração foi alterada. Recarregue a revisão.',
        _ => 'Não foi possível confirmar a configuração.',
      }, status: response.statusCode);
    return j;
  }

  @override
  Future<ComposerMap> load(Session s, String b) async {
    final r = await request(s, b, '');
    if (r['live_enabled'] != false ||
        r['revision'] is! int ||
        r['proposal'] is! Map ||
        r['legacy'] is! Map)
      throw const ApiFailure('Configuração não confirmada.');
    return r;
  }

  @override
  Future<ComposerMap> save(Session s, String b, ComposerMap data) async {
    final r = await request(s, b, '/save', data);
    if (r['live_enabled'] != false ||
        r['operation_id'] != data['operation_id'] ||
        r['revision'] != (data['revision'] as int) + 1)
      throw const ApiFailure('Recibo não confirmado.');
    return r;
  }

  @override
  Future<ComposerMap> simulate(Session s, String b, ComposerMap data) async {
    final r = await request(s, b, '/simulate', data);
    if (r['mode'] != 'synthetic' || r['external_actions'] != 0)
      throw const ApiFailure('Simulação não confirmada.');
    return r;
  }
}

class InstagramAssistantPanel extends StatefulWidget {
  const InstagramAssistantPanel({
    super.key,
    required this.backend,
    required this.session,
    required this.brand,
    required this.back,
    required this.onWork,
  });
  final InstagramAssistantBackend backend;
  final Session session;
  final String brand;
  final VoidCallback back;
  final ValueChanged<bool> onWork;
  @override
  State<InstagramAssistantPanel> createState() =>
      _InstagramAssistantPanelState();
}

class _InstagramAssistantPanelState extends State<InstagramAssistantPanel> {
  bool ai = false,
      loading = true,
      saving = false,
      testing = false,
      dirty = false,
      consent = false,
      window = true,
      quota = true;
  String? error, notice, selected, kind = 'comment';
  ComposerMap? legacy, preview, pending;
  int revision = 0, max = 500;
  final persona = TextEditingController(),
      tone = TextEditingController(),
      guidelines = TextEditingController(),
      rules = TextEditingController(),
      question = TextEditingController(),
      answer = TextEditingController(),
      sample = TextEditingController();
  List<ComposerMap> faq = [], automations = [];
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    for (final x in [
      persona,
      tone,
      guidelines,
      rules,
      question,
      answer,
      sample,
    ]) {
      x.dispose();
    }
    super.dispose();
  }

  void changed() {
    dirty = true;
    widget.onWork(true);
    setState(() => preview = null);
  }

  Future<bool> discard() async =>
      !dirty && pending == null ||
      await showDialog<bool>(
            context: context,
            builder: (c) => AlertDialog(
              title: const Text('Descartar alterações não salvas?'),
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
  Future<void> leave() async {
    if (await discard() && mounted) {
      widget.onWork(false);
      widget.back();
    }
  }

  Future<void> load() async {
    if (!await discard() || !mounted) return;
    setState(() => loading = true);
    try {
      final r = await widget.backend.load(widget.session, widget.brand);
      if (!mounted) return;
      final p = Map<String, dynamic>.from(r['proposal'] as Map);
      setState(() {
        legacy = Map<String, dynamic>.from(r['legacy'] as Map);
        revision = r['revision'] as int;
        persona.text = p['persona'] as String;
        tone.text = p['tone'] as String;
        guidelines.text = p['guidelines'] as String;
        rules.text = (p['rules'] as List).join('\n');
        max = p['max_chars'] as int;
        faq = (p['faq'] as List)
            .map((x) => Map<String, dynamic>.from(x as Map))
            .toList();
        automations = (p['automations'] as List)
            .map((x) => Map<String, dynamic>.from(x as Map))
            .toList();
        selected = automations.isEmpty ? null : automations.first['slug'];
        error = null;
        notice = null;
        preview = null;
        dirty = false;
        pending = null;
      });
      widget.onWork(false);
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  ComposerMap payload() => {
    'persona': persona.text,
    'tone': tone.text,
    'guidelines': guidelines.text,
    'max_chars': max,
    'faq': faq.map((x) => Map.of(x)).toList(),
    'rules': rules.text.split('\n').where((x) => x.trim().isNotEmpty).toList(),
    'automations': automations.map((x) => Map.of(x)).toList(),
  };
  Future<void> save() async {
    if (saving) return;
    pending ??= {
      'operation_id': composerOperation(),
      'revision': revision,
      'proposal': payload(),
    };
    setState(() => saving = true);
    widget.onWork(true);
    try {
      final r = await widget.backend.save(
        widget.session,
        widget.brand,
        pending!,
      );
      if (mounted) {
        setState(() {
          revision = r['revision'] as int;
          pending = null;
          dirty = false;
          notice = 'Proposta salva • revisão $revision. Nada foi ativado.';
          error = null;
        });
        widget.onWork(false);
      }
    } catch (e) {
      if (mounted) {
        final status = e is ApiFailure ? e.status : null;
        if (status != null && [400, 403, 409].contains(status)) pending = null;
        setState(
          () => error = pending != null
              ? 'Recibo pendente: repita a mesma operação.'
              : e.toString(),
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> simulate() async {
    if (testing || sample.text.trim().isEmpty) return;
    setState(() => testing = true);
    try {
      final r = await widget.backend.simulate(widget.session, widget.brand, {
        'proposal': payload(),
        'event': {
          'kind': ai ? 'faq' : kind,
          'text': sample.text,
          'consent': consent,
          'within_window': window,
          'remaining': quota ? 5 : 0,
        },
      });
      if (mounted) setState(() => preview = r);
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => testing = false);
    }
  }

  bool get locked => saving || pending != null;
  Widget box(Widget child) => Container(
    padding: const EdgeInsets.all(15),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: const Color(0xffdfe7df)),
    ),
    child: child,
  );
  Widget field(
    TextEditingController c,
    String label,
    int limit, {
    int lines = 1,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: TextField(
      controller: c,
      maxLength: limit,
      maxLines: lines,
      readOnly: locked,
      onChanged: (_) => changed(),
      decoration: InputDecoration(labelText: label, counterText: ''),
    ),
  );
  String status(String slug) {
    final rows = legacy?['states'];
    if (rows is List) {
      for (final r in rows) {
        if (r['slug'] == slug)
          return 'Legado: ${r['status']} • ${r['runs']} execuções';
      }
    }
    return 'Legado: sem registro';
  }

  ComposerMap? get rule =>
      automations.where((a) => a['slug'] == selected).firstOrNull;
  Future<void> editRule(ComposerMap r) async {
    final keyword = TextEditingController(text: r['keyword'] as String),
        response = TextEditingController(text: r['response'] as String),
        limit = TextEditingController(text: r['limit'].toString());
    bool planned = r['planned'] == true;
    final result = await showDialog<ComposerMap>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, update) => AlertDialog(
          title: Text(_titles[r['slug']] ?? 'Regra'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Incluir na proposta'),
                  subtitle: const Text('Não ativa a automação real'),
                  value: planned,
                  onChanged: (v) => update(() => planned = v),
                ),
                TextField(
                  controller: keyword,
                  decoration: const InputDecoration(
                    labelText: 'Palavra-chave (opcional)',
                  ),
                  maxLength: 120,
                ),
                TextField(
                  controller: response,
                  decoration: const InputDecoration(
                    labelText: 'Resposta aprovada',
                  ),
                  maxLines: 3,
                  maxLength: 1000,
                ),
                TextField(
                  controller: limit,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Limite diário de teste (1–100)',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, {
                ...r,
                'planned': planned,
                'keyword': keyword.text,
                'response': response.text,
                'limit': (int.tryParse(limit.text) ?? 10).clamp(1, 100),
              }),
              child: const Text('Aplicar proposta'),
            ),
          ],
        ),
      ),
    );
    // Dialog controllers are disposed after the transition's last frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      keyword.dispose();
      response.dispose();
      limit.dispose();
    });
    if (result != null && mounted) {
      setState(() => automations[automations.indexOf(r)] = result);
      changed();
    }
  }

  Widget automationPanel() => box(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Catálogo de regras',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        const Text(
          'Estado do legado separado da sua proposta.',
          style: TextStyle(fontSize: 11, color: muted),
        ),
        for (final r in automations)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: CircleAvatar(
              backgroundColor: const Color(0xffe5f4ea),
              child: Icon(
                r['planned'] == true ? Icons.check : Icons.bolt_outlined,
                color: emerald,
              ),
            ),
            title: Text(
              _titles[r['slug']] ?? r['slug'].toString(),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              '${status(r['slug'])}\n${r['planned'] == true ? 'Incluída na proposta' : 'Ainda não planejada'}',
              style: const TextStyle(fontSize: 11),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: locked ? null : () => editRule(r),
          ),
      ],
    ),
  );
  Widget assistantPanel() => box(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Identidade e orientação',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        field(persona, 'Persona da marca', 2000, lines: 3),
        field(tone, 'Tom de voz', 120),
        field(guidelines, 'Diretrizes', 3000, lines: 3),
        field(rules, 'Regras (uma por linha)', 6000, lines: 3),
        Text('Limite de resposta: $max caracteres'),
        Slider(
          value: max.toDouble(),
          min: 50,
          max: 1000,
          divisions: 19,
          onChanged: locked
              ? null
              : (v) {
                  setState(() => max = v.round());
                  changed();
                },
        ),
        const Divider(),
        const Text(
          'Base de respostas aprovadas',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        for (final f in faq)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(f['q']),
            subtitle: Text(
              f['a'],
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: IconButton(
              tooltip: 'Remover FAQ',
              onPressed: locked
                  ? null
                  : () {
                      setState(() => faq.remove(f));
                      changed();
                    },
              icon: const Icon(Icons.delete_outline),
            ),
          ),
        TextField(
          controller: question,
          readOnly: locked,
          maxLength: 300,
          decoration: const InputDecoration(labelText: 'Pergunta frequente'),
        ),
        TextField(
          controller: answer,
          readOnly: locked,
          maxLength: 1000,
          maxLines: 2,
          decoration: const InputDecoration(labelText: 'Resposta autorizada'),
        ),
        OutlinedButton.icon(
          onPressed: locked || faq.length >= 20
              ? null
              : () {
                  if (question.text.trim().isEmpty ||
                      answer.text.trim().isEmpty)
                    return;
                  setState(
                    () => faq.add({
                      'q': question.text.trim(),
                      'a': answer.text.trim(),
                    }),
                  );
                  question.clear();
                  answer.clear();
                  changed();
                },
          icon: const Icon(Icons.add),
          label: const Text('Adicionar FAQ'),
        ),
      ],
    ),
  );
  String reason(dynamic r) => switch (r) {
    'consent_missing' => 'Sem consentimento no cenário de teste.',
    'window_closed' => 'Janela de resposta fechada.',
    'quota_exhausted' => 'Limite esgotado.',
    'keyword_no_match' => 'Palavra-chave não encontrada.',
    'matched_proposal' => 'Regra encontrada. Prévia somente.',
    'approved_faq_exact' => 'Resposta aprovada encontrada.',
    'no_approved_match' => 'Sem resposta aprovada; revisar manualmente.',
    _ => 'Revisão manual necessária.',
  };
  Widget lab() => box(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Laboratório',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        Text(
          ai
              ? 'Teste determinístico da base de respostas. Não usa IA externa.'
              : 'Cenário fictício para validar as regras, sem enviar mensagens.',
          style: const TextStyle(fontSize: 12, color: muted),
        ),
        const SizedBox(height: 8),
        if (!ai) ...[
          Wrap(
            spacing: 6,
            children: [
              for (final k in [
                ('dm', 'Direct'),
                ('comment', 'Comentário'),
                ('mention', 'Menção'),
              ])
                ChoiceChip(
                  label: Text(k.$2),
                  selected: kind == k.$1,
                  onSelected: (_) => setState(() => kind = k.$1),
                ),
            ],
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Consentimento no teste'),
            value: consent,
            onChanged: (v) => setState(() => consent = v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Dentro da janela de resposta'),
            value: window,
            onChanged: (v) => setState(() => window = v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Limite ainda disponível'),
            value: quota,
            onChanged: (v) => setState(() => quota = v),
          ),
        ],
        TextField(
          key: const Key('ig-assistant-sample'),
          controller: sample,
          maxLength: 1000,
          maxLines: 3,
          decoration: InputDecoration(
            labelText: ai ? 'Pergunta fictícia' : 'Mensagem fictícia',
          ),
        ),
        FilledButton.icon(
          onPressed: testing ? null : simulate,
          icon: const Icon(Icons.science_outlined),
          label: Text(testing ? 'Testando…' : 'Simular'),
        ),
        if (preview != null) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xffe5f4ea),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  reason(preview!['reason']),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                if (preview!['response'] != null)
                  Text(preview!['response'].toString()),
                const SizedBox(height: 4),
                const Text(
                  '0 ações externas',
                  style: TextStyle(color: emerald, fontSize: 11),
                ),
              ],
            ),
          ),
        ],
      ],
    ),
  );
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, b) => Column(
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
                'Automações e IA',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
              ),
            ),
            IconButton(
              tooltip: 'Recarregar configurações',
              onPressed: loading || saving ? null : load,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        const Text(
          'Planejamento privado • sem ativação nem consumo externo',
          style: TextStyle(color: muted, fontSize: 12),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          children: [
            ChoiceChip(
              label: const Text('Automações'),
              selected: !ai,
              showCheckmark: false,
              onSelected: (_) => setState(() {
                ai = false;
                preview = null;
              }),
            ),
            ChoiceChip(
              label: const Text('Assistente IA'),
              selected: ai,
              showCheckmark: false,
              onSelected: (_) => setState(() {
                ai = true;
                preview = null;
              }),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (loading)
          box(
            const SizedBox(
              height: 160,
              child: Center(child: CircularProgressIndicator()),
            ),
          )
        else if (legacy == null)
          box(
            Column(
              children: [
                Text(error ?? 'Laboratório indisponível.'),
                TextButton(
                  onPressed: load,
                  child: const Text('Tentar novamente'),
                ),
              ],
            ),
          )
        else ...[
          box(
            Row(
              children: [
                const Icon(Icons.shield_outlined, color: emerald),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Publicação e respostas reais bloqueadas • revisão $revision',
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (b.maxWidth >= 850)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 6,
                  child: ai ? assistantPanel() : automationPanel(),
                ),
                const SizedBox(width: 12),
                Expanded(flex: 4, child: lab()),
              ],
            )
          else ...[
            ai ? assistantPanel() : automationPanel(),
            const SizedBox(height: 12),
            lab(),
          ],
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: saving ? null : save,
            icon: const Icon(Icons.save_outlined),
            label: Text(
              saving
                  ? 'Salvando…'
                  : pending != null
                  ? 'Recuperar recibo'
                  : 'Salvar proposta',
            ),
          ),
          if (notice != null)
            Text(notice!, style: const TextStyle(color: emerald, fontSize: 12)),
          if (error != null)
            Text(
              error!,
              style: const TextStyle(color: Colors.deepOrange, fontSize: 12),
            ),
        ],
      ],
    ),
  );
}
