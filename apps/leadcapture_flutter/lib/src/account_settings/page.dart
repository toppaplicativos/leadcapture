import 'dart:convert';
import 'package:flutter/material.dart';
import '../backend.dart';
import '../design.dart';
import '../workspace/api.dart';
import '../workspace/desktop_navigation.dart';
import 'api.dart';
import 'controller.dart';

const _paper = Color(0xfff4f7f4),
    _border = Color(0xffdfe7df),
    _mint = Color(0xffe4f4e9),
    _warn = Color(0xff9b5f18);

class AccountSettingsPage extends StatefulWidget {
  const AccountSettingsPage({
    super.key,
    required this.session,
    required this.workspace,
    required this.api,
    required this.onLogout,
    this.marker = const SecurePasswordMarker(),
  });
  final Session session;
  final WorkspaceBackend workspace;
  final AccountSettingsBackend api;
  final PasswordMarker marker;
  final Future<void> Function() onLogout;
  @override
  State<AccountSettingsPage> createState() => _AccountSettingsPageState();
}

class _AccountSettingsPageState extends State<AccountSettingsPage> {
  late final c = AccountSettingsController(
    widget.session,
    widget.workspace,
    widget.api,
    widget.marker,
  )..initialize();
  final current = TextEditingController(),
      next = TextEditingController(),
      confirm = TextEditingController();
  int tab = 0;
  bool reveal = false;
  String? passwordError;
  @override
  void dispose() {
    current.dispose();
    next.dispose();
    confirm.dispose();
    c.dispose();
    super.dispose();
  }

  void clearPasswords() {
    current.clear();
    next.clear();
    confirm.clear();
    passwordError = null;
    reveal = false;
  }

  void snack(String msg) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  Future<bool> leave() async {
    if (c.writing || c.pending != null) {
      snack('Verifique ou encerre a tentativa de senha antes de sair.');
      return false;
    }
    if (!c.dirty) return true;
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Descartar dados não salvos?'),
            content: const Text('As alterações da conta não foram gravadas.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Continuar editando'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Descartar'),
              ),
            ],
          ),
        ) ==
        true;
  }

  Future<void> changeTab(int i) async {
    if (i == tab) return;
    if (await leave() && mounted) {
      c.discard();
      clearPasswords();
      setState(() => tab = i);
    }
  }

  Future<void> navigate(String path) async {
    if (path == '/configuracoes') return;
    await openDesktopDestination(
      context,
      path: path,
      currentPath: '/configuracoes',
      session: widget.session,
      access: c.access,
      enabled: c.ready,
      confirmLeave: () async => await leave() && mounted && c.ready,
    );
  }

  Future<void> changeBrand(BrandChoice b) async {
    if (b.id == c.brand?.id) return;
    if (await leave() && mounted) {
      c.discard();
      clearPasswords();
      await c.initialize(b);
    }
  }

  Future<void> pickBrand() async {
    if (!await leave() || !mounted) return;
    final b = await showModalBottomSheet<BrandChoice>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Organização')),
            for (final x in c.choices)
              ListTile(
                title: Text(x.name),
                leading: const Icon(Icons.business_outlined),
                trailing: x.id == c.brand?.id
                    ? const Icon(Icons.check, color: emerald)
                    : null,
                enabled: x.available,
                onTap: x.available ? () => Navigator.pop(ctx, x) : null,
              ),
          ],
        ),
      ),
    );
    if (mounted && b != null && b.id != c.brand?.id) {
      c.discard();
      clearPasswords();
      await c.initialize(b);
    }
  }

  Future<void> saveProfile() async {
    final p = c.profile;
    if (p == null || !c.editable || !c.dirty) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Salvar dados da conta?'),
        content: const Text(
          'O nome e o telefone são da conta da organização, não apenas da marca selecionada. O e-mail de acesso permanece inalterado.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Voltar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirmar dados'),
          ),
        ],
      ),
    );
    if (yes == true && mounted && c.profile?.revision == p.revision) {
      await c.saveProfile();
    }
  }

  Future<void> password() async {
    if (!c.editable || !c.markerReady) return;
    final old = current.text.trim(), newPassword = next.text;
    if (old.isEmpty ||
        utf8.encode(old).length > 72 ||
        newPassword.runes.length < 12 ||
        utf8.encode(newPassword).length > 72 ||
        newPassword != newPassword.trim() ||
        newPassword == old ||
        newPassword != confirm.text) {
      setState(
        () => passwordError =
            'Confira a senha atual e a confirmação. Use 12 caracteres ou mais, até 72 bytes e sem espaços nas extremidades.',
      );
      return;
    }
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Alterar senha da organização?'),
        content: const Text(
          'A senha afeta toda a sua conta. Após a confirmação, este dispositivo será desconectado. Sessões exclusivas do Radar serão invalidadas; outras sessões do legado podem permanecer até expirar.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Voltar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Alterar e sair'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    setState(clearPasswords);
    final done = await c.changePassword(old, newPassword);
    if (done && mounted) await widget.onLogout();
  }

  Future<void> check({bool retire = false}) async {
    if (retire) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Cancelar tentativa de senha?'),
          content: const Text(
            'Se a alteração não foi gravada, o servidor encerrará esta operação para impedir uma execução atrasada. Se já ocorreu, o recibo será confirmado.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Voltar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Encerrar tentativa'),
            ),
          ],
        ),
      );
      if (yes != true || !mounted) return;
    }
    final done = await c.check(retire: retire);
    if (done && mounted) await widget.onLogout();
  }

  Widget panel(
    Widget child, {
    Color color = Colors.white,
    EdgeInsets padding = const EdgeInsets.all(17),
  }) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: color,
      border: Border.all(color: _border),
      borderRadius: BorderRadius.circular(18),
    ),
    child: child,
  );
  Widget title(String a, [String? b]) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        a,
        style: const TextStyle(
          fontSize: 23,
          fontWeight: FontWeight.w800,
          height: 1.2,
        ),
      ),
      if (b != null) ...[
        const SizedBox(height: 5),
        Text(
          b,
          style: const TextStyle(fontSize: 12, color: muted, height: 1.4),
        ),
      ],
    ],
  );
  Widget notice(
    String msg, {
    IconData icon = Icons.info_outline,
    Color color = _mint,
  }) => panel(
    Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: emerald, size: 20),
        const SizedBox(width: 9),
        Expanded(
          child: Text(msg, style: const TextStyle(fontSize: 12, height: 1.4)),
        ),
      ],
    ),
    color: color,
    padding: const EdgeInsets.all(12),
  );
  Widget badge(String name, {Color color = _mint}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Text(
      name,
      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
    ),
  );
  Widget top(bool compact) => Container(
    color: Colors.white,
    padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 20, vertical: 10),
    child: Row(
      children: [
        IconButton(
          tooltip: 'Voltar ao assistente',
          onPressed: () => navigate('/assistente'),
          icon: const Icon(Icons.arrow_back),
        ),
        const Icon(Icons.settings_outlined, color: emerald),
        const SizedBox(width: 7),
        const Expanded(
          child: Text(
            'Configurações',
            style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
          ),
        ),
        IconButton(
          key: const Key('organization-management-native'),
          tooltip: 'Gerenciar organização',
          onPressed: () => navigate('/configuracoes/organizacao'),
          icon: const Icon(Icons.business_center_outlined),
        ),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: compact ? 140 : 270),
          child: TextButton.icon(
            onPressed: pickBrand,
            icon: const Icon(Icons.business_outlined, size: 18),
            label: Text(
              c.brand?.name ?? 'Organização',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        if (!compact)
          IconButton(
            tooltip: 'Sair',
            onPressed: () async {
              if (await leave()) {
                clearPasswords();
                await widget.onLogout();
              }
            },
            icon: const Icon(Icons.logout),
          ),
      ],
    ),
  );
  Widget tabs() => Container(
    color: Colors.white,
    width: double.infinity,
    padding: const EdgeInsets.fromLTRB(12, 7, 12, 8),
    child: Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600),
        child: SizedBox(
          width: double.infinity,
          child: SegmentedButton<int>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: 0,
                label: Text('Conta'),
                icon: Icon(Icons.person_outline),
              ),
              ButtonSegment(
                value: 1,
                label: Text('Marcas'),
                icon: Icon(Icons.business_outlined),
              ),
              ButtonSegment(
                value: 2,
                label: Text('Segurança'),
                icon: Icon(Icons.lock_outline),
              ),
            ],
            selected: {tab},
            onSelectionChanged: (v) => changeTab(v.first),
          ),
        ),
      ),
    ),
  );
  Widget skeleton() => ListView(
    padding: const EdgeInsets.all(18),
    children: [
      for (var i = 0; i < 5; i++)
        Container(
          height: i == 0 ? 46 : 77,
          margin: const EdgeInsets.only(bottom: 10),
          decoration: BoxDecoration(
            color: i == 0 ? _border : Colors.white,
            borderRadius: BorderRadius.circular(14),
          ),
          padding: const EdgeInsets.all(15),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Container(width: 160, height: 15, color: _border),
          ),
        ),
    ],
  );
  Widget account() {
    final p = c.profile;
    if (p == null) return notice('Dados da conta não confirmados.');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        title('Minha conta', 'Identidade do proprietário da organização.'),
        const SizedBox(height: 14),
        panel(
          Row(
            children: [
              CircleAvatar(
                radius: 31,
                backgroundColor: _mint,
                foregroundColor: emerald,
                child: Text(
                  p.name.isNotEmpty
                      ? p.name.characters.first.toUpperCase()
                      : 'O',
                  style: const TextStyle(
                    fontSize: 25,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      p.name,
                      style: const TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      p.email,
                      style: const TextStyle(color: muted, fontSize: 12),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 6),
                    badge('Proprietário • conta da organização'),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        notice(
          'Nome e telefone valem para todas as marcas da sua conta. O e-mail de acesso exige confirmação específica e não é alterado neste piloto.',
        ),
        if (c.snapshot?.editable != true) ...[
          const SizedBox(height: 10),
          notice('Edição ainda não habilitada para esta conta.'),
        ],
        const SizedBox(height: 14),
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              title('Dados pessoais'),
              const SizedBox(height: 14),
              TextFormField(
                key: ValueKey('${p.id}-${p.revision}-name'),
                initialValue: c.name,
                enabled: c.editable,
                maxLength: 120,
                onChanged: (v) => c.edit(name: v),
                decoration: const InputDecoration(
                  labelText: 'Nome',
                  prefixIcon: Icon(Icons.person_outline),
                  counterText: '',
                ),
              ),
              const SizedBox(height: 11),
              TextFormField(
                key: ValueKey('${p.id}-${p.revision}-email'),
                initialValue: p.email,
                readOnly: true,
                decoration: const InputDecoration(
                  labelText: 'E-mail de acesso',
                  prefixIcon: Icon(Icons.mail_outline),
                  suffixIcon: Icon(Icons.lock_outline, size: 19),
                ),
              ),
              const SizedBox(height: 11),
              TextFormField(
                key: ValueKey('${p.id}-${p.revision}-phone'),
                initialValue: c.phone,
                enabled: c.editable,
                maxLength: 30,
                keyboardType: TextInputType.phone,
                onChanged: (v) => c.edit(phone: v),
                decoration: const InputDecoration(
                  labelText: 'Telefone (opcional)',
                  prefixIcon: Icon(Icons.phone_outlined),
                  counterText: '',
                ),
              ),
              const SizedBox(height: 17),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: c.editable && c.dirty && c.name.trim().isNotEmpty
                      ? saveProfile
                      : null,
                  icon: const Icon(Icons.save_outlined),
                  label: const Text('Salvar dados da conta'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              title('Preferências e recursos'),
              const SizedBox(height: 8),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(
                  Icons.notifications_outlined,
                  color: emerald,
                ),
                title: const Text('Notificações'),
                subtitle: const Text('Preferências da conta e avisos'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => navigate('/notificacoes'),
              ),
              const Divider(height: 1),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.people_outline, color: emerald),
                title: const Text('Tipos de clientes'),
                subtitle: const Text('Gerencie a classificação da carteira'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => navigate('/clientes'),
              ),
              const Divider(height: 1),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.privacy_tip_outlined, color: emerald),
                title: const Text('Privacidade e dados'),
                subtitle: const Text('Solicitações e protocolos da conta'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => navigate('/privacidade/solicitacoes'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget brands() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      title('Minhas marcas', 'Identidade e contexto de cada operação.'),
      const SizedBox(height: 12),
      notice(
        'Trocar a marca muda o contexto das ferramentas. Seus dados de conta continuam os mesmos.',
      ),
      const SizedBox(height: 12),
      if (c.snapshot?.brands.isEmpty ?? true)
        notice('Nenhuma marca própria confirmada.'),
      for (final b in c.snapshot?.brands ?? <AccountBrand>[]) ...[
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: _mint,
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Text(
                      b.name.isNotEmpty
                          ? b.name.characters.first.toUpperCase()
                          : 'M',
                      style: const TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w800,
                        color: emerald,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          b.name,
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 17,
                          ),
                        ),
                        Text(
                          b.slug,
                          style: const TextStyle(color: muted, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  if (c.brand?.id == b.id)
                    const Icon(Icons.check_circle, color: emerald),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 7,
                runSpacing: 5,
                children: [
                  badge(
                    c.snapshot?.activeId == b.id
                        ? 'Marca atual'
                        : b.active
                        ? 'Disponível'
                        : b.status,
                  ),
                  if (b.isDefault)
                    badge('Padrão', color: const Color(0xffedf0ed)),
                ],
              ),
              const SizedBox(height: 10),
              if (c.brand?.id == b.id)
                OutlinedButton.icon(
                  onPressed: () => navigate('/loja'),
                  icon: const Icon(Icons.storefront_outlined),
                  label: const Text('Configurar identidade e loja'),
                )
              else if (b.active)
                FilledButton.tonalIcon(
                  onPressed: c.writing
                      ? null
                      : () => changeBrand(
                          BrandChoice(b.id, b.name, status: b.status),
                        ),
                  icon: const Icon(Icons.swap_horiz),
                  label: const Text('Usar esta marca'),
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
      ],
      notice(
        'Criação e exclusão de marcas ainda não foram migradas neste piloto; nenhuma ação destrutiva é oferecida.',
      ),
    ],
  );
  Widget pwdField(String label, TextEditingController controller) => TextField(
    controller: controller,
    enabled: c.editable && c.markerReady,
    obscureText: !reveal,
    autocorrect: false,
    enableSuggestions: false,
    decoration: InputDecoration(
      labelText: label,
      prefixIcon: const Icon(Icons.lock_outline),
    ),
    onChanged: (_) => setState(() => passwordError = null),
  );
  Widget security() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      title(
        'Segurança da conta',
        'Controle o acesso sem comprometer a operação.',
      ),
      const SizedBox(height: 13),
      notice(
        'A senha é alterada para toda a conta. Sessões dedicadas do Radar perdem validade; sessões legadas podem continuar até expirar.',
        icon: Icons.shield_outlined,
      ),
      const SizedBox(height: 13),
      if (c.pending != null)
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              title(
                'Tentativa pendente',
                'Não reenvie sua senha. Consulte o recibo ou encerre a operação.',
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: c.writing ? null : () => check(),
                icon: const Icon(Icons.receipt_long_outlined),
                label: const Text('Verificar recibo'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: c.writing ? null : () => check(retire: true),
                child: const Text('Cancelar tentativa'),
              ),
            ],
          ),
        )
      else ...[
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(child: title('Alterar senha')),
                  IconButton(
                    tooltip: reveal ? 'Ocultar senhas' : 'Mostrar senhas',
                    onPressed: c.editable
                        ? () => setState(() => reveal = !reveal)
                        : null,
                    icon: Icon(
                      reveal
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              pwdField('Senha atual', current),
              const SizedBox(height: 10),
              pwdField('Nova senha', next),
              const SizedBox(height: 10),
              pwdField('Confirmar nova senha', confirm),
              const SizedBox(height: 9),
              const Text(
                'Use pelo menos 12 caracteres, até 72 bytes, sem espaços nas extremidades. Nenhuma senha é armazenada neste dispositivo pelo formulário.',
                style: TextStyle(fontSize: 12, color: muted),
              ),
              if (passwordError != null) ...[
                const SizedBox(height: 8),
                Text(
                  passwordError!,
                  style: const TextStyle(color: _warn, fontSize: 12),
                ),
              ],
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed:
                      c.editable &&
                          c.markerReady &&
                          current.text.isNotEmpty &&
                          next.text.isNotEmpty &&
                          confirm.text.isNotEmpty
                      ? password
                      : null,
                  icon: const Icon(Icons.lock_reset),
                  label: const Text('Revisar alteração de senha'),
                ),
              ),
            ],
          ),
        ),
        if (!c.markerReady) ...[
          const SizedBox(height: 10),
          notice(
            'O armazenamento seguro da tentativa não está disponível. Alteração de senha bloqueada.',
            icon: Icons.warning_amber_outlined,
            color: Colors.white,
          ),
        ],
      ],
      const SizedBox(height: 14),
      panel(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            title('Sessão atual'),
            const SizedBox(height: 8),
            const Text('Encerre o acesso neste dispositivo quando terminar.'),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: c.writing
                  ? null
                  : () async {
                      if (c.pending != null) {
                        snack('Verifique a tentativa de senha antes de sair.');
                        return;
                      }
                      if (await leave()) {
                        clearPasswords();
                        await widget.onLogout();
                      }
                    },
              icon: const Icon(Icons.logout),
              label: const Text('Sair da conta'),
            ),
          ],
        ),
      ),
    ],
  );
  Widget side() => panel(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.settings_outlined, size: 34, color: emerald),
        const SizedBox(height: 12),
        title('Configurações', 'Conta, contexto e segurança'),
        const SizedBox(height: 12),
        for (final e in {
          0: 'Minha conta',
          1: 'Minhas marcas',
          2: 'Segurança',
        }.entries)
          ListTile(
            contentPadding: EdgeInsets.zero,
            selected: tab == e.key,
            leading: Icon(
              e.key == 0
                  ? Icons.person_outline
                  : e.key == 1
                  ? Icons.business_outlined
                  : Icons.lock_outline,
              color: tab == e.key ? emerald : muted,
            ),
            title: Text(e.value),
            onTap: () => changeTab(e.key),
            trailing: tab == e.key
                ? const Icon(Icons.chevron_right, color: emerald)
                : null,
          ),
      ],
    ),
  );
  Widget body() => ListView(
    padding: const EdgeInsets.all(18),
    children: [
      if (c.loading || c.writing) const LinearProgressIndicator(),
      if (c.error != null) ...[
        notice(c.error!, icon: Icons.error_outline, color: Colors.white),
        const SizedBox(height: 10),
      ],
      if (c.info != null) ...[
        notice(c.info!, icon: Icons.verified_outlined),
        const SizedBox(height: 10),
      ],
      if (c.stale || c.profile == null) ...[
        OutlinedButton.icon(
          onPressed: c.loading || c.writing ? null : c.load,
          icon: const Icon(Icons.refresh),
          label: const Text('Atualizar dados'),
        ),
        const SizedBox(height: 10),
      ],
      if (c.pending != null && tab != 2) ...[
        notice(
          'Existe uma alteração de senha pendente. Abra Segurança para resolver.',
        ),
        const SizedBox(height: 9),
        FilledButton(
          onPressed: () => setState(() => tab = 2),
          child: const Text('Ver tentativa pendente'),
        ),
        const SizedBox(height: 12),
      ],
      if (tab == 0) account() else if (tab == 1) brands() else security(),
    ],
  );
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (context, _) {
      final mobile = MediaQuery.sizeOf(context).width < 720;
      return PopScope(
        canPop: !c.blocked,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) {
            snack('Salve, descarte ou confira a tentativa antes de sair.');
          }
        },
        child: Scaffold(
          backgroundColor: _paper,
          body: SafeArea(
            child: Column(
              children: [
                top(mobile),
                const Divider(height: 1),
                Expanded(
                  child: DesktopMenuFrame(
                    currentPath: '/configuracoes',
                    access: c.access,
                    enabled: !c.writing,
                    onPath: navigate,
                    child: c.initial
                        ? skeleton()
                        : !c.ready
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.settings_outlined,
                                    size: 48,
                                    color: muted,
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    c.error ?? 'Conta indisponível.',
                                    textAlign: TextAlign.center,
                                  ),
                                  const SizedBox(height: 14),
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
                            builder: (context, b) {
                              if (b.maxWidth >= 850) {
                                return Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    SizedBox(
                                      width: 300,
                                      child: Padding(
                                        padding: const EdgeInsets.all(18),
                                        child: side(),
                                      ),
                                    ),
                                    const VerticalDivider(width: 1),
                                    Expanded(
                                      child: Center(
                                        child: ConstrainedBox(
                                          constraints: const BoxConstraints(
                                            maxWidth: 780,
                                          ),
                                          child: body(),
                                        ),
                                      ),
                                    ),
                                  ],
                                );
                              }
                              return Column(
                                children: [
                                  tabs(),
                                  Expanded(child: body()),
                                ],
                              );
                            },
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
