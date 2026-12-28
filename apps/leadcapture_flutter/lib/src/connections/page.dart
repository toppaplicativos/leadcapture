import 'dart:async';
import 'package:flutter/material.dart';
import '../backend.dart';
import '../design.dart';
import '../workspace/api.dart';
import '../workspace/desktop_navigation.dart';
import 'api.dart';
import 'controller.dart';

const _paper = Color(0xfff4f6f2);
const _accent = Color(0xff176245);
const _pale = Color(0xffe3f3e9);
const _amber = Color(0xff9c6323);
const _amberBg = Color(0xfffff2dc);

class ConnectionsPage extends StatefulWidget {
  const ConnectionsPage({
    super.key,
    required this.session,
    required this.workspace,
    required this.backend,
    required this.onLogout,
  });
  final Session session;
  final WorkspaceBackend workspace;
  final ConnectionsBackend backend;
  final Future<void> Function() onLogout;
  @override
  State<ConnectionsPage> createState() => _ConnectionsPageState();
}

class _ConnectionsPageState extends State<ConnectionsPage>
    with WidgetsBindingObserver {
  late final ConnectionsController state;
  Timer? _timer;
  bool _foreground = true;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    state = ConnectionsController(
      widget.session,
      widget.workspace,
      widget.backend,
    );
    state.initialize();
    _timer = Timer.periodic(const Duration(seconds: 6), (_) {
      if (!_foreground || state.writing) return;
      if (state.selectedId != null) {
        state.pollLink();
      } else {
        state.load(quiet: true);
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    state.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycle) {
    _foreground = lifecycle == AppLifecycleState.resumed;
    if (!_foreground) {
      state.suspendLink();
    } else if (state.selectedId != null) {
      state.pollLink();
    } else {
      state.load(quiet: true);
    }
  }

  void path(String p) => openDesktopDestination(
    context,
    path: p,
    currentPath: '/whatsapp',
    session: widget.session,
    access: state.access,
    enabled: !state.writing && !state.expired,
  );
  Future<void> chooseBrand() async {
    if (state.writing) return;
    final b = await showModalBottomSheet<BrandChoice>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 4, 20, 14),
              child: Text(
                'Organização',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
              ),
            ),
            ...state.brands.map(
              (b) => ListTile(
                leading: const Icon(Icons.business_outlined),
                title: Text(b.name),
                enabled: b.available,
                trailing: b.id == state.brand?.id
                    ? const Icon(Icons.check, color: _accent)
                    : null,
                onTap: b.available ? () => Navigator.pop(c, b) : null,
              ),
            ),
          ],
        ),
      ),
    );
    if (b != null && mounted && b.id != state.brand?.id) {
      await state.initialize(b);
    }
  }

  Future<void> create() async {
    if (!state.ready || state.writing) return;
    final b = state.brand!.id;
    final name = await showDialog<String>(
      context: context,
      builder: (c) => _NewConnectionDialog(brand: state.brand!.name),
    );
    if (name == null || !mounted || b != state.brand?.id) return;
    final c = await state.create(name, state.newOperation());
    if (c != null && mounted && b == state.brand?.id) await connect(c);
  }

  Future<void> connect(WhatsAppConnection item) async {
    if (state.writing || item.connected) return;
    state.openLink(item);
    if (state.selectedId != item.id) return;
    if (item.connecting) state.pollLink();
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (c) => _LinkDialog(state: state),
    );
    if (mounted) {
      state.hideLink();
      state.load();
    }
  }

  Future<void> disconnect(WhatsAppConnection item) async {
    final b = state.brand?.id;
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        constraints: const BoxConstraints(maxWidth: 520),
        title: Text(
          item.connecting ? 'Interromper tentativa?' : 'Desconectar número?',
        ),
        content: Text(
          'A seção “${item.name}” da organização ${state.brand?.name} '
          'deixará de enviar e receber mensagens até ser conectada novamente. '
          'O histórico será preservado.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xff94332b),
            ),
            onPressed: () => Navigator.pop(c, true),
            child: Text(item.connecting ? 'Interromper' : 'Desconectar'),
          ),
        ],
      ),
    );
    if (yes == true && mounted && b == state.brand?.id) {
      await state.disconnect(item);
    }
  }

  Widget _header(bool compact) => Container(
    color: Colors.white,
    height: compact ? 64 : 72,
    padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 24),
    child: Row(
      children: [
        IconButton(
          onPressed: state.writing ? null : () => path('/assistente'),
          tooltip: 'Assistente',
          icon: const Icon(Icons.arrow_back_rounded),
        ),
        if (!compact) ...[
          const Wordmark(),
          const SizedBox(width: 18),
          Container(height: 26, width: 1, color: line),
          const SizedBox(width: 18),
        ],
        const Expanded(
          child: Text(
            'WhatsApp',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (!compact) const DesktopMenuSwitch(),
        Flexible(
          child: TextButton.icon(
            onPressed: state.writing ? null : chooseBrand,
            icon: const Icon(Icons.business_outlined, size: 17),
            label: Text(
              state.brand?.name ?? 'Organização',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            style: TextButton.styleFrom(foregroundColor: ink),
          ),
        ),
        IconButton(
          onPressed: state.writing || state.loading ? null : () => state.load(),
          tooltip: 'Atualizar conexões',
          icon: const Icon(Icons.refresh_rounded),
        ),
      ],
    ),
  );
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: state,
    builder: (c, _) {
      final compact = MediaQuery.sizeOf(c).width < 690;
      return Scaffold(
        backgroundColor: _paper,
        body: SafeArea(
          child: Column(
            children: [
              _header(compact),
              Expanded(
                child: DesktopMenuFrame(
                  currentPath: '/whatsapp',
                  access: state.access,
                  enabled: !state.writing,
                  onPath: path,
                  child: state.initializing
                      ? _skeleton()
                      : !state.ready
                      ? _unavailable()
                      : LayoutBuilder(builder: (c, b) => _body(b.maxWidth)),
                ),
              ),
              if (compact && state.ready) _bottomNav(),
            ],
          ),
        ),
      );
    },
  );
  Widget _skeleton() =>
      const Center(child: CircularProgressIndicator(color: _accent));
  Widget _unavailable() => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 480),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.link_off_rounded, size: 46, color: muted),
            const SizedBox(height: 18),
            Text(
              state.expired ? 'Sua sessão expirou.' : 'WhatsApp indisponível',
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Text(
              state.error ??
                  'Selecione uma organização com acesso ao módulo WhatsApp.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: muted),
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: state.expired ? widget.onLogout : chooseBrand,
              child: Text(
                state.expired ? 'Entrar novamente' : 'Selecionar organização',
              ),
            ),
            if (!state.expired)
              TextButton(
                onPressed: () => state.initialize(),
                child: const Text('Tentar novamente'),
              ),
          ],
        ),
      ),
    ),
  );
  Widget _bottomNav() => Container(
    color: Colors.white,
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceAround,
      children: [
        for (final item in const [
          (Icons.auto_awesome_outlined, 'Assistente', '/assistente'),
          (Icons.people_outline, 'Leads', '/leads'),
          (Icons.chat_bubble_outline, 'Mensagens', '/mensagens'),
          (Icons.link, 'WhatsApp', '/whatsapp'),
        ])
          Expanded(
            child: InkWell(
              onTap: item.$3 == '/whatsapp' ? null : () => path(item.$3),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 2),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      item.$1,
                      color: item.$3 == '/whatsapp' ? _accent : muted,
                      size: 22,
                    ),
                    const SizedBox(height: 3),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        item.$2,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: item.$3 == '/whatsapp' ? _accent : muted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    ),
  );
  Widget _body(double width) {
    final mobile = width < 690, wide = width >= 1040;
    final canWrite = !state.writing;
    final list = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Seções da organização',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -.5,
                ),
              ),
            ),
            IconButton.filledTonal(
              onPressed: state.loading || state.writing
                  ? null
                  : () => state.load(),
              tooltip: 'Atualizar lista',
              icon: const Icon(Icons.refresh, size: 19),
              style: IconButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: _accent,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (state.error != null) _warning(state.error!),
        if (state.unlinkWarning != null) _warning(state.unlinkWarning!),
        if (state.loading && state.items.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator(color: _accent)),
          )
        else if (state.items.isEmpty)
          _empty()
        else
          for (final item in state.items) ...[
            _ConnectionCard(
              item: item,
              enabled: canWrite,
              onConnect: () => connect(item),
              onDisconnect: () => disconnect(item),
              onInbox: () => path('/mensagens'),
            ),
            const SizedBox(height: 10),
          ],
      ],
    );
    final guide = _InfoPanel(
      brand: state.brand!.name,
      onInbox: () => path('/mensagens'),
    );
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        mobile ? 16 : 28,
        mobile ? 18 : 28,
        mobile ? 16 : 28,
        24,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1180),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (mobile) ...[
                const Text(
                  'CONEXÕES',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 2,
                    color: _accent,
                  ),
                ),
                const SizedBox(height: 5),
                const Text(
                  'Central do WhatsApp',
                  style: TextStyle(
                    fontSize: 28,
                    letterSpacing: -1,
                    fontWeight: FontWeight.w800,
                    height: 1.15,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Seus números, na organização certa.',
                  style: TextStyle(color: muted, fontSize: 13),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: _accent),
                    onPressed: canWrite ? create : null,
                    icon: const Icon(Icons.add_link),
                    label: const Text('Nova seção'),
                  ),
                ),
              ] else
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: const [
                          Text(
                            'CONEXÕES',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 2,
                              color: _accent,
                            ),
                          ),
                          SizedBox(height: 5),
                          Text(
                            'Central do WhatsApp',
                            style: TextStyle(
                              fontSize: 32,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -1.3,
                              height: 1.1,
                            ),
                          ),
                          SizedBox(height: 8),
                          Text(
                            'Gerencie os números e acompanhe a saúde de cada seção.',
                            style: TextStyle(color: muted),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 16),
                    FilledButton.icon(
                      onPressed: canWrite ? create : null,
                      style: FilledButton.styleFrom(backgroundColor: _accent),
                      icon: const Icon(Icons.add_link),
                      label: const Text('Nova seção'),
                    ),
                  ],
                ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: _Metric(
                      value: state.online,
                      label: 'Conectadas',
                      icon: Icons.check_circle_outline,
                      accent: _accent,
                      background: _pale,
                    ),
                  ),
                  SizedBox(width: mobile ? 6 : 12),
                  Expanded(
                    child: _Metric(
                      value: state.waiting,
                      label: 'Em vínculo',
                      icon: Icons.schedule_outlined,
                      accent: _amber,
                      background: _amberBg,
                    ),
                  ),
                  SizedBox(width: mobile ? 6 : 12),
                  Expanded(
                    child: _Metric(
                      value: state.offline,
                      label: 'Desconectadas',
                      icon: Icons.link_off_rounded,
                      accent: muted,
                      background: const Color(0xffefefed),
                    ),
                  ),
                ],
              ),
              SizedBox(height: mobile ? 20 : 26),
              if (wide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 2, child: list),
                    const SizedBox(width: 22),
                    Expanded(child: guide),
                  ],
                )
              else ...[
                list,
                const SizedBox(height: 14),
                guide,
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _warning(String msg) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: _amberBg,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      children: [
        const Icon(Icons.info_outline, size: 18, color: _amber),
        const SizedBox(width: 8),
        Expanded(
          child: Text(msg, style: const TextStyle(fontSize: 12, color: _amber)),
        ),
      ],
    ),
  );
  Widget _empty() => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(22),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: line),
    ),
    child: Column(
      children: const [
        Icon(Icons.phone_android_rounded, color: _accent, size: 42),
        SizedBox(height: 12),
        Text(
          'Nenhuma seção ainda',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
        ),
        SizedBox(height: 6),
        Text(
          'Crie uma seção e vincule seu número por QR ou código.',
          style: TextStyle(color: muted, fontSize: 13),
          textAlign: TextAlign.center,
        ),
      ],
    ),
  );
}

class _Metric extends StatelessWidget {
  const _Metric({
    required this.value,
    required this.label,
    required this.icon,
    required this.accent,
    required this.background,
  });
  final int value;
  final String label;
  final IconData icon;
  final Color accent, background;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: line),
      borderRadius: BorderRadius.circular(15),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 31,
          height: 31,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Icon(icon, size: 17, color: accent),
        ),
        const SizedBox(height: 7),
        Text(
          '$value',
          style: const TextStyle(
            fontSize: 25,
            fontWeight: FontWeight.w800,
            height: 1,
            letterSpacing: -.6,
          ),
        ),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: muted,
            ),
          ),
        ),
      ],
    ),
  );
}

class _ConnectionCard extends StatelessWidget {
  const _ConnectionCard({
    required this.item,
    required this.enabled,
    required this.onConnect,
    required this.onDisconnect,
    required this.onInbox,
  });
  final WhatsAppConnection item;
  final bool enabled;
  final VoidCallback onConnect, onDisconnect, onInbox;
  String _date(DateTime? d) => d == null
      ? 'Sem conexão anterior'
      : 'Última conexão • ${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}';
  @override
  Widget build(BuildContext context) {
    final color = item.connected
        ? _accent
        : item.connecting
        ? _amber
        : muted;
    final bg = item.connected
        ? _pale
        : item.connecting
        ? _amberBg
        : const Color(0xffefefed);
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: line),
      ),
      child: Padding(
        padding: const EdgeInsets.all(15),
        child: Column(
          children: [
            Row(
              children: [
                Container(
                  width: 45,
                  height: 45,
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Icon(
                    Icons.phone_android_rounded,
                    color: color,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.name,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -.3,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        item.connected && item.phone.isNotEmpty
                            ? '+${item.phone.replaceAll(RegExp(r'[^0-9]'), '')}'
                            : item.manuallyStopped
                            ? 'Parada local confirmada'
                            : _date(item.lastConnected),
                        style: const TextStyle(fontSize: 12, color: muted),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        item.label,
                        style: TextStyle(
                          fontSize: 10,
                          color: color,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 13),
            const Divider(height: 1, color: line),
            const SizedBox(height: 7),
            Row(
              children: [
                const Icon(Icons.shield_outlined, size: 14, color: muted),
                const SizedBox(width: 4),
                const Expanded(
                  child: Text(
                    'Seção da organização',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: muted, fontSize: 11),
                  ),
                ),
                if (item.connecting)
                  TextButton(
                    onPressed: enabled ? onDisconnect : null,
                    style: TextButton.styleFrom(
                      foregroundColor: const Color(0xff94332b),
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                    ),
                    child: const Text(
                      'Interromper',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                if (item.connected) ...[
                  TextButton(
                    onPressed: enabled ? onDisconnect : null,
                    style: TextButton.styleFrom(
                      foregroundColor: const Color(0xff94332b),
                      padding: const EdgeInsets.symmetric(horizontal: 9),
                    ),
                    child: const Text(
                      'Desconectar',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: enabled ? onInbox : null,
                    style: TextButton.styleFrom(
                      foregroundColor: _accent,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    icon: const Icon(Icons.chat_bubble_outline, size: 15),
                    label: const Text('Inbox', style: TextStyle(fontSize: 12)),
                  ),
                ] else
                  TextButton.icon(
                    onPressed: enabled ? onConnect : null,
                    style: TextButton.styleFrom(foregroundColor: _accent),
                    icon: Icon(
                      item.connecting ? Icons.qr_code : Icons.link,
                      size: 17,
                    ),
                    label: Text(
                      item.connecting ? 'Acompanhar' : 'Conectar',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _InfoPanel extends StatelessWidget {
  const _InfoPanel({required this.brand, required this.onInbox});
  final String brand;
  final VoidCallback onInbox;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: line),
      borderRadius: BorderRadius.circular(18),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: _pale,
            borderRadius: BorderRadius.circular(12),
          ),
          child: const Icon(
            Icons.verified_user_outlined,
            color: _accent,
            size: 22,
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          'Vínculo seguro',
          style: TextStyle(
            fontSize: 19,
            fontWeight: FontWeight.w800,
            letterSpacing: -.5,
          ),
        ),
        const SizedBox(height: 7),
        Text(
          'Seções vinculadas exclusivamente a $brand.',
          style: const TextStyle(fontSize: 13, color: muted),
        ),
        const SizedBox(height: 20),
        const _Step(
          icon: Icons.add_circle_outline,
          title: '1. Crie uma seção',
          text: 'Um nome simples ajuda a separar o atendimento.',
        ),
        const SizedBox(height: 16),
        const _Step(
          icon: Icons.qr_code_2_rounded,
          title: '2. Vincule no celular',
          text: 'WhatsApp → Aparelhos conectados. QR ou código.',
        ),
        const SizedBox(height: 16),
        const _Step(
          icon: Icons.check_circle_outline,
          title: '3. Confira o status',
          text: 'Só considere conectado quando o status confirmar.',
        ),
        const SizedBox(height: 16),
        const Divider(),
        const Text(
          'Conversas já vinculadas?',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
        ),
        TextButton.icon(
          onPressed: onInbox,
          icon: const Icon(Icons.chat_bubble_outline, size: 17),
          style: TextButton.styleFrom(
            foregroundColor: _accent,
            padding: EdgeInsets.zero,
          ),
          label: const Text('Abrir central de mensagens'),
        ),
      ],
    ),
  );
}

class _Step extends StatelessWidget {
  const _Step({required this.icon, required this.title, required this.text});
  final IconData icon;
  final String title, text;
  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, color: _accent, size: 18),
      const SizedBox(width: 9),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
            ),
            Text(text, style: const TextStyle(fontSize: 12, color: muted)),
          ],
        ),
      ),
    ],
  );
}

class _NewConnectionDialog extends StatefulWidget {
  const _NewConnectionDialog({required this.brand});
  final String brand;
  @override
  State<_NewConnectionDialog> createState() => _NewConnectionDialogState();
}

class _NewConnectionDialogState extends State<_NewConnectionDialog> {
  final field = TextEditingController();
  @override
  void dispose() {
    field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Nova seção WhatsApp'),
    content: SizedBox(
      width: 390,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Organização: ${widget.brand}',
            style: const TextStyle(color: muted, fontSize: 13),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: field,
            autofocus: true,
            maxLength: 80,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Nome da seção',
              hintText: 'Ex.: Atendimento comercial',
            ),
          ),
          const Text(
            'A seção será criada desconectada. Você poderá vincular um número depois.',
            style: TextStyle(color: muted, fontSize: 12),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: field.text.trim().length < 2
            ? null
            : () => Navigator.pop(context, field.text.trim()),
        child: const Text('Criar seção'),
      ),
    ],
  );
}

class _LinkDialog extends StatefulWidget {
  const _LinkDialog({required this.state});
  final ConnectionsController state;
  @override
  State<_LinkDialog> createState() => _LinkDialogState();
}

class _LinkDialogState extends State<_LinkDialog> {
  final phone = TextEditingController(text: '+55 ');
  bool byCode = false;
  Future<void> _stop(WhatsAppConnection item) async {
    final s = widget.state;
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        constraints: const BoxConstraints(maxWidth: 520),
        title: const Text('Interromper tentativa?'),
        content: const Text(
          'A tentativa de vínculo ficará parada neste sistema. A desvinculação no telefone poderá precisar de confirmação manual.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xff94332b),
            ),
            child: const Text('Interromper'),
          ),
        ],
      ),
    );
    if (yes == true && mounted) await s.disconnect(item);
  }

  @override
  void dispose() {
    phone.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.state,
    builder: (c, _) {
      final s = widget.state, item = s.selected;
      if (item == null) {
        return AlertDialog(
          title: const Text('Seção indisponível'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Fechar'),
            ),
          ],
        );
      }
      final canCode =
          !item.everConnected &&
          ['disconnected', 'error'].contains(item.status);
      return PopScope(
        canPop: !s.writing,
        child: AlertDialog(
          title: Text(
            item.connected ? 'Número conectado' : 'Vincular ${item.name}',
          ),
          content: SizedBox(
            width: 430,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Organização: ${s.brand?.name}',
                    style: const TextStyle(fontSize: 12, color: muted),
                  ),
                  const SizedBox(height: 14),
                  if (item.connected) ...[
                    const Center(
                      child: Icon(Icons.check_circle, color: _accent, size: 60),
                    ),
                    const SizedBox(height: 12),
                    const Center(
                      child: Text(
                        'Vínculo confirmado!',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 17,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Agora o atendimento pode utilizar esta seção.',
                      style: TextStyle(color: muted, fontSize: 13),
                    ),
                  ] else ...[
                    if (canCode && !s.writing) ...[
                      SegmentedButton<bool>(
                        segments: const [
                          ButtonSegment(
                            value: false,
                            icon: Icon(Icons.qr_code_2),
                            label: Text('QR code'),
                          ),
                          ButtonSegment(
                            value: true,
                            icon: Icon(Icons.dialpad),
                            label: Text('Código'),
                          ),
                        ],
                        selected: {byCode},
                        onSelectionChanged: (x) =>
                            setState(() => byCode = x.first),
                      ),
                      const SizedBox(height: 14),
                    ],
                    if (s.writing)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 24),
                        child: Center(
                          child: Column(
                            children: [
                              CircularProgressIndicator(color: _accent),
                              SizedBox(height: 12),
                              Text('Aguardando confirmação…'),
                            ],
                          ),
                        ),
                      )
                    else if (s.qr != null)
                      Center(
                        child: Container(
                          decoration: BoxDecoration(
                            color: Colors.white,
                            border: Border.all(color: line),
                            borderRadius: BorderRadius.circular(16),
                          ),
                          padding: const EdgeInsets.all(12),
                          child: Image.memory(
                            s.qr!,
                            width: 200,
                            height: 200,
                            fit: BoxFit.contain,
                            errorBuilder: (c, e, st) => const Padding(
                              padding: EdgeInsets.all(20),
                              child: Text('QR indisponível. Atualize.'),
                            ),
                          ),
                        ),
                      )
                    else if (s.code != null)
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(18),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: _pale,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(
                          '${s.code!.substring(0, 4)}-${s.code!.substring(4)}',
                          style: const TextStyle(
                            fontSize: 30,
                            letterSpacing: 4,
                            fontWeight: FontWeight.w800,
                            color: _accent,
                          ),
                        ),
                      )
                    else if (item.status == 'pairing')
                      const Text(
                        'Um código já foi solicitado. Confira no telefone. Se não estiver disponível, aguarde o encerramento desse vínculo.',
                        style: TextStyle(color: muted, fontSize: 13),
                      )
                    else if (item.connecting)
                      const Center(
                        child: Padding(
                          padding: EdgeInsets.all(18),
                          child: Text(
                            'Aguardando QR ou confirmação do telefone…',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      )
                    else if (byCode && canCode) ...[
                      const Text('Informe o número com o código do país.'),
                      const SizedBox(height: 10),
                      TextField(
                        controller: phone,
                        keyboardType: TextInputType.phone,
                        decoration: const InputDecoration(
                          labelText: 'Telefone com DDI',
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed:
                              RegExp(
                                r'^\+[1-9][0-9 ()-]{9,24}$',
                              ).hasMatch(phone.text.trim())
                              ? () => s.requestLink(phone: phone.text.trim())
                              : null,
                          child: const Text('Gerar código'),
                        ),
                      ),
                    ] else
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: () => s.requestLink(),
                          icon: const Icon(Icons.qr_code_2),
                          label: const Text('Gerar QR code'),
                        ),
                      ),
                    if (s.actionError != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(
                          s.actionError!,
                          style: const TextStyle(color: _amber, fontSize: 12),
                        ),
                      ),
                    const SizedBox(height: 12),
                    Text(
                      byCode || item.status == 'pairing'
                          ? 'No aparelho, abra WhatsApp → Aparelhos conectados → Conectar aparelho → Conectar com número de telefone.'
                          : 'No aparelho, abra WhatsApp → Aparelhos conectados → Conectar aparelho e escaneie o QR.',
                      style: const TextStyle(color: muted, fontSize: 13),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'O código e o QR são temporários. Não compartilhe. Fechar esta janela não interrompe o vínculo.',
                      style: TextStyle(fontSize: 11, color: muted),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            if (item.connecting && !s.writing)
              TextButton(
                onPressed: () => _stop(item),
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xff94332b),
                ),
                child: const Text('Interromper tentativa'),
              ),
            if (item.connecting && !s.writing)
              TextButton(
                onPressed: s.pollLink,
                child: const Text('Verificar status'),
              ),
            TextButton(
              onPressed: s.writing ? null : () => Navigator.pop(c),
              child: Text(item.connected ? 'Concluído' : 'Fechar'),
            ),
          ],
        ),
      );
    },
  );
}
