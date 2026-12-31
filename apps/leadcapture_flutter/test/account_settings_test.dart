import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'package:leadcapture_flutter/src/account_settings/api.dart';
import 'package:leadcapture_flutter/src/account_settings/controller.dart';
import 'package:leadcapture_flutter/src/account_settings/page.dart';
import 'workspace_fixture.dart';

const session = Session('fixture-token', {'id': 'qa'});

class Marker implements PasswordMarker {
  String? op;
  bool fail = false;
  @override
  Future<String?> read(String user) async => op;
  @override
  Future<void> write(String user, String operation) async {
    if (fail) throw Exception('fixture storage');
    op = operation;
  }

  @override
  Future<void> clear(String user) async {
    op = null;
  }
}

class SettingsFixture implements AccountSettingsBackend {
  String name = 'Pessoa QA', phone = '85999990000', revision = 'a' * 64;
  bool lost = false, committed = true;
  int writes = 0, profileWrites = 0;
  String? op, outcome;
  JsonMap get p => {
    'id': 'qa',
    'name': name,
    'phone': phone,
    'email': 'qa@example.invalid',
    'role': 'org',
    'account_kind': 'org',
    'revision': revision,
  };
  @override
  Future<AccountSnapshot> read(Session s, String b) async => AccountSnapshot({
    'scope': 'account_org',
    'profile': p,
    'mutation_enabled': true,
    'email_editable': false,
    'legacy_sessions_revoked': false,
    'active_brand_id': b,
    'brands': [
      {
        'id': 'brand-a',
        'name': 'Organização QA',
        'status': 'active',
        'slug': 'aurora',
        'is_default': true,
      },
      {
        'id': 'brand-b',
        'name': 'Outra organização QA',
        'status': 'active',
        'slug': 'brisa',
        'is_default': false,
      },
    ],
  });
  @override
  Future<AccountProfile> save(
    Session s,
    String b,
    String rev,
    String n,
    String f,
  ) async {
    if (rev != revision) {
      throw const ApiFailure('Revisão divergente', status: 409);
    }
    profileWrites++;
    name = n;
    phone = f;
    revision = 'b' * 64;
    return AccountProfile(p);
  }

  PasswordReceipt result(String op, String outcome) => PasswordReceipt({
    'outcome': outcome,
    'operation_id': op,
    'legacy_sessions_revoked': false,
  });
  @override
  Future<PasswordReceipt> password(
    Session s,
    String b,
    String rev,
    String operation,
    String current,
    String next,
  ) async {
    writes++;
    op = operation;
    outcome = committed ? 'committed' : 'unconfirmed';
    if (lost) throw const ApiFailure('Rede');
    return result(operation, outcome!);
  }

  @override
  Future<PasswordReceipt> receipt(
    Session s,
    String b,
    String operation, {
    required bool retire,
  }) async {
    if (operation == op && outcome == 'committed') {
      return result(operation, 'committed');
    }
    if (retire) {
      outcome = 'retired';
      return result(operation, 'retired');
    }
    return result(operation, 'unconfirmed');
  }
}

Future<void> tap(WidgetTester t, String text) async {
  final f = find.text(text).first;
  await t.ensureVisible(f);
  await t.tap(f);
  await t.pumpAndSettle();
}

void main() {
  test(
    'lost reply: only operation id persists, reload checks receipt and never repeats password',
    () async {
      final workspace = FakeWorkspace(),
          api = SettingsFixture()..lost = true,
          marker = Marker(),
          c = AccountSettingsController(session, workspace, api, marker);
      await c.initialize();
      expect(c.markerReady, true);
      expect(await c.changePassword('fixture-old', 'fixture-new-long'), false);
      expect(api.writes, 1);
      expect(marker.op, api.op);
      expect(accountOp(marker.op), true);
      c.dispose();
      final restored = AccountSettingsController(
        session,
        workspace,
        api,
        marker,
      );
      await restored.initialize();
      expect(restored.pending, api.op);
      expect(restored.editable, false);
      expect(await restored.check(), true);
      expect(restored.passwordCommitted, true);
      expect(marker.op, isNull);
      expect(api.writes, 1);
      restored.dispose();
    },
  );
  test(
    'uncommitted operation may be retired; safe marker failure prevents write',
    () async {
      final api = SettingsFixture()
            ..lost = true
            ..committed = false,
          marker = Marker(),
          c = AccountSettingsController(session, FakeWorkspace(), api, marker);
      await c.initialize();
      marker.fail = true;
      expect(await c.changePassword('fixture-old', 'fixture-new-long'), false);
      expect(api.writes, 0);
      marker.fail = false;
      expect(await c.changePassword('fixture-old', 'fixture-new-long'), false);
      expect(await c.check(), false);
      expect(c.pending, isNotNull);
      expect(await c.check(retire: true), false);
      expect(marker.op, isNull);
      expect(api.outcome, 'retired');
      expect(api.writes, 1);
      c.dispose();
    },
  );
  test('profile conflict requires reload and discards stale draft', () async {
    final api = SettingsFixture(),
        c = AccountSettingsController(session, FakeWorkspace(), api, Marker());
    await c.initialize();
    c.edit(name: 'Nome desejado');
    api.revision = 'c' * 64;
    api.name = 'Outra alteração';
    await c.saveProfile();
    expect(c.stale, true);
    expect(c.editable, false);
    await c.load();
    expect(c.dirty, false);
    expect(c.name, 'Outra alteração');
    expect(c.editable, true);
    c.dispose();
  });
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('profile, brand and password receipt flow at ${size.width}', (
      t,
    ) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = SettingsFixture()..lost = true,
          ws = FakeWorkspace(),
          marker = Marker();
      int logout = 0;
      await t.pumpWidget(
        MaterialApp(
          theme: leadTheme(),
          home: AccountSettingsPage(
            session: session,
            workspace: ws,
            api: api,
            marker: marker,
            onLogout: () async {
              logout++;
            },
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Minha conta'), findsWidgets);
      final name = find.widgetWithText(TextFormField, 'Nome');
      await t.ensureVisible(name);
      await t.enterText(name, 'Pessoa QA atualizada');
      await t.pumpAndSettle();
      await tap(t, 'Salvar dados da conta');
      expect(api.profileWrites, 0);
      await tap(t, 'Confirmar dados');
      expect(api.profileWrites, 1);
      expect(api.name, 'Pessoa QA atualizada');
      await tap(t, size.width >= 1200 ? 'Minhas marcas' : 'Marcas');
      await tap(t, 'Usar esta marca');
      expect(ws.brand, 'brand-b');
      await tap(t, 'Segurança');
      expect(find.text('Segurança da conta'), findsOneWidget);
      for (final entry in {
        'Senha atual': 'fixture-old',
        'Nova senha': 'fixture-new-long',
        'Confirmar nova senha': 'fixture-new-long',
      }.entries) {
        final f = find.widgetWithText(TextField, entry.key);
        await t.ensureVisible(f);
        await t.enterText(f, entry.value);
        await t.pumpAndSettle();
      }
      await tap(t, 'Revisar alteração de senha');
      expect(api.writes, 0);
      await tap(t, 'Alterar e sair');
      expect(api.writes, 1);
      expect(logout, 0);
      expect(marker.op, isNotNull);
      await tap(t, 'Verificar recibo');
      expect(logout, 1);
      expect(api.writes, 1);
      expect(marker.op, isNull);
      expect(t.takeException(), isNull);
    });
  }
}
