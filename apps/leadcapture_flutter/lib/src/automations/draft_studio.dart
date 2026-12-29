import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../backend.dart';
import '../design.dart';
import '../workspace/api.dart';
import 'api.dart';
import 'draft_api.dart';
import 'laboratory.dart';

const _paper = Color(0xfff4f7f4),
    _line = Color(0xffdfe7df),
    _mint = Color(0xffe4f4e9),
    _warn = Color(0xff935b20);

/// Inert automation drafts. The live console and its runtime are not mutated.
class RuleStudio extends StatefulWidget {
  const RuleStudio({
    super.key,
    required this.session,
    required this.brand,
    required this.api,
  });
  final Session session;
  final String brand;
  final AutomationDraftBackend api;
  @override
  RuleStudioState createState() => RuleStudioState();
}

class RuleStudioState extends State<RuleStudio> {
  final editorScroll = ScrollController();
  RuleSnapshot? snapshot;
  List<RuleSummary> records = [];
  RuleDraft? draft, previous;
  List<RuleSummary> revisions = [];
  RuleSimulation? simulation;
  JsonMap? pending;
  bool loading = true,
      opening = false,
      writing = false,
      checking = false,
      dirty = false,
      expired = false;
  bool more = false;
  int section = 0, fieldEpoch = 0, offset = 0, _read = 0, _sim = 0;
  String? error, info;
  String sample = 'Quero saber mais sobre a promoção.',
      sampleStatus = 'new',
      sampleTag = '';
  bool get enabled =>
      snapshot?.enabled == true &&
      !writing &&
      !opening &&
      pending == null &&
      !expired &&
      (draft?.version ?? 0) < 100;
  bool get blocked => dirty || writing || pending != null;
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    editorScroll.dispose();
    super.dispose();
  }

  void scrollHome() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && editorScroll.hasClients) editorScroll.jumpTo(0);
    });
  }

  void selectSection(int value) {
    if (section == value) return;
    setState(() => section = value);
    scrollHome();
  }

  String fail(Object e) {
    if (e is ApiFailure) {
      if (e.invalidSession) expired = true;
      return e.message;
    }
    return 'Não foi possível confirmar a operação.';
  }

  Future<void> load({bool append = false}) async {
    final gen = ++_read;
    if (mounted) {
      setState(() {
        loading = true;
        if (!append) offset = 0;
        error = null;
      });
    }
    try {
      final res = await widget.api.list(
        widget.session,
        widget.brand,
        append ? offset : 0,
      );
      if (!mounted || gen != _read) return;
      setState(() {
        snapshot = res;
        records = append
            ? [
                ...records,
                ...res.drafts.where((x) => !records.any((r) => r.id == x.id)),
              ]
            : res.drafts;
        offset = (append ? offset : 0) + res.drafts.length;
        more = res.more;
      });
    } catch (e) {
      if (mounted && gen == _read) setState(() => error = fail(e));
    } finally {
      if (mounted && gen == _read) setState(() => loading = false);
    }
  }

  Future<bool> canLeave() async {
    if (writing || pending != null) {
      if (!expired) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Confirme o recibo do projeto antes de sair.'),
          ),
        );
        return false;
      }
    }
    if (!blocked) return true;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sair deste projeto?'),
        content: Text(
          pending != null
              ? 'A operação não foi confirmada. Confira o histórico após entrar novamente.'
              : 'A revisão ainda não foi salva. As alterações locais serão descartadas.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Continuar editando'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Sair sem salvar'),
          ),
        ],
      ),
    );
    return yes == true;
  }

  void _reset(RuleDraft? next, List<RuleSummary> history) {
    draft = next;
    revisions = history;
    dirty = next?.version == 0;
    section = 0;
    fieldEpoch++;
    previous = null;
    simulation = null;
    _sim++;
    info = null;
    error = null;
  }

  Future<void> create() async {
    if (!enabled || !await canLeave() || !mounted) return;
    setState(() => _reset(RuleDraft.empty(), []));
  }

  Future<void> open(String id) async {
    if (opening || !await canLeave() || !mounted) return;
    setState(() {
      opening = true;
      error = null;
    });
    try {
      final result = await widget.api.detail(
        widget.session,
        widget.brand,
        id,
        null,
      );
      if (mounted) setState(() => _reset(result.draft, result.revisions));
    } catch (e) {
      if (mounted) setState(() => error = fail(e));
    } finally {
      if (mounted) setState(() => opening = false);
    }
  }

  Future<void> close() async {
    if (await canLeave() && mounted) setState(() => _reset(null, []));
  }

  void update(String field, dynamic value) {
    if (!enabled || draft == null) return;
    setState(() {
      draft = draft!.withField(field, value);
      dirty = true;
      simulation = null;
      _sim++;
      previous = null;
      info = null;
      error = null;
    });
  }

  void patch(String group, String key, dynamic value) =>
      update(group, {...object(draft!.definition[group]), key: value});
  void updateTrigger(JsonMap tr) {
    if (!enabled) return;
    final steps = draft!.steps
        .map((x) => {...x, 'target': draftTarget(str(x['type']), tr)})
        .toList();
    setState(() {
      draft = draft!.withField('trigger', tr).withField('pipeline', steps);
      dirty = true;
      fieldEpoch++;
      simulation = null;
      _sim++;
      previous = null;
      info = null;
      error = null;
    });
  }

  void stepPatch(int i, String k, dynamic value) {
    final p = draft!.steps;
    if (k == 'type') {
      p[i] = {
        ...p[i],
        'type': value,
        'target': draftTarget(str(value), draft!.trigger),
        'subject': value == 'enviar_email' ? str(p[i]['subject']) : '',
      };
    } else {
      p[i] = {...p[i], k: value};
    }
    update('pipeline', p);
  }

  void move(int i, int delta) {
    final p = draft!.steps, j = i + delta;
    if (j < 0 || j >= p.length) return;
    final x = p.removeAt(i);
    p.insert(j, x);
    update('pipeline', p);
  }

  Future<void> save() async {
    if (!enabled || !dirty || draft!.issues.isNotEmpty) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Salvar nova revisão?'),
        content: Text(
          '“${draft!.title}” será gravada como revisão ${draft!.version + 1}. Nenhuma automação, envio, agendamento ou publicação será ativada.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Voltar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirmar revisão'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted || !enabled || draft!.issues.isNotEmpty) return;
    setState(() => pending = draft!.payload(newRuleId()));
    scrollHome();
    await submit();
  }

  Future<void> submit({bool receiptOnly = false}) async {
    final body = pending;
    if (body == null || writing || expired) return;
    setState(() {
      writing = true;
      error = null;
      info = null;
    });
    try {
      RuleReceipt? r;
      if (receiptOnly) {
        r = await widget.api.receipt(
          widget.session,
          widget.brand,
          str(body['operation_id']),
        );
        if (r == null) {
          if (mounted) {
            setState(
              () => info =
                  'Recibo não encontrado. Você pode repetir a mesma operação, sem criar outra revisão.',
            );
          }
          return;
        }
      } else {
        try {
          r = await widget.api.save(widget.session, widget.brand, body);
        } on ApiFailure catch (e) {
          if (e.status != null &&
              e.status! >= 400 &&
              e.status! < 500 &&
              !e.invalidSession &&
              e.status != 408 &&
              e.status != 429) {
            if (mounted) {
              setState(() {
                pending = null;
                error = fail(e);
              });
            }
            return;
          }
          rethrow;
        }
      }
      if (r.id != body['id'] ||
          r.operation != body['operation_id'] ||
          r.version != (body['version'] as int) + 1) {
        throw const ApiFailure('Recibo incompatível.');
      }
      final result = await widget.api.detail(
        widget.session,
        widget.brand,
        r.id,
        null,
      );
      if (result.latest < r.version) {
        throw const ApiFailure('Revisão não confirmada.');
      }
      if (!mounted) return;
      final confirmedVersion = r.version;
      setState(() {
        _reset(result.draft, result.revisions);
        dirty = false;
        pending = null;
        section = 3;
        info = result.latest == confirmedVersion
            ? 'Revisão $confirmedVersion salva. Sem execução.'
            : 'Revisão $confirmedVersion confirmada; mostrando a mais recente.';
      });
      scrollHome();
      await load();
    } catch (e) {
      if (mounted) {
        setState(() {
          error = fail(e);
          info =
              'Salvamento em confirmação. Verifique o recibo antes de editar.';
        });
      }
    } finally {
      if (mounted) setState(() => writing = false);
    }
  }

  Future<void> compare(int version) async {
    if (draft == null || checking || writing || pending != null) return;
    final id = draft!.id;
    setState(() {
      checking = true;
      error = null;
      previous = null;
    });
    try {
      final r = await widget.api.detail(
        widget.session,
        widget.brand,
        id,
        version,
      );
      if (mounted && draft?.id == id) setState(() => previous = r.draft);
    } catch (e) {
      if (mounted) setState(() => error = fail(e));
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }

  Future<void> restore() async {
    final p = previous, d = draft;
    if (p == null || d == null || !enabled) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Reaproveitar revisão ${p.version}?'),
        content: const Text(
          'A revisão antiga será copiada para o editor. Ao salvar, será criada uma nova revisão, sem apagar o histórico.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Reaproveitar'),
          ),
        ],
      ),
    );
    if (yes == true && mounted && enabled) {
      setState(() {
        draft = p.atVersion(d.version);
        dirty = true;
        fieldEpoch++;
        previous = null;
        simulation = null;
        _sim++;
        info = 'Versão anterior copiada para uma nova revisão local.';
      });
    }
  }

  Future<void> simulate() async {
    final d = draft;
    if (d == null ||
        expired ||
        d.issues.isNotEmpty ||
        checking ||
        writing ||
        pending != null ||
        sample.length > 400) {
      return;
    }
    final token = ++_sim;
    setState(() {
      checking = true;
      simulation = null;
      error = null;
    });
    try {
      final r = await widget.api.simulate(
        widget.session,
        widget.brand,
        d,
        sample,
        sampleStatus,
        sampleTag,
      );
      if (mounted && token == _sim) setState(() => simulation = r);
    } catch (e) {
      if (mounted && token == _sim) setState(() => error = fail(e));
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }

  Widget panel(Widget content, {Color color = Colors.white}) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: color,
      border: Border.all(color: _line),
      borderRadius: BorderRadius.circular(16),
    ),
    child: content,
  );
  Widget textTitle(String title, String note) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: 4),
      Text(
        note,
        style: const TextStyle(fontSize: 12, color: muted, height: 1.4),
      ),
    ],
  );
  Widget notice(String value, {bool warning = false}) => panel(
    Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          warning ? Icons.info_outline : Icons.shield_outlined,
          color: warning ? _warn : emerald,
          size: 20,
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(fontSize: 12, height: 1.45),
          ),
        ),
      ],
    ),
    color: warning ? const Color(0xfffff4e7) : _mint,
  );
  Widget label(String title) => Padding(
    padding: const EdgeInsets.only(top: 10, bottom: 6),
    child: Text(
      title,
      style: const TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w700,
        color: muted,
      ),
    ),
  );
  Widget input(
    String title,
    dynamic value,
    ValueChanged<String> change, {
    int max = 120,
    int lines = 1,
    String? hint,
    String? key,
    bool number = false,
    bool local = false,
  }) => TextFormField(
    key: ValueKey('$fieldEpoch-${key ?? title}'),
    initialValue: value?.toString() ?? '',
    enabled: local ? !writing && pending == null : enabled,
    maxLength: max,
    maxLines: lines,
    keyboardType: number ? TextInputType.number : TextInputType.text,
    inputFormatters: number ? [FilteringTextInputFormatter.digitsOnly] : null,
    decoration: InputDecoration(
      labelText: title,
      hintText: hint,
      counterText: '',
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(11)),
      isDense: true,
    ),
    onChanged: change,
  );
  Widget select(
    String title,
    Map<String, String> choices,
    dynamic value,
    ValueChanged<String> change, {
    String? key,
    bool local = false,
  }) => InputDecorator(
    decoration: InputDecoration(
      labelText: title,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(11)),
      isDense: true,
    ),
    child: DropdownButtonHideUnderline(
      child: DropdownButton<String>(
        key: ValueKey('$fieldEpoch-${key ?? title}'),
        isExpanded: true,
        value: choices.containsKey(value) ? value : null,
        hint: const Text('Selecione'),
        items: [
          for (final e in choices.entries)
            DropdownMenuItem(
              value: e.key,
              child: Text(e.value, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (local ? !writing && pending == null : enabled)
            ? (v) {
                if (v != null) change(v);
              }
            : null,
      ),
    ),
  );
  Widget gap() => const SizedBox(height: 12);
  Widget number(
    String title,
    JsonMap data,
    String key,
    ValueChanged<int> change, {
    String? prefix,
  }) => input(
    title,
    data[key],
    (v) => change(int.tryParse(v) ?? -1),
    max: 7,
    number: true,
    key: '${prefix ?? 'num'}-$key',
  );
  Widget list() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        textTitle(
          'Projetos de automação',
          'Desenhe, compare e revise antes de ativar.',
        ),
        gap(),
        notice(
          'Laboratório separado das regras em execução. Não envia, não publica e não agenda.',
        ),
        gap(),
        FilledButton.icon(
          onPressed: enabled ? create : null,
          icon: const Icon(Icons.add),
          label: const Text('Nova regra'),
        ),
        if (snapshot?.available == false) ...[
          gap(),
          notice(
            'Editor indisponível neste ambiente. As regras existentes continuam na aba Regras.',
            warning: true,
          ),
        ],
        if (snapshot?.available == true && snapshot?.enabled != true) ...[
          gap(),
          notice(
            'Consulta disponível; edição ainda não habilitada para esta organização.',
            warning: true,
          ),
        ],
        if (error != null && draft == null) ...[
          gap(),
          notice(error!, warning: true),
        ],
        if (loading) ...[gap(), const LinearProgressIndicator()],
        if (!loading && records.isEmpty && snapshot?.available == true) ...[
          gap(),
          panel(
            const Text(
              'Nenhum projeto ainda. Crie a primeira regra para revisão.',
            ),
          ),
        ],
        for (final r in records) ...[
          gap(),
          InkWell(
            onTap: opening || writing ? null : () => open(r.id),
            borderRadius: BorderRadius.circular(16),
            child: panel(
              Row(
                children: [
                  const Icon(Icons.account_tree_outlined, color: emerald),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          r.title,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'v${r.version} · ${r.kind == 'event' ? 'Evento' : 'Agenda'} · ${r.stepCount} etapas${r.archived ? ' · Arquivado' : ''}',
                          style: const TextStyle(color: muted, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right, size: 19),
                ],
              ),
              color: draft?.id == r.id ? _mint : Colors.white,
            ),
          ),
        ],
        if (more)
          OutlinedButton(
            onPressed: loading ? null : () => load(append: true),
            child: const Text('Carregar mais'),
          ),
        gap(),
        OutlinedButton.icon(
          onPressed: loading || writing ? null : () => load(),
          icon: const Icon(Icons.refresh),
          label: const Text('Atualizar projetos'),
        ),
      ],
    );
  }

  Widget triggerSection(RuleDraft d) {
    final t = d.trigger, kind = str(t['kind']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              textTitle(
                'Identidade da regra',
                'Defina o objetivo e a ordem de prioridade.',
              ),
              gap(),
              input(
                'Nome da regra',
                d.title,
                (v) => update('title', v),
                max: 120,
              ),
              gap(),
              input(
                'Objetivo',
                d.definition['description'],
                (v) => update('description', v),
                max: 800,
                lines: 3,
              ),
              gap(),
              number(
                'Prioridade (menor número primeiro)',
                d.definition,
                'priority',
                (v) => update('priority', v),
              ),
            ],
          ),
        ),
        gap(),
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              textTitle(
                'Quando acontece?',
                'Escolha o gatilho planejado; nenhum evento será inscrito.',
              ),
              gap(),
              select(
                'Tipo de gatilho',
                {'event': 'Evento recebido', 'schedule': 'Agenda planejada'},
                kind,
                (v) => updateTrigger(
                  v == 'event' ? eventTrigger() : scheduleTrigger(),
                ),
              ),
              gap(),
              if (kind == 'event') ...[
                select(
                  'Canal de origem',
                  draftChannels,
                  t['platform'],
                  (v) => updateTrigger(eventTrigger(v)),
                ),
                gap(),
                select(
                  'Evento',
                  draftEvents[t['platform']] ?? {},
                  t['event'],
                  (v) => updateTrigger({...t, 'event': v}),
                ),
                gap(),
                input(
                  'Palavras-chave (separadas por vírgula)',
                  (t['keywords'] as List).join(', '),
                  (v) => patch(
                    'trigger',
                    'keywords',
                    v
                        .split(',')
                        .map((x) => x.trim())
                        .where((x) => x.isNotEmpty)
                        .toList(),
                  ),
                  max: 1600,
                  hint: 'promoção, orçamento',
                ),
                gap(),
                select(
                  'Correspondência',
                  {
                    'any': 'Qualquer palavra-chave',
                    'all': 'Todas as palavras-chave',
                  },
                  t['keyword_mode'],
                  (v) => patch('trigger', 'keyword_mode', v),
                ),
                gap(),
                const Text(
                  'Eventos de WhatsApp, Leads e E-mail são planejados conforme o catálogo web; a ingestão precisa ser homologada.',
                  style: TextStyle(color: muted, fontSize: 11),
                ),
              ] else ...[
                select(
                  'Frequência',
                  draftFrequencies,
                  t['frequency'],
                  (v) => updateTrigger({
                    ...scheduleTrigger(v),
                    'timezone': t['timezone'],
                  }),
                ),
                gap(),
                select(
                  'Fuso horário',
                  draftZones,
                  t['timezone'],
                  (v) => patch('trigger', 'timezone', v),
                ),
                gap(),
                if (t['frequency'] == 'intervalo')
                  number(
                    'Intervalo em minutos',
                    t,
                    'interval_minutes',
                    (v) => patch('trigger', 'interval_minutes', v),
                  )
                else ...[
                  input(
                    'Hora local (HH:MM)',
                    t['time'],
                    (v) => patch('trigger', 'time', v),
                    max: 5,
                  ),
                  if (t['frequency'] == 'uma_vez') ...[
                    gap(),
                    input(
                      'Data local (AAAA-MM-DD)',
                      t['date'],
                      (v) => patch('trigger', 'date', v),
                      max: 10,
                    ),
                  ],
                  if (t['frequency'] == 'semanal') ...[
                    label('Dias da semana'),
                    Wrap(
                      spacing: 5,
                      runSpacing: 5,
                      children: [
                        for (var i = 0; i < 7; i++)
                          FilterChip(
                            label: Text(
                              [
                                'Dom',
                                'Seg',
                                'Ter',
                                'Qua',
                                'Qui',
                                'Sex',
                                'Sáb',
                              ][i],
                            ),
                            selected: (t['weekdays'] as List).contains(i),
                            onSelected: enabled
                                ? (v) {
                                    final days = List<int>.from(t['weekdays']);
                                    v ? days.add(i) : days.remove(i);
                                    days.sort();
                                    patch('trigger', 'weekdays', days);
                                  }
                                : null,
                          ),
                      ],
                    ),
                  ],
                  if (t['frequency'] == 'mensal') ...[
                    label('Dias do mês'),
                    Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        for (var i = 1; i <= 31; i++)
                          FilterChip(
                            label: Text('$i'),
                            selected: (t['monthdays'] as List).contains(i),
                            onSelected: enabled
                                ? (v) {
                                    final days = List<int>.from(t['monthdays']);
                                    v ? days.add(i) : days.remove(i);
                                    days.sort();
                                    patch('trigger', 'monthdays', days);
                                  }
                                : null,
                          ),
                      ],
                    ),
                  ],
                ],
                gap(),
                const Text(
                  'A agenda representa intenção, não uma tarefa agendada. Um horário por regra evita horários combinados incorretamente.',
                  style: TextStyle(color: muted, fontSize: 11),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget conditionsSection(RuleDraft d) {
    final c = d.conditions, l = d.limits, h = l['hours'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              textTitle(
                'Quem pode passar?',
                'Os filtros se combinam; todos precisam ser atendidos.',
              ),
              gap(),
              for (final guard in [
                'Consentimento válido para o canal e finalidade',
                'Excluir quem pediu descadastro',
                'Revisão humana antes da execução',
              ])
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.verified_user_outlined,
                        color: emerald,
                        size: 20,
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          guard,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const Icon(Icons.lock_outline, size: 16, color: muted),
                    ],
                  ),
                ),
              gap(),
              select(
                'Status do lead',
                draftLeadStatus,
                c['lead_status'],
                (v) => patch('conditions', 'lead_status', v),
              ),
              gap(),
              input(
                'Etiqueta obrigatória (opcional)',
                c['required_tag'],
                (v) => patch('conditions', 'required_tag', v),
                max: 60,
              ),
            ],
          ),
        ),
        gap(),
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              textTitle(
                'Limites e janela',
                'Tetos planejados e proteção contra repetição.',
              ),
              gap(),
              LayoutBuilder(
                builder: (ctx, b) {
                  final fields = [
                    number(
                      'Por pessoa',
                      l,
                      'per_actor',
                      (v) => patch('limits', 'per_actor', v),
                    ),
                    number(
                      'Intervalo mínimo (s)',
                      l,
                      'cooldown_seconds',
                      (v) => patch('limits', 'cooldown_seconds', v),
                    ),
                    number(
                      'Por hora',
                      l,
                      'per_hour',
                      (v) => patch('limits', 'per_hour', v),
                    ),
                    number(
                      'Por dia',
                      l,
                      'per_day',
                      (v) => patch('limits', 'per_day', v),
                    ),
                    number(
                      'Janela por pessoa (s)',
                      l,
                      'window_seconds',
                      (v) => patch('limits', 'window_seconds', v),
                    ),
                  ];
                  return Wrap(
                    spacing: 10,
                    runSpacing: 12,
                    children: [
                      for (final f in fields)
                        SizedBox(
                          width: b.maxWidth >= 500
                              ? (b.maxWidth - 10) / 2
                              : b.maxWidth,
                          child: f,
                        ),
                    ],
                  );
                },
              ),
              gap(),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Restringir horário de funcionamento'),
                subtitle: const Text(
                  'Também permite uma janela que cruza meia-noite.',
                ),
                value: h != null,
                onChanged: enabled
                    ? (v) => patch(
                        'limits',
                        'hours',
                        v
                            ? {
                                'start': 8,
                                'end': 20,
                                'timezone': 'America/Fortaleza',
                              }
                            : null,
                      )
                    : null,
              ),
              if (h != null) ...[
                gap(),
                number(
                  'Início (0–23)',
                  object(h),
                  'start',
                  (v) => patch('limits', 'hours', {...object(h), 'start': v}),
                  prefix: 'hours',
                ),
                gap(),
                number(
                  'Fim (0–24)',
                  object(h),
                  'end',
                  (v) => patch('limits', 'hours', {...object(h), 'end': v}),
                  prefix: 'hours',
                ),
                gap(),
                select(
                  'Fuso da janela',
                  draftZones,
                  h['timezone'],
                  (v) =>
                      patch('limits', 'hours', {...object(h), 'timezone': v}),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget pipelineSection(RuleDraft d) {
    final allowed = allowedDraftActions(d.trigger), p = d.steps;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        textTitle(
          'Sequência de ações',
          'Defina a ordem, o conteúdo e a espera antes de cada etapa.',
        ),
        gap(),
        notice(
          'O destino é apenas uma intenção. Mídias, fluxos, público e instâncias devem ser vinculados e revisados antes da execução.',
        ),
        for (var i = 0; i < p.length; i++) ...[
          gap(),
          KeyedSubtree(
            key: ValueKey(p[i]['id']),
            child: panel(
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: _mint,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '${i + 1}',
                          style: const TextStyle(
                            color: emerald,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          autoAction[p[i]['type']] ?? 'Etapa',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Subir etapa ${i + 1}',
                        onPressed: enabled && i > 0 ? () => move(i, -1) : null,
                        icon: const Icon(Icons.arrow_upward, size: 19),
                      ),
                      IconButton(
                        tooltip: 'Descer etapa ${i + 1}',
                        onPressed: enabled && i < p.length - 1
                            ? () => move(i, 1)
                            : null,
                        icon: const Icon(Icons.arrow_downward, size: 19),
                      ),
                      IconButton(
                        tooltip: 'Remover etapa ${i + 1}',
                        onPressed: enabled && p.length > 1
                            ? () =>
                                  update('pipeline', [...d.steps]..removeAt(i))
                            : null,
                        icon: const Icon(Icons.delete_outline, size: 19),
                      ),
                    ],
                  ),
                  gap(),
                  select(
                    'Tipo de ação',
                    {for (final k in allowed) k: autoAction[k] ?? k},
                    p[i]['type'],
                    (v) => stepPatch(i, 'type', v),
                    key: 'type-${p[i]['id']}',
                  ),
                  gap(),
                  Text(
                    'Destino: ${targets[p[i]['target']] ?? 'A revisar'}',
                    style: const TextStyle(color: muted, fontSize: 12),
                  ),
                  if (p[i]['type'] == 'enviar_email') ...[
                    gap(),
                    input(
                      'Assunto do e-mail',
                      p[i]['subject'],
                      (v) => stepPatch(i, 'subject', v),
                      key: 'subject-${p[i]['id']}',
                      max: 140,
                    ),
                  ],
                  gap(),
                  input(
                    p[i]['type'] == 'iniciar_fluxo'
                        ? 'Fluxo pretendido (descrição)'
                        : 'Conteúdo planejado',
                    p[i]['content'],
                    (v) => stepPatch(i, 'content', v),
                    key: 'content-${p[i]['id']}',
                    max: 1600,
                    lines: 3,
                    hint: 'Olá, {{nome}}!',
                  ),
                  gap(),
                  number(
                    'Espera antes da etapa (s)',
                    p[i],
                    'delay_seconds',
                    (v) => stepPatch(i, 'delay_seconds', v),
                    prefix: str(p[i]['id']),
                  ),
                ],
              ),
            ),
          ),
        ],
        gap(),
        OutlinedButton.icon(
          onPressed: enabled && p.length < 12
              ? () => update('pipeline', [...d.steps, newRuleStep(d.trigger)])
              : null,
          icon: const Icon(Icons.add),
          label: const Text('Adicionar etapa'),
        ),
      ],
    );
  }

  String sectionValue(RuleDraft d, String key) {
    switch (key) {
      case 'trigger':
        return d.trigger['kind'] == 'event'
            ? '${d.triggerLabel}\nPalavras: ${(d.trigger['keywords'] as List).join(', ')} · ${d.trigger['keyword_mode'] == 'all' ? 'todas' : 'qualquer'}'
            : '${d.triggerLabel}\n${d.trigger['time'] ?? '${d.trigger['interval_minutes']} min'} · ${draftZones[d.trigger['timezone']]}\n${d.trigger['date'] ?? ''} ${(d.trigger['weekdays'] as List).join(',')} ${(d.trigger['monthdays'] as List).join(',')}';
      case 'pipeline':
        return d.steps
            .map(
              (s) =>
                  '${autoAction[s['type']]} · ${s['delay_seconds']} s · ${targets[s['target']]}\n${s['subject'] ?? ''} ${s['content']}',
            )
            .join('\n\n');
      case 'conditions':
        return 'Consentimento + descadastro + revisão obrigatórios\nStatus: ${draftLeadStatus[d.conditions['lead_status']]} · Etiqueta: ${d.conditions['required_tag']}';
      case 'limits':
        final l = d.limits, h = l['hours'];
        return '${l['per_actor']} por pessoa · ${l['per_hour']}/hora · ${l['per_day']}/dia\nIntervalo: ${l['cooldown_seconds']}s · janela: ${l['window_seconds']}s${h != null ? '\nHorário: ${h['start']}–${h['end']} · ${draftZones[h['timezone']]}' : ''}';
      case 'archived':
        return d.archived ? 'Arquivado' : 'Em projeto';
      default:
        return str(d.definition[key]);
    }
  }

  Widget reviewSection(RuleDraft d) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              textTitle(
                'Revisão do projeto',
                'Conferência antes de gravar uma versão imutável.',
              ),
              gap(),
              if (d.issues.isNotEmpty) ...[
                notice(d.issues.join('\n'), warning: true),
                gap(),
              ] else ...[
                notice(
                  'Estrutura pronta para salvar. Ativação, canal real e consentimento continuam pendentes.',
                ),
                gap(),
              ],
              for (final key in [
                'trigger',
                'conditions',
                'pipeline',
                'limits',
                'priority',
              ]) ...[
                label(draftSections[key]!),
                Text(
                  sectionValue(d, key),
                  style: const TextStyle(fontSize: 13, height: 1.4),
                ),
                const Divider(height: 22),
              ],
              if (d.version > 0)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: d.archived,
                  onChanged: enabled ? (v) => update('archived', v) : null,
                  title: const Text('Arquivar projeto'),
                  subtitle: const Text(
                    'Apenas no laboratório; não altera regras em execução.',
                  ),
                ),
            ],
          ),
        ),
        gap(),
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              textTitle(
                'Teste fictício de condições',
                'Quatro cenários; não consulta contatos nem aciona etapas.',
              ),
              gap(),
              input(
                'Mensagem fictícia',
                sample,
                (v) => setState(() {
                  sample = v;
                  simulation = null;
                  _sim++;
                }),
                max: 400,
                lines: 2,
                local: true,
              ),
              gap(),
              select(
                'Status fictício',
                Map.of(draftLeadStatus)..remove('any'),
                sampleStatus,
                (v) => setState(() {
                  sampleStatus = v;
                  simulation = null;
                  _sim++;
                }),
                local: true,
              ),
              gap(),
              input(
                'Etiqueta fictícia',
                sampleTag,
                (v) => setState(() {
                  sampleTag = v;
                  simulation = null;
                  _sim++;
                }),
                max: 60,
                local: true,
              ),
              gap(),
              OutlinedButton.icon(
                onPressed:
                    d.issues.isEmpty && !checking && !writing && pending == null
                    ? simulate
                    : null,
                icon: const Icon(Icons.science_outlined),
                label: const Text('Simular condições'),
              ),
              if (checking) const LinearProgressIndicator(),
              if (simulation != null)
                for (final r in simulation!.results) ...[
                  gap(),
                  Row(
                    children: [
                      Icon(
                        r['outcome'] == 'review_required'
                            ? Icons.rate_review_outlined
                            : Icons.shield_outlined,
                        color: emerald,
                        size: 19,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              draftCaseLabels[r['key']]!,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 12,
                              ),
                            ),
                            Text(
                              draftResultLabels[r['outcome']]!,
                              style: const TextStyle(
                                color: muted,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
            ],
          ),
        ),
        gap(),
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              textTitle(
                'Histórico de revisões',
                'Cada salvamento cria uma revisão; o histórico não é sobrescrito.',
              ),
              gap(),
              if (revisions.isEmpty)
                const Text(
                  'Salve a primeira revisão para iniciar o histórico.',
                ),
              for (final r in revisions)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    backgroundColor: _mint,
                    child: Text(
                      'v${r.version}',
                      style: const TextStyle(fontSize: 12, color: emerald),
                    ),
                  ),
                  title: Text(r.title),
                  subtitle: Text(
                    '${r.stepCount} etapas · ${r.savedAt.substring(0, 10)}',
                  ),
                  trailing: r.version == d.version
                      ? const Chip(label: Text('Atual'))
                      : TextButton(
                          onPressed: checking || writing || pending != null
                              ? null
                              : () => compare(r.version),
                          child: const Text('Comparar'),
                        ),
                ),
              if (previous != null) ...[
                gap(),
                Text(
                  'Comparação v${previous!.version} → ${dirty ? 'edição local' : 'v${d.version}'}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                gap(),
                if (d.changesFrom(previous!).isEmpty)
                  const Text('Nenhuma diferença na configuração.'),
                for (final key in d.changesFrom(previous!)) ...[
                  label(draftSections[key]!),
                  panel(
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'Antes',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                            color: muted,
                          ),
                        ),
                        Text(sectionValue(previous!, key)),
                        gap(),
                        const Text(
                          'Depois',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                            color: emerald,
                          ),
                        ),
                        Text(sectionValue(d, key)),
                      ],
                    ),
                    color: _paper,
                  ),
                  gap(),
                ],
                OutlinedButton.icon(
                  onPressed: enabled ? restore : null,
                  icon: const Icon(Icons.restore),
                  label: const Text('Reaproveitar esta revisão'),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget editor(bool compact) {
    final d = draft!;
    return Column(
      children: [
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(17, 13, 17, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  if (compact)
                    IconButton(
                      tooltip: 'Voltar aos projetos',
                      onPressed: close,
                      icon: const Icon(Icons.arrow_back),
                    ),
                  Expanded(
                    child: textTitle(
                      d.title.isEmpty ? 'Nova regra' : d.title,
                      '${d.version == 0 ? 'Novo projeto' : 'Revisão ${d.version}'} · ${dirty ? 'Alterações locais' : 'Sem alterações'} · Sem execução',
                    ),
                  ),
                  if (!compact)
                    IconButton(
                      tooltip: 'Fechar projeto',
                      onPressed: close,
                      icon: const Icon(Icons.close),
                    ),
                ],
              ),
              if (d.version > 0 && widget.api is AutomationLabBackend)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: OutlinedButton.icon(
                    onPressed:
                        !dirty &&
                            !writing &&
                            !opening &&
                            pending == null &&
                            !expired &&
                            snapshot?.enabled == true
                        ? () => openAutomationLaboratory(
                            context,
                            session: widget.session,
                            brand: widget.brand,
                            rule: d,
                            api: widget.api as AutomationLabBackend,
                          )
                        : null,
                    icon: const Icon(Icons.science_outlined),
                    label: const Text('Abrir laboratório de sequências'),
                  ),
                ),
              gap(),
              Wrap(
                spacing: 7,
                runSpacing: 6,
                children: [
                  for (var i = 0; i < 4; i++)
                    ChoiceChip(
                      label: Text(
                        [
                          '1 · Gatilho',
                          '2 · Condições',
                          '3 · Ações',
                          '4 · Revisão',
                        ][i],
                      ),
                      selected: section == i,
                      onSelected: (_) => selectSection(i),
                    ),
                ],
              ),
              gap(),
            ],
          ),
        ),
        if (pending != null)
          Container(
            color: const Color(0xfffff4e7),
            padding: const EdgeInsets.fromLTRB(15, 8, 15, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Salvamento em confirmação',
                  style: TextStyle(
                    color: _warn,
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 5,
                  children: [
                    FilledButton(
                      onPressed: writing || expired
                          ? null
                          : () => submit(receiptOnly: true),
                      child: const Text('Verificar recibo'),
                    ),
                    OutlinedButton(
                      onPressed: writing || expired ? null : submit,
                      child: const Text('Repetir mesma operação'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        const Divider(height: 1, color: _line),
        Expanded(
          child: ListView(
            controller: editorScroll,
            key: PageStorageKey('rule-editor-$section'),
            padding: const EdgeInsets.all(17),
            children: [
              // Keep the editor's sibling identity stable when clearing a
              // success/error notice on the first character of a new revision.
              Column(
                key: const ValueKey('rule-messages'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (error != null) ...[notice(error!, warning: true), gap()],
                  if (info != null) ...[notice(info!), gap()],
                  if (writing) const LinearProgressIndicator(),
                ],
              ),
              KeyedSubtree(
                key: ValueKey('rule-section-$section'),
                child: switch (section) {
                  0 => triggerSection(d),
                  1 => conditionsSection(d),
                  2 => pipelineSection(d),
                  _ => reviewSection(d),
                },
              ),
            ],
          ),
        ),
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(16, 9, 16, 12),
          child: Row(
            children: [
              OutlinedButton(
                onPressed: section == 0
                    ? null
                    : () => selectSection(section - 1),
                child: const Text('Anterior'),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: section < 3
                    ? FilledButton.icon(
                        onPressed: () => selectSection(section + 1),
                        icon: const Icon(Icons.arrow_forward),
                        label: const Text('Continuar'),
                      )
                    : FilledButton.icon(
                        onPressed: enabled && dirty && d.issues.isEmpty
                            ? save
                            : null,
                        icon: const Icon(Icons.save_outlined),
                        label: const Text('Salvar revisão'),
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (ctx, b) {
      final split = b.maxWidth >= 900;
      if (opening && draft == null) {
        return const Center(child: CircularProgressIndicator());
      }
      if (!split) return draft == null ? list() : editor(true);
      return Row(
        children: [
          SizedBox(width: 320, child: list()),
          const VerticalDivider(width: 1),
          Expanded(
            child: draft == null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.account_tree_outlined,
                            color: emerald,
                            size: 53,
                          ),
                          gap(),
                          textTitle(
                            'Sua próxima automação',
                            'Crie a regra, configure os limites e simule condições com segurança.',
                          ),
                          gap(),
                          FilledButton.icon(
                            onPressed: enabled ? create : null,
                            icon: const Icon(Icons.add),
                            label: const Text('Criar projeto'),
                          ),
                        ],
                      ),
                    ),
                  )
                : editor(false),
          ),
        ],
      );
    },
  );
}
