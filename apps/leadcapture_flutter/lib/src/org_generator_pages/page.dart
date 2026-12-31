import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:file_selector/file_selector.dart' as fs;
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../backend.dart';
import '../workspace/api.dart';
import '../workspace/desktop_navigation.dart';
import 'api.dart';
import 'plan.dart';
import 'marker.dart';

class OrgGeneratorPagesPage extends StatefulWidget {
  const OrgGeneratorPagesPage({
    super.key,
    required this.session,
    required this.workspace,
    required this.toolPath,
    required this.onLogout,
    this.api,
    this.pendingStore = const SecureGeneratorPendingStore(),
  });
  final Session session;
  final WorkspaceBackend workspace;
  final String toolPath;
  final VoidCallback onLogout;
  final GeneratorStudioBackend? api;
  final GeneratorPendingStore pendingStore;
  @override
  State<OrgGeneratorPagesPage> createState() => _OrgGeneratorPagesPageState();
}

class _OrgGeneratorPagesPageState extends State<OrgGeneratorPagesPage> {
  late final GeneratorStudioBackend api =
      widget.api ?? HttpGeneratorStudioBackend();
  String get kind => widget.toolPath == '/video-studio' ? 'video' : 'image';
  bool get video => kind == 'video';
  String get title => video ? 'Video Studio' : 'Studio avançado';
  BrandChoice? brand;
  WorkspaceAccess? access;
  List<BrandChoice> brands = [];
  StudioSnapshot? snapshot;
  JsonMap? plan, pending;
  StudioDraft? active;
  final Map<String, Uint8List> images = {};
  final Set<String> invalidRefs = {};
  String? error, notice;
  bool loading = true, saving = false, referenceLoading = false, dirty = false;
  int epoch = 0, edit = 0, tab = 0, mobile = 0;
  double time = 0;
  Timer? ticker;
  String get pendingScope => '${widget.session.user['id']}|${brand!.id}|$kind';
  bool get busy => loading || saving || referenceLoading || exporting;
  bool exporting = false;
  final artworkKey = GlobalKey();
  final mainScroll = ScrollController();
  bool get canExport =>
      kIsWeb ||
      [
        TargetPlatform.linux,
        TargetPlatform.macOS,
        TargetPlatform.windows,
      ].contains(defaultTargetPlatform);
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    ticker?.cancel();
    mainScroll.dispose();
    super.dispose();
  }

  Future<void> load([BrandChoice? selected]) async {
    final e = ++epoch;
    ticker?.cancel();
    ticker = null;
    setState(() {
      loading = true;
      error = null;
      notice = null;
      brand = null;
      access = null;
      snapshot = null;
      plan = null;
      pending = null;
      active = null;
      images.clear();
      invalidRefs.clear();
      dirty = false;
      referenceLoading = false;
      time = 0;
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
      final a = await widget.workspace.access(widget.session, chosen.id);
      if (!mounted || e != epoch) return;
      setState(() {
        brand = chosen;
        access = a;
      });
      if (!a.brandActive ||
          a.maintenance ||
          a.modules[video ? 'video_studio' : 'ai_creatives'] != true) {
        throw const ApiFailure(
          'Este studio não está disponível para a organização.',
        );
      }
      final d = await api.list(widget.session, chosen.id, kind);
      if (!mounted || e != epoch) return;
      JsonMap? stored;
      if (widget.session.user['id'] != null) {
        try {
          stored = await widget.pendingStore.read(pendingScope);
        } catch (_) {
          if (mounted && e == epoch) {
            setState(
              () => notice =
                  'Recuperação local indisponível. Não envie novas operações sem confirmar o marcador.',
            );
          }
        }
      }
      if (!mounted || e != epoch) return;
      setState(() {
        snapshot = d;
        plan = emptyPlan(kind, d.brand);
        edit++;
        mobile = 0;
        tab = 0;
        if (stored != null) {
          if (validPending(stored, kind)) {
            pending = stored;
            plan = clonePlan(object(stored['plan']));
            notice =
                'Há uma confirmação pendente. Retome o mesmo recibo; não será criado outro rascunho.';
          } else {
            notice = 'Marcador local inválido. Não foi carregado.';
          }
        }
      });
      await hydrateRefs(e);
    } on ApiFailure catch (e2) {
      if (mounted && epoch == e) setState(() => error = e2.message);
    } catch (_) {
      if (mounted && epoch == e) {
        setState(() => error = 'Não foi possível carregar o studio.');
      }
    } finally {
      if (mounted && epoch == e) setState(() => loading = false);
    }
  }

  Future<void> hydrateRefs(int e) async {
    for (final r in objects(plan?['references'])) {
      try {
        final x = await api.reference(
          widget.session,
          brand!.id,
          kind,
          str(r['id']),
        );
        if (!mounted || epoch != e) return;
        setState(() {
          if (x.sha256 == r['sha256']) {
            images[x.id] = x.bytes;
          } else {
            invalidRefs.add(x.id);
          }
        });
      } catch (_) {
        if (mounted && epoch == e) {
          setState(() => invalidRefs.add(str(r['id'])));
        }
      }
    }
  }

  Future<bool> canLeave() async {
    if (saving || referenceLoading) return false;
    if (pending != null) {
      // A persisted receipt can be replayed on returning. Never discard it.
      return await showDialog<bool>(
            context: context,
            builder: (c) => AlertDialog(
              title: const Text('Confirmação pendente'),
              content: const Text(
                'O envio será recuperável ao retornar. Não há cobrança.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(c, false),
                  child: const Text('Ficar'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(c, true),
                  child: const Text('Voltar depois'),
                ),
              ],
            ),
          ) ??
          false;
    }
    if (!dirty) return true;
    return await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('Descartar edição não salva?'),
            content: const Text('Os rascunhos privados permanecerão intactos.'),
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
        ) ??
        false;
  }

  Future<void> navigate(String path) async {
    await openDesktopDestination(
      context,
      path: path,
      currentPath: widget.toolPath,
      session: widget.session,
      access: access,
      enabled: !busy,
      confirmLeave: canLeave,
    );
  }

  Future<void> chooseBrand() async {
    if (!await canLeave() || !mounted) return;
    final selected = await showModalBottomSheet<BrandChoice>(
      context: context,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(
              title: Text('Organizações'),
              subtitle: Text('Escolha o espaço de trabalho'),
            ),
            for (final b in brands.where((x) => x.available))
              ListTile(
                leading: const Icon(Icons.business_outlined),
                title: Text(b.name),
                trailing: b.id == brand?.id ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(c, b),
              ),
          ],
        ),
      ),
    );
    if (selected != null && mounted && selected.id != brand?.id) {
      await load(selected);
    }
  }

  void change(String key, dynamic value) {
    if (pending != null || saving || plan == null) return;
    setState(() {
      plan![key] = value;
      dirty = true;
      notice = null;
    });
  }

  void changeScene(int index, String key, dynamic value) {
    if (pending != null || saving) return;
    final scenes = objects(plan!['scenes']);
    scenes[index][key] = value;
    change('scenes', scenes);
    if (time > planSeconds(plan!)) setState(() => time = 0);
  }

  Future<void> openDraft(StudioDraft? d) async {
    if (pending != null || !await canLeave() || !mounted) return;
    final e = ++epoch;
    ticker?.cancel();
    ticker = null;
    setState(() {
      plan = d == null ? emptyPlan(kind, snapshot!.brand) : clonePlan(d.plan);
      active = d;
      edit++;
      tab = 0;
      mobile = 0;
      time = 0;
      images.clear();
      invalidRefs.clear();
      dirty = false;
      notice = d == null ? null : 'Rascunho privado · revisão ${d.revision}';
      referenceLoading = true;
    });
    await hydrateRefs(e);
    if (mounted && epoch == e) setState(() => referenceLoading = false);
  }

  Future<void> save() async {
    if (busy || brand == null || plan == null) return;
    if (widget.session.user['id'] == null) {
      setState(() => notice = 'Identidade do proprietário não confirmada.');
      return;
    }
    if (pending == null) {
      final issue =
          validatePlan(plan!, kind) ??
          (isGeneratorPlan(plan!, kind)
              ? null
              : 'Revise a paleta, as referências e os campos do plano.');
      if (issue != null || invalidRefs.isNotEmpty) {
        setState(
          () => notice =
              issue ?? 'Remova ou recupere as referências indisponíveis.',
        );
        return;
      }
    }
    setState(() => saving = true);
    final e = epoch;
    try {
      if (pending == null) {
        final ownerScope = pendingScope;
        // Read before write so a separate earlier receipt is not silently replaced.
        final existing = await widget.pendingStore.read(ownerScope);
        if (existing != null) {
          if (!validPending(existing, kind)) {
            throw const FormatException('Marcador anterior inválido.');
          }
          if (mounted && epoch == e) {
            setState(() {
              pending = existing;
              plan = clonePlan(object(existing['plan']));
              notice =
                  'Operação anterior recuperada. Confirme novamente o mesmo recibo.';
              edit++;
            });
          }
          return;
        }
        final body = <String, dynamic>{
          'id': active?.id,
          'revision': active?.revision ?? 0,
          'operation_id': operationId(),
          'plan': clonePlan(plan!),
        };
        await widget.pendingStore.write(ownerScope, body);
        if (!mounted || epoch != e) return;
        setState(() => pending = body);
      }
      final body = pending!;
      final d = await api.save(widget.session, brand!.id, kind, body);
      await widget.pendingStore.clear(pendingScope);
      if (!mounted || epoch != e) return;
      final list = snapshot!.drafts;
      list.removeWhere((v) => v.id == d.id);
      list.insert(0, d);
      setState(() {
        active = d;
        plan = clonePlan(d.plan);
        pending = null;
        dirty = false;
        notice = 'Rascunho privado salvo · revisão ${d.revision}';
        edit++;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Rascunho privado salvo · revisão ${d.revision}'),
        ),
      );
    } on ApiFailure catch (x) {
      // A confirmed 4xx is a terminal no-write response. Network/5xx remains replayable.
      if ((x.status ?? 0) >= 400 &&
          (x.status ?? 0) < 500 &&
          x.status != 401 &&
          x.status != 403) {
        try {
          await widget.pendingStore.clear(pendingScope);
          if (mounted && epoch == e) setState(() => pending = null);
        } catch (_) {}
      }
      if (mounted && epoch == e) setState(() => notice = x.message);
    } catch (_) {
      if (mounted && epoch == e) {
        setState(
          () => notice = pending == null
              ? 'Não foi possível registrar a operação local. Não houve novo envio.'
              : 'Confirmação não recebida. Retome a mesma operação.',
        );
      }
    } finally {
      if (mounted && epoch == e) setState(() => saving = false);
    }
  }

  Future<void> addReference() async {
    if (busy || pending != null || plan == null) return;
    final refs = objects(plan!['references']);
    if (refs.length >= (video ? 1 : 5)) {
      setState(() => notice = 'Limite de referências atingido.');
      return;
    }
    final available = snapshot!.references
        .where((r) => !refs.any((x) => x['id'] == r.id))
        .toList();
    final selected = await showModalBottomSheet<StudioReference>(
      context: context,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(c).height * .7,
          ),
          child: ListView(
            shrinkWrap: true,
            children: [
              const ListTile(
                title: Text('Referências verificadas'),
                subtitle: Text('Galeria privada ou capa ativa do catálogo'),
              ),
              if (available.isEmpty)
                const ListTile(
                  title: Text('Nenhuma imagem disponível.'),
                  subtitle: Text(
                    'Use a Galeria para adicionar uma referência, depois atualize.',
                  ),
                ),
              for (final x in available)
                ListTile(
                  leading: Icon(
                    x.source == 'private'
                        ? Icons.lock_outline
                        : Icons.inventory_2_outlined,
                  ),
                  title: Text(x.name),
                  subtitle: Text(
                    x.source == 'private' ? 'Galeria privada' : 'Catálogo',
                  ),
                  onTap: () => Navigator.pop(c, x),
                ),
            ],
          ),
        ),
      ),
    );
    if (selected == null || !mounted) return;
    final e = epoch;
    setState(() => referenceLoading = true);
    try {
      final v = await api.reference(
        widget.session,
        brand!.id,
        kind,
        selected.id,
      );
      if (!mounted || epoch != e) return;
      setState(() {
        images[v.id] = v.bytes;
        plan!['references'] = [
          ...refs,
          {
            'id': v.id,
            'sha256': v.sha256,
            'role': video ? 'reference' : 'product',
          },
        ];
        dirty = true;
        notice = null;
      });
    } catch (_) {
      if (mounted && epoch == e) {
        setState(() => notice = 'Não foi possível validar esta referência.');
      }
    } finally {
      if (mounted && epoch == e) setState(() => referenceLoading = false);
    }
  }

  void removeReference(String id) {
    images.remove(id);
    invalidRefs.remove(id);
    change(
      'references',
      objects(plan!['references']).where((x) => x['id'] != id).toList(),
    );
  }

  Future<void> exportPreview() async {
    if (!canExport || busy || plan == null || pending != null) return;
    if (invalidRefs.isNotEmpty) {
      setState(
        () => notice =
            'Há referências alteradas ou indisponíveis. Revise antes de exportar.',
      );
      return;
    }
    final e = epoch;
    setState(() => exporting = true);
    try {
      final filename = video
          ? 'LeadCapture-storyboard-manual.json'
          : 'LeadCapture-previa-manual.png';
      Uint8List bytes;
      if (video) {
        // Share only the manual narrative, not private reference IDs or digests.
        bytes = Uint8List.fromList(
          utf8.encode(
            const JsonEncoder.withIndent('  ').convert({
              'type': 'manual_storyboard',
              'title': plan!['title'],
              'format': plan!['format'],
              'template': plan!['template'],
              'duration_seconds': planSeconds(plan!),
              'scenes': plan!['scenes'],
              'rendered': false,
              'charged_credits': 0,
            }),
          ),
        );
      } else {
        for (final data in images.values) {
          if (!mounted || e != epoch) return;
          var invalid = false;
          await precacheImage(
            MemoryImage(data),
            context,
            onError: (_, __) => invalid = true,
          );
          if (invalid) throw const FormatException('Referência inválida.');
        }
        if (!mounted || e != epoch) return;
        await WidgetsBinding.instance.endOfFrame;
        final boundary = artworkKey.currentContext?.findRenderObject();
        if (boundary is! RenderRepaintBoundary || boundary.debugNeedsPaint) {
          throw const FormatException('Prévia indisponível.');
        }
        final format = str(plan!['format']),
            width = format == '16:9' ? 1920 : 1080;
        final img = await boundary.toImage(
          pixelRatio: width / boundary.size.width,
        );
        try {
          final data = await img.toByteData(format: ui.ImageByteFormat.png);
          if (data == null) throw const FormatException('Prévia indisponível.');
          bytes = data.buffer.asUint8List();
        } finally {
          img.dispose();
        }
      }
      final file = fs.XFile.fromData(
        bytes,
        name: filename,
        mimeType: video ? 'application/json' : 'image/png',
        length: bytes.length,
      );
      if (kIsWeb) {
        await file.saveTo(filename);
      } else {
        final loc = await fs.getSaveLocation(suggestedName: filename);
        if (loc == null || !mounted || e != epoch) return;
        await file.saveTo(loc.path);
      }
      if (mounted && e == epoch) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Arquivo manual entregue ao sistema.')),
        );
      }
    } catch (_) {
      if (mounted && e == epoch) {
        setState(
          () =>
              notice = 'Não foi possível exportar a prévia neste dispositivo.',
        );
      }
    } finally {
      if (mounted && e == epoch) setState(() => exporting = false);
    }
  }

  void play() {
    if (ticker != null) {
      ticker?.cancel();
      setState(() => ticker = null);
      return;
    }
    if (planSeconds(plan!) <= 0) return;
    if (time >= planSeconds(plan!)) time = 0;
    setState(
      () => ticker = Timer.periodic(const Duration(milliseconds: 100), (t) {
        if (!mounted) {
          t.cancel();
          return;
        }
        setState(() {
          time = math.min(time + .1, planSeconds(plan!).toDouble());
          if (time >= planSeconds(plan!)) {
            t.cancel();
            ticker = null;
          }
        });
      }),
    );
  }

  Widget box(
    Widget child, {
    Color color = Colors.white,
    EdgeInsets padding = const EdgeInsets.all(18),
  }) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: const Color(0xffdce4dc)),
    ),
    child: child,
  );
  Widget cap(String text) => Text(
    text,
    style: const TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w800,
      letterSpacing: 1.1,
      color: Color(0xff607268),
    ),
  );
  Widget heading(String title, String description) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        style: const TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w800,
          color: studioForest,
        ),
      ),
      const SizedBox(height: 4),
      Text(
        description,
        style: const TextStyle(fontSize: 13, color: Color(0xff53675e)),
      ),
    ],
  );
  Widget label(String label, Widget child) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 7),
        child,
      ],
    ),
  );
  bool get editable => !busy && pending == null;
  Widget textField(
    String labelText,
    String key, {
    int max = 90,
    int lines = 1,
  }) => label(
    labelText,
    TextFormField(
      key: ValueKey('form-$edit-$key'),
      initialValue: str(plan![key]),
      enabled: editable,
      maxLength: max,
      maxLines: lines,
      onChanged: (v) => change(key, v),
      decoration: InputDecoration(
        hintText: labelText,
        counterText: '',
        filled: true,
        fillColor: studioBg,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
      ),
    ),
  );
  Widget choices(String labelText, String key, Map<String, String> options) =>
      label(
        labelText,
        Wrap(
          spacing: 8,
          runSpacing: 7,
          children: [
            for (final o in options.entries)
              ChoiceChip(
                label: Text(o.value),
                selected: plan![key] == o.key,
                onSelected: editable
                    ? (yes) {
                        if (yes) change(key, o.key);
                      }
                    : null,
              ),
          ],
        ),
      );
  Widget colorField(String labelText, String key) => label(
    labelText,
    Row(
      children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: studioColor(plan![key], studioForest),
            shape: BoxShape.circle,
            border: Border.all(color: Colors.black12),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: TextFormField(
            key: ValueKey('color-$edit-$key'),
            initialValue: str(plan![key]),
            enabled: editable,
            maxLength: 7,
            onChanged: (v) => change(key, v),
            decoration: InputDecoration(
              counterText: '',
              hintText: '#RRGGBB',
              filled: true,
              fillColor: studioBg,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
      ],
    ),
  );
  Widget slider(String name, String key, int min, int max) => label(
    '$name · ${plan![key]}%',
    Slider(
      value: (plan![key] as num).toDouble().clamp(
        min.toDouble(),
        max.toDouble(),
      ),
      min: min.toDouble(),
      max: max.toDouble(),
      divisions: max - min,
      onChanged: editable ? (v) => change(key, v.round()) : null,
    ),
  );
  Widget references() {
    final refs = objects(plan!['references']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        heading(
          'Fontes visuais',
          video
              ? 'Use uma imagem privada como referência do storyboard.'
              : 'Organize produto, inspiração, cenário ou logomarca.',
        ),
        const SizedBox(height: 14),
        if (refs.isEmpty)
          box(
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: Column(
                children: [
                  Icon(
                    Icons.add_photo_alternate_outlined,
                    size: 34,
                    color: studioForest,
                  ),
                  SizedBox(height: 8),
                  Text(
                    'Nenhuma fonte selecionada',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    'Adicione pela biblioteca da organização.',
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
            color: studioBg,
          ),
        for (final ref in refs)
          Padding(
            padding: const EdgeInsets.only(bottom: 9),
            child: box(
              Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(9),
                    child: images[str(ref['id'])] != null
                        ? Image.memory(
                            images[str(ref['id'])]!,
                            width: 58,
                            height: 58,
                            fit: BoxFit.cover,
                          )
                        : Container(
                            width: 58,
                            height: 58,
                            color: studioBg,
                            child: const Icon(Icons.broken_image_outlined),
                          ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          snapshot!.references
                                  .where((r) => r.id == ref['id'])
                                  .firstOrNull
                                  ?.name ??
                              'Referência salva',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        if (invalidRefs.contains(ref['id']))
                          const Text(
                            'Indisponível ou alterada',
                            style: TextStyle(color: Colors.red),
                          ),
                        if (!video)
                          DropdownButton<String>(
                            isExpanded: true,
                            value: roles.containsKey(ref['role'])
                                ? str(ref['role'])
                                : 'product',
                            items: [
                              for (final r in roles.entries)
                                DropdownMenuItem(
                                  value: r.key,
                                  child: Text(r.value),
                                ),
                            ],
                            onChanged: editable
                                ? (value) {
                                    if (value == null) return;
                                    final next = objects(plan!['references']);
                                    for (final r in next) {
                                      if (r['id'] == ref['id']) {
                                        r['role'] = value;
                                      } else if ([
                                            'logo',
                                            'background',
                                          ].contains(value) &&
                                          r['role'] == value) {
                                        r['role'] = 'reference';
                                      }
                                    }
                                    change('references', next);
                                  }
                                : null,
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: editable
                        ? () => removeReference(str(ref['id']))
                        : null,
                    tooltip: 'Remover referência',
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              padding: const EdgeInsets.all(10),
            ),
          ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: editable ? addReference : null,
          icon: const Icon(Icons.add),
          label: Text('Adicionar referência · ${refs.length}/${video ? 1 : 5}'),
        ),
        TextButton.icon(
          onPressed: busy ? null : () => navigate('/galeria'),
          icon: const Icon(Icons.photo_library_outlined),
          label: const Text('Abrir galeria'),
        ),
      ],
    );
  }

  Widget direction() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        heading(
          video ? 'Direção do vídeo' : 'Direção criativa',
          video
              ? 'Defina uma narrativa manual e a composição.'
              : 'Prepare mensagem, público e visual antes de qualquer geração.',
        ),
        const SizedBox(height: 16),
        textField('Nome do rascunho', 'title'),
        choices('Modelo', 'template', video ? videoTemplates : imageTemplates),
        choices('Formato', 'format', {
          '1:1': 'Quadrado',
          '9:16': 'Vertical',
          '4:5': 'Feed',
          '16:9': 'Paisagem',
        }),
        if (video)
          choices('Modalidade futura', 'mode', videoModes)
        else ...[
          choices('Objetivo', 'objective', {
            'sale': 'Vender',
            'launch': 'Lançar',
            'brand': 'Valorizar',
            'desire': 'Desejo',
            'discount': 'Oferta',
            'ecommerce': 'E-commerce',
          }),
          choices('Estilo', 'style', {
            'luxury': 'Luxo',
            'minimal': 'Minimalista',
            'promo': 'Promocional',
            '3d': '3D realista',
          }),
          choices('Tom', 'tone', {
            'premium': 'Premium',
            'direct': 'Direto',
            'minimal': 'Sofisticado',
            'popular': 'Popular',
            'technical': 'Técnico',
          }),
          textField('Público', 'audience', max: 200),
          textField('Oferta real (opcional)', 'offer', max: 180),
        ],
        textField(
          video ? 'Briefing da narrativa' : 'Direção / prompt visual',
          'prompt',
          max: 1200,
          lines: 3,
        ),
        if (video &&
            plan!['mode'] == 'image-to-video' &&
            objects(plan!['references']).isEmpty)
          const Text(
            'Para geração futura, selecione uma imagem em Fontes.',
            style: TextStyle(color: Colors.brown),
          ),
        if (video && plan!['mode'] == 'video-to-video')
          const Text(
            'A ingestão privada de vídeos não está homologada. O planejamento permanece manual.',
            style: TextStyle(color: Colors.brown),
          ),
      ],
    );
  }

  Widget copySection() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      heading(
        'Mensagem da peça',
        'Texto editorial editável, sem inventar desconto ou prova social.',
      ),
      const SizedBox(height: 16),
      textField('Headline', 'headline'),
      textField('Subtítulo', 'subheadline', max: 160, lines: 2),
      textField('Chamada para ação', 'cta', max: 40),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Mostrar texto'),
        value: plan!['with_text'] == true,
        onChanged: editable ? (v) => change('with_text', v) : null,
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Sobreposição editável'),
        subtitle: const Text('Exibir camada de texto para planejamento'),
        value: plan!['overlay'] == true,
        onChanged: editable ? (v) => change('overlay', v) : null,
      ),
      choices('Tipografia', 'font', fonts),
      slider('Posição horizontal', 'text_x', 0, 80),
      slider('Posição vertical', 'text_y', 0, 80),
    ],
  );
  Widget brandSection() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      heading(
        'Identidade da peça',
        'Paleta e regras valem apenas para este rascunho privado.',
      ),
      const SizedBox(height: 16),
      colorField('Primária', 'primary'),
      colorField('Secundária', 'secondary'),
      if (!video) ...[
        colorField('Texto', 'text_color'),
        colorField('Fundo do CTA', 'cta_color'),
        colorField('Texto do CTA', 'cta_text_color'),
        choices('Variação da logomarca', 'logo_variant', {
          'original': 'Original',
          'light': 'Clara',
          'dark': 'Escura',
        }),
        slider('Logo horizontal', 'logo_x', 0, 80),
        slider('Logo vertical', 'logo_y', 0, 80),
        slider('Tamanho do logo', 'logo_size', 5, 20),
        slider('Opacidade do logo', 'logo_opacity', 0, 100),
        textField('Regras de marca', 'rules', max: 240, lines: 3),
        label(
          'Variações futuras',
          Wrap(
            spacing: 8,
            children: [
              for (final n in [1, 2, 3, 4])
                ChoiceChip(
                  label: Text('$n'),
                  selected: plan!['variations'] == n,
                  onSelected: editable
                      ? (v) {
                          if (v) change('variations', n);
                        }
                      : null,
                ),
            ],
          ),
        ),
      ],
    ],
  );
  Widget scenesEditor() {
    final scenes = objects(plan!['scenes']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        heading(
          'Linha do tempo',
          'Edite texto, duração, transição e ordem das cenas. Até 120 segundos.',
        ),
        const SizedBox(height: 12),
        for (var i = 0; i < scenes.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: box(
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: studioBg,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '${i + 1}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            color: studioForest,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Cena ${i + 1} · ${scenes[i]['seconds']}s',
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Mover para cima',
                        onPressed: editable && i > 0
                            ? () {
                                final n = objects(plan!['scenes']);
                                final s = n.removeAt(i);
                                n.insert(i - 1, s);
                                change('scenes', n);
                                setState(() => edit++);
                              }
                            : null,
                        icon: const Icon(Icons.arrow_upward, size: 19),
                      ),
                      IconButton(
                        tooltip: 'Remover cena',
                        onPressed: editable && scenes.length > 1
                            ? () {
                                final n = objects(plan!['scenes']);
                                n.removeAt(i);
                                change('scenes', n);
                                setState(() {
                                  edit++;
                                  time = 0;
                                });
                              }
                            : null,
                        icon: const Icon(Icons.delete_outline, size: 20),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    key: ValueKey('$edit-scene-$i-title'),
                    initialValue: str(scenes[i]['title']),
                    maxLength: 60,
                    enabled: editable,
                    onChanged: (v) => changeScene(i, 'title', v),
                    decoration: const InputDecoration(
                      labelText: 'Título',
                      counterText: '',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    key: ValueKey('$edit-scene-$i-caption'),
                    initialValue: str(scenes[i]['caption']),
                    maxLength: 120,
                    maxLines: 2,
                    enabled: editable,
                    onChanged: (v) => changeScene(i, 'caption', v),
                    decoration: const InputDecoration(
                      labelText: 'Texto em tela',
                      counterText: '',
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Duração: ${scenes[i]['seconds']}s',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  Slider(
                    min: 1,
                    max: 30,
                    divisions: 29,
                    value: (scenes[i]['seconds'] as num).toDouble(),
                    onChanged: editable
                        ? (v) => changeScene(i, 'seconds', v.round())
                        : null,
                  ),
                  DropdownButtonFormField<String>(
                    key: ValueKey('$edit-scene-$i-transition'),
                    initialValue: str(scenes[i]['transition']),
                    decoration: const InputDecoration(
                      labelText: 'Transição planejada',
                    ),
                    items: [
                      for (final t in transitions.entries)
                        DropdownMenuItem(value: t.key, child: Text(t.value)),
                    ],
                    onChanged: editable
                        ? (v) {
                            if (v != null) changeScene(i, 'transition', v);
                          }
                        : null,
                  ),
                ],
              ),
              color: studioBg,
              padding: const EdgeInsets.all(12),
            ),
          ),
        OutlinedButton.icon(
          onPressed: editable && scenes.length < 8 && planSeconds(plan!) < 120
              ? () {
                  change('scenes', [
                    ...scenes,
                    {
                      'title': 'Nova cena',
                      'caption': '',
                      'seconds': math.min(4, 120 - planSeconds(plan!)),
                      'transition': 'cut',
                    },
                  ]);
                  setState(() => edit++);
                }
              : null,
          label: const Text('Adicionar cena'),
          icon: const Icon(Icons.add),
        ),
      ],
    );
  }

  Widget summary() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      heading(
        'Revisão do rascunho',
        'Salve o plano privado antes de retomar a edição.',
      ),
      const SizedBox(height: 13),
      for (final entry in <String, String>{
        'Formato': str(plan!['format']),
        'Referências': '${objects(plan!['references']).length}',
        if (video) 'Duração': '${planSeconds(plan!)}s',
        if (!video) 'Variações': '${plan!['variations']}',
        'Provedor global': 'Atlas Cloud',
        'Preço real': 'Não confirmado',
        'Execução': 'Bloqueada',
      }.entries)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(entry.key),
              Flexible(
                child: Text(
                  entry.value,
                  textAlign: TextAlign.end,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
      const SizedBox(height: 14),
      box(
        const Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.lock_outline, color: studioForest),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                'Nenhuma geração, cobrança, envio ou publicação será realizada. A prévia manual não é uma mídia gerada.',
              ),
            ),
          ],
        ),
        color: studioBg,
      ),
      const SizedBox(height: 12),
      FilledButton.icon(
        onPressed: busy ? null : save,
        icon: const Icon(Icons.save_outlined),
        label: Text(
          pending != null ? 'Recuperar confirmação' : 'Salvar rascunho privado',
        ),
      ),
    ],
  );
  List<String> get sections => video
      ? ['Direção', 'Fontes', 'Cenas', 'Marca', 'Revisão']
      : ['Fontes', 'Direção', 'Copy', 'Marca', 'Revisão'];
  Widget editor() => box(
    Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var i = 0; i < sections.length; i++)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(sections[i]),
                    selected: tab == i,
                    onSelected: (v) {
                      if (v) setState(() => tab = i);
                    },
                  ),
                ),
            ],
          ),
        ),
        const Divider(height: 26),
        if (video) ...[
          switch (tab) {
            0 => direction(),
            1 => references(),
            2 => scenesEditor(),
            3 => brandSection(),
            _ => summary(),
          },
        ] else ...[
          switch (tab) {
            0 => references(),
            1 => direction(),
            2 => copySection(),
            3 => brandSection(),
            _ => summary(),
          },
        ],
      ],
    ),
  );
  Widget artwork() {
    final p = plan!;
    final format = str(p['format'], '1:1'), ratio = ratios[format] ?? 1;
    final primary = studioColor(p['primary'], studioForest),
        secondary = studioColor(p['secondary'], studioGold);
    final scene = video && objects(p['scenes']).isNotEmpty
        ? objects(p['scenes'])[sceneAt(p, time)]
        : null;
    final refs = objects(p['references']);
    Uint8List? roleImage(String r) {
      final x = refs.where((x) => x['role'] == r).firstOrNull;
      return x == null ? null : images[str(x['id'])];
    }

    final image = video
        ? roleImage('reference')
        : roleImage('product') ?? roleImage('reference');
    final bg = roleImage('background'), logo = roleImage('logo');
    return LayoutBuilder(
      builder: (c, b) {
        final maxWidth = math.min(b.maxWidth, ratio < 1 ? 244.0 : 550.0),
            w = maxWidth,
            h = w / ratio;
        return Center(
          child: RepaintBoundary(
            key: artworkKey,
            child: Container(
              width: w,
              height: h,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: primary,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (bg != null)
                    Image.memory(bg, fit: BoxFit.cover)
                  else
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            primary,
                            Color.lerp(primary, secondary, .20)!,
                            primary,
                          ],
                        ),
                      ),
                    ),
                  Positioned(
                    right: -w * .12,
                    top: -w * .12,
                    child: Container(
                      width: w * .56,
                      height: w * .56,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: secondary.withValues(alpha: .45),
                          width: 1,
                        ),
                      ),
                    ),
                  ),
                  if (image != null)
                    Positioned(
                      top: h * .16,
                      left: w * .15,
                      right: w * .15,
                      height: h * .47,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Image.memory(image, fit: BoxFit.contain),
                      ),
                    ),
                  if (image == null)
                    Positioned(
                      top: h * .19,
                      left: 0,
                      right: 0,
                      child: Center(
                        child: Container(
                          width: math.min(w * .32, h * .32),
                          height: math.min(w * .32, h * .32),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: secondary.withValues(alpha: .15),
                            border: Border.all(
                              color: secondary.withValues(alpha: .6),
                            ),
                          ),
                          child: Icon(
                            video
                                ? Icons.movie_creation_outlined
                                : Icons.auto_awesome_outlined,
                            size: math.min(w * .13, h * .13),
                            color: secondary,
                          ),
                        ),
                      ),
                    ),
                  if (logo != null && !video)
                    Positioned(
                      left: w * (p['logo_x'] as num) / 100,
                      top: h * (p['logo_y'] as num) / 100,
                      width: w * (p['logo_size'] as num) / 100,
                      height: h * .18,
                      child: Opacity(
                        opacity: (p['logo_opacity'] as num) / 100,
                        child: Image.memory(
                          logo,
                          fit: BoxFit.contain,
                          color: p['logo_variant'] == 'light'
                              ? Colors.white
                              : p['logo_variant'] == 'dark'
                              ? Colors.black
                              : null,
                          colorBlendMode: BlendMode.srcIn,
                        ),
                      ),
                    ),
                  if (video || p['with_text'] == true || p['overlay'] == true)
                    Positioned(
                      left: w * (video ? .08 : (p['text_x'] as num) / 100),
                      top: h * (video ? .52 : (p['text_y'] as num) / 100),
                      right: 8,
                      bottom: 4,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Flexible(
                            child: Text(
                              video ? str(scene?['title']) : str(p['headline']),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: math.min(w * .062, h * .12),
                                color: video
                                    ? Colors.white
                                    : studioColor(
                                        p['text_color'],
                                        Colors.white,
                                      ),
                                fontWeight: FontWeight.w800,
                                fontFamily: p['font'] == 'serif'
                                    ? 'serif'
                                    : p['font'] == 'mono'
                                    ? 'monospace'
                                    : null,
                              ),
                            ),
                          ),
                          if (video || str(p['subheadline']).isNotEmpty)
                            Flexible(
                              child: Text(
                                video
                                    ? str(scene?['caption'])
                                    : str(p['subheadline']),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: math.max(
                                    9,
                                    math.min(w * .035, h * .06),
                                  ),
                                  color: video
                                      ? Colors.white70
                                      : studioColor(
                                          p['text_color'],
                                          Colors.white,
                                        ).withValues(alpha: .8),
                                ),
                              ),
                            ),
                          if (!video && str(p['cta']).isNotEmpty)
                            Flexible(
                              child: Container(
                                margin: const EdgeInsets.only(top: 3),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: studioColor(p['cta_color'], secondary),
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                child: Text(
                                  str(p['cta']),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: math.max(
                                      8,
                                      math.min(w * .029, h * .053),
                                    ),
                                    color: studioColor(
                                      p['cta_text_color'],
                                      primary,
                                    ),
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  Positioned(
                    left: 9,
                    top: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black54,
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: const Text(
                        'PRÉVIA MANUAL',
                        style: TextStyle(
                          fontSize: 8,
                          letterSpacing: .65,
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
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

  Widget timeline() {
    final scenes = objects(plan!['scenes']),
        duration = planSeconds(plan!).toDouble();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'Reiniciar',
              onPressed: () {
                ticker?.cancel();
                setState(() {
                  ticker = null;
                  time = 0;
                });
              },
              icon: const Icon(Icons.replay),
            ),
            IconButton(
              tooltip: ticker == null ? 'Reproduzir prévia' : 'Pausar',
              onPressed: play,
              icon: Icon(
                ticker == null
                    ? Icons.play_circle_fill
                    : Icons.pause_circle_filled,
                size: 32,
                color: studioForest,
              ),
            ),
            Expanded(
              child: Slider(
                min: 0,
                max: math.max(1, duration),
                value: time.clamp(0, math.max(1, duration)),
                onChanged: (v) => setState(() => time = v),
              ),
            ),
            Text(
              '${time.toStringAsFixed(1)} / ${duration.round()}s',
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
            ),
          ],
        ),
        SizedBox(
          height: 54,
          child: Row(
            children: [
              for (var i = 0; i < scenes.length; i++)
                Expanded(
                  flex: (scenes[i]['seconds'] as num).toInt(),
                  child: Padding(
                    padding: const EdgeInsets.only(right: 3),
                    child: InkWell(
                      onTap: () => setState(() => time = sceneStart(plan!, i)),
                      child: Container(
                        padding: const EdgeInsets.all(5),
                        decoration: BoxDecoration(
                          color: sceneAt(plan!, time) == i
                              ? studioForest
                              : studioBg,
                          borderRadius: BorderRadius.circular(7),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              '${i + 1}',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                color: sceneAt(plan!, time) == i
                                    ? Colors.white
                                    : studioForest,
                              ),
                            ),
                            Text(
                              '${scenes[i]['seconds']}s',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10,
                                color: sceneAt(plan!, time) == i
                                    ? Colors.white70
                                    : studioForest,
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
        ),
        const SizedBox(height: 6),
        const Text(
          'Reprodução visual do storyboard • sem MP4, áudio ou renderização.',
          style: TextStyle(fontSize: 11, color: Color(0xff607268)),
        ),
      ],
    );
  }

  Widget preview() => box(
    Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: cap(video ? 'STORYBOARD AO VIVO' : 'COMPOSIÇÃO EDITORIAL'),
            ),
            Chip(
              label: Text(str(plan!['format'])),
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
        const SizedBox(height: 10),
        artwork(),
        const SizedBox(height: 12),
        if (video)
          timeline()
        else
          Text(
            'Formato planejado · ${dimensions[str(plan!['format'])]} · ${plan!['variations']} variações',
            style: const TextStyle(fontSize: 12, color: Color(0xff607268)),
          ),
        const SizedBox(height: 10),
        FilledButton.icon(
          onPressed: busy ? null : save,
          icon: const Icon(Icons.save_outlined),
          label: Text(
            pending != null ? 'Retomar confirmação' : 'Salvar rascunho',
          ),
        ),
        if (canExport)
          TextButton.icon(
            onPressed: busy || pending != null ? null : exportPreview,
            icon: const Icon(Icons.download_outlined),
            label: Text(
              video
                  ? 'Exportar roteiro JSON (sem MP4)'
                  : 'Exportar prévia PNG (manual)',
            ),
          ),
      ],
    ),
  );
  Widget drafts() => box(
    Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        heading('Rascunhos privados', 'Retome de onde parou.'),
        const SizedBox(height: 10),
        if (snapshot!.drafts.isEmpty)
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text(
              'Nenhum rascunho salvo ainda.',
              style: TextStyle(color: Color(0xff607268)),
            ),
          ),
        for (final d in snapshot!.drafts.take(50))
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: CircleAvatar(
              backgroundColor: studioBg,
              child: Icon(
                video ? Icons.movie_outlined : Icons.image_outlined,
                color: studioForest,
              ),
            ),
            title: Text(
              str(d.plan['title']),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text('Revisão ${d.revision} · ${d.plan['format']}'),
            trailing: Icon(
              active?.id == d.id
                  ? Icons.check_circle_outline
                  : Icons.chevron_right,
            ),
            onTap: busy || pending != null ? null : () => openDraft(d),
          ),
        OutlinedButton.icon(
          onPressed: busy || pending != null ? null : () => openDraft(null),
          icon: const Icon(Icons.add),
          label: const Text('Novo rascunho'),
        ),
      ],
    ),
  );
  Widget providerCard({bool compact = false}) {
    final p = snapshot!.provider;
    return box(
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.shield_outlined, color: studioForest),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  compact
                      ? 'Atlas Global · ${p['global_configured'] == true ? 'detectado' : 'não confirmado'}'
                      : 'Atlas Cloud · ${p['global_configured'] == true ? 'configuração global detectada' : 'configuração não confirmada'}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    color: studioForest,
                  ),
                ),
                if (!compact) const SizedBox(height: 3),
                if (!compact)
                  Text(
                    p['algorithm'] == null
                        ? 'Modelo não confirmado'
                        : str(p['algorithm']),
                    style: const TextStyle(fontSize: 12),
                  ),
                const SizedBox(height: 4),
                Text(
                  compact
                      ? 'Privado · 0 créditos cobrados · geração bloqueada'
                      : 'Modo privado • custo não confirmado • 0 créditos cobrados',
                  style: TextStyle(fontSize: 11, color: Color(0xff607268)),
                ),
              ],
            ),
          ),
        ],
      ),
      color: studioBg,
      padding: const EdgeInsets.all(13),
    );
  }

  Widget hero({bool compact = false}) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      cap(video ? 'CRIAÇÃO / VÍDEO' : 'CRIAÇÃO / IMAGEM'),
      const SizedBox(height: 4),
      Text(
        video
            ? 'Seu storyboard, cena por cena.'
            : 'Direção visual com controle de marca.',
        style: TextStyle(
          fontSize: compact ? 20 : 24,
          fontWeight: FontWeight.w800,
          color: studioForest,
        ),
      ),
      if (!compact) const SizedBox(height: 6),
      if (!compact)
        Text(
          video
              ? 'Planeje cenas, ajuste a duração e visualize o ritmo antes da geração.'
              : 'Organize referências, refine a mensagem e posicione elementos em tempo real.',
          style: const TextStyle(fontSize: 13, color: Color(0xff607268)),
        ),
    ],
  );
  Widget mainBody() => LayoutBuilder(
    builder: (c, b) {
      final wide = b.maxWidth >= 810;
      final space = b.maxWidth >= 1100 ? 24.0 : 14.0;
      return ListView(
        controller: mainScroll,
        padding: EdgeInsets.all(space),
        children: [
          hero(compact: !wide),
          const SizedBox(height: 12),
          providerCard(compact: !wide),
          if (notice != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: box(
                Row(
                  children: [
                    Icon(
                      notice!.startsWith('Rascunho privado salvo')
                          ? Icons.check_circle_outline
                          : Icons.info_outline,
                      color: studioForest,
                    ),
                    const SizedBox(width: 8),
                    Expanded(child: Text(notice!)),
                  ],
                ),
                color: Colors.white,
                padding: const EdgeInsets.all(12),
              ),
            ),
          const SizedBox(height: 14),
          if (wide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 6,
                  child: Column(
                    children: [preview(), const SizedBox(height: 14), drafts()],
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(flex: 5, child: editor()),
              ],
            )
          else ...[
            SegmentedButton<int>(
              segments: const [
                ButtonSegment(
                  value: 0,
                  label: Text('Prévia'),
                  icon: Icon(Icons.movie_filter_outlined),
                ),
                ButtonSegment(
                  value: 1,
                  label: Text('Editar'),
                  icon: Icon(Icons.tune),
                ),
                ButtonSegment(
                  value: 2,
                  label: Text('Salvos'),
                  icon: Icon(Icons.folder_outlined),
                ),
              ],
              selected: {mobile},
              onSelectionChanged: (v) {
                setState(() => mobile = v.first);
                if (mainScroll.hasClients) mainScroll.jumpTo(0);
              },
              showSelectedIcon: false,
            ),
            const SizedBox(height: 14),
            if (mobile == 0)
              preview()
            else if (mobile == 1)
              editor()
            else
              drafts(),
          ],
          const SizedBox(height: 12),
          TextButton.icon(
            onPressed: busy
                ? null
                : () => navigate(video ? '/criativos/avancado' : '/criativos'),
            icon: const Icon(Icons.open_in_new),
            label: Text(
              video ? 'Ir ao studio de imagens' : 'Ir ao studio de criativos',
            ),
          ),
        ],
      );
    },
  );
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: studioBg,
    body: SafeArea(
      child: Column(
        children: [
          Container(
            color: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                IconButton(
                  onPressed: busy ? null : () => navigate('/assistente'),
                  icon: const Icon(Icons.arrow_back),
                  tooltip: 'Voltar ao assistente',
                ),
                Icon(
                  video
                      ? Icons.movie_creation_outlined
                      : Icons.auto_awesome_outlined,
                  color: studioForest,
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        brand?.name ?? 'Organização',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          color: Color(0xff607268),
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Trocar organização',
                  onPressed: busy || brands.isEmpty ? null : chooseBrand,
                  icon: const Icon(Icons.business_outlined),
                ),
                IconButton(
                  tooltip: 'Atualizar',
                  onPressed: busy
                      ? null
                      : () async {
                          if (await canLeave()) await load();
                        },
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: DesktopMenuFrame(
              currentPath: widget.toolPath,
              access: access,
              enabled: !busy,
              onPath: navigate,
              child: loading
                  ? ListView(
                      padding: const EdgeInsets.all(24),
                      children: [
                        for (final h in [92.0, 66.0, 240.0, 120.0])
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: box(SizedBox(height: h)),
                          ),
                      ],
                    )
                  : snapshot == null || plan == null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.cloud_off_outlined,
                              size: 42,
                              color: studioForest,
                            ),
                            const SizedBox(height: 10),
                            Text(
                              error ?? 'Studio indisponível.',
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 12),
                            FilledButton(
                              onPressed: load,
                              child: const Text('Tentar novamente'),
                            ),
                            if (brands.isNotEmpty)
                              TextButton(
                                onPressed: chooseBrand,
                                child: const Text('Trocar organização'),
                              ),
                          ],
                        ),
                      ),
                    )
                  : mainBody(),
            ),
          ),
        ],
      ),
    ),
  );
}
