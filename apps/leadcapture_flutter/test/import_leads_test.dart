import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/crm/page.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/import_leads/api.dart';
import 'package:leadcapture_flutter/src/import_leads/controller.dart';
import 'package:leadcapture_flutter/src/import_leads/dialog.dart';
import 'package:leadcapture_flutter/src/import_leads/picker.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'crm_test.dart' show FakeCrm, CrmWorkspace;

const session = Session('fixture-token', {'id': 'qa'});
const brand = BrandChoice('brand-a', 'Aurora Studio · QA');

class ImportWorkspace extends CrmWorkspace {
  bool importEnabled = true;
  @override
  Future<WorkspaceAccess> access(Session s, String id) async => WorkspaceAccess(
    brandActive: true,
    maintenance: false,
    agentEnabled: true,
    modules: {
      'prospect_radar': true,
      'lead_import': importEnabled,
      'whatsapp': true,
    },
  );
}

JsonMap row(String name, String email, {String? phone, JsonMap? duplicate}) => {
  'name': name,
  'phone': phone,
  'email': email,
  'company': 'Empresa QA',
  'city': 'Fortaleza',
  'state': 'CE',
  'interest': 'Orçamento',
  'temperature': 'morno',
  'notes': 'Registro fictício',
  'tags': ['new', 'smart-import'],
  'warnings': [],
  'duplicateOf': duplicate,
  'raw': {'private': 'not for write'},
};

class FakeImport implements SmartImportBackend {
  final calls = <ImportPayload>[];
  List<ImportLead>? sent;
  int confirmations = 0;
  bool failConfirm = false;
  Completer<ImportPreview>? pending;
  bool mixed = false;
  @override
  Future<ImportPreview> parse(Session s, String b, ImportPayload p) async {
    expect(b, 'brand-a');
    calls.add(p);
    if (pending != null) return pending!.future;
    if (p.mode != 'text') {
      return ImportPreview([
        row(p.fileName ?? 'Foto', 'repeat@example.invalid'),
      ], []);
    }
    return ImportPreview([
      row('Café Aurora', 'cafe@example.invalid', phone: '+5585000000001'),
      row(
        'Ateliê Brisa',
        'old@example.invalid',
        duplicate: {'id': 'db-1', 'name': 'Contato anterior'},
      ),
      row('Horizonte', 'horizonte@example.invalid'),
    ], []);
  }

  @override
  Future<ImportReceipt> confirm(
    Session s,
    String b,
    List<ImportLead> leads, {
    required bool skipDuplicates,
  }) async {
    confirmations++;
    sent = leads;
    if (failConfirm) throw const ApiFailure('Timeout');
    final skipped = skipDuplicates ? leads.where((l) => l.duplicate).length : 0;
    return ImportReceipt(
      total: leads.length,
      imported: leads.length - skipped - (mixed ? 1 : 0),
      skipped: skipped,
      errors: mixed
          ? [
              {'name': 'Horizonte', 'error': 'Não foi possível salvar.'},
            ]
          : [],
    );
  }
}

class FakePicker implements ImportFilePicker {
  List<ImportFile> picked = [];
  int reads = 0, selections = 0;
  @override
  bool get cameraAvailable => true;
  ImportFile file(String name, {int size = 3}) => ImportFile(
    name: name,
    size: size,
    mimeType: '',
    read: () async {
      reads++;
      return Uint8List.fromList([1, 2, 3]);
    },
  );
  @override
  Future<List<ImportFile>> recoverPhoto() async => [];
  @override
  Future<List<ImportFile>> select(ImportSource source) async {
    selections++;
    return picked;
  }
}

SmartImportController controller(
  FakeImport backend,
  ImportWorkspace workspace,
  FakePicker picker,
) => SmartImportController(
  session: session,
  brand: brand,
  workspace: workspace,
  backend: backend,
  picker: picker,
  batchInterval: Duration.zero,
);

void main() {
  test(
    'HTTP contracts: parse modes, base64, tenant, recheck, partial receipt and no raw provider data',
    () async {
      final calls = <String>[];
      final backend = HttpSmartImportBackend(
        client: MockClient((r) async {
          expect(r.headers['Authorization'], 'Bearer fixture-token');
          expect(r.headers['x-brand-id'], 'brand-a');
          expect(r.followRedirects, isFalse);
          calls.add(r.url.path);
          final j = jsonDecode(r.body);
          if (r.url.path.endsWith('/parse')) {
            expect(j['mode'], 'file');
            expect(j['payload'], 'AQID');
            expect(j['fileName'], 'contacts.csv');
            expect(j['mimeType'], 'text/csv');
            return http.Response(
              jsonEncode({
                'success': true,
                'preview': {
                  'leads': [row('A', 'a@example.invalid')],
                  'pipelineWarnings': [],
                },
              }),
              200,
            );
          }
          expect(j['recheckDuplicates'], true);
          expect(j['skipDuplicates'], true);
          expect(j['leads'][0].containsKey('raw'), false);
          return http.Response(
            '{"success":true,"total":3,"imported":1,"skipped":1,"errors":[{"name":"C","error":"Falha"}]}',
            200,
          );
        }),
      );
      final picker = FakePicker();
      final parsed = await backend.parse(
        session,
        brand.id,
        await ImportPayload.file(picker.file('contacts.csv')),
      );
      final leads = [
        for (int i = 0; i < 3; i++) ImportLead.from(parsed.leads.first, i),
      ];
      final receipt = await backend.confirm(
        session,
        brand.id,
        leads,
        skipDuplicates: true,
      );
      expect(receipt.imported, 1);
      expect(receipt.skipped, 1);
      expect(receipt.errors.length, 1);
      expect(calls, ['/api/lead-import/parse', '/api/lead-import/confirm']);
    },
  );
  test(
    'provider auth is distinct from session expiry; invalid receipt is rejected',
    () async {
      final a = HttpSmartImportBackend(
        client: MockClient(
          (r) async =>
              http.Response('{"code":"AI_AUTH","error":"provider error"}', 401),
        ),
      );
      await expectLater(
        a.parse(session, brand.id, ImportPayload.text('QA')),
        throwsA(
          isA<ApiFailure>()
              .having((e) => e.status, 'status', isNull)
              .having((e) => e.message, 'message', contains('Chave de IA')),
        ),
      );
      expect(
        () => ImportReceipt.from({
          'total': 3,
          'imported': 3,
          'skipped': 1,
          'errors': [],
        }, 3),
        throwsA(isA<ApiFailure>()),
      );
    },
  );
  test(
    'multi-file dedup, read on Analyze only, remove and corrected identity',
    () async {
      final api = FakeImport(),
          picker = FakePicker(),
          c = controller(api, ImportWorkspace(), picker);
      c.selectSource(ImportSource.documents);
      picker.picked = [
        picker.file('first.png'),
        picker.file('second.pdf'),
        picker.file('big.jpg', size: maxImportBytes + 1),
      ];
      await c.choose();
      expect(picker.reads, 0);
      expect(api.calls, isEmpty);
      expect(c.files.length, 2);
      await c.analyze();
      expect(picker.reads, 2);
      expect(c.leads.length, 2);
      expect(c.duplicates, 1);
      expect(c.expected, 1);
      c.remove(c.leads.first.index);
      expect(c.duplicates, 0);
      expect(c.expected, 1);
      c.backToInput();
      c.selectSource(ImportSource.text);
      c.setText('QA');
      await c.analyze();
      expect(c.duplicates, 1);
      final duplicate = c.leads[1];
      c.edit(
        duplicate.index,
        {...duplicate.fields, 'email': 'corrected@example.invalid'},
        duplicate.tags,
        duplicate.temperature,
      );
      expect(c.duplicates, 0);
      expect(c.expected, 3);
      expect(api.confirmations, 0);
      await c.confirm();
      expect(api.sent![1].email, 'corrected@example.invalid');
      expect(c.receipt!.imported, 3);
      c.dispose();
    },
  );
  test(
    'explicit inclusion, cancel between files, scope checks and ambiguous confirm no retry',
    () async {
      final api = FakeImport(),
          w = ImportWorkspace(),
          picker = FakePicker(),
          c = controller(api, w, picker);
      c.selectSource(ImportSource.documents);
      picker.picked = [picker.file('a.png'), picker.file('b.png')];
      await c.choose();
      api.pending = Completer<ImportPreview>();
      final processing = c.analyze();
      await Future<void>.delayed(Duration.zero);
      c.requestCancel();
      api.pending!.complete(ImportPreview([row('A', 'a@example.invalid')], []));
      await processing;
      expect(api.calls.length, 1);
      expect(c.stage, ImportStage.review);
      expect(c.warnings.single, contains('Lote interrompido'));
      c.backToInput();
      c.selectSource(ImportSource.text);
      c.setText('QA');
      api.pending = null;
      await c.analyze();
      c.toggleDuplicate(c.leads[1].index, true);
      expect(c.expected, 3);
      api.failConfirm = true;
      await c.confirm();
      expect(api.sent![1].allowDuplicate, true);
      expect(c.stage, ImportStage.uncertain);
      expect(c.needsRefresh, true);
      await c.confirm();
      expect(api.confirmations, 1);
      c.dispose();
      final blocked = controller(FakeImport(), w, picker);
      blocked.setText('QA');
      await blocked.analyze();
      w.importEnabled = false;
      await blocked.confirm();
      expect(blocked.blocked, true);
      expect(blocked.leads, isEmpty);
      blocked.dispose();
    },
  );
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets(
      'CRM import review, edit and confirmed result at ${size.width}',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final api = FakeImport()..mixed = true, crm = FakeCrm();
        await tester.pumpWidget(
          MaterialApp(
            theme: leadTheme(),
            home: CrmPage(
              session: session,
              workspace: ImportWorkspace(),
              backend: crm,
              onLogout: () async {},
              importBackend: api,
              importPicker: FakePicker(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('open-smart-import')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('import-text')),
          'Café, Ateliê e Horizonte',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('import-analyze')));
        await tester.pumpAndSettle();
        expect(find.text('Revise antes de importar'), findsOneWidget);
        expect(api.confirmations, 0);
        await tester.ensureVisible(find.byTooltip('Editar Café Aurora'));
        await tester.tap(find.byTooltip('Editar Café Aurora'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('import-edit-name')),
          'Café Aurora Revisado',
        );
        await tester.tap(find.text('Salvar revisão'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('import-confirm')));
        await tester.pumpAndSettle();
        expect(api.confirmations, 0);
        await tester.tap(find.text('Confirmar importação'));
        await tester.pumpAndSettle();
        expect(api.confirmations, 1);
        expect(api.sent![0].name, 'Café Aurora Revisado');
        expect(find.text('1 contato importado'), findsOneWidget);
        await tester.tap(find.text('Voltar ao CRM'));
        await tester.pumpAndSettle();
        expect(find.byType(SmartImportDialog), findsNothing);
        expect(
          crm.calls.where((c) => c.startsWith('list:')).length,
          greaterThan(1),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}
