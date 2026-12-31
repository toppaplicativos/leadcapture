import 'package:flutter/material.dart';
import 'dart:typed_data';
import 'references.dart';
import 'lab_api.dart';
import 'lab_page.dart';
import '../backend.dart';
import '../design.dart';
import '../workspace/api.dart';
import '../workspace/desktop_navigation.dart';
import 'api.dart';

const forest = Color(0xff143c30),
    sage = Color(0xffeef3ed),
    gold = Color(0xffd4ae72);
const sections = <String, (String, String, IconData)>{
  'featured': ('Destaque', 'Valorize seu produto', Icons.auto_awesome_outlined),
  'promo': ('Promoção', 'Ofertas e preço especial', Icons.sell_outlined),
  'launch': (
    'Lançamento',
    'Apresente uma novidade',
    Icons.rocket_launch_outlined,
  ),
  'educational': (
    'Educacional',
    'Explique os benefícios',
    Icons.menu_book_outlined,
  ),
  'social-proof': (
    'Prova social',
    'Depoimentos verificados',
    Icons.format_quote,
  ),
  'date': (
    'Datas especiais',
    'Campanhas sazonais',
    Icons.card_giftcard_outlined,
  ),
  'winback': ('Recuperação', 'Convide a voltar', Icons.favorite_border),
};
String money(int? cents) {
  if (cents == null) return 'Preço não definido';
  final v = cents / 100;
  return 'R\$ ${v.toStringAsFixed(2).replaceAll('.', ',')}';
}

Color fromHex(String? s, Color fallback) {
  final n = s == null ? null : int.tryParse(s.replaceFirst('#', ''), radix: 16);
  return n == null ? fallback : Color(0xff000000 | n);
}

Widget panel(
  Widget child, {
  Color color = Colors.white,
  EdgeInsets padding = const EdgeInsets.all(18),
}) => Container(
  padding: padding,
  decoration: BoxDecoration(
    color: color,
    borderRadius: BorderRadius.circular(18),
    border: Border.all(color: line),
  ),
  child: child,
);
Widget smallLabel(String s) => Text(
  s,
  style: const TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.w700,
    letterSpacing: 1.1,
    color: muted,
  ),
);

class CreativePage extends StatefulWidget {
  const CreativePage({
    super.key,
    required this.session,
    required this.workspace,
    required this.api,
    required this.onLogout,
    this.qa = false,
  });
  final Session session;
  final WorkspaceBackend workspace;
  final CreativeBackend api;
  final Future<void> Function() onLogout;
  final bool qa;
  @override
  State<CreativePage> createState() => _CreativePageState();
}

class _CreativePageState extends State<CreativePage> {
  BrandChoice? brand;
  List<BrandChoice> brands = [];
  WorkspaceAccess? access;
  CreativeSnapshot? data;
  CreativePreview? preview;
  CreativeDraft? editDraft;
  String section = 'featured', query = '', stage = 'home';
  String? error, selectedProduct;
  bool loading = true, opening = false, dirty = false, saving = false;
  int epoch = 0, selection = 0;
  CreativeMap? pending;
  @override
  void initState() {
    super.initState();
    initialize();
  }

  Future<void> initialize([BrandChoice? selected]) async {
    final e = ++epoch;
    ++selection;
    setState(() {
      loading = true;
      brand = null;
      access = null;
      data = null;
      preview = null;
      stage = 'home';
      error = null;
      opening = false;
      dirty = false;
      pending = null;
    });
    try {
      final b = await widget.workspace.brands(widget.session);
      if (!mounted || e != epoch) return;
      brands = b.items;
      final chosen = brands
          .where((x) => x.available && x.id == (selected?.id ?? b.activeId))
          .firstOrNull;
      if (chosen == null) {
        throw const ApiFailure('Selecione uma organização ativa.');
      }
      if (selected != null) {
        await widget.workspace.activateBrand(widget.session, chosen.id);
      }
      if (!mounted || e != epoch) return;
      final a = await widget.workspace.access(widget.session, chosen.id);
      if (!mounted || e != epoch) return;
      setState(() {
        brand = chosen;
        access = a;
      });
      if (!a.brandActive ||
          a.maintenance ||
          a.modules['ai_creatives'] != true) {
        throw const ApiFailure('Criativos indisponíveis nesta organização.');
      }
      final d = await widget.api.list(widget.session, chosen.id);
      if (!mounted || e != epoch) return;
      setState(() => data = d);
    } on ApiFailure catch (x) {
      if (mounted && e == epoch) setState(() => error = x.message);
    } catch (_) {
      if (mounted && e == epoch) {
        setState(() => error = 'Não foi possível carregar os criativos.');
      }
    } finally {
      if (mounted && e == epoch) setState(() => loading = false);
    }
  }

  Future<bool> canLeave() async {
    if (saving || pending != null) return false;
    if (!dirty) return true;
    return await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('Descartar esta edição?'),
            content: const Text('O rascunho salvo não será alterado.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Continuar'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('Descartar'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> navigate(String path) async {
    await openDesktopDestination(
      context,
      path: path,
      currentPath: '/criativos',
      session: widget.session,
      access: access,
      enabled: !loading && !saving,
      confirmLeave: canLeave,
    );
  }

  Future<void> chooseBrand() async {
    if (!await canLeave() || !mounted) return;
    final next = await showModalBottomSheet<BrandChoice>(
      context: context,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Organização')),
            for (final b in brands)
              ListTile(
                title: Text(b.name),
                enabled: b.available,
                trailing: b.id == brand?.id ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(c, b),
              ),
          ],
        ),
      ),
    );
    if (next != null && next.id != brand?.id && mounted) await initialize(next);
  }

  void selectSection(String s) {
    setState(() {
      section = s;
      stage = 'products';
      query = '';
      preview = null;
      selectedProduct = null;
      error = null;
      ++selection;
      opening = false;
    });
  }

  Future<void> open(CreativeProduct p, {CreativeDraft? draft}) async {
    final currentBrand = brand?.id;
    if (currentBrand == null) return;
    final n = ++selection, e = epoch;
    setState(() {
      stage = 'products';
      opening = true;
      error = null;
      selectedProduct = p.id;
      preview = null;
      editDraft = null;
      pending = null;
      dirty = false;
    });
    try {
      final v = await widget.api.preview(
        widget.session,
        currentBrand,
        p.id,
        section,
      );
      if (!mounted ||
          epoch != e ||
          selection != n ||
          brand?.id != currentBrand ||
          v.product.id != p.id ||
          v.brief.section != section) {
        return;
      }
      if (draft != null && draft.product.revision != v.product.revision) {
        setState(
          () => error =
              'Produto atualizado. Revise o novo preço antes de criar outra versão.',
        );
        return;
      }
      setState(() {
        preview = draft ?? v;
        editDraft = draft;
        stage = 'editor';
        dirty = false;
      });
    } on ApiFailure catch (x) {
      if (mounted && epoch == e && selection == n) {
        setState(() => error = x.message);
      }
    } catch (_) {
      if (mounted && epoch == e && selection == n) {
        setState(() => error = 'A prévia não respondeu. Tente novamente.');
      }
    } finally {
      if (mounted && epoch == e && selection == n) {
        setState(() => opening = false);
      }
    }
  }

  Future<void> reopen(CreativeDraft d) async {
    section = d.brief.section;
    await open(d.product, draft: d);
  }

  Future<void> back() async {
    if (!await canLeave() || !mounted) return;
    ++selection;
    setState(() {
      if (stage == 'editor') {
        stage = 'products';
        preview = null;
      } else {
        stage = 'home';
      }
      dirty = false;
      opening = false;
      pending = null;
      error = null;
    });
  }

  Future<void> save(CreativeBrief b) async {
    final p = preview, brandId = brand?.id;
    if (p == null || brandId == null || saving) return;
    final payload = pending ?? creativeSavePayload(p, b, current: editDraft);
    setState(() {
      saving = true;
      error = null;
      pending = payload;
    });
    try {
      final d = await widget.api.save(widget.session, brandId, payload);
      if (!mounted || brand?.id != brandId) return;
      setState(() {
        pending = null;
        dirty = false;
        editDraft = d;
        preview = d;
        data = data!.withDraft(d);
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Rascunho privado salvo · 0 créditos utilizados'),
          ),
        );
      }
    } on ApiFailure catch (x) {
      if (mounted) {
        setState(() {
          error = x.message;
          if (x.status == 409 ||
              x.status == 400 ||
              x.status == 404 ||
              x.status == 403) {
            pending = null;
          }
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => error = 'Resposta não confirmada. Retome o mesmo salvamento.',
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Widget skeleton() => ListView(
    padding: const EdgeInsets.all(20),
    children: [
      for (final h in [112.0, 78.0, 160.0, 112.0])
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: panel(SizedBox(height: h)),
        ),
    ],
  );
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xfff3f6f2),
    body: SafeArea(
      child: Column(
        children: [
          Container(
            color: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                IconButton(
                  tooltip: stage == 'home' ? 'Voltar ao assistente' : 'Voltar',
                  onPressed: saving
                      ? null
                      : () =>
                            stage == 'home' ? navigate('/assistente') : back(),
                  icon: const Icon(Icons.arrow_back),
                ),
                const Icon(Icons.auto_awesome_outlined, color: forest),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Studio de Criativos',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        brand?.name ?? 'Organização',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11, color: muted),
                      ),
                    ],
                  ),
                ),
                if (widget.qa) const Chip(label: Text('QA')),
                IconButton(
                  tooltip: 'Trocar organização',
                  onPressed: brands.isEmpty || saving ? null : chooseBrand,
                  icon: const Icon(Icons.business_outlined),
                ),
                IconButton(
                  tooltip: 'Atualizar',
                  onPressed: loading || saving
                      ? null
                      : () async {
                          if (await canLeave()) await initialize();
                        },
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: DesktopMenuFrame(
              currentPath: '/criativos',
              access: access,
              enabled: !loading && !saving,
              onPath: navigate,
              child: loading
                  ? skeleton()
                  : data == null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(error ?? 'Criativos indisponíveis'),
                            const SizedBox(height: 12),
                            FilledButton(
                              onPressed: initialize,
                              child: const Text('Tentar novamente'),
                            ),
                          ],
                        ),
                      ),
                    )
                  : stage == 'editor' && preview != null
                  ? CreativeEditor(
                      key: ValueKey(
                        '${preview!.product.id}:${editDraft?.revision ?? 0}',
                      ),
                      snapshot: data!,
                      preview: preview!,
                      api: widget.api,
                      session: widget.session,
                      brand: brand!.id,
                      saved: editDraft != null,
                      busy: saving,
                      pending: pending != null,
                      error: error,
                      onChange: () => setState(() => dirty = true),
                      onSave: save,
                      onLab: editDraft == null
                          ? null
                          : () async {
                              if (await canLeave() && mounted) {
                                setState(() {
                                  dirty = false;
                                  stage = 'lab';
                                });
                              }
                            },
                    )
                  : stage == 'products'
                  ? products()
                  : stage == 'library'
                  ? library()
                  : stage == 'lab'
                  ? CreativeLabPage(
                      api: widget.api is CreativeLabBackend
                          ? widget.api as CreativeLabBackend
                          : null,
                      session: widget.session,
                      brand: brand!.id,
                      drafts: data!.drafts,
                      initialDraft: editDraft,
                    )
                  : home(),
            ),
          ),
        ],
      ),
    ),
  );
  Widget home() => LayoutBuilder(
    builder: (context, box) {
      final wide = box.maxWidth >= 920;
      final d = data!;
      final main = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          panel(
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'DO CATÁLOGO À CAMPANHA',
                        style: TextStyle(
                          color: Color(0xffb8d3b9),
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.2,
                        ),
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        'Sua próxima\npeça começa aqui.',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 28,
                          height: 1.05,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -1,
                        ),
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        'Escolha o objetivo, refine a composição e salve sua ideia.',
                        style: TextStyle(
                          color: Color(0xffdae7d8),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Container(
                  width: 70,
                  height: 80,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    color: const Color(0xff275743),
                  ),
                  child: const Icon(
                    Icons.auto_awesome,
                    color: Color(0xffe4c58d),
                    size: 36,
                  ),
                ),
              ],
            ),
            color: forest,
            padding: const EdgeInsets.all(22),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: OutlinedButton.icon(
              key: const Key('creative-lab-entry'),
              onPressed: () => setState(() {
                editDraft = null;
                stage = 'lab';
              }),
              icon: const Icon(Icons.auto_awesome_outlined),
              label: const Text('Central de geração'),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: OutlinedButton.icon(
              key: const Key('creative-advanced-native'),
              onPressed: () => Navigator.of(
                context,
              ).pushNamed('/criativos/avancado', arguments: widget.session),
              icon: const Icon(Icons.tune_outlined),
              label: const Text('Estúdio avançado'),
            ),
          ),
          if (!wide)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: OutlinedButton.icon(
                key: const Key('creative-library'),
                onPressed: () => setState(() => stage = 'library'),
                icon: const Icon(Icons.bookmarks_outlined),
                label: Text('Rascunhos (${d.drafts.length})'),
              ),
            ),
          const SizedBox(height: 22),
          const Text(
            'Qual é o objetivo?',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              letterSpacing: -.6,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Escolha um ponto de partida.',
            style: TextStyle(color: muted, fontSize: 12),
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (c, b) {
              final n = b.maxWidth >= 720 ? 3 : 2;
              final w = (b.maxWidth - 10 * (n - 1)) / n;
              return Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final x in sections.entries)
                    SizedBox(
                      width: w,
                      child: Material(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(15),
                        child: InkWell(
                          key: ValueKey('section-${x.key}'),
                          borderRadius: BorderRadius.circular(15),
                          onTap: () => selectSection(x.key),
                          child: Container(
                            height: 115,
                            padding: const EdgeInsets.all(13),
                            decoration: BoxDecoration(
                              border: Border.all(color: line),
                              borderRadius: BorderRadius.circular(15),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(x.value.$3, color: forest, size: 22),
                                    const Spacer(),
                                    const Icon(
                                      Icons.arrow_outward,
                                      color: muted,
                                      size: 15,
                                    ),
                                  ],
                                ),
                                const Spacer(),
                                Text(
                                  x.value.$1,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 14,
                                  ),
                                ),
                                Text(
                                  x.value.$2,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      );
      final side = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          panel(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                smallLabel('AMBIENTE DE EDIÇÃO'),
                const SizedBox(height: 12),
                const Row(
                  children: [
                    Icon(Icons.check_circle_outline, color: emerald),
                    SizedBox(width: 8),
                    Text(
                      'Prévia gratuita',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                const Text(
                  'Nenhuma geração ou publicação é iniciada pelo editor.',
                  style: TextStyle(fontSize: 12, color: muted),
                ),
                const Divider(height: 26),
                Text(
                  d.algorithm?['provider'] == 'atlas'
                      ? 'Atlas Cloud · Admin Global'
                      : 'Provedor definido no Admin Global',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 5),
                Text(
                  d.algorithm?['model']?.toString() ??
                      'Configuração ainda não verificada',
                  style: const TextStyle(fontSize: 12, color: muted),
                ),
                const SizedBox(height: 9),
                const Text(
                  'Geração IA: ainda indisponível neste piloto.',
                  style: TextStyle(fontSize: 11, color: muted),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          panel(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Meus rascunhos',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 16,
                        ),
                      ),
                    ),
                    Text(
                      '${d.drafts.length}',
                      style: const TextStyle(color: muted),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (d.drafts.isEmpty)
                  const Text(
                    'Os seus primeiros criativos salvos aparecerão aqui.',
                    style: TextStyle(color: muted, fontSize: 12),
                  ),
                for (final draft in d.drafts)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(
                      Icons.description_outlined,
                      color: forest,
                    ),
                    title: Text(
                      draft.brief.headline,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text('Versão ${draft.revision} · Privado'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => reopen(draft),
                  ),
              ],
            ),
          ),
        ],
      );
      return ListView(
        padding: EdgeInsets.all(box.maxWidth < 600 ? 14 : 24),
        children: [
          if (wide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 3, child: main),
                const SizedBox(width: 18),
                Expanded(flex: 2, child: side),
              ],
            )
          else ...[
            main,
            const SizedBox(height: 16),
            side,
          ],
        ],
      );
    },
  );
  Widget library() => ListView(
    padding: const EdgeInsets.all(18),
    children: [
      const Text(
        'Meus rascunhos',
        style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: 8),
      const Text('Privados, sem publicação.', style: TextStyle(color: muted)),
      const SizedBox(height: 16),
      if (data!.drafts.isEmpty) panel(const Text('Nenhum rascunho salvo.')),
      for (final d in data!.drafts)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: panel(
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.description_outlined, color: forest),
              title: Text(d.brief.headline),
              subtitle: Text('${d.product.name} · versão ${d.revision}'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => reopen(d),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          ),
        ),
    ],
  );
  Widget products() => LayoutBuilder(
    builder: (c, b) {
      final visible = data!.products
          .where((p) => p.name.toLowerCase().contains(query.toLowerCase()))
          .toList();
      return ListView(
        padding: EdgeInsets.all(b.maxWidth < 600 ? 14 : 24),
        children: [
          smallLabel('01 OBJETIVO  /  02 PRODUTO  /  03 EDITOR'),
          const SizedBox(height: 9),
          Text(
            sections[section]!.$1,
            style: const TextStyle(
              fontSize: 29,
              fontWeight: FontWeight.w800,
              letterSpacing: -1,
            ),
          ),
          const Text(
            'Escolha um produto ativo do seu catálogo.',
            style: TextStyle(color: muted),
          ),
          const SizedBox(height: 16),
          TextField(
            key: const Key('product-search'),
            onChanged: (v) => setState(() => query = v),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Buscar no catálogo',
            ),
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                error!,
                style: const TextStyle(color: Colors.redAccent),
              ),
            ),
          const SizedBox(height: 12),
          Text(
            '${visible.length} produtos',
            style: const TextStyle(fontSize: 12, color: muted),
          ),
          const SizedBox(height: 8),
          if (visible.isEmpty)
            panel(const Text('Nenhum produto ativo encontrado.')),
          for (final p in visible)
            Padding(
              padding: const EdgeInsets.only(bottom: 9),
              child: panel(
                ListTile(
                  key: ValueKey('product-${p.id}'),
                  contentPadding: EdgeInsets.zero,
                  leading: Container(
                    width: 49,
                    height: 49,
                    decoration: BoxDecoration(
                      color: sage,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: const Icon(
                      Icons.inventory_2_outlined,
                      color: forest,
                    ),
                  ),
                  title: Text(
                    p.name,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(money(p.promo ?? p.price)),
                  trailing: opening && selectedProduct == p.id
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.chevron_right),
                  onTap: () => open(p),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 13,
                  vertical: 4,
                ),
              ),
            ),
          if (data!.more)
            const Text(
              'Há mais produtos no catálogo. Esta etapa mostra os 80 mais recentes.',
              style: TextStyle(fontSize: 12, color: muted),
            ),
        ],
      );
    },
  );
}

class CreativeEditor extends StatefulWidget {
  const CreativeEditor({
    super.key,
    required this.snapshot,
    required this.api,
    required this.session,
    required this.brand,
    required this.preview,
    required this.saved,
    required this.busy,
    required this.pending,
    required this.error,
    required this.onChange,
    required this.onSave,
    this.onLab,
  });
  final CreativeSnapshot snapshot;
  final CreativeBackend api;
  final Session session;
  final String brand;
  final CreativePreview preview;
  final bool saved, busy, pending;
  final String? error;
  final VoidCallback onChange;
  final Future<void> Function(CreativeBrief) onSave;
  final VoidCallback? onLab;
  @override
  State<CreativeEditor> createState() => _CreativeEditorState();
}

class _CreativeEditorState extends State<CreativeEditor> {
  late TextEditingController headline, subheadline, cta;
  late List<String> formats;
  late String style, format;
  late int variations;
  late bool withoutText, showPrice;
  final form = GlobalKey<FormState>();
  late List<CreativeReferencePointer> refs;
  final images = <String, CreativeReferenceImage>{};
  final labels = <String, String>{};
  bool restoring = false, hideText = false;
  bool get missing => refs.any((r) => images[r.id]?.pointer.sha != r.sha);
  Future<void> restoreReferences() async {
    if (refs.isEmpty) return;
    setState(() => restoring = true);
    final original = [...refs];
    for (final r in original) {
      try {
        final pic = await widget.api.reference(
          widget.session,
          widget.brand,
          widget.preview.product,
          r.id,
        );
        if (!mounted) return;
        if (pic.pointer.sha == r.sha &&
            refs.any((x) => x.id == r.id && x.sha == r.sha)) {
          setState(() => images[r.id] = pic);
        }
      } catch (_) {}
    }
    if (mounted) setState(() => restoring = false);
  }

  Future<void> pickReference() async {
    if (locked || restoring || refs.length >= 3) return;
    final result = await showModalBottomSheet<ChosenReference>(
      context: context,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 720),
      builder: (c) => SizedBox(
        height: MediaQuery.sizeOf(c).height * .82,
        child: CreativeReferencePicker(
          api: widget.api,
          session: widget.session,
          brand: widget.brand,
          product: widget.preview.product,
          excluded: refs.map((x) => x.id).toSet(),
        ),
      ),
    );
    if (!mounted ||
        result == null ||
        locked ||
        refs.length >= 3 ||
        refs.any((x) => x.id == result.image.pointer.id)) {
      return;
    }
    changed(() {
      refs.add(result.image.pointer);
      images[result.image.pointer.id] = result.image;
      labels[result.image.pointer.id] = result.option.name;
    });
  }

  Widget referencePanel() => panel(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Referências visuais',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
              ),
            ),
            Text(
              '${refs.length}/3',
              style: const TextStyle(color: muted, fontSize: 12),
            ),
          ],
        ),
        const SizedBox(height: 6),
        const Text(
          'Capa do catálogo ou galeria privada. A primeira imagem aparece na prévia.',
          style: TextStyle(color: muted, fontSize: 12),
        ),
        const SizedBox(height: 10),
        if (restoring) const LinearProgressIndicator(),
        for (var i = 0; i < refs.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(9),
                  child: SizedBox(
                    width: 58,
                    height: 58,
                    child: images[refs[i].id] == null
                        ? Container(
                            color: sage,
                            child: const Icon(
                              Icons.image_not_supported_outlined,
                              color: muted,
                            ),
                          )
                        : Image.memory(
                            images[refs[i].id]!.bytes,
                            fit: BoxFit.cover,
                          ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        labels[refs[i].id] ??
                            (refs[i].id.startsWith('catalog:')
                                ? 'Capa do produto'
                                : 'Imagem da galeria'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                      Text(
                        images[refs[i].id] == null
                            ? (restoring
                                  ? 'Conferindo…'
                                  : 'Mudou ou indisponível')
                            : i == 0
                            ? 'Referência principal'
                            : 'Referência complementar',
                        style: TextStyle(
                          color: images[refs[i].id] == null && !restoring
                              ? Colors.redAccent
                              : muted,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
                if (i > 0)
                  IconButton(
                    tooltip: 'Tornar principal',
                    onPressed: locked || restoring
                        ? null
                        : () => changed(() {
                            final ref = refs.removeAt(i);
                            refs.insert(0, ref);
                          }),
                    icon: const Icon(Icons.vertical_align_top, size: 19),
                  ),
                IconButton(
                  tooltip: 'Remover referência',
                  onPressed: locked || restoring
                      ? null
                      : () => changed(() {
                          final ref = refs.removeAt(i);
                          images.remove(ref.id);
                          labels.remove(ref.id);
                        }),
                  icon: const Icon(Icons.close, size: 19),
                ),
              ],
            ),
          ),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            key: const Key('creative-reference-picker'),
            onPressed: locked || restoring || refs.length >= 3
                ? null
                : pickReference,
            icon: const Icon(Icons.add_photo_alternate_outlined),
            label: const Text('Adicionar referência'),
          ),
        ),
        if (!restoring && missing)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              'Remova ou selecione novamente a referência indisponível antes de salvar.',
              style: TextStyle(color: Colors.redAccent, fontSize: 12),
            ),
          ),
      ],
    ),
  );

  @override
  void initState() {
    super.initState();
    final b = widget.preview.brief;
    headline = TextEditingController(text: b.headline);
    subheadline = TextEditingController(text: b.subheadline);
    cta = TextEditingController(text: b.cta);
    formats = [...b.formats];
    format = formats.first;
    style = b.style;
    variations = b.variations;
    withoutText = b.withoutText;
    showPrice = b.showPrice;
    refs = [...b.references];
    if (refs.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) restoreReferences();
      });
    }
  }

  @override
  void dispose() {
    headline.dispose();
    subheadline.dispose();
    cta.dispose();
    super.dispose();
  }

  void changed(VoidCallback f) {
    setState(f);
    widget.onChange();
  }

  CreativeBrief get brief => CreativeBrief.from({
    'section': widget.preview.brief.section,
    'headline': headline.text,
    'subheadline': subheadline.text,
    'cta': cta.text,
    'formats': formats,
    'variations': variations,
    'with_without_text': withoutText,
    'style': style,
    'show_price': showPrice,
    if (refs.isNotEmpty) 'references': refs.map((v) => v.toJson()).toList(),
  });
  bool get locked => widget.busy || widget.pending;
  Widget input(
    String label,
    TextEditingController c,
    int max, {
    bool optional = false,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: TextFormField(
      controller: c,
      enabled: !locked,
      maxLength: max,
      decoration: InputDecoration(labelText: label, counterText: ''),
      validator: (v) =>
          !optional && (v ?? '').trim().isEmpty ? 'Campo obrigatório' : null,
      onChanged: (_) => changed(() {}),
    ),
  );
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (c, b) {
      final wide = b.maxWidth >= 760, p = widget.preview.product;
      final preview = panel(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Prévia da composição',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                ),
                const Icon(Icons.visibility_outlined, color: forest),
              ],
            ),
            const SizedBox(height: 5),
            Text(
              refs.isEmpty
                  ? 'Layout editorial · sem imagem gerada'
                  : 'Composição com referência · sem IA',
              style: TextStyle(fontSize: 12, color: muted),
            ),
            const SizedBox(height: 13),
            Wrap(
              spacing: 6,
              children: [
                for (final f in formats)
                  ChoiceChip(
                    label: Text(f),
                    selected: format == f,
                    onSelected: (_) => setState(() => format = f),
                  ),
              ],
            ),
            if (withoutText)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text("Versão sem texto"),
                value: hideText,
                onChanged: (v) => setState(() => hideText = v),
              ),
            const SizedBox(height: 12),
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: 380,
                  maxHeight: 480,
                ),
                child: AspectRatio(
                  aspectRatio: switch (format) {
                    '9:16' => 9 / 16,
                    '4:5' => 4 / 5,
                    '16:9' => 16 / 9,
                    _ => 1,
                  },
                  child: CreativeArt(
                    name: widget.snapshot.name,
                    product: p,
                    brief: brief,
                    primary: fromHex(widget.snapshot.primary, forest),
                    secondary: fromHex(widget.snapshot.secondary, gold),
                    photo: refs.isEmpty ? null : images[refs.first.id]?.bytes,
                    hideText: withoutText && hideText,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Prévia de composição; nenhuma foto foi gerada.',
              style: TextStyle(fontSize: 11, color: muted),
            ),
          ],
        ),
      );
      final settings = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          panel(
            Row(
              children: [
                const Icon(Icons.inventory_2_outlined, color: forest, size: 25),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      smallLabel('PRODUTO CONFIRMADO'),
                      Text(
                        p.name,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        money(p.promo ?? p.price),
                        style: const TextStyle(color: muted, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (widget.onLab != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: OutlinedButton.icon(
                key: const Key('creative-saved-to-lab'),
                onPressed: locked ? null : widget.onLab,
                icon: const Icon(Icons.auto_awesome_outlined),
                label: const Text('Planejar lote da versão salva'),
              ),
            ),
          referencePanel(),
          const SizedBox(height: 12),
          panel(
            Form(
              key: form,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Texto e identidade',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 12),
                  input('Título', headline, 90),
                  input('Subtítulo', subheadline, 160, optional: true),
                  input('Chamada para ação', cta, 40),
                  const SizedBox(height: 3),
                  smallLabel('ESTILO'),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      for (final s in {
                        'editorial': 'Editorial',
                        'bold': 'Impacto',
                        'minimal': 'Minimalista',
                        'warm': 'Acolhedor',
                      }.entries)
                        ChoiceChip(
                          label: Text(s.value),
                          selected: style == s.key,
                          onSelected: locked
                              ? null
                              : (_) => changed(() => style = s.key),
                        ),
                    ],
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Mostrar preço registrado'),
                    value: showPrice,
                    onChanged: locked || p.price == null
                        ? null
                        : (v) => changed(() => showPrice = v),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          panel(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Formatos e variações',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final f in ['1:1', '4:5', '9:16', '16:9'])
                      FilterChip(
                        label: Text(f),
                        selected: formats.contains(f),
                        onSelected: locked
                            ? null
                            : (v) => changed(() {
                                if (v) {
                                  formats.add(f);
                                } else if (formats.length > 1) {
                                  formats.remove(f);
                                  if (format == f) format = formats.first;
                                }
                              }),
                      ),
                  ],
                ),
                const SizedBox(height: 9),
                Row(
                  children: [
                    const Expanded(child: Text('Variações por formato')),
                    IconButton(
                      tooltip: 'Menos variações',
                      onPressed: locked || variations <= 1
                          ? null
                          : () => changed(() => variations--),
                      icon: const Icon(Icons.remove_circle_outline),
                    ),
                    Text(
                      '$variations',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    IconButton(
                      tooltip: 'Mais variações',
                      onPressed: locked || variations >= 4
                          ? null
                          : () => changed(() => variations++),
                      icon: const Icon(Icons.add_circle_outline),
                    ),
                  ],
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Com e sem texto'),
                  value: withoutText,
                  onChanged: locked
                      ? null
                      : (v) => changed(() => withoutText = v),
                ),
              ],
            ),
          ),
        ],
      );
      final button = FilledButton.icon(
        key: const Key('save-creative'),
        onPressed: widget.busy || (!widget.pending && (restoring || missing))
            ? null
            : () {
                if (widget.pending ||
                    (headline.text.trim().isNotEmpty &&
                        cta.text.trim().isNotEmpty)) {
                  widget.onSave(brief);
                } else {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Preencha título e chamada para ação.'),
                    ),
                  );
                }
              },
        icon: Icon(
          widget.saved ? Icons.check_circle_outline : Icons.bookmark_outline,
        ),
        label: Text(
          widget.busy
              ? 'Salvando…'
              : widget.pending
              ? 'Recuperar salvamento'
              : widget.saved
              ? 'Salvar nova versão'
              : 'Salvar rascunho',
        ),
      );
      final heading = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          smallLabel('03 / EDITOR PRIVADO'),
          const SizedBox(height: 5),
          Row(
            children: [
              Expanded(
                child: Text(
                  sections[widget.preview.brief.section]!.$1,
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -1,
                  ),
                ),
              ),
              const Chip(label: Text('0 créditos')),
            ],
          ),
          const SizedBox(height: 12),
        ],
      );
      const note = Text(
        'Salvar não aciona IA nem publicação. A geração depende de homologação de custo e segurança.',
        style: TextStyle(fontSize: 12, color: muted),
      );
      return Column(
        children: [
          if (wide)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
              child: heading,
            ),
          Expanded(
            child: wide
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: ListView(
                          key: const Key('creative-settings-scroll'),
                          padding: const EdgeInsets.fromLTRB(24, 0, 8, 18),
                          children: [
                            settings,
                            const SizedBox(height: 10),
                            note,
                          ],
                        ),
                      ),
                      Expanded(
                        child: ListView(
                          key: const Key('creative-preview-scroll'),
                          padding: const EdgeInsets.fromLTRB(8, 0, 24, 18),
                          children: [preview],
                        ),
                      ),
                    ],
                  )
                : ListView(
                    key: const Key('creative-mobile-scroll'),
                    padding: const EdgeInsets.all(14),
                    children: [
                      heading,
                      preview,
                      const SizedBox(height: 12),
                      settings,
                      const SizedBox(height: 10),
                      note,
                    ],
                  ),
          ),
          Container(
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(top: BorderSide(color: line)),
            ),
            padding: EdgeInsets.symmetric(
              horizontal: b.maxWidth < 600 ? 14 : 24,
              vertical: 10,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      widget.error!,
                      style: const TextStyle(
                        color: Colors.redAccent,
                        fontSize: 12,
                      ),
                    ),
                  ),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${brief.outputs} peças planejadas',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const Text(
                            '0 créditos usados',
                            style: TextStyle(fontSize: 11, color: emerald),
                          ),
                        ],
                      ),
                    ),
                    Flexible(flex: b.maxWidth < 600 ? 2 : 1, child: button),
                  ],
                ),
              ],
            ),
          ),
        ],
      );
    },
  );
}

class CreativeArt extends StatelessWidget {
  const CreativeArt({
    super.key,
    required this.name,
    required this.product,
    required this.brief,
    required this.primary,
    required this.secondary,
    this.photo,
    this.hideText = false,
  });
  final String name;
  final CreativeProduct product;
  final CreativeBrief brief;
  final Color primary, secondary;
  final Uint8List? photo;
  final bool hideText;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (c, b) {
      final unit = b.maxWidth < b.maxHeight ? b.maxWidth : b.maxHeight;
      final bg = brief.style == 'minimal'
          ? const Color(0xfff0eae0)
          : brief.style == 'warm'
          ? const Color(0xff7d4f3c)
          : brief.style == 'bold'
          ? const Color(0xff171e36)
          : primary;
      final fg = ThemeData.estimateBrightnessForColor(bg) == Brightness.dark
          ? Colors.white
          : ink;
      if (photo != null || hideText) {
        final img = photo == null
            ? const SizedBox.expand()
            : ClipRRect(
                borderRadius: BorderRadius.circular(unit * .035),
                child: Image.memory(
                  photo!,
                  fit: BoxFit.contain,
                  width: double.infinity,
                  height: double.infinity,
                  gaplessPlayback: false,
                ),
              );
        if (hideText) {
          return ClipRRect(
            borderRadius: BorderRadius.circular(13),
            child: Container(
              color: bg,
              padding: EdgeInsets.all(unit * .04),
              child: img,
            ),
          );
        }
        final content = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              name.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: fg,
                fontSize: unit * .031,
                letterSpacing: 1.2,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Flexible(
              flex: 2,
              child: Text(
                brief.headline,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: fg,
                  fontSize: unit * .075,
                  fontWeight: FontWeight.w800,
                  height: 1.06,
                ),
              ),
            ),
            if (brief.subheadline.isNotEmpty)
              Flexible(
                child: Text(
                  brief.subheadline,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: fg.withAlpha(220),
                    fontSize: unit * .036,
                    height: 1.2,
                  ),
                ),
              ),
            if (brief.showPrice && product.price != null)
              Text(
                money(product.promo ?? product.price),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: fg,
                  fontSize: unit * .05,
                  fontWeight: FontWeight.w800,
                ),
              ),
            const SizedBox(height: 4),
            Container(
              padding: EdgeInsets.symmetric(
                horizontal: unit * .033,
                vertical: unit * .017,
              ),
              decoration: BoxDecoration(
                color: secondary,
                borderRadius: BorderRadius.circular(80),
              ),
              child: Text(
                brief.cta,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color:
                      ThemeData.estimateBrightnessForColor(secondary) ==
                          Brightness.dark
                      ? Colors.white
                      : ink,
                  fontWeight: FontWeight.w700,
                  fontSize: unit * .032,
                ),
              ),
            ),
          ],
        );
        return ClipRRect(
          borderRadius: BorderRadius.circular(13),
          child: Container(
            color: bg,
            padding: EdgeInsets.all(unit * .045),
            child: b.maxWidth / b.maxHeight > 1.3
                ? Row(
                    children: [
                      Expanded(child: content),
                      SizedBox(width: unit * .04),
                      Expanded(child: img),
                    ],
                  )
                : Column(
                    children: [
                      Expanded(flex: 5, child: img),
                      SizedBox(height: unit * .03),
                      Expanded(flex: 4, child: content),
                    ],
                  ),
          ),
        );
      }
      return ClipRRect(
        borderRadius: BorderRadius.circular(13),
        child: Container(
          color: bg,
          child: Stack(
            children: [
              Positioned(
                right: -b.maxWidth * .17,
                top: -b.maxWidth * .12,
                child: Container(
                  width: b.maxWidth * .64,
                  height: b.maxWidth * .64,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: secondary.withAlpha(110),
                      width: 1,
                    ),
                  ),
                ),
              ),
              Positioned(
                right: -b.maxWidth * .25,
                bottom: -b.maxWidth * .3,
                child: Container(
                  width: b.maxWidth * .85,
                  height: b.maxWidth * .85,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: secondary.withAlpha(35),
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.all(unit * .075),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: fg,
                        fontSize: unit * .035,
                        letterSpacing: 1.7,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      brief.headline.isEmpty
                          ? 'Título da peça'
                          : brief.headline,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: fg,
                        fontWeight: FontWeight.w800,
                        fontSize: unit * .097,
                        height: 1.05,
                        letterSpacing: -1.1,
                      ),
                    ),
                    if (brief.subheadline.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 7),
                        child: Text(
                          brief.subheadline,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: fg.withAlpha(220),
                            fontSize: unit * .044,
                            height: 1.2,
                          ),
                        ),
                      ),
                    if (brief.showPrice && product.price != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 9),
                        child: Text(
                          money(product.promo ?? product.price),
                          style: TextStyle(
                            color: fg,
                            fontWeight: FontWeight.w800,
                            fontSize: unit * .063,
                          ),
                        ),
                      ),
                    const Spacer(),
                    Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: unit * .042,
                        vertical: unit * .025,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(100),
                        color: secondary,
                      ),
                      child: Text(
                        brief.cta,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color:
                              ThemeData.estimateBrightnessForColor(secondary) ==
                                  Brightness.dark
                              ? Colors.white
                              : ink,
                          fontWeight: FontWeight.w700,
                          fontSize: unit * .037,
                        ),
                      ),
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
}
