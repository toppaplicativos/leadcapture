import 'package:flutter/foundation.dart';
import '../backend.dart';
import '../workspace/api.dart';
import 'api.dart';
import 'picker.dart';

class SmartImportController extends ChangeNotifier {
  SmartImportController({
    required this.session,
    required this.brand,
    required this.workspace,
    required this.backend,
    required this.picker,
    this.batchInterval = const Duration(milliseconds: 1500),
  });
  final Session session;
  final BrandChoice brand;
  final WorkspaceBackend workspace;
  final SmartImportBackend backend;
  final ImportFilePicker picker;
  final Duration batchInterval;
  ImportStage stage = ImportStage.input;
  ImportSource source = ImportSource.text;
  String text = '';
  List<ImportFile> files = [];
  List<ImportLead> leads = [];
  List<String> warnings = [], fileErrors = [];
  ImportReceipt? receipt;
  String? error, currentFile;
  int processed = 0;
  bool choosing = false,
      cancelRequested = false,
      skipDuplicates = true,
      blocked = false;
  bool _disposed = false;
  int _generation = 0;
  bool get busy =>
      choosing ||
      stage == ImportStage.processing ||
      stage == ImportStage.confirming;
  int get duplicates => leads.where((l) => l.duplicate).length;
  int get newLeads => leads.where((l) => !l.duplicate && l.valid).length;
  int get withoutPhone => leads.where((l) => l.phone.trim().isEmpty).length;
  int get withInterest =>
      leads.where((l) => (l.fields['interest'] ?? '').trim().isNotEmpty).length;
  int get expected =>
      leads.where((l) => l.valid && (!skipDuplicates || !l.duplicate)).length;
  bool get canAnalyze =>
      !busy &&
      !blocked &&
      stage == ImportStage.input &&
      (source == ImportSource.text
          ? text.trim().isNotEmpty && text.length <= maxImportText
          : files.isNotEmpty);
  bool get canConfirm =>
      !busy &&
      !blocked &&
      stage == ImportStage.review &&
      expected > 0 &&
      leads.length <= maxImportRows;
  bool get needsRefresh =>
      blocked || stage == ImportStage.uncertain || (receipt?.imported ?? 0) > 0;
  void _emit() {
    if (!_disposed) notifyListeners();
  }

  bool _current(int id) => !_disposed && id == _generation;

  void selectSource(ImportSource value) {
    if (busy || stage != ImportStage.input || value == source) return;
    source = value;
    files = [];
    error = null;
    _emit();
  }

  void setText(String value) {
    if (stage == ImportStage.input && !busy) {
      text = value;
      error = null;
      _emit();
    }
  }

  void removeFile(int index) {
    if (!busy &&
        stage == ImportStage.input &&
        index >= 0 &&
        index < files.length) {
      files = [...files]..removeAt(index);
      _emit();
    }
  }

  Future<void> choose() async {
    if (busy ||
        stage != ImportStage.input ||
        blocked ||
        source == ImportSource.text) {
      return;
    }
    final id = ++_generation, selectedSource = source;
    choosing = true;
    error = null;
    _emit();
    try {
      final picked = await picker.select(selectedSource);
      if (!_current(id) || picked.isEmpty) return;
      _acceptFiles(picked, selectedSource);
    } catch (_) {
      if (_current(id)) {
        error =
            'Não foi possível acessar os arquivos ou a câmera. Confira a permissão e tente novamente.';
      }
    } finally {
      if (_current(id)) {
        choosing = false;
        _emit();
      }
    }
  }

  Future<void> recoverPhoto() async {
    if (busy || stage != ImportStage.input) return;
    final id = ++_generation;
    try {
      final recovered = await picker.recoverPhoto();
      if (!_current(id) ||
          recovered.isEmpty ||
          files.isNotEmpty ||
          text.isNotEmpty ||
          source != ImportSource.text) {
        return;
      }
      source = ImportSource.camera;
      _acceptFiles(recovered, source);
      if (files.isNotEmpty) {
        error = 'Foto recuperada. Confira e toque em Analisar para enviá-la.';
      }
      _emit();
    } catch (_) {
      /* A failed recovery must not prevent a new selection. */
    }
  }

  void _acceptFiles(List<ImportFile> picked, ImportSource selectedSource) {
    if (picked.length > maxImportFiles) {
      error = 'Selecione no máximo $maxImportFiles arquivos por lote.';
      return;
    }
    final valid = <ImportFile>[], invalid = <String>[];
    for (final f in picked) {
      final allowed = selectedSource == ImportSource.sheet
          ? f.sheet
          : f.document;
      if (!allowed || f.size <= 0 || f.size > maxImportBytes) {
        invalid.add(f.name);
        continue;
      }
      valid.add(f);
    }
    files = valid;
    if (invalid.isNotEmpty) {
      error =
          'Arquivos ignorados (formato inválido, vazios ou acima de 10 MB): ${invalid.join(', ')}.';
    }
  }

  Future<void> _scope() async {
    final set = await workspace.brands(session);
    if (set.activeId != brand.id ||
        !set.items.any((b) => b.id == brand.id && b.available)) {
      throw const ApiFailure(
        'A organização ativa mudou. Reabra a importação.',
        status: 403,
      );
    }
    final access = await workspace.access(session, brand.id);
    if (!access.brandActive ||
        access.maintenance ||
        access.modules['lead_import'] != true ||
        access.modules['prospect_radar'] != true) {
      throw const ApiFailure(
        'A importação não está disponível para esta organização.',
        status: 403,
      );
    }
  }

  void _failure(Object e) {
    error = e is ApiFailure
        ? e.message
        : 'Não foi possível concluir a solicitação.';
    if (e is ApiFailure && [401, 402, 403].contains(e.status)) {
      blocked = true;
      leads = [];
      warnings = [];
      fileErrors = [];
    }
  }

  Future<void> analyze() async {
    if (!canAnalyze) return;
    final id = ++_generation,
        chosen = source,
        chosenFiles = [...files],
        input = text;
    stage = ImportStage.processing;
    leads = [];
    warnings = [];
    fileErrors = [];
    error = null;
    processed = 0;
    currentFile = null;
    cancelRequested = false;
    receipt = null;
    skipDuplicates = true;
    _emit();
    try {
      if (chosen == ImportSource.text) {
        await _scope();
        if (!_current(id)) return;
        final preview = await backend.parse(
          session,
          brand.id,
          ImportPayload.text(input),
        );
        if (!_current(id)) return;
        _append(preview);
        processed = 1;
      } else {
        for (final file in chosenFiles) {
          if (!_current(id) ||
              cancelRequested ||
              leads.length >= maxImportRows) {
            break;
          }
          currentFile = file.name;
          _emit();
          try {
            await _scope();
            if (!_current(id) || cancelRequested) break;
            final payload = await ImportPayload.file(file);
            if (!_current(id) || cancelRequested) break;
            final preview = await backend.parse(session, brand.id, payload);
            if (!_current(id)) return;
            _append(preview, sourceLabel: file.name);
          } catch (e) {
            if (!_current(id)) return;
            if (e is ApiFailure && [401, 402, 403].contains(e.status)) {
              _failure(e);
              break;
            }
            fileErrors.add(
              '${file.name}: ${e is ApiFailure ? e.message : 'Falha ao analisar o arquivo.'}',
            );
            if (e is ApiFailure && e.status == 429) {
              cancelRequested = true;
            }
          }
          processed++;
          _emit();
          if (cancelRequested ||
              leads.length >= maxImportRows ||
              processed >= chosenFiles.length) {
            break;
          }
          if (batchInterval > Duration.zero) {
            await Future<void>.delayed(batchInterval);
          }
        }
        if (!_current(id)) return;
        if (processed < chosenFiles.length && !blocked) {
          warnings.add(
            'Lote interrompido: $processed de ${chosenFiles.length} arquivos concluídos. Os restantes não foram analisados.',
          );
        }
      }
      if (!_current(id)) return;
      if (!blocked) {
        _reclassify();
        stage = ImportStage.review;
      } else {
        stage = ImportStage.input;
      }
    } catch (e) {
      if (_current(id)) {
        _failure(e);
        stage = ImportStage.input;
      }
    } finally {
      if (_current(id)) {
        currentFile = null;
        _emit();
      }
    }
  }

  void requestCancel() {
    if (stage == ImportStage.processing && source != ImportSource.text) {
      cancelRequested = true;
      _emit();
    }
  }

  void _append(ImportPreview preview, {String? sourceLabel}) {
    final remaining = maxImportRows - leads.length;
    if (preview.leads.length > remaining) {
      warnings.add(
        'Limite de 500 contatos por revisão. Parte do resultado não foi incluída; divida a fonte em lotes menores.',
      );
    }
    for (final j in preview.leads.take(remaining)) {
      leads.add(ImportLead.from(j, leads.isEmpty ? 0 : leads.last.index + 1));
    }
    warnings.addAll(
      preview.warnings.map((w) => sourceLabel == null ? w : '$sourceLabel: $w'),
    );
  }

  // Rebuild batch duplicate flags after merging, editing or removing rows.
  // DB duplicates from the server are retained until their identity is edited.
  // The server rechecks edited contacts at confirmation without rerunning OCR.
  void _reclassify() {
    final phones = <String, ImportLead>{},
        emails = <String, ImportLead>{},
        out = <ImportLead>[];
    for (var l in leads) {
      if (str(l.duplicateOf?['id']).startsWith('batch:')) {
        l = l.update(clearDuplicate: true);
      }
      final match =
          (l.phoneKey.isEmpty ? null : phones[l.phoneKey]) ??
          (l.emailKey.isEmpty ? null : emails[l.emailKey]);
      if (l.duplicateOf == null && match != null) {
        l = l.update(
          duplicateOf: {'id': 'batch:${match.index}', 'name': match.name},
        );
      }
      if (l.phoneKey.isNotEmpty) phones.putIfAbsent(l.phoneKey, () => l);
      if (l.emailKey.isNotEmpty) emails.putIfAbsent(l.emailKey, () => l);
      if (l.duplicateOf == null && l.allowDuplicate) {
        l = l.update(allowDuplicate: false);
      }
      out.add(l);
    }
    leads = out;
  }

  void edit(
    int id,
    Map<String, String> fields,
    List<String> tags,
    String? temperature,
  ) {
    if (stage != ImportStage.review || busy || blocked) return;
    final i = leads.indexWhere((l) => l.index == id);
    if (i < 0) return;
    final old = leads[i],
        changed =
            (fields['phone'] ?? '').trim() != old.phone.trim() ||
            (fields['email'] ?? '').trim().toLowerCase() != old.emailKey;
    leads = [...leads];
    leads[i] = old.update(
      fields: fields,
      tags: tags,
      temperature: temperature,
      setTemperature: true,
      clearDuplicate: changed,
      allowDuplicate: changed ? false : null,
    );
    _reclassify();
    _emit();
  }

  void remove(int id) {
    if (stage != ImportStage.review || busy) return;
    leads = leads.where((l) => l.index != id).toList();
    _reclassify();
    _emit();
  }

  void toggleDuplicate(int id, bool include) {
    if (stage != ImportStage.review || busy || blocked) return;
    final i = leads.indexWhere((l) => l.index == id);
    if (i < 0 || leads[i].duplicateOf == null) return;
    leads = [...leads];
    leads[i] = leads[i].update(allowDuplicate: include);
    _emit();
  }

  void setSkip(bool value) {
    if (stage == ImportStage.review && !busy) {
      skipDuplicates = value;
      _emit();
    }
  }

  void backToInput() {
    if (stage != ImportStage.review || busy) return;
    stage = ImportStage.input;
    leads = [];
    warnings = [];
    fileErrors = [];
    error = null;
    receipt = null;
    _emit();
  }

  Future<void> confirm() async {
    if (!canConfirm) return;
    final id = ++_generation;
    final rows = leads.toList(growable: false), skip = skipDuplicates;
    stage = ImportStage.confirming;
    error = null;
    _emit();
    bool submitted = false;
    try {
      await _scope();
      if (!_current(id)) return;
      submitted = true;
      final result = await backend.confirm(
        session,
        brand.id,
        rows,
        skipDuplicates: skip,
      );
      if (!_current(id)) return;
      receipt = result;
      stage = ImportStage.done;
      // Acknowledged receipt is the source of truth; never infer success
      // from the preview and never resend an entire batch automatically.
    } catch (e) {
      if (!_current(id)) return;
      _failure(e);
      if (submitted) {
        stage = ImportStage.uncertain;
        error =
            'O servidor não confirmou a gravação completa. Confira o CRM antes de tentar outra importação.';
      } else {
        stage = ImportStage.review;
      }
    } finally {
      if (_current(id)) _emit();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    super.dispose();
  }
}
