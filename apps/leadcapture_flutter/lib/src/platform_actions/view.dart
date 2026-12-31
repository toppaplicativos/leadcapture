import 'dart:async';
import 'package:flutter/material.dart';
import '../backend.dart';
import '../design.dart';
import '../orders/operations.dart' show OrderOperationMarker;
import 'api.dart';
import 'controller.dart';

const _paper = Color(0xfff5f7f5),
    _line = Color(0xffe1e5e1),
    _mint = Color(0xffe3f3e9),
    _amber = Color(0xff96601e),
    _danger = Color(0xffa92f28);
const taskStatusLabels = {
  'open': 'Aberta',
  'in_progress': 'Em andamento',
  'waiting': 'Aguardando',
  'escalated': 'Escalada',
  'completed': 'Concluída',
  'cancelled': 'Cancelada',
  'expired': 'Expirada',
  'reassigned': 'Reatribuída',
};
const _labels = {
  'open': 'Abertas',
  'overdue': 'Vencidas',
  'closed': 'Encerradas',
  'all': 'Todas',
};
const _targets = {
  'in_progress': 'Iniciar tarefa',
  'waiting': 'Colocar em espera',
  'completed': 'Concluir tarefa',
  'cancelled': 'Cancelar tarefa',
};
const _types = {
  'reply_lead': 'Atendimento',
  'send_proposal': 'Proposta',
  'call_customer': 'Contato',
  'approve_affiliate': 'Afiliados',
  'review_commission': 'Comissões',
  'resolve_support': 'Suporte',
  'reconnect_whatsapp': 'WhatsApp',
  'separate_order': 'Pedidos',
  'update_stock': 'Estoque',
  'approve_payout': 'Pagamento',
  'review_campaign': 'Campanhas',
  'fix_automation': 'Automações',
  'perform_post_sale': 'Pós-venda',
  'trigger_recurrence': 'Recorrência',
  'review_application': 'Candidatura',
};
const _routes = {
  '/pedidos': 'Pedidos',
  '/whatsapp': 'WhatsApp',
  '/mensagens': 'Mensagens',
  '/leads': 'Leads',
  '/clientes': 'Clientes',
  '/estoque': 'Estoque',
  '/produtos': 'Produtos',
};
Color _tone(PlatformTask t) => t.status == 'completed'
    ? emerald
    : ['cancelled', 'expired', 'reassigned'].contains(t.status)
    ? muted
    : t.overdue || t.priority == 'critical'
    ? _danger
    : ['urgent', 'high'].contains(t.priority)
    ? _amber
    : emerald;
IconData _icon(PlatformTask t) => switch (t.type) {
  'reply_lead' => Icons.chat_bubble_outline,
  'reconnect_whatsapp' => Icons.phone_in_talk_outlined,
  'separate_order' => Icons.receipt_long_outlined,
  'update_stock' => Icons.inventory_outlined,
  'approve_payout' || 'review_commission' => Icons.payments_outlined,
  'review_campaign' => Icons.campaign_outlined,
  _ => Icons.fact_check_outlined,
};
String _date(DateTime? raw) {
  if (raw == null) return 'Sem prazo';
  final d = raw.toLocal();
  return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')} · ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

class PlatformActionsView extends StatefulWidget {
  const PlatformActionsView({
    super.key,
    required this.session,
    required this.brand,
    required this.brandName,
    required this.api,
    required this.onNavigate,
    required this.onBusy,
    required this.onLogout,
    this.marker = const SecureTaskMarker(),
  });
  final Session session;
  final String brand, brandName;
  final PlatformActionsBackend api;
  final OrderOperationMarker marker;
  final ValueChanged<String> onNavigate;
  final ValueChanged<bool> onBusy;
  final Future<void> Function() onLogout;
  @override
  State<PlatformActionsView> createState() => _PlatformActionsViewState();
}

class _PlatformActionsViewState extends State<PlatformActionsView> {
  late final TaskController c;
  final search = TextEditingController(),
      scroll = ScrollController(keepScrollOffset: false);
  Timer? debounce;
  bool lastBusy = false;
  @override
  void initState() {
    super.initState();
    c = TaskController(widget.session, widget.brand, widget.api, widget.marker);
    c.addListener(busyChanged);
    c.initialize();
  }

  void busyChanged() {
    if (lastBusy == c.busy) return;
    lastBusy = c.busy;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onBusy(c.busy);
    });
  }

  @override
  void dispose() {
    c.removeListener(busyChanged);
    c.dispose();
    debounce?.cancel();
    search.dispose();
    scroll.dispose();
    super.dispose();
  }

  void toast(String message) {
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> change(PlatformTask task, String target) async {
    if (!c.editable || !task.actions.contains(target)) return;
    final status = await showDialog<String>(
      context: context,
      builder: (ctx) => _TaskStatusDialog(
        task: task,
        target: target,
        brandName: widget.brandName,
      ),
    );
    if (status == null || !mounted) return;
    try {
      await c.transition(task, target, status);
      if (c.pending == null) toast('Estado da tarefa atualizado.');
    } catch (_) {
      toast('Alteração não confirmada. Consulte o recibo.');
    }
  }

  Future<void> retire() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Encerrar tentativa não registrada?'),
        content: const Text(
          'Se a alteração já foi registrada, o servidor devolve o recibo. Caso contrário, a tentativa será encerrada e uma requisição atrasada não poderá aplicá-la.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Voltar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Encerrar tentativa'),
          ),
        ],
      ),
    );
    if (yes == true && mounted) await c.recover(retire: true);
  }

  void filter(String value) {
    if (c.busy || value == c.filter) return;
    debounce?.cancel();
    if (scroll.hasClients) scroll.jumpTo(0);
    c.filter = value;
    c.search = search.text.trim();
    c.load(clear: true);
  }

  Widget box(Widget child, {Color color = Colors.white}) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: color,
      border: Border.all(color: _line),
      borderRadius: BorderRadius.circular(15),
    ),
    child: child,
  );
  Widget alert(
    String title,
    String subtitle, {
    IconData icon = Icons.info_outline,
    Color color = emerald,
  }) => box(
    Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: color, size: 21),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
              Text(
                subtitle,
                style: const TextStyle(color: muted, fontSize: 12, height: 1.4),
              ),
            ],
          ),
        ),
      ],
    ),
  );
  Widget recovery() => box(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Confirmação pendente',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
        ),
        const SizedBox(height: 6),
        Text(
          c.error ?? 'Consulte o recibo antes de alterar outra tarefa.',
          style: const TextStyle(color: muted, fontSize: 13),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          children: [
            FilledButton.icon(
              onPressed: c.busy ? null : () => c.recover(),
              icon: const Icon(Icons.sync),
              label: const Text('Consultar confirmação'),
            ),
            OutlinedButton(
              onPressed: c.busy ? null : retire,
              child: const Text('Encerrar tentativa'),
            ),
          ],
        ),
      ],
    ),
  );
  Widget metric(String key, String label, IconData icon, Color tone) =>
      Expanded(
        child: InkWell(
          onTap: () => filter(key),
          borderRadius: BorderRadius.circular(13),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: c.filter == key ? tone : _line),
              borderRadius: BorderRadius.circular(13),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, color: tone, size: 19),
                const SizedBox(height: 8),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    c.snapshot?.counts[key]?.toString() ?? '—',
                    style: TextStyle(
                      color: tone,
                      fontSize: 25,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Text(label, style: const TextStyle(color: muted, fontSize: 11)),
              ],
            ),
          ),
        ),
      );
  Widget list(bool split) => RefreshIndicator(
    onRefresh: () => c.load(),
    child: ListView(
      controller: scroll,
      padding: EdgeInsets.all(split ? 21 : 16),
      children: [
        Row(
          children: [
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Tarefas da operação',
                    style: TextStyle(
                      fontSize: 25,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -.7,
                    ),
                  ),
                  Text(
                    'Acompanhe o trabalho e os prazos.',
                    style: TextStyle(color: muted, fontSize: 13),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Atualizar tarefas',
              onPressed: c.busy ? null : () => c.load(),
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            metric('open', 'Abertas', Icons.fact_check_outlined, emerald),
            const SizedBox(width: 8),
            metric('overdue', 'Vencidas', Icons.schedule_outlined, _danger),
            const SizedBox(width: 8),
            metric('closed', 'Encerradas', Icons.check_circle_outline, muted),
          ],
        ),
        const SizedBox(height: 13),
        TextField(
          controller: search,
          enabled: !c.busy,
          maxLength: 120,
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            hintText: 'Buscar tarefas',
            counterText: '',
            filled: true,
            fillColor: Colors.white,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(13),
              borderSide: BorderSide.none,
            ),
          ),
          onChanged: (v) {
            debounce?.cancel();
            debounce = Timer(const Duration(milliseconds: 330), () {
              if (scroll.hasClients) scroll.jumpTo(0);
              c.search = v.trim();
              c.load(clear: true);
            });
          },
        ),
        const SizedBox(height: 9),
        Wrap(
          spacing: 7,
          runSpacing: 6,
          children: [
            for (final e in _labels.entries)
              ChoiceChip(
                label: Text(e.value, style: const TextStyle(fontSize: 11)),
                selected: c.filter == e.key,
                showCheckmark: false,
                selectedColor: _mint,
                onSelected: c.busy ? null : (_) => filter(e.key),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (c.pending != null) ...[
          recovery(),
          const SizedBox(height: 12),
        ] else if (c.error != null) ...[
          alert(c.stale ? 'Exibindo consulta anterior' : 'Atenção', c.error!),
          const SizedBox(height: 12),
        ],
        if (c.snapshot != null && !c.snapshot!.enabled) ...[
          alert(
            'Modo consulta',
            'Alterações ainda não habilitadas nesta organização.',
          ),
          const SizedBox(height: 12),
        ],
        if (c.loading && c.items.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 18),
            child: LinearProgressIndicator(minHeight: 3),
          ),
        if (c.items.isEmpty && !c.loading && c.error == null)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 42),
            child: Column(
              children: [
                Icon(Icons.task_alt, size: 44, color: muted),
                SizedBox(height: 10),
                Text(
                  'Nenhuma tarefa neste filtro',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        for (final t in c.items) tile(t),
        if (c.snapshot?.more == true)
          TextButton.icon(
            onPressed: c.loading || c.busy ? null : () => c.load(append: true),
            icon: const Icon(Icons.expand_more),
            label: const Text('Carregar mais'),
          ),
        if (c.expired)
          FilledButton(
            onPressed: widget.onLogout,
            child: const Text('Entrar novamente'),
          ),
        const SizedBox(height: 8),
        const Text(
          'As tarefas registram a execução do trabalho. Não disparam operações externas.',
          style: TextStyle(color: muted, fontSize: 11),
        ),
      ],
    ),
  );
  Widget tile(PlatformTask t) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Material(
      color: c.selected?.id == t.id ? _mint : Colors.white,
      borderRadius: BorderRadius.circular(15),
      child: InkWell(
        borderRadius: BorderRadius.circular(15),
        onTap: c.busy ? null : () => c.choose(t),
        child: Container(
          decoration: BoxDecoration(
            border: Border.all(color: c.selected?.id == t.id ? emerald : _line),
            borderRadius: BorderRadius.circular(15),
          ),
          padding: const EdgeInsets.all(13),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 43,
                height: 43,
                decoration: BoxDecoration(
                  color: _tone(t).withValues(alpha: .10),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(_icon(t), color: _tone(t), size: 21),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      t.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: muted,
                        fontSize: 12,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 7),
                    Wrap(
                      spacing: 7,
                      runSpacing: 4,
                      children: [
                        Text(
                          taskStatusLabels[t.status] ?? t.status,
                          style: TextStyle(
                            color: _tone(t),
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          t.overdue ? 'Prazo vencido' : _date(t.due),
                          style: const TextStyle(color: muted, fontSize: 10),
                        ),
                        if (t.requiresEvidence)
                          const Text(
                            'Evidência',
                            style: TextStyle(
                              color: _amber,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: muted, size: 18),
            ],
          ),
        ),
      ),
    ),
  );
  Widget detail(bool split) {
    final t = c.selected;
    if (t == null) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.fact_check_outlined, size: 52, color: muted),
              SizedBox(height: 14),
              Text(
                'Escolha uma tarefa',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
              ),
              Text(
                'Confira o prazo e o próximo passo.',
                style: TextStyle(color: muted),
              ),
            ],
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(18),
      children: [
        if (!split)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: c.busy ? null : () => c.choose(null),
              icon: const Icon(Icons.arrow_back, size: 18),
              label: const Text('Voltar às tarefas'),
            ),
          ),
        if (c.pending != null && !split) ...[
          recovery(),
          const SizedBox(height: 12),
        ],
        box(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: _tone(t).withValues(alpha: .1),
                  borderRadius: BorderRadius.circular(15),
                ),
                child: Icon(_icon(t), size: 29, color: _tone(t)),
              ),
              const SizedBox(height: 17),
              Text(
                t.title,
                style: const TextStyle(
                  fontSize: 25,
                  fontWeight: FontWeight.w800,
                  height: 1.2,
                  letterSpacing: -.7,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  Text(
                    _types[t.type] ?? 'Operação',
                    style: TextStyle(
                      color: _tone(t),
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    taskStatusLabels[t.status] ?? t.status,
                    style: const TextStyle(color: muted, fontSize: 12),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  color: _paper,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.schedule_outlined,
                      color: t.overdue ? _danger : emerald,
                      size: 20,
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            t.overdue ? 'Prazo vencido' : 'Prazo da tarefa',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              color: t.overdue ? _danger : ink,
                            ),
                          ),
                          Text(
                            _date(t.due),
                            style: const TextStyle(color: muted, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              SelectableText(
                t.description.isEmpty
                    ? 'Sem descrição adicional.'
                    : t.description,
                style: const TextStyle(fontSize: 14, height: 1.6),
              ),
              if (t.completed != null) ...[
                const SizedBox(height: 8),
                Text(
                  'Encerrada em ${_date(t.completed)}',
                  style: const TextStyle(color: muted, fontSize: 12),
                ),
              ],
              if (t.completionNote.isNotEmpty) ...[
                const SizedBox(height: 16),
                alert(
                  'Observação de conclusão',
                  t.completionNote,
                  icon: Icons.notes_outlined,
                ),
              ],
              if (t.requiresEvidence) ...[
                const SizedBox(height: 16),
                alert(
                  'Evidência obrigatória',
                  'A conclusão e o cancelamento exigem o fluxo de evidências. Este piloto não permite ignorar essa exigência.',
                  icon: Icons.lock_outline,
                  color: _amber,
                ),
              ],
              const SizedBox(height: 18),
              if (t.route != null)
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: c.busy
                        ? null
                        : () => widget.onNavigate(t.route!),
                    icon: const Icon(Icons.arrow_forward),
                    label: Text('Abrir ${_routes[t.route]}'),
                  ),
                ),
              if (t.actions.isNotEmpty) ...[
                const Divider(),
                const Text(
                  'Registrar andamento',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 9),
                for (final a in t.actions)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: SizedBox(
                      width: double.infinity,
                      child: OutlinedButton(
                        onPressed: c.editable ? () => change(t, a) : null,
                        child: Text(_targets[a] ?? a),
                      ),
                    ),
                  ),
              ],
              const Text(
                'O status registra somente o andamento desta tarefa.',
                style: TextStyle(color: muted, fontSize: 11),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (_, __) => LayoutBuilder(
      builder: (_, box) {
        final split = box.maxWidth >= 700;
        if (!split && c.selected != null) return detail(false);
        return Row(
          children: [
            Expanded(flex: 5, child: list(split)),
            if (split) ...[
              const VerticalDivider(width: 1),
              Expanded(flex: 5, child: detail(true)),
            ],
          ],
        );
      },
    ),
  );
}

class _TaskStatusDialog extends StatefulWidget {
  const _TaskStatusDialog({
    required this.task,
    required this.target,
    required this.brandName,
  });
  final PlatformTask task;
  final String target, brandName;
  @override
  State<_TaskStatusDialog> createState() => _TaskStatusDialogState();
}

class _TaskStatusDialogState extends State<_TaskStatusDialog> {
  final note = TextEditingController();
  @override
  void dispose() {
    note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final terminal = ['completed', 'cancelled'].contains(widget.target);
    return AlertDialog(
      title: Text('${_targets[widget.target]}?'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.task.title,
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 9),
            Text(
              widget.target == 'completed'
                  ? 'Registre a conclusão somente depois de realizar e conferir o trabalho. Isto não executa pagamento, envio, atendimento ou outra operação.'
                  : widget.target == 'cancelled'
                  ? 'Cancela apenas esta tarefa. Não cancela pedidos, pagamentos ou contatos.'
                  : 'Atualiza apenas a situação desta tarefa em ${widget.brandName}.',
            ),
            if (terminal) ...[
              const SizedBox(height: 14),
              TextField(
                controller: note,
                maxLength: 400,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Observação (opcional)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Voltar'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, note.text.trim()),
          child: const Text('Confirmar status'),
        ),
      ],
    );
  }
}
