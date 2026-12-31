import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../design.dart';
import '../workspace/api.dart';
import 'quota.dart';
import 'worker.dart';

const _bad = ApiFailure('Diagnóstico indisponível. Atualize para confirmar.');
const _red = Color(0xff9e4943),
    _amber = Color(0xff94621d),
    _border = Color(0xffdce7df);
const _campaignIds = [
  'campaign_planning',
  'audience_sources',
  'sender_record',
  'queue_configuration',
  'queue_reconciliation',
  'queue_receipts',
  'legacy_campaigns',
];
const _automationIds = [
  'automation_editor',
  'automation_replay',
  'legacy_automations',
];
const _pilotIds = [
  'trusted_consent',
  'official_sender',
  'shared_budget',
  'worker',
  'callback',
  'rollback',
];
const _titles = {
  'campaign_planning': 'Planejamentos e alcance',
  'audience_sources': 'Provas e listas de bloqueio',
  'sender_record': 'Canal registrado',
  'queue_configuration': 'Laboratório integrado',
  'queue_reconciliation': 'Confirmações pendentes',
  'queue_receipts': 'Recibos do laboratório',
  'legacy_campaigns': 'Campanhas no motor anterior',
  'automation_editor': 'Editor de regras',
  'automation_replay': 'Laboratório de automações',
  'legacy_automations': 'Automações no motor anterior',
  'trusted_consent': 'Consentimento verificável',
  'official_sender': 'Autorização oficial do canal',
  'shared_budget': 'Limite compartilhado',
  'worker': 'Processamento nativo',
  'callback': 'Retornos oficiais',
  'rollback': 'Homologação e reversão',
};
const _reasons = {
  'enabled':
      'Estrutura, flag de QA e organização conferidos. Não é autorização de envio.',
  'schema_missing': 'Fonte ou estrutura obrigatória ainda não confirmada.',
  'flag_disabled': 'O recurso de QA está desabilitado nesta instalação.',
  'not_enrolled': 'A organização não está habilitada no piloto de QA.',
  'connected_record':
      'Registro local conectado, com formato de número reconhecido. Sem consulta ao provedor.',
  'no_connected_record':
      'Nenhuma conexão local com formato elegível encontrada.',
  'unresolved_attempts':
      'Há tentativas reservadas, incertas ou falhas a reconciliar. Não repetir sem prova.',
  'no_pending_qa':
      'Não há pendências nas filas integradas verificadas; existem recibos fictícios.',
  'no_qa_receipts':
      'Nenhum recibo de aceite fictício encontrado. Ainda não há evidência de execução.',
  'fake_receipts':
      'Aceites registrados pela fila fictícia. Não são entregas a clientes.',
  'legacy_active':
      'Há registros ativos ou programados no motor de origem. Revisar concorrência e isolamento antes do piloto.',
  'no_active_rows':
      'Nenhum registro ativo encontrado no escopo consultado. Não comprova parada de workers.',
  'replay_not_persisted':
      'O replay existe, mas seu resultado não é persistido como prova por versão.',
  'trusted_ingress_missing':
      'Falta registrar e verificar a decisão real do destinatário, inclusive retirada. O ensaio não concede permissão real.',
  'official_sender_unverified':
      'Validar conta, remetente, permissões e prova de titularidade na integração oficial.',
  'shared_quota_missing':
      'O orçamento fictício é separado. Falta comprovar capacidade e consumo reais do canal.',
  'native_worker_missing':
      'A fila e o replay atuais são ensaios. Falta worker nativo controlado, deduplicação e interrupção verificadas em ambiente real.',
  'official_callback_missing':
      'Falta receber e verificar retornos oficiais e reconciliá-los com tentativa e conta exatas.',
  'staging_rollback_unverified':
      'Falta comprovar instalação, migrações, concorrência multi-conexão, parada e reversão em homologação.',
};
const _sources = {
  'configuration': 'Configuração / schema',
  'qa': 'Registro fictício',
  'legacy': 'Registro do motor anterior',
  'implementation': 'Requisito da versão',
};
const _counterLabels = {
  'campaign_planning': 'Planos ativos com alcance',
  'sender_record': 'Conexões locais elegíveis',
  'queue_configuration': 'Filas integradas',
  'queue_reconciliation': 'Tentativas pendentes QA',
  'queue_receipts': 'Aceites QA',
  'legacy_campaigns': 'Campanhas em curso ou agendadas',
  'automation_editor': 'Projetos com revisões',
  'legacy_automations': 'Regras e modelos ativos',
};
const _validReasons = {
  'campaign_planning': [
    'enabled',
    'schema_missing',
    'flag_disabled',
    'not_enrolled',
  ],
  'audience_sources': [
    'enabled',
    'schema_missing',
    'flag_disabled',
    'not_enrolled',
  ],
  'sender_record': [
    'connected_record',
    'no_connected_record',
    'schema_missing',
  ],
  'queue_configuration': [
    'enabled',
    'schema_missing',
    'flag_disabled',
    'not_enrolled',
  ],
  'queue_reconciliation': [
    'unresolved_attempts',
    'no_pending_qa',
    'no_qa_receipts',
    'schema_missing',
  ],
  'queue_receipts': ['fake_receipts', 'no_qa_receipts', 'schema_missing'],
  'legacy_campaigns': ['legacy_active', 'no_active_rows', 'schema_missing'],
  'automation_editor': [
    'enabled',
    'schema_missing',
    'flag_disabled',
    'not_enrolled',
  ],
  'automation_replay': ['replay_not_persisted'],
  'legacy_automations': ['legacy_active', 'no_active_rows', 'schema_missing'],
  'trusted_consent': ['trusted_ingress_missing'],
  'official_sender': ['official_sender_unverified'],
  'shared_budget': ['shared_quota_missing'],
  'worker': ['native_worker_missing'],
  'callback': ['official_callback_missing'],
  'rollback': ['staging_rollback_unverified'],
};
String _expectedState(String reason) => switch (reason) {
  'enabled' ||
  'connected_record' ||
  'no_pending_qa' ||
  'fake_receipts' ||
  'no_active_rows' => 'observed',
  'schema_missing' ||
  'no_qa_receipts' ||
  'replay_not_persisted' ||
  'staging_rollback_unverified' => 'unknown',
  _ => 'blocked',
};
String _expectedEvidence(String id) => switch (id) {
  'campaign_planning' ||
  'audience_sources' ||
  'queue_configuration' ||
  'automation_editor' => 'configuration',
  'queue_reconciliation' || 'queue_receipts' || 'automation_replay' => 'qa',
  'sender_record' || 'legacy_campaigns' || 'legacy_automations' => 'legacy',
  _ => 'implementation',
};

class ReadinessCheck {
  ReadinessCheck(JsonMap j)
    : id = str(j['id']),
      area = str(j['area']),
      state = str(j['state']),
      evidence = str(j['evidence']),
      reason = str(j['reason']),
      count = j['count'] is int ? j['count'] as int : null,
      more = j['more'] == true,
      action = j['action'] as String? {
    final expectedArea = _campaignIds.contains(id)
        ? 'campaigns'
        : _automationIds.contains(id)
        ? 'automations'
        : 'pilot';
    final expectedAction = expectedArea == 'pilot' || id == 'sender_record'
        ? null
        : expectedArea;
    if (!_titles.containsKey(id) ||
        area != expectedArea ||
        !(_validReasons[id]?.contains(reason) ?? false) ||
        state != _expectedState(reason) ||
        evidence != _expectedEvidence(id) ||
        action != expectedAction ||
        j['more'] is! bool ||
        (j['count'] != null && j['count'] is! int) ||
        (count != null &&
            (count! < 0 || count! > 200 || !_counterLabels.containsKey(id))) ||
        (more && count != 200)) {
      throw _bad;
    }
    if ([
          'connected_record',
          'no_connected_record',
          'unresolved_attempts',
          'no_pending_qa',
          'fake_receipts',
          'legacy_active',
          'no_active_rows',
        ].contains(reason) &&
        count == null) {
      throw _bad;
    }
    if ([
          'connected_record',
          'unresolved_attempts',
          'fake_receipts',
          'legacy_active',
        ].contains(reason) &&
        (count ?? 0) == 0) {
      throw _bad;
    }
    if ([
          'no_connected_record',
          'no_pending_qa',
          'no_active_rows',
        ].contains(reason) &&
        count != 0) {
      throw _bad;
    }
  }
  final String id, area, state, evidence, reason;
  final int? count;
  final bool more;
  final String? action;
  String get title => _titles[id]!;
  String get explanation => _reasons[reason]!;
  Color get color => state == 'observed'
      ? emerald
      : state == 'blocked'
      ? _red
      : _amber;
  String get label => state == 'observed'
      ? 'Conferido'
      : state == 'blocked'
      ? 'Bloqueio'
      : 'Não comprovado';
  IconData get icon => state == 'observed'
      ? Icons.check_circle_outline
      : state == 'blocked'
      ? Icons.lock_outline
      : Icons.help_outline;
}

class ReadinessReport {
  ReadinessReport(JsonMap j, String brand)
    : checkedAt = DateTime.tryParse(str(j['checked_at'])),
      campaigns = object(j['modules'])['campaigns'] == true,
      automations = object(j['modules'])['automations'] == true,
      monthlyLimit = j['monthly_plan_limit'] is int
          ? j['monthly_plan_limit'] as int
          : null,
      qaBudget = j['qa_budget'] == null
          ? null
          : QaBudget(object(j['qa_budget'])),
      checks = objects(j['checks']).map(ReadinessCheck.new).toList() {
    final expected = {
      if (campaigns) ..._campaignIds,
      if (automations) ..._automationIds,
      ..._pilotIds,
    };
    if (j['success'] != true ||
        j['brand_id'] != brand ||
        j['mode'] != 'read_only_preflight' ||
        j['dispatch_enabled'] != false ||
        j['pilot_ready'] != false ||
        j['shared_usage_verified'] != false ||
        checkedAt == null ||
        (!campaigns && !automations) ||
        object(j['modules'])['campaigns'] is! bool ||
        object(j['modules'])['automations'] is! bool ||
        j['checks'] is! List ||
        (j['checks'] as List).length != checks.length ||
        checks.length != expected.length ||
        checks.map((x) => x.id).toSet().length != expected.length ||
        checks.any((x) => !expected.contains(x.id)) ||
        (j['monthly_plan_limit'] != null && monthlyLimit == null) ||
        (monthlyLimit != null && (!campaigns || monthlyLimit! < -1)) ||
        (qaBudget != null && (!campaigns || !automations))) {
      throw _bad;
    }
  }
  final DateTime? checkedAt;
  final bool campaigns, automations;
  final int? monthlyLimit;
  final QaBudget? qaBudget;
  final List<ReadinessCheck> checks;
  int count(String state) => checks.where((c) => c.state == state).length;
}

abstract interface class ReadinessBackend {
  Future<ReadinessReport> report(Session session, String brand);
}

class HttpReadinessBackend implements ReadinessBackend {
  HttpReadinessBackend({required this.client, required this.origin}) {
    if (origin.userInfo.isNotEmpty ||
        origin.hasQuery ||
        origin.hasFragment ||
        !['', '/'].contains(origin.path) ||
        !(origin.scheme == 'https' ||
            origin.scheme == 'http' &&
                ['localhost', '127.0.0.1'].contains(origin.host))) {
      throw ArgumentError('Origem inválida');
    }
  }
  final http.Client client;
  final Uri origin;
  @override
  Future<ReadinessReport> report(Session session, String brand) async {
    if (!RegExp(r'^[A-Za-z0-9_-]{1,80}$').hasMatch(brand)) {
      throw _bad;
    }
    try {
      final req =
          http.Request(
              'POST',
              origin.resolve('/api/operations-native/readiness'),
            )
            ..followRedirects = false
            ..headers.addAll({
              'Authorization': 'Bearer ${session.token}',
              'x-brand-id': brand,
              'Accept': 'application/json',
              'Content-Type': 'application/json',
              'Cache-Control': 'no-store',
            })
            ..body = '{}';
      final res = await http.Response.fromStream(
        await client.send(req).timeout(const Duration(seconds: 18)),
      ).timeout(const Duration(seconds: 10));
      if (res.statusCode != 200 || res.bodyBytes.length > 65000) {
        throw ApiFailure(
          res.statusCode == 401
              ? 'Sua sessão expirou.'
              : res.statusCode == 403
              ? 'Diagnóstico não autorizado para esta organização.'
              : _bad.message,
          status: res.statusCode,
        );
      }
      return ReadinessReport(
        object(jsonDecode(utf8.decode(res.bodyBytes))),
        brand,
      );
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw _bad;
    }
  }
}

class ReadinessEntry extends StatelessWidget {
  const ReadinessEntry({super.key, required this.onTap});
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Material(
    color: const Color(0xffe5f1e8),
    borderRadius: BorderRadius.circular(14),
    child: InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: const Padding(
        padding: EdgeInsets.all(13),
        child: Row(
          children: [
            Icon(Icons.health_and_safety_outlined, color: emerald, size: 24),
            SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Prontidão operacional',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                  SizedBox(height: 3),
                  Text(
                    'Verificar requisitos do piloto',
                    style: TextStyle(fontSize: 12, color: muted),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, color: emerald),
          ],
        ),
      ),
    ),
  );
}

Future<String?> openReadiness(
  BuildContext context, {
  required ReadinessBackend api,
  required Session session,
  required String brand,
  required String brandName,
  required String originArea,
}) => showDialog<String>(
  context: context,
  builder: (_) => ReadinessDialog(
    api: api,
    session: session,
    brand: brand,
    brandName: brandName,
    originArea: originArea,
  ),
);

class ReadinessDialog extends StatefulWidget {
  const ReadinessDialog({
    super.key,
    required this.api,
    required this.session,
    required this.brand,
    required this.brandName,
    this.originArea = 'campaigns',
  });
  final ReadinessBackend api;
  final Session session;
  final String brand, brandName, originArea;
  @override
  State<ReadinessDialog> createState() => _ReadinessDialogState();
}

class _ReadinessDialogState extends State<ReadinessDialog> {
  ReadinessReport? report;
  String? error;
  bool loading = true;
  int generation = 0;
  String filter = 'all', area = 'all';
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final g = ++generation;
    setState(() {
      loading = true;
      error = null;
      report = null;
    });
    try {
      final r = await widget.api.report(widget.session, widget.brand);
      if (mounted && g == generation) {
        setState(() => report = r);
      }
    } catch (e) {
      if (mounted && g == generation) {
        setState(() => error = e is ApiFailure ? e.message : _bad.message);
      }
    } finally {
      if (mounted && g == generation) {
        setState(() => loading = false);
      }
    }
  }

  Widget badge(String label, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .10),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      label,
      style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 11),
    ),
  );
  Widget stat(String label, int n, Color color) => Expanded(
    child: Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .07),
        borderRadius: BorderRadius.circular(13),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$n',
            style: TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
          Text(
            label,
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    ),
  );
  Widget summary(ReadinessReport r, {bool compact = false}) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: const Color(0xff183d2e),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.lock_outline, color: Colors.white, size: 23),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Piloto real bloqueado',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 19,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 9),
            const Text(
              'O diagnóstico verifica registros e estruturas, mas não autoriza execução real.',
              style: TextStyle(color: Color(0xffc9e3d2), fontSize: 13),
            ),
            const SizedBox(height: 14),
            Text(
              widget.brandName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
                fontSize: 12,
              ),
            ),
            Text(
              'Conferido em ${_date(r.checkedAt!)}',
              style: const TextStyle(color: Color(0xffc9e3d2), fontSize: 11),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          stat('Conferidos', r.count('observed'), emerald),
          const SizedBox(width: 7),
          stat('Bloqueios', r.count('blocked'), _red),
          const SizedBox(width: 7),
          stat('Sem prova', r.count('unknown'), _amber),
        ],
      ),
      const SizedBox(height: 12),
      Container(
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          border: Border.all(color: _border),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.speed_outlined, color: emerald),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Orçamento de disparos',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              r.monthlyLimit == null
                  ? (r.campaigns
                        ? 'Não confirmado'
                        : 'Sem acesso ao plano de campanhas')
                  : r.monthlyLimit == -1
                  ? 'Sem teto no plano'
                  : '${r.monthlyLimit} / mês',
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 22),
            ),
            const SizedBox(height: 4),
            const Text(
              'Limite contratual. Consumo e reserva compartilhados não verificados.',
              style: TextStyle(color: muted, fontSize: 12),
            ),
          ],
        ),
      ),
      if (r.qaBudget != null && widget.api is HttpReadinessBackend) ...[
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            icon: const Icon(Icons.hub_outlined),
            label: const Text('Fila de execução QA'),
            onPressed: () async {
              final backend = widget.api as HttpReadinessBackend;
              await showDialog<void>(
                context: context,
                barrierDismissible: false,
                builder: (_) => WorkerDialog(
                  api: HttpWorkerBackend(backend.client, backend.origin),
                  session: widget.session,
                  brand: widget.brand,
                ),
              );
              if (mounted) await load();
            },
          ),
        ),
      ],
      if (r.qaBudget != null) ...[
        const SizedBox(height: 12),
        QuotaOverview(
          budget: r.qaBudget!,
          onOpen: widget.api is HttpReadinessBackend
              ? () async {
                  final api = widget.api as HttpReadinessBackend;
                  await showDialog<void>(
                    context: context,
                    barrierDismissible: false,
                    builder: (_) => QuotaDialog(
                      api: HttpQuotaBackend(api.client, api.origin),
                      session: widget.session,
                      brand: widget.brand,
                    ),
                  );
                  if (mounted) await load();
                }
              : null,
        ),
      ],
      if (!compact) ...[
        const SizedBox(height: 12),
        const Text(
          'O que falta para o piloto',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 7),
        for (final e in [
          ('01', 'Identidade, consentimento e canal oficial'),
          ('02', 'Orçamento, fila e retorno verificado'),
          ('03', 'Homologação, parada e reversão'),
        ])
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                badge(e.$1, emerald),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    e.$2,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    ],
  );
  String _date(DateTime at) {
    final d = at.toLocal();
    String f(int n) => n.toString().padLeft(2, '0');
    return '${f(d.day)}/${f(d.month)} ${f(d.hour)}:${f(d.minute)}';
  }

  Widget check(ReadinessCheck c) => Container(
    margin: const EdgeInsets.only(bottom: 9),
    padding: const EdgeInsets.all(13),
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: _border),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(c.icon, color: c.color, size: 21),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                c.title,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 14,
                ),
              ),
            ),
            const SizedBox(width: 6),
            badge(c.label, c.color),
          ],
        ),
        const SizedBox(height: 7),
        Text(c.explanation, style: const TextStyle(fontSize: 12, height: 1.35)),
        const SizedBox(height: 8),
        Text(
          'Fonte: ${_sources[c.evidence]}',
          style: const TextStyle(fontSize: 11, color: muted),
        ),
        if (c.count != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              '${c.count}${c.more ? '+' : ''} · ${_counterLabels[c.id]}',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: emerald,
              ),
            ),
          ),
        if (c.action != null)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: () => Navigator.pop(
                context,
                c.id == 'legacy_campaigns'
                    ? 'campaign_history'
                    : c.id == 'legacy_automations'
                    ? 'automation_history'
                    : c.action,
              ),
              icon: const Icon(Icons.arrow_forward, size: 16),
              label: Text(
                c.action == 'campaigns'
                    ? (widget.originArea != 'campaigns'
                          ? 'Abrir campanhas'
                          : c.id == 'legacy_campaigns'
                          ? 'Abrir histórico'
                          : 'Abrir planejamentos')
                    : (widget.originArea == 'automations' &&
                              c.id != 'legacy_automations'
                          ? 'Abrir editor'
                          : 'Abrir automações'),
              ),
            ),
          ),
      ],
    ),
  );
  Widget checklist(ReadinessReport r) {
    final areas = [
      ('all', 'Todas'),
      if (r.campaigns) ('campaigns', 'Campanhas'),
      if (r.automations) ('automations', 'Automações'),
      ('pilot', 'Piloto real'),
    ];
    final states = [
      ('all', 'Tudo'),
      ('blocked', 'Bloqueios'),
      ('unknown', 'Sem prova'),
      ('observed', 'Conferidos'),
    ];
    final selected = r.checks
        .where(
          (c) =>
              (area == 'all' || area == c.area) &&
              (filter == 'all' || filter == c.state),
        )
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Conferência por área',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 5),
        const Text(
          'Somente leitura, sem conexões ou envios.',
          style: TextStyle(fontSize: 12, color: muted),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 5,
          children: [
            for (final e in areas)
              ChoiceChip(
                label: Text(e.$2),
                selected: area == e.$1,
                onSelected: (_) => setState(() => area = e.$1),
              ),
          ],
        ),
        const SizedBox(height: 7),
        Wrap(
          spacing: 6,
          runSpacing: 5,
          children: [
            for (final e in states)
              ChoiceChip(
                label: Text(e.$2),
                selected: filter == e.$1,
                onSelected: (_) => setState(() => filter = e.$1),
              ),
          ],
        ),
        const SizedBox(height: 14),
        if (selected.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Text('Nenhuma verificação neste filtro.'),
          ),
        for (final key in ['campaigns', 'automations', 'pilot'])
          if (selected.any((x) => x.area == key)) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 8, top: 6),
              child: Text(
                key == 'campaigns'
                    ? 'Campanhas'
                    : key == 'automations'
                    ? 'Automações'
                    : 'Passagem para piloto real',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: muted,
                ),
              ),
            ),
            for (final c in selected.where((x) => x.area == key)) check(c),
          ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width,
        height = MediaQuery.sizeOf(context).height;
    final mobile = width < 600, wide = width >= 1160;
    final r = report;
    return Dialog(
      backgroundColor: const Color(0xfff9fbf9),
      insetPadding: mobile ? EdgeInsets.zero : const EdgeInsets.all(24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(mobile ? 0 : 24),
      ),
      child: SizedBox(
        width: wide
            ? 1100
            : mobile
            ? width
            : 700,
        height: mobile ? height : height * .90,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(17, 15, 9, 13),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: const Color(0xffe5f1e8),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(
                      Icons.health_and_safety_outlined,
                      color: emerald,
                    ),
                  ),
                  const SizedBox(width: 11),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Prontidão operacional',
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          'Campanhas e automações',
                          style: TextStyle(color: muted, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Fechar diagnóstico',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: loading
                  ? const Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircularProgressIndicator(),
                          SizedBox(height: 14),
                          Text('Conferindo evidências…'),
                        ],
                      ),
                    )
                  : error != null || r == null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(25),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.gpp_bad_outlined,
                              color: _amber,
                              size: 48,
                            ),
                            const SizedBox(height: 12),
                            const Text(
                              'Diagnóstico não confirmado',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 18,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              error ?? _bad.message,
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 8),
                            const Text(
                              'O piloto permanece bloqueado.',
                              style: TextStyle(
                                color: _red,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  : wide
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 345,
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.all(17),
                            child: summary(r),
                          ),
                        ),
                        const VerticalDivider(width: 1),
                        Expanded(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.all(17),
                            child: checklist(r),
                          ),
                        ),
                      ],
                    )
                  : SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          summary(r, compact: mobile),
                          const SizedBox(height: 20),
                          checklist(r),
                        ],
                      ),
                    ),
            ),
            const Divider(height: 1),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 9,
                ),
                child: Row(
                  children: [
                    const Icon(Icons.lock_outline, size: 16, color: muted),
                    const SizedBox(width: 5),
                    const Expanded(
                      child: Text(
                        'Consulta · sem disparo',
                        style: TextStyle(fontSize: 11, color: muted),
                      ),
                    ),
                    Flexible(
                      flex: mobile ? 3 : 1,
                      child: OutlinedButton.icon(
                        onPressed: loading ? null : load,
                        icon: const Icon(Icons.refresh, size: 17),
                        label: const Text(
                          'Atualizar diagnóstico',
                          maxLines: 2,
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
