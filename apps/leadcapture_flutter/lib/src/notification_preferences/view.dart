import 'package:flutter/material.dart';
import '../backend.dart';
import '../design.dart';
import 'api.dart';
import 'controller.dart';

const _line = Color(0xffe1e5e1),
    _amber = Color(0xff96601e),
    _danger = Color(0xffa92f28);
const _cats = {
  'account_security': 'Conta e segurança',
  'whatsapp': 'WhatsApp e conexões',
  'leads': 'Captação',
  'clients': 'Clientes',
  'sales': 'Vendas',
  'commissions': 'Comissões',
  'tasks': 'Tarefas',
  'campaigns': 'Campanhas',
  'support': 'Suporte',
  'inventory': 'Estoque',
  'orders': 'Pedidos e entregas',
  'system': 'Sistema',
  'onboarding': 'Relacionamento',
  'reports': 'Relatórios',
};
const _channels = {
  'in_app_enabled': 'In-app',
  'push_enabled': 'Push',
  'sound_enabled': 'Som',
};
const _icons = {
  'in_app_enabled': Icons.notifications_none,
  'push_enabled': Icons.phone_android,
  'sound_enabled': Icons.volume_up_outlined,
};

class NotificationPreferencesView extends StatefulWidget {
  const NotificationPreferencesView({
    super.key,
    required this.session,
    required this.brand,
    required this.api,
    required this.onBusy,
    required this.onDirty,
    required this.onLogout,
  });
  final Session session;
  final String brand;
  final NotificationPreferencesBackend api;
  final ValueChanged<bool> onBusy, onDirty;
  final Future<void> Function() onLogout;
  @override
  State<NotificationPreferencesView> createState() =>
      _NotificationPreferencesViewState();
}

class _NotificationPreferencesViewState
    extends State<NotificationPreferencesView> {
  late final PreferenceController c;
  String category = '', query = '';
  bool lastBusy = false, lastDirty = false;
  @override
  void initState() {
    super.initState();
    c = PreferenceController(widget.session, widget.brand, widget.api);
    c.addListener(notifyParent);
    c.load();
  }

  void notifyParent() {
    final busy = c.saving, dirty = c.draft.isNotEmpty;
    if (busy == lastBusy && dirty == lastDirty) return;
    lastBusy = busy;
    lastDirty = dirty;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        widget.onBusy(c.saving);
        widget.onDirty(c.draft.isNotEmpty);
      }
    });
  }

  @override
  void dispose() {
    c.removeListener(notifyParent);
    c.dispose();
    super.dispose();
  }

  void toast(String message) {
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> save() async {
    if (!c.editable || c.draft.isEmpty) return;
    final has = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Salvar preferências da conta?'),
        content: Text(
          'As ${c.dirtyCount} alterações valem para o app administrativo em todas as suas organizações e podem afetar dispositivos já cadastrados no sistema atual. Nenhuma notificação será enviada agora.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Voltar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Salvar para toda a conta'),
          ),
        ],
      ),
    );
    if (has == true && mounted) {
      final ok = await c.save();
      if (ok) toast('Preferências da conta atualizadas.');
    }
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
  Widget info(
    String title,
    String detail,
    IconData icon, {
    Color tone = emerald,
  }) => box(
    Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: tone.withValues(alpha: .09),
            borderRadius: BorderRadius.circular(11),
          ),
          child: Icon(icon, color: tone, size: 22),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 15,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                detail,
                style: const TextStyle(
                  color: muted,
                  fontSize: 12,
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
  Widget channel(PreferenceEvent e, String key) {
    final p = e.channels[key]!, value = c.value(e, key);
    final label = p.supported
        ? p.mandatory
              ? 'Obrigatório'
              : value
              ? 'Permitido'
              : 'Desativado'
        : 'Indisponível';
    return Expanded(
      child: Column(
        children: [
          Icon(_icons[key], size: 20, color: p.supported ? emerald : muted),
          const SizedBox(height: 5),
          Text(
            _channels[key]!,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          ),
          Tooltip(
            message: p.supported
                ? p.mandatory
                      ? 'Não pode ser desativado quando obrigatório'
                      : 'Preferência da conta'
                : 'Este evento não oferece esse canal',
            child: Semantics(
              label: '${e.title} · ${_channels[key]}',
              child: Switch(
                key: ValueKey('preference-${e.key}-$key'),
                value: value,
                onChanged: c.editable && p.editable
                    ? (v) => c.set(e, key, v)
                    : null,
              ),
            ),
          ),
          Text(
            label,
            style: TextStyle(fontSize: 10, color: p.mandatory ? _amber : muted),
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  Widget event(PreferenceEvent e) => box(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                e.title,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  height: 1.2,
                ),
              ),
            ),
            if (e.critical)
              const Icon(Icons.warning_amber_rounded, color: _danger, size: 19),
          ],
        ),
        const SizedBox(height: 5),
        Text(
          _cats[e.category] ?? e.category,
          style: const TextStyle(color: muted, fontSize: 11),
        ),
        if (e.description.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            e.description,
            style: const TextStyle(color: muted, fontSize: 12, height: 1.4),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
        ],
        const SizedBox(height: 12),
        const Divider(height: 1),
        const SizedBox(height: 12),
        Row(children: [for (final key in preferenceChannels) channel(e, key)]),
        if (c.draft.containsKey(e.key)) ...[
          const SizedBox(height: 8),
          const Text(
            'Alteração não salva',
            style: TextStyle(
              color: _amber,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ],
    ),
  );
  Widget contents() {
    final snapshot = c.snapshot;
    final categories =
        snapshot?.events.map((e) => e.category).toSet().toList() ?? [];
    categories.sort();
    final effectiveCategory = categories.contains(category) ? category : '';
    final visible =
        snapshot?.events
            .where(
              (e) =>
                  (effectiveCategory.isEmpty ||
                      e.category == effectiveCategory) &&
                  (query.isEmpty ||
                      ('${e.title} ${e.description} ${_cats[e.category] ?? e.category}')
                          .toLowerCase()
                          .contains(query.toLowerCase())),
            )
            .toList() ??
        [];
    return LayoutBuilder(
      builder: (_, constraints) {
        final width = constraints.maxWidth,
            cols = width >= 1150
                ? 3
                : width >= 720
                ? 2
                : 1,
            pad = width >= 720 ? 24.0 : 16.0,
            gap = 12.0;
        final cardWidth = (width - pad * 2 - gap * (cols - 1)) / cols;
        return ListView(
          padding: EdgeInsets.all(pad),
          children: [
            Row(
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Preferências',
                        style: TextStyle(
                          fontSize: 27,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -.8,
                        ),
                      ),
                      Text(
                        'Escolha como receber os avisos.',
                        style: TextStyle(color: muted, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Atualizar preferências',
                  onPressed: c.saving ? null : () => c.load(),
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
            const SizedBox(height: 16),
            info(
              'Preferências da conta',
              'Valem para todas as suas organizações no app administrativo, não apenas a marca selecionada.',
              Icons.account_circle_outlined,
            ),
            const SizedBox(height: 10),
            info(
              'Push neste Flutter • em preparação',
              snapshot?.devices == null
                  ? 'O registro do dispositivo ainda não está habilitado. Nenhum token, permissão ou teste de envio será solicitado neste piloto.'
                  : '${snapshot!.devices} dispositivo(s) admin cadastrado(s) no sistema atual. Este Flutter ainda não registra dispositivos nem envia teste. As preferências abaixo afetam o sistema atual.',
              Icons.phonelink_lock_outlined,
              tone: _amber,
            ),
            if (c.error != null) ...[
              const SizedBox(height: 10),
              info(
                c.stale ? 'Consulta anterior' : 'Atenção',
                c.error!,
                Icons.info_outline,
                tone: _amber,
              ),
            ],
            if (snapshot != null && !snapshot.editable) ...[
              const SizedBox(height: 10),
              info(
                'Modo consulta',
                'A edição ainda não está habilitada para esta conta.',
                Icons.lock_outline,
              ),
            ],
            if (c.loading && snapshot == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 26),
                child: LinearProgressIndicator(minHeight: 3),
              ),
            if (c.expired)
              FilledButton(
                onPressed: widget.onLogout,
                child: const Text('Entrar novamente'),
              ),
            if (snapshot != null) ...[
              const SizedBox(height: 18),
              TextField(
                enabled: !c.saving,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: 'Buscar eventos',
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(13),
                    borderSide: BorderSide.none,
                  ),
                ),
                onChanged: (v) => setState(() => query = v.trim()),
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border.all(color: _line),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: categories.contains(category) ? category : '',
                    isExpanded: true,
                    items: [
                      const DropdownMenuItem(
                        value: '',
                        child: Text('Todas as categorias'),
                      ),
                      for (final k in categories)
                        DropdownMenuItem(
                          value: k,
                          child: Text(
                            _cats[k] ?? k,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: c.saving
                        ? null
                        : (v) => setState(() => category = v ?? ''),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                '${visible.length} evento(s)',
                style: const TextStyle(color: muted, fontSize: 12),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final e in visible)
                    SizedBox(width: cardWidth, child: event(e)),
                ],
              ),
              if (visible.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(child: Text('Nenhum evento neste filtro.')),
                ),
              const SizedBox(height: 14),
              const Text(
                'In-app, Push e Som são preferências de entrega. Elas não alteram o histórico de avisos nem iniciam envio.',
                style: TextStyle(color: muted, fontSize: 11, height: 1.4),
              ),
            ],
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (_, __) => Column(
      children: [
        Expanded(child: contents()),
        if (c.draft.isNotEmpty)
          Container(
            color: Colors.white,
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${c.dirtyCount} alterações',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: c.saving ? null : c.discard,
                  child: const Text('Descartar'),
                ),
                FilledButton(
                  onPressed: c.editable ? save : null,
                  child: Text(c.saving ? 'Salvando…' : 'Salvar'),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}
