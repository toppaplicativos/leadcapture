import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart' as fs;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../backend.dart';
import '../design.dart';
import '../workspace/api.dart';
import 'api.dart';

const nativeMediaMaxBytes = 8 * 1024 * 1024;
const nativeMediaMaxCaption = 1024;
const _accent = Color(0xff155e43), _paper = Color(0xfff7f8f4);

class NativeMediaFormat {
  const NativeMediaFormat(this.kind, this.mime);
  final String kind, mime;
  IconData get icon => switch (kind) {
    'image' => Icons.image_outlined,
    'video' => Icons.video_file_outlined,
    'audio' => Icons.audio_file_outlined,
    _ => Icons.picture_as_pdf_outlined,
  };
  String get label => switch (kind) {
    'image' => 'Imagem',
    'video' => 'Vídeo',
    'audio' => 'Áudio',
    _ => 'Documento PDF',
  };
}

const _imagePng = NativeMediaFormat('image', 'image/png'),
    _imageJpg = NativeMediaFormat('image', 'image/jpeg'),
    _pdf = NativeMediaFormat('document', 'application/pdf'),
    _audioOgg = NativeMediaFormat('audio', 'audio/ogg');

const nativeMediaFormats = <String, NativeMediaFormat>{
  'png': _imagePng,
  'jpg': _imageJpg,
  'jpeg': _imageJpg,
  'webp': NativeMediaFormat('image', 'image/webp'),
  'pdf': _pdf,
  'mp4': NativeMediaFormat('video', 'video/mp4'),
  'webm': NativeMediaFormat('video', 'video/webm'),
  'mp3': NativeMediaFormat('audio', 'audio/mpeg'),
  'wav': NativeMediaFormat('audio', 'audio/wav'),
  'ogg': _audioOgg,
  'opus': _audioOgg,
  'm4a': NativeMediaFormat('audio', 'audio/mp4'),
};

String _extension(String value) => value.split('.').last.toLowerCase();
String nativeSafeMediaFilename(String value) {
  // Keep a small ASCII allowlist across OSes and the multipart header.
  const accentFrom = 'áàâãäéèêëíìîïóòôõöúùûüçÁÀÂÃÄÉÈÊËÍÌÎÏÓÒÔÕÖÚÙÛÜÇ';
  const accentTo = 'aaaaaeeeeiiiiooooouuuucAAAAAEEEEIIIIOOOOOUUUUC';
  for (var i = 0; i < accentFrom.length; i++) {
    value = value.replaceAll(accentFrom[i], accentTo[i]);
  }
  final text = value
      .replaceAll(RegExp(r'[^a-zA-Z0-9_. -]'), '_')
      .replaceFirst(RegExp(r'^[. ]+'), '')
      .trim();
  return text.length <= 120 ? text : '';
}

String nativeMediaSize(int bytes) => bytes < 1024
    ? '$bytes B'
    : bytes < (1024 * 1024)
    ? '${(bytes / 1024).toStringAsFixed(0)} KB'
    : '${(bytes / (1024 * 1024)).toStringAsFixed(1).replaceAll('.', ',')} MB';

bool _magicMatches(String ext, Uint8List b) {
  if (b.length < 12) return false;
  String ascii(int start, int end) {
    if (end > b.length) return '';
    return String.fromCharCodes(b.sublist(start, end));
  }

  bool begin(List<int> sig) =>
      b.length >= sig.length && listEquals(b.sublist(0, sig.length), sig);
  bool containsAscii(String value, int end) =>
      ascii(0, b.length < end ? b.length : end).contains(value);
  switch (ext) {
    case 'png':
      return begin([137, 80, 78, 71, 13, 10, 26, 10]) &&
          ascii(12, 16) == 'IHDR';
    case 'jpg':
    case 'jpeg':
      return begin([255, 216, 255]);
    case 'webp':
      return ascii(0, 4) == 'RIFF' && ascii(8, 12) == 'WEBP';
    case 'pdf':
      return ascii(0, 5) == '%PDF-';
    case 'mp3':
      return ascii(0, 3) == 'ID3' ||
          (b[0] == 255 && (b[1] & 0xe0) == 0xe0 && (b[1] & 6) != 0);
    case 'wav':
      return ascii(0, 4) == 'RIFF' && ascii(8, 12) == 'WAVE';
    case 'ogg':
    case 'opus':
      return ascii(0, 4) == 'OggS' &&
          (containsAscii('OpusHead', 256) || containsAscii('vorbis', 256));
    case 'webm':
      return begin([0x1a, 0x45, 0xdf, 0xa3]) && containsAscii('webm', 128);
    case 'mp4':
    case 'm4a':
      final box = ByteData.sublistView(b).getUint32(0);
      if (ascii(4, 8) != 'ftyp' || box < 16 || box > b.length) return false;
      final brand = ascii(8, 12);
      return ext == 'm4a'
          ? ['M4A ', 'M4B ', 'mp42', 'isom'].contains(brand)
          : [
              'isom',
              'iso2',
              'mp41',
              'mp42',
              'avc1',
              'M4V ',
              'dash',
            ].contains(brand);
    default:
      return false;
  }
}

bool _dimensionsSafe(String ext, Uint8List b) {
  bool valid(int w, int h) =>
      w > 0 && h > 0 && w <= 4096 && h <= 4096 && w * h <= 16 * 1024 * 1024;
  final view = ByteData.sublistView(b);
  if (ext == 'png') {
    return b.length >= 24 && valid(view.getUint32(16), view.getUint32(20));
  }
  if (ext == 'webp') {
    if (b.length < 30) return false;
    final chunk = String.fromCharCodes(b.sublist(12, 16));
    int uint24(int p) => b[p] | (b[p + 1] << 8) | (b[p + 2] << 16);
    if (chunk == 'VP8X') {
      return (b[20] & 2) == 0 && valid(uint24(24) + 1, uint24(27) + 1);
    }
    if (chunk == 'VP8L' && b[20] == 0x2f) {
      final x = view.getUint32(21, Endian.little);
      return valid((x & 0x3fff) + 1, ((x >> 14) & 0x3fff) + 1);
    }
    if (chunk == 'VP8 ' && b[23] == 0x9d && b[24] == 1 && b[25] == 0x2a) {
      return valid(
        view.getUint16(26, Endian.little) & 0x3fff,
        view.getUint16(28, Endian.little) & 0x3fff,
      );
    }
    return false;
  }
  if (ext == 'jpg' || ext == 'jpeg') {
    var offset = 2;
    const sof = {
      0xc0,
      0xc1,
      0xc2,
      0xc3,
      0xc5,
      0xc6,
      0xc7,
      0xc9,
      0xca,
      0xcb,
      0xcd,
      0xce,
      0xcf,
    };
    while (offset + 4 < b.length) {
      if (b[offset] != 0xff) return false;
      while (offset < b.length && b[offset] == 0xff) {
        offset++;
      }
      if (offset >= b.length) return false;
      final marker = b[offset++];
      if (marker == 0xda || marker == 0xd9 || offset + 2 > b.length) {
        return false;
      }
      final size = view.getUint16(offset);
      if (size < 2 || offset + size > b.length) return false;
      if (sof.contains(marker)) {
        return size >= 8 &&
            valid(view.getUint16(offset + 5), view.getUint16(offset + 3));
      }
      offset += size;
    }
    return false;
  }
  return true;
}

NativeMediaFormat validateNativeMedia(
  String filename,
  String mime,
  Uint8List bytes,
) {
  final format = nativeMediaFormats[_extension(filename)];
  if (filename.isEmpty ||
      nativeSafeMediaFilename(filename) != filename ||
      format == null ||
      format.mime != mime ||
      !_magicMatches(_extension(filename), bytes) ||
      !_dimensionsSafe(_extension(filename), bytes)) {
    throw const ApiFailure(
      'Arquivo inválido. Escolha imagem JPG/PNG/WebP de até 4096 px, PDF, áudio ou vídeo suportado.',
    );
  }
  if (bytes.length > nativeMediaMaxBytes) {
    throw const ApiFailure('O arquivo deve ter até 8 MB.');
  }
  return format;
}

class NativeMediaDraft {
  NativeMediaDraft(String filename, Uint8List bytes, {String caption = ''})
    : filename = nativeSafeMediaFilename(filename),
      bytes = Uint8List.fromList(bytes),
      caption = caption.trim() {
    final format = nativeMediaFormats[_extension(this.filename)];
    if (format == null) {
      throw const ApiFailure('Formato de anexo não suportado.');
    }
    validateNativeMedia(this.filename, format.mime, this.bytes);
    if (this.caption.length > nativeMediaMaxCaption ||
        (format.kind == 'audio' && this.caption.isNotEmpty)) {
      throw const ApiFailure('Legenda inválida.');
    }
  }
  final String filename, caption;
  final Uint8List bytes;
  NativeMediaFormat get format => nativeMediaFormats[_extension(filename)]!;
  NativeMediaDraft withCaption(String value) =>
      NativeMediaDraft(filename, bytes, caption: value);
}

class NativeMediaFile {
  NativeMediaFile({
    required this.filename,
    required this.format,
    required this.bytes,
    required this.legacy,
  });
  final String filename;
  final NativeMediaFormat format;
  final Uint8List bytes;
  final bool legacy;
}

abstract interface class NativeMediaBackend {
  Future<ReplyReceipt> send(
    Session session,
    String brand,
    String conversationId,
    String operation,
    NativeMediaDraft draft,
  );
  Future<NativeMediaFile> file(
    Session session,
    String brand,
    String conversationId,
    String messageId,
  );
}

class HttpNativeMediaBackend implements NativeMediaBackend {
  HttpNativeMediaBackend({http.Client? client, String origin = apiOrigin})
    : _client = client ?? http.Client(),
      _origin = Uri.parse(origin) {
    if ((_origin.scheme != 'https' &&
            !(_origin.scheme == 'http' &&
                ['localhost', '127.0.0.1'].contains(_origin.host))) ||
        _origin.host.isEmpty ||
        _origin.userInfo.isNotEmpty ||
        _origin.hasQuery ||
        _origin.hasFragment ||
        !['', '/'].contains(_origin.path)) {
      throw ArgumentError('Origem inválida');
    }
  }
  final http.Client _client;
  final Uri _origin;
  String _id(String value) => Uri.encodeComponent(value);
  Uri _path(String value) => _origin.resolve('/api/inbox-native-media$value');
  Map<String, String> _headers(Session s, String brand) {
    if (brand.isEmpty) throw const ApiFailure('Organização não confirmada.');
    return {'Authorization': 'Bearer ${s.token}', 'x-brand-id': brand};
  }

  ApiFailure _failure(int status) => ApiFailure(
    status == 413
        ? 'O arquivo excede 8 MB.'
        : status == 401
        ? 'Sua sessão expirou.'
        : status == 403
        ? 'Anexo indisponível para esta organização.'
        : status == 404
        ? 'Anexo indisponível no armazenamento atual.'
        : 'Não foi possível confirmar a operação. Confira o recibo antes de tentar outro envio.',
    status: status,
  );
  @override
  Future<ReplyReceipt> send(
    Session session,
    String brand,
    String conversationId,
    String operation,
    NativeMediaDraft draft,
  ) async {
    validateNativeMedia(draft.filename, draft.format.mime, draft.bytes);
    final req =
        http.MultipartRequest(
            'POST',
            _path('/conversations/${_id(conversationId)}/send'),
          )
          ..followRedirects = false
          ..headers.addAll(_headers(session, brand))
          ..headers['Accept'] = 'application/json'
          ..fields.addAll({
            'operationId': operation,
            'filename': draft.filename,
            'mime': draft.format.mime,
            'caption': draft.caption,
          })
          ..files.add(
            http.MultipartFile.fromBytes(
              'file',
              draft.bytes,
              filename: draft.filename,
            ),
          );
    try {
      final res = await http.Response.fromStream(
        await _client.send(req).timeout(const Duration(seconds: 90)),
      ).timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) throw _failure(res.statusCode);
      final j = object(jsonDecode(res.body)),
          receipt = ReplyReceipt(object(j['receipt']));
      if (j['success'] != true ||
          j['brand_id'] != brand ||
          receipt.id != operation ||
          receipt.thread != conversationId ||
          ![
            'pending',
            'confirmed',
            'uncertain',
            'blocked',
            'cancelled',
            'reviewed',
          ].contains(receipt.state)) {
        throw const ApiFailure('Recibo de anexo inválido. Não reenvie.');
      }
      return receipt;
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw const ApiFailure(
        'Não foi possível confirmar o envio do anexo. Confira o recibo.',
      );
    }
  }

  @override
  Future<NativeMediaFile> file(
    Session session,
    String brand,
    String conversationId,
    String messageId,
  ) async {
    final req =
        http.Request(
            'GET',
            _path(
              '/conversations/${_id(conversationId)}/messages/${_id(messageId)}/file',
            ),
          )
          ..followRedirects = false
          ..headers.addAll(_headers(session, brand))
          ..headers['Accept'] =
              'application/octet-stream, image/*, video/*, audio/*, application/pdf'
          ..headers['Cache-Control'] = 'no-store';
    try {
      final res = await _client.send(req).timeout(const Duration(seconds: 30));
      // No redirects, no auth token sent to anything except configured origin.
      // Reject wrong thread response before consuming bytes.
      if (res.statusCode != 200) {
        // Cancel instead of downloading a response/redirect body.
        final listener = res.stream.listen((_) {});
        await listener.cancel();
        throw _failure(res.statusCode);
      }
      if (res.headers['x-brand-id'] != brand ||
          res.headers['x-media-id'] != messageId ||
          (res.contentLength != null &&
              res.contentLength! > nativeMediaMaxBytes)) {
        final listener = res.stream.listen((_) {});
        await listener.cancel();
        throw const ApiFailure('Resposta de anexo inválida.');
      }
      final name = res.headers['x-media-name'] ?? '';
      final mime = (res.headers['content-type'] ?? '').split(';').first.trim();
      final collected = BytesBuilder(copy: false);
      await for (final chunk in res.stream.timeout(
        const Duration(seconds: 20),
      )) {
        if (collected.length + chunk.length > nativeMediaMaxBytes) {
          throw const ApiFailure('Arquivo acima de 8 MB.');
        }
        collected.add(chunk);
      }
      final bytes = collected.takeBytes(),
          format = validateNativeMedia(name, mime, bytes);
      return NativeMediaFile(
        filename: name,
        format: format,
        bytes: bytes,
        legacy: res.headers['x-media-legacy'] == '1',
      );
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw const ApiFailure('Não foi possível abrir o anexo.');
    }
  }
}

typedef NativeMediaPicker = Future<NativeMediaDraft?> Function();
const _fileGroup = fs.XTypeGroup(
  label: 'Anexos compatíveis',
  extensions: [
    'png',
    'jpg',
    'jpeg',
    'webp',
    'pdf',
    'mp4',
    'webm',
    'mp3',
    'wav',
    'ogg',
    'opus',
    'm4a',
  ],
  mimeTypes: [
    'image/png',
    'image/jpeg',
    'image/webp',
    'application/pdf',
    'video/mp4',
    'video/webm',
    'audio/mpeg',
    'audio/wav',
    'audio/ogg',
    'audio/mp4',
  ],
  uniformTypeIdentifiers: [
    'public.image',
    'com.adobe.pdf',
    'public.movie',
    'public.audio',
  ],
);

Future<NativeMediaDraft?> pickNativeAttachment() async {
  final file = await fs.openFile(acceptedTypeGroups: [_fileGroup]);
  if (file == null) return null;
  final length = await file.length();
  if (length <= 0 || length > nativeMediaMaxBytes) {
    throw const ApiFailure('Selecione um arquivo de até 8 MB.');
  }
  final builder = BytesBuilder(copy: false);
  await for (final chunk in file.openRead()) {
    if (builder.length + chunk.length > nativeMediaMaxBytes) {
      throw const ApiFailure('Selecione um arquivo de até 8 MB.');
    }
    builder.add(chunk);
  }
  return NativeMediaDraft(file.name, builder.takeBytes());
}

bool nativeMediaMessage(InboxMessage m) =>
    ['image', 'video', 'audio', 'document'].contains(m.type);

/// Legacy message body may contain a public media URL. Never render or launch
/// that URL; the scoped endpoint retrieves an attachment by message ID instead.
String nativeMediaCaption(InboxMessage m) {
  if (!nativeMediaMessage(m)) return m.body;
  final raw = m.raw['caption'];
  if (raw is String && raw.trim().isNotEmpty) return raw.trim();
  final body = m.body;
  if (body.trimLeft().startsWith('[media:')) {
    final at = body.indexOf('\n');
    return at < 0 ? '' : body.substring(at + 1).trim();
  }
  if (body.trim().startsWith('http://') ||
      body.trim().startsWith('https://') ||
      body.trim().startsWith('/uploads/')) {
    return '';
  }
  return body;
}

class NativeAttachmentButton extends StatefulWidget {
  const NativeAttachmentButton({
    super.key,
    required this.enabled,
    required this.recipient,
    required this.organization,
    required this.onConfirm,
    this.picker = pickNativeAttachment,
  });
  final bool enabled;
  final String recipient, organization;
  final Future<bool> Function(NativeMediaDraft) onConfirm;
  final NativeMediaPicker picker;
  @override
  State<NativeAttachmentButton> createState() => _NativeAttachmentButtonState();
}

class _NativeAttachmentButtonState extends State<NativeAttachmentButton> {
  bool busy = false, reviewing = false;
  Future<void> _choose() async {
    if (!widget.enabled || busy) return;
    setState(() => busy = true);
    final recipient = widget.recipient,
        organization = widget.organization,
        confirm = widget.onConfirm;
    try {
      final picked = await widget.picker();
      if (!mounted ||
          picked == null ||
          recipient != widget.recipient ||
          organization != widget.organization) {
        return;
      }
      setState(() => reviewing = true);
      final reviewed = await showDialog<NativeMediaDraft>(
        context: context,
        builder: (ctx) => _AttachmentReview(
          draft: picked,
          recipient: recipient,
          organization: organization,
        ),
      );
      if (!mounted ||
          reviewed == null ||
          recipient != widget.recipient ||
          organization != widget.organization) {
        return;
      }
      setState(() => reviewing = false);
      final confirmed = await confirm(reviewed);
      if (!mounted) return;
      if (!confirmed) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Anexo não confirmado. Confira o histórico e o recibo antes de tentar outro envio.',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e is ApiFailure
                  ? e.message
                  : 'Não foi possível abrir o seletor de anexos.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          reviewing = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 44,
    height: 48,
    child: IconButton(
      key: const Key('inbox-attachment'),
      tooltip: 'Anexar arquivo',
      style: IconButton.styleFrom(
        foregroundColor: _accent,
        backgroundColor: _paper,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      onPressed: widget.enabled && !busy ? _choose : null,
      icon: busy && !reviewing
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.attach_file_rounded, size: 23),
    ),
  );
}

class _AttachmentReview extends StatefulWidget {
  const _AttachmentReview({
    required this.draft,
    required this.recipient,
    required this.organization,
  });
  final NativeMediaDraft draft;
  final String recipient, organization;
  @override
  State<_AttachmentReview> createState() => _AttachmentReviewState();
}

class _AttachmentReviewState extends State<_AttachmentReview> {
  final caption = TextEditingController();
  @override
  void dispose() {
    caption.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final draft = widget.draft;
    return AlertDialog(
      title: const Text('Revisar anexo'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.recipient,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                widget.organization,
                style: const TextStyle(color: muted, fontSize: 12),
              ),
              const SizedBox(height: 14),
              _MediaPreview(
                filename: draft.filename,
                format: draft.format,
                bytes: draft.bytes,
              ),
              const SizedBox(height: 14),
              if (draft.format.kind != 'audio')
                TextField(
                  controller: caption,
                  maxLength: nativeMediaMaxCaption,
                  minLines: 2,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    labelText: 'Legenda opcional',
                    hintText: 'Escrever uma legenda…',
                  ),
                )
              else
                const Text(
                  'Áudio é enviado sem legenda, como arquivo comum (não mensagem de voz).',
                  style: TextStyle(color: muted, fontSize: 12),
                ),
              const SizedBox(height: 10),
              const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.lock_outline, size: 17, color: _accent),
                  SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      'Envio individual ao contato acima, somente após confirmar. O texto já escrito na conversa permanece como rascunho.',
                      style: TextStyle(fontSize: 12, color: muted),
                    ),
                  ),
                ],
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
          key: const Key('confirm-inbox-attachment'),
          onPressed: () =>
              Navigator.pop(context, draft.withCaption(caption.text)),
          child: const Text('Enviar anexo'),
        ),
      ],
    );
  }
}

class _MediaPreview extends StatelessWidget {
  const _MediaPreview({
    required this.filename,
    required this.format,
    required this.bytes,
  });
  final String filename;
  final NativeMediaFormat format;
  final Uint8List bytes;
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    decoration: BoxDecoration(
      color: _paper,
      border: Border.all(color: line),
      borderRadius: BorderRadius.circular(15),
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (format.kind == 'image')
          ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
            child: Image.memory(
              bytes,
              height: 172,
              width: double.infinity,
              fit: BoxFit.contain,
              cacheWidth: 1024,
              errorBuilder: (_, __, ___) => const SizedBox(
                height: 100,
                child: Center(
                  child: Text(
                    'Prévia não disponível',
                    style: TextStyle(color: muted),
                  ),
                ),
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: const Color(0xffe0f3e8),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(format.icon, color: _accent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      filename,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${format.label} · ${nativeMediaSize(bytes.length)}',
                      style: const TextStyle(color: muted, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

typedef NativeMediaSave = Future<void> Function(NativeMediaFile);
Future<void> saveNativeMedia(NativeMediaFile file) async {
  // Web XFile.saveTo triggers a browser download. Native desktop uses its
  // system save dialog. Some phone OS file selectors have no save location.
  final location = await fs.getSaveLocation(suggestedName: file.filename);
  if (location == null) return;
  await fs.XFile.fromData(
    file.bytes,
    name: file.filename,
    mimeType: file.format.mime,
    length: file.bytes.length,
  ).saveTo(location.path);
}

/// Never fetches a media URL from the message. The button opens a scoped
/// download only after explicit user selection, with no autoplay or cache.
class NativeMediaTile extends StatefulWidget {
  const NativeMediaTile({
    super.key,
    required this.session,
    required this.brand,
    required this.conversationId,
    required this.message,
    this.backend,
    this.save = saveNativeMedia,
  });
  final Session session;
  final String brand, conversationId;
  final InboxMessage message;
  final NativeMediaBackend? backend;
  final NativeMediaSave save;
  @override
  State<NativeMediaTile> createState() => _NativeMediaTileState();
}

class _NativeMediaTileState extends State<NativeMediaTile> {
  bool opening = false, displaying = false;
  String? error;
  Future<void> _open() async {
    if (opening) return;
    final brand = widget.brand,
        tid = widget.conversationId,
        mid = widget.message.id;
    setState(() {
      opening = true;
      error = null;
    });
    try {
      final data = await (widget.backend ?? HttpNativeMediaBackend()).file(
        widget.session,
        brand,
        tid,
        mid,
      );
      if (!mounted ||
          brand != widget.brand ||
          tid != widget.conversationId ||
          mid != widget.message.id) {
        return;
      }
      setState(() => displaying = true);
      final save = widget.save;
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Anexo da conversa'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _MediaPreview(
                    filename: data.filename,
                    format: data.format,
                    bytes: data.bytes,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    data.legacy
                        ? 'Arquivo histórico do armazenamento legado.'
                        : 'Arquivo privado desta organização.',
                    style: const TextStyle(fontSize: 12, color: muted),
                  ),
                  if (data.format.kind != 'image')
                    const Padding(
                      padding: EdgeInsets.only(top: 5),
                      child: Text(
                        'A execução não é automática. Salve o arquivo para abrir no aplicativo compatível.',
                        style: TextStyle(fontSize: 12, color: muted),
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Fechar'),
            ),
            FilledButton.icon(
              icon: const Icon(Icons.download_outlined, size: 17),
              label: const Text('Salvar arquivo'),
              onPressed: () async {
                try {
                  if (!mounted ||
                      widget.brand != brand ||
                      widget.conversationId != tid ||
                      widget.message.id != mid) {
                    return;
                  }
                  await save(data);
                } catch (_) {
                  if (c.mounted) {
                    ScaffoldMessenger.of(c).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'O sistema não disponibilizou um seletor para salvar este arquivo.',
                        ),
                      ),
                    );
                  }
                }
              },
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is ApiFailure ? e.message : 'Anexo indisponível.',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          opening = false;
          displaying = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.message;
    final name = m.filename.isNotEmpty
        ? m.filename
        : switch (m.type) {
            'image' => 'Imagem',
            'audio' => 'Áudio',
            'video' => 'Vídeo',
            _ => 'Documento PDF',
          };
    final icon = switch (m.type) {
      'image' => Icons.image_outlined,
      'audio' => Icons.audio_file_outlined,
      'video' => Icons.video_file_outlined,
      _ => Icons.description_outlined,
    };
    return Container(
      constraints: const BoxConstraints(maxWidth: 300),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: .62),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: line),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 23, color: _accent),
              const SizedBox(width: 9),
              Flexible(
                child: Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          TextButton.icon(
            key: ValueKey('inbox-media-open-${m.id}'),
            onPressed: opening ? null : _open,
            style: TextButton.styleFrom(
              foregroundColor: _accent,
              padding: EdgeInsets.zero,
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            icon: opening && !displaying
                ? const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(strokeWidth: 1.5),
                  )
                : const Icon(Icons.lock_outline, size: 14),
            label: Text(
              opening && !displaying ? 'Carregando…' : 'Ver anexo',
              style: const TextStyle(fontSize: 11),
            ),
          ),
          if (error != null)
            Text(
              error!,
              style: const TextStyle(fontSize: 11, color: Color(0xff775318)),
            ),
        ],
      ),
    );
  }
}
