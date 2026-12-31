import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../backend.dart';
import '../design.dart';
import '../workspace/api.dart';
import '../workspace/desktop_navigation.dart';
import 'api.dart';
import 'controller.dart';

const _paper = Color(0xfff2f5f1),
    _line = Color(0xffe1e8e0),
    _accent = Color(0xff166046),
    _mint = Color(0xffe2f1e6);

class GalleryPage extends StatefulWidget {
  const GalleryPage({
    super.key,
    required this.session,
    required this.workspace,
    required this.api,
    required this.onLogout,
    this.marker = const SecureGalleryMarker(),
    this.picker = const PlatformGalleryPicker(),
  });
  final Session session;
  final WorkspaceBackend workspace;
  final GalleryBackend api;
  final GalleryMarker marker;
  final GalleryPicker picker;
  final Future<void> Function() onLogout;
  @override
  State<GalleryPage> createState() => _GalleryPageState();
}

class _GalleryPageState extends State<GalleryPage> {
  late final c = GalleryController(
    widget.session,
    widget.workspace,
    widget.api,
    widget.marker,
  )..initialize();
  final search = TextEditingController();
  Timer? debounce;
  String? selected;
  @override
  void dispose() {
    debounce?.cancel();
    search.dispose();
    c.dispose();
    super.dispose();
  }

  void snack(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  bool leave() {
    if (c.blocked) {
      snack('Confira ou encerre a operação pendente primeiro.');
      return false;
    }
    return true;
  }

  Future<void> go(String path) async {
    if (path == '/galeria' || !leave()) return;
    await openDesktopDestination(
      context,
      path: path,
      currentPath: '/galeria',
      session: widget.session,
      access: c.access,
      enabled: c.ready,
    );
  }

  Future<void> chooseBrand() async {
    if (!leave()) return;
    final b = await showModalBottomSheet<BrandChoice>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Marca da galeria')),
            for (final b in c.choices)
              ListTile(
                title: Text(b.name),
                leading: const Icon(Icons.business_outlined),
                enabled: b.available,
                onTap: b.available ? () => Navigator.pop(ctx, b) : null,
                trailing: b.id == c.brand?.id
                    ? const Icon(Icons.check, color: _accent)
                    : null,
              ),
          ],
        ),
      ),
    );
    if (b != null && b.id != c.brand?.id && mounted) {
      setState(() => selected = null);
      search.clear();
      await c.initialize(b);
    }
  }

  Future<bool> confirm(String title, String text, String action) async =>
      await showDialog<bool>(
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
              child: Text(action),
            ),
          ],
        ),
      ) ==
      true;
  Future<void> upload() async {
    if (!c.writable) return;
    GalleryPicked? file;
    try {
      file = await widget.picker.choose();
    } catch (e) {
      snack(e is ApiFailure ? e.message : 'Não foi possível abrir o arquivo.');
      return;
    }
    if (file == null || !mounted || !c.writable) return;
    final edit = await showDialog<_GalleryEdit>(
      context: context,
      builder: (ctx) => _EditDialog(
        folders: c.snapshot!.folders,
        initialFolder: c.folder == 'all' ? 'uploads' : c.folder,
        file: file,
      ),
    );
    if (edit == null || !mounted || !c.writable) return;
    if (await confirm(
          'Salvar imagem privada?',
          'A imagem será normalizada, sem metadados do arquivo, e ficará disponível apenas nesta biblioteca da marca. Não será publicada em campanhas, catálogo ou redes sociais.',
          'Confirmar upload',
        ) &&
        mounted) {
      await c.upload(file, edit.name, edit.folder, edit.tags);
    }
  }

  Future<void> editItem(GalleryItem item) async {
    if (!c.writable || !item.editable) return;
    final edit = await showDialog<_GalleryEdit>(
      context: context,
      builder: (ctx) => _EditDialog(
        folders: c.snapshot!.folders,
        initialFolder: item.folder,
        item: item,
      ),
    );
    if (edit == null || !mounted || !c.writable) return;
    if (await confirm(
          'Salvar organização?',
          'O nome, as tags e a pasta serão atualizados apenas neste arquivo privado.',
          'Confirmar alteração',
        ) &&
        mounted) {
      await c.edit(item, edit.name, edit.folder, edit.tags, item.archived);
      if (mounted) setState(() => selected = null);
    }
  }

  Future<void> archive(GalleryItem item) async {
    if (!c.writable || !item.editable) return;
    if (await confirm(
          item.archived ? 'Restaurar imagem?' : 'Arquivar imagem?',
          item.archived
              ? 'A imagem volta à biblioteca ativa.'
              : 'A imagem sairá da galeria ativa, mas poderá ser restaurada. O arquivo não será excluído.',
          'Confirmar',
        ) &&
        mounted) {
      await c.edit(item, item.name, item.folder, item.tags, !item.archived);
      if (mounted) setState(() => selected = null);
    }
  }

  Future<void> retire() async {
    if (await confirm(
          'Encerrar tentativa?',
          'Se ainda não foi gravada, a operação será encerrada no servidor. Se já ocorreu, o recibo será confirmado.',
          'Encerrar tentativa',
        ) &&
        mounted) {
      await c.check(retire: true);
    }
  }

  Widget chip(String text, bool active, VoidCallback onTap) => ChoiceChip(
    label: Text(text),
    selected: active,
    onSelected: c.writing ? null : (_) => onTap(),
    showCheckmark: false,
    labelStyle: TextStyle(
      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
      fontSize: 12,
    ),
    selectedColor: _mint,
  );
  Widget status(String text, {IconData icon = Icons.info_outline}) => Container(
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: _line),
    ),
    child: Row(
      children: [
        Icon(icon, color: _accent, size: 18),
        const SizedBox(width: 8),
        Expanded(
          child: Text(text, style: const TextStyle(fontSize: 12, height: 1.4)),
        ),
      ],
    ),
  );
  Widget top(bool compact) => Container(
    color: Colors.white,
    padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 18, vertical: 10),
    child: Row(
      children: [
        IconButton(
          tooltip: 'Voltar ao assistente',
          onPressed: () => go('/assistente'),
          icon: const Icon(Icons.arrow_back),
        ),
        const Icon(Icons.photo_library_outlined, color: _accent, size: 25),
        const SizedBox(width: 8),
        const Expanded(
          child: Text(
            'Galeria',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
          ),
        ),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: compact ? 158 : 270),
          child: TextButton.icon(
            onPressed: chooseBrand,
            icon: const Icon(Icons.business_outlined, size: 17),
            label: Text(
              c.brand?.name ?? 'Organização',
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
            ),
          ),
        ),
        if (!compact)
          IconButton(
            tooltip: 'Sair',
            onPressed: () async {
              if (leave()) await widget.onLogout();
            },
            icon: const Icon(Icons.logout),
          ),
      ],
    ),
  );
  Widget filters(bool compact) => Container(
    color: Colors.white,
    padding: const EdgeInsets.all(12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: search,
                enabled: !c.writing,
                maxLength: 120,
                onChanged: (v) {
                  debounce?.cancel();
                  debounce = Timer(const Duration(milliseconds: 320), () {
                    if (mounted) {
                      setState(() => selected = null);
                      c.filters(search: v);
                    }
                  });
                },
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Buscar imagens, vídeos ou tags',
                  counterText: '',
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: c.writable ? upload : null,
              icon: const Icon(Icons.add_photo_alternate_outlined, size: 19),
              label: Text(compact ? 'Upload' : 'Adicionar imagem'),
            ),
          ],
        ),
        const SizedBox(height: 9),
        SizedBox(
          height: 36,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                chip('Tudo', c.kind == 'all', () => c.filters(kind: 'all')),
                const SizedBox(width: 5),
                chip(
                  'Imagens',
                  c.kind == 'image',
                  () => c.filters(kind: 'image'),
                ),
                const SizedBox(width: 5),
                chip(
                  'Vídeos',
                  c.kind == 'video',
                  () => c.filters(kind: 'video'),
                ),
                const SizedBox(width: 10),
                chip(
                  'Arquivados',
                  c.archived,
                  () => c.filters(archived: !c.archived),
                ),
                const SizedBox(width: 6),
                PopupMenuButton<String>(
                  tooltip: 'Filtrar origem',
                  initialValue: c.source,
                  onSelected: (v) => c.filters(source: v),
                  itemBuilder: (ctx) => [
                    const PopupMenuItem(
                      value: 'all',
                      child: Text('Todas as origens'),
                    ),
                    for (final e in gallerySources.entries)
                      PopupMenuItem(value: e.key, child: Text(e.value)),
                  ],
                  child: Chip(
                    avatar: const Icon(Icons.filter_list, size: 16),
                    label: Text(
                      c.source == 'all' ? 'Origem' : gallerySources[c.source]!,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ),
                if (c.snapshot?.tags.isNotEmpty == true) ...[
                  const SizedBox(width: 6),
                  PopupMenuButton<String>(
                    tooltip: 'Filtrar tag',
                    initialValue: c.tag,
                    onSelected: (v) => c.filters(tag: v),
                    itemBuilder: (ctx) => [
                      const PopupMenuItem(
                        value: '',
                        child: Text('Todas as tags'),
                      ),
                      for (final t in c.snapshot!.tags)
                        PopupMenuItem(value: t, child: Text(t)),
                    ],
                    child: Chip(
                      avatar: const Icon(Icons.sell_outlined, size: 16),
                      label: Text(
                        c.tag.isEmpty ? 'Tags' : c.tag,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    ),
  );
  Widget folderBar() => Container(
    color: Colors.white,
    padding: const EdgeInsets.fromLTRB(12, 0, 12, 9),
    height: 45,
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final f in c.snapshot?.folders ?? <GalleryFolder>[])
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: chip('${f.name} · ${f.count}', c.folder == f.slug, () {
                setState(() => selected = null);
                c.filters(folder: f.slug);
              }),
            ),
        ],
      ),
    ),
  );
  Widget folders() => Container(
    width: 205,
    color: Colors.white,
    padding: const EdgeInsets.fromLTRB(14, 20, 10, 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'BIBLIOTECA',
          style: TextStyle(
            fontSize: 11,
            color: muted,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.2,
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: ListView(
            children: [
              for (final f in c.snapshot?.folders ?? <GalleryFolder>[])
                Padding(
                  padding: const EdgeInsets.only(bottom: 5),
                  child: ListTile(
                    visualDensity: VisualDensity.compact,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 9),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(11),
                    ),
                    selectedTileColor: _mint,
                    selected: c.folder == f.slug,
                    selectedColor: _accent,
                    leading: Icon(
                      f.slug == 'all' ? Icons.grid_view : Icons.folder_outlined,
                      size: 19,
                    ),
                    title: Text(
                      f.name,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Text(
                      '${f.count}',
                      style: const TextStyle(fontSize: 11),
                    ),
                    onTap: () {
                      setState(() => selected = null);
                      c.filters(folder: f.slug);
                    },
                  ),
                ),
            ],
          ),
        ),
        const Divider(),
        const Text(
          'Acervo por marca',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: _accent,
          ),
        ),
        const SizedBox(height: 5),
        const Text(
          'Arquivos privados não são publicados automaticamente.',
          style: TextStyle(fontSize: 11, color: muted, height: 1.4),
        ),
      ],
    ),
  );
  Widget pending() => Container(
    margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: _mint,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Operação pendente',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        const Text(
          'Confira o recibo antes de adicionar ou editar novamente.',
          style: TextStyle(fontSize: 12),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            FilledButton(
              onPressed: c.writing ? null : () => c.check(),
              child: const Text('Verificar recibo'),
            ),
            OutlinedButton(
              onPressed: c.writing ? null : retire,
              child: const Text('Encerrar tentativa'),
            ),
          ],
        ),
      ],
    ),
  );
  Widget alerts() => Column(
    children: [
      if (c.pending != null) pending(),
      if (c.error != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 7, 12, 0),
          child: status(c.error!, icon: Icons.error_outline),
        ),
      if (c.info != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 7, 12, 0),
          child: status(c.info!, icon: Icons.verified_outlined),
        ),
      if (c.snapshot?.sources.values.any((v) => v == 'unavailable') == true ||
          c.snapshot?.limited == true)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 7, 12, 0),
          child: status(
            c.snapshot?.limited == true
                ? 'Acervo parcial: limite de leitura atingido.'
                : 'Algumas origens indisponíveis; resultados podem estar incompletos.',
          ),
        ),
      if (c.snapshot?.enabled == false)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 7, 12, 0),
          child: status(
            'Consulta disponível. Upload privado ainda não habilitado.',
          ),
        ),
      if (!c.markerReady && c.snapshot?.enabled == true)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 7, 12, 0),
          child: status(
            'Recuperação local indisponível. Alterações bloqueadas.',
          ),
        ),
    ],
  );
  Widget thumbnail(GalleryItem i) => i.preview
      ? FutureBuilder<Uint8List>(
          future: c.preview(i),
          builder: (ctx, s) => s.hasData
              ? Image.memory(
                  s.data!,
                  fit: BoxFit.cover,
                  width: double.infinity,
                  height: double.infinity,
                  gaplessPlayback: false,
                  errorBuilder: (ctx, e, st) => placeholder(i),
                )
              : s.connectionState == ConnectionState.waiting
              ? const ColoredBox(
                  color: _mint,
                  child: Center(
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                )
              : placeholder(i),
        )
      : placeholder(i);
  Widget placeholder(GalleryItem i) => Container(
    color: i.source == 'creative'
        ? const Color(0xffe9e5f3)
        : i.source == 'catalog'
        ? const Color(0xfff1e9df)
        : _mint,
    alignment: Alignment.center,
    child: Icon(
      i.kind == 'video'
          ? Icons.play_circle_outline
          : i.source == 'catalog'
          ? Icons.storefront_outlined
          : i.source == 'creative'
          ? Icons.auto_awesome_outlined
          : Icons.image_outlined,
      size: 36,
      color: _accent,
    ),
  );
  Widget card(GalleryItem i, bool wide) => Material(
    color: Colors.white,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(15),
      side: BorderSide(
        color: selected == i.id ? _accent : _line,
        width: selected == i.id ? 1.4 : 1,
      ),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: () async {
        if (wide) {
          setState(() => selected = i.id);
        } else {
          await showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            showDragHandle: true,
            useSafeArea: true,
            builder: (ctx) => FractionallySizedBox(
              heightFactor: .9,
              child: _GalleryDetail(
                key: ValueKey(i.id),
                item: i,
                onClose: () => Navigator.pop(ctx),
                preview: () => c.preview(i, full: true),
                folder:
                    c.snapshot?.folders
                        .where((f) => f.slug == i.folder)
                        .firstOrNull
                        ?.name ??
                    i.folder,
                enabled: c.writable,
                onEdit: () {
                  Navigator.pop(ctx);
                  editItem(i);
                },
                onArchive: () {
                  Navigator.pop(ctx);
                  archive(i);
                },
              ),
            ),
          );
        }
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                thumbnail(i),
                Positioned(
                  left: 7,
                  top: 7,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: .92),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          i.kind == 'video'
                              ? Icons.videocam_outlined
                              : Icons.image_outlined,
                          size: 12,
                          color: _accent,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          i.kind == 'video' ? 'Vídeo' : 'Imagem',
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  i.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  gallerySources[i.source]!,
                  style: const TextStyle(fontSize: 10, color: muted),
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                ),
                if (i.tags.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Text(
                    i.tags.take(2).join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 10, color: _accent),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    ),
  );
  Widget grid(bool wide) => LayoutBuilder(
    builder: (ctx, b) {
      final count = b.maxWidth < 520
          ? 2
          : b.maxWidth < 850
          ? 3
          : 4;
      if (c.loading && c.items.isEmpty) {
        return GridView.builder(
          padding: const EdgeInsets.all(12),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: count,
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
            mainAxisExtent: 185,
          ),
          itemCount: count * 3,
          itemBuilder: (_, __) => Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(15),
            ),
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      color: _line,
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Container(height: 12, color: _line),
              ],
            ),
          ),
        );
      }
      if (c.items.isEmpty) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.photo_library_outlined,
                  size: 60,
                  color: muted,
                ),
                const SizedBox(height: 16),
                Text(
                  c.error != null
                      ? 'Galeria não confirmada'
                      : 'Nenhum arquivo neste filtro',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 18,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 6),
                const Text(
                  'Altere os filtros ou adicione uma imagem privada.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: muted),
                ),
                const SizedBox(height: 15),
                OutlinedButton(
                  onPressed: c.loading ? null : () => c.load(),
                  child: const Text('Atualizar'),
                ),
              ],
            ),
          ),
        );
      }
      return CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            sliver: SliverGrid(
              delegate: SliverChildBuilderDelegate(
                (_, i) => card(c.items[i], wide),
                childCount: c.items.length,
              ),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: count,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
                mainAxisExtent: b.maxWidth < 520 ? 186 : 205,
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Center(
                child: c.snapshot?.more == true
                    ? OutlinedButton(
                        onPressed: c.loading
                            ? null
                            : () => c.load(append: true),
                        child: const Text('Carregar mais'),
                      )
                    : Text(
                        '${c.items.length} itens nesta seleção',
                        style: const TextStyle(color: muted, fontSize: 12),
                      ),
              ),
            ),
          ),
        ],
      );
    },
  );
  Widget library(double width, double height) {
    final wide = width >= 1100,
        compact = width < 650,
        item = c.items.where((x) => x.id == selected).firstOrNull;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (wide) folders(),
        Expanded(
          child: Column(
            children: [
              filters(compact),
              if (!wide) folderBar(),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: height < 480 ? 100 : 210,
                ),
                child: SingleChildScrollView(child: alerts()),
              ),
              if (c.writing) const LinearProgressIndicator(),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        c.snapshot?.folders
                                .where((f) => f.slug == c.folder)
                                .firstOrNull
                                ?.name ??
                            'Acervo',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 19,
                        ),
                      ),
                    ),
                    Text(
                      c.snapshot == null
                          ? ''
                          : c.snapshot!.limited
                          ? '${c.snapshot!.matched}+ consultados'
                          : '${c.snapshot!.matched} itens',
                      style: const TextStyle(fontSize: 12, color: muted),
                    ),
                    IconButton(
                      tooltip: 'Atualizar galeria',
                      onPressed: c.loading || c.writing ? null : () => c.load(),
                      icon: const Icon(Icons.refresh, size: 20),
                    ),
                  ],
                ),
              ),
              Expanded(child: grid(wide)),
            ],
          ),
        ),
        if (wide)
          Container(
            width: 300,
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(left: BorderSide(color: _line)),
            ),
            child: item == null
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(25),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.photo_outlined, color: muted, size: 50),
                          SizedBox(height: 12),
                          Text(
                            'Selecione uma mídia',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                          SizedBox(height: 6),
                          Text(
                            'Veja detalhes, origem e organização.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: muted, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  )
                : _GalleryDetail(
                    key: ValueKey('${item.id}:${item.revision}'),
                    item: item,
                    preview: () => c.preview(item, full: true),
                    folder:
                        c.snapshot?.folders
                            .where((f) => f.slug == item.folder)
                            .firstOrNull
                            ?.name ??
                        item.folder,
                    enabled: c.writable,
                    onEdit: () => editItem(item),
                    onArchive: () => archive(item),
                  ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (ctx, _) {
      final compact = MediaQuery.sizeOf(context).width < 720;
      return PopScope(
        canPop: !c.blocked,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) leave();
        },
        child: Scaffold(
          backgroundColor: _paper,
          body: SafeArea(
            child: Column(
              children: [
                top(compact),
                const Divider(height: 1),
                Expanded(
                  child: DesktopMenuFrame(
                    currentPath: '/galeria',
                    access: c.access,
                    enabled: !c.writing,
                    onPath: go,
                    child: c.initial
                        ? const Center(child: CircularProgressIndicator())
                        : !c.ready
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(20),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.photo_library_outlined,
                                    size: 48,
                                    color: muted,
                                  ),
                                  const SizedBox(height: 14),
                                  Text(
                                    c.error ??
                                        'Galeria indisponível para esta marca.',
                                    textAlign: TextAlign.center,
                                  ),
                                  const SizedBox(height: 12),
                                  FilledButton(
                                    onPressed: c.expired
                                        ? widget.onLogout
                                        : () => c.initialize(),
                                    child: Text(
                                      c.expired
                                          ? 'Entrar novamente'
                                          : 'Tentar novamente',
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : LayoutBuilder(
                            builder: (_, b) => library(b.maxWidth, b.maxHeight),
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _GalleryDetail extends StatefulWidget {
  const _GalleryDetail({
    super.key,
    required this.item,
    required this.preview,
    required this.folder,
    required this.enabled,
    required this.onEdit,
    required this.onArchive,
    this.onClose,
  });
  final GalleryItem item;
  final Future<Uint8List> Function() preview;
  final String folder;
  final bool enabled;
  final VoidCallback onEdit, onArchive;
  final VoidCallback? onClose;
  @override
  State<_GalleryDetail> createState() => _GalleryDetailState();
}

class _GalleryDetailState extends State<_GalleryDetail> {
  late final Future<Uint8List>? image = widget.item.preview
      ? widget.preview()
      : null;
  @override
  Widget build(BuildContext context) {
    final i = widget.item;
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'DETALHES',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: muted,
                        letterSpacing: 1,
                      ),
                    ),
                  ),
                  if (widget.onClose != null)
                    IconButton(
                      tooltip: 'Fechar detalhes',
                      onPressed: widget.onClose,
                      icon: const Icon(Icons.close, size: 20),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: AspectRatio(
                  aspectRatio: 1.2,
                  child: ColoredBox(
                    color: _mint,
                    child: image == null
                        ? Center(
                            child: Icon(
                              i.kind == 'video'
                                  ? Icons.videocam_outlined
                                  : Icons.photo_outlined,
                              size: 48,
                              color: _accent,
                            ),
                          )
                        : FutureBuilder<Uint8List>(
                            future: image,
                            builder: (ctx, s) => s.hasData
                                ? Image.memory(
                                    s.data!,
                                    fit: BoxFit.contain,
                                    errorBuilder: (_, __, ___) => const Center(
                                      child: Text('Prévia indisponível'),
                                    ),
                                  )
                                : s.connectionState == ConnectionState.waiting
                                ? const Center(
                                    child: CircularProgressIndicator(),
                                  )
                                : const Center(
                                    child: Text('Prévia indisponível'),
                                  ),
                          ),
                  ),
                ),
              ),
              const SizedBox(height: 15),
              Text(
                i.name,
                style: const TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                gallerySources[i.source]!,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  color: _accent,
                ),
              ),
              const SizedBox(height: 12),
              const Divider(),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.folder_outlined),
                title: const Text('Pasta'),
                subtitle: Text(widget.folder),
              ),
              if (i.size != null)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.data_usage_outlined),
                  title: const Text('Tamanho'),
                  subtitle: Text('${(i.size! / 1024).round()} KB'),
                ),
              if (i.width != null && i.height != null)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.aspect_ratio_outlined),
                  title: const Text('Dimensões'),
                  subtitle: Text('${i.width} × ${i.height} px'),
                ),
              if (i.tags.isNotEmpty) ...[
                const SizedBox(height: 5),
                Wrap(
                  spacing: 5,
                  runSpacing: 5,
                  children: [
                    for (final t in i.tags)
                      Chip(
                        label: Text(t, style: const TextStyle(fontSize: 11)),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              Text(
                i.editable
                    ? 'Imagem privada, sem vínculo público automático.'
                    : 'Registro de origem anterior, somente leitura. A prévia depende de um arquivo local verificado. Vídeos, criativos e imagens de catálogo sem vínculo seguro ficam como referência. ',
                style: const TextStyle(fontSize: 12, height: 1.4, color: muted),
              ),
            ],
          ),
        ),
        if (i.editable)
          Container(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(top: BorderSide(color: _line)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FilledButton.icon(
                  onPressed: widget.enabled ? widget.onEdit : null,
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Organizar imagem'),
                ),
                const SizedBox(height: 6),
                OutlinedButton.icon(
                  onPressed: widget.enabled ? widget.onArchive : null,
                  icon: Icon(
                    i.archived ? Icons.restore : Icons.archive_outlined,
                  ),
                  label: Text(i.archived ? 'Restaurar' : 'Arquivar'),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _GalleryEdit {
  const _GalleryEdit(this.name, this.folder, this.tags);
  final String name, folder;
  final List<String> tags;
}

class _EditDialog extends StatefulWidget {
  const _EditDialog({
    required this.folders,
    required this.initialFolder,
    this.file,
    this.item,
  });
  final List<GalleryFolder> folders;
  final String initialFolder;
  final GalleryPicked? file;
  final GalleryItem? item;
  @override
  State<_EditDialog> createState() => _EditDialogState();
}

class _EditDialogState extends State<_EditDialog> {
  late final name = TextEditingController(
    text:
        widget.item?.name ??
        (widget.file!.name.length > 120
            ? widget.file!.name.substring(0, 120)
            : widget.file!.name),
  );
  late final tags = TextEditingController(
    text: widget.item?.tags.join(', ') ?? '',
  );
  late String folder =
      widget.folders.any((f) => f.destination && f.slug == widget.initialFolder)
      ? widget.initialFolder
      : 'uploads';
  String? error;
  @override
  void dispose() {
    name.dispose();
    tags.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.file == null ? 'Organizar imagem' : 'Adicionar imagem privada',
    ),
    content: SizedBox(
      width: 430,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.file != null) ...[
              Container(
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  color: _mint,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.image_outlined, size: 30, color: _accent),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        '${widget.file!.name}\n${(widget.file!.bytes.length / 1024).round()} KB • prévia após validação',
                        style: const TextStyle(fontSize: 12),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
            TextField(
              controller: name,
              maxLength: 120,
              decoration: const InputDecoration(
                labelText: 'Nome da imagem',
                counterText: '',
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: folder,
              decoration: const InputDecoration(labelText: 'Pasta'),
              items: [
                for (final f in widget.folders.where((x) => x.destination))
                  DropdownMenuItem(
                    value: f.slug,
                    child: Text(f.name, overflow: TextOverflow.ellipsis),
                  ),
              ],
              isExpanded: true,
              onChanged: (v) => setState(() => folder = v ?? 'uploads'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: tags,
              maxLength: 500,
              decoration: const InputDecoration(
                labelText: 'Tags separadas por vírgulas',
                counterText: '',
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Até 12 tags e 40 caracteres por tag. A imagem fica privada; não é publicada nem enviada.',
              style: TextStyle(fontSize: 12, color: muted),
            ),
            if (error != null)
              Text(
                error!,
                style: const TextStyle(color: Colors.redAccent, fontSize: 12),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: () {
          final list = tags.text
              .split(',')
              .map((t) => t.trim())
              .where((t) => t.isNotEmpty)
              .toSet()
              .toList();
          if (name.text.trim().isEmpty ||
              list.length > 12 ||
              list.any((t) => t.length > 40)) {
            setState(() => error = 'Confira o nome e as tags.');
            return;
          }
          Navigator.pop(context, _GalleryEdit(name.text.trim(), folder, list));
        },
        child: const Text('Revisar'),
      ),
    ],
  );
}
