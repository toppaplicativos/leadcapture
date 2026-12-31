import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../backend.dart';
import '../gallery/api.dart';
import 'composer_api.dart';
import 'performance.dart';
import 'inbox.dart';
import 'assistant_panel.dart';
import 'video.dart';
import 'publish_lab.dart';
import '../design.dart';
import 'api.dart';

const _forest = Color(0xff153d30),
    _paper = Color(0xfff4f7f4),
    _mint = Color(0xffe5f4ea),
    _border = Color(0xffdfe7df);
String _stat(int? n) {
  if (n == null) return '—';
  if (n >= 1000000)
    return '${(n / 1000000).toStringAsFixed(1).replaceAll('.', ',')} mi';
  if (n >= 1000)
    return '${(n / 1000).toStringAsFixed(1).replaceAll('.', ',')} mil';
  return '$n';
}

String _date(DateTime? d) => d == null
    ? 'Sem data'
    : '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')} · ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
String _status(String s) => switch (s) {
  'draft' => 'Rascunho',
  'scheduled' => 'Agendado',
  'published' => 'Publicado',
  'failed' => 'Revisar',
  'planned' => 'Planejado local',
  'proposal' => 'Planejado · salvo',
  _ => 'Em revisão',
};
String _media(String s) => switch (s.toUpperCase()) {
  'REELS' => 'Reel',
  'VIDEO' => 'Vídeo',
  'CAROUSEL_ALBUM' || 'CAROUSEL' => 'Carrossel',
  'STORIES' || 'STORY' => 'Story',
  _ => 'Imagem',
};

class InstagramStudio extends StatefulWidget {
  const InstagramStudio({
    super.key,
    required this.data,
    required this.brandName,
    required this.refresh,
    required this.onLocalWork,
    this.openOriginal,
    this.qa = false,
    this.session,
    this.composerBackend,
    this.galleryBackend,
    this.performanceBackend,
    this.inboxBackend,
    this.assistantBackend,
    this.videoBackend,
    this.videoPicker,
    this.publishLabBackend,
    this.connectInstagram,
  });
  final StudioSnapshot data;
  final String brandName;
  final VoidCallback refresh;
  final ValueChanged<bool> onLocalWork;
  final VoidCallback? openOriginal;
  final bool qa;
  final Session? session;
  final InstagramComposerBackend? composerBackend;
  final GalleryBackend? galleryBackend;
  final InstagramPerformanceBackend? performanceBackend;
  final InstagramInboxBackend? inboxBackend;
  final InstagramAssistantBackend? assistantBackend;
  final InstagramVideoBackend? videoBackend;
  final StudioVideoPicker? videoPicker;
  final InstagramPublishLabBackend? publishLabBackend;
  final VoidCallback? connectInstagram;
  @override
  State<InstagramStudio> createState() => _InstagramStudioState();
}

class _InstagramStudioState extends State<InstagramStudio> {
  int tab = 0, previewIndex = 0;
  bool publishLabVisible = false;
  bool assistantVisible = false, assistantDirty = false;
  bool performanceVisible = false, inboxVisible = false, inboxDirty = false;
  String type = 'IMAGE', filter = 'all';
  String? editing;
  final caption = TextEditingController();
  final altText = TextEditingController(),
      location = TextEditingController(),
      tags = TextEditingController(),
      collaborators = TextEditingController(),
      audio = TextEditingController();
  final List<String> media = [];
  final Map<String, GalleryItem> galleryItems = {};
  final Map<String, StudioVideo> videoItems = {};
  bool isVideo(String id) => id.startsWith("video:");
  String mediaName(String id) =>
      isVideo(id) ? videoItems[id]?.name ?? "Vídeo privado" : itemFor(id).name;
  bool get videoFormat => type != "IMAGE";
  final Map<String, Future<Uint8List>> previews = {};
  List<InstagramDraft> drafts = [];
  InstagramDraft? editingDraft;
  bool dirty = false;
  bool durable = false,
      loadingDrafts = false,
      saving = false,
      shareToFeed = true;
  ComposerMap? pendingSave;
  String? composerWarning;
  bool get imageFormat => ['IMAGE', 'CAROUSEL', 'STORY'].contains(type);
  int get mediaLimit => type == 'CAROUSEL' ? 10 : 1;
  bool get draftBusy => saving || pendingSave != null;
  void markDirty() {
    dirty = true;
    widget.onLocalWork(true);
  }

  final List<StudioPost> local = [];
  DateTime? scheduled;
  late DateTime week;
  bool monthMode = false;
  late DateTime month;
  @override
  void initState() {
    super.initState();
    loadDrafts();
    final now = DateTime.now().toUtc().subtract(const Duration(hours: 3));
    week = widget.qa
        ? DateTime.utc(2027, 1, 4)
        : DateTime.utc(
            now.year,
            now.month,
            now.day,
          ).subtract(Duration(days: now.weekday - 1));
    month = DateTime.utc(week.year, week.month);
  }

  DateTime? day;
  int seq = 0;
  List<StudioPost> get posts => [
    ...drafts.map(StudioPost.draft),
    ...local,
    ...widget.data.posts,
  ];
  @override
  void dispose() {
    caption.dispose();
    for (final c in [altText, location, tags, collaborators, audio]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> select(int n) async {
    if (inboxDirty || assistantDirty) {
      final leave = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text("Descartar resposta não confirmada?"),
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
      );
      if (leave != true || !mounted) return;
      inboxDirty = false;
      assistantDirty = false;
      widget.onLocalWork(local.isNotEmpty || dirty);
    }
    setState(() {
      tab = n;
      performanceVisible = false;
      inboxVisible = false;
      assistantVisible = false;
      publishLabVisible = false;
    });
  }

  Future<void> compose([StudioPost? post, DateTime? date]) async {
    if (draftBusy) {
      notify('Confirme primeiro o salvamento anterior.');
      return;
    }
    if (dirty) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Descartar alterações?'),
          content: const Text('Esta edição não foi salva.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Continuar editando'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Descartar'),
            ),
          ],
        ),
      );
      if (discard != true || !mounted) return;
    }
    setState(() {
      dirty = false;
      previewIndex = 0;
      editingDraft = post?.proposal;
      final p = editingDraft;
      media
        ..clear()
        ..addAll(p?.media ?? []);
      altText.text = p?.altText ?? '';
      location.text = p?.location ?? '';
      tags.text = p?.tags.join(', ') ?? '';
      collaborators.text = p?.collaborators.join(', ') ?? '';
      audio.text = p?.audioName ?? '';
      shareToFeed = p?.shareToFeed ?? true;
      editing = post?.local == true ? post!.id : null;
      type = switch (post?.type) {
        'CAROUSEL_ALBUM' => 'CAROUSEL',
        'STORIES' => 'STORY',
        final t => t ?? 'IMAGE',
      };
      caption.text = post?.caption ?? '';
      scheduled = date != null
          ? DateTime.utc(date.year, date.month, date.day, 18)
          : post?.date;
      tab = 1;
    });
    widget.onLocalWork(local.isNotEmpty);
    if (media.isNotEmpty) hydrateMedia(List.of(media));
  }

  Future<void> hydrateMedia(List<String> ids) async {
    if (widget.session == null) return;
    if (widget.videoBackend != null && ids.any(isVideo)) {
      try {
        final list = await widget.videoBackend!.list(
          widget.session!,
          widget.data.brandId,
        );
        if (mounted)
          setState(() {
            for (final v in list) {
              videoItems[v.id] = v;
            }
          });
      } catch (_) {}
    }
    if (widget.galleryBackend == null) return;
    try {
      for (var offset = 0; offset < 100; offset += 24) {
        final result = await widget.galleryBackend!.list(
          widget.session!,
          widget.data.brandId,
          {
            'source': 'private',
            'kind': 'image',
            'archived': false,
            'offset': offset,
          },
        );
        if (!mounted) return;
        setState(() {
          for (final item in result.items) {
            if (ids.contains(item.id) &&
                item.source == 'private' &&
                !item.archived)
              galleryItems[item.id] = item;
          }
        });
        if (!result.more || ids.every(galleryItems.containsKey)) break;
      }
    } catch (_) {
      /* Preview remains scoped and may report missing media independently. */
    }
  }

  void notify(String message) {
    final phone = MediaQuery.sizeOf(context).width < 600;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        margin: EdgeInsets.fromLTRB(12, 0, 12, phone ? 78 : 12),
      ),
    );
  }

  Future<void> loadDrafts() async {
    if (widget.composerBackend == null || widget.session == null) return;
    setState(() => loadingDrafts = true);
    try {
      final result = await widget.composerBackend!.drafts(
        widget.session!,
        widget.data.brandId,
      );
      if (!mounted) return;
      setState(() {
        drafts = result;
        durable = true;
        composerWarning = null;
      });
    } catch (e) {
      if (mounted)
        setState(() {
          durable = false;
          composerWarning = e is ApiFailure
              ? e.message
              : 'Rascunhos persistentes indisponíveis.';
        });
    } finally {
      if (mounted) setState(() => loadingDrafts = false);
    }
  }

  String wall(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}T${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  List<String> usernames(String v) => v
      .split(RegExp(r'[,\s]+'))
      .map((x) => x.replaceFirst(RegExp(r'^@'), ''))
      .where((x) => x.isNotEmpty)
      .toSet()
      .toList();
  Future<void> persist(bool plan) async {
    if (saving) return;
    if (pendingSave == null) {
      if (plan && scheduled == null) {
        notify('Escolha a data de planejamento.');
        return;
      }
      if (plan && ['REELS', 'VIDEO'].contains(type) && media.isEmpty) {
        notify('Escolha um vídeo confirmado antes de planejar.');
        return;
      }
      if (plan && type == 'CAROUSEL' && media.length < 2) {
        notify('Escolha ao menos duas imagens para o carrossel.');
        return;
      }
      pendingSave = {
        'operation_id': composerOperation(),
        'id': editingDraft?.id,
        'revision': editingDraft?.revision ?? 0,
        'draft': {
          'type': type,
          'caption': caption.text.trim(),
          'media': List<String>.of(media),
          'alt_text': altText.text,
          'location': location.text,
          'tags': usernames(tags.text),
          'collaborators': usernames(collaborators.text),
          'share_to_feed': shareToFeed,
          'audio_name': audio.text,
          'proposed_wall': plan ? wall(scheduled!) : null,
        },
      };
    }
    setState(() => saving = true);
    markDirty();
    try {
      final d = await widget.composerBackend!.saveDraft(
        widget.session!,
        widget.data.brandId,
        pendingSave!,
      );
      if (!mounted) return;
      setState(() {
        drafts.removeWhere((x) => x.id == d.id);
        drafts.insert(0, d);
        editingDraft = d;
        dirty = false;
        pendingSave = null;
        tab = 2;
        filter = 'all';
        composerWarning = null;
      });
      widget.onLocalWork(local.isNotEmpty);
      notify('Rascunho salvo com recibo. Nenhuma publicação enviada.');
    } catch (e) {
      if (!mounted) return;
      // Definitive validation errors allow correction; ambiguous failures retain identical payload for explicit retry.
      final status = e is ApiFailure ? e.status : null;
      if (status != null && [400, 403, 404, 409].contains(status))
        pendingSave = null;
      setState(
        () => composerWarning = pendingSave != null
            ? 'Salvamento sem confirmação. Repita para recuperar o mesmo recibo.'
            : e.toString(),
      );
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  void save(bool plan) {
    if (durable) {
      persist(plan);
      return;
    }
    if (loadingDrafts) {
      notify('Aguarde a verificação da biblioteca.');
      return;
    }
    if (media.isNotEmpty ||
        altText.text.isNotEmpty ||
        location.text.isNotEmpty ||
        tags.text.isNotEmpty ||
        collaborators.text.isNotEmpty ||
        audio.text.isNotEmpty) {
      notify(
        'Ative os rascunhos persistentes antes de salvar mídia ou detalhes.',
      );
      return;
    }

    if (caption.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Escreva uma legenda primeiro.')),
      );
      return;
    }
    if (plan &&
        (scheduled == null ||
            scheduled!.isBefore(
              DateTime.now().toUtc().subtract(const Duration(hours: 3)),
            ) ||
            scheduled!.isAfter(
              DateTime.now()
                  .toUtc()
                  .subtract(const Duration(hours: 3))
                  .add(const Duration(days: 75)),
            ))) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Escolha uma data futura de planejamento (até 75 dias).',
          ),
        ),
      );
      return;
    }
    setState(() {
      final id = editing ?? 'local-${++seq}';
      local.removeWhere((p) => p.id == id);
      local.insert(
        0,
        StudioPost(
          id: id,
          caption: caption.text.trim(),
          type: type,
          status: plan ? 'planned' : 'draft',
          date: plan ? scheduled : null,
          local: true,
        ),
      );
      editing = id;
      dirty = false;
      tab = 2;
      filter = 'all';
    });
    widget.onLocalWork(true);
  }

  GalleryItem itemFor(String id) =>
      galleryItems[id] ??
      GalleryItem({
        'id': id,
        'name': 'Imagem privada',
        'folder': 'posts',
        'kind': 'image',
        'source': 'private',
        'tags': <String>[],
        'preview': true,
        'editable': true,
        'archived': false,
        'revision': 1,
        'size': null,
        'width': null,
        'height': null,
        'created_at': null,
      });
  Future<Uint8List> imageFor(String id) => previews.putIfAbsent(
    id,
    () => isVideo(id)
        ? widget.videoBackend!.poster(widget.session!, widget.data.brandId, id)
        : widget.galleryBackend!.preview(
            widget.session!,
            widget.data.brandId,
            itemFor(id),
          ),
  );
  Future<void> chooseVideo() async {
    if (draftBusy || !videoFormat) return;
    if (!durable || widget.videoBackend == null || widget.session == null) {
      notify('Biblioteca privada de vídeo ainda indisponível.');
      return;
    }
    if (type == 'CAROUSEL' && media.length >= mediaLimit) {
      notify('O carrossel já atingiu o limite.');
      return;
    }
    final v = await showModalBottomSheet<StudioVideo>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => StudioVideoLibrary(
        backend: widget.videoBackend!,
        session: widget.session!,
        brand: widget.data.brandId,
        kind: type == 'CAROUSEL' ? 'VIDEO' : type,
        picker: widget.videoPicker ?? const PlatformStudioVideoPicker(),
      ),
    );
    if (v == null || !mounted) return;
    setState(() {
      videoItems[v.id] = v;
      if (type != 'CAROUSEL') media.clear();
      if (!media.contains(v.id)) media.add(v.id);
      previewIndex = 0;
    });
    markDirty();
  }

  Future<void> playVideo(String id) async {
    try {
      final url = await widget.videoBackend!.preview(
        widget.session!,
        widget.data.brandId,
        id,
      );
      if (mounted)
        await showDialog(
          context: context,
          builder: (_) => StudioVideoPlayback(url: url),
        );
    } catch (e) {
      if (mounted) notify(e.toString());
    }
  }

  bool canPreviewMedia(String id) =>
      isVideo(id) ? widget.videoBackend != null : widget.galleryBackend != null;
  Widget privateImage(String id, {BoxFit fit = BoxFit.cover}) =>
      !canPreviewMedia(id)
      ? const Center(child: Icon(Icons.broken_image_outlined, color: muted))
      : FutureBuilder<Uint8List>(
          future: imageFor(id),
          builder: (_, snapshot) {
            if (snapshot.hasData)
              return Image.memory(
                snapshot.data!,
                fit: fit,
                errorBuilder: (_, __, ___) =>
                    const Icon(Icons.broken_image_outlined),
              );
            return Center(
              child: snapshot.hasError
                  ? const Icon(Icons.broken_image_outlined, color: muted)
                  : const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
            );
          },
        );
  Future<void> chooseMedia() async {
    if (draftBusy) return;
    if (type == 'CAROUSEL' && media.where(isVideo).length >= mediaLimit) {
      notify('O carrossel já atingiu o limite.');
      return;
    }
    if (!imageFormat) {
      notify('O vídeo privado ainda precisa de homologação.');
      return;
    }
    if (widget.galleryBackend == null || widget.session == null || !durable) {
      notify('Biblioteca privada ainda indisponível.');
      return;
    }
    final api = widget.galleryBackend!,
        session = widget.session!,
        brand = widget.data.brandId;
    final result = await showModalBottomSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => _ComposerGallery(
        api: api,
        session: session,
        brand: brand,
        selected: media.where((x) => !isVideo(x)).toList(),
        limit: type == "CAROUSEL"
            ? mediaLimit - media.where(isVideo).length
            : mediaLimit,
        remember: (i) {
          galleryItems[i.id] = i;
        },
        image: privateImage,
      ),
    );
    if (result != null && mounted) {
      setState(() {
        previewIndex = 0;
        final retained = type == "CAROUSEL"
            ? media.where((m) => isVideo(m) || result.contains(m)).toList()
            : <String>[];
        media
          ..clear()
          ..addAll(retained)
          ..addAll(result.where((m) => !retained.contains(m)));
      });
      markDirty();
    }
  }

  void reorderMedia(int index, int to) {
    if (draftBusy || to < 0 || to >= media.length) return;
    setState(() {
      previewIndex = 0;
      final id = media.removeAt(index);
      media.insert(to, id);
    });
    markDirty();
  }

  void chooseFormat(String value) {
    if (draftBusy || value == type) return;
    final limit = value == 'CAROUSEL' ? 10 : 1;
    if (media.length > limit ||
        value == 'IMAGE' && media.any(isVideo) ||
        ['VIDEO', 'REELS'].contains(value) && media.any((m) => !isVideo(m)) ||
        media.any(
          (m) =>
              isVideo(m) &&
              videoItems[m]?.kind != (value == 'CAROUSEL' ? 'VIDEO' : value),
        )) {
      notify('Remova as mídias incompatíveis antes de mudar o formato.');
      return;
    }
    setState(() => type = value);
    markDirty();
  }

  Future<void> chooseTemplate() async {
    if (draftBusy) return;
    final backend = widget.composerBackend;
    final choice = await showModalBottomSheet<(String, bool)>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => _CaptionTemplates(
        backend: durable && backend is InstagramTemplateBackend
            ? backend as InstagramTemplateBackend
            : null,
        session: widget.session,
        brand: widget.data.brandId,
        name: widget.brandName,
        current: caption.text,
      ),
    );
    if (choice == null || !mounted) return;
    final text = choice.$2 && caption.text.trim().isNotEmpty
        ? '${caption.text.trim()}\n\n${choice.$1}'
        : choice.$1;
    if (text.runes.length > 2200) {
      notify('A legenda excederia 2.200 caracteres.');
      return;
    }
    setState(() => caption.text = text);
    markDirty();
  }

  Future<void> chooseDate() async {
    final now = DateTime.now().toUtc().subtract(const Duration(hours: 3));
    final picked = await showDatePicker(
      context: context,
      initialDate:
          scheduled != null &&
              scheduled!.isAfter(now) &&
              scheduled!.isBefore(now.add(const Duration(days: 75)))
          ? scheduled!
          : now.add(const Duration(days: 1)),
      firstDate: now.subtract(const Duration(days: 1)),
      lastDate: now.add(const Duration(days: 75)),
    );
    if (picked == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: const TimeOfDay(hour: 18, minute: 0),
    );
    if (time != null && mounted) {
      markDirty();
      setState(
        () => scheduled = DateTime.utc(
          picked.year,
          picked.month,
          picked.day,
          time.hour,
          time.minute,
        ),
      );
    }
  }

  Widget title(String heading, String sub, {Widget? action}) => Row(
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              heading,
              style: const TextStyle(
                fontSize: 23,
                fontWeight: FontWeight.w700,
                letterSpacing: -.7,
              ),
            ),
            const SizedBox(height: 2),
            Text(sub, style: const TextStyle(color: muted, fontSize: 12)),
          ],
        ),
      ),
      if (action != null) action,
    ],
  );
  Widget panel(Widget child, {EdgeInsets padding = const EdgeInsets.all(16)}) =>
      Container(
        padding: padding,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: _border),
        ),
        child: child,
      );
  Widget badge(String label, {Color color = emerald, Color bg = _mint}) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: color,
            fontWeight: FontWeight.w600,
            fontSize: 11,
          ),
        ),
      );
  Widget action(
    String label,
    IconData icon,
    VoidCallback onTap, {
    bool primary = false,
  }) => primary
      ? FilledButton.icon(
          onPressed: onTap,
          icon: Icon(icon, size: 17),
          label: Text(label),
          style: FilledButton.styleFrom(
            backgroundColor: _forest,
            minimumSize: const Size(0, 42),
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
            textStyle: const TextStyle(
              fontFamily: 'Inter',
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        )
      : OutlinedButton.icon(
          onPressed: onTap,
          icon: Icon(icon, size: 17),
          label: Text(label),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 42),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            textStyle: const TextStyle(
              fontFamily: 'Inter',
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        );
  Widget tabs() => LayoutBuilder(
    builder: (context, b) {
      if (b.maxWidth >= 600) return wideTabs();
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        child: Row(
          children: [
            for (final item in [
              (0, Icons.space_dashboard_outlined, 'Visão'),
              (1, Icons.add_box_outlined, 'Criar'),
              (2, Icons.view_agenda_outlined, 'Publicações'),
              (3, Icons.calendar_month_outlined, 'Calendário'),
            ])
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: InkWell(
                    key: ValueKey('ig-tab-${item.$1}'),
                    borderRadius: BorderRadius.circular(11),
                    onTap: () => select(item.$1),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        vertical: 8,
                        horizontal: 2,
                      ),
                      decoration: BoxDecoration(
                        color: tab == item.$1 ? _forest : Colors.white,
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            item.$2,
                            size: 19,
                            color: tab == item.$1 ? Colors.white : muted,
                          ),
                          const SizedBox(height: 3),
                          Text(
                            item.$3,
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: tab == item.$1 ? Colors.white : muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
  Widget wideTabs() => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    child: Row(
      children: [
        for (final item in [
          (0, Icons.space_dashboard_outlined, 'Visão geral'),
          (1, Icons.add_box_outlined, 'Criar'),
          (2, Icons.view_agenda_outlined, 'Publicações'),
          (3, Icons.calendar_month_outlined, 'Calendário'),
        ])
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: ChoiceChip(
              key: ValueKey('ig-tab-${item.$1}'),
              avatar: Icon(
                item.$2,
                size: 17,
                color: tab == item.$1 ? Colors.white : muted,
              ),
              label: Text(item.$3),
              selected: tab == item.$1,
              selectedColor: _forest,
              backgroundColor: Colors.white,
              labelStyle: TextStyle(
                fontWeight: FontWeight.w600,
                color: tab == item.$1 ? Colors.white : ink,
                fontSize: 12,
              ),
              showCheckmark: false,
              side: BorderSide(color: tab == item.$1 ? _forest : _border),
              onSelected: (_) => select(item.$1),
            ),
          ),
      ],
    ),
  );
  Widget thumb(StudioPost p, {double size = 54}) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(10),
      color: p.type == 'REELS'
          ? const Color(0xffdceae2)
          : const Color(0xffe9eee8),
    ),
    clipBehavior: Clip.antiAlias,
    child:
        p.proposal != null &&
            p.proposal!.media.isNotEmpty &&
            canPreviewMedia(p.proposal!.media.first)
        ? privateImage(p.proposal!.media.first)
        : widget.qa
        ? Image.asset(
            p.type == 'REELS'
                ? 'assets/hero-city.jpg'
                : p.type == 'CAROUSEL'
                ? 'assets/affiliate-network.jpg'
                : 'assets/commerce-desk.jpg',
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) =>
                Icon(Icons.image_outlined, color: emerald),
          )
        : Icon(Icons.image_outlined, color: emerald),
  );
  Widget postRow(StudioPost p) => InkWell(
    onTap: () => compose(p),
    borderRadius: BorderRadius.circular(10),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        children: [
          thumb(p),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  p.caption.isEmpty ? 'Sem legenda' : p.caption,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '${_media(p.type)}  ·  ${_date(p.date)}',
                  style: const TextStyle(fontSize: 11, color: muted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 5),
          badge(
            _status(p.status),
            color: p.status == 'failed' ? const Color(0xff9a3412) : emerald,
            bg: p.status == 'failed' ? const Color(0xffffedd5) : _mint,
          ),
          const SizedBox(width: 3),
          const Icon(Icons.chevron_right, size: 16, color: muted),
        ],
      ),
    ),
  );
  Widget metric(String label, String value, IconData icon, String note) =>
      panel(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 18, color: emerald),
                const Spacer(),
                const Icon(
                  Icons.show_chart,
                  size: 17,
                  color: Color(0xffaec3b3),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              value,
              style: const TextStyle(
                fontSize: 25,
                fontWeight: FontWeight.w700,
                letterSpacing: -1,
              ),
            ),
            Text(
              label,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
            ),
            const SizedBox(height: 5),
            Text(note, style: const TextStyle(color: muted, fontSize: 10)),
          ],
        ),
        padding: const EdgeInsets.all(13),
      );
  Widget overview(double width) {
    if (assistantVisible &&
        widget.assistantBackend != null &&
        widget.session != null)
      return InstagramAssistantPanel(
        backend: widget.assistantBackend!,
        session: widget.session!,
        brand: widget.data.brandId,
        back: () => setState(() => assistantVisible = false),
        onWork: (v) {
          assistantDirty = v;
          widget.onLocalWork(v || dirty || local.isNotEmpty || inboxDirty);
        },
      );
    if (inboxVisible && widget.inboxBackend != null && widget.session != null)
      return InstagramInboxPanel(
        backend: widget.inboxBackend!,
        session: widget.session!,
        brand: widget.data.brandId,
        back: () => setState(() => inboxVisible = false),
        onWork: (v) {
          inboxDirty = v;
          widget.onLocalWork(v || dirty || local.isNotEmpty);
        },
      );
    if (performanceVisible &&
        widget.performanceBackend != null &&
        widget.session != null)
      return InstagramPerformancePanel(
        backend: widget.performanceBackend!,
        session: widget.session!,
        brand: widget.data.brandId,
        back: () => setState(() => performanceVisible = false),
      );
    final data = widget.data;
    final sched = posts
        .where(
          (p) =>
              p.status == 'scheduled' ||
              p.status == 'planned' ||
              p.status == 'proposal',
        )
        .toList();
    final recent = posts.take(width < 650 ? 2 : 4).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: EdgeInsets.all(width < 600 ? 17 : 24),
          decoration: BoxDecoration(
            color: _forest,
            borderRadius: BorderRadius.circular(22),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.camera_alt_outlined,
                    color: Colors.white,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  const Text(
                    'INSTAGRAM STUDIO',
                    style: TextStyle(
                      color: Color(0xffc2e4cb),
                      fontWeight: FontWeight.w700,
                      fontSize: 11,
                      letterSpacing: 1.5,
                    ),
                  ),
                  const Spacer(),
                  badge(
                    data.connection == 'registered'
                        ? (widget.qa ? 'Perfil de teste' : 'Vínculo registrado')
                        : data.connection == 'review'
                        ? 'Revisar vínculo'
                        : 'Não conectado',
                    bg: const Color(0xff265541),
                    color: const Color(0xffc5efd2),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  CircleAvatar(
                    radius: 26,
                    backgroundColor: const Color(0xffb4dec2),
                    child: Text(
                      (data.name.isEmpty ? widget.brandName : data.name)
                          .substring(0, 1)
                          .toUpperCase(),
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        color: _forest,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          data.name.isEmpty ? widget.brandName : data.name,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 21,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -.3,
                          ),
                        ),
                        Text(
                          data.handle.isEmpty
                              ? 'Perfil ainda não confirmado'
                              : '@${data.handle}',
                          style: const TextStyle(
                            color: Color(0xffb7d5c0),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (width > 690)
                    FilledButton.icon(
                      onPressed: () => compose(),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xffbcdfc5),
                        foregroundColor: _forest,
                        minimumSize: const Size(110, 44),
                      ),
                      icon: const Icon(Icons.add),
                      label: const Text('Nova publicação'),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                widget.qa
                    ? 'Planeje, crie e acompanhe o conteúdo da sua marca. Dados de demonstração.'
                    : 'Dados registrados no LeadCapture. Esta visualização não confirma conexão ativa na Meta.',
                style: const TextStyle(color: Color(0xffc9dccf), fontSize: 12),
              ),
              if (width <= 690) ...[
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: () => compose(),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xffbcdfc5),
                    foregroundColor: _forest,
                    minimumSize: const Size(0, 40),
                  ),
                  icon: const Icon(Icons.add, size: 17),
                  label: const Text('Nova publicação'),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (widget.inboxBackend != null)
          panel(
            Row(
              children: [
                const Icon(Icons.chat_bubble_outline, color: emerald),
                const SizedBox(width: 10),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Mensagens',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        'Histórico e respostas privadas',
                        style: TextStyle(color: muted, fontSize: 11),
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() => inboxVisible = true),
                  child: const Text('Abrir'),
                ),
              ],
            ),
          ),
        if (widget.inboxBackend != null) const SizedBox(height: 12),
        if (widget.assistantBackend != null)
          panel(
            Row(
              children: [
                const Icon(Icons.auto_awesome_outlined, color: emerald),
                const SizedBox(width: 10),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Automações e IA',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        'Propostas e laboratório de respostas',
                        style: TextStyle(color: muted, fontSize: 11),
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() => assistantVisible = true),
                  child: const Text('Configurar'),
                ),
              ],
            ),
          ),
        if (widget.assistantBackend != null) const SizedBox(height: 12),
        if (widget.connectInstagram != null) ...[
          panel(
            Row(
              children: [
                const Icon(Icons.link_outlined, color: emerald),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Conexão Instagram',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        widget.data.connection == 'registered'
                            ? 'Vínculo registrado • revisar autorização'
                            : 'Conecte no navegador oficial',
                        style: const TextStyle(color: muted, fontSize: 11),
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: widget.connectInstagram,
                  child: Text(
                    widget.data.connection == 'registered'
                        ? 'Revisar'
                        : 'Conectar',
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        title('Visão do perfil', 'Indicadores registrados · sem estimativas'),
        if (widget.performanceBackend != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => performanceVisible = true),
              icon: const Icon(Icons.insights_outlined, size: 18),
              label: const Text('Ver performance detalhada'),
            ),
          ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (_, b) {
            final count = b.maxWidth >= 900 ? 4 : 2;
            final w = (b.maxWidth - (count - 1) * 10) / count;
            return Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final m in [
                  (
                    'Seguidores',
                    _stat(data.followers),
                    Icons.people_outline,
                    'Perfil',
                  ),
                  (
                    'Publicações',
                    _stat(data.media),
                    Icons.grid_view_outlined,
                    'Perfil',
                  ),
                  (
                    'Alcance',
                    _stat(data.reach),
                    Icons.insights_outlined,
                    'Último registro',
                  ),
                  (
                    'Impressões',
                    _stat(data.impressions),
                    Icons.visibility_outlined,
                    'Último registro',
                  ),
                ])
                  SizedBox(width: w, child: metric(m.$1, m.$2, m.$3, m.$4)),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (_, b) {
            final schedule = panel(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  title(
                    'Próximas ações',
                    'Sua fila de planejamento',
                    action: IconButton(
                      onPressed: () => select(3),
                      icon: const Icon(Icons.calendar_month_outlined),
                    ),
                  ),
                  if (sched.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Text('Sem publicações agendadas.'),
                    )
                  else
                    ...sched.take(3).map(postRow),
                  const SizedBox(height: 6),
                  TextButton(
                    onPressed: () => select(3),
                    child: const Text('Abrir calendário'),
                  ),
                ],
              ),
            );
            final list = panel(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  title(
                    'Conteúdos recentes',
                    'Rascunhos e publicações',
                    action: IconButton(
                      onPressed: () => select(2),
                      icon: const Icon(Icons.arrow_forward),
                    ),
                  ),
                  if (recent.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Text('Nenhum conteúdo registrado.'),
                    )
                  else
                    ...recent.map(postRow),
                ],
              ),
            );
            return b.maxWidth >= 810
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: schedule),
                      const SizedBox(width: 12),
                      Expanded(child: list),
                    ],
                  )
                : Column(
                    children: [schedule, const SizedBox(height: 12), list],
                  );
          },
        ),
        const SizedBox(height: 16),
        panel(
          const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Homologação das integrações',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              SizedBox(height: 8),
              Text(
                'Conta Meta · Publicação · Respostas · Geração de IA',
                style: TextStyle(color: muted, fontSize: 12),
              ),
              SizedBox(height: 4),
              Text(
                'Os módulos privados estão em homologação. Nenhuma função externa foi ativada.',
                style: TextStyle(color: muted, fontSize: 11),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget preview(double width) => panel(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        title('Prévia do post', 'Visualização local · não publicada'),
        const SizedBox(height: 12),
        Row(
          children: [
            CircleAvatar(
              radius: 15,
              backgroundColor: _mint,
              child: const Icon(
                Icons.camera_alt_outlined,
                size: 14,
                color: emerald,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                widget.data.handle.isEmpty
                    ? widget.brandName
                    : widget.data.handle,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const Icon(Icons.more_horiz),
          ],
        ),
        const SizedBox(height: 9),
        Container(
          height:
              (media.isNotEmpty &&
                  isVideo(media[previewIndex.clamp(0, media.length - 1)]) &&
                  ['REELS', 'STORY'].contains(type))
              ? (width < 600 ? 220 : 320)
              : (width < 600 ? 126 : 220),
          width: double.infinity,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            color: _mint,
          ),
          child:
              media.isNotEmpty &&
                  (widget.galleryBackend != null || widget.videoBackend != null)
              ? Stack(
                  fit: StackFit.expand,
                  children: [
                    if (isVideo(media[previewIndex.clamp(0, media.length - 1)]))
                      ColoredBox(
                        color: const Color(0xff153d30),
                        child: privateImage(
                          media[previewIndex.clamp(0, media.length - 1)],
                          fit: BoxFit.contain,
                        ),
                      )
                    else
                      privateImage(
                        media[previewIndex.clamp(0, media.length - 1)],
                      ),
                    if (isVideo(media[previewIndex.clamp(0, media.length - 1)]))
                      Center(
                        child: IconButton(
                          tooltip: 'Reproduzir prévia privada',
                          style: IconButton.styleFrom(
                            backgroundColor: Colors.black54,
                            foregroundColor: Colors.white,
                          ),
                          iconSize: 40,
                          onPressed: () => playVideo(
                            media[previewIndex.clamp(0, media.length - 1)],
                          ),
                          icon: const Icon(Icons.play_arrow_rounded),
                        ),
                      ),
                  ],
                )
              : widget.qa
              ? Stack(
                  fit: StackFit.expand,
                  children: [
                    Image.asset('assets/commerce-desk.jpg', fit: BoxFit.cover),
                    Align(
                      alignment: Alignment.bottomLeft,
                      child: Container(
                        margin: const EdgeInsets.all(10),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: _forest.withValues(alpha: .88),
                          borderRadius: BorderRadius.circular(7),
                        ),
                        child: Text(
                          _media(type).toUpperCase(),
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            fontSize: 10,
                          ),
                        ),
                      ),
                    ),
                  ],
                )
              : Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.image_outlined,
                        color: emerald,
                        size: 34,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Mídia ainda não selecionada',
                        style: const TextStyle(color: muted, fontSize: 12),
                      ),
                    ],
                  ),
                ),
        ),
        if (media.length > 1)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                tooltip: 'Imagem anterior',
                onPressed: previewIndex <= 0
                    ? null
                    : () => setState(() => previewIndex--),
                icon: const Icon(Icons.chevron_left),
              ),
              Text(
                '${previewIndex.clamp(0, media.length - 1) + 1}/${media.length}',
                style: const TextStyle(fontSize: 11, color: muted),
              ),
              IconButton(
                tooltip: 'Próxima imagem',
                onPressed: previewIndex >= media.length - 1
                    ? null
                    : () => setState(() => previewIndex++),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
        const SizedBox(height: 9),
        const Row(
          children: [
            Icon(Icons.favorite_border, size: 19),
            SizedBox(width: 12),
            Icon(Icons.chat_bubble_outline, size: 18),
            SizedBox(width: 12),
            Icon(Icons.send_outlined, size: 18),
            Spacer(),
            Icon(Icons.bookmark_border, size: 19),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          caption.text.trim().isEmpty
              ? 'Sua legenda aparece aqui.'
              : caption.text,
          maxLines: 4,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12),
        ),
      ],
    ),
  );
  Widget composer(double width) {
    final controls = panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          title(
            editing == null && editingDraft == null
                ? 'Criar publicação'
                : 'Editar rascunho',
            'Organize a ideia antes de publicar',
          ),
          const SizedBox(height: 12),
          const Text(
            'Formato do conteúdo',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 7),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final m in [
                ('IMAGE', Icons.image_outlined, 'Imagem'),
                ('CAROUSEL', Icons.collections_outlined, 'Carrossel'),
                ('REELS', Icons.movie_outlined, 'Reel'),
                ('VIDEO', Icons.videocam_outlined, 'Vídeo'),
                ('STORY', Icons.auto_stories_outlined, 'Story'),
              ])
                ChoiceChip(
                  avatar: Icon(
                    m.$2,
                    size: 16,
                    color: type == m.$1 ? emerald : muted,
                  ),
                  label: Text(m.$3),
                  selected: type == m.$1,
                  selectedColor: _mint,
                  showCheckmark: false,
                  onSelected: draftBusy ? null : (_) => chooseFormat(m.$1),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Mídia da publicação',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
              Text(
                '${media.length}/$mediaLimit',
                style: const TextStyle(color: muted, fontSize: 11),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (imageFormat)
                action(
                  'Escolher da galeria',
                  Icons.collections_outlined,
                  chooseMedia,
                ),
              if (videoFormat)
                action(
                  'Escolher vídeo',
                  Icons.video_library_outlined,
                  chooseVideo,
                ),
            ],
          ),
          if (media.isNotEmpty) ...[
            const SizedBox(height: 8),
            for (var i = 0; i < media.length; i++)
              Row(
                children: [
                  SizedBox(
                    width: 48,
                    height: 48,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: privateImage(media[i]),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${i + 1}. ${mediaName(media[i])}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (isVideo(media[i]))
                          Text(
                            videoItems[media[i]]?.detail ?? 'MP4 privado',
                            style: const TextStyle(fontSize: 10, color: muted),
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Mover antes',
                    onPressed: i == 0 || draftBusy
                        ? null
                        : () => reorderMedia(i, i - 1),
                    icon: const Icon(Icons.arrow_upward, size: 18),
                  ),
                  IconButton(
                    tooltip: 'Mover depois',
                    onPressed: i == media.length - 1 || draftBusy
                        ? null
                        : () => reorderMedia(i, i + 1),
                    icon: const Icon(Icons.arrow_downward, size: 18),
                  ),
                  IconButton(
                    tooltip: 'Remover imagem',
                    onPressed: draftBusy
                        ? null
                        : () {
                            setState(() {
                              media.removeAt(i);
                              previewIndex = 0;
                            });
                            markDirty();
                          },
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ],
              ),
          ],
          const SizedBox(height: 14),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Legenda',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
              TextButton.icon(
                onPressed: draftBusy ? null : chooseTemplate,
                icon: const Icon(Icons.bookmarks_outlined, size: 16),
                label: const Text('Modelos de legenda'),
              ),
            ],
          ),
          const SizedBox(height: 5),
          TextField(
            key: const Key('ig-caption'),
            controller: caption,
            readOnly: draftBusy,
            maxLength: 2200,
            maxLines: width < 650 ? 3 : 6,
            onChanged: (_) {
              setState(() {});
              markDirty();
            },
            decoration: const InputDecoration(
              hintText: 'Escreva a legenda da sua publicação…',
              counterStyle: TextStyle(fontSize: 10),
            ),
          ),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text(
              'Detalhes da publicação',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
            subtitle: const Text(
              'Acessibilidade, marcações e localização',
              style: TextStyle(fontSize: 11, color: muted),
            ),
            children: [
              for (final entry in [
                (altText, 'Texto alternativo', 1000),
                (location, 'Localização (referência)', 200),
                (tags, 'Marcações @ (separadas por vírgulas)', 600),
                (collaborators, 'Colaboradores @ (até 3)', 100),
                (audio, 'Nome do áudio original (vídeo)', 100),
              ])
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: TextField(
                    controller: entry.$1,
                    readOnly: draftBusy,
                    maxLength: entry.$3,
                    onChanged: (_) => markDirty(),
                    decoration: InputDecoration(
                      labelText: entry.$2,
                      counterText: '',
                    ),
                  ),
                ),
              if (type == 'REELS')
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: shareToFeed,
                  onChanged: draftBusy
                      ? null
                      : (v) {
                          setState(() => shareToFeed = v);
                          markDirty();
                        },
                  title: const Text('Também no feed'),
                ),
            ],
          ),
          const SizedBox(height: 8),
          InkWell(
            onTap: draftBusy ? null : chooseDate,
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _border),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.calendar_today_outlined,
                    size: 18,
                    color: emerald,
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      scheduled == null
                          ? 'Escolher data de planejamento'
                          : '${_date(scheduled)} · Fortaleza',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const Icon(Icons.chevron_right, size: 18),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              action(
                saving
                    ? 'Salvando…'
                    : pendingSave != null
                    ? 'Recuperar recibo'
                    : 'Guardar rascunho',
                Icons.save_outlined,
                () => save(false),
                primary: true,
              ),
              action(
                'Planejar',
                Icons.calendar_month_outlined,
                () => save(true),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Text(
            durable
                ? 'Rascunho privado salvo na organização. Planejar não agenda publicação na Meta.'
                : 'Edição local nesta sessão. Persistência não habilitada.',
            style: const TextStyle(fontSize: 11, color: muted),
          ),
          if (composerWarning != null)
            Text(
              composerWarning!,
              style: const TextStyle(fontSize: 11, color: Colors.deepOrange),
            ),
        ],
      ),
    );
    return width >= 780
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 6, child: controls),
              const SizedBox(width: 14),
              Expanded(flex: 4, child: preview(width)),
            ],
          )
        : Column(
            children: [controls, const SizedBox(height: 12), preview(width)],
          );
  }

  Widget queue(double width) {
    if (publishLabVisible &&
        widget.publishLabBackend != null &&
        widget.session != null)
      return InstagramPublishLabPanel(
        backend: widget.publishLabBackend!,
        session: widget.session!,
        brand: widget.data.brandId,
        drafts: drafts,
        back: () => setState(() => publishLabVisible = false),
      );
    final selected = posts
        .where((p) => filter == 'all' || p.status == filter)
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        title(
          'Publicações',
          'Acompanhe rascunhos, fila e conteúdos',
          action: action('Criar', Icons.add, () => compose(), primary: true),
        ),
        if (widget.publishLabBackend != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => publishLabVisible = true),
              icon: const Icon(Icons.science_outlined),
              label: const Text('Laboratório de publicação'),
            ),
          ),
        const SizedBox(height: 12),
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final f in [
                    ('all', 'Todas'),
                    ('draft', 'Rascunhos'),
                    ('scheduled', 'Agendadas'),
                    ('planned', 'Planejadas local'),
                    ('proposal', 'Planejadas salvas'),
                    ('published', 'Publicadas'),
                    ('failed', 'Revisar'),
                  ])
                    FilterChip(
                      label: Text(f.$2),
                      selected: filter == f.$1,
                      showCheckmark: false,
                      selectedColor: _mint,
                      onSelected: (_) => setState(() => filter = f.$1),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              const Divider(height: 1),
              if (selected.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(20),
                  child: Text('Nada neste filtro.'),
                )
              else
                for (final p in selected) postRow(p),
            ],
          ),
        ),
        const SizedBox(height: 14),
        panel(
          const Row(
            children: [
              Icon(Icons.info_outline, color: emerald),
              SizedBox(width: 9),
              Expanded(
                child: Text(
                  'Rascunhos e propostas não agendam publicações nem são enviados à Meta.',
                  style: TextStyle(color: muted, fontSize: 12),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget calendarMode() => Align(
    alignment: Alignment.centerLeft,
    child: Wrap(
      spacing: 8,
      children: [
        ChoiceChip(
          label: const Text('Semana'),
          selected: !monthMode,
          selectedColor: _mint,
          showCheckmark: false,
          onSelected: (_) => setState(() {
            monthMode = false;
            final selected = day ?? month;
            week = DateTime.utc(
              selected.year,
              selected.month,
              selected.day,
            ).subtract(Duration(days: selected.weekday - 1));
            day = null;
          }),
        ),
        ChoiceChip(
          label: const Text('Mês'),
          selected: monthMode,
          selectedColor: _mint,
          showCheckmark: false,
          onSelected: (_) => setState(() {
            final selected = day ?? week;
            month = DateTime.utc(selected.year, selected.month);
            monthMode = true;
            day = null;
          }),
        ),
      ],
    ),
  );
  Widget calendarMonth(double width) {
    const names = [
      'Janeiro',
      'Fevereiro',
      'Março',
      'Abril',
      'Maio',
      'Junho',
      'Julho',
      'Agosto',
      'Setembro',
      'Outubro',
      'Novembro',
      'Dezembro',
    ];
    final first = DateTime.utc(month.year, month.month, 1),
        last = DateTime.utc(month.year, month.month + 1, 0);
    final total = ((first.weekday - 1 + last.day + 6) ~/ 7) * 7;
    final start = first.subtract(Duration(days: first.weekday - 1));
    final dated = posts
        .where(
          (p) =>
              p.date != null &&
              p.date!.year == month.year &&
              p.date!.month == month.month,
        )
        .toList();
    bool same(DateTime a, DateTime b) =>
        a.year == b.year && a.month == b.month && a.day == b.day;
    final selected = day == null
        ? dated
        : dated.where((p) => same(p.date!, day!)).toList();
    final grid = panel(
      Column(
        children: [
          Row(
            children: [
              IconButton(
                tooltip: 'Mês anterior',
                onPressed: () => setState(() {
                  month = DateTime.utc(month.year, month.month - 1);
                  day = null;
                }),
                icon: const Icon(Icons.chevron_left),
              ),
              Expanded(
                child: Text(
                  '${names[month.month - 1]} ${month.year}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Próximo mês',
                onPressed: () => setState(() {
                  month = DateTime.utc(month.year, month.month + 1);
                  day = null;
                }),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              for (final d in ['SEG', 'TER', 'QUA', 'QUI', 'SEX', 'SÁB', 'DOM'])
                Expanded(
                  child: Text(
                    d,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: muted,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          for (var w = 0; w < total ~/ 7; w++)
            Row(
              children: [
                for (var i = 0; i < 7; i++)
                  Expanded(
                    child: Builder(
                      builder: (_) {
                        final d = start.add(Duration(days: w * 7 + i)),
                            current = d.month == month.month,
                            count = dated.where((p) => same(p.date!, d)).length,
                            active = day != null && same(day!, d);
                        return Padding(
                          padding: const EdgeInsets.all(2),
                          child: InkWell(
                            key: ValueKey(
                              'ig-month-${d.year}-${d.month}-${d.day}',
                            ),
                            onTap: current
                                ? () => setState(() => day = d)
                                : null,
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              height: width < 600 ? 45 : 65,
                              decoration: BoxDecoration(
                                color: active
                                    ? _forest
                                    : current
                                    ? _paper
                                    : Colors.white,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    '${d.day}',
                                    style: TextStyle(
                                      color: active
                                          ? Colors.white
                                          : current
                                          ? ink
                                          : const Color(0xffb7c2ba),
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  if (count > 0)
                                    Text(
                                      '$count',
                                      style: TextStyle(
                                        fontSize: 10,
                                        color: active ? Colors.white : emerald,
                                        fontWeight: FontWeight.bold,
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
              ],
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              const Icon(
                Icons.event_available_outlined,
                color: emerald,
                size: 16,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${dated.length} conteúdos no mês',
                  style: const TextStyle(fontSize: 11, color: muted),
                ),
              ),
              if (day != null)
                TextButton(
                  onPressed: () => setState(() => day = null),
                  child: const Text('Ver mês'),
                ),
            ],
          ),
        ],
      ),
    );
    final agenda = panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          title(
            day == null ? 'Agenda do mês' : 'Dia ${day!.day}/${day!.month}',
            'Propostas salvas não publicam automaticamente',
          ),
          if (selected.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Text('Nenhum conteúdo nesta data.'),
            )
          else
            for (final p in selected) postRow(p),
          if (day != null)
            action('Planejar conteúdo', Icons.add, () => compose(null, day)),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        title(
          'Calendário editorial',
          'Mês de planejamento · Fortaleza',
          action: action(
            'Criar',
            Icons.add,
            () => compose(null, day),
            primary: true,
          ),
        ),
        const SizedBox(height: 8),
        calendarMode(),
        const SizedBox(height: 12),
        if (width >= 900)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 6, child: grid),
              const SizedBox(width: 12),
              Expanded(flex: 4, child: agenda),
            ],
          )
        else ...[
          grid,
          const SizedBox(height: 12),
          agenda,
        ],
      ],
    );
  }

  Widget calendar(double width) {
    if (monthMode) return calendarMonth(width);
    final days = List.generate(7, (i) => week.add(Duration(days: i)));
    final all = posts.where((p) => p.date != null).toList();
    bool same(DateTime a, DateTime b) =>
        a.year == b.year && a.month == b.month && a.day == b.day;
    final visible = day == null
        ? all.where((p) => days.any((d) => same(d, p.date!))).toList()
        : all.where((p) => same(day!, p.date!)).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        title(
          'Calendário editorial',
          'Semana de planejamento · Fortaleza',
          action: action(
            'Criar',
            Icons.add,
            () => compose(null, day),
            primary: true,
          ),
        ),
        const SizedBox(height: 8),
        calendarMode(),
        const SizedBox(height: 12),
        panel(
          Column(
            children: [
              Row(
                children: [
                  IconButton(
                    tooltip: 'Semana anterior',
                    onPressed: () => setState(() {
                      week = week.subtract(const Duration(days: 7));
                      day = null;
                    }),
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Expanded(
                    child: Text(
                      '${days.first.day}/${days.first.month} – ${days.last.day}/${days.last.month}/${days.last.year}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Próxima semana',
                    onPressed: () => setState(() {
                      week = week.add(const Duration(days: 7));
                      day = null;
                    }),
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (var i = 0; i < days.length; i++)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: InkWell(
                          onTap: () => setState(() => day = days[i]),
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            height: width < 650 ? 66 : 95,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(12),
                              color: day != null && same(day!, days[i])
                                  ? _forest
                                  : _paper,
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  [
                                    'SEG',
                                    'TER',
                                    'QUA',
                                    'QUI',
                                    'SEX',
                                    'SÁB',
                                    'DOM',
                                  ][i],
                                  style: TextStyle(
                                    fontSize: 9,
                                    color: day != null && same(day!, days[i])
                                        ? Colors.white
                                        : muted,
                                  ),
                                ),
                                Text(
                                  '${days[i].day}',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 19,
                                    color: day != null && same(day!, days[i])
                                        ? Colors.white
                                        : ink,
                                  ),
                                ),
                                if (all.any((p) => same(p.date!, days[i])))
                                  Container(
                                    width: 7,
                                    height: 7,
                                    decoration: const BoxDecoration(
                                      color: green,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  const Icon(Icons.circle, color: green, size: 9),
                  const SizedBox(width: 5),
                  const Text(
                    'Conteúdo previsto',
                    style: TextStyle(fontSize: 11, color: muted),
                  ),
                  const Spacer(),
                  if (day != null)
                    TextButton(
                      onPressed: () => setState(() => day = null),
                      child: const Text('Ver semana'),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              title(
                day == null
                    ? 'Fila da semana'
                    : 'Dia ${day!.day}/${day!.month}',
                'Selecione um item para revisar',
              ),
              if (visible.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(14),
                  child: Text('Nenhum conteúdo nesta data.'),
                )
              else
                for (final p in visible) postRow(p),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    // Position follows the device viewport, not the width left by a desktop rail.
    // The parent page already provides SafeArea and resizes for the keyboard.
    final phone = MediaQuery.sizeOf(context).width < 600;
    final navigation = Container(
      key: const Key('ig-navigation'),
      color: Colors.white,
      width: double.infinity,
      child: tabs(),
    );
    return Column(
      children: [
        if (!phone) ...[navigation, const Divider(height: 1)],
        Expanded(
          child: LayoutBuilder(
            builder: (_, b) => ListView(
              key: ValueKey(
                'ig-body-$tab${tab == 0 && performanceVisible
                    ? '-performance'
                    : tab == 0 && inboxVisible
                    ? '-inbox'
                    : tab == 0 && assistantVisible
                    ? '-assistant'
                    : tab == 2 && publishLabVisible
                    ? '-publish-lab'
                    : ''}',
              ),
              padding: EdgeInsets.fromLTRB(
                b.maxWidth < 600 ? 14 : 24,
                16,
                b.maxWidth < 600 ? 14 : 24,
                24,
              ),
              children: [
                switch (tab) {
                  1 => composer(b.maxWidth - 40),
                  2 => queue(b.maxWidth - 40),
                  3 => calendar(b.maxWidth - 40),
                  _ => overview(b.maxWidth - 40),
                },
                if (widget.openOriginal != null && !widget.qa)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: widget.openOriginal,
                      icon: const Icon(Icons.open_in_new, size: 16),
                      label: const Text("Abrir Studio web original"),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (phone) ...[const Divider(height: 1), navigation],
      ],
    );
  }
}

class _ComposerGallery extends StatefulWidget {
  const _ComposerGallery({
    required this.api,
    required this.session,
    required this.brand,
    required this.selected,
    required this.limit,
    required this.remember,
    required this.image,
  });
  final GalleryBackend api;
  final Session session;
  final String brand;
  final List<String> selected;
  final int limit;
  final ValueChanged<GalleryItem> remember;
  final Widget Function(String) image;
  @override
  State<_ComposerGallery> createState() => _ComposerGalleryState();
}

class _ComposerGalleryState extends State<_ComposerGallery> {
  late List<String> selection = List.of(widget.selected);
  final List<GalleryItem> items = [];
  bool busy = false, more = false, uploadEnabled = false;
  String? error;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load({bool reset = false}) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final result = await widget.api.list(widget.session, widget.brand, {
        'source': 'private',
        'kind': 'image',
        'archived': false,
        'offset': reset ? 0 : items.length,
      });
      if (!mounted) return;
      setState(() {
        if (reset) items.clear();
        items.addAll(
          result.items.where(
            (i) => i.source == 'private' && !i.archived && i.preview,
          ),
        );
        for (final item in items) {
          widget.remember(item);
        }
        more = result.more;
        uploadEnabled = result.enabled;
        error = null;
      });
    } catch (e) {
      if (mounted)
        setState(() => error = 'Não foi possível carregar a biblioteca.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> upload() async {
    if (busy || !uploadEnabled) return;
    setState(() => busy = true);
    try {
      final file = await const PlatformGalleryPicker().choose();
      if (file == null) return;
      final operation = galleryOperation();
      final name = file.name.length > 120
          ? file.name.substring(0, 120)
          : file.name;
      GalleryReceipt receipt;
      try {
        receipt = await widget.api
            .write(widget.session, widget.brand, 'upload', {
              'operation_id': operation,
              'confirm': true,
              'name': name,
              'folder': 'posts',
              'tags': <String>[],
              'base64': base64Encode(file.bytes),
            });
      } catch (_) {
        receipt = await widget.api.receipt(
          widget.session,
          widget.brand,
          operation,
          retire: false,
        );
      }
      if (receipt.outcome != 'committed')
        throw const ApiFailure(
          'Upload não confirmado. Verifique a galeria antes de repetir.',
        );
      if (!mounted) return;
      if (selection.length < widget.limit) selection.add(receipt.id!);
      setState(() => busy = false);
      await load(reset: true);
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SizedBox(
      height: MediaQuery.sizeOf(context).height * .73,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Biblioteca privada',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
            ),
            Text(
              'Selecione até ${widget.limit} imagem(ns) • ${selection.length} escolhidas',
              style: const TextStyle(color: muted),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                OutlinedButton.icon(
                  onPressed: busy || !uploadEnabled ? null : upload,
                  icon: const Icon(Icons.upload_file),
                  label: const Text('Adicionar imagem'),
                ),
                const Spacer(),
                IconButton(
                  tooltip: 'Atualizar galeria',
                  onPressed: busy ? null : () => load(reset: true),
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
            if (error != null)
              Text(error!, style: const TextStyle(color: Colors.deepOrange)),
            Expanded(
              child: items.isEmpty
                  ? Center(
                      child: busy
                          ? const CircularProgressIndicator()
                          : const Text('Nenhuma imagem privada encontrada.'),
                    )
                  : GridView.builder(
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 160,
                            mainAxisSpacing: 8,
                            crossAxisSpacing: 8,
                            childAspectRatio: .90,
                          ),
                      itemCount: items.length,
                      itemBuilder: (_, i) {
                        final item = items[i],
                            selected = selection.contains(item.id);
                        return InkWell(
                          key: ValueKey('ig-gallery-${item.id}'),
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => setState(() {
                            if (selected) {
                              selection.remove(item.id);
                            } else if (widget.limit == 1) {
                              selection
                                ..clear()
                                ..add(item.id);
                            } else if (selection.length < widget.limit) {
                              selection.add(item.id);
                            }
                          }),
                          child: Container(
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: selected ? emerald : _border,
                                width: selected ? 2 : 1,
                              ),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: Column(
                              children: [
                                Expanded(
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      widget.image(item.id),
                                      if (selected)
                                        Align(
                                          alignment: Alignment.topRight,
                                          child: Container(
                                            margin: const EdgeInsets.all(5),
                                            padding: const EdgeInsets.all(6),
                                            decoration: const BoxDecoration(
                                              shape: BoxShape.circle,
                                              color: emerald,
                                            ),
                                            child: Text(
                                              '${selection.indexOf(item.id) + 1}',
                                              style: const TextStyle(
                                                color: Colors.white,
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.all(6),
                                  child: Text(
                                    item.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
            if (more)
              TextButton(
                onPressed: busy ? null : () => load(),
                child: const Text('Carregar mais'),
              ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: busy
                    ? null
                    : () => Navigator.pop(context, selection),
                child: const Text('Usar seleção'),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _CaptionTemplates extends StatefulWidget {
  const _CaptionTemplates({
    required this.backend,
    required this.session,
    required this.brand,
    required this.name,
    required this.current,
  });
  final InstagramTemplateBackend? backend;
  final Session? session;
  final String brand, name, current;
  @override
  State<_CaptionTemplates> createState() => _CaptionTemplatesState();
}

class _CaptionTemplatesState extends State<_CaptionTemplates> {
  List<CaptionTemplate> custom = [];
  final label = TextEditingController();
  bool busy = false, available = false;
  String? error;
  ComposerMap? pending;
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    label.dispose();
    super.dispose();
  }

  Future<void> load() async {
    if (widget.backend == null || widget.session == null) return;
    setState(() => busy = true);
    try {
      final result = await widget.backend!.templates(
        widget.session!,
        widget.brand,
      );
      if (mounted)
        setState(() {
          custom = result;
          available = true;
          error = null;
        });
    } catch (_) {
      if (mounted)
        setState(
          () => error =
              'Modelos salvos indisponíveis. Os modelos padrão continuam acessíveis.',
        );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> save() async {
    if (busy || !available || widget.current.trim().isEmpty) return;
    pending ??= {
      'operation_id': composerOperation(),
      'label': label.text.trim().isEmpty ? 'Meu modelo' : label.text.trim(),
      'body': widget.current.trim(),
    };
    setState(() => busy = true);
    try {
      await widget.backend!.saveTemplate(
        widget.session!,
        widget.brand,
        pending!,
      );
      if (!mounted) return;
      pending = null;
      label.clear();
      setState(() => busy = false);
      await load();
    } catch (e) {
      if (!mounted) return;
      final status = e is ApiFailure ? e.status : null;
      if (status != null && [400, 403, 409].contains(status)) pending = null;
      setState(
        () => error = pending == null
            ? e.toString()
            : 'Salvamento não confirmado. Repita para recuperar.',
      );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> delete(CaptionTemplate t) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Excluir modelo?'),
        content: Text(t.label),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || busy) return;
    setState(() => busy = true);
    try {
      await widget.backend!.deleteTemplate(widget.session!, widget.brand, t);
      if (!mounted) return;
      setState(() => busy = false);
      await load();
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SizedBox(
      height: MediaQuery.sizeOf(context).height * .78,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Modelos de legenda',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
            ),
            const Text(
              'Use um modelo ou guarde uma legenda para reutilizar.',
              style: TextStyle(color: muted, fontSize: 12),
            ),
            if (available && widget.current.trim().isNotEmpty) ...[
              const SizedBox(height: 10),
              TextField(
                controller: label,
                readOnly: pending != null,
                decoration: const InputDecoration(labelText: 'Nome do modelo'),
                maxLength: 120,
              ),
              OutlinedButton.icon(
                onPressed: busy ? null : save,
                icon: const Icon(Icons.bookmark_add_outlined),
                label: Text(
                  pending == null ? 'Salvar legenda atual' : 'Recuperar modelo',
                ),
              ),
            ],
            if (error != null)
              Text(
                error!,
                style: const TextStyle(color: Colors.deepOrange, fontSize: 11),
              ),
            if (busy) const LinearProgressIndicator(),
            const SizedBox(height: 8),
            Expanded(
              child: ListView(
                children: [
                  if (custom.isNotEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 5),
                      child: Text(
                        'Meus modelos',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  for (final t in [...custom, ...builtInCaptions])
                    Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    t.label,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                if (t.custom)
                                  IconButton(
                                    tooltip: 'Excluir modelo',
                                    onPressed: busy ? null : () => delete(t),
                                    icon: const Icon(
                                      Icons.delete_outline,
                                      size: 18,
                                    ),
                                  ),
                              ],
                            ),
                            Text(
                              t.forBrand(widget.name),
                              maxLines: 4,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                color: muted,
                              ),
                            ),
                            Row(
                              children: [
                                TextButton(
                                  onPressed: () => Navigator.pop(context, (
                                    t.forBrand(widget.name),
                                    false,
                                  )),
                                  child: const Text('Usar'),
                                ),
                                TextButton(
                                  onPressed: () => Navigator.pop(context, (
                                    t.forBrand(widget.name),
                                    true,
                                  )),
                                  child: const Text('Anexar'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
