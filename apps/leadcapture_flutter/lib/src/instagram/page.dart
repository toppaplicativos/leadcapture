import 'package:flutter/material.dart';
import '../backend.dart';
import '../design.dart';
import '../landing.dart' show openExisting;
import '../workspace/api.dart';
import '../workspace/desktop_navigation.dart';
import 'api.dart';
import 'studio.dart';
import 'composer_api.dart';
import 'performance.dart';
import 'inbox.dart';
import 'assistant_panel.dart';
import 'video.dart';
import 'publish_lab.dart';
import 'connection.dart';
import '../gallery/api.dart';

class InstagramStudioPage extends StatefulWidget {
  const InstagramStudioPage({
    super.key,
    required this.session,
    required this.workspace,
    required this.api,
    required this.onLogout,
    this.qa = false,
    this.composerBackend,
    this.galleryBackend,
    this.performanceBackend,
    this.inboxBackend,
    this.assistantBackend,
    this.videoBackend,
    this.videoPicker,
    this.publishLabBackend,
    this.connectBackend,
    this.browserLauncher,
  });
  final Session session;
  final WorkspaceBackend workspace;
  final InstagramStudioBackend api;
  final Future<void> Function() onLogout;
  final bool qa;
  final InstagramComposerBackend? composerBackend;
  final GalleryBackend? galleryBackend;
  final InstagramPerformanceBackend? performanceBackend;
  final InstagramInboxBackend? inboxBackend;
  final InstagramAssistantBackend? assistantBackend;
  final InstagramVideoBackend? videoBackend;
  final StudioVideoPicker? videoPicker;
  final InstagramPublishLabBackend? publishLabBackend;
  final InstagramConnectBackend? connectBackend;
  final InstagramBrowserLauncher? browserLauncher;
  @override
  State<InstagramStudioPage> createState() => _InstagramStudioPageState();
}

class _InstagramStudioPageState extends State<InstagramStudioPage> {
  List<BrandChoice> brands = [];
  BrandChoice? brand;
  WorkspaceAccess? access;
  StudioSnapshot? snapshot;
  bool loading = true, expired = false, localWork = false;
  String? error;
  int epoch = 0;
  @override
  void initState() {
    super.initState();
    initialize();
  }

  bool current(int n) => mounted && n == epoch;
  Future<void> initialize([BrandChoice? selected]) async {
    final n = ++epoch;
    setState(() {
      loading = true;
      error = null;
      snapshot = null;
      access = null;
      brand = null;
      expired = false;
      localWork = false;
    });
    try {
      final set = await widget.workspace.brands(widget.session);
      if (!current(n)) return;
      final choice = set.items
          .where((b) => b.available && b.id == (selected?.id ?? set.activeId))
          .firstOrNull;
      brands = set.items;
      if (choice == null)
        throw const ApiFailure('Selecione uma organização ativa.');
      setState(() => brand = choice);
      if (selected != null)
        await widget.workspace.activateBrand(widget.session, choice.id);
      if (!current(n)) return;
      final a = await widget.workspace.access(widget.session, choice.id);
      if (!current(n)) return;
      access = a;
      if (!a.brandActive || a.maintenance || a.modules['instagram'] != true)
        throw const ApiFailure('Instagram indisponível nesta organização.');
      final data = await widget.api.load(widget.session, choice.id);
      if (!current(n)) return;
      if (data.brandId != choice.id)
        throw const ApiFailure('Organização não confirmada.');
      setState(() => snapshot = data);
    } catch (e) {
      if (current(n))
        setState(() {
          error = e is ApiFailure
              ? e.message
              : 'Não foi possível carregar o Studio.';
          expired = e is ApiFailure && e.status == 401;
        });
    } finally {
      if (current(n)) setState(() => loading = false);
    }
  }

  Future<bool> canLeave() async {
    if (!localWork) return true;
    return await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text("Descartar edição local?"),
            content: const Text(
              "Alterações ainda não confirmadas e rascunhos locais podem ser descartados ao sair, atualizar ou trocar de marca. Os rascunhos já salvos na organização permanecem.",
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text("Continuar"),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text("Descartar"),
              ),
            ],
          ),
        ) ==
        true;
  }

  Future<void> connectInstagram() async {
    final selected = brand, currentEpoch = epoch;
    if (selected == null || loading) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Conectar Instagram'),
        content: Text(
          'Autorize no site oficial do Instagram para a organização ${selected.name}. O LeadCapture não solicita sua senha. Ao retornar, atualize o Studio.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Abrir autorização'),
          ),
        ],
      ),
    );
    if (yes != true || !current(currentEpoch) || brand?.id != selected.id)
      return;
    try {
      final backend = widget.connectBackend ?? HttpInstagramConnectBackend();
      final url = await backend.launch(widget.session, selected.id);
      if (!current(currentEpoch) || brand?.id != selected.id) return;
      final opened = await (widget.browserLauncher ?? openInstagramBrowser)(
        url,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          margin: EdgeInsets.fromLTRB(
            12,
            0,
            12,
            MediaQuery.sizeOf(context).width < 600 ? 78 : 12,
          ),
          content: Text(
            opened
                ? 'Autorize no navegador e retorne ao Studio. Depois toque em atualizar.'
                : 'Não foi possível abrir o navegador.',
          ),
        ),
      );
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e is ApiFailure
                  ? e.message
                  : 'Não foi possível iniciar a conexão.',
            ),
          ),
        );
    }
  }

  Future<void> refresh() async {
    if (await canLeave() && mounted) await initialize(brand);
  }

  Future<void> chooseBrand() async {
    if (brands.isEmpty) return;
    final selected = await showModalBottomSheet<BrandChoice>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Escolha a organização')),
            for (final b in brands)
              ListTile(
                leading: const Icon(Icons.business_outlined),
                title: Text(b.name),
                subtitle: b.available ? null : const Text('Indisponível'),
                enabled: b.available,
                trailing: b.id == brand?.id
                    ? const Icon(Icons.check, color: emerald)
                    : null,
                onTap: () => Navigator.pop(c, b),
              ),
          ],
        ),
      ),
    );
    if (selected != null &&
        mounted &&
        selected.id != brand?.id &&
        await canLeave() &&
        mounted)
      await initialize(selected);
  }

  Future<void> navigate(String path) async {
    await openDesktopDestination(
      context,
      path: path,
      currentPath: '/instagram',
      session: widget.session,
      access: access,
      enabled: !loading,
      confirmLeave: canLeave,
    );
  }

  Widget skeleton() => ListView(
    padding: const EdgeInsets.all(20),
    children: [
      for (final h in [132.0, 86.0, 150.0, 92.0])
        Container(
          height: h,
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
          ),
        ),
    ],
  );
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xfff4f7f4),
    body: SafeArea(
      child: Column(
        children: [
          Container(
            color: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Voltar ao assistente',
                  onPressed: () => navigate('/assistente'),
                  icon: const Icon(Icons.arrow_back, size: 20),
                ),
                const SizedBox(width: 4),
                const Icon(Icons.camera_alt_outlined, color: emerald, size: 21),
                const SizedBox(width: 6),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Instagram',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 17,
                        ),
                      ),
                      Text(
                        brand?.name ?? 'Organização',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: muted, fontSize: 11),
                      ),
                    ],
                  ),
                ),
                if (widget.qa)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xffe6f4e9),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Text(
                      "QA",
                      style: TextStyle(
                        color: emerald,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),

                IconButton(
                  key: const Key('ig-brand-selector'),
                  tooltip: 'Trocar organização',
                  onPressed: brands.isEmpty ? null : chooseBrand,
                  icon: const Icon(Icons.business_outlined),
                ),
                IconButton(
                  tooltip: 'Atualizar Studio',
                  onPressed: loading ? null : refresh,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: DesktopMenuFrame(
              currentPath: '/instagram',
              access: access,
              enabled: !loading,
              onPath: navigate,
              child: loading
                  ? skeleton()
                  : snapshot == null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.camera_alt_outlined,
                              color: emerald,
                              size: 48,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              error ?? 'Instagram indisponível.',
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 16),
                            FilledButton(
                              onPressed: expired
                                  ? widget.onLogout
                                  : () => initialize(brand),
                              child: Text(
                                expired
                                    ? 'Entrar novamente'
                                    : 'Tentar novamente',
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  : InstagramStudio(
                      key: ValueKey(snapshot!.brandId),
                      data: snapshot!,
                      brandName: brand!.name,
                      refresh: refresh,
                      onLocalWork: (v) => localWork = v,
                      openOriginal: () async {
                        if (await canLeave() && mounted)
                          await openExisting(context, "/instagram");
                      },
                      qa: widget.qa,
                      connectInstagram:
                          widget.qa && widget.connectBackend == null
                          ? null
                          : connectInstagram,
                      publishLabBackend:
                          widget.publishLabBackend ??
                          (widget.qa ? null : HttpInstagramPublishLabBackend()),
                      videoBackend:
                          widget.videoBackend ??
                          (widget.qa ? null : HttpInstagramVideoBackend()),
                      videoPicker: widget.videoPicker,
                      assistantBackend:
                          widget.assistantBackend ??
                          (widget.qa ? null : HttpInstagramAssistantBackend()),
                      inboxBackend:
                          widget.inboxBackend ??
                          (widget.qa ? null : HttpInstagramInboxBackend()),
                      performanceBackend:
                          widget.performanceBackend ??
                          (widget.qa
                              ? null
                              : HttpInstagramPerformanceBackend()),
                      session: widget.session,
                      composerBackend:
                          widget.composerBackend ??
                          (widget.qa ? null : HttpInstagramComposerBackend()),
                      galleryBackend:
                          widget.galleryBackend ??
                          (widget.qa ? null : HttpGalleryBackend()),
                    ),
            ),
          ),
        ],
      ),
    ),
  );
}
