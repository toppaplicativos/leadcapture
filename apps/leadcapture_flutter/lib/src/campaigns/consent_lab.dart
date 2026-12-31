import 'package:flutter/material.dart';
import '../backend.dart';
import '../workspace/api.dart';
import 'api.dart';

const _ink = Color(0xff193d32),
    _green = Color(0xff16764c),
    _line = Color(0xffdce8df),
    _paper = Color(0xfff4f8f5);
const _amber = Color(0xff95601f);
Future<void> openConsentLab(
  BuildContext context, {
  required ConsentLabBackend api,
  required Session session,
  required String brand,
  required CampaignPlan plan,
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (ctx) => LayoutBuilder(
    builder: (_, box) {
      final child = ConsentLabDialog(
        api: api,
        session: session,
        brand: brand,
        plan: plan,
      );
      return box.maxWidth < 1000
          ? Dialog.fullscreen(child: child)
          : Dialog(
              insetPadding: const EdgeInsets.all(24),
              clipBehavior: Clip.antiAlias,
              child: SizedBox(width: 1160, height: 850, child: child),
            );
    },
  ),
);

class ConsentLabDialog extends StatefulWidget {
  const ConsentLabDialog({
    super.key,
    required this.api,
    required this.session,
    required this.brand,
    required this.plan,
  });
  final ConsentLabBackend api;
  final Session session;
  final String brand;
  final CampaignPlan plan;
  @override
  State<ConsentLabDialog> createState() => _ConsentLabDialogState();
}

class _ConsentLabDialogState extends State<ConsentLabDialog> {
  ConsentLabListing? listing;
  ConsentLabRun? current;
  bool busy = false, stale = false, onlyExceptions = false;
  String? error, pendingCreate;
  String scenario = 'valid';
  int shown = 20;
  int tab = 0;
  final scroll = ScrollController();
  bool get mutable =>
      !busy &&
      !stale &&
      current?.enabled == true &&
      (current?.revision ?? 101) < 101;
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

  String err(Object e) => e is ApiFailure
      ? e.message
      : 'Não foi possível confirmar. Atualize antes de continuar.';
  Future<void> load({String? selected}) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final list = await widget.api.consentLabList(
        widget.session,
        widget.brand,
        widget.plan,
      );
      final target =
          selected ??
          pendingCreate ??
          current?.id ??
          (list.runs.isEmpty ? null : str(list.runs.first['id']));
      final row = target == null || !list.runs.any((x) => x['id'] == target)
          ? null
          : await widget.api.consentLabDetail(
              widget.session,
              widget.brand,
              widget.plan,
              target,
            );
      if (mounted) {
        setState(() {
          listing = list;
          current = row;
          stale = false;
          pendingCreate = null;
          scenario = 'valid';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          stale = true;
          error = err(e);
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> create() async {
    if (busy || stale || listing?.enabled != true) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Criar ensaio de consentimento?'),
        content: const Text(
          'Uma identidade e um canal fictícios serão registrados. Não cria consentimento real, não vincula contatos e não envia mensagens.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Criar ensaio QA'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted || busy) return;
    final id = newCampaignId();
    setState(() {
      busy = true;
      pendingCreate = id;
      error = null;
    });
    try {
      final r = await widget.api.consentLabCreate(
        widget.session,
        widget.brand,
        widget.plan,
        id,
      );
      final l = await widget.api.consentLabList(
        widget.session,
        widget.brand,
        widget.plan,
      );
      if (mounted) {
        setState(() {
          current = r;
          listing = l;
          pendingCreate = null;
          stale = false;
          scenario = 'valid';
          shown = 20;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          stale = true;
          error = err(e);
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> command(String action) async {
    if (!mutable) return;
    final r = current!;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final next = await widget.api
          .consentLabCommand(widget.session, widget.brand, widget.plan, {
            'run_id': r.id,
            'operation_id': newCampaignId(),
            'revision': r.revision,
            'action': action,
            'scenario': action == 'confirm' ? scenario : null,
          });
      if (mounted) {
        setState(() {
          current = next;
          stale = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          stale = true;
          error = err(e);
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
  Widget heading(String title, String sub) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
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
          color: Colors.black54,
          fontSize: 12,
          height: 1.35,
        ),
      ),
    ],
  );
  Widget pair(String label, String value) => Padding(
    padding: const EdgeInsets.only(top: 9),
    child: Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: const TextStyle(color: Colors.black54, fontSize: 12),
          ),
        ),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: const TextStyle(
              color: _ink,
              fontWeight: FontWeight.w700,
              fontSize: 12,
            ),
          ),
        ),
      ],
    ),
  );
  Widget button(
    String action, {
    bool enabled = true,
    bool filled = false,
    IconData icon = Icons.arrow_forward,
  }) {
    final on = mutable && enabled ? () => command(action) : null;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: filled
          ? FilledButton.icon(
              onPressed: on,
              icon: Icon(icon, size: 18),
              label: Text(consentLabActions[action]!),
            )
          : OutlinedButton.icon(
              onPressed: on,
              icon: Icon(icon, size: 18),
              label: Text(consentLabActions[action]!),
            ),
    );
  }

  String clock(int sec) => '+${sec ~/ 60}m ${sec % 60}s';
  Widget setup() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      card([
        heading(
          'Controle de consentimento',
          'Campanha ${widget.plan.title} · v${widget.plan.version} salva',
        ),
        pair('Finalidade', 'Marketing · WhatsApp'),
        pair('Modo', 'Somente laboratório QA'),
        if (listing?.runs.isNotEmpty == true) ...[
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: current?.id,
            key: ValueKey(current?.id),
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Ensaios salvos',
              border: OutlineInputBorder(),
            ),
            items: [
              for (var i = 0; i < listing!.runs.length; i++)
                DropdownMenuItem(
                  value: str(listing!.runs[i]['id']),
                  child: Text(
                    'Ensaio ${listing!.runs.length - i} · ${str(listing!.runs[i]['id']).substring(0, 8)}',
                  ),
                ),
            ],
            onChanged: busy || stale
                ? null
                : (v) {
                    if (v != null) load(selected: v);
                  },
          ),
        ],
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: !busy && !stale && listing?.enabled == true
              ? create
              : null,
          icon: const Icon(Icons.add),
          label: Text(
            current == null ? 'Criar ensaio fictício' : 'Novo ensaio fictício',
          ),
        ),
        if (listing != null && listing!.enabled == false)
          const Text(
            'Laboratório indisponível para esta revisão. Nenhuma autorização foi concedida.',
            style: TextStyle(fontSize: 12, color: _amber),
          ),
      ]),
      if (current != null) ...[
        const SizedBox(height: 12),
        card([
          heading(
            '1 · Canal de origem',
            'A autorização é restrita ao negócio e remetente de teste.',
          ),
          pair('Negócio', 'QA-NEGOCIO'),
          pair('Conta', 'QA-CONTA'),
          pair('Remetente', 'QA-REMETENTE'),
          button(
            'authorize',
            enabled: current!.channel == 'unverified',
            filled: current!.channel == 'unverified',
            icon: Icons.verified_user_outlined,
          ),
        ]),
        const SizedBox(height: 12),
        card([
          heading(
            '2 · Duplo aceite',
            'Identidade interna QA-1 · sem número de telefone',
          ),
          pair('Identificador', current!.alias),
          pair('Aviso', 'qa-marketing-v1'),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _paper,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              str(current!.data['notice_text']),
              style: const TextStyle(fontSize: 12, height: 1.4),
            ),
          ),
          button(
            'first_accept',
            enabled:
                current!.channel == 'authorized' &&
                !current!.suppressed &&
                [
                  'absent',
                  'expired',
                  'identity_changed',
                ].contains(current!.consent),
            filled: current!.consent == 'absent',
            icon: Icons.mark_chat_read_outlined,
          ),
          if (current!.data['challenge_expires_at'] is int)
            pair(
              'Prazo do desafio',
              clock(current!.data['challenge_expires_at'] as int),
            ),
          if (current!.consent == 'pending') ...[
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: scenario,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Resposta do sujeito QA',
                border: OutlineInputBorder(),
              ),
              items: [
                for (final e in consentLabScenarios.entries)
                  DropdownMenuItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: mutable
                  ? (v) {
                      if (v != null) setState(() => scenario = v);
                    }
                  : null,
            ),
          ],
          button(
            'confirm',
            enabled:
                current!.channel == 'authorized' &&
                !current!.suppressed &&
                ['pending', 'expired'].contains(current!.consent),
            filled: current!.consent == 'pending',
            icon: Icons.fingerprint,
          ),
        ]),
      ],
    ],
  );
  Widget protection() => current == null
      ? card([
          heading(
            'Cenários de proteção',
            'Crie um ensaio na aba Etapas para testar revogação e duplicidade.',
          ),
        ])
      : card([
          heading(
            '3 · Cenários de proteção',
            'Teste a expiração, repetição, mudança de identidade e descadastro.',
          ),
          button(
            'advance',
            enabled: current!.consent == 'pending',
            icon: Icons.schedule,
          ),
          button(
            'replay',
            enabled: current!.data['proof_ref'] != null,
            icon: Icons.replay,
          ),
          button('withdraw', enabled: !current!.suppressed, icon: Icons.block),
          button('rotate_alias', icon: Icons.sync_alt),
          button(
            'revoke_channel',
            enabled: current!.channel == 'authorized',
            icon: Icons.link_off,
          ),
        ]);
  Widget badge(String label, String value, IconData icon, bool good) =>
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: good ? const Color(0xffe5f4e9) : const Color(0xfffff4e5),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: good ? _green : _amber, size: 19),
            const SizedBox(height: 6),
            Text(
              value,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: good ? _green : _amber,
              ),
            ),
            Text(
              label,
              style: const TextStyle(fontSize: 11, color: Colors.black54),
            ),
          ],
        ),
      );
  Widget report() {
    final r = current;
    if (r == null) {
      return card([
        heading(
          'Evidências do ensaio',
          'O canal precisa de autorização própria e o sujeito de dois aceites. Crie um ensaio para acompanhar a cadeia de evidências.',
        ),
        const SizedBox(height: 15),
        const Icon(Icons.security_outlined, size: 46, color: _green),
        const SizedBox(height: 10),
        const Text(
          'Nenhuma prova real será criada. A revisão de público continua separada.',
          style: TextStyle(fontSize: 12, color: Colors.black54),
        ),
      ]);
    }
    final last = r.events.isEmpty ? null : r.events.last;
    final events = r.events.reversed
        .where(
          (e) =>
              !onlyExceptions ||
              ![
                'channel_verified',
                'challenge_issued',
                'proof_verified',
              ].contains(e['outcome']),
        )
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        card([
          heading(
            'Decisão de elegibilidade',
            stale
                ? 'Último estado confirmado · atualize para retomar.'
                : 'Revisão ${r.revision} · relógio virtual ${clock(r.clock)}',
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: !stale && r.eligible
                  ? const Color(0xffe5f4e9)
                  : const Color(0xfffff4e5),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(
                  !stale && r.eligible
                      ? Icons.verified_outlined
                      : Icons.lock_outline,
                  color: !stale && r.eligible ? _green : _amber,
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    stale
                        ? 'Estado em confirmação'
                        : r.eligible
                        ? 'Apto apenas no ensaio'
                        : 'Envio bloqueado',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      color: _ink,
                      fontSize: 16,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: badge(
                  'Canal',
                  r.channel == 'authorized'
                      ? 'Verificado QA'
                      : r.channel == 'revoked'
                      ? 'Revogado'
                      : 'Não autorizado',
                  Icons.link,
                  r.channel == 'authorized' && !stale,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: badge(
                  'Consentimento',
                  consentLabStatuses[r.consent]!,
                  Icons.fingerprint,
                  r.consent == 'verified' && !stale,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          pair(
            'Supressão',
            r.suppressed
                ? 'Ativa · não pode ser desfeita'
                : 'Ausente no ensaio',
          ),
          pair('Identidade atual', r.alias),
          if (r.data['proof_ref'] != null) ...[
            pair('Recibo de teste', str(r.data['proof_ref']).substring(0, 12)),
            pair('Identidade da prova', str(r.data['proof_alias'])),
          ],
          if (last != null) ...[
            const SizedBox(height: 8),
            Text(
              'Último evento: ${consentLabOutcomes[last['outcome']]}',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: _ink,
              ),
            ),
          ],
          const SizedBox(height: 8),
          const Text(
            'Aptidão em QA não autoriza campanha, não libera nenhum contato e não alimenta o registro real de opt-in.',
            style: TextStyle(fontSize: 11, color: Colors.black54, height: 1.4),
          ),
        ]),
        const SizedBox(height: 12),
        card([
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Trilha de evidências',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: _ink,
                  ),
                ),
              ),
              FilterChip(
                label: const Text('Só exceções'),
                selected: onlyExceptions,
                onSelected: (v) => setState(() {
                  onlyExceptions = v;
                  shown = 20;
                }),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            '${events.length} eventos · mais recentes primeiro',
            style: const TextStyle(fontSize: 12, color: Colors.black54),
          ),
          if (events.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 15),
              child: Text('Nenhum evento neste filtro.'),
            ),
          for (final e in events.take(shown)) ...[
            const Divider(height: 20, color: _line),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  [
                        'channel_verified',
                        'challenge_issued',
                        'proof_verified',
                      ].contains(e['outcome'])
                      ? Icons.check_circle_outline
                      : Icons.shield_outlined,
                  color:
                      [
                        'channel_verified',
                        'challenge_issued',
                        'proof_verified',
                      ].contains(e['outcome'])
                      ? _green
                      : _amber,
                  size: 21,
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        consentLabOutcomes[e['outcome']]!,
                        style: const TextStyle(
                          color: _ink,
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                      Text(
                        '${consentLabActions[e['action']]} · ${clock(e['clock_seconds'] as int)}',
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.black54,
                        ),
                      ),
                      Text(
                        'QA · ${str(e['event_ref']).substring(0, 12)}',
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
          if (events.length > shown)
            TextButton(
              onPressed: () => setState(() => shown += 20),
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
        'Consentimento e canais',
        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
      ),
      actions: [
        IconButton(
          tooltip: 'Atualizar ensaio',
          onPressed: busy ? null : () => load(),
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    bottomNavigationBar: SafeArea(
      top: false,
      child: Container(
        color: Colors.white,
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (busy) const LinearProgressIndicator(),
            if (error != null)
              Text(error!, style: const TextStyle(color: _amber, fontSize: 12)),
            if (stale)
              FilledButton.icon(
                onPressed: busy ? null : () => load(),
                icon: const Icon(Icons.refresh),
                label: const Text('Atualizar antes de continuar'),
              ),
            if (!stale)
              OutlinedButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Concluir'),
              ),
            const Text(
              'Somente QA · nenhuma mensagem real',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11, color: Colors.black54),
            ),
          ],
        ),
      ),
    ),
    body: SafeArea(
      child: LayoutBuilder(
        builder: (_, box) {
          if (listing == null && busy) {
            return const Center(child: CircularProgressIndicator());
          }
          if (box.maxWidth >= 1000) {
            return Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 400,
                    child: Column(
                      children: [
                        SegmentedButton<int>(
                          segments: const [
                            ButtonSegment(value: 0, label: Text('Etapas')),
                            ButtonSegment(value: 2, label: Text('Proteções')),
                          ],
                          selected: {tab == 2 ? 2 : 0},
                          onSelectionChanged: (v) {
                            setState(() => tab = v.first);
                            if (scroll.hasClients) scroll.jumpTo(0);
                          },
                        ),
                        const SizedBox(height: 12),
                        Expanded(
                          child: ListView(
                            controller: scroll,
                            children: [tab == 2 ? protection() : setup()],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(child: ListView(children: [report()])),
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
                    if (current != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          children: [
                            Icon(
                              current!.eligible && !stale
                                  ? Icons.verified_outlined
                                  : Icons.lock_outline,
                              color: current!.eligible && !stale
                                  ? _green
                                  : _amber,
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                stale
                                    ? 'Estado em confirmação'
                                    : current!.eligible
                                    ? 'Apto apenas no ensaio'
                                    : 'Envio bloqueado',
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: _ink,
                                ),
                              ),
                            ),
                            Text(
                              'v${current!.revision} · QA',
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
                        ButtonSegment(value: 0, label: Text('Etapas')),
                        ButtonSegment(value: 2, label: Text('Proteções')),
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
                  children: [
                    tab == 0
                        ? setup()
                        : tab == 2
                        ? protection()
                        : report(),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    ),
  );
}
