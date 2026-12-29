import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../design.dart';
import '../workspace/api.dart';

const quotaError = ApiFailure('Não foi possível confirmar o orçamento QA.');
const _border = Color(0xffdce7df);
const _amber = Color(0xff94621d);
int _n(JsonMap j, String k) {
  final v = j[k];
  if (v is! int || v < 0) throw quotaError;
  return v;
}

bool _id(dynamic v) => v is String && RegExp(r'^[a-f0-9]{32}$').hasMatch(v);

class QaBudget {
  QaBudget(JsonMap j)
    : period = str(j['period']),
      enabled = j['enabled'] == true,
      capacity = _n(j, 'capacity'),
      available = _n(j, 'available'),
      held = _n(j, 'held'),
      uncertain = _n(j, 'uncertain'),
      consumed = _n(j, 'consumed'),
      released = _n(j, 'released'),
      campaign = _n(j, 'campaign'),
      automation = _n(j, 'automation'),
      priorPending = _n(j, 'prior_pending') {
    if (j['synthetic'] != true ||
        j['enabled'] is! bool ||
        j['timezone'] != 'America/Fortaleza' ||
        !RegExp(r'^20[0-9]{2}-(0[1-9]|1[0-2])$').hasMatch(period) ||
        capacity < 1 ||
        capacity > 1000 ||
        campaign + automation != held + uncertain + consumed ||
        available != max(0, capacity - held - uncertain - consumed)) {
      throw quotaError;
    }
  }
  final String period;
  final bool enabled;
  final int capacity,
      available,
      held,
      uncertain,
      consumed,
      released,
      campaign,
      automation,
      priorPending;
}

class QuotaReport {
  QuotaReport(JsonMap j, String brand)
    : budget = j['budget'] == null ? null : QaBudget(object(j['budget'])),
      enabled = j['automation_enabled'] == true,
      drafts = objects(j['drafts']),
      reservations = objects(j['reservations']) {
    if (j['success'] != true ||
        j['brand_id'] != brand ||
        j['synthetic'] != true ||
        j['dispatch_enabled'] != false ||
        j['automation_enabled'] is! bool ||
        j['drafts'] is! List ||
        j['reservations'] is! List ||
        drafts.length != (j['drafts'] as List).length ||
        reservations.length != (j['reservations'] as List).length ||
        drafts.length > 100 ||
        reservations.length > 40 ||
        (enabled && budget?.enabled != true) ||
        drafts.any(
          (d) =>
              !_id(d['id']) ||
              _n(d, 'version') < 1 ||
              _n(d, 'seq') < 1 ||
              d['title'] is! String,
        ) ||
        reservations.any(
          (r) =>
              !_id(r['operation_id']) ||
              !_id(r['source_id']) ||
              _n(r, 'source_version') < 1 ||
              _n(r, 'seq') < 1 ||
              ![
                'held',
                'uncertain',
                'consumed',
                'released',
              ].contains(r['state']) ||
              !RegExp(
                r'^20[0-9]{2}-(0[1-9]|1[0-2])$',
              ).hasMatch(str(r['period'])) ||
              (r['state'] == 'consumed') != (r['receipt'] is String),
        ) ||
        reservations.map((r) => r['operation_id']).toSet().length !=
            reservations.length ||
        drafts.map((r) => r['id']).toSet().length != drafts.length) {
      throw quotaError;
    }
  }
  final QaBudget? budget;
  final bool enabled;
  final List<JsonMap> drafts, reservations;
}

abstract interface class QuotaBackend {
  Future<QuotaReport> read(Session session, String brand);
  Future<QuotaReport> command(Session session, String brand, JsonMap body);
}

class HttpQuotaBackend implements QuotaBackend {
  HttpQuotaBackend(this.client, this.origin);
  final http.Client client;
  final Uri origin;
  Future<QuotaReport> _request(
    Session s,
    String brand,
    String path,
    JsonMap body,
  ) async {
    if (!RegExp(r'^[A-Za-z0-9_-]{1,80}$').hasMatch(brand)) throw quotaError;
    try {
      final req =
          http.Request('POST', origin.resolve('/api/operations-native/$path'))
            ..followRedirects = false
            ..headers.addAll({
              'Authorization': 'Bearer ${s.token}',
              'x-brand-id': brand,
              'Content-Type': 'application/json',
              'Accept': 'application/json',
              'Cache-Control': 'no-store',
            })
            ..body = jsonEncode(body);
      final res = await http.Response.fromStream(
        await client.send(req).timeout(const Duration(seconds: 18)),
      ).timeout(const Duration(seconds: 10));
      if (res.bodyBytes.length > 100000) throw quotaError;
      final j = object(jsonDecode(utf8.decode(res.bodyBytes)));
      if (res.statusCode != 200) {
        throw ApiFailure(switch (j['error']) {
          'qa_quota_exhausted' =>
            'Limite fictício atingido. Nenhuma nova tentativa.',
          'qa_quota_review_required' =>
            'Canal, consentimento QA ou versão mudou. Atualize a revisão.',
          'quota_pending_confirmation' =>
            'Resultado incerto. Não há autorização para repetir.',
          _ => quotaError.message,
        }, status: res.statusCode);
      }
      return QuotaReport(j, brand);
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw quotaError;
    }
  }

  @override
  Future<QuotaReport> read(Session session, String brand) =>
      _request(session, brand, 'quota', {});
  @override
  Future<QuotaReport> command(Session session, String brand, JsonMap body) =>
      _request(session, brand, 'quota-automation', body);
}

class QuotaOverview extends StatelessWidget {
  const QuotaOverview({super.key, required this.budget, this.onOpen});
  final QaBudget budget;
  final VoidCallback? onOpen;
  @override
  Widget build(BuildContext context) {
    final b = budget;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xffedf5ef),
        border: Border.all(color: _border),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.account_balance_wallet_outlined, color: emerald),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Orçamento compartilhado · QA',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              if (!b.enabled)
                const Text(
                  'Pausado',
                  style: TextStyle(color: _amber, fontSize: 12),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '${b.available} de ${b.capacity} disponíveis',
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 22),
          ),
          const SizedBox(height: 7),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: (1 - b.available / b.capacity).clamp(0, 1).toDouble(),
              minHeight: 8,
              color: emerald,
              backgroundColor: Colors.white,
            ),
          ),
          if (onOpen != null) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: onOpen,
                icon: const Icon(Icons.tune),
                label: const Text('Abrir laboratório de reservas'),
              ),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 12,
            runSpacing: 6,
            children: [
              _metric('Reservados', b.held),
              _metric('Incertos', b.uncertain),
              _metric('Aceites QA', b.consumed),
              _metric('Liberados', b.released),
            ],
          ),
          const Divider(height: 22),
          Text(
            'Campanhas: ${b.campaign}  •  Automações: ${b.automation}',
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
          ),
          const SizedBox(height: 4),
          Text(
            '${b.period} · Fortaleza • ${b.priorPending} pendências anteriores',
            style: const TextStyle(color: muted, fontSize: 12),
          ),
          const SizedBox(height: 5),
          const Text(
            'Capacidade fictícia, não saldo real do WhatsApp.',
            style: TextStyle(color: muted, fontSize: 11),
          ),
        ],
      ),
    );
  }

  Widget _metric(String label, int value) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        '$value',
        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
      ),
      Text(label, style: const TextStyle(color: muted, fontSize: 11)),
    ],
  );
}

class QuotaDialog extends StatefulWidget {
  const QuotaDialog({
    super.key,
    required this.api,
    required this.session,
    required this.brand,
  });
  final QuotaBackend api;
  final Session session;
  final String brand;
  @override
  State<QuotaDialog> createState() => _QuotaDialogState();
}

class _QuotaDialogState extends State<QuotaDialog> {
  QuotaReport? report;
  String? error;
  bool busy = true;
  String? selected;
  JsonMap? pending;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      busy = true;
      error = null;
      report = null;
    });
    try {
      final r = await widget.api.read(widget.session, widget.brand);
      if (mounted) {
        setState(() {
          report = r;
          if (!r.drafts.any((d) => d['id'] == selected)) {
            selected = r.drafts.firstOrNull?['id'] as String?;
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is ApiFailure ? e.message : quotaError.message,
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String _op() {
    final r = Random.secure();
    return List.generate(
      16,
      (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  Future<void> execute(JsonMap body) async {
    setState(() {
      busy = true;
      error = null;
      pending = body;
    });
    try {
      final r = await widget.api.command(widget.session, widget.brand, body);
      if (mounted) {
        setState(() {
          report = r;
          pending = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          error = e is ApiFailure ? e.message : quotaError.message;
          report = null;
          // A definitive conflict did not produce a receipt; other failures retain exact command.
          if (e is ApiFailure && [400, 403, 404, 409].contains(e.status)) {
            pending = null;
          }
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> confirm(JsonMap body, String label) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(label),
        content: const Text(
          'Ação manual para um ator e um canal fictícios. Não envia mensagens nem executa a automação real.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirmar QA'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) await execute(body);
  }

  JsonMap payload(String op, String id, int v, String action) => {
    'operation_id': op,
    'draft_id': id,
    'version': v,
    'action': action,
    'confirm': true,
  };
  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context),
        mobile = size.width < 600,
        wide = size.width >= 1080,
        r = report,
        b = r?.budget;
    return Dialog(
      insetPadding: mobile ? EdgeInsets.zero : const EdgeInsets.all(24),
      backgroundColor: const Color(0xfff9fbf9),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(mobile ? 0 : 24),
      ),
      child: SizedBox(
        width: wide
            ? 1050
            : mobile
            ? size.width
            : 700,
        height: mobile ? size.height : size.height * .9,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 10, 12),
              child: Row(
                children: [
                  const Icon(
                    Icons.account_balance_wallet_outlined,
                    color: emerald,
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Laboratório de reservas',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 20,
                          ),
                        ),
                        Text(
                          'Campanhas + automações · ambiente fictício',
                          style: TextStyle(color: muted, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Fechar reservas',
                    onPressed: busy ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: busy
                  ? const Center(child: CircularProgressIndicator())
                  : error != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.info_outline,
                              color: _amber,
                              size: 40,
                            ),
                            const SizedBox(height: 12),
                            Text(error!, textAlign: TextAlign.center),
                            const SizedBox(height: 10),
                            if (pending != null)
                              FilledButton(
                                onPressed: () => execute(pending!),
                                child: const Text('Consultar mesma operação'),
                              ),
                            TextButton(
                              onPressed: load,
                              child: const Text('Atualizar reservas'),
                            ),
                          ],
                        ),
                      ),
                    )
                  : b == null
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(20),
                        child: Text(
                          'Laboratório ainda não habilitado para esta organização.',
                        ),
                      ),
                    )
                  : wide
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 370,
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.all(18),
                            child: QuotaOverview(budget: b),
                          ),
                        ),
                        const VerticalDivider(width: 1),
                        Expanded(
                          child: ListView(
                            padding: const EdgeInsets.all(18),
                            children: contents(r!),
                          ),
                        ),
                      ],
                    )
                  : ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        QuotaOverview(budget: b),
                        const SizedBox(height: 16),
                        ...contents(r!),
                      ],
                    ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  const Icon(Icons.lock_outline, color: muted, size: 16),
                  const SizedBox(width: 7),
                  const Expanded(
                    child: Text(
                      'Envio real bloqueado',
                      style: TextStyle(color: muted, fontSize: 12),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: busy ? null : load,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Atualizar'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> contents(QuotaReport r) {
    final d = r.drafts.where((x) => x['id'] == selected).firstOrNull;
    return [
      if (pending != null) ...[
        const Text(
          'Uma operação ainda precisa de confirmação.',
          style: TextStyle(color: _amber),
        ),
        OutlinedButton(
          onPressed: () => execute(pending!),
          child: const Text('Consultar mesma operação'),
        ),
        const SizedBox(height: 12),
      ],
      const Text(
        'Reserva de automação',
        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: 6),
      const Text(
        'Selecione uma revisão salva. A primeira etapa WhatsApp usa o ator QA 1 e divide a capacidade com as campanhas.',
        style: TextStyle(color: muted, fontSize: 12),
      ),
      const SizedBox(height: 12),
      if (r.drafts.isEmpty)
        const Text('Nenhuma revisão ativa com etapa WhatsApp disponível.'),
      if (r.drafts.isNotEmpty)
        DropdownButtonFormField<String>(
          initialValue: d?['id'] as String?,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Revisão salva',
            border: OutlineInputBorder(),
          ),
          items: r.drafts
              .map(
                (x) => DropdownMenuItem(
                  value: x['id'] as String,
                  child: Text(
                    '${x['title']} · v${x['version']}',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              )
              .toList(),
          onChanged: (v) => setState(() => selected = v),
        ),
      if (d != null) ...[
        const SizedBox(height: 8),
        Text(
          'Etapa ${d['seq']} • WhatsApp • Ator QA 1',
          style: const TextStyle(color: muted, fontSize: 12),
        ),
      ],
      const SizedBox(height: 10),
      if (!r.enabled)
        const Text(
          'Habilite o canal e o consentimento fictícios na fila integrada.',
          style: TextStyle(color: _amber, fontSize: 12),
        ),
      FilledButton.icon(
        onPressed:
            r.enabled && d != null && r.budget!.available > 0 && pending == null
            ? () => confirm(
                payload(
                  _op(),
                  d['id'] as String,
                  d['version'] as int,
                  'reserve',
                ),
                'Reservar uma tentativa QA?',
              )
            : null,
        icon: const Icon(Icons.add_task),
        label: const Text('Reservar tentativa QA'),
      ),
      const SizedBox(height: 20),
      const Text(
        'Histórico de reservas de automação',
        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: 8),
      if (r.reservations.isEmpty)
        const Text(
          'Ainda não há reservas fictícias.',
          style: TextStyle(color: muted),
        ),
      for (final x in r.reservations) card(x, r),
    ];
  }

  Widget card(JsonMap x, QuotaReport r) {
    final state = x['state'],
        id = x['source_id'] as String,
        version = x['source_version'] as int,
        op = x['operation_id'] as String;
    final title =
        r.drafts
            .where((d) => d['id'] == id && d['version'] == version)
            .firstOrNull?['title'] ??
        'Revisão anterior';
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: _border),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '$title · v$version',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              Text(
                switch (state) {
                  'held' => 'Reservada',
                  'uncertain' => 'Incerta',
                  'consumed' => 'Aceite QA',
                  _ => 'Liberada',
                },
                style: TextStyle(
                  color: state == 'uncertain' ? _amber : emerald,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${x['period']} • etapa ${x['seq']} • ${op.substring(0, 8)}',
            style: const TextStyle(color: muted, fontSize: 12),
          ),
          if (state == 'consumed')
            Text(
              'Recibo ${x['receipt']}',
              style: const TextStyle(color: muted, fontSize: 11),
            ),
          if (state == 'released')
            Text(switch (x['release_reason']) {
              'period_changed' => 'Novo mês: faça uma nova reserva.',
              'authorization_changed' =>
                'Revisão ou autorização mudou antes do aceite.',
              _ => 'Liberada sem tentativa.',
            }, style: const TextStyle(color: muted, fontSize: 12)),
          if (state == 'uncertain')
            const Text(
              'Sem prova de não tentativa. Não repetir.',
              style: TextStyle(color: _amber, fontSize: 12),
            ),
          if (state == 'held')
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                OutlinedButton(
                  onPressed: pending != null
                      ? null
                      : () => confirm(
                          payload(op, id, version, 'accept'),
                          'Confirmar aceite fictício?',
                        ),
                  child: const Text('Aceite QA'),
                ),
                TextButton(
                  onPressed: pending != null
                      ? null
                      : () => confirm(
                          payload(op, id, version, 'release'),
                          'Liberar sem tentativa?',
                        ),
                  child: const Text('Liberar'),
                ),
                TextButton(
                  onPressed: pending != null
                      ? null
                      : () => confirm(
                          payload(op, id, version, 'uncertain'),
                          'Simular resultado incerto?',
                        ),
                  child: const Text('Marcar incerta'),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
