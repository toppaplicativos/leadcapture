import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart' as fs;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:video_player/video_player.dart';
import '../backend.dart';
import '../design.dart';
import 'composer_api.dart' show ComposerMap, composerOperation;

const videoMax = 6 * 1024 * 1024;
const videoStorageOrigin = String.fromEnvironment(
  'LEADCAPTURE_IG_VIDEO_STORAGE_ORIGIN',
);

class StudioVideo {
  StudioVideo.from(ComposerMap j)
    : id = j['id'] as String,
      name = j['name'] as String,
      kind = j['kind'] as String,
      status = j['status'] as String,
      size = j['size'] as int,
      width = j['width'] as int?,
      height = j['height'] as int?,
      ms = j['duration_ms'] as int?,
      operation = j['operation_id'] as String? {
    if (!RegExp(r'^video:[a-f0-9]{40}$').hasMatch(id) ||
        !['REELS', 'VIDEO', 'STORY'].contains(kind) ||
        !['pending', 'ready', 'rejected'].contains(status) ||
        size <= 0 ||
        size > videoMax ||
        status == 'ready' && (width == null || height == null || ms == null))
      throw const ApiFailure('Vídeo não confirmado.');
  }
  final String id, name, kind, status;
  final int size;
  final int? width, height, ms;
  final String? operation;
  String get detail => status != 'ready'
      ? 'Upload pendente'
      : '${(ms! / 1000).toStringAsFixed(1)} s · ${width}×$height · MP4';
}

class StudioVideoPick {
  const StudioVideoPick(this.name, this.bytes);
  final String name;
  final Uint8List bytes;
}

abstract interface class StudioVideoPicker {
  Future<StudioVideoPick?> pick();
}

class PlatformStudioVideoPicker implements StudioVideoPicker {
  const PlatformStudioVideoPicker();
  @override
  Future<StudioVideoPick?> pick() async {
    final f = await fs.openFile(
      acceptedTypeGroups: [
        const fs.XTypeGroup(
          label: 'Vídeo MP4',
          extensions: ['mp4'],
          mimeTypes: ['video/mp4'],
          uniformTypeIdentifiers: ['public.mpeg-4'],
        ),
      ],
    );
    if (f == null) return null;
    if (await f.length() > videoMax)
      throw const ApiFailure('Escolha um MP4 de até 6 MB para este piloto.');
    final bytes = await f.readAsBytes();
    if (bytes.length > videoMax || bytes.length < 12)
      throw const ApiFailure('Vídeo inválido.');
    return StudioVideoPick(f.name, bytes);
  }
}

abstract interface class InstagramVideoBackend {
  Future<List<StudioVideo>> list(Session s, String brand);
  Future<StudioVideo> upload(
    Session s,
    String brand,
    String kind,
    StudioVideoPick file,
    String op,
  );
  Future<StudioVideo> finalize(Session s, String brand, String id);
  Future<Uint8List> poster(Session s, String brand, String id);
  Future<Uri> preview(Session s, String brand, String id);
}

class HttpInstagramVideoBackend implements InstagramVideoBackend {
  HttpInstagramVideoBackend({http.Client? client, String origin = apiOrigin})
    : client = client ?? http.Client(),
      origin = Uri.parse(origin) {
    if (this.origin.userInfo.isNotEmpty ||
        this.origin.hasQuery ||
        this.origin.hasFragment ||
        !['', '/'].contains(this.origin.path) ||
        !(this.origin.scheme == 'https' ||
            this.origin.scheme == 'http' &&
                ['localhost', '127.0.0.1'].contains(this.origin.host)))
      throw ArgumentError('Origem inválida');
  }
  final http.Client client;
  final Uri origin;
  Future<ComposerMap> request(
    Session s,
    String b,
    String path, [
    ComposerMap? body,
  ]) async {
    final req =
        http.Request(
            body == null ? 'GET' : 'POST',
            origin.resolve('/api/instagram-studio-native/videos$path'),
          )
          ..followRedirects = false
          ..headers.addAll({
            'Authorization': 'Bearer ${s.token}',
            'X-Brand-Id': b,
            'Content-Type': 'application/json',
            'Accept': 'application/json',
            'Cache-Control': 'no-store',
          });
    if (body != null) req.body = jsonEncode(body);
    final r = await http.Response.fromStream(
      await client.send(req).timeout(const Duration(seconds: 25)),
    ).timeout(const Duration(seconds: 25));
    if (r.bodyBytes.length > 300000)
      throw const ApiFailure('Resposta de vídeo inválida.');
    final j = Map<String, dynamic>.from(
      jsonDecode(utf8.decode(r.bodyBytes)) as Map,
    );
    if (r.statusCode != 200 || j['success'] != true || j['brand_id'] != b)
      throw ApiFailure(switch (j['error']) {
        'video_disabled' => 'Piloto de vídeo privado não habilitado.',
        'video_storage_unconfigured' =>
          'Armazenamento privado não configurado.',
        'video_codec' => 'Use MP4/H.264, áudio AAC opcional.',
        'video_format' => 'Duração e proporção não atendem ao formato.',
        'video_digest_mismatch' =>
          'O arquivo não corresponde ao upload iniciado.',
        'video_not_uploaded' =>
          'Ainda não há arquivo confirmado. Retome o upload.',
        _ => 'Não foi possível confirmar o vídeo.',
      }, status: r.statusCode);
    return j;
  }

  Uri signed(dynamic value, {required bool upload}) {
    if (value is! String)
      throw const ApiFailure('Link privado não confirmado.');
    final u = Uri.parse(value),
        prefix = upload
            ? '/storage/v1/object/upload/sign/'
            : '/storage/v1/object/sign/';
    if (videoStorageOrigin.isEmpty ||
        u.origin != videoStorageOrigin ||
        u.scheme != 'https' ||
        !u.host.endsWith('.supabase.co') ||
        u.userInfo.isNotEmpty ||
        u.hasFragment ||
        !u.path.startsWith(prefix + 'ig-private-') ||
        u.queryParameters.length != 1 ||
        u.queryParameters['token']?.isNotEmpty != true)
      throw const ApiFailure('Link privado inválido.');
    return u;
  }

  String bare(String id) {
    if (!RegExp(r'^video:[a-f0-9]{40}$').hasMatch(id))
      throw const ApiFailure('Vídeo inválido.');
    return id.substring(6);
  }

  @override
  Future<List<StudioVideo>> list(Session s, String b) async {
    final j = await request(s, b, '');
    final list = j['videos'];
    if (list is! List || list.length > 30)
      throw const ApiFailure('Biblioteca de vídeo não confirmada.');
    return list
        .map((v) => StudioVideo.from(Map<String, dynamic>.from(v as Map)))
        .toList();
  }

  @override
  Future<StudioVideo> upload(
    Session s,
    String b,
    String kind,
    StudioVideoPick f,
    String op,
  ) async {
    if (f.bytes.length > videoMax)
      throw const ApiFailure('Vídeo acima do limite do piloto.');
    final j = await request(s, b, '/prepare', {
      'operation_id': op,
      'name': f.name,
      'kind': kind,
      'size': f.bytes.length,
      'sha256': sha256.convert(f.bytes).toString(),
    });
    if (j['operation_id'] != op)
      throw const ApiFailure('Operação não confirmada.');
    final v = StudioVideo.from(j);
    if (v.status == 'ready') return v;
    if (j['upload_url'] != null) {
      // Direct upload with only the object-scoped signed token. Never forward app auth.
      final req = http.Request('PUT', signed(j['upload_url'], upload: true))
        ..followRedirects = false
        ..headers['Content-Type'] = 'video/mp4'
        ..bodyBytes = f.bytes;
      try {
        final r = await client.send(req).timeout(const Duration(seconds: 40));
        await r.stream.drain<void>();
      } catch (_) {
        /* finalize reconciles an ambiguous upload response */
      }
    }
    return finalize(s, b, v.id);
  }

  @override
  Future<StudioVideo> finalize(Session s, String b, String id) async {
    final j = await request(s, b, '/finalize', {'id': bare(id)});
    final v = StudioVideo.from(Map<String, dynamic>.from(j['video'] as Map));
    if (v.id != id || v.status != 'ready')
      throw const ApiFailure('Vídeo não confirmado.');
    return v;
  }

  @override
  Future<Uint8List> poster(Session s, String b, String id) async {
    final j = await request(s, b, '/poster', {'id': bare(id)});
    final v = StudioVideo.from(Map<String, dynamic>.from(j['video'] as Map));
    if (v.id != id || v.status != 'ready')
      throw const ApiFailure('Prévia não confirmada.');
    final bytes = base64Decode(j['poster_base64'] as String);
    if (bytes.length > 131072 || bytes.length < 12)
      throw const ApiFailure('Prévia inválida.');
    return bytes;
  }

  @override
  Future<Uri> preview(Session s, String b, String id) async {
    final j = await request(s, b, '/preview', {'id': bare(id)});
    final v = StudioVideo.from(Map<String, dynamic>.from(j['video'] as Map));
    if (v.id != id || v.status != 'ready')
      throw const ApiFailure('Prévia não confirmada.');
    return signed(j['preview_url'], upload: false);
  }
}

class StudioVideoLibrary extends StatefulWidget {
  const StudioVideoLibrary({
    super.key,
    required this.backend,
    required this.session,
    required this.brand,
    required this.kind,
    required this.picker,
  });
  final InstagramVideoBackend backend;
  final Session session;
  final String brand, kind;
  final StudioVideoPicker picker;
  @override
  State<StudioVideoLibrary> createState() => _StudioVideoLibraryState();
}

class _StudioVideoLibraryState extends State<StudioVideoLibrary> {
  List<StudioVideo> items = [];
  bool busy = false;
  String? error;
  StudioVideoPick? pendingFile;
  String? pendingOp;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() => busy = true);
    try {
      final r = await widget.backend.list(widget.session, widget.brand);
      if (mounted)
        setState(() {
          items = r.where((v) => v.kind == widget.kind).toList();
          error = null;
        });
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> upload([StudioVideo? resume]) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      if (resume != null) {
        pendingFile = await widget.picker.pick();
        pendingOp = resume.operation;
      } else {
        pendingFile ??= await widget.picker.pick();
        pendingOp ??= composerOperation();
      }
      if (pendingFile == null) return;
      final v = await widget.backend.upload(
        widget.session,
        widget.brand,
        widget.kind,
        pendingFile!,
        pendingOp!,
      );
      if (!mounted) return;
      pendingFile = null;
      pendingOp = null;
      Navigator.pop(context, v);
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> finalize(StudioVideo v) async {
    setState(() => busy = true);
    try {
      final ready = await widget.backend.finalize(
        widget.session,
        widget.brand,
        v.id,
      );
      if (mounted) Navigator.pop(context, ready);
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SizedBox(
      height: MediaQuery.sizeOf(context).height * .68,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Vídeos privados',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
            ),
            const Text(
              'MP4/H.264 até 6 MB neste piloto. Nenhum vídeo enviado à Meta.',
              style: TextStyle(color: muted, fontSize: 12),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: busy ? null : () => upload(),
              icon: const Icon(Icons.upload_file),
              label: Text(
                pendingFile == null ? 'Importar vídeo' : 'Recuperar upload',
              ),
            ),
            if (error != null)
              Text(
                error!,
                style: const TextStyle(color: Colors.deepOrange, fontSize: 12),
              ),
            if (busy) const LinearProgressIndicator(),
            Expanded(
              child: items.isEmpty
                  ? const Center(
                      child: Text('Nenhum vídeo confirmado neste formato.'),
                    )
                  : ListView(
                      children: [
                        for (final v in items)
                          Card(
                            child: ListTile(
                              key: ValueKey('ig-video-${v.id}'),
                              leading: const CircleAvatar(
                                child: Icon(Icons.movie_outlined),
                              ),
                              title: Text(v.name),
                              subtitle: Text(v.detail),
                              onTap: v.status == 'ready'
                                  ? () => Navigator.pop(context, v)
                                  : null,
                              trailing: v.status == 'ready'
                                  ? const Icon(Icons.chevron_right)
                                  : PopupMenuButton<String>(
                                      onSelected: (a) => a == 'finish'
                                          ? finalize(v)
                                          : upload(v),
                                      itemBuilder: (_) => [
                                        const PopupMenuItem(
                                          value: 'finish',
                                          child: Text('Confirmar arquivo'),
                                        ),
                                        if (v.operation != null)
                                          const PopupMenuItem(
                                            value: 'resume',
                                            child: Text(
                                              'Retomar com o mesmo arquivo',
                                            ),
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

class StudioVideoPlayback extends StatefulWidget {
  const StudioVideoPlayback({super.key, required this.url});
  final Uri url;
  @override
  State<StudioVideoPlayback> createState() => _StudioVideoPlaybackState();
}

class _StudioVideoPlaybackState extends State<StudioVideoPlayback> {
  VideoPlayerController? player;
  String? error;
  @override
  void initState() {
    super.initState();
    open();
  }

  Future<void> open() async {
    if (!kIsWeb &&
        [
          TargetPlatform.windows,
          TargetPlatform.linux,
        ].contains(defaultTargetPlatform)) {
      setState(
        () => error = 'Abra a prévia pelo PWA ou em um aparelho compatível.',
      );
      return;
    }
    final p = VideoPlayerController.networkUrl(widget.url);
    player = p;
    try {
      await p.initialize();
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted)
        setState(
          () => error = 'Não foi possível reproduzir este vídeo privado.',
        );
    }
  }

  @override
  void dispose() {
    player?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Dialog(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Prévia privada',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          if (error != null)
            Text(error!)
          else if (player?.value.isInitialized != true)
            const Padding(
              padding: EdgeInsets.all(24),
              child: CircularProgressIndicator(),
            )
          else ...[
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * .55,
              ),
              child: AspectRatio(
                aspectRatio: player!.value.aspectRatio,
                child: VideoPlayer(player!),
              ),
            ),
            IconButton(
              tooltip: player!.value.isPlaying ? 'Pausar' : 'Reproduzir',
              icon: Icon(
                player!.value.isPlaying ? Icons.pause : Icons.play_arrow,
              ),
              onPressed: () async {
                if (player!.value.isPlaying) {
                  await player!.pause();
                } else {
                  await player!.play();
                }
                if (mounted) setState(() {});
              },
            ),
          ],
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Fechar'),
          ),
        ],
      ),
    ),
  );
}
