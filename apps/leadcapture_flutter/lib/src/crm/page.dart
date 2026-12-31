import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../backend.dart';
import '../design.dart';
import '../landing.dart';
import '../import_leads/api.dart';
import '../import_leads/dialog.dart';
import '../import_leads/picker.dart';
import '../workspace/api.dart';
import '../workspace/desktop_navigation.dart';
import 'api.dart';
import 'controller.dart';

part 'widgets.dart';
part 'dialogs.dart';

class CrmPage extends StatefulWidget {
  const CrmPage({
    super.key,
    required this.session,
    required this.workspace,
    required this.backend,
    required this.onLogout,
    this.importBackend,
    this.importPicker,
  });
  final Session session;
  final WorkspaceBackend workspace;
  final CrmBackend backend;
  final Future<void> Function() onLogout;
  final SmartImportBackend? importBackend;
  final ImportFilePicker? importPicker;
  @override
  State<CrmPage> createState() => _CrmPageState();
}

class _CrmPageState extends State<CrmPage> {
  late final CrmController state;
  final search = TextEditingController();
  Timer? debounce;
  @override
  void initState() {
    super.initState();
    state = CrmController(widget.session, widget.workspace, widget.backend)
      ..initialize();
  }

  @override
  void dispose() {
    debounce?.cancel();
    search.dispose();
    state.dispose();
    super.dispose();
  }

  void _assistant() {
    if (state.writing) return;
    debounce?.cancel();
    Navigator.pushReplacementNamed(
      context,
      '/assistente',
      arguments: widget.session,
    );
  }

  void _desktopPath(String path) {
    openDesktopDestination(
      context,
      path: path,
      currentPath: '/leads',
      session: widget.session,
      access: state.access,
      enabled: !state.writing && !state.connecting && !state.expired,
    );
  }

  Future<void> _brand() async {
    if (!state.canSwitchBrand) return;
    final selected = await showModalBottomSheet<BrandChoice>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'Organizações',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
            ),
            for (final b in state.brands)
              ListTile(
                title: Text(b.name),
                enabled: b.available,
                trailing: state.brand?.id == b.id
                    ? const Icon(Icons.check, color: emerald)
                    : null,
                onTap: () => Navigator.pop(c, b),
              ),
          ],
        ),
      ),
    );
    if (selected != null && mounted && selected.id != state.brand?.id) {
      debounce?.cancel();
      search.clear();
      await state.initialize(selected);
    }
  }

  void _search(String value) {
    debounce?.cancel();
    debounce = Timer(const Duration(milliseconds: 300), () {
      if (!mounted || !state.allowed) return;
      final q = state.query;
      state.load(
        LeadQuery(
          search: value,
          filters: q.filters,
          rating: q.rating,
          whatsapp: q.whatsapp,
        ),
      );
    });
  }

  void _apply(LeadQuery q) {
    debounce?.cancel();
    state.load(
      LeadQuery(
        search: search.text,
        filters: q.filters,
        rating: q.rating,
        whatsapp: q.whatsapp,
      ),
    );
  }

  void _status(String? status) {
    final q = state.query, filters = Map<String, Set<String>>.from(q.filters);
    if (status == null) {
      filters.remove('status');
    } else {
      filters['status'] = {status};
    }
    _apply(LeadQuery(filters: filters, rating: q.rating, whatsapp: q.whatsapp));
  }

  Future<void> _filters() async {
    final result = await showModalBottomSheet<LeadQuery>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => _FilterSheet(query: state.query, facets: state.facets),
    );
    if (result != null && mounted) _apply(result);
  }

  Future<bool> _confirm(
    String title,
    String message, {
    String label = 'Confirmar',
    bool destructive = false,
  }) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              style: destructive
                  ? FilledButton.styleFrom(backgroundColor: Colors.red.shade700)
                  : null,
              onPressed: () => Navigator.pop(c, true),
              child: Text(label),
            ),
          ],
        ),
      ) ==
      true;
  Future<void> _delete() async {
    final d = state.detail;
    if (d == null || !state.canWrite) return;
    if (await _confirm(
          'Remover contato?',
          '“${d.name}” será removido desta organização. Esta ação não pode ser desfeita.',
          label: 'Remover',
          destructive: true,
        ) &&
        mounted &&
        state.detail?.id == d.id) {
      await state.remove();
    }
  }

  Future<void> _bulkDelete() async {
    if (!state.canWrite || state.selected.isEmpty) return;
    final n = state.selected.length;
    if (await _confirm(
          'Remover $n contatos?',
          'Os registros selecionados serão removidos, incluindo os de outras páginas. Não é possível desfazer.',
          label: 'Remover',
          destructive: true,
        ) &&
        mounted) {
      await state.bulk();
    }
  }

  Future<void> _bulkEdit() async {
    final patch = await showDialog<JsonMap>(
      context: context,
      builder: (c) => const _BulkDialog(),
    );
    if (patch != null &&
        mounted &&
        await _confirm(
          'Atualizar ${state.selected.length} contatos?',
          'Os campos selecionados serão substituídos em todos os contatos marcados.',
          label: 'Atualizar',
        ) &&
        mounted) {
      await state.bulk(patch: patch);
    }
  }

  Future<void> _validate() async {
    final d = state.detail;
    if (d == null || !state.canValidate) return;
    if (await _confirm(
          'Validar WhatsApp?',
          'O sistema consultará o número de ${d.name} pela conexão WhatsApp existente. Nenhuma mensagem será enviada.',
          label: 'Validar',
        ) &&
        mounted &&
        state.detail?.id == d.id) {
      await state.validateWhatsApp();
    }
  }

  Future<void> _validateBatch() async {
    if (!state.canValidate ||
        state.selected.isEmpty ||
        state.selected.length > 300) {
      return;
    }
    if (await _confirm(
          'Validar ${state.selected.length} contatos?',
          'Serão revisados apenas os números pendentes. Nenhuma mensagem será enviada.',
          label: 'Validar',
        ) &&
        mounted) {
      await state.validateSelected();
    }
  }

  Future<void> _edit() async {
    final item = state.detail;
    if (item == null || !state.canWrite) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (c) => _EditDialog(
        lead: item,
        onSave: (patch) async =>
            mounted && state.detail?.id == item.id && await state.save(patch),
      ),
    );
  }

  Future<void> _import() async {
    if (!state.canImport || state.brand == null) return;
    final refresh = await showSmartImport(
      context,
      session: widget.session,
      brand: state.brand!,
      workspace: widget.workspace,
      backend: widget.importBackend,
      picker: widget.importPicker,
    );
    if (refresh && mounted) await state.refresh();
  }

  Future<void> _legacy() async {
    if (await _confirm(
          'Abrir ferramentas atuais?',
          'Validação de toda a base e preparo de mensagens continuam no sistema web nesta rodada.',
          label: 'Abrir web',
        ) &&
        mounted) {
      await openExisting(context, '/leads');
    }
  }

  Widget _empty(
    String title,
    String message, {
    IconData icon = Icons.people_outline,
    Widget? action,
  }) => Center(
    child: Padding(
      padding: const EdgeInsets.all(25),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: emerald, size: 34),
          const SizedBox(height: 16),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 7),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(color: muted),
          ),
          if (action != null) ...[const SizedBox(height: 14), action],
        ],
      ),
    ),
  );
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (c, _) {
      final width = MediaQuery.sizeOf(c).width, desktop = width >= 1160;
      final split = desktop && DesktopMenuScope.contentWidth(c) >= 1040;
      final isDetail = state.detailId != null;
      return Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(
          child: Column(
            children: [
              Container(
                height: 62,
                padding: EdgeInsets.symmetric(horizontal: desktop ? 28 : 12),
                decoration: const BoxDecoration(
                  border: Border(bottom: BorderSide(color: line)),
                ),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: isDetail && !split
                          ? 'Voltar à lista'
                          : 'Voltar ao Assistente',
                      onPressed: state.writing
                          ? null
                          : isDetail && !split
                          ? state.closeDetail
                          : _assistant,
                      icon: const Icon(Icons.arrow_back),
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: InkWell(
                        onTap: state.brands.isNotEmpty ? _brand : null,
                        borderRadius: BorderRadius.circular(10),
                        child: Row(
                          children: [
                            Container(
                              width: 34,
                              height: 34,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: const Color(0xffe8f1eb),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                (state.brand?.name ?? 'L').characters.first
                                    .toUpperCase(),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: emerald,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Flexible(
                              child: Text(
                                state.brand?.name ?? 'LeadCapture',
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 16,
                                ),
                              ),
                            ),
                            if (state.brands.length > 1)
                              const Icon(Icons.expand_more, size: 18),
                            if (desktop)
                              const Text(
                                '  /  CRM  /  Leads',
                                style: TextStyle(color: muted),
                              ),
                          ],
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Atualizar',
                      onPressed: state.allowed && !state.writing
                          ? state.refresh
                          : null,
                      icon: const Icon(Icons.refresh),
                    ),
                    if (desktop)
                      TextButton.icon(
                        onPressed: state.writing ? null : _assistant,
                        icon: const Icon(Icons.chat_bubble_outline, size: 18),
                        label: const Text('Assistente'),
                      ),
                    if (widget.session.user['recovery_session'] == true)
                      IconButton(
                        tooltip: 'Sair da sessão',
                        onPressed: widget.onLogout,
                        icon: const Icon(Icons.logout),
                      ),
                  ],
                ),
              ),
              if (state.writing)
                const LinearProgressIndicator(minHeight: 2, color: emerald),
              Expanded(
                child: DesktopMenuFrame(
                  currentPath: '/leads',
                  access: state.access,
                  enabled:
                      !state.writing && !state.connecting && !state.expired,
                  onPath: _desktopPath,
                  child: state.expired
                      ? _empty(
                          'Sessão expirada',
                          'Entre novamente para acessar seus contatos.',
                          action: FilledButton(
                            onPressed: widget.onLogout,
                            child: const Text('Entrar'),
                          ),
                        )
                      : !state.allowed
                      ? (state.connecting
                            ? const _Skeleton()
                            : _empty(
                                'CRM de leads',
                                state.error ??
                                    (state.brand == null
                                        ? 'Escolha a organização para continuar.'
                                        : 'O CRM não está disponível nesta organização.'),
                                action: FilledButton(
                                  onPressed:
                                      state.brand == null &&
                                          state.brands.isNotEmpty
                                      ? _brand
                                      : () => state.initialize(),
                                  child: Text(
                                    state.brand == null &&
                                            state.brands.isNotEmpty
                                        ? 'Escolher organização'
                                        : 'Tentar novamente',
                                  ),
                                ),
                              ))
                      : split
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: _list()),
                            if (isDetail) ...[
                              const VerticalDivider(width: 1, color: line),
                              SizedBox(
                                width: (DesktopMenuScope.contentWidth(c) * .29)
                                    .clamp(365, 455),
                                child: _details(),
                              ),
                            ],
                          ],
                        )
                      : isDetail
                      ? _details()
                      : _list(),
                ),
              ),
              if (!desktop && state.allowed && !isDetail)
                Container(
                  height: 64,
                  decoration: const BoxDecoration(
                    border: Border(top: BorderSide(color: line)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _NavItem(
                        'Assistente',
                        Icons.chat_bubble_outline,
                        onPressed: _assistant,
                      ),
                      _NavItem(
                        'Leads',
                        Icons.people_outline,
                        active: true,
                        onPressed: () {
                          if (state.detailId != null) state.closeDetail();
                        },
                      ),
                      _NavItem(
                        'Ferramentas',
                        Icons.grid_view_rounded,
                        onPressed: _legacy,
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
  Widget _list() => LayoutBuilder(
    builder: (c, box) {
      final compact = box.maxWidth < 600, wide = box.maxWidth >= 700;
      final f = state.facets, s = state.stats;
      final sel = state.query.filters['status'] ?? {};
      return Column(
        children: [
          Expanded(
            child: CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    compact ? 17 : 27,
                    23,
                    compact ? 17 : 27,
                    0,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Leads',
                                    style: TextStyle(
                                      fontSize: compact ? 29 : 35,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: -1.3,
                                      height: 1.1,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    state.readOnly
                                        ? 'Somente consulta'
                                        : 'Gerencie seus contatos',
                                    style: TextStyle(
                                      color: muted,
                                      fontSize: compact ? 13 : 14,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (!state.readOnly)
                              FilledButton.icon(
                                key: const Key('open-smart-import'),
                                onPressed: state.canImport ? _import : null,
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size(48, 44),
                                  padding: EdgeInsets.symmetric(
                                    horizontal: compact ? 12 : 18,
                                  ),
                                ),
                                icon: const Icon(
                                  Icons.auto_awesome_outlined,
                                  size: 18,
                                ),
                                label: const Text('Importar'),
                              ),
                            if (!state.readOnly) const SizedBox(width: 7),
                            if (!state.readOnly)
                              IconButton.outlined(
                                tooltip: 'Outras ferramentas',
                                onPressed: _legacy,
                                icon: const Icon(Icons.more_horiz),
                              ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        LayoutBuilder(
                          builder: (c, b) {
                            final metrics = [
                              (
                                'Total',
                                f?.total ??
                                    (state.query.activeCount == 0 &&
                                            state.query.search.isEmpty
                                        ? state.result?.total
                                        : null),
                                Icons.people_outline,
                                null,
                                null,
                              ),
                              (
                                'Novos',
                                f?.status('new'),
                                Icons.person_add_alt_1_outlined,
                                'new',
                                null,
                              ),
                              (
                                'WhatsApp',
                                s?['with_whatsapp'] == null
                                    ? null
                                    : countOf(s!['with_whatsapp']),
                                Icons.chat_outlined,
                                null,
                                true,
                              ),
                              (
                                'Em conversão',
                                f == null
                                    ? null
                                    : f.status('replied') +
                                          f.status('negotiating'),
                                Icons.trending_up,
                                null,
                                null,
                              ),
                              (
                                'Convertidos',
                                f?.status('converted'),
                                Icons.check_circle_outline,
                                'converted',
                                null,
                              ),
                            ];
                            final cardWidth = b.maxWidth >= 740
                                ? (b.maxWidth - 40) / 5
                                : (b.maxWidth - 20) / 3;
                            return SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  for (final m in metrics)
                                    Padding(
                                      padding: EdgeInsets.only(
                                        right: m == metrics.last ? 0 : 10,
                                      ),
                                      child: SizedBox(
                                        width: cardWidth,
                                        child: _Metric(
                                          m.$1,
                                          m.$2,
                                          m.$3,
                                          active:
                                              m.$4 != null &&
                                                  sel.length == 1 &&
                                                  sel.contains(m.$4) ||
                                              m.$5 == true &&
                                                  state.query.whatsapp == true,
                                          onTap: m.$4 != null
                                              ? () => _status(
                                                  sel.contains(m.$4)
                                                      ? null
                                                      : m.$4,
                                                )
                                              : m.$5 == true
                                              ? () {
                                                  final q = state.query;
                                                  _apply(
                                                    LeadQuery(
                                                      filters: q.filters,
                                                      rating: q.rating,
                                                      whatsapp:
                                                          q.whatsapp == true
                                                          ? null
                                                          : true,
                                                    ),
                                                  );
                                                }
                                              : null,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: 18),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              for (final entry in <String?, String>{
                                null: 'Todos',
                                'new': 'Novos',
                                'contacted': 'Contatados',
                                'replied': 'Responderam',
                                'negotiating': 'Negociando',
                                'converted': 'Convertidos',
                                'lost': 'Perdidos',
                              }.entries)
                                Padding(
                                  padding: const EdgeInsets.only(right: 7),
                                  child: ChoiceChip(
                                    label: Text(entry.value),
                                    selected: entry.key == null
                                        ? sel.isEmpty
                                        : sel.length == 1 &&
                                              sel.contains(entry.key),
                                    showCheckmark: false,
                                    onSelected: (_) => _status(entry.key),
                                    selectedColor: const Color(0xffe3f1e9),
                                    backgroundColor: Colors.white,
                                    side: const BorderSide(color: line),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                key: const Key('crm-search'),
                                controller: search,
                                onChanged: _search,
                                textInputAction: TextInputAction.search,
                                onSubmitted: (v) {
                                  debounce?.cancel();
                                  final q = state.query;
                                  state.load(
                                    LeadQuery(
                                      search: v,
                                      filters: q.filters,
                                      rating: q.rating,
                                      whatsapp: q.whatsapp,
                                    ),
                                  );
                                },
                                decoration: InputDecoration(
                                  hintText: 'Buscar contatos',
                                  prefixIcon: const Icon(
                                    Icons.search,
                                    size: 20,
                                  ),
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(
                                    vertical: 13,
                                    horizontal: 12,
                                  ),
                                  suffixIcon: search.text.isEmpty
                                      ? null
                                      : IconButton(
                                          tooltip: 'Limpar busca',
                                          onPressed: () {
                                            search.clear();
                                            _search('');
                                            setState(() {});
                                          },
                                          icon: const Icon(
                                            Icons.close,
                                            size: 18,
                                          ),
                                        ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton.icon(
                              onPressed: state.writing ? null : _filters,
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(44, 46),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                              ),
                              icon: const Icon(Icons.tune, size: 18),
                              label: Text(
                                'Filtros${state.query.activeCount > 0 ? ' (${state.query.activeCount})' : ''}',
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        if (state.error != null) ...[
                          _Banner(
                            state.error!,
                            error: true,
                            action: TextButton(
                              onPressed: state.refresh,
                              child: const Text('Atualizar'),
                            ),
                          ),
                          const SizedBox(height: 8),
                        ],
                        if (state.notice != null) ...[
                          _Banner(
                            state.notice!,
                            error: state.uncertain,
                            action: state.uncertain
                                ? TextButton(
                                    onPressed: state.refresh,
                                    child: const Text('Conferir'),
                                  )
                                : null,
                          ),
                          const SizedBox(height: 8),
                        ],
                        if (!state.readOnly && state.selected.isNotEmpty) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xffe8f1eb),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Wrap(
                              spacing: 6,
                              runSpacing: 2,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  '${state.selected.length} selecionados',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                    color: emerald,
                                  ),
                                ),
                                TextButton(
                                  onPressed: state.canWrite ? _bulkEdit : null,
                                  child: const Text('Editar'),
                                ),
                                TextButton(
                                  onPressed:
                                      state.canValidate &&
                                          state.selected.length <= 300
                                      ? _validateBatch
                                      : null,
                                  child: const Text('Validar WA'),
                                ),
                                TextButton(
                                  onPressed: state.canWrite
                                      ? _bulkDelete
                                      : null,
                                  child: const Text('Remover'),
                                ),
                                IconButton(
                                  tooltip: 'Limpar seleção',
                                  onPressed: state.clearSelection,
                                  icon: const Icon(Icons.close, size: 18),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 8),
                        ],
                        Row(
                          children: [
                            if (!state.readOnly)
                              Checkbox(
                                value:
                                    state.result?.items.isNotEmpty == true &&
                                    state.result!.items.every(
                                      (l) => state.selected.contains(l.id),
                                    ),
                                onChanged:
                                    state.result?.items.isNotEmpty == true &&
                                        !state.writing
                                    ? (_) => state.togglePage()
                                    : null,
                                semanticLabel: 'Selecionar página',
                              ),
                            Expanded(
                              child: Text(
                                state.loading
                                    ? 'Carregando contatos…'
                                    : state.result == null
                                    ? 'Contatos'
                                    : '${state.result!.total} contatos',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                            if (wide)
                              const SizedBox(
                                width: 155,
                                child: Text(
                                  'Contato',
                                  style: TextStyle(color: muted, fontSize: 12),
                                ),
                              ),
                            if (wide)
                              const SizedBox(
                                width: 130,
                                child: Text(
                                  'Status',
                                  style: TextStyle(color: muted, fontSize: 12),
                                ),
                              ),
                            if (wide)
                              const SizedBox(
                                width: 94,
                                child: Text(
                                  'WhatsApp',
                                  style: TextStyle(color: muted, fontSize: 12),
                                ),
                              ),
                          ],
                        ),
                        const Divider(height: 1, color: line),
                      ],
                    ),
                  ),
                ),
                if (state.loading)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: compact ? 18 : 28,
                      ),
                      child: const _Skeleton(),
                    ),
                  ),
                if (!state.loading && state.result?.items.isEmpty == true)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 36),
                      child: _empty(
                        'Nenhum contato encontrado',
                        'Tente outros filtros ou limpe a busca.',
                        action: TextButton(
                          onPressed: () {
                            search.clear();
                            _apply(const LeadQuery());
                          },
                          child: const Text('Limpar filtros'),
                        ),
                      ),
                    ),
                  ),
                if (!state.loading && state.result != null)
                  SliverPadding(
                    padding: EdgeInsets.symmetric(
                      horizontal: compact ? 17 : 27,
                    ),
                    sliver: SliverList.builder(
                      itemCount: state.result!.items.length,
                      itemBuilder: (c, i) {
                        final lead = state.result!.items[i];
                        return _LeadRow(
                          lead: lead,
                          wide: wide,
                          selected: state.selected.contains(lead.id),
                          showSelection: !state.readOnly,
                          active: state.detailId == lead.id,
                          onSelect: state.readOnly || state.writing
                              ? null
                              : (_) => state.toggle(lead.id),
                          onOpen: state.writing
                              ? null
                              : () => state.open(lead.id),
                        );
                      },
                    ),
                  ),
                const SliverToBoxAdapter(child: SizedBox(height: 16)),
              ],
            ),
          ),
          if (state.result != null && !state.loading)
            Container(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 18 : 28,
                vertical: 8,
              ),
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: line)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      state.result!.total == 0
                          ? '0 registros'
                          : '${(state.result!.page - 1) * LeadQuery.limit + 1}–${(state.result!.page - 1) * LeadQuery.limit + state.result!.items.length} de ${state.result!.total}',
                      style: const TextStyle(color: muted, fontSize: 12),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Página anterior',
                    onPressed: !state.writing && state.query.page > 1
                        ? () => state.load(
                            state.query.withPage(state.query.page - 1),
                          )
                        : null,
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Text(
                    '${state.query.page} / ${state.result!.pages}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Próxima página',
                    onPressed:
                        !state.writing && state.query.page < state.result!.pages
                        ? () => state.load(
                            state.query.withPage(state.query.page + 1),
                          )
                        : null,
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
            ),
        ],
      );
    },
  );
  Widget _details() {
    final lead = state.detail;
    if (state.detailLoading) return const _Skeleton();
    if (lead == null) {
      return _empty(
        'Contato indisponível',
        state.detailError ?? 'Não foi possível carregar este contato.',
        action: TextButton(
          onPressed: () => state.open(state.detailId!),
          child: const Text('Tentar novamente'),
        ),
      );
    }
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(19, 12, 15, 11),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: line)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  state.readOnly
                      ? 'Ficha do contato · Somente consulta'
                      : 'Ficha do contato',
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 15,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Fechar ficha',
                onPressed: state.writing ? null : state.closeDetail,
                icon: const Icon(Icons.close, size: 20),
              ),
            ],
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(22),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(child: _Avatar(lead.name, size: 62)),
                    const SizedBox(height: 12),
                    Text(
                      lead.name,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 24,
                        letterSpacing: -.5,
                      ),
                    ),
                    Text(
                      [
                        lead.category,
                        lead.location,
                      ].where((s) => s.isNotEmpty).join(' · '),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: muted),
                    ),
                    const SizedBox(height: 10),
                    Center(child: _Status(lead)),
                    if (lead.rating > 0)
                      Center(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 9),
                          child: Text(
                            '★ ${lead.rating.toStringAsFixed(1)} · ${countOf(lead.data['google_reviews_count'])} avaliações',
                            style: const TextStyle(color: muted, fontSize: 13),
                          ),
                        ),
                      ),
                    const SizedBox(height: 22),
                    if (state.detailError != null || state.uncertain) ...[
                      _Banner(
                        state.detailError ??
                            state.notice ??
                            'Confira os dados antes de repetir.',
                        error: true,
                        action: TextButton(
                          onPressed: state.refresh,
                          child: const Text('Conferir'),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (state.notice != null && !state.uncertain) ...[
                      _Banner(state.notice!),
                      const SizedBox(height: 12),
                    ],
                    _Section('Contato', [
                      _Field(
                        'Telefone',
                        lead.phone,
                        Icons.phone_outlined,
                        copy: true,
                      ),
                      _Field(
                        'Telefone secundário',
                        str(lead.data['phone_secondary']),
                        Icons.phone_outlined,
                        copy: true,
                      ),
                      _Field(
                        'E-mail',
                        lead.email,
                        Icons.mail_outline,
                        copy: true,
                      ),
                      _Field(
                        'Site',
                        str(lead.data['website']),
                        Icons.language,
                        copy: true,
                      ),
                      _Field(
                        'WhatsApp',
                        lead.whatsApp == true
                            ? 'Validado'
                            : lead.whatsApp == false
                            ? 'Sem WhatsApp'
                            : 'Não verificado',
                        Icons.chat_bubble_outline,
                      ),
                      if (!state.readOnly)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                          child: OutlinedButton.icon(
                            onPressed:
                                state.canValidate &&
                                    lead.phone
                                            .replaceAll(RegExp(r'\D'), '')
                                            .length >=
                                        8
                                ? _validate
                                : null,
                            icon: const Icon(Icons.verified_outlined, size: 18),
                            label: Text(
                              lead.whatsApp == null
                                  ? 'Validar WhatsApp'
                                  : 'Revalidar WhatsApp',
                            ),
                          ),
                        ),
                    ]),
                    const SizedBox(height: 13),
                    _Section('Empresa e localização', [
                      _Field(
                        'Nome fantasia',
                        str(lead.data['trade_name']),
                        Icons.business_outlined,
                      ),
                      _Field(
                        'Endereço',
                        str(
                          lead.data['address'] ?? lead.data['address_street'],
                        ),
                        Icons.pin_drop_outlined,
                        copy: true,
                      ),
                      _Field('Cidade / UF', lead.location, Icons.location_city),
                      _Field(
                        'CEP',
                        str(lead.data['zip_code'] ?? lead.data['address_zip']),
                        Icons.local_post_office_outlined,
                      ),
                      _Field(
                        'Categoria',
                        lead.category,
                        Icons.category_outlined,
                      ),
                      _Field(
                        'Origem',
                        const {
                              'google_places': 'Google Places',
                              'manual': 'Manual',
                              'import': 'Importação',
                              'referral': 'Indicação',
                              'website': 'Site',
                            }[str(lead.data['source'])] ??
                            str(lead.data['source']),
                        Icons.near_me_outlined,
                      ),
                    ]),
                    const SizedBox(height: 13),
                    _Section('Acompanhamento', [
                      _Field(
                        'Tipo de cliente',
                        str(lead.data['client_type']),
                        Icons.person_outline,
                      ),
                      if (lead.tags.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child: Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final t in lead.tags)
                                Chip(
                                  label: Text(t),
                                  visualDensity: VisualDensity.compact,
                                ),
                            ],
                          ),
                        ),
                      _Field('Notas', str(lead.data['notes']), Icons.notes),
                    ]),
                    const SizedBox(height: 14),
                    if (!state.readOnly)
                      TextButton.icon(
                        onPressed: state.canWrite ? _delete : null,
                        icon: const Icon(
                          Icons.delete_outline,
                          color: Colors.red,
                        ),
                        label: const Text(
                          'Remover contato',
                          style: TextStyle(color: Colors.red),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (!state.readOnly)
          Container(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 15),
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: line)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: state.canWrite ? _edit : null,
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('Editar contato'),
                  ),
                ),
                const SizedBox(width: 9),
                OutlinedButton(
                  onPressed: _legacy,
                  child: const Text('Mais ações'),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
