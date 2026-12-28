import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../backend.dart';
import '../design.dart';
import '../landing.dart' show openExisting;
import '../workspace/api.dart';
import '../workspace/desktop_navigation.dart';
import 'api.dart';
import 'controller.dart';
import 'media.dart';
import 'ai_controls.dart';

const _paper = Color(0xfff7f8f4),
    _accent = Color(0xff155e43),
    _mint = Color(0xffe0f3e8),
    _soft = Color(0xffeef0eb);
const _filters = {
  'all': 'Todas',
  'unread': 'Não lidas',
  'open': 'Abertas',
  'closed': 'Encerradas',
};
const _stages = {
  'new': 'Novo',
  'interested': 'Interessado',
  'negotiating': 'Negociando',
  'closing': 'Fechamento',
  'won': 'Convertido',
  'lost': 'Perdido',
};
String _time(DateTime? d) => d == null
    ? ''
    : '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
String _day(DateTime? d) {
  if (d == null) return '';
  final n = DateTime.now();
  if (d.year == n.year && d.month == n.month && d.day == n.day) return 'Hoje';
  return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
}

class InboxPage extends StatefulWidget {
  const InboxPage({
    super.key,
    required this.session,
    required this.workspace,
    required this.backend,
    required this.onLogout,
    this.launch,
    this.markers = const SecureReplyMarkerStore(),
  });
  final Session session;
  final WorkspaceBackend workspace;
  final InboxBackend backend;
  final ReplyMarkerStore markers;
  final InboxLaunch? launch;
  final Future<void> Function() onLogout;
  @override
  State<InboxPage> createState() => _InboxPageState();
}

class _InboxPageState extends State<InboxPage> with WidgetsBindingObserver {
  late final InboxController state;
  final search = TextEditingController(), composer = TextEditingController();
  final scroll = ScrollController();
  Timer? debounce, poll;
  bool details = false, foreground = true;
  String? draftThread;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    state = InboxController(
      widget.session,
      widget.workspace,
      widget.backend,
      widget.markers,
    )..addListener(_changed);
    _initialize();
    poll = Timer.periodic(const Duration(seconds: 15), (_) {
      if (foreground &&
          state.ready &&
          !state.writing &&
          !state.loading &&
          !state.loadingHistory &&
          !state.loadingOlder &&
          debounce?.isActive != true) {
        // Keep paginated search results stable; refresh the live thread and first page only.
        if (state.threads.length <= 40) state.load(quiet: true);
        state.refresh(quiet: true);
      }
    });
  }

  Future<void> _initialize() async {
    await state.initialize();
    final launch = widget.launch;
    if (!mounted || launch == null) return;
    if (!state.ready || state.brand?.id != launch.brand) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'A conversa pertence a outra organização ou está indisponível.',
          ),
        ),
      );
      return;
    }
    state.search = launch.phone;
    search.text = launch.phone;
    await state.load();
    if (!mounted || state.brand?.id != launch.brand) return;
    final target = state.threads
        .where(
          (t) =>
              t.id == launch.id &&
              !t.group &&
              t.phone.replaceAll(RegExp(r'\D'), '') == launch.phone &&
              str(t.raw['remote_jid']) == '${launch.phone}@s.whatsapp.net',
        )
        .firstOrNull;
    if (target != null) {
      await state.select(target);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Conversa não localizada nesta organização.'),
        ),
      );
    }
  }

  void _changed() {
    if (!mounted) return;
    if (draftThread == state.draftKey &&
        [
          'confirmed',
          'reviewed',
          'cancelled',
        ].contains(state.lastReceipt?.state) &&
        state.marker == null &&
        state.drafts[state.draftKey] == null &&
        composer.text.isNotEmpty) {
      composer.clear();
    }
    setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    foreground = s == AppLifecycleState.resumed;
    if (foreground && state.ready && !state.writing) {
      state.load(quiet: true);
      state.refresh(quiet: true);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    poll?.cancel();
    debounce?.cancel();
    state.removeListener(_changed);
    state.dispose();
    search.dispose();
    composer.dispose();
    scroll.dispose();
    super.dispose();
  }

  void path(String p) => openDesktopDestination(
    context,
    path: p,
    currentPath: '/mensagens',
    session: widget.session,
    access: state.access,
    enabled: !state.writing && !state.initializing && !state.expired,
  );
  Future<void> brand() async {
    if (state.writing || state.initializing) return;
    final b = await showModalBottomSheet<BrandChoice>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.all(20),
              child: Text(
                'Organizações',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
              ),
            ),
            for (final b in state.brands)
              ListTile(
                title: Text(b.name),
                enabled: b.available,
                leading: const Icon(Icons.business_outlined),
                trailing: state.brand?.id == b.id
                    ? const Icon(Icons.check, color: _accent)
                    : null,
                onTap: b.available ? () => Navigator.pop(c, b) : null,
              ),
          ],
        ),
      ),
    );
    if (!mounted || b == null || b.id == state.brand?.id) return;
    debounce?.cancel();
    search.clear();
    composer.clear();
    draftThread = null;
    details = false;
    await state.initialize(b);
  }

  void choose(InboxThread? t) {
    if (state.writing) return;
    if (state.selected != null) state.drafts[state.draftKey] = composer.text;
    details = false;
    draftThread = null;
    state.select(t);
    draftThread = state.draftKey;
    composer.text = state.drafts[state.draftKey] ?? '';
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  void filter(String f) {
    if (state.initializing) return;
    debounce?.cancel();
    state.filter = f;
    state.load();
  }

  void _search(String value) {
    debounce?.cancel();
    state.search = value;
    debounce = Timer(const Duration(milliseconds: 350), () => state.load());
  }

  Future<void> send() async {
    final t = state.selected, body = composer.text.trim();
    if (t == null || body.isEmpty || !state.canSend) return;
    // The user reviews the exact destination and message in the confirmation dialog.
    final approved = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Confirmar resposta'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(t.name, style: const TextStyle(fontWeight: FontWeight.bold)),
              Text(
                '${t.phone} · ${state.brand?.name}',
                style: const TextStyle(color: muted, fontSize: 13),
              ),
              const SizedBox(height: 16),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: _mint,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(body),
              ),
              const SizedBox(height: 12),
              const Text(
                'Envio individual pela seção desta conversa.',
                style: TextStyle(color: muted, fontSize: 12),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Continuar editando'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Enviar resposta'),
          ),
        ],
      ),
    );
    if (approved != true ||
        !mounted ||
        state.selected?.id != t.id ||
        composer.text.trim() != body ||
        !state.canSend) {
      return;
    }
    state.drafts[state.draftKey] = body;
    if (await state.send(body) && mounted) {
      composer.clear();
      if (scroll.hasClients) scroll.jumpTo(0);
    }
  }

  Future<void> _review() async {
    final id = state.selected?.id;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Resolver confirmação pendente'),
        content: const Text(
          'Confira o histórico antes de continuar. Se a mensagem tiver chegado, não envie outra igual. Esta ação nunca dispara uma resposta e não cancela um envio em andamento.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Voltar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Conferi o histórico'),
          ),
        ],
      ),
    );
    if (ok == true && mounted && state.selected?.id == id) {
      await state.review();
      if (mounted && state.marker == null && state.pending == null) {
        composer.clear();
      }
    }
  }

  Future<void> _editTags() async {
    final t = state.selected;
    if (t == null || state.writing) return;
    final field = TextEditingController(text: t.tags.join(', '));
    final result = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Etiquetas'),
        content: TextField(
          controller: field,
          maxLength: 360,
          decoration: const InputDecoration(
            hintText: 'Ex.: orçamento, retorno',
            helperText: 'Separe por vírgula (até 12 etiquetas).',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, field.text),
            child: const Text('Salvar'),
          ),
        ],
      ),
    );
    field.dispose();
    if (result != null && mounted && state.selected?.id == t.id) {
      final tags = result
          .split(',')
          .map((v) => v.trim())
          .where((v) => v.isNotEmpty)
          .toSet()
          .toList();
      if (tags.length > 12 || tags.any((v) => v.length > 30)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Até 12 etiquetas de 30 caracteres.')),
        );
        return;
      }
      await state.patch({'tags': tags});
    }
  }

  Future<void> _editStage() async {
    final t = state.selected;
    if (t == null || state.writing) return;
    final stage = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.all(14),
              child: Text(
                'Etapa da oportunidade',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 20),
              ),
            ),
            for (final e in _stages.entries)
              ListTile(
                title: Text(e.value),
                trailing: t.stage == e.key
                    ? const Icon(Icons.check, color: _accent)
                    : null,
                onTap: () => Navigator.pop(c, e.key),
              ),
          ],
        ),
      ),
    );
    if (stage != null && mounted && state.selected?.id == t.id) {
      await state.patch({'stage': stage});
    }
  }

  Future<void> note() async {
    final t = state.selected;
    if (t == null || state.writing) return;
    final field = TextEditingController(text: t.notes);
    final value = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Nota interna'),
        content: TextField(
          controller: field,
          maxLines: 5,
          maxLength: 2000,
          decoration: const InputDecoration(
            hintText: 'Contexto para o próximo atendimento',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, field.text),
            child: const Text('Salvar nota'),
          ),
        ],
      ),
    );
    field.dispose();
    if (value != null && mounted && state.selected?.id == t.id) {
      await state.patch({'notes': value});
    }
  }

  Widget _header(bool compact) => Container(
    height: compact ? 64 : 72,
    color: Colors.white,
    padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 24),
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
            'Mensagens',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (!compact) const DesktopMenuSwitch(),
        const SizedBox(width: 8),
        Flexible(
          child: TextButton.icon(
            onPressed: state.writing ? null : brand,
            icon: const Icon(Icons.business_outlined, size: 17),
            label: Text(
              state.brand?.name ?? 'Organização',
              overflow: TextOverflow.ellipsis,
            ),
            style: TextButton.styleFrom(foregroundColor: ink),
          ),
        ),
        if (!compact)
          IconButton(
            onPressed: state.ready && !state.writing
                ? () => path('/whatsapp')
                : null,
            tooltip: 'Conexões WhatsApp',
            icon: const Icon(Icons.link_rounded),
          ),
        IconButton(
          onPressed: state.writing ? null : () => state.initialize(),
          tooltip: 'Atualizar caixa',
          icon: const Icon(Icons.refresh_rounded),
        ),
      ],
    ),
  );
  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width, compact = width < 690;
    final isChat = compact && state.selected != null;
    return Scaffold(
      backgroundColor: _paper,
      body: SafeArea(
        child: Column(
          children: [
            if (!isChat) _header(compact),
            Expanded(
              child: DesktopMenuFrame(
                currentPath: '/mensagens',
                access: state.access,
                enabled: !state.writing,
                onPath: path,
                child: state.initializing
                    ? _skeleton()
                    : !state.ready
                    ? _unavailable()
                    : LayoutBuilder(
                        builder: (context, box) {
                          final small = box.maxWidth < 690,
                              showDetails = box.maxWidth >= 1120;
                          if (small) {
                            return state.selected == null
                                ? _list(true)
                                : _chat(small: true, showDetails: false);
                          }
                          return Row(
                            children: [
                              SizedBox(
                                width: box.maxWidth >= 1050 ? 340 : 282,
                                child: _list(false),
                              ),
                              const VerticalDivider(
                                width: 1,
                                thickness: 1,
                                color: line,
                              ),
                              Expanded(
                                child: state.selected == null
                                    ? _emptyChat()
                                    : _chat(
                                        small: false,
                                        showDetails: showDetails,
                                      ),
                              ),
                              if (showDetails && state.selected != null) ...[
                                const VerticalDivider(
                                  width: 1,
                                  thickness: 1,
                                  color: line,
                                ),
                                SizedBox(width: 255, child: _details()),
                              ],
                            ],
                          );
                        },
                      ),
              ),
            ),
            if (compact && !isChat && state.ready) _bottomNav(),
          ],
        ),
      ),
    );
  }

  Widget _bottomNav() => Container(
    color: Colors.white,
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceAround,
      children: [
        for (final item in const [
          (Icons.auto_awesome_outlined, 'Assistente', '/assistente'),
          (Icons.people_outline, 'Leads', '/leads'),
          (Icons.radar, 'Radar', '/busca'),
          (Icons.chat_bubble_outline, 'Mensagens', '/mensagens'),
          (Icons.link_rounded, 'Conexões', '/whatsapp'),
        ])
          Expanded(
            child: InkWell(
              onTap: () => path(item.$3),
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 3),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      item.$1,
                      color: item.$3 == '/mensagens' ? _accent : muted,
                    ),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        item.$2,
                        style: TextStyle(
                          fontSize: 10,
                          color: item.$3 == '/mensagens' ? _accent : muted,
                          fontWeight: FontWeight.w600,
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
  Widget _unavailable() => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.lock_outline, size: 44, color: muted),
          const SizedBox(height: 14),
          const Text(
            'Caixa de mensagens indisponível',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            textAlign: TextAlign.center,
          ),
          Text(
            state.error ??
                'Selecione uma organização ativa com acesso ao WhatsApp.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 18),
          FilledButton(
            onPressed: state.expired ? widget.onLogout : brand,
            child: Text(
              state.expired ? 'Entrar novamente' : 'Selecionar organização',
            ),
          ),
          TextButton(
            onPressed: () => state.initialize(),
            child: const Text('Tentar novamente'),
          ),
        ],
      ),
    ),
  );
  Widget _skeleton() => ListView(
    padding: const EdgeInsets.all(20),
    children: [
      for (int i = 0; i < 7; i++)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(
            children: [
              Container(
                width: 45,
                height: 45,
                decoration: const BoxDecoration(
                  color: _soft,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(width: 130, height: 12, color: _soft),
                    const SizedBox(height: 8),
                    Container(height: 10, color: _soft),
                  ],
                ),
              ),
            ],
          ),
        ),
    ],
  );
  Widget _list(bool mobile) => Container(
    color: Colors.white,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            mobile ? 20 : 17,
            20,
            mobile ? 20 : 17,
            12,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Caixa de entrada',
                      style: TextStyle(
                        fontSize: mobile ? 24 : 19,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -.7,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: _mint,
                      borderRadius: BorderRadius.circular(40),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.circle, size: 7, color: _accent),
                        const SizedBox(width: 5),
                        Text(
                          '${number(state.counts['unread'])} não lidas',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: _accent,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '${number(state.counts['total'])} conversas · WhatsApp',
                style: const TextStyle(color: muted, fontSize: 12),
              ),
              const SizedBox(height: 16),
              TextField(
                key: const Key('inbox-search'),
                controller: search,
                onChanged: _search,
                decoration: InputDecoration(
                  isDense: true,
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  hintText: 'Buscar nome ou telefone',
                  contentPadding: const EdgeInsets.symmetric(vertical: 13),
                  suffixIcon: search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Limpar busca',
                          onPressed: () {
                            search.clear();
                            _search('');
                          },
                          icon: const Icon(Icons.close, size: 17),
                        ),
                ),
              ),
              const SizedBox(height: 11),
              Wrap(
                spacing: 5,
                runSpacing: 4,
                children: [
                  for (final f in _filters.entries)
                    ChoiceChip(
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      labelPadding: const EdgeInsets.symmetric(horizontal: 3),
                      label: Text(
                        f.value,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: state.filter == f.key ? Colors.white : muted,
                        ),
                      ),
                      selected: state.filter == f.key,
                      selectedColor: ink,
                      backgroundColor: Colors.white,
                      side: BorderSide(
                        color: state.filter == f.key ? ink : line,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(30),
                      ),
                      onSelected: (_) => filter(f.key),
                    ),
                ],
              ),
            ],
          ),
        ),
        const Divider(height: 1, color: line),
        if (state.loading && state.threads.isEmpty)
          Expanded(child: _skeleton())
        else if (state.error != null && state.threads.isEmpty)
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(state.error!, textAlign: TextAlign.center),
                    TextButton(
                      onPressed: () => state.load(),
                      child: const Text('Tentar novamente'),
                    ),
                  ],
                ),
              ),
            ),
          )
        else if (state.threads.isEmpty)
          const Expanded(
            child: Center(
              child: Padding(
                padding: EdgeInsets.all(20),
                child: Text(
                  'Nenhuma conversa neste filtro.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: muted),
                ),
              ),
            ),
          )
        else
          Expanded(
            child: ListView.separated(
              itemCount: state.threads.length + (state.more ? 1 : 0),
              separatorBuilder: (_, __) => const Divider(
                height: 1,
                indent: 74,
                endIndent: 15,
                color: line,
              ),
              itemBuilder: (c, i) {
                if (i == state.threads.length) {
                  return TextButton(
                    onPressed: state.loading
                        ? null
                        : () => state.load(append: true),
                    child: Text(
                      state.loading ? 'Carregando…' : 'Mais conversas',
                    ),
                  );
                }
                final t = state.threads[i], active = state.selected?.id == t.id;
                return Material(
                  color: active ? _mint : Colors.white,
                  child: InkWell(
                    key: ValueKey('thread-${t.id}'),
                    onTap: () => choose(t),
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: 15,
                        vertical: mobile ? 12 : 13,
                      ),
                      child: Row(
                        children: [
                          _Avatar(t.name, size: 43),
                          const SizedBox(width: 11),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        t.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 14,
                                        ),
                                      ),
                                    ),
                                    Text(
                                      _time(t.last),
                                      style: TextStyle(
                                        fontSize: 10,
                                        color: t.unread > 0 ? _accent : muted,
                                        fontWeight: t.unread > 0
                                            ? FontWeight.w700
                                            : FontWeight.normal,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Row(
                                  children: [
                                    if (t.fromMe)
                                      const Padding(
                                        padding: EdgeInsets.only(right: 4),
                                        child: Icon(
                                          Icons.done_all,
                                          size: 13,
                                          color: muted,
                                        ),
                                      ),
                                    Expanded(
                                      child: Text(
                                        t.preview,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: muted,
                                        ),
                                      ),
                                    ),
                                    if (t.unread > 0)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: _accent,
                                          borderRadius: BorderRadius.circular(
                                            20,
                                          ),
                                        ),
                                        child: Text(
                                          '${t.unread}',
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 10,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                if (!mobile) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    t.instance,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 10,
                                      color: muted,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        if (state.loading && state.threads.isNotEmpty)
          const LinearProgressIndicator(minHeight: 2, color: _accent),
        if (state.error != null && state.threads.isNotEmpty)
          TextButton(
            onPressed: () => state.load(),
            child: const Text('Falha ao atualizar · repetir'),
          ),
      ],
    ),
  );
  Widget _emptyChat() => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 98,
          height: 98,
          decoration: const BoxDecoration(color: _mint, shape: BoxShape.circle),
          child: const Icon(Icons.forum_outlined, size: 45, color: _accent),
        ),
        const SizedBox(height: 22),
        const Text(
          'Suas conversas, em um só lugar.',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            letterSpacing: -.5,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        const Text(
          'Escolha um contato para acompanhar\no histórico e responder.',
          textAlign: TextAlign.center,
          style: TextStyle(color: muted),
        ),
      ],
    ),
  );
  Widget _chat({required bool small, required bool showDetails}) {
    final t = state.selected!;
    return Column(
      children: [
        Container(
          color: Colors.white,
          padding: EdgeInsets.fromLTRB(small ? 4 : 15, 10, 8, 10),
          child: Row(
            children: [
              if (small)
                IconButton(
                  tooltip: 'Voltar às conversas',
                  onPressed: state.writing ? null : () => choose(null),
                  icon: const Icon(Icons.arrow_back_rounded),
                ),
              _Avatar(t.name, size: 42),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                      ),
                    ),
                    Row(
                      children: [
                        Icon(
                          Icons.circle,
                          size: 7,
                          color: t.connected ? _accent : Colors.orange,
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            '${t.instance} · ${t.connected ? 'Conectado' : 'Desconectado'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: muted, fontSize: 11),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Atualizar histórico',
                onPressed: state.loadingHistory || state.writing
                    ? null
                    : () => state.refresh(),
                icon: const Icon(Icons.refresh, size: 20),
              ),
              if (!showDetails)
                IconButton(
                  tooltip: 'Detalhes do contato',
                  onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    showDragHandle: true,
                    builder: (c) => SizedBox(
                      height: MediaQuery.sizeOf(c).height * .72,
                      child: _details(close: () => Navigator.pop(c)),
                    ),
                  ),
                  icon: const Icon(Icons.info_outline_rounded),
                ),
            ],
          ),
        ),
        const Divider(height: 1, color: line),
        if (state.loadingHistory && state.messages.isEmpty)
          Expanded(child: _skeleton())
        else if (state.messages.isEmpty)
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  state.historyError ??
                      'Não há mensagens armazenadas nesta conversa.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: muted),
                ),
              ),
            ),
          )
        else
          Expanded(
            child: ListView.builder(
              controller: scroll,
              reverse: true,
              padding: EdgeInsets.symmetric(
                horizontal: small ? 13 : 24,
                vertical: 17,
              ),
              itemCount: state.messages.length + (state.cursor != null ? 1 : 0),
              itemBuilder: (c, i) {
                if (i == state.messages.length) {
                  return Center(
                    child: TextButton(
                      onPressed: state.loadingOlder
                          ? null
                          : () => state.refresh(older: true),
                      child: Text(
                        state.loadingOlder
                            ? 'Carregando histórico…'
                            : 'Carregar anteriores',
                      ),
                    ),
                  );
                }
                final index = state.messages.length - 1 - i,
                    m = state.messages[index];
                final date = _day(m.date),
                    prior = index > 0
                        ? _day(state.messages[index - 1].date)
                        : '';
                return Column(
                  children: [
                    if (date != prior && date.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 13,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            border: Border.all(color: line),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            date,
                            style: const TextStyle(
                              fontSize: 11,
                              color: muted,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    _Bubble(
                      m,
                      attachment:
                          [
                            'image',
                            'audio',
                            'video',
                            'document',
                          ].contains(m.type)
                          ? NativeMediaTile(
                              key: ValueKey(
                                '${state.brand!.id}/${t.id}/${m.id}',
                              ),
                              session: widget.session,
                              brand: state.brand!.id,
                              conversationId: t.id,
                              message: m,
                            )
                          : null,
                    ),
                  ],
                );
              },
            ),
          ),
        if (state.loadingHistory && state.messages.isNotEmpty)
          const LinearProgressIndicator(minHeight: 2, color: _accent),
        if (state.historyError != null && state.messages.isNotEmpty)
          _notice(
            state.historyError!,
            Icons.error_outline,
            onTap: () => state.refresh(),
          ),
        if (state.pending != null || state.marker != null)
          _notice(
            state.pending?.label ??
                'Recibo ainda não localizado. Não reenvie; verifique o histórico.',
            Icons.hourglass_top_rounded,
            onTap: () => state.refresh(),
            action: 'Verificar',
          ),
        if ((state.marker != null || state.pending?.state == 'uncertain') &&
            state.pending?.state != 'pending')
          Container(
            color: Colors.white,
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: state.writing || state.refreshing ? null : _review,
              child: const Text(
                'Conferi o histórico · resolver recibo',
                style: TextStyle(fontSize: 11),
              ),
            ),
          ),
        if (state.lastReceipt != null &&
            state.pending == null &&
            state.marker == null)
          _notice(
            state.lastReceipt!.label,
            state.lastReceipt!.state == 'confirmed'
                ? Icons.check_circle_outline
                : Icons.warning_amber_rounded,
          ),
        if (state.lastReceipt == null &&
            state.receipts.isNotEmpty &&
            state.pending == null &&
            state.marker == null &&
            state.receipts.first.state == 'confirmed' &&
            !state.messages.any((m) => m.id == state.receipts.first.remoteId))
          _notice(
            'Última resposta confirmada. Aguardando sincronização do histórico.',
            Icons.sync,
          ),
        _compose(t, small),
      ],
    );
  }

  Widget _notice(
    String text,
    IconData icon, {
    VoidCallback? onTap,
    String action = 'Atualizar',
  }) => Container(
    color: icon == Icons.check_circle_outline ? _mint : const Color(0xfffff5df),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    child: Row(
      children: [
        Icon(
          icon,
          size: 18,
          color: icon == Icons.check_circle_outline
              ? _accent
              : const Color(0xff8c601c),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 11,
              color: icon == Icons.check_circle_outline
                  ? _accent
                  : const Color(0xff775318),
            ),
          ),
        ),
        if (onTap != null)
          TextButton(
            onPressed: state.writing ? null : onTap,
            child: Text(action),
          ),
      ],
    ),
  );
  Widget _compose(InboxThread t, bool small) {
    final activeBrand = state.brand!.id;
    return Container(
      color: Colors.white,
      padding: EdgeInsets.fromLTRB(small ? 12 : 18, 10, small ? 12 : 18, 13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!state.canSend &&
              !state.writing &&
              state.pending == null &&
              state.marker == null)
            Padding(
              padding: const EdgeInsets.only(bottom: 7),
              child: Text(
                state.loadingHistory
                    ? 'Verificando atendimento…'
                    : !t.connected
                    ? 'Seção desconectada. Consulte o WhatsApp da organização.'
                    : t.status == 'closed'
                    ? 'Conversa encerrada. Reabra para responder.'
                    : !state.storageReady
                    ? 'Verifique o histórico e a disponibilidade de armazenamento.'
                    : !state.eligible
                    ? 'Resposta disponível somente para conversa individual com mensagem recebida.'
                    : 'Atualize antes de responder.',
                style: const TextStyle(color: muted, fontSize: 11),
              ),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              NativeAttachmentButton(
                key: ValueKey('$activeBrand/${t.id}'),
                enabled: state.canSend,
                recipient: t.name,
                organization: state.brand!.name,
                onConfirm: (draft) => state.sendAttachment(
                  draft,
                  expectedBrand: activeBrand,
                  expectedConversation: t.id,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: TextField(
                  key: const Key('inbox-compose'),
                  controller: composer,
                  enabled: state.canSend,
                  maxLines: 4,
                  minLines: 1,
                  maxLength: 4096,
                  buildCounter:
                      (
                        _, {
                        required currentLength,
                        required isFocused,
                        maxLength,
                      }) => null,
                  onChanged: (v) => state.drafts[state.draftKey] = v,
                  decoration: const InputDecoration(
                    hintText: 'Escreva uma resposta…',
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 14,
                    ),
                    filled: true,
                    fillColor: _paper,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 48,
                height: 48,
                child: FilledButton(
                  onPressed: state.canSend ? send : null,
                  style: FilledButton.styleFrom(
                    minimumSize: Size.zero,
                    padding: EdgeInsets.zero,
                    backgroundColor: _accent,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: state.writing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Tooltip(
                          message: 'Revisar e enviar',
                          child: Icon(Icons.send_rounded, size: 20),
                        ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 7),
          Row(
            children: [
              const Icon(Icons.lock_outline, size: 12, color: muted),
              const SizedBox(width: 5),
              const Expanded(
                child: Text(
                  'Resposta individual · sem envio automático',
                  style: TextStyle(fontSize: 10, color: muted),
                ),
              ),
              TextButton(
                onPressed: state.canSend ? () => _quickReplies() : null,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text(
                  'Respostas rápidas',
                  style: TextStyle(fontSize: 11, color: _accent),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _quickReplies() async {
    final t = state.selected?.id;
    final text = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.all(14),
              child: Text(
                'Respostas rápidas',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
              ),
            ),
            for (final s in const [
              'Olá! Obrigado pelo contato. Como posso ajudar?',
              'Claro! Posso te explicar melhor. Qual é sua dúvida?',
              'Vou verificar e retorno por aqui.',
              'Obrigado pela conversa! Fico à disposição.',
            ])
              ListTile(title: Text(s), onTap: () => Navigator.pop(c, s)),
            const Padding(
              padding: EdgeInsets.all(14),
              child: Text(
                'Inserir no editor, sem enviar.',
                style: TextStyle(color: muted, fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
    if (mounted && t == state.selected?.id && text != null && state.canSend) {
      composer.text = composer.text.isEmpty ? text : '${composer.text}\n$text';
      state.drafts[state.draftKey] = composer.text;
    }
  }

  Future<void> _aiControls() async {
    final t = state.selected, b = state.brand;
    if (t == null || b == null || state.writing || !state.ready) return;
    bool sameThread() =>
        mounted &&
        state.ready &&
        state.brand?.id == b.id &&
        state.selected?.id == t.id;
    await showNativeAiControls(
      context,
      session: widget.session,
      brandId: b.id,
      conversationId: t.id,
      displayName: t.name,
      onChanged: () {
        if (!sameThread()) return;
        unawaited(state.load(quiet: true));
        unawaited(state.refresh(quiet: true));
      },
      onUseDraft: state.canSend
          ? (draft) {
              if (!sameThread() || !state.canSend) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'A conversa não está disponível para editar a resposta.',
                      ),
                    ),
                  );
                }
                return false;
              }
              composer.text = composer.text.isEmpty
                  ? draft
                  : '${composer.text}\n$draft';
              state.drafts[state.draftKey] = composer.text;
              return true;
            }
          : null,
    );
  }

  Widget _details({VoidCallback? close}) {
    final t = state.selected!;
    return ColoredBox(
      color: Colors.white,
      child: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Atendimento',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
                ),
              ),
              if (close != null)
                IconButton(onPressed: close, icon: const Icon(Icons.close)),
            ],
          ),
          const SizedBox(height: 16),
          Center(child: _Avatar(t.name, size: 64)),
          const SizedBox(height: 10),
          Text(
            t.name,
            textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
          ),
          Text(
            t.phone.isEmpty ? 'Telefone não identificado' : t.phone,
            textAlign: TextAlign.center,
            style: const TextStyle(color: muted, fontSize: 12),
          ),
          const SizedBox(height: 20),
          const Divider(),
          const SizedBox(height: 8),
          const Text(
            'STATUS DO ATENDIMENTO',
            style: TextStyle(
              fontSize: 10,
              letterSpacing: .6,
              color: muted,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              color: t.status == 'closed' ? _soft : _mint,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                Icon(
                  t.status == 'closed'
                      ? Icons.check_circle_outline
                      : Icons.circle_outlined,
                  size: 17,
                  color: _accent,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    t.status == 'closed' ? 'Encerrada' : 'Em atendimento',
                    style: const TextStyle(
                      color: _accent,
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: state.writing
                ? null
                : () {
                    close?.call();
                    state.patch({
                      'status': t.status == 'closed' ? 'open' : 'closed',
                    });
                  },
            icon: Icon(
              t.status == 'closed' ? Icons.replay : Icons.done_all,
              size: 17,
            ),
            label: Text(
              t.status == 'closed' ? 'Reabrir' : 'Encerrar conversa',
              style: const TextStyle(fontSize: 12),
            ),
          ),
          if (t.unread > 0)
            TextButton.icon(
              onPressed: state.writing
                  ? null
                  : () {
                      close?.call();
                      state.patch({'markRead': true});
                    },
              icon: const Icon(Icons.done, size: 16),
              label: const Text(
                'Marcar como lida',
                style: TextStyle(fontSize: 12),
              ),
            ),
          const SizedBox(height: 10),
          const Divider(),
          const SizedBox(height: 9),
          InkWell(
            onTap: state.writing
                ? null
                : () {
                    close?.call();
                    _editStage();
                  },
            child: Row(
              children: [
                Expanded(
                  child: _DetailRow(
                    'Etapa',
                    _stages[t.stage] ?? t.stage,
                    Icons.timeline,
                  ),
                ),
                const Icon(Icons.edit_outlined, size: 15, color: muted),
              ],
            ),
          ),
          _DetailRow('Canal', t.instance, Icons.chat_outlined),
          InkWell(
            onTap: state.writing
                ? null
                : () {
                    close?.call();
                    _aiControls();
                  },
            child: Row(
              children: [
                Expanded(
                  child: _DetailRow('Assistência IA', switch (t.mode) {
                    'supervised' => 'Supervisionada legada',
                    'autonomous' => 'Automática legada',
                    _ => 'Manual / revisar controles',
                  }, Icons.smart_toy_outlined),
                ),
                const Icon(Icons.tune_rounded, color: _accent, size: 17),
              ],
            ),
          ),
          const SizedBox(height: 9),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Etiquetas',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                ),
              ),
              IconButton(
                tooltip: 'Editar etiquetas',
                onPressed: state.writing
                    ? null
                    : () {
                        close?.call();
                        _editTags();
                      },
                icon: const Icon(Icons.edit_outlined, size: 17),
              ),
            ],
          ),
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final tag in t.tags)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: _mint,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    tag,
                    style: const TextStyle(
                      color: _accent,
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              if (t.tags.isEmpty)
                const Text(
                  'Sem etiquetas',
                  style: TextStyle(color: muted, fontSize: 11),
                ),
            ],
          ),
          const SizedBox(height: 12),
          const Divider(),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Nota interna',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                ),
              ),
              IconButton(
                onPressed: state.writing
                    ? null
                    : () {
                        close?.call();
                        note();
                      },
                tooltip: 'Editar nota',
                icon: const Icon(Icons.edit_outlined, size: 18),
              ),
            ],
          ),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _paper,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              t.notes.isEmpty
                  ? 'Adicione o contexto deste atendimento.'
                  : t.notes,
              style: const TextStyle(fontSize: 12, color: muted),
            ),
          ),
          const SizedBox(height: 12),
          const Divider(),
          TextButton.icon(
            onPressed: state.writing
                ? null
                : () async {
                    close?.call();
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (c) => AlertDialog(
                        title: const Text('Abrir mensagens no web?'),
                        content: const Text(
                          'Enquetes, produtos, automações, campanhas e demais ferramentas ainda não migradas permanecem no painel web. Confirme a organização antes de usar essas funções.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(c, false),
                            child: const Text('Voltar'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(c, true),
                            child: const Text('Abrir web'),
                          ),
                        ],
                      ),
                    );
                    if (ok == true && mounted) {
                      await openExisting(context, '/mensagens');
                    }
                  },
            icon: const Icon(Icons.open_in_new, size: 15),
            label: const Text(
              'Ferramentas avançadas',
              style: TextStyle(fontSize: 12),
            ),
          ),
          TextButton.icon(
            onPressed: state.writing
                ? null
                : () {
                    close?.call();
                    path('/whatsapp');
                  },
            icon: const Icon(Icons.link_rounded, size: 16),
            label: const Text(
              'Gerenciar conexões',
              style: TextStyle(fontSize: 12),
            ),
          ),
          if (t.phone.isNotEmpty)
            TextButton.icon(
              onPressed: () => Clipboard.setData(ClipboardData(text: t.phone)),
              icon: const Icon(Icons.copy, size: 15),
              label: const Text(
                'Copiar telefone',
                style: TextStyle(fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar(this.name, {this.size = 44});
  final String name;
  final double size;
  @override
  Widget build(BuildContext c) {
    final initials = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((x) => x.isNotEmpty)
        .take(2)
        .map((x) => x.characters.first.toUpperCase())
        .join();
    final palette = [
      const Color(0xffdceade),
      const Color(0xffefe1d2),
      const Color(0xffdce7f3),
      const Color(0xffe9dff1),
      const Color(0xffe8ead9),
    ];
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color:
            palette[name.codeUnits.fold(0, (a, b) => a + b) % palette.length],
      ),
      child: Text(
        initials.isEmpty ? '?' : initials,
        style: TextStyle(
          fontWeight: FontWeight.w800,
          fontSize: size * .32,
          color: ink,
        ),
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble(this.m, {this.attachment});
  final InboxMessage m;
  final Widget? attachment;
  @override
  Widget build(BuildContext c) => Align(
    alignment: m.outgoing ? Alignment.centerRight : Alignment.centerLeft,
    child: FractionallySizedBox(
      widthFactor: .86,
      alignment: m.outgoing ? Alignment.centerRight : Alignment.centerLeft,
      child: Align(
        alignment: m.outgoing ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.fromLTRB(13, 10, 12, 8),
          decoration: BoxDecoration(
            color: m.outgoing ? _mint : Colors.white,
            border: Border.all(
              color: m.outgoing ? const Color(0xffd2e8da) : line,
            ),
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(15),
              topRight: const Radius.circular(15),
              bottomLeft: Radius.circular(m.outgoing ? 15 : 4),
              bottomRight: Radius.circular(m.outgoing ? 4 : 15),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (attachment != null)
                attachment!
              else if (m.type != 'text')
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      switch (m.type) {
                        'image' => Icons.image_outlined,
                        'audio' => Icons.mic_none,
                        'video' => Icons.videocam_outlined,
                        _ => Icons.description_outlined,
                      },
                      size: 19,
                      color: muted,
                    ),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        m.filename.isNotEmpty
                            ? m.filename
                            : switch (m.type) {
                                'image' => 'Imagem',
                                'audio' => 'Áudio',
                                'video' => 'Vídeo',
                                'document' => 'Documento',
                                _ => 'Mensagem interativa',
                              },
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              if (nativeMediaCaption(m).isNotEmpty)
                SelectableText(
                  nativeMediaCaption(m),
                  style: const TextStyle(fontSize: 14, height: 1.45),
                ),
              if (m.body.isEmpty && m.type == 'text')
                const Text(
                  'Mensagem sem texto',
                  style: TextStyle(color: muted, fontSize: 12),
                ),
              const SizedBox(height: 4),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _time(m.date),
                    style: const TextStyle(fontSize: 10, color: muted),
                  ),
                  if (m.outgoing) ...[
                    const SizedBox(width: 5),
                    Icon(
                      switch (m.status) {
                        'read' || 'delivered' => Icons.done_all,
                        'sent' => Icons.done,
                        'failed' => Icons.error_outline,
                        _ => Icons.schedule,
                      },
                      size: 13,
                      color: m.status == 'read' ? _accent : muted,
                    ),
                    const SizedBox(width: 3),
                    Text(switch (m.status) {
                      'read' => 'Lida',
                      'delivered' => 'Entregue',
                      'sent' => 'Enviada',
                      'failed' => 'Falhou',
                      _ => 'A confirmar',
                    }, style: const TextStyle(fontSize: 10, color: muted)),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _DetailRow extends StatelessWidget {
  const _DetailRow(this.label, this.value, this.icon);
  final String label, value;
  final IconData icon;
  @override
  Widget build(BuildContext c) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: Row(
      children: [
        Icon(icon, size: 18, color: muted),
        const SizedBox(width: 9),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(fontSize: 10, color: muted)),
              Text(
                value,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
