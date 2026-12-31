import 'dart:math';
import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import '../backend.dart';
import '../design.dart';
import '../workspace/api.dart';
import 'api.dart';

abstract interface class RadarJobDraftStore {
  Future<JsonMap?> read(Session s, String brand);
  Future<void> write(Session s, String brand, JsonMap draft);
  Future<void> clear(Session s, String brand);
}

class SecureRadarJobDraftStore implements RadarJobDraftStore {
  const SecureRadarJobDraftStore();
  static const _storage = FlutterSecureStorage();
  String _key(Session s, String brand) {
    final user = str(s.user['id']).trim();
    if (user.isEmpty || brand.isEmpty) {
      throw const ApiFailure('Organização não confirmada.');
    }
    return 'lc.radar.schedule.v1.${Uri.encodeComponent(user)}.${Uri.encodeComponent(brand)}';
  }

  @override
  Future<JsonMap?> read(Session s, String brand) async {
    final value = await _storage.read(key: _key(s, brand));
    return value == null ? null : object(jsonDecode(value));
  }

  @override
  Future<void> write(Session s, String brand, JsonMap draft) =>
      _storage.write(key: _key(s, brand), value: jsonEncode(draft));
  @override
  Future<void> clear(Session s, String brand) =>
      _storage.delete(key: _key(s, brand));
}

/// One-off, bounded server-side prospecting. Keep the existing Radar map and
/// interactive capture untouched, and present a separate queue review screen.
class RadarJobsPage extends StatefulWidget {
  const RadarJobsPage({
    super.key,
    required this.backend,
    required this.session,
    required this.brand,
    required this.initialQuery,
    required this.location,
    required this.point,
    required this.radius,
    this.drafts = const SecureRadarJobDraftStore(),
  });

  final HttpRadarBackend backend;
  final Session session;
  final BrandChoice brand;
  final String initialQuery, location;
  final LatLng? point;
  final int radius;
  final RadarJobDraftStore drafts;

  @override
  State<RadarJobsPage> createState() => _RadarJobsPageState();
}

class _RadarJobsPageState extends State<RadarJobsPage> {
  late final TextEditingController _query;
  DateTime _when = DateTime.now().add(const Duration(minutes: 5));
  int _limit = 10;
  bool _loading = true, _saving = false, _storageBlocked = false;
  String? _message;
  List<RadarJob> _jobs = [];
  JsonMap? _pending;

  static String _jobId() => List.generate(
    16,
    (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();

  @override
  void initState() {
    super.initState();
    _query = TextEditingController(text: widget.initialQuery);
    _restore();
  }

  Future<void> _restore() async {
    try {
      final draft = await widget.drafts.read(widget.session, widget.brand.id);
      if (!mounted) return;
      if (draft != null) {
        if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(str(draft['jobId'])) ||
            DateTime.tryParse(str(draft['runAt'])) == null) {
          throw const ApiFailure('Rascunho de captação inválido.');
        }
        setState(() {
          _pending = draft;
          _query.text = str(draft['query']);
          _when = DateTime.parse(str(draft['runAt'])).toLocal();
          _limit = number(draft['maxResults']);
          _message = 'Confirmação anterior pendente. Consulte a fila.';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _storageBlocked = true;
          _message =
              'Não foi possível recuperar o agendamento local. Reabra o Radar.';
        });
      }
    }
    if (mounted) await _load();
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  String _date(DateTime value) {
    String d(int n) => n.toString().padLeft(2, '0');
    return '${d(value.day)}/${d(value.month)} · ${d(value.hour)}:${d(value.minute)}';
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final list = await widget.backend.scheduledJobs(
        widget.session,
        widget.brand.id,
      );
      if (!mounted) return;
      final recovered =
          _pending != null && list.any((j) => j.id == _pending!['jobId']);
      if (recovered) await widget.drafts.clear(widget.session, widget.brand.id);
      if (!mounted) return;
      setState(() {
        _jobs = list;
        if (recovered) {
          _pending = null;
          _message = 'Agendamento recuperado da fila.';
        }
      });
    } on ApiFailure catch (e) {
      if (mounted) setState(() => _message = e.message);
    } catch (_) {
      if (mounted) {
        setState(
          () => _message = 'Não foi possível confirmar a fila localmente.',
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _chooseTime() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: _when,
      firstDate: now,
      lastDate: now.add(const Duration(days: 1)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_when),
    );
    if (time == null || !mounted) return;
    setState(
      () => _when = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      ),
    );
  }

  bool get _canCreate =>
      !_storageBlocked &&
      !_saving &&
      !_loading &&
      (_pending != null ||
          (widget.point != null &&
              widget.location.isNotEmpty &&
              _query.text.trim().length >= 2));

  Future<void> _create() async {
    if (!_canCreate) return;
    if (_pending == null) {
      final remaining = _when.difference(DateTime.now());
      if (remaining < const Duration(seconds: 30) ||
          remaining > const Duration(hours: 24)) {
        setState(
          () => _message = 'Escolha um horário daqui a 1 minuto até 24 horas.',
        );
        return;
      }
      final point = widget.point!;
      _pending = {
        'jobId': _jobId(),
        'query': _query.text.trim(),
        'location': widget.location,
        'latitude': point.latitude,
        'longitude': point.longitude,
        'radius': widget.radius,
        'maxResults': _limit,
        'runAt': _when.toUtc().toIso8601String(),
        'confirm': true,
        'validateWhatsApp': false,
      };
    }
    setState(() {
      _saving = true;
      _message = null;
    });
    try {
      await widget.drafts.write(widget.session, widget.brand.id, _pending!);
      final job = await widget.backend.scheduleJob(
        widget.session,
        widget.brand.id,
        _pending!,
      );
      await widget.drafts.clear(widget.session, widget.brand.id);
      if (!mounted) return;
      setState(() {
        _pending = null;
        _message = 'Agendamento confirmado para ${_date(job.runAt!)}.';
      });
      await _load();
    } on ApiFailure catch (e) {
      if (!mounted) return;
      // Deterministic rejection means no new job; ambiguous network response
      // retains the exact operation ID for recovery, never a blind new create.
      if ([400, 403, 409, 429].contains(e.status)) {
        try {
          await widget.drafts.clear(widget.session, widget.brand.id);
          _pending = null;
        } catch (_) {
          /* Keep the operation marker on uncertain storage state. */
        }
      }
      if (!mounted) return;
      setState(() {
        _message = _pending == null
            ? e.message
            : 'Confirmação pendente. Consulte a fila ou tente recuperar o mesmo agendamento.';
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => _message =
              'Agendamento não confirmado. Recupere a mesma solicitação antes de criar outra.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _cancel(RadarJob job) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Cancelar captação?'),
        content: Text(
          '${job.query} · ${_date(job.runAt!)}. Uma tarefa que já iniciou não pode ser cancelada.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Voltar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Cancelar tarefa'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    setState(() {
      _saving = true;
      _message = null;
    });
    try {
      await widget.backend.cancelJob(widget.session, widget.brand.id, job.id);
      if (mounted) setState(() => _message = 'Captação cancelada.');
    } on ApiFailure catch (e) {
      if (mounted) setState(() => _message = e.message);
    } finally {
      if (mounted) {
        await _load();
        if (mounted) setState(() => _saving = false);
      }
    }
  }

  String _status(RadarJob job) => switch (job.status) {
    'scheduled' =>
      job.runAt!.isBefore(DateTime.now()) ? 'Aguardando execução' : 'Agendada',
    'running' => 'Executando',
    'completed' => 'Concluída',
    'review' => 'Revisão necessária',
    'cancelled' => 'Cancelada',
    'expired' => 'Prazo expirado',
    _ => 'Não executada',
  };
  Color _tone(RadarJob job) => switch (job.status) {
    'completed' => emerald,
    'running' => Colors.blue.shade700,
    'review' || 'failed' || 'expired' => Colors.orange.shade800,
    'scheduled' => emerald,
    _ => muted,
  };

  Widget _panel({required Widget child}) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: line),
    ),
    child: child,
  );

  Widget _form() {
    final enabled = !_saving && _pending == null;
    return _panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Nova captação',
            style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          const Text(
            'A busca executa uma vez no horário escolhido, sem depender do aparelho aberto.',
            style: TextStyle(color: muted, fontSize: 13),
          ),
          const SizedBox(height: 20),
          TextField(
            controller: _query,
            enabled: enabled,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Segmento',
              hintText: 'Ex.: Restaurantes',
              prefixIcon: Icon(Icons.search),
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: canvas,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                const Icon(Icons.location_on_outlined, color: emerald),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _pending != null
                            ? str(_pending!['location'])
                            : widget.location.isEmpty
                            ? 'Escolha uma área no Radar'
                            : widget.location,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        '${number(_pending?['radius'] ?? widget.radius) / 1000} km de raio',
                        style: const TextStyle(color: muted, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          const Text(
            'Limite da captação',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final q in [5, 10, 20])
                ChoiceChip(
                  label: Text('Até $q'),
                  selected: _limit == q,
                  onSelected: enabled
                      ? (_) => setState(() => _limit = q)
                      : null,
                ),
            ],
          ),
          const SizedBox(height: 18),
          const Text(
            'Data e hora local',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: enabled ? _chooseTime : null,
            icon: const Icon(Icons.calendar_month_outlined),
            label: Text(_date(_when)),
          ),
          const SizedBox(height: 15),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xffeaf7ee),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Text(
              'Somente CRM. Respeita opt-outs, saldo de consultas e limite do plano. Não envia nem valida WhatsApp.',
              style: TextStyle(color: emerald, fontSize: 12),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _canCreate ? _create : null,
            icon: const Icon(Icons.event_available_outlined),
            label: Text(
              _saving
                  ? 'Confirmando…'
                  : _pending != null
                  ? 'Recuperar agendamento'
                  : 'Confirmar agendamento',
            ),
          ),
        ],
      ),
    );
  }

  Widget _queue() => _panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Minhas captações',
                style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
              ),
            ),
            IconButton(
              onPressed: _loading || _saving ? null : _load,
              tooltip: 'Atualizar fila',
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          '${_jobs.where((j) => j.status == 'scheduled').length} agendadas · ${_jobs.where((j) => j.status == 'completed').length} concluídas',
          style: const TextStyle(color: muted, fontSize: 13),
        ),
        const SizedBox(height: 15),
        if (_loading)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(26),
              child: CircularProgressIndicator(),
            ),
          )
        else if (_jobs.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 42),
            child: Column(
              children: [
                Icon(Icons.schedule_outlined, color: muted, size: 36),
                SizedBox(height: 12),
                Text(
                  'Nenhuma captação agendada',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                SizedBox(height: 4),
                Text(
                  'Os recibos e horários aparecem aqui.',
                  style: TextStyle(color: muted),
                ),
              ],
            ),
          )
        else
          for (final job in _jobs)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Container(
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  border: Border.all(color: line),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            job.query,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 16,
                            ),
                          ),
                        ),
                        Chip(
                          label: Text(
                            _status(job),
                            style: TextStyle(color: _tone(job), fontSize: 11),
                          ),
                          side: BorderSide(
                            color: _tone(job).withValues(alpha: .25),
                          ),
                        ),
                      ],
                    ),
                    Text(
                      job.location,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: muted, fontSize: 13),
                    ),
                    const SizedBox(height: 7),
                    Text(
                      '${_date(job.runAt!)} · até ${job.limit}',
                      style: const TextStyle(fontSize: 13),
                    ),
                    if (job.status == 'completed')
                      Text(
                        '${job.created} novos contatos no CRM',
                        style: const TextStyle(
                          color: emerald,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    if (job.status == 'review')
                      const Text(
                        'Não será repetida automaticamente. Confira o histórico.',
                        style: TextStyle(color: muted, fontSize: 12),
                      ),
                    if (job.cancellable)
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: _saving ? null : () => _cancel(job),
                          child: const Text('Cancelar'),
                        ),
                      ),
                  ],
                ),
              ),
            ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: canvas,
    appBar: AppBar(
      title: const Text('Captação agendada'),
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
    ),
    body: SafeArea(
      child: LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth >= 760;
          return SingleChildScrollView(
            padding: EdgeInsets.all(wide ? 26 : 12),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1200),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.hub_outlined, color: emerald),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Text(
                            widget.brand.name,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                        const Text(
                          'Piloto independente',
                          style: TextStyle(color: emerald, fontSize: 12),
                        ),
                      ],
                    ),
                    const SizedBox(height: 13),
                    if (_message != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 13),
                        child: Text(
                          _message!,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    if (wide)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(flex: 5, child: _form()),
                          const SizedBox(width: 18),
                          Expanded(flex: 6, child: _queue()),
                        ],
                      )
                    else ...[
                      _form(),
                      const SizedBox(height: 14),
                      _queue(),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
}
