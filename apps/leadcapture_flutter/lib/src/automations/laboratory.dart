import 'package:flutter/material.dart';
import '../backend.dart';
import '../workspace/api.dart';
import 'draft_api.dart';

const _ink = Color(0xff193b32), _surface = Color(0xfff4f8f5);
const _stroke = Color(0xffdce8df), _green = Color(0xff257a55);
const _labels = {
  'enviar_dm_ig': 'Direct Instagram',
  'comentar_ig': 'Comentar no Instagram',
  'publicar_conteudo': 'Conteúdo',
  'enviar_dm_wa': 'Mensagem WhatsApp',
  'iniciar_fluxo': 'Fluxo a vincular',
  'notificar_equipe': 'Notificação à equipe',
  'enviar_email': 'E-mail',
};

Future<void> openAutomationLaboratory(
  BuildContext context, {
  required Session session,
  required String brand,
  required RuleDraft rule,
  required AutomationLabBackend api,
}) => showDialog<void>(
  context: context,
  builder: (ctx) => LayoutBuilder(
    builder: (ctx, c) {
      final page = AutomationLaboratory(
        session: session,
        brand: brand,
        rule: rule,
        api: api,
      );
      return c.maxWidth < 1000
          ? Dialog.fullscreen(child: page)
          : Dialog(
              insetPadding: const EdgeInsets.all(24),
              clipBehavior: Clip.antiAlias,
              child: SizedBox(width: 1160, height: 850, child: page),
            );
    },
  ),
);

class AutomationLaboratory extends StatefulWidget {
  const AutomationLaboratory({
    super.key,
    required this.session,
    required this.brand,
    required this.rule,
    required this.api,
  });
  final Session session;
  final String brand;
  final RuleDraft rule;
  final AutomationLabBackend api;
  @override
  State<AutomationLaboratory> createState() => _AutomationLaboratoryState();
}

class _AutomationLaboratoryState extends State<AutomationLaboratory> {
  late final TextEditingController clock, message, tag;
  late String status;
  String scenario = 'single';
  int hours = 6;
  bool loading = false;
  bool onlyBlocks = false;
  int visibleLimit = 30;
  bool editing = true;
  String? error;
  RuleLabReport? report;
  final rightScroll = ScrollController();
  bool get schedule => widget.rule.trigger['kind'] == 'schedule';
  @override
  void initState() {
    super.initState();
    final now = DateTime.now().toUtc();
    clock = TextEditingController(
      text: now.toIso8601String().substring(0, 16).replaceFirst('T', ' '),
    );
    final kws = widget.rule.trigger['keywords'];
    message = TextEditingController(
      text: kws is List && kws.isNotEmpty
          ? kws.join(' ')
          : 'Mensagem fictícia de teste.',
    );
    tag = TextEditingController(
      text: str(widget.rule.conditions['required_tag']),
    );
    status = widget.rule.conditions['lead_status'] == 'any'
        ? 'new'
        : str(widget.rule.conditions['lead_status']);
  }

  @override
  void dispose() {
    clock.dispose();
    message.dispose();
    tag.dispose();
    rightScroll.dispose();
    super.dispose();
  }

  void reset() {
    setState(() {
      report = null;
      error = null;
      onlyBlocks = false;
      visibleLimit = 30;
    });
  }

  Future<void> run() async {
    final stamp = clock.text.trim().replaceFirst(' ', 'T');
    final date = DateTime.tryParse('$stamp:00.000Z');
    if (!RegExp(r'^20[2-9]\d-\d{2}-\d{2}T\d{2}:\d{2}$').hasMatch(stamp) ||
        date == null ||
        date.toUtc().toIso8601String() != '$stamp:00.000Z') {
      setState(
        () => error = 'Informe uma data e hora UTC válidas (AAAA-MM-DD HH:MM).',
      );
      return;
    }
    setState(() {
      loading = true;
      report = null;
      error = null;
      onlyBlocks = false;
      visibleLimit = 30;
    });
    try {
      final r = await widget.api
          .laboratory(widget.session, widget.brand, widget.rule, {
            'start_at': date.toUtc().toIso8601String(),
            'hours': hours,
            'scenario': scenario,
            'message': message.text,
            'lead_status': status,
            'tag': tag.text,
          });
      if (!mounted) return;
      setState(() {
        report = r;
        editing = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && rightScroll.hasClients) {
          rightScroll.animateTo(
            0,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
          );
        }
      });
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is ApiFailure
              ? e.message
              : 'Não foi possível confirmar o relatório. Repita a simulação.',
        );
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Widget card(Widget child) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: _stroke),
      borderRadius: BorderRadius.circular(16),
    ),
    child: child,
  );
  Widget line(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            label,
            style: const TextStyle(fontSize: 12, color: Colors.black54),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: _ink,
            ),
          ),
        ),
      ],
    ),
  );
  Widget dropdown(
    String name,
    String value,
    Map<String, String> options,
    ValueChanged<String> change,
  ) => DropdownButtonFormField<String>(
    initialValue: value,
    isExpanded: true,
    decoration: InputDecoration(
      labelText: name,
      border: const OutlineInputBorder(),
    ),
    items: [
      for (final e in options.entries)
        DropdownMenuItem(
          value: e.key,
          child: Text(e.value, overflow: TextOverflow.ellipsis),
        ),
    ],
    onChanged: loading
        ? null
        : (v) {
            if (v != null) {
              setState(() => change(v));
              reset();
            }
          },
  );
  Widget field(
    String label,
    TextEditingController c,
    int max, {
    int lines = 1,
  }) => TextField(
    controller: c,
    enabled: !loading,
    maxLength: max,
    maxLines: lines,
    decoration: InputDecoration(
      labelText: label,
      border: const OutlineInputBorder(),
      counterText: '',
    ),
    onChanged: (_) => reset(),
  );
  Widget controls() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      card(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Regra congelada',
              style: TextStyle(
                color: _green,
                fontWeight: FontWeight.w700,
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              widget.rule.title,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: _ink,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              widget.rule.triggerLabel,
              style: const TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 10),
            line('Versão', 'v${widget.rule.version} · imutável'),
            line('Etapas', '${widget.rule.steps.length} em ordem'),
            line(
              'Limites',
              '${widget.rule.limits['per_actor']} / ator · ${widget.rule.limits['per_hour']} / h · ${widget.rule.limits['per_day']} / dia',
            ),
            if (schedule)
              const Text(
                'Agenda: ocorrências calculadas no fuso configurado. Intervalos ancorados no início do teste.',
                style: TextStyle(fontSize: 12, color: Colors.black54),
              ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      card(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Cenário controlado',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: _ink,
              ),
            ),
            const SizedBox(height: 5),
            const Text(
              'Personagens QA, sem telefone ou contato real.',
              style: TextStyle(color: Colors.black54, fontSize: 12),
            ),
            const SizedBox(height: 16),
            dropdown(
              'Cenário',
              scenario,
              Map.of(labScenarios)..removeWhere(
                (k, v) => schedule && ['repeat', 'wrong_event'].contains(k),
              ),
              (v) => scenario = v,
            ),
            const SizedBox(height: 12),
            field('Início UTC · AAAA-MM-DD HH:MM', clock, 16),
            const SizedBox(height: 12),
            dropdown('Avanço do relógio', hours.toString(), {
              '1': '1 hora',
              '6': '6 horas',
              '24': '24 horas',
              '48': '48 horas',
            }, (v) => hours = int.parse(v)),
            if (!schedule) ...[
              const SizedBox(height: 12),
              field('Mensagem inventada', message, 400, lines: 2),
            ],
            const SizedBox(height: 12),
            dropdown(
              'Status de teste',
              status,
              Map.of(draftLeadStatus)..remove('any'),
              (v) => status = v,
            ),
            const SizedBox(height: 12),
            field('Etiqueta de teste', tag, 60),
          ],
        ),
      ),
      const SizedBox(height: 12),
      card(
        const Text(
          'Os tetos contam admissões de sequências: janela móvel por ator, última hora e dia civil no fuso da regra (Fortaleza se não houver fuso). Não há envio, fila real nem agendamento instalado.',
          style: TextStyle(fontSize: 12, color: Colors.black54, height: 1.45),
        ),
      ),
    ],
  );
  String stamp(String v, {bool seconds = false}) => v.length >= 19
      ? "${v.substring(5, seconds ? 19 : 16).replaceFirst('T', ' ')} UTC"
      : v;
  Widget metric(String title, String key, IconData icon) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: _surface,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 19, color: _green),
        const SizedBox(height: 7),
        Text(
          '${report!.counts[key]}',
          style: const TextStyle(
            fontSize: 25,
            fontWeight: FontWeight.w800,
            color: _ink,
          ),
        ),
        Text(
          title,
          style: const TextStyle(fontSize: 11, color: Colors.black54),
        ),
      ],
    ),
  );
  Widget timeline(JsonMap r) {
    final good = ['admitted', 'review_required'].contains(r['outcome']);
    final waiting = r['outcome'] == 'pending_clock';
    final title = r['kind'] == 'step'
        ? 'Etapa ${r['step']} · ${_labels[r['action']] ?? r['action']}'
        : r['kind'] == 'withdrawal'
        ? 'Revogação QA'
        : 'Gatilho · ${r['event']}';
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: _stroke)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 16,
            backgroundColor: good
                ? const Color(0xffe3f3e7)
                : const Color(0xfffff1df),
            child: Icon(
              good
                  ? Icons.check_circle_outline
                  : waiting
                  ? Icons.schedule
                  : Icons.shield_outlined,
              size: 18,
              color: good ? _green : const Color(0xff9c6423),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$title · ${r['actor']}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                    color: _ink,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  labOutcomes[r['outcome']] ?? 'Resultado desconhecido',
                  style: TextStyle(
                    fontSize: 12,
                    color: good ? _green : const Color(0xff966022),
                  ),
                ),
                Text(
                  '${stamp(str(r['at']), seconds: true)}${r['kind'] == 'step' ? ' · ${targets[r['target']] ?? ''}' : ''}',
                  style: const TextStyle(fontSize: 11, color: Colors.black54),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget results() {
    final r = report;
    if (r == null) {
      return card(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.timeline_rounded, size: 36, color: _green),
            const SizedBox(height: 10),
            const Text(
              'Linha do tempo',
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                color: _ink,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Reproduza um cenário para acompanhar as decisões, atrasos e limites. Nenhuma etapa é executada de verdade.',
              style: TextStyle(color: Colors.black54, height: 1.4),
            ),
            const SizedBox(height: 14),
            for (var i = 0; i < widget.rule.steps.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: Text(
                  '${i + 1}. ${_labels[widget.rule.steps[i]['type']] ?? widget.rule.steps[i]['type']} · +${widget.rule.steps[i]['delay_seconds']}s',
                  style: const TextStyle(color: _ink, fontSize: 12),
                ),
              ),
          ],
        ),
      );
    }
    final visible = r.rows
        .where(
          (x) =>
              !onlyBlocks ||
              !['admitted', 'review_required'].contains(x['outcome']),
        )
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Resultado do laboratório',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: _ink,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                '${stamp(r.start)} → ${stamp(r.end)}\nDia civil: ${draftZones[r.zone]}',
                style: const TextStyle(fontSize: 12, color: Colors.black54),
              ),
              if (schedule)
                Text(
                  '${r.occurrences} ocorrências calculadas${r.truncated ? ' · amostra limitada a 24' : ''}',
                  style: const TextStyle(fontSize: 12, color: _green),
                ),
              const SizedBox(height: 12),
              LayoutBuilder(
                builder: (_, c) {
                  final n = c.maxWidth >= 550 ? 3 : 2;
                  final w = (c.maxWidth - (n - 1) * 8) / n;
                  return Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final m in [
                        ('Admitidas', 'admitted', Icons.alt_route),
                        ('Excluídas', 'excluded', Icons.shield_outlined),
                        ('Revisão QA', 'review', Icons.rate_review_outlined),
                        ('Etapas bloqueadas', 'blocked', Icons.block),
                        ('Aguardam relógio', 'pending', Icons.schedule),
                        ('Duplicados', 'duplicates', Icons.copy_all),
                      ])
                        SizedBox(width: w, child: metric(m.$1, m.$2, m.$3)),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Decisões em ordem',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: _ink,
                      ),
                    ),
                  ),
                  FilterChip(
                    label: const Text('Só exceções'),
                    selected: onlyBlocks,
                    onSelected: (v) => setState(() {
                      onlyBlocks = v;
                      visibleLimit = 30;
                    }),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                '${visible.length} registros · sem envios reais',
                style: const TextStyle(color: Colors.black54, fontSize: 12),
              ),
              if (visible.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: Text('Nenhum evento neste intervalo ou filtro.'),
                ),
              for (final item in visible.take(visibleLimit)) timeline(item),
              if (visible.length > visibleLimit)
                TextButton.icon(
                  onPressed: () => setState(() => visibleLimit += 30),
                  icon: const Icon(Icons.expand_more),
                  label: Text(
                    'Mostrar mais (${visible.length - visibleLimit})',
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _surface,
    appBar: AppBar(
      backgroundColor: Colors.white,
      foregroundColor: _ink,
      title: const Text(
        'Laboratório de automações',
        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
      ),
      actions: [
        if (MediaQuery.sizeOf(context).width > 650)
          const Padding(
            padding: EdgeInsets.only(right: 18),
            child: Chip(label: Text('AMBIENTE QA')),
          ),
      ],
    ),
    bottomNavigationBar: SafeArea(
      top: false,
      child: Container(
        color: Colors.white,
        padding: const EdgeInsets.fromLTRB(16, 9, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  error!,
                  style: const TextStyle(color: Colors.red, fontSize: 12),
                ),
              ),
            if (loading) const LinearProgressIndicator(),
            FilledButton.icon(
              onPressed: loading ? null : run,
              icon: const Icon(Icons.play_arrow_rounded),
              label: Text(loading ? 'Calculando…' : 'Reproduzir cenário'),
            ),
            const Text(
              'Somente simulação · nenhum envio ou regra ativada',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11, color: Colors.black54),
            ),
          ],
        ),
      ),
    ),
    body: SafeArea(
      child: LayoutBuilder(
        builder: (_, c) {
          if (c.maxWidth >= 1000) {
            return Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 350, child: ListView(children: [controls()])),
                  const SizedBox(width: 16),
                  Expanded(
                    child: ListView(
                      controller: rightScroll,
                      children: [results()],
                    ),
                  ),
                ],
              ),
            );
          }
          return ListView(
            controller: rightScroll,
            padding: const EdgeInsets.all(14),
            children: [
              if (report != null && !editing) ...[
                OutlinedButton.icon(
                  onPressed: () => setState(() => editing = true),
                  icon: const Icon(Icons.tune),
                  label: const Text('Editar cenário'),
                ),
                const SizedBox(height: 12),
              ] else ...[
                controls(),
                const SizedBox(height: 14),
              ],
              results(),
            ],
          );
        },
      ),
    ),
  );
}
