import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../design.dart';
import '../workspace/api.dart';

const _error = ApiFailure('Fila QA não confirmada. Atualize para recuperar.');
const _amber = Color(0xff94621d), _border = Color(0xffdce7df);
const _states = {
  'queued': 'Na fila',
  'claimed': 'Em processamento',
  'uncertain': 'A confirmar',
  'completed': 'Confirmada',
  'blocked': 'Bloqueada',
  'cancelled': 'Cancelada',
};
const _reasons = {
  'queued': 'Aguardando execução controlada',
  'claimed': 'Reserva de execução vigente',
  'receipt_confirmed': 'Recibo persistido e reconciliado',
  'nonacceptance': 'Não aceite fictício confirmado',
  'precondition_changed': 'Revisão ou proteção mudou',
  'quota_exhausted': 'Orçamento fictício esgotado',
  'uncertain': 'Sem recibo conclusivo; não repetir',
  'cancelled': 'Cancelada antes do comando',
  'interrupted': 'Interrompida; consultar estado',
  'no_attempt': 'Nenhuma nova tentativa comprovada',
  'claim_limit': 'Limite de verificações atingido',
};
bool _id(dynamic x) => x is String && RegExp(r'^[a-f0-9]{32}$').hasMatch(x);
bool _pos(dynamic x) => x is int && x > 0;

class SupervisorView {
  SupervisorView(JsonMap j)
    : enabled = j['enabled'] == true,
      desired = j['desired'] as String? ?? '',
      observed = j['observed'] as String? ?? '',
      revision = j['revision'] is int ? j['revision'] as int : 0,
      epoch = j['epoch'] is int ? j['epoch'] as int : -1,
      pulses = j['pulses'] is int ? j['pulses'] as int : -1,
      heartbeat = DateTime.tryParse(j['heartbeat_at']?.toString() ?? ''),
      lastPulse = DateTime.tryParse(j['last_pulse_at']?.toString() ?? '') {
    if (j['enabled'] is! bool ||
        !['stopped', 'running', 'paused'].contains(desired) ||
        ![
          'stopped',
          'paused',
          'disabled',
          'online',
          'waiting',
        ].contains(observed) ||
        revision < 1 ||
        epoch < 0 ||
        pulses < 0 ||
        (observed == 'online' &&
            (!enabled || desired != 'running' || heartbeat == null)) ||
        (desired == 'paused' && observed != 'paused') ||
        (desired == 'stopped' && observed != 'stopped') ||
        (desired == 'running' &&
            !['waiting', 'online', 'disabled'].contains(observed))) {
      throw _error;
    }
  }
  final bool enabled;
  final String desired, observed;
  final int revision, epoch, pulses;
  final DateTime? heartbeat, lastPulse;
}

class WorkerReport {
  WorkerReport(JsonMap j, String brand)
    : available = j['available'] == true,
      enabled = j['enabled'] == true,
      runs = objects(j['runs']),
      jobs = objects(j['jobs']),
      supervision = j['supervision'] == null
          ? null
          : SupervisorView(object(j['supervision'])) {
    if (j['success'] != true ||
        j['brand_id'] != brand ||
        j['synthetic'] != true ||
        j['dispatch_enabled'] != false ||
        j['available'] is! bool ||
        j['enabled'] is! bool ||
        enabled && !available ||
        j['runs'] is! List ||
        j['jobs'] is! List ||
        runs.length != (j['runs'] as List).length ||
        jobs.length != (j['jobs'] as List).length ||
        runs.length > 50 ||
        jobs.length > 100 ||
        runs.any(
          (r) =>
              !_id(r['id']) ||
              !_pos(r['revision']) ||
              !_pos(r['plan_version']) ||
              r['title'] is! String,
        ) ||
        jobs.any(
          (r) =>
              !_id(r['id']) ||
              !_id(r['run_id']) ||
              !_pos(r['run_revision']) ||
              !_pos(r['plan_version']) ||
              r['title'] is! String ||
              !_states.containsKey(r['state']) ||
              !_reasons.containsKey(r['reason']) ||
              r['claims'] is! int ||
              (r['claims'] as int) < 0 ||
              (r['claims'] as int) > 50,
        ) ||
        runs.map((r) => r['id']).toSet().length != runs.length ||
        jobs.map((r) => r['id']).toSet().length != jobs.length) {
      throw _error;
    }
  }
  final bool available, enabled;
  final List<JsonMap> runs, jobs;
  final SupervisorView? supervision;
  int count(String state) => jobs.where((j) => j['state'] == state).length;
  int get active => count('queued') + count('claimed') + count('uncertain');
}

abstract interface class WorkerBackend {
  Future<WorkerReport> request(
    Session session,
    String brand,
    String action,
    JsonMap body,
  );
}

class HttpWorkerBackend implements WorkerBackend {
  HttpWorkerBackend(this.client, this.origin);
  final http.Client client;
  final Uri origin;
  @override
  Future<WorkerReport> request(
    Session session,
    String brand,
    String action,
    JsonMap body,
  ) async {
    if (![
          'worker',
          'worker-enqueue',
          'worker-pulse',
          'worker-cancel',
          'worker-supervisor-control',
        ].contains(action) ||
        !RegExp(r'^[A-Za-z0-9_-]{1,80}$').hasMatch(brand)) {
      throw _error;
    }
    try {
      final req =
          http.Request('POST', origin.resolve('/api/operations-native/$action'))
            ..followRedirects = false
            ..headers.addAll({
              'Authorization': 'Bearer ${session.token}',
              'x-brand-id': brand,
              'Content-Type': 'application/json',
              'Accept': 'application/json',
              'Cache-Control': 'no-store',
            })
            ..body = jsonEncode(body);
      final res = await http.Response.fromStream(
        await client.send(req).timeout(const Duration(seconds: 25)),
      ).timeout(const Duration(seconds: 10));
      if (res.bodyBytes.length > 150000) throw _error;
      final j = object(jsonDecode(utf8.decode(res.bodyBytes)));
      if (res.statusCode != 200) {
        throw ApiFailure(switch (j['error']) {
          'qa_worker_already_queued' =>
            'Já existe trabalho ativo para esta fila.',
          'qa_worker_precondition' =>
            'A fila mudou ou não está ativa. Atualize.',
          'qa_worker_disabled' => 'Motor fictício não habilitado.',
          'qa_worker_limit' => 'Limite do laboratório atingido.',
          'qa_supervisor_fence' =>
            'O modo contínuo está em controle. Atualize o estado.',
          'qa_supervisor_precondition' =>
            'O estado do supervisor mudou. Atualize.',
          'qa_supervisor_disabled' => 'Supervisão contínua não habilitada.',
          _ => _error.message,
        }, status: res.statusCode);
      }
      return WorkerReport(j, brand);
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw _error;
    }
  }
}

class WorkerDialog extends StatefulWidget {
  const WorkerDialog({
    super.key,
    required this.api,
    required this.session,
    required this.brand,
  });
  final WorkerBackend api;
  final Session session;
  final String brand;
  @override
  State<WorkerDialog> createState() => _WorkerDialogState();
}

class _WorkerDialogState extends State<WorkerDialog> {
  WorkerReport? report;
  String? selected, error;
  bool busy = true;
  int limit = 1;
  JsonMap? pending;
  String? pendingAction;
  Timer? refreshTimer;
  bool polling = false, confirming = false;
  int requestEpoch = 0;
  @override
  void initState() {
    super.initState();
    read();
    refreshTimer = Timer.periodic(const Duration(seconds: 4), (_) => poll());
  }

  @override
  void dispose() {
    refreshTimer?.cancel();
    super.dispose();
  }

  void selectRun(WorkerReport r) {
    report = r;
    if (!r.runs.any((x) => x['id'] == selected)) {
      selected = r.runs.firstOrNull?['id'] as String?;
    }
  }

  Future<void> poll() async {
    if (!mounted ||
        busy ||
        polling ||
        confirming ||
        pending != null ||
        report?.supervision?.desired != 'running') {
      return;
    }
    polling = true;
    final epoch = requestEpoch;
    try {
      final r = await widget.api.request(
        widget.session,
        widget.brand,
        'worker',
        {},
      );
      if (mounted && !busy && epoch == requestEpoch) {
        setState(() => selectRun(r));
      }
    } catch (e) {
      if (mounted && !busy && epoch == requestEpoch) {
        setState(() {
          report = null;
          error = _error.message;
        });
      }
    } finally {
      polling = false;
    }
  }

  Future<void> read() => request('worker', {});
  Future<void> request(String action, JsonMap body) async {
    if (busy && report != null) return;
    requestEpoch++;
    setState(() {
      busy = true;
      error = null;
      if (action != 'worker') {
        pending = body;
        pendingAction = action;
      }
    });
    try {
      final r = await widget.api.request(
        widget.session,
        widget.brand,
        action,
        body,
      );
      if (mounted) {
        setState(() {
          selectRun(r);
          if (action != 'worker') {
            pending = null;
            pendingAction = null;
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          report = null;
          error = e is ApiFailure ? e.message : _error.message;
          if (e is ApiFailure && [400, 403, 404, 409].contains(e.status)) {
            pending = null;
            pendingAction = null;
          }
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String newId() => List.generate(
    16,
    (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  Future<void> confirm(String action, JsonMap body, String label) async {
    confirming = true;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(label),
        content: const Text(
          'Execução exclusivamente fictícia, com orçamento partilhado e revisão exata. Nenhuma mensagem real será enviada.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Voltar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirmar QA'),
          ),
        ],
      ),
    );
    confirming = false;
    if (yes == true && mounted) await request(action, body);
  }

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context),
        mobile = s.width < 600,
        wide = s.width >= 1080,
        r = report;
    return Dialog(
      insetPadding: mobile ? EdgeInsets.zero : const EdgeInsets.all(24),
      backgroundColor: const Color(0xfff9fbf9),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(mobile ? 0 : 24),
      ),
      child: SizedBox(
        width: wide
            ? 1080
            : mobile
            ? s.width
            : 720,
        height: mobile ? s.height : s.height * .9,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 9, 12),
              child: Row(
                children: [
                  const Icon(Icons.hub_outlined, color: emerald),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Fila de execução QA',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          'Reservas persistentes • recuperação controlada',
                          style: TextStyle(color: muted, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Fechar execução',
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
                        padding: const EdgeInsets.all(25),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.info_outline,
                              color: _amber,
                              size: 42,
                            ),
                            const SizedBox(height: 12),
                            Text(error!, textAlign: TextAlign.center),
                            if (pendingAction != null &&
                                pending != null &&
                                pendingAction != 'worker-pulse')
                              OutlinedButton(
                                onPressed: () =>
                                    request(pendingAction!, pending!),
                                child: const Text('Consultar mesma operação'),
                              ),
                            TextButton(
                              onPressed: read,
                              child: const Text('Conferir estado atual'),
                            ),
                          ],
                        ),
                      ),
                    )
                  : r == null || !r.available
                  ? const Center(child: Text('Motor QA ainda não instalado.'))
                  : wide
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 390,
                          child: ListView(
                            padding: const EdgeInsets.all(18),
                            children: control(r),
                          ),
                        ),
                        const VerticalDivider(width: 1),
                        Expanded(
                          child: ListView(
                            padding: const EdgeInsets.all(18),
                            children: history(r),
                          ),
                        ),
                      ],
                    )
                  : ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        ...control(r),
                        const SizedBox(height: 20),
                        ...history(r),
                      ],
                    ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  const Icon(Icons.lock_outline, color: muted, size: 16),
                  const SizedBox(width: 6),
                  const Expanded(
                    child: Text(
                      'Piloto real bloqueado',
                      style: TextStyle(color: muted, fontSize: 12),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: busy ? null : read,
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

  List<Widget> control(WorkerReport r) {
    final run = r.runs.where((x) => x['id'] == selected).firstOrNull;
    return [
      if (r.supervision != null) ...[
        supervision(r.supervision!),
        const SizedBox(height: 12),
      ],
      Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xffeaf4ed),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              r.enabled ? 'Motor QA disponível' : 'Motor QA pausado',
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: emerald,
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 18,
              runSpacing: 6,
              children: [
                metric('Na fila', r.count('queued')),
                metric('Em curso', r.count('claimed')),
                metric('A confirmar', r.count('uncertain')),
                metric('Confirmadas', r.count('completed')),
              ],
            ),
            const Divider(height: 25),
            const Text(
              'O lote recupera trabalhos vencidos e confere recibos antes de qualquer nova tentativa.',
              style: TextStyle(color: muted, fontSize: 12),
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      const Text(
        'Adicionar trabalho',
        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: 8),
      if (r.runs.isEmpty)
        const Text(
          'Nenhuma campanha integrada ativa com próxima etapa livre.',
          style: TextStyle(color: muted, fontSize: 12),
        ),
      if (r.runs.isNotEmpty)
        DropdownButtonFormField<String>(
          key: ValueKey(selected),
          initialValue: run?['id'] as String?,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Fila integrada',
            border: OutlineInputBorder(),
          ),
          items: r.runs
              .map(
                (x) => DropdownMenuItem(
                  value: x['id'] as String,
                  child: Text(
                    '${x['title']} · v${x['plan_version']}',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              )
              .toList(),
          onChanged: (v) => setState(() => selected = v),
        ),
      const SizedBox(height: 8),
      OutlinedButton.icon(
        onPressed: r.enabled && run != null && pending == null
            ? () => confirm('worker-enqueue', {
                'operation_id': newId(),
                'run_id': run['id'],
                'revision': run['revision'],
                'confirm': true,
              }, 'Adicionar uma etapa à fila?')
            : null,
        icon: const Icon(Icons.add_task),
        label: const Text('Adicionar etapa QA'),
      ),
      const SizedBox(height: 16),
      const Text(
        'Processar lote',
        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 7,
        children: [
          for (final x in [1, 2, 3])
            ChoiceChip(
              label: Text('$x tarefa${x == 1 ? '' : 's'}'),
              selected: limit == x,
              onSelected: (_) => setState(() => limit = x),
            ),
        ],
      ),
      const SizedBox(height: 8),
      FilledButton.icon(
        onPressed:
            r.enabled &&
                r.active > 0 &&
                pending == null &&
                (r.supervision == null || r.supervision!.desired == 'stopped')
            ? () => confirm('worker-pulse', {
                'limit': limit,
                'confirm': true,
              }, 'Executar lote fictício?')
            : null,
        icon: const Icon(Icons.play_arrow),
        label: const Text('Executar lote QA'),
      ),
      if (pendingAction == 'worker-pulse') ...[
        const SizedBox(height: 8),
        const Text(
          'Resposta anterior não confirmada. Confira o histórico antes de solicitar outro lote.',
          style: TextStyle(color: _amber, fontSize: 12),
        ),
        TextButton(
          onPressed: () => setState(() {
            pending = null;
            pendingAction = null;
          }),
          child: const Text('Estado conferido'),
        ),
      ] else if (pendingAction != null && pending != null)
        OutlinedButton(
          onPressed: () => request(pendingAction!, pending!),
          child: const Text('Consultar mesma operação'),
        ),
      const SizedBox(height: 8),
      Text(
        r.supervision != null && r.supervision!.desired != 'stopped'
            ? 'Lote manual bloqueado enquanto o supervisor está em controle.'
            : 'Lote manual não inicia o supervisor. Sem envio real.',
        style: TextStyle(color: muted, fontSize: 11),
      ),
    ];
  }

  String shortTime(DateTime? t) {
    if (t == null) return 'Ainda sem sinal';
    final d = t.toLocal();
    String pad(int n) => n.toString().padLeft(2, '0');
    return '${pad(d.hour)}:${pad(d.minute)}:${pad(d.second)}';
  }

  Widget supervision(SupervisorView v) {
    final observed = switch (v.observed) {
      'online' => 'Processo ativo',
      'waiting' => 'Aguardando processo',
      'paused' => 'Pausado',
      'disabled' => 'Configuração inativa',
      _ => 'Parado',
    };
    final online = v.observed == 'online';
    Widget button(String action, String label, IconData icon) =>
        OutlinedButton.icon(
          onPressed: pending == null
              ? () => confirm('worker-supervisor-control', {
                  'action': action,
                  'revision': v.revision,
                  'operation_id': newId(),
                  'confirm': true,
                }, '$label?')
              : null,
          icon: Icon(icon, size: 17),
          label: Text(label),
        );
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: _border),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.sensors, color: emerald),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Supervisão contínua QA',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                ),
              ),
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: online ? emerald : _amber,
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ),
          const SizedBox(height: 7),
          Text(
            observed,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: online ? emerald : _amber,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Último sinal: ${shortTime(v.heartbeat)}',
            style: const TextStyle(color: muted, fontSize: 12),
          ),
          Text(
            '${v.pulses} verificações · ciclo ${v.epoch}',
            style: const TextStyle(color: muted, fontSize: 12),
          ),
          const SizedBox(height: 10),
          if (v.desired == 'stopped' && v.enabled)
            button('start', 'Iniciar contínuo QA', Icons.play_arrow),
          if (v.desired == 'running')
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                button('pause', 'Pausar contínuo', Icons.pause),
                button('stop', 'Parar contínuo', Icons.stop),
              ],
            ),
          if (v.desired == 'paused')
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                if (v.enabled)
                  button('resume', 'Retomar contínuo', Icons.play_arrow),
                button('stop', 'Parar contínuo', Icons.stop),
              ],
            ),
          const SizedBox(height: 8),
          Text(
            v.observed == 'waiting'
                ? 'Execução autorizada, mas sem sinal recente. A fila permanece protegida.'
                : v.desired == 'paused'
                ? 'Novas tentativas suspensas. Trabalhos e recibos preservados.'
                : 'Processo independente da interface. Sem envio real.',
            style: const TextStyle(color: muted, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget metric(String label, int n) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        '$n',
        style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w800),
      ),
      Text(label, style: const TextStyle(color: muted, fontSize: 11)),
    ],
  );
  List<Widget> history(WorkerReport r) => [
    const Text(
      'Histórico de execução',
      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
    ),
    const SizedBox(height: 8),
    if (r.jobs.isEmpty)
      const Padding(
        padding: EdgeInsets.all(12),
        child: Text('Nenhum trabalho na fila QA.'),
      ),
    for (final j in r.jobs)
      Container(
        margin: const EdgeInsets.only(bottom: 10),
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
              children: [
                Expanded(
                  child: Text(
                    j['title'] as String,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
                Text(
                  _states[j['state']]!,
                  style: TextStyle(
                    color: j['state'] == 'completed'
                        ? emerald
                        : j['state'] == 'uncertain' || j['state'] == 'blocked'
                        ? _amber
                        : muted,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 5),
            Text(
              _reasons[j['reason']]!,
              style: const TextStyle(color: muted, fontSize: 12),
            ),
            const SizedBox(height: 4),
            Text(
              'Revisão ${j['run_revision']} · ${j['claims']} aquisição(ões) · ${j['evidence_checks'] ?? 0} consultas · ${(j['id'] as String).substring(0, 8)}',
              style: const TextStyle(color: muted, fontSize: 11),
            ),
            if (['queued', 'claimed'].contains(j['state']))
              TextButton(
                onPressed: pending != null
                    ? null
                    : () => confirm('worker-cancel', {
                        'operation_id': j['id'],
                        'confirm': true,
                      }, 'Cancelar trabalho QA?'),
                child: const Text('Cancelar trabalho'),
              ),
          ],
        ),
      ),
  ];
}
