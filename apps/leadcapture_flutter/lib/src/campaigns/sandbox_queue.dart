import 'package:flutter/material.dart';
import '../backend.dart';
import '../design.dart';
import '../workspace/api.dart';
import 'api.dart';
import 'sandbox_status.dart';

/// An explicitly synthetic queue. No live recipients, account credentials or
/// outbound provider. Every next step requires an operator click.
class SandboxQueueDialog extends StatefulWidget {
  const SandboxQueueDialog({
    super.key,
    required this.api,
    required this.session,
    required this.brand,
    required this.plan,
  });
  final CampaignBackend api;
  final Session session;
  final String brand;
  final CampaignPlan plan;

  @override
  State<SandboxQueueDialog> createState() => _SandboxQueueDialogState();
}

class _SandboxQueueDialogState extends State<SandboxQueueDialog> {
  SandboxListing? listing;
  SandboxRun? run;
  String? error;
  String scenario = 'normal';
  bool busy = true, checkRequired = false;
  int generation = 0;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load({String? select}) async {
    final g = ++generation;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final l = await widget.api.sandboxList(
        widget.session,
        widget.brand,
        widget.plan,
      );
      final selected =
          select ??
          run?.id ??
          l.runs
              .where((x) => x['plan_version'] == widget.plan.version)
              .firstOrNull?['id'];
      SandboxRun? r;
      if (selected is String && l.runs.any((x) => x['id'] == selected)) {
        r = await widget.api.sandboxDetail(
          widget.session,
          widget.brand,
          widget.plan,
          selected,
        );
      }
      if (mounted && g == generation) {
        setState(() {
          listing = l;
          run = r;
          if (scenario == 'callback_only' && r?.statusEnabled != true) {
            scenario = 'normal';
          }
          checkRequired = false;
        });
      }
    } catch (e) {
      if (mounted && g == generation) {
        setState(() {
          error = e is ApiFailure
              ? e.message
              : 'Estado indisponível. Atualize antes de continuar.';
          checkRequired = true;
        });
      }
    } finally {
      if (mounted && g == generation) setState(() => busy = false);
    }
  }

  Future<bool> confirm(String title, String text, String button) async {
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(title),
            content: Text(text),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Voltar'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(button),
              ),
            ],
          ),
        ) ==
        true;
  }

  Future<void> create() async {
    if (busy || checkRequired || listing?.enabled != true) return;
    final integrated =
        listing?.integratedAvailable == true &&
        widget.api is SandboxIntegratedBackend;
    if (!await confirm(
      integrated ? 'Criar fila protegida?' : 'Criar fila de laboratório?',
      integrated
          ? 'Ensaio integrado: os mesmos atores QA são compartilhados entre campanhas desta organização. Consentimento fictício, revisão e autorização do canal são independentes. Nenhum contato real.'
          : 'A fila usa somente até três atores fictícios, limitada pelo teto e ritmo do planejamento. Nenhum contato real, conta conectada ou evidência do público da campanha é utilizado.',
      'Criar fila fictícia',
    )) {
      return;
    }
    if (!mounted) return;
    final g = ++generation;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final r = integrated
          ? await (widget.api as SandboxIntegratedBackend)
                .sandboxCreateIntegrated(
                  widget.session,
                  widget.brand,
                  widget.plan,
                )
          : await widget.api.sandboxCreate(
              widget.session,
              widget.brand,
              widget.plan,
            );
      if (mounted && g == generation) {
        setState(() => run = r);
        await load(select: r.id);
      }
    } catch (e) {
      if (mounted && g == generation) {
        setState(() {
          error = e is ApiFailure
              ? e.message
              : 'Criação em confirmação. Atualize para localizar a fila.';
          checkRequired = true;
        });
      }
    } finally {
      if (mounted && g == generation) setState(() => busy = false);
    }
  }

  Future<void> act(String action, {int? actor}) async {
    final r = run;
    if (r == null || busy || checkRequired || !r.enabled) return;
    if (action == 'stop' &&
        !await confirm(
          'Interromper fila?',
          'As etapas aguardando serão canceladas. Confirmações pendentes ficam registradas para conferência; a fila interrompida não pode ser retomada.',
          'Interromper',
        )) {
      return;
    }
    if (action == 'approve_review' &&
        !await confirm(
          'Aprovar esta revisão QA?',
          '${r.title} · versão ${r.version}\n${r.actorCount} atores QA · ${r.blockCount} blocos WhatsApp · canal e limites desta versão. Aprovação não registra consentimento nem envia mensagens.',
          'Aprovar versão',
        )) {
      return;
    }
    if (action == 'authorize_channel' &&
        !await confirm(
          'Autorizar canal fictício?',
          'Somente o canal sandbox-whatsapp desta organização. Não conecta nenhuma conta real.',
          'Autorizar QA',
        )) {
      return;
    }
    if (action == 'revoke_channel' &&
        !await confirm(
          'Revogar canal fictício?',
          'Todas as filas integradas serão impedidas de avançar. Uma nova autorização exigirá outra revisão.',
          'Revogar QA',
        )) {
      return;
    }
    if (action == 'grant_consent' &&
        !await confirm(
          'Simular consentimento?',
          'Ator $actor · finalidade marketing QA. Este registro fictício não é autorização de um cliente real.',
          'Registrar aceite QA',
        )) {
      return;
    }
    if (action == 'withdraw' &&
        !await confirm(
          'Retirar consentimento fictício?',
          r.integrated
              ? 'Bloqueia este ator em todas as filas integradas da organização, mesmo em campanhas antigas. Recibos já registrados permanecem. Não há reativação automática.'
              : 'As etapas ainda não aceitas deste ator serão bloqueadas. Um aceite já registrado não é desfeito.',
          'Confirmar retirada',
        )) {
      return;
    }
    if (!mounted || run?.revision != r.revision) return;
    final g = ++generation;
    setState(() {
      busy = true;
      error = null;
    });
    final command = {
      'run_id': r.id,
      'operation_id': newCampaignId(),
      'revision': r.revision,
      'action': action,
      'scenario': action == 'process' ? scenario : null,
      'actor': actor,
    };
    try {
      final next = await widget.api.sandboxCommand(
        widget.session,
        widget.brand,
        widget.plan,
        command,
      );
      if (mounted && g == generation) {
        setState(() {
          run = next;
          if (action == 'retry' ||
              (scenario == 'callback_only' && !next.statusEnabled)) {
            scenario = 'normal';
          }
        });
      }
    } catch (e) {
      // Do not retry the mutation automatically, even after a transport failure.
      if (mounted && g == generation) {
        setState(() {
          error = e is ApiFailure
              ? e.message
              : 'Resposta em confirmação. Atualize a fila antes de executar outra etapa.';
          checkRequired = true;
        });
      }
    } finally {
      if (mounted && g == generation) setState(() => busy = false);
    }
  }

  Widget badge(String text, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .10),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      text,
      style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 11),
    ),
  );
  Color stateColor(String state) => switch (state) {
    'confirmed' || 'completed' || 'running' => emerald,
    'leased' || 'uncertain' || 'failed' || 'paused' => const Color(0xff9b681d),
    'blocked' || 'cancelled' || 'stopped' => const Color(0xff9a4747),
    _ => muted,
  };
  Widget metric(String title, int count, Color color) => Expanded(
    child: Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .07),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$count',
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 26,
              color: color,
            ),
          ),
          Text(
            title,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    ),
  );

  static const gateReasons = {
    'gate_unavailable': 'Proteções indisponíveis',
    'source_changed': 'Planejamento alterado',
    'channel_blocked': 'Canal não autorizado',
    'review_required': 'Revisão pendente',
    'consent_withdrawn': 'Consentimento retirado',
    'authorization_changed': 'Autorização mudou durante a reserva',
    'budget_period_changed': 'Virada do mês: reserve novamente no novo período',
    'budget_unavailable': 'Orçamento compartilhado indisponível',
  };

  Widget gatePanel(SandboxRun r, bool can) {
    final g = r.gates;
    final active = g['active'] == true,
        authorized = g['channel'] == true,
        reviewed = g['review'] == true;
    Widget row(
      IconData icon,
      String title,
      String subtitle,
      bool ok,
      Widget? action,
    ) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(icon, size: 20, color: ok ? emerald : const Color(0xff9b681d)),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
                Text(
                  subtitle,
                  style: const TextStyle(fontSize: 11, color: muted),
                ),
              ],
            ),
          ),
          if (action != null) action,
        ],
      ),
    );
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: emerald.withValues(alpha: .045),
        border: Border.all(color: emerald.withValues(alpha: .20)),
        borderRadius: BorderRadius.circular(15),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.shield_outlined, color: emerald, size: 21),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Proteções da fila',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                ),
              ),
              badge(
                r.gateReady && r.nextConsent ? 'LIBERADO QA' : 'BLOQUEADO',
                r.gateReady && r.nextConsent
                    ? emerald
                    : const Color(0xff9b681d),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            '3 controles independentes • coorte fictícia compartilhada',
            style: TextStyle(fontSize: 11, color: muted),
          ),
          if (!r.gateReady || !r.nextConsent)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Text(
                gateReasons[g['reason']] ??
                    'Consentimento da próxima etapa pendente',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Color(0xff9b681d),
                ),
              ),
            ),
          row(
            Icons.hub_outlined,
            'Canal QA',
            authorized
                ? 'Autorizado · revisão ${g['channel_revision']}'
                : 'Aguardando autorização',
            authorized,
            TextButton(
              onPressed: can && active
                  ? () =>
                        act(authorized ? 'revoke_channel' : 'authorize_channel')
                  : null,
              child: Text(authorized ? 'Revogar' : 'Autorizar'),
            ),
          ),
          const Divider(height: 1),
          row(
            Icons.fact_check_outlined,
            'Revisão do plano',
            reviewed
                ? 'Versão ${r.version} aprovada'
                : 'Versão ${r.version} · ${r.actorCount} atores · ${r.blockCount} blocos',
            reviewed,
            TextButton(
              onPressed:
                  can &&
                      active &&
                      authorized &&
                      !reviewed &&
                      r.current &&
                      !r.terminal
                  ? () => act('approve_review')
                  : null,
              child: const Text('Aprovar'),
            ),
          ),
          const Divider(height: 1),
          const Padding(
            padding: EdgeInsets.only(top: 10),
            child: Text(
              'Consentimento · marketing QA',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
            ),
          ),
          for (final d in r.gateDecisions)
            row(
              d['decision'] == 'granted'
                  ? Icons.verified_user_outlined
                  : Icons.person_outline,
              'Ator ${d['actor']}',
              switch (d['decision']) {
                'granted' => 'Aceite QA registrado',
                'withdrawn' => 'Retirado em todas as filas',
                _ => 'Aguardando aceite',
              },
              d['decision'] == 'granted',
              d['decision'] == 'withdrawn'
                  ? null
                  : Wrap(
                      spacing: 0,
                      children: [
                        if (d['decision'] == 'pending')
                          TextButton(
                            onPressed: can && active
                                ? () => act(
                                    'grant_consent',
                                    actor: d['actor'] as int,
                                  )
                                : null,
                            child: Text('Aceitar ${d['actor']}'),
                          ),
                        IconButton(
                          tooltip: 'Retirar ${d['actor']}',
                          onPressed: can && active
                              ? () => act('withdraw', actor: d['actor'] as int)
                              : null,
                          icon: const Icon(Icons.block, size: 18),
                        ),
                      ],
                    ),
            ),
          if (r.data['gate_last_block'] != null) ...[
            const Divider(height: 12),
            Text(
              'Última reserva interrompida: ${gateReasons[r.data['gate_last_block']] ?? 'proteção alterada'}. Nenhuma nova tentativa.',
              style: const TextStyle(fontSize: 11, color: Color(0xff9b681d)),
            ),
          ],
        ],
      ),
    );
  }

  Widget controls(BuildContext context) {
    final r = run, l = listing;
    final currentExists =
        l?.runs.any((x) => x['plan_version'] == widget.plan.version) ?? false;
    final can = r != null && r.enabled && !busy && !checkRequired;
    final pending = r?.pending;
    final previous = l?.runs ?? [];
    final hasWA = widget.plan.blocks.any((x) => x.channel == 'whatsapp');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.plan.title,
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
        ),
        Text(
          'Planejamento salvo • versão ${widget.plan.version}',
          style: const TextStyle(fontSize: 12, color: muted),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: emerald.withValues(alpha: .07),
            borderRadius: BorderRadius.circular(12),
          ),
          child: const Row(
            children: [
              Icon(Icons.shield_outlined, color: emerald),
              SizedBox(width: 9),
              Expanded(
                child: Text(
                  'Ambiente fictício. Cada etapa exige ação manual, sem conexão ou disparo real.',
                  style: TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
        ),
        if (busy) ...[
          const SizedBox(height: 10),
          const LinearProgressIndicator(),
        ],
        if (error != null) ...[
          const SizedBox(height: 12),
          Text(error!, style: const TextStyle(color: Color(0xff9b3434))),
        ],
        if (checkRequired)
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text(
              'Novas ações bloqueadas até atualizar o estado.',
              style: TextStyle(fontSize: 12, color: muted),
            ),
          ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: busy ? null : () => load(),
          icon: const Icon(Icons.refresh),
          label: const Text('Atualizar fila'),
        ),
        if (l != null && !l.available) ...[
          const SizedBox(height: 12),
          const Text('O registro de testes ainda não está instalado.'),
        ],
        if (l != null && l.available && !l.enabled) ...[
          const SizedBox(height: 12),
          const Text('Laboratório não habilitado nesta organização.'),
        ],
        if (previous.isNotEmpty) ...[
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            key: ValueKey('sandbox-select-${r?.id}'),
            initialValue: r?.id,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Execuções salvas',
              border: OutlineInputBorder(),
            ),
            items: [
              for (final p in previous)
                DropdownMenuItem(
                  value: str(p['id']),
                  child: Text(
                    'Versão ${p['plan_version']} · ${sandboxStates[p['id'] == r?.id ? r?.state : p['state']]}',
                  ),
                ),
            ],
            onChanged: busy
                ? null
                : (id) {
                    if (id != null) load(select: id);
                  },
          ),
        ],
        if (!currentExists && l?.enabled == true) ...[
          const SizedBox(height: 12),
          Text(
            hasWA
                ? 'Crie uma fila de ensaio para os blocos WhatsApp desta versão.'
                : 'Este planejamento não possui blocos WhatsApp para o laboratório.',
            style: const TextStyle(fontSize: 12, color: muted),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: busy || checkRequired || !hasWA ? null : create,
              icon: const Icon(Icons.playlist_add),
              label: Text(
                l?.integratedAvailable == true
                    ? 'Criar fila protegida'
                    : 'Criar fila de teste',
              ),
            ),
          ),
        ],
        if (r != null) ...[
          const SizedBox(height: 18),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Controle da fila',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
                ),
              ),
              badge(sandboxStates[r.state]!, stateColor(r.state)),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            'WhatsApp fictício • ${r.actorCount} atores • ${r.blockCount} blocos',
            style: const TextStyle(fontSize: 12, color: muted),
          ),
          if (r.omitted > 0)
            Text(
              '${r.omitted} bloco(s) de outros canais fora do ensaio.',
              style: const TextStyle(fontSize: 12, color: muted),
            ),
          if (!r.current)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                'A versão original mudou. Retomada e avanço bloqueados.',
                style: TextStyle(
                  color: Color(0xff9b3434),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          if (r.integrated) ...[const SizedBox(height: 12), gatePanel(r, can)],
          if (r.statusEnabled && widget.api is SandboxStatusBackend) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: busy || checkRequired
                    ? null
                    : () async {
                        await openSandboxStatus(
                          context,
                          api: widget.api as SandboxStatusBackend,
                          session: widget.session,
                          brand: widget.brand,
                          run: r,
                        );
                        if (mounted) await load(select: r.id);
                      },
                icon: const Icon(Icons.fact_check_outlined),
                label: const Text('Status de entrega'),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (r.state == 'paused')
                FilledButton.icon(
                  onPressed: can && r.current && r.gateReady && r.nextConsent
                      ? () => act('start')
                      : null,
                  icon: const Icon(Icons.play_arrow),
                  label: Text(r.revision == 1 ? 'Iniciar' : 'Retomar'),
                ),
              if (r.state == 'running')
                OutlinedButton.icon(
                  onPressed: can ? () => act('pause') : null,
                  icon: const Icon(Icons.pause),
                  label: const Text('Pausar'),
                ),
              if (!r.terminal)
                OutlinedButton.icon(
                  onPressed: can ? () => act('stop') : null,
                  icon: const Icon(Icons.stop_circle_outlined),
                  label: const Text('Interromper fila'),
                ),
            ],
          ),
          const SizedBox(height: 14),
          if (!r.terminal) ...[
            const Text(
              'Cenário da próxima etapa',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              key: ValueKey('sandbox-scenario-$scenario'),
              initialValue: scenario,
              isExpanded: true,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                labelText: 'Evento fictício',
              ),
              items: [
                for (final e in sandboxScenarios.entries)
                  if (e.key != 'callback_only' || r.statusEnabled)
                    DropdownMenuItem(
                      value: e.key,
                      child: Text(e.value, overflow: TextOverflow.ellipsis),
                    ),
              ],
              onChanged: can && pending == null
                  ? (v) {
                      if (v != null) setState(() => scenario = v);
                    }
                  : null,
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed:
                    can &&
                        r.current &&
                        r.gateReady &&
                        r.nextConsent &&
                        r.state == 'running' &&
                        pending == null &&
                        r.count('queued') > 0
                    ? () => act('process')
                    : null,
                icon: const Icon(Icons.skip_next_outlined),
                label: const Text('Processar próxima etapa'),
              ),
            ),
          ],
          if (pending != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xff9b681d).withValues(alpha: .09),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.lock_clock_outlined,
                        color: Color(0xff9b681d),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          sandboxTaskStates[pending['state']]!,
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    pending['state'] == 'failed'
                        ? 'Falha comprovadamente sem aceite. Só permite nova tentativa após revisão explícita.'
                        : 'A etapa seguinte permanece bloqueada até conferir a evidência. Não há reenvio automático.',
                    style: const TextStyle(fontSize: 12),
                  ),
                  if (pending['state'] == 'leased') ...[
                    const SizedBox(height: 6),
                    Text(
                      pending['lease_expired'] == true
                          ? 'Reserva expirada. Consulte o recibo antes de qualquer avanço.'
                          : 'Reserva de 30 s. Atualize ou consulte o recibo; ausência não comprova falha.',
                      style: const TextStyle(fontSize: 11, color: muted),
                    ),
                  ],
                  const SizedBox(height: 8),
                  if (pending['state'] == 'failed')
                    OutlinedButton.icon(
                      onPressed:
                          can &&
                              r.current &&
                              r.gateReady &&
                              r.nextConsent &&
                              !r.terminal &&
                              (pending['attempts'] as int) < 3
                          ? () => act('retry')
                          : null,
                      icon: const Icon(Icons.replay),
                      label: const Text('Preparar nova tentativa'),
                    )
                  else
                    OutlinedButton.icon(
                      onPressed: can ? () => act('reconcile') : null,
                      icon: const Icon(Icons.receipt_long_outlined),
                      label: const Text('Consultar recibo'),
                    ),
                ],
              ),
            ),
          ],
          if (!r.integrated) ...[
            const SizedBox(height: 16),
            const Text(
              'Consentimento fictício',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            for (final a in r.actors)
              Row(
                children: [
                  Icon(
                    a['consent'] == true
                        ? Icons.verified_user_outlined
                        : Icons.gpp_bad_outlined,
                    size: 17,
                    color: a['consent'] == true ? emerald : muted,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      'Ator ${a['actor']} · ${a['consent'] == true ? 'Autorizado' : 'Retirado'}',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  TextButton(
                    onPressed: can && !r.terminal && a['consent'] == true
                        ? () => act('withdraw', actor: a['actor'] as int)
                        : null,
                    child: const Text('Retirar'),
                  ),
                ],
              ),
          ],
        ],
      ],
    );
  }

  Widget report() {
    final r = run;
    if (r == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 42, horizontal: 12),
        child: Column(
          children: [
            Container(
              width: 76,
              height: 76,
              decoration: BoxDecoration(
                color: emerald.withValues(alpha: .08),
                borderRadius: BorderRadius.circular(22),
              ),
              child: const Icon(Icons.playlist_play, color: emerald, size: 40),
            ),
            const SizedBox(height: 16),
            const Text(
              'Ensaiar antes de executar',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 20),
            ),
            const SizedBox(height: 8),
            const Text(
              'Veja a ordem das etapas, as confirmações e os bloqueios sem acionar canais reais.',
              textAlign: TextAlign.center,
              style: TextStyle(color: muted),
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Monitoramento da fila',
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
        ),
        Text(
          'Versão ${r.version} · revisão da fila ${r.revision} · somente simulação',
          style: const TextStyle(fontSize: 12, color: muted),
        ),
        if (checkRequired) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xff9b681d).withValues(alpha: .09),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Text(
              'Última leitura confirmada · desatualizada. Não presuma falha; atualize a fila.',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: Color(0xff9b681d),
              ),
            ),
          ),
        ],
        const SizedBox(height: 10),
        Row(
          children: [
            metric('Na fila', r.count('queued'), muted),
            const SizedBox(width: 8),
            metric('Confirmados (QA)', r.count('confirmed'), emerald),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            metric(
              'Pendências',
              r.count('leased') + r.count('uncertain') + r.count('failed'),
              const Color(0xff9b681d),
            ),
            const SizedBox(width: 8),
            metric(
              'Bloqueadas / canceladas',
              r.count('blocked') + r.count('cancelled'),
              const Color(0xff9a4747),
            ),
          ],
        ),
        const SizedBox(height: 15),
        Row(
          children: [
            const Expanded(
              child: Text(
                'Etapas ordenadas',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
            Text(
              '${r.tasks.length} etapas',
              style: const TextStyle(fontSize: 12, color: muted),
            ),
          ],
        ),
        const SizedBox(height: 8),
        for (final t in r.tasks)
          Container(
            margin: const EdgeInsets.only(bottom: 7),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              border: Border.all(color: const Color(0xffdce4dd)),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Container(
                  width: 31,
                  height: 31,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: stateColor(str(t['state'])).withValues(alpha: .09),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Text(
                    str(t['seq']),
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: stateColor(str(t['state'])),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Ator ${t['actor']} · bloco ${t['block_order']}',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        '${campaignTypeLabels[t['block_type']] ?? t['block_type']} · ${t['attempts']} tentativa(s)',
                        style: const TextStyle(color: muted, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                badge(
                  sandboxTaskStates[t['state']]!,
                  stateColor(str(t['state'])),
                ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        const Text(
          'Recibos do provedor fictício',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        if (r.events.isEmpty)
          Text(
            checkRequired
                ? 'Nenhum recibo na última leitura. A situação atual ainda requer conferência.'
                : 'Nenhuma etapa foi aceita pelo simulador.',
            style: const TextStyle(color: muted, fontSize: 12),
          )
        else
          for (final e in r.events.reversed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  Icon(
                    e['outcome'] == 'accepted'
                        ? Icons.receipt_long_outlined
                        : Icons.error_outline,
                    color: e['outcome'] == 'accepted'
                        ? emerald
                        : const Color(0xff9b681d),
                    size: 19,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Etapa ${e['seq']} · tentativa ${e['attempt']}\n${e['fake_receipt']}',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  badge(
                    e['outcome'] == 'accepted'
                        ? 'Aceite fictício'
                        : 'Não aceito',
                    e['outcome'] == 'accepted'
                        ? emerald
                        : const Color(0xff9b681d),
                  ),
                ],
              ),
            ),
        const SizedBox(height: 8),
        const Text(
          'Nenhum disparo real. Os recibos são gravados no laboratório e não representam entrega.',
          style: TextStyle(color: muted, fontSize: 11),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width,
        mobile = width < 600,
        wide = width >= 1160;
    final h = MediaQuery.sizeOf(context).height;
    final content = Column(
      mainAxisSize: mobile || wide ? MainAxisSize.max : MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 15, 12, 12),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: emerald.withValues(alpha: .09),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: const Icon(Icons.playlist_play, color: emerald),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Laboratório de fila',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    Text(
                      'Pausa, confirmação e retomada',
                      style: TextStyle(color: muted, fontSize: 12),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Fechar laboratório',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Flexible(
          fit: mobile || wide ? FlexFit.tight : FlexFit.loose,
          child: wide
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: 400,
                      child: SingleChildScrollView(
                        key: const ValueKey('sandbox-control-scroll'),
                        padding: const EdgeInsets.all(20),
                        child: controls(context),
                      ),
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(
                      child: SingleChildScrollView(
                        key: const ValueKey('sandbox-report-scroll'),
                        padding: const EdgeInsets.all(24),
                        child: report(),
                      ),
                    ),
                  ],
                )
              : SingleChildScrollView(
                  key: const ValueKey('sandbox-control-scroll'),
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      controls(context),
                      const SizedBox(height: 20),
                      const Divider(),
                      const SizedBox(height: 12),
                      report(),
                    ],
                  ),
                ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              const Icon(Icons.lock_outline, size: 17, color: muted),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Simulação isolada · nenhum envio real',
                  style: TextStyle(color: muted, fontSize: 12),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Concluir'),
              ),
            ],
          ),
        ),
      ],
    );
    return mobile
        ? Dialog.fullscreen(child: SafeArea(child: content))
        : Dialog(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: wide ? 1100 : 680,
                maxHeight: h * .90,
                minHeight: wide ? h * .86 : 0,
              ),
              child: content,
            ),
          );
  }
}
