import 'package:flutter/material.dart';
import '../backend.dart';
import '../workspace/api.dart';
import 'api.dart';

const _ink = Color(0xff193d32),
    _green = Color(0xff16764c),
    _paper = Color(0xfff4f8f5),
    _line = Color(0xffdce8df),
    _amber = Color(0xff95601f);
Future<void> openSandboxStatus(
  BuildContext context, {
  required SandboxStatusBackend api,
  required Session session,
  required String brand,
  required SandboxRun run,
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => LayoutBuilder(
    builder: (ctx, b) {
      final child = SandboxStatusDialog(
        api: api,
        session: session,
        brand: brand,
        run: run,
      );
      return b.maxWidth < 1000
          ? Dialog.fullscreen(child: child)
          : Dialog(
              insetPadding: const EdgeInsets.all(24),
              clipBehavior: Clip.antiAlias,
              child: SizedBox(width: 1160, height: 850, child: child),
            );
    },
  ),
);

class SandboxStatusDialog extends StatefulWidget {
  const SandboxStatusDialog({
    super.key,
    required this.api,
    required this.session,
    required this.brand,
    required this.run,
  });
  final SandboxStatusBackend api;
  final Session session;
  final String brand;
  final SandboxRun run;
  @override
  State<SandboxStatusDialog> createState() => _SandboxStatusDialogState();
}

class _SandboxStatusDialogState extends State<SandboxStatusDialog> {
  SandboxStatusReport? report;
  String? selected, error;
  String status = 'read', scenario = 'valid';
  bool busy = false, stale = false, exceptions = false;
  int tab = 0, limit = 20;
  final scroll = ScrollController();
  String keyOf(JsonMap a) => "${a['seq']}:${a['attempt']}";
  JsonMap? get attempt =>
      report?.attempts.where((a) => keyOf(a) == selected).firstOrNull;
  bool get can => !busy && !stale && report?.enabled == true && attempt != null;
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  void accept(SandboxStatusReport r) {
    report = r;
    if (!r.attempts.any((a) => keyOf(a) == selected)) {
      final t =
          r.attempts.where((a) => a['status'] == 'uncertain').firstOrNull ??
          r.attempts.firstOrNull;
      selected = t == null ? null : keyOf(t);
    }
    stale = false;
  }

  Future<void> load() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final r = await widget.api.sandboxStatus(
        widget.session,
        widget.brand,
        widget.run,
      );
      if (mounted) setState(() => accept(r));
    } catch (e) {
      if (mounted) {
        setState(() {
          stale = true;
          error = e is ApiFailure
              ? e.message
              : 'Não foi possível consultar. Atualize antes de continuar.';
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> inject() async {
    if (!can) return;
    final a = attempt!, r = report!;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final next = await widget.api
          .sandboxStatusCommand(widget.session, widget.brand, widget.run, {
            'run_id': widget.run.id,
            'operation_id': newCampaignId(),
            'revision': r.revision,
            'seq': a['seq'],
            'attempt': a['attempt'],
            'status': status,
            'scenario': scenario,
          });
      if (mounted) setState(() => accept(next));
    } catch (e) {
      if (mounted) {
        setState(() {
          stale = true;
          error = e is ApiFailure
              ? e.message
              : 'Resposta em confirmação. Atualize antes de continuar.';
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget card(List<Widget> children) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: _line),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );
  Widget title(String t, String sub) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        t,
        style: const TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w800,
          color: _ink,
        ),
      ),
      const SizedBox(height: 5),
      Text(
        sub,
        style: const TextStyle(
          fontSize: 12,
          color: Colors.black54,
          height: 1.4,
        ),
      ),
    ],
  );
  Widget pair(String a, String b) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            a,
            style: const TextStyle(color: Colors.black54, fontSize: 12),
          ),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            b,
            textAlign: TextAlign.end,
            style: const TextStyle(
              color: _ink,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    ),
  );
  String stamp(dynamic v) => v == null
      ? 'Não observado'
      : str(v).length >= 19
      ? "${str(v).substring(11, 19)} UTC"
      : str(v);
  String shortRef(dynamic v) =>
      str(v).length > 22 ? '${str(v).substring(0, 22)}…' : str(v);
  Color tone(String s) =>
      ['accepted', 'sent', 'delivered', 'read'].contains(s) ? _green : _amber;
  Widget setup() {
    final r = report, a = attempt;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        card([
          title(
            'Retorno independente',
            'Fila ${widget.run.title} · v${widget.run.version} · WhatsApp QA',
          ),
          pair('Negócio / conta', 'QA-NEGOCIO / sandbox-whatsapp'),
          pair('Remetente', 'QA-REMETENTE'),
          if (r != null && !r.available)
            const Padding(
              padding: EdgeInsets.only(top: 10),
              child: Text('Registro de status ainda indisponível.'),
            ),
          if (r != null && r.attempts.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 10),
              child: Text(
                'Nenhuma tentativa correlacionável. Volte à fila e processe um cenário QA. Aceites antigos não são inventados.',
              ),
            ),
          if (r != null && r.attempts.isNotEmpty) ...[
            const SizedBox(height: 14),
            DropdownButtonFormField<String>(
              key: ValueKey(selected),
              initialValue: selected,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Tentativa',
                border: OutlineInputBorder(),
              ),
              items: [
                for (final t in r.attempts)
                  DropdownMenuItem(
                    value: keyOf(t),
                    child: Text(
                      'Etapa ${t['seq']} · tentativa ${t['attempt']} · ator ${t['actor']}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: busy || stale
                  ? null
                  : (v) {
                      setState(() => selected = v);
                    },
            ),
            if (a != null) ...[
              pair('Identificador', shortRef(a['message_id'])),
              pair('Correlação', shortRef(a['correlation'])),
              pair(
                'Consentimento QA',
                a['consent'] == true ? 'Autorizado' : 'Retirado (histórico)',
              ),
            ],
          ],
        ]),
        if (a != null) ...[
          const SizedBox(height: 12),
          card([
            title(
              'Simular retorno',
              'Escolha o status e a variante. Nenhum novo envio é feito.',
            ),
            const SizedBox(height: 14),
            DropdownButtonFormField<String>(
              initialValue: status,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Status do retorno',
                border: OutlineInputBorder(),
              ),
              items: [
                for (final e in qaCallbackTypes.entries)
                  DropdownMenuItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: can
                  ? (v) {
                      if (v != null) setState(() => status = v);
                    }
                  : null,
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: scenario,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Cenário do retorno',
                border: OutlineInputBorder(),
              ),
              items: [
                for (final e in qaCallbackScenarios.entries)
                  DropdownMenuItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: can
                  ? (v) {
                      if (v != null) setState(() => scenario = v);
                    }
                  : null,
            ),
            const SizedBox(height: 9),
            FilledButton.icon(
              onPressed: can ? inject : null,
              icon: const Icon(Icons.receipt_long_outlined),
              label: const Text('Receber evento QA'),
            ),
            const SizedBox(height: 8),
            const Text(
              'Repetir o mesmo retorno não duplica a entrega. Ausência de retorno não autoriza reenvio.',
              style: TextStyle(
                fontSize: 12,
                color: Colors.black54,
                height: 1.4,
              ),
            ),
          ]),
        ],
      ],
    );
  }

  Widget metric(String label, String k, IconData icon) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: _paper,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 19, color: _green),
        const SizedBox(height: 7),
        Text(
          '${report!.counts[k]}',
          style: const TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w800,
            color: _ink,
          ),
        ),
        Text(
          label,
          style: const TextStyle(fontSize: 11, color: Colors.black54),
        ),
      ],
    ),
  );
  Widget evidence() {
    final r = report, a = attempt;
    if (r == null) {
      return card([
        title('Evidências', 'Carregando estado confirmado da fila.'),
      ]);
    }
    final rows = r.events.reversed
        .where(
          (e) =>
              (a == null ||
                  e['seq'] == a['seq'] && e['attempt'] == a['attempt']) &&
              (!exceptions || e['outcome'] != 'matched'),
        )
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        card([
          title(
            'Status da fila · QA',
            stale
                ? 'Último estado confirmado; atualize antes de agir.'
                : 'Revisão ${r.revision} · ${r.attempts.length} tentativa(s) correlacionáveis',
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (_, b) {
              final cols = b.maxWidth >= 520 ? 4 : 2;
              final w = (b.maxWidth - (cols - 1) * 8) / cols;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final m in [
                    ('Aceites QA', 'accepted', Icons.verified_outlined),
                    (
                      'Entregues QA',
                      'delivered',
                      Icons.mark_email_read_outlined,
                    ),
                    ('Lidas QA', 'read', Icons.done_all),
                    ('Sem confirmação', 'uncertain', Icons.hourglass_top),
                  ])
                    SizedBox(width: w, child: metric(m.$1, m.$2, m.$3)),
                ],
              );
            },
          ),
          pair('Enviado · evento observado', '${r.counts['sent']}'),
          pair(
            'Falhas pós-aceite / conflitos',
            '${r.counts['failed']} / ${r.counts['conflict']}',
          ),
          pair(
            'Quarentena / repetidos',
            '${r.counts['quarantined']} / ${r.counts['duplicates']}',
          ),
        ]),
        if (a != null) ...[
          const SizedBox(height: 12),
          card([
            title(
              'Etapa ${a['seq']} · tentativa ${a['attempt']}',
              'Ator ${a['actor']} · status de entrega separado do aceite',
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: tone(str(a['status'])).withValues(alpha: .09),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                stale
                    ? 'Estado em confirmação'
                    : qaDeliveryStatuses[a['status']]!,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: stale ? _amber : tone(str(a['status'])),
                ),
              ),
            ),
            pair(
              'Aceite QA',
              a['accepted'] == true ? 'Confirmado' : 'Em confirmação',
            ),
            pair('Enviado', stamp(a['sent_at'])),
            pair(
              'Entregue',
              a['delivery_implied'] == true
                  ? 'Inferida pela leitura · hora desconhecida'
                  : stamp(a['delivered_at']),
            ),
            pair('Lido', stamp(a['read_at'])),
            pair('Falhou', stamp(a['failed_at'])),
            if (a['conflict'] == true)
              const Padding(
                padding: EdgeInsets.only(top: 10),
                child: Text(
                  'Evidências contraditórias. Excluídas dos totais de entrega, leitura e falha até revisão.',
                  style: TextStyle(color: _amber, fontSize: 12),
                ),
              ),
            if (a['consent'] != true)
              const Padding(
                padding: EdgeInsets.only(top: 10),
                child: Text(
                  'Consentimento retirado. O retorno atualiza apenas o histórico, sem liberar outra etapa.',
                  style: TextStyle(color: _amber, fontSize: 12),
                ),
              ),
            const SizedBox(height: 8),
            const Text(
              'Horários virtuais dos eventos QA; sem entrega real.',
              style: TextStyle(fontSize: 11, color: Colors.black54),
            ),
          ]),
        ],
        const SizedBox(height: 12),
        card([
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Trilha de retornos',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: _ink,
                  ),
                ),
              ),
              FilterChip(
                label: const Text('Só exceções'),
                selected: exceptions,
                onSelected: (v) => setState(() {
                  exceptions = v;
                  limit = 20;
                }),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            '${rows.length} registros · chegada mais recente primeiro',
            style: const TextStyle(fontSize: 12, color: Colors.black54),
          ),
          if (rows.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 15),
              child: Text('Nenhum retorno neste filtro.'),
            ),
          for (final e in rows.take(limit)) ...[
            const Divider(height: 20, color: _line),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  e['outcome'] == 'matched'
                      ? Icons.check_circle_outline
                      : Icons.shield_outlined,
                  color: e['outcome'] == 'matched' ? _green : _amber,
                  size: 21,
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        qaCallbackOutcomes[e['outcome']]!,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                          color: _ink,
                        ),
                      ),
                      Text(
                        '${qaCallbackTypes[e['status']]} · ${qaCallbackScenarios[e['scenario']]}',
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.black54,
                        ),
                      ),
                      Text(
                        'Evento ${stamp(e['occurred_at'])} · chegada ${stamp(e['received_at'])}',
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.black54,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
          if (rows.length > limit)
            TextButton(
              onPressed: () => setState(() => limit += 20),
              child: const Text('Mostrar mais'),
            ),
        ]),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _paper,
    appBar: AppBar(
      backgroundColor: Colors.white,
      foregroundColor: _ink,
      title: const Text(
        'Status de entrega',
        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
      ),
      actions: [
        IconButton(
          tooltip: 'Atualizar retornos',
          onPressed: busy ? null : load,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    bottomNavigationBar: SafeArea(
      top: false,
      child: Container(
        color: Colors.white,
        padding: const EdgeInsets.fromLTRB(16, 9, 16, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (busy) const LinearProgressIndicator(),
            if (error != null)
              Text(error!, style: const TextStyle(color: _amber, fontSize: 12)),
            if (stale)
              FilledButton.icon(
                onPressed: busy ? null : load,
                icon: const Icon(Icons.refresh),
                label: const Text('Atualizar antes de continuar'),
              ),
            if (!stale)
              OutlinedButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Voltar à fila'),
              ),
            const Text(
              'Somente QA · nenhum disparo real',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11, color: Colors.black54),
            ),
          ],
        ),
      ),
    ),
    body: SafeArea(
      child: LayoutBuilder(
        builder: (_, b) {
          if (report == null && busy) {
            return const Center(child: CircularProgressIndicator());
          }
          if (b.maxWidth >= 1000) {
            return Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 380, child: ListView(children: [setup()])),
                  const SizedBox(width: 16),
                  Expanded(child: ListView(children: [evidence()])),
                ],
              ),
            );
          }
          return Column(
            children: [
              Container(
                color: Colors.white,
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (attempt != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          children: [
                            Icon(
                              Icons.receipt_long_outlined,
                              color: tone(str(attempt!['status'])),
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                stale
                                    ? 'Estado em confirmação'
                                    : qaDeliveryStatuses[attempt!['status']]!,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: _ink,
                                ),
                              ),
                            ),
                            Text(
                              'QA · v${report!.revision}',
                              style: const TextStyle(
                                fontSize: 11,
                                color: Colors.black54,
                              ),
                            ),
                          ],
                        ),
                      ),
                    SegmentedButton<int>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(value: 0, label: Text('Simular retorno')),
                        ButtonSegment(value: 1, label: Text('Evidências')),
                      ],
                      selected: {tab},
                      onSelectionChanged: (v) {
                        setState(() => tab = v.first);
                        if (scroll.hasClients) scroll.jumpTo(0);
                      },
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  controller: scroll,
                  padding: const EdgeInsets.all(14),
                  children: [tab == 0 ? setup() : evidence()],
                ),
              ),
            ],
          );
        },
      ),
    ),
  );
}
