import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../backend.dart';
import '../workspace/api.dart';
import 'api.dart';

class GalleryController extends ChangeNotifier {
  GalleryController(this.session, this.workspace, this.api, this.marker);
  final Session session;
  final WorkspaceBackend workspace;
  final GalleryBackend api;
  final GalleryMarker marker;
  BrandChoice? brand;
  List<BrandChoice> choices = [];
  WorkspaceAccess? access;
  GalleryList? snapshot;
  List<GalleryItem> items = [];
  String search = '', folder = 'all', source = 'all', kind = 'all', tag = '';
  bool archived = false,
      initial = true,
      loading = false,
      writing = false,
      expired = false,
      markerReady = false;
  String? pending, error, info;
  final thumbs = <String, Future<Uint8List>>{};
  int _epoch = 0, _query = 0;
  bool _dead = false;
  bool get ready =>
      !initial &&
      !expired &&
      brand != null &&
      access?.brandActive == true &&
      access?.maintenance == false &&
      access!.allows('ai_creatives');
  bool get writable =>
      ready &&
      !writing &&
      !loading &&
      markerReady &&
      pending == null &&
      snapshot?.enabled == true;
  bool get blocked => writing || pending != null;
  String get user => str(session.user['id']);
  bool valid(int e) => !_dead && e == _epoch;
  void signal() {
    if (!_dead) notifyListeners();
  }

  String message(Object e) {
    if (e is ApiFailure && e.status == 401) {
      expired = true;
      items = [];
      snapshot = null;
      thumbs.clear();
    }
    return e is ApiFailure
        ? e.message
        : 'Não foi possível confirmar a operação.';
  }

  Future<void> initialize([BrandChoice? selection]) async {
    if (blocked) return;
    final e = ++_epoch;
    _query++;
    initial = true;
    error = null;
    info = null;
    brand = null;
    access = null;
    snapshot = null;
    items = [];
    thumbs.clear();
    markerReady = false;
    loading = false;
    search = '';
    folder = 'all';
    source = 'all';
    kind = 'all';
    tag = '';
    archived = false;
    signal();
    try {
      final set = await workspace.brands(session);
      if (!valid(e)) return;
      choices = set.items;
      final b = choices
          .where((x) => x.available && x.id == (selection?.id ?? set.activeId))
          .firstOrNull;
      if (b == null) {
        error = 'Selecione uma organização ativa.';
        return;
      }
      if (selection != null) await workspace.activateBrand(session, b.id);
      final a = await workspace.access(session, b.id);
      if (!valid(e)) return;
      brand = b;
      access = a;
      pending = await marker.read(user, b.id);
      markerReady = true;
    } catch (x) {
      if (valid(e)) error = message(x);
    } finally {
      if (valid(e)) {
        initial = false;
        signal();
      }
    }
    if (valid(e) && ready) await load();
  }

  Future<void> load({bool append = false}) async {
    if (!ready || writing || append && (loading || snapshot?.more != true)) {
      return;
    }
    final e = _epoch, q = ++_query;
    loading = true;
    error = null;
    if (!append) {
      items = [];
      thumbs.clear();
    }
    signal();
    try {
      final list = await api.list(session, brand!.id, {
        'search': search,
        'folder': folder,
        'kind': kind,
        'source': source,
        'tag': tag,
        'archived': archived,
        'offset': append ? items.length : 0,
      });
      if (!valid(e) || q != _query) return;
      snapshot = list;
      items = append
          ? [
              ...items,
              ...list.items.where((x) => !items.any((i) => i.id == x.id)),
            ]
          : list.items;
    } catch (x) {
      if (valid(e) && q == _query) {
        error = message(x);
        if (!append) snapshot = null;
      }
    } finally {
      if (valid(e) && q == _query) {
        loading = false;
        signal();
      }
    }
  }

  Future<void> filters({
    String? search,
    String? folder,
    String? source,
    String? kind,
    String? tag,
    bool? archived,
  }) async {
    if (writing) return;
    if (search != null) this.search = search.trim();
    if (folder != null) this.folder = folder;
    if (source != null) this.source = source;
    if (kind != null) this.kind = kind;
    if (tag != null) this.tag = tag;
    if (archived != null) this.archived = archived;
    await load();
  }

  Future<Uint8List> preview(GalleryItem item, {bool full = false}) {
    if (!ready ||
        !item.preview ||
        !items.any((i) => i.id == item.id && i.revision == item.revision)) {
      return Future.error(const ApiFailure('Prévia indisponível.'));
    }
    final e = _epoch, b = brand!.id, key = '${item.id}:${item.revision}:$full';
    Future<Uint8List> fetch() async {
      final result = await api.preview(session, b, item, full: full);
      if (!valid(e) || brand?.id != b) {
        throw const ApiFailure('Organização alterada.');
      }
      return result;
    }

    if (full) return fetch();
    if (thumbs.length >= 48 && !thumbs.containsKey(key)) {
      thumbs.remove(thumbs.keys.first);
    }
    return thumbs.putIfAbsent(key, fetch);
  }

  Future<bool> upload(
    GalleryPicked file,
    String name,
    String folder,
    List<String> tags,
  ) => mutate('upload', {
    'name': name,
    'folder': folder,
    'tags': tags,
    'base64': base64Encode(file.bytes),
  });
  Future<bool> edit(
    GalleryItem item,
    String name,
    String folder,
    List<String> tags,
    bool archived,
  ) => mutate('edit', {
    'id': item.id,
    'revision': item.revision,
    'name': name,
    'folder': folder,
    'tags': tags,
    'archived': archived,
  });
  Future<bool> mutate(String action, JsonMap body) async {
    if (!writable) return false;
    final e = _epoch, b = brand!.id, op = galleryOperation();
    writing = true;
    error = null;
    info = null;
    signal();
    try {
      await marker.write(user, b, op);
      if (!valid(e)) return false;
      pending = op;
      signal();
      final r = await api.write(session, b, action, {
        ...body,
        'operation_id': op,
        'confirm': true,
      });
      if (!valid(e)) return false;
      return await finish(r);
    } catch (x) {
      if (valid(e)) {
        error = message(x);
        if (pending != null) {
          info =
              'Confira o recibo ou encerre a operação antes de tentar novamente.';
        }
      }
      return false;
    } finally {
      if (valid(e)) {
        writing = false;
        signal();
        if (pending == null) await load();
      }
    }
  }

  Future<bool> finish(GalleryReceipt r) async {
    if (r.operation != pending) throw const ApiFailure('Recibo divergente.');
    if (r.outcome == 'unconfirmed') {
      info =
          'Ainda sem recibo. Encerre a tentativa para impedir gravação tardia.';
      return false;
    }
    try {
      await marker.clear(user, brand!.id);
      pending = null;
    } catch (_) {
      markerReady = false;
      info =
          'Operação encerrada; armazenamento local indisponível. Verifique novamente.';
      return false;
    }
    info = r.outcome == 'committed'
        ? 'Alteração confirmada na biblioteca.'
        : 'Tentativa encerrada sem nova gravação.';
    return r.outcome == 'committed';
  }

  Future<void> check({bool retire = false}) async {
    final op = pending;
    if (!ready || writing || op == null) return;
    final e = _epoch, b = brand!.id;
    writing = true;
    error = null;
    info = null;
    signal();
    try {
      final r = await api.receipt(session, b, op, retire: retire);
      if (valid(e)) await finish(r);
    } catch (x) {
      if (valid(e)) error = message(x);
    } finally {
      if (valid(e)) {
        writing = false;
        signal();
        if (pending == null) await load();
      }
    }
  }

  @override
  void dispose() {
    _dead = true;
    _epoch++;
    thumbs.clear();
    super.dispose();
  }
}
