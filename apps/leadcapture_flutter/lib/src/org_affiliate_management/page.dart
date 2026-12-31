import 'package:flutter/material.dart';
import '../backend.dart';
import '../design.dart';
import '../workspace/api.dart';
import '../workspace/desktop_navigation.dart';
import 'api.dart';

const _paper = Color(0xfff3f6f3),
    _edge = Color(0xffdce5de),
    _deep = Color(0xff164431),
    _soft = Color(0xffe6f2e8);
const _amber = Color(0xff8b611e);
const _icons = {
  'Programas': Icons.account_tree_outlined,
  'Produtos': Icons.inventory_2_outlined,
  'Materiais': Icons.photo_library_outlined,
  'Aprendizado': Icons.school_outlined,
  'Mensagens': Icons.chat_bubble_outline,
  'Distribuição': Icons.alt_route,
  'Domínios': Icons.language,
  'Ranking e prêmios': Icons.emoji_events_outlined,
  'Push': Icons.notifications_outlined,
};
String _group(String kind) =>
    managementGroups.entries.firstWhere((e) => e.value.contains(kind)).key;
String _name(JsonMap v) => str(v['title'], str(v['name'], 'Registro'));

class OrgAffiliateManagementPage extends StatefulWidget {
  const OrgAffiliateManagementPage({
    super.key,
    required this.session,
    required this.workspace,
    required this.toolPath,
    required this.onLogout,
    this.api,
    this.marker = const SecureManagementMarker(),
  });
  final Session session;
  final WorkspaceBackend workspace;
  final String toolPath;
  final VoidCallback onLogout;
  final AffiliateManagementBackend? api;
  final ManagementMarker marker;
  @override
  State<OrgAffiliateManagementPage> createState() =>
      _OrgAffiliateManagementPageState();
}

class _OrgAffiliateManagementPageState
    extends State<OrgAffiliateManagementPage> {
  late final AffiliateManagementBackend api =
      widget.api ?? HttpAffiliateManagementBackend();
  final formKey = GlobalKey<FormState>();
  final search = TextEditingController();
  List<BrandChoice> brands = [];
  BrandChoice? brand;
  WorkspaceAccess? access;
  ManagementSnapshot? snapshot;
  String kind = 'programs', listMode = 'source';
  int offset = 0, epoch = 0, fieldsVersion = 0, request = 0;
  String? error, info, pendingOp;
  JsonMap? pendingPayload, editing;
  Map<String, String> values = {};
  bool loading = true, writing = false, dirty = false, pendingCanonical = false;
  bool get ready =>
      brand != null &&
      access?.brandActive == true &&
      access?.maintenance == false &&
      access?.modules['affiliates'] == true;
  bool get open => editing != null;
  bool get editable =>
      snapshot?.mutationEnabled == true &&
      editing?['status'] != 'archived' &&
      !writing &&
      pendingOp == null;
  bool get blocked => writing || pendingOp != null;
  bool valid(int e) => mounted && epoch == e;
  String message(Object e) =>
      e is ApiFailure ? e.message : 'Não foi possível confirmar a operação.';
  @override
  void initState() {
    super.initState();
    search.addListener(redraw);
    initialize();
  }

  void redraw() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    epoch++;
    request++;
    search.dispose();
    super.dispose();
  }

  Future<void> initialize([BrandChoice? choice]) async {
    final e = ++epoch;
    ++request;
    setState(() {
      loading = true;
      brand = null;
      access = null;
      snapshot = null;
      editing = null;
      dirty = false;
      error = null;
      info = null;
      pendingOp = null;
      pendingPayload = null;
      search.clear();
      offset = 0;
    });
    try {
      final set = await widget.workspace.brands(widget.session);
      if (!valid(e)) return;
      brands = set.items;
      final b = brands
          .where((b) => b.available && b.id == (choice?.id ?? set.activeId))
          .firstOrNull;
      if (b == null) {
        setState(() => error = 'Escolha uma organização ativa.');
        return;
      }
      if (choice != null) {
        await widget.workspace.activateBrand(widget.session, b.id);
      }
      final a = await widget.workspace.access(widget.session, b.id);
      if (!valid(e)) return;
      setState(() {
        brand = b;
        access = a;
      });
      if (!ready) {
        setState(() => error = 'Módulo de afiliados não disponível.');
        return;
      }
      final marker = await widget.marker.read(b.id);
      if (!valid(e)) return;
      if (marker != null && !managementOp(marker)) {
        throw const ApiFailure('Recuperação local não confirmada.');
      }
      setState(() => pendingOp = marker);
      await load();
    } catch (ex) {
      if (valid(e)) setState(() => error = message(ex));
    } finally {
      if (valid(e)) setState(() => loading = false);
    }
  }

  Future<void> load({int? at}) async {
    if (!ready) return;
    final e = epoch, n = ++request, b = brand!.id, k = kind, p = at ?? offset;
    setState(() {
      loading = true;
      error = null;
      snapshot = null;
    });
    try {
      final out = await api.list(widget.session, b, k, p);
      if (valid(e) && request == n) {
        setState(() {
          snapshot = out;
          offset = p;
        });
      }
    } catch (ex) {
      if (valid(e) && request == n) setState(() => error = message(ex));
    } finally {
      if (valid(e) && request == n) setState(() => loading = false);
    }
  }

  Future<bool> confirm(String title, String text, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: Text(text),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Voltar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(action),
            ),
          ],
        ),
      ) ==
      true;
  void snack(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<bool> canLeave() async {
    if (blocked) {
      snack('Recupere o recibo antes de mudar de tela.');
      return false;
    }
    if (!dirty) return true;
    return confirm(
      'Descartar alterações locais?',
      'O rascunho ainda não foi confirmado pelo servidor.',
      'Descartar',
    );
  }

  Future<void> selectKind(String next) async {
    if (next == kind || !await canLeave() || !mounted) return;
    setState(() {
      kind = next;
      editing = null;
      dirty = false;
      values = {};
      offset = 0;
      search.clear();
      listMode = 'source';
      info = null;
    });
    await load();
  }

  Future<void> selectBrand() async {
    if (!await canLeave() || !mounted) return;
    final chosen = await showModalBottomSheet<BrandChoice>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Organização')),
            for (final b in brands)
              ListTile(
                title: Text(b.name),
                enabled: b.available,
                onTap: b.available ? () => Navigator.pop(c, b) : null,
                trailing: b.id == brand?.id
                    ? const Icon(Icons.check, color: emerald)
                    : null,
              ),
          ],
        ),
      ),
    );
    if (chosen != null && mounted && chosen.id != brand?.id) {
      await initialize(chosen);
    }
  }

  Future<void> navigate(String path) async {
    await openDesktopDestination(
      context,
      path: path,
      currentPath: widget.toolPath,
      session: widget.session,
      access: access,
      enabled: ready && !blocked,
      confirmLeave: () async => await canLeave() && mounted,
    );
  }

  Future<void> back() async {
    if (!await canLeave() || !mounted) return;
    if (open) {
      setState(() {
        editing = null;
        values = {};
        dirty = false;
      });
    } else {
      Navigator.of(
        context,
      ).pushReplacementNamed('/afiliados', arguments: widget.session);
    }
  }

  void begin({JsonMap? source, JsonMap? draft}) {
    final s = snapshot;
    if (s == null || blocked) return;
    if (draft != null) {
      editing = {...draft};
      values = stringValues(draft['values']);
    } else {
      editing = {
        'id': null,
        'kind': kind,
        'source_id': source?['id'],
        'source_revision': source?['revision'],
        'revision': 0,
        'status': 'draft',
      };
      final prior = source == null
          ? <String, String>{}
          : stringValues(source['values']);
      values = {for (final f in s.fields) f.key: prior[f.key] ?? f.initial};
    }
    setState(() {
      dirty = editing!['id'] == null && s.mutationEnabled;
      fieldsVersion++;
      info = null;
      error = null;
    });
  }

  Future<void> closeEdit() async {
    if (await canLeave() && mounted) {
      setState(() {
        editing = null;
        values = {};
        dirty = false;
      });
    }
  }

  Future<void> save({bool archive = false}) async {
    final item = editing, s = snapshot;
    if (item == null || s == null || !editable) return;
    if (!archive && !(formKey.currentState?.validate() ?? false)) return;
    if (archive && item['id'] == null) return;
    if (!await confirm(
          archive ? 'Arquivar rascunho privado?' : 'Salvar proposta privada?',
          archive
              ? 'O registro original não será removido.'
              : 'Este planejamento fica apenas nesta organização. Não publica, ativa, envia ou realiza repasses.',
          archive ? 'Arquivar' : 'Salvar rascunho',
        ) ||
        !mounted) {
      return;
    }
    final op = managementOperation(),
        payload = <String, dynamic>{
          'kind': kind,
          'id': item['id'],
          'revision': item['revision'],
          'source_id': item['source_id'],
          'source_revision': item['source_revision'],
          'values': archive ? {} : {...values},
          'operation_id': op,
          'confirm': true,
          'status': archive ? 'archived' : 'draft',
        };
    setState(() {
      writing = true;
      error = null;
    });
    try {
      await widget.marker.write(brand!.id, op);
      if (!mounted) return;
      setState(() {
        pendingOp = op;
        pendingPayload = payload;
        pendingCanonical = false;
      });
      await submitPending();
    } catch (ex) {
      if (mounted) setState(() => error = message(ex));
    } finally {
      if (mounted) setState(() => writing = false);
    }
  }

  Future<void> applyMetadata() async {
    final item = editing;
    if (item == null ||
        dirty ||
        blocked ||
        snapshot?.canonicalEnabled != true ||
        item['can_apply_metadata'] != true) {
      return;
    }
    if (!await confirm(
          'Aplicar metadados ao original?',
          kind == 'programs'
              ? 'Somente nome e descrição do programa oculto em rascunho serão atualizados. As demais propostas continuam privadas; nenhuma ativação ou convite será executado.'
              : 'Somente título e texto do material inativo e não publicado serão atualizados. Nenhuma publicação será realizada.',
          'Aplicar metadados',
        ) ||
        !mounted) {
      return;
    }
    final op = managementOperation();
    final payload = {
      'kind': kind,
      'id': item['id'],
      'revision': item['revision'],
      'operation_id': op,
      'confirm': true,
    };
    setState(() => writing = true);
    try {
      await widget.marker.write(brand!.id, op);
      if (!mounted) return;
      setState(() {
        pendingOp = op;
        pendingPayload = payload;
        pendingCanonical = true;
      });
      await submitPending();
    } catch (e) {
      if (mounted) setState(() => error = message(e));
    } finally {
      if (mounted) setState(() => writing = false);
    }
  }

  Future<void> submitPending() async {
    final p = pendingPayload, b = brand?.id, e = epoch;
    if (p == null || b == null) return;
    try {
      final receipt = pendingCanonical
          ? await api.applyMetadata(widget.session, b, p)
          : await api.save(widget.session, b, p);
      if (valid(e)) await applyReceipt(receipt);
    } catch (ex) {
      if (valid(e)) setState(() => error = message(ex));
    }
  }

  Future<void> applyReceipt(ManagementReceipt receipt) async {
    final b = brand!.id,
        k = receipt.retired ? kind : str(receipt.draft['kind']);
    await widget.marker.clear(b);
    if (!mounted) return;
    setState(() {
      pendingOp = null;
      pendingPayload = null;
      pendingCanonical = false;
      writing = false;
      dirty = false;
      kind = k;
      listMode = 'draft';
      editing = null;
      values = {};
      offset = 0;
    });
    await load();
    if (mounted && snapshot != null) {
      if (!receipt.retired) {
        begin(
          draft:
              snapshot!.drafts
                  .where((d) => d['id'] == receipt.draft['id'])
                  .firstOrNull ??
              receipt.draft,
        );
      }
      setState(
        () => info = receipt.retired
            ? 'Operação encerrada sem alteração.'
            : receipt.canonicalApplied
            ? 'Metadados originais atualizados; nenhum programa publicado.'
            : 'Recibo confirmado. Rascunho privado salvo.',
      );
    }
  }

  Future<void> recover() async {
    if (writing || pendingOp == null || brand == null) return;
    final b = brand!.id, op = pendingOp!, e = epoch;
    setState(() {
      writing = true;
      error = null;
    });
    try {
      final receipt = await api.receipt(widget.session, b, op);
      if (!mounted || !valid(e)) return;
      if (receipt != null) {
        await applyReceipt(receipt);
        return;
      }
      final choice = await showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Recibo não localizado'),
          content: const Text(
            'Você pode recuperar a mesma operação ou encerrá-la no servidor. O encerramento impede uma gravação tardia com esse identificador.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Voltar'),
            ),
            if (pendingPayload != null)
              TextButton(
                onPressed: () => Navigator.pop(c, 'retry'),
                child: const Text('Repetir a mesma'),
              ),
            FilledButton(
              onPressed: () => Navigator.pop(c, 'retire'),
              child: const Text('Encerrar operação'),
            ),
          ],
        ),
      );
      if (!valid(e)) return;
      if (choice == 'retry') {
        await submitPending();
      } else if (choice == 'retire') {
        await applyReceipt(await api.retire(widget.session, b, op));
      }
    } catch (ex) {
      if (valid(e)) setState(() => error = message(ex));
    } finally {
      if (valid(e)) setState(() => writing = false);
    }
  }

  Future<void> refresh() async {
    if (await canLeave() && mounted) {
      setState(() {
        editing = null;
        dirty = false;
        values = {};
      });
      await load();
    }
  }

  Widget panel(
    List<Widget> children, {
    EdgeInsets padding = const EdgeInsets.all(18),
  }) => Container(
    width: double.infinity,
    padding: padding,
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: _edge),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    ),
  );
  Widget notice(String text, {bool warning = true}) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: warning ? const Color(0xfffbf2e4) : _soft,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          warning ? Icons.info_outline : Icons.check_circle_outline,
          size: 19,
          color: warning ? _amber : emerald,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: TextStyle(color: warning ? _amber : emerald, fontSize: 12),
          ),
        ),
      ],
    ),
  );
  Widget groupNav() => LayoutBuilder(
    builder: (context, c) {
      final wide = c.maxWidth >= 800;
      final children = [
        for (final entry in managementGroups.entries)
          Padding(
            padding: EdgeInsets.only(right: wide ? 0 : 8, bottom: wide ? 8 : 0),
            child: InkWell(
              key: ValueKey('group-${entry.value.first}'),
              onTap: blocked ? null : () => selectKind(entry.value.first),
              borderRadius: BorderRadius.circular(13),
              child: Container(
                width: wide ? null : 128,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: _group(kind) == entry.key ? _soft : Colors.white,
                  border: Border.all(
                    color: _group(kind) == entry.key ? emerald : _edge,
                  ),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Row(
                  children: [
                    Icon(
                      _icons[entry.key],
                      size: 19,
                      color: _group(kind) == entry.key ? emerald : muted,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        entry.key,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                          color: _group(kind) == entry.key ? _deep : ink,
                        ),
                        maxLines: 2,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ];
      return wide
          ? Wrap(
              spacing: 8,
              runSpacing: 0,
              children: children
                  .map((v) => SizedBox(width: (c.maxWidth - 32) / 5, child: v))
                  .toList(),
            )
          : SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: children),
            );
    },
  );
  Widget subNav() => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        for (final k in managementGroups[_group(kind)]!)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              key: ValueKey('tool-$k'),
              label: Text(managementTitles[k]!),
              selected: kind == k,
              onSelected: blocked ? null : (_) => selectKind(k),
            ),
          ),
      ],
    ),
  );
  Widget status(String s) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
    decoration: BoxDecoration(
      color: _soft,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      s == 'draft'
          ? 'Rascunho'
          : s == 'archived'
          ? 'Arquivado'
          : s == 'true'
          ? 'Ativo no legado'
          : s == 'false'
          ? 'Inativo no legado'
          : s,
      style: const TextStyle(
        color: emerald,
        fontWeight: FontWeight.w700,
        fontSize: 11,
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
  );
  Widget metrics() => LayoutBuilder(
    builder: (context, c) {
      final s = snapshot!,
          data = [
            ('Registros da origem', s.sources.length.toString()),
            (
              'Rascunhos na lista',
              s.drafts.where((x) => x['status'] == 'draft').length.toString(),
            ),
            ('Execução externa', 'Bloqueada'),
          ],
          gap = 10.0,
          width = (c.maxWidth - gap * 2) / 3;
      return Wrap(
        spacing: gap,
        children: data
            .map(
              (e) => SizedBox(
                width: width,
                child: panel([
                  Text(
                    e.$1,
                    style: const TextStyle(color: muted, fontSize: 11),
                    maxLines: 2,
                  ),
                  const SizedBox(height: 7),
                  Text(
                    e.$2,
                    style: TextStyle(
                      color: _deep,
                      fontWeight: FontWeight.w800,
                      fontSize: e.$2 == 'Bloqueada' ? 14 : 24,
                    ),
                  ),
                ], padding: const EdgeInsets.all(12)),
              ),
            )
            .toList(),
      );
    },
  );
  Widget statsPanel() {
    final s = snapshot!,
        queue = objects(s.statistics['queue']),
        ranking = objects(s.statistics['ranking']);
    if (queue.isEmpty && ranking.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: panel([
        Text(
          queue.isNotEmpty
              ? 'Fila registrada (sem processamento)'
              : 'Ranking registrado por período',
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
        ),
        const SizedBox(height: 8),
        ...queue.map(
          (x) => ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(str(x['status'])),
            trailing: Text(
              str(x['total']),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ),
        ...ranking.map(
          (x) => ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(str(x['period'])),
            subtitle: Text('${x['entries']} registros'),
            trailing: Text('${x['sales_count']} vendas'),
          ),
        ),
      ]),
    );
  }

  Widget sourceList() {
    final s = snapshot!,
        draftMode = listMode == 'draft',
        q = search.text.trim().toLowerCase();
    final data = (draftMode ? s.drafts : s.sources).where((r) {
      final title = draftMode
          ? str(
              object(r['values'])['title'],
              str(
                object(r['values'])['name'],
                str(object(r['values'])['label'], 'Rascunho'),
              ),
            )
          : str(r['title']);
      return q.isEmpty || title.toLowerCase().contains(q);
    }).toList();
    return panel([
      Row(
        children: [
          Expanded(
            child: Text(
              managementTitles[kind]!,
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
            ),
          ),
          Icon(_icons[_group(kind)], color: emerald),
        ],
      ),
      const SizedBox(height: 7),
      const Text(
        'Origem e planejamento ficam separados.',
        style: TextStyle(color: muted, fontSize: 12),
      ),
      const SizedBox(height: 14),
      if (s.mutationEnabled)
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            key: const Key('new-management-draft'),
            onPressed: blocked ? null : () => begin(),
            icon: const Icon(Icons.add),
            label: const Text('Nova proposta'),
          ),
        ),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        children: [
          ChoiceChip(
            key: const Key('source-mode'),
            label: const Text('Origem'),
            selected: !draftMode,
            onSelected: blocked
                ? null
                : (_) {
                    setState(() => listMode = 'source');
                    if (offset != 0) load(at: 0);
                  },
          ),
          ChoiceChip(
            key: const Key('draft-mode'),
            label: const Text('Rascunhos'),
            selected: draftMode,
            onSelected: blocked
                ? null
                : (_) {
                    setState(() => listMode = 'draft');
                    if (offset != 0) load(at: 0);
                  },
          ),
        ],
      ),
      const SizedBox(height: 12),
      TextField(
        controller: search,
        maxLength: 100,
        decoration: const InputDecoration(
          labelText: 'Filtrar nesta lista',
          counterText: '',
          prefixIcon: Icon(Icons.search),
        ),
      ),
      const SizedBox(height: 12),
      if (!draftMode && !s.sourceAvailable)
        notice(
          'Fonte original indisponível. Não foi substituída por registros fictícios.',
        ),
      if (!s.storageAvailable && draftMode)
        notice('Armazenamento de rascunhos não homologado.'),
      if (data.isEmpty)
        const Padding(
          padding: EdgeInsets.all(16),
          child: Text(
            'Nenhum registro neste filtro.',
            style: TextStyle(color: muted),
          ),
        ),
      for (final row in data)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Container(
            decoration: BoxDecoration(
              color: _paper,
              border: Border.all(color: _edge),
              borderRadius: BorderRadius.circular(12),
            ),
            child: ListTile(
              dense: true,
              enabled: !blocked,
              onTap: () => begin(
                source: draftMode ? null : row,
                draft: draftMode ? row : null,
              ),
              leading: Icon(
                draftMode ? Icons.edit_note : Icons.article_outlined,
                color: emerald,
              ),
              title: Text(
                draftMode
                    ? str(
                        object(row['values'])['title'],
                        str(
                          object(row['values'])['name'],
                          str(
                            object(row['values'])['label'],
                            'Rascunho privado',
                          ),
                        ),
                      )
                    : _name(row),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(
                draftMode
                    ? 'Versão ${row['revision']} · privado'
                    : 'Registro original',
                style: const TextStyle(fontSize: 11),
              ),
              trailing: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 110),
                child: status(str(row['status'], 'unknown')),
              ),
            ),
          ),
        ),
      if (offset > 0 || (draftMode ? s.draftsMore : s.more))
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            IconButton(
              tooltip: 'Página anterior',
              onPressed: offset > 0 && !blocked
                  ? () => load(at: (offset - 50).clamp(0, 100000))
                  : null,
              icon: const Icon(Icons.chevron_left),
            ),
            Text(
              'Página ${offset ~/ 50 + 1}',
              style: const TextStyle(color: muted),
            ),
            IconButton(
              tooltip: 'Próxima página',
              onPressed: (draftMode ? s.draftsMore : s.more) && !blocked
                  ? () => load(at: offset + 50)
                  : null,
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
      if (draftMode && s.draftsMore)
        notice('Mais rascunhos disponíveis nas próximas páginas.'),
    ]);
  }

  String? validate(ManagementField f, String? raw) {
    final v = (raw ?? '').trim();
    if (f.required && v.isEmpty) return 'Campo obrigatório';
    if (v.isEmpty) return null;
    if (f.type == 'integer' || f.type == 'decimal') {
      final n = num.tryParse(v);
      if (n == null ||
          !n.isFinite ||
          n < (f.min ?? 0) ||
          n > (f.max ?? double.infinity) ||
          (f.type == 'integer' && n % 1 != 0)) {
        return 'Confira o valor';
      }
    } else if (f.max != null && v.length > f.max!) {
      return 'Limite excedido';
    }
    return null;
  }

  Widget field(ManagementField f) {
    final v = values[f.key] ?? '';
    void set(String value) {
      setState(() {
        values[f.key] = value;
        dirty = true;
        info = null;
      });
    }

    if (f.type == 'boolean') {
      return SwitchListTile(
        key: ValueKey('field-${f.key}'),
        contentPadding: EdgeInsets.zero,
        title: Text(
          f.label,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
        value: v == 'true',
        activeThumbColor: emerald,
        onChanged: editable ? (b) => set(b.toString()) : null,
      );
    }
    if (['choice', 'program', 'product'].contains(f.type)) {
      final options = f.type == 'choice'
          ? {...f.options}
          : {
              if (!f.required) '': 'Sem vínculo',
              for (final r in objects(
                snapshot!.refs[f.type == 'program' ? 'programs' : 'products'],
              ))
                str(r['id']): str(r['name']),
            };
      if (v.isNotEmpty && !options.containsKey(v) && managementId(v)) {
        options[v] = 'Registro fora da lista (revalidar)';
      }
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: DropdownButtonFormField<String>(
          key: ValueKey('$fieldsVersion-${f.key}'),
          initialValue: options.containsKey(v) ? v : null,
          isExpanded: true,
          decoration: InputDecoration(labelText: f.label),
          items: options.entries
              .map(
                (e) => DropdownMenuItem(
                  value: e.key,
                  child: Text(
                    e.value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              )
              .toList(),
          onChanged: editable ? (v) => set(v ?? '') : null,
          validator: (v) => validate(f, v),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextFormField(
        key: ValueKey('$fieldsVersion-${f.key}'),
        initialValue: v,
        enabled: editable,
        maxLines: f.type == 'long' ? 3 : 1,
        maxLength: f.type == 'integer' || f.type == 'decimal'
            ? 20
            : f.max?.toInt(),
        keyboardType: f.type == 'integer' || f.type == 'decimal'
            ? TextInputType.numberWithOptions(decimal: f.type == 'decimal')
            : TextInputType.text,
        decoration: InputDecoration(
          labelText: f.label,
          counterText: '',
          alignLabelWithHint: f.type == 'long',
        ),
        onChanged: set,
        validator: (v) => validate(f, v),
      ),
    );
  }

  Widget editor() {
    final item = editing!;
    final title =
        values['title'] ??
        values['name'] ??
        values['label'] ??
        managementTitles[kind]!;
    final body =
        values['body'] ??
        values['description'] ??
        values['content_html'] ??
        values['initial_message_template'] ??
        values['title_template'] ??
        '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        panel([
          Row(
            children: [
              Expanded(
                child: Text(
                  item['id'] == null
                      ? 'Nova proposta'
                      : 'Rascunho privado · v${item['revision']}',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Fechar editor',
                onPressed: blocked ? null : closeEdit,
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            managementTitles[kind]!,
            style: const TextStyle(
              color: emerald,
              fontWeight: FontWeight.w600,
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 12),
          notice(
            'Planejamento privado. Nenhuma ativação, publicação, pagamento, envio ou convite.',
            warning: false,
          ),
          if (item['source_id'] != null)
            Text(
              'Origem vinculada · revisão preservada',
              style: const TextStyle(color: muted, fontSize: 12),
            ),
          if (item['status'] == 'archived') notice('Rascunho arquivado.'),
          if (!snapshot!.mutationEnabled)
            notice('Rascunhos não habilitados para esta organização.'),
          const SizedBox(height: 10),
          Form(
            key: formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (final f in snapshot!.fields) field(f)],
            ),
          ),
          if (editable)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  key: const Key('management-save'),
                  onPressed: dirty ? () => save() : null,
                  icon: const Icon(Icons.save_outlined),
                  label: const Text('Salvar rascunho'),
                ),
                if (snapshot?.canonicalEnabled == true &&
                    item['can_apply_metadata'] == true &&
                    !dirty)
                  OutlinedButton.icon(
                    key: const Key('management-apply-metadata'),
                    onPressed: applyMetadata,
                    icon: const Icon(Icons.fact_check_outlined),
                    label: const Text('Aplicar metadados ao original'),
                  ),
                if (item['id'] != null)
                  OutlinedButton(
                    onPressed: () => save(archive: true),
                    child: const Text('Arquivar proposta'),
                  ),
              ],
            ),
        ]),
        const SizedBox(height: 12),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: _deep,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'PRÉVIA PRIVADA',
                style: TextStyle(
                  color: Colors.white70,
                  letterSpacing: 1,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                title.isEmpty ? 'Título da proposta' : title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              if (body.isNotEmpty)
                Text(
                  body,
                  maxLines: 5,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                ),
              const SizedBox(height: 12),
              const Text(
                'Texto simples · sem execução externa',
                style: TextStyle(color: Colors.white70, fontSize: 11),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget skeleton() => Column(
    children: [
      for (var i = 0; i < 3; i++)
        Container(
          height: 85,
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(
            color: const Color(0xffe7ebe7),
            borderRadius: BorderRadius.circular(14),
          ),
        ),
    ],
  );
  Widget top() => Container(
    color: Colors.white,
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
    child: Row(
      children: [
        IconButton(
          tooltip: 'Voltar',
          onPressed: back,
          icon: const Icon(Icons.arrow_back),
        ),
        const Icon(Icons.handshake_outlined, color: emerald),
        const SizedBox(width: 7),
        const Expanded(
          child: Text(
            'Gestão de afiliados',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          ),
        ),
        if (MediaQuery.sizeOf(context).width < 600)
          IconButton(
            tooltip: brand?.name ?? 'Organização',
            onPressed: brands.isEmpty || blocked ? null : selectBrand,
            icon: const Icon(Icons.business_outlined),
          )
        else
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 230),
            child: TextButton.icon(
              onPressed: brands.isEmpty || blocked ? null : selectBrand,
              icon: const Icon(Icons.business_outlined),
              label: Text(
                brand?.name ?? 'Organização',
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        IconButton(
          tooltip: 'Atualizar',
          onPressed: blocked ? null : refresh,
          icon: const Icon(Icons.refresh),
        ),
        if (MediaQuery.sizeOf(context).width >= 720)
          IconButton(
            tooltip: 'Sair',
            onPressed: () async {
              if (await canLeave()) widget.onLogout();
            },
            icon: const Icon(Icons.logout),
          ),
      ],
    ),
  );
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !dirty && !blocked && !open,
    onPopInvokedWithResult: (didPop, _) async {
      if (!didPop) await back();
    },
    child: Scaffold(
      backgroundColor: _paper,
      body: SafeArea(
        child: Column(
          children: [
            top(),
            const Divider(height: 1),
            Expanded(
              child: DesktopMenuFrame(
                currentPath: widget.toolPath,
                access: access,
                enabled: ready && !blocked,
                onPath: navigate,
                child: LayoutBuilder(
                  builder: (c, b) {
                    final wide = b.maxWidth >= 940;
                    return SingleChildScrollView(
                      padding: EdgeInsets.all(b.maxWidth < 600 ? 14 : 24),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1250),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Operação de parceiros',
                                style: TextStyle(
                                  color: _deep,
                                  fontSize: b.maxWidth < 600 ? 24 : 31,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.6,
                                ),
                              ),
                              const SizedBox(height: 5),
                              const Text(
                                'Programas, conteúdo, regras e divulgação organizados por marca.',
                                style: TextStyle(color: muted, fontSize: 13),
                              ),
                              const SizedBox(height: 16),
                              if (error != null) notice(error!),
                              if (info != null) notice(info!, warning: false),
                              if (pendingOp != null) ...[
                                notice(
                                  'Operação pendente. Confirme o recibo antes de continuar.',
                                ),
                                FilledButton.icon(
                                  onPressed: writing ? null : recover,
                                  icon: const Icon(Icons.receipt_long_outlined),
                                  label: const Text('Recuperar recibo'),
                                ),
                                const SizedBox(height: 12),
                              ],
                              groupNav(),
                              const SizedBox(height: 8),
                              subNav(),
                              const SizedBox(height: 12),
                              if (loading)
                                skeleton()
                              else if (!ready || snapshot == null)
                                panel([
                                  const Text(
                                    'Fonte não confirmada',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  OutlinedButton(
                                    onPressed: blocked
                                        ? null
                                        : () => initialize(),
                                    child: const Text('Tentar novamente'),
                                  ),
                                ])
                              else ...[
                                metrics(),
                                const SizedBox(height: 12),
                                statsPanel(),
                                if (!snapshot!.mutationEnabled)
                                  notice(
                                    'Consulta de origem liberada. Escrita privada depende da habilitação do piloto.',
                                  ),
                                if (wide)
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Expanded(flex: 4, child: sourceList()),
                                      const SizedBox(width: 14),
                                      Expanded(
                                        flex: 6,
                                        child: open
                                            ? editor()
                                            : panel([
                                                const Icon(
                                                  Icons.edit_note,
                                                  color: emerald,
                                                  size: 42,
                                                ),
                                                const SizedBox(height: 10),
                                                const Text(
                                                  'Planeje antes de ativar',
                                                  style: TextStyle(
                                                    fontWeight: FontWeight.w800,
                                                    fontSize: 20,
                                                  ),
                                                ),
                                                const SizedBox(height: 6),
                                                const Text(
                                                  'Selecione um registro original para preparar uma nova versão ou abra um rascunho existente.',
                                                  style: TextStyle(
                                                    color: muted,
                                                  ),
                                                ),
                                                const SizedBox(height: 12),
                                                notice(
                                                  'Nenhuma ação externa é executada nesta área.',
                                                  warning: false,
                                                ),
                                              ]),
                                      ),
                                    ],
                                  )
                                else if (open)
                                  editor()
                                else
                                  sourceList(),
                              ],
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
