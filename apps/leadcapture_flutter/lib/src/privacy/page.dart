import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../backend.dart';
import '../qa_mode.dart';
import '../design.dart';
import '../workspace/api.dart' show WorkspaceBackend, WorkspaceAccess;
import '../workspace/desktop_navigation.dart';
import 'api.dart';
import 'controller.dart';

const _ink = Color(0xff18352b),
    _paper = Color(0xfff2f5f1),
    _line = Color(0xffdfe7de),
    _mint = Color(0xffe4f2e7),
    _accent = Color(0xff176347),
    _warning = Color(0xffa45c23);
Future<void> _policy(BuildContext context, String url) async {
  if (!permitsQaNavigation(context)) return;
  final uri = Uri.parse(url);
  try {
    if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
  } catch (_) {}
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Não foi possível abrir o link.')),
    );
  }
}

Widget _panel(Widget child, {Color color = Colors.white}) => Container(
  padding: const EdgeInsets.all(20),
  decoration: BoxDecoration(
    color: color,
    borderRadius: BorderRadius.circular(20),
    border: Border.all(color: _line),
  ),
  child: child,
);
Widget _title(String title, [String? sub]) => Column(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    Text(
      title,
      style: const TextStyle(
        color: _ink,
        fontSize: 23,
        fontWeight: FontWeight.w800,
        height: 1.15,
      ),
    ),
    if (sub != null) ...[
      const SizedBox(height: 8),
      Text(
        sub,
        style: const TextStyle(color: muted, fontSize: 13, height: 1.5),
      ),
    ],
  ],
);
Widget _notice(String text, {IconData icon = Icons.shield_outlined}) => Row(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    Icon(icon, size: 20, color: _accent),
    const SizedBox(width: 10),
    Expanded(
      child: Text(
        text,
        style: const TextStyle(fontSize: 13, height: 1.45, color: _ink),
      ),
    ),
  ],
);
Widget _status(String text) => Container(
  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
  decoration: BoxDecoration(
    color: _mint,
    borderRadius: BorderRadius.circular(20),
  ),
  child: Text(
    text,
    style: const TextStyle(
      fontWeight: FontWeight.w700,
      color: _accent,
      fontSize: 12,
    ),
  ),
);

class PublicPrivacyPage extends StatelessWidget {
  const PublicPrivacyPage({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _paper,
    body: SafeArea(
      child: Column(
        children: [
          Container(
            color: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Voltar',
                  onPressed: () => Navigator.pushNamedAndRemoveUntil(
                    context,
                    '/',
                    (_) => false,
                  ),
                  icon: const Icon(Icons.arrow_back),
                ),
                const Expanded(child: Wordmark()),
                TextButton(
                  onPressed: () =>
                      Navigator.pushNamed(context, '/privacidade/solicitacoes'),
                  child: const Text('Minha conta'),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: LayoutBuilder(
              builder: (ctx, b) {
                final wide = b.maxWidth >= 900;
                final hero = _panel(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 58,
                        height: 58,
                        decoration: BoxDecoration(
                          color: _mint,
                          borderRadius: BorderRadius.circular(17),
                        ),
                        child: const Icon(
                          Icons.privacy_tip_outlined,
                          size: 32,
                          color: _accent,
                        ),
                      ),
                      const SizedBox(height: 20),
                      const Text(
                        'Seus dados.\nSuas escolhas.',
                        style: TextStyle(
                          fontSize: 36,
                          fontWeight: FontWeight.w900,
                          height: 1.04,
                          color: _ink,
                        ),
                      ),
                      const SizedBox(height: 13),
                      const Text(
                        'Central de privacidade LeadCapture',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: _accent,
                        ),
                      ),
                      const SizedBox(height: 16),
                      const Text(
                        'Consulte as orientações da sua conta, os canais de atendimento e as solicitações de exclusão. Você pode acessar esta página pelo navegador, sem instalar o aplicativo.',
                        style: TextStyle(
                          fontSize: 15,
                          height: 1.6,
                          color: muted,
                        ),
                      ),
                      const SizedBox(height: 25),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: () => Navigator.pushNamed(
                            context,
                            '/privacidade/solicitacoes',
                          ),
                          icon: const Icon(Icons.account_circle_outlined),
                          label: const Text('Entrar e gerenciar dados'),
                        ),
                      ),
                      const SizedBox(height: 12),
                      _notice(
                        'Registrar uma solicitação não é o mesmo que excluir os dados. O estado será informado separadamente.',
                        icon: Icons.info_outline,
                      ),
                    ],
                  ),
                );
                final links = Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _panel(
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _title(
                            'Direitos e informações',
                            'A política publicada explica como a LeadCapture trata seus dados.',
                          ),
                          const SizedBox(height: 14),
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(
                              Icons.description_outlined,
                              color: _accent,
                            ),
                            title: const Text('Política de privacidade'),
                            subtitle: const Text('Documento publicado no site'),
                            trailing: const Icon(Icons.open_in_new, size: 18),
                            onTap: () => _policy(
                              context,
                              'https://app.leadcapture.online/privacy',
                            ),
                          ),
                          const Divider(),
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(
                              Icons.integration_instructions_outlined,
                              color: _accent,
                            ),
                            title: const Text(
                              'Exclusão de dados de integrações',
                            ),
                            subtitle: const Text(
                              'Orientações existentes para Meta e Instagram',
                            ),
                            trailing: const Icon(Icons.open_in_new, size: 18),
                            onTap: () => _policy(
                              context,
                              'https://app.leadcapture.online/privacy/data-deletion',
                            ),
                          ),
                          const Divider(),
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(
                              Icons.article_outlined,
                              color: _accent,
                            ),
                            title: const Text('Termos de uso'),
                            trailing: const Icon(Icons.open_in_new, size: 18),
                            onTap: () => _policy(
                              context,
                              'https://app.leadcapture.online/terms',
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    _panel(
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _title(
                            'Não consegue entrar?',
                            'O canal publicado para direitos de privacidade é contato@leadcapture.online. Não envie senhas, códigos ou documentos pessoais por este formulário.',
                          ),
                          const SizedBox(height: 14),
                          OutlinedButton.icon(
                            onPressed: () => _policy(
                              context,
                              'mailto:contato@leadcapture.online?subject=Solicita%C3%A7%C3%A3o%20de%20privacidade',
                            ),
                            icon: const Icon(Icons.mail_outline),
                            label: const Text('Abrir e-mail de contato'),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
                return SingleChildScrollView(
                  padding: EdgeInsets.all(wide ? 28 : 15),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1050),
                      child: wide
                          ? Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(child: hero),
                                const SizedBox(width: 20),
                                Expanded(child: links),
                              ],
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                hero,
                                const SizedBox(height: 14),
                                links,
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
    ),
  );
}

class PrivacyEntry extends StatefulWidget {
  const PrivacyEntry({
    super.key,
    required this.auth,
    required this.store,
    required this.api,
    required this.marker,
    this.verified,
    this.workspace,
  });
  final WorkspaceBackend? workspace;
  final LeadBackend auth;
  final SessionStore store;
  final PrivacyBackend api;
  final PrivacyMarker marker;
  final Session? verified;
  @override
  State<PrivacyEntry> createState() => _PrivacyEntryState();
}

class _PrivacyEntryState extends State<PrivacyEntry> {
  Session? session;
  String? error;
  bool loading = true;
  @override
  void initState() {
    super.initState();
    restore();
  }

  void login() {
    if (mounted) {
      Navigator.pushNamedAndRemoveUntil(
        context,
        '/login',
        (_) => false,
        arguments: '/privacidade/solicitacoes',
      );
    }
  }

  Future<void> restore() async {
    if (mounted) setState(() => loading = true);
    try {
      var s = widget.verified;
      if (s == null) {
        final token = await widget.store.read();
        if (token == null || token.isEmpty) {
          login();
          return;
        }
        s = await widget.auth.verify(token);
      }
      if (s.user['radar_only'] == true) {
        login();
        return;
      }
      if (mounted) setState(() => session = s);
    } catch (e) {
      if (e is ApiFailure && e.invalidSession) {
        await widget.store.clear();
        login();
        return;
      }
      if (mounted) {
        setState(() => error = 'Não foi possível verificar sua conta.');
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> logout() async {
    await widget.store.clear();
    login();
  }

  @override
  Widget build(BuildContext context) {
    if (session != null) {
      return PrivacyAccountPage(
        session: session!,
        workspace: widget.workspace,
        api: widget.api,
        marker: widget.marker,
        onLogout: logout,
      );
    }
    return Scaffold(
      backgroundColor: _paper,
      body: SafeArea(
        child: Center(
          child: loading
              ? const CircularProgressIndicator()
              : Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.privacy_tip_outlined,
                        size: 48,
                        color: _accent,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        error ?? 'Entre na sua conta para continuar.',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: restore,
                        child: const Text('Tentar novamente'),
                      ),
                      TextButton(
                        onPressed: () =>
                            Navigator.pushNamed(context, '/privacidade'),
                        child: const Text('Central de privacidade'),
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

class PrivacyAccountPage extends StatefulWidget {
  const PrivacyAccountPage({
    super.key,
    required this.session,
    required this.api,
    required this.marker,
    required this.onLogout,
    this.workspace,
  });
  final WorkspaceBackend? workspace;
  final Session session;
  final PrivacyBackend api;
  final PrivacyMarker marker;
  final Future<void> Function() onLogout;
  @override
  State<PrivacyAccountPage> createState() => _PrivacyAccountPageState();
}

class _PrivacyAccountPageState extends State<PrivacyAccountPage> {
  late final c = PrivacyController(widget.session, widget.api, widget.marker)
    ..initialize();
  WorkspaceAccess? navigationAccess;
  @override
  void initState() {
    super.initState();
    _loadNavigationAccess();
  }

  Future<void> _loadNavigationAccess() async {
    final workspace = widget.workspace;
    if (workspace == null) return;
    try {
      final brands = await workspace.brands(widget.session);
      final id = brands.activeId;
      if (id == null || !brands.items.any((b) => b.id == id && b.available)) {
        return;
      }
      final access = await workspace.access(widget.session, id);
      if (mounted) setState(() => navigationAccess = access);
    } catch (_) {
      // Account privacy remains usable without an active organization;
      // the sidebar must not guess or activate an organization.
    }
  }

  void navigate(String path) {
    if (!c.expired && leave()) {
      openDesktopDestination(
        context,
        path: path,
        currentPath: '/privacidade/solicitacoes',
        session: widget.session,
        access: navigationAccess,
        enabled: !c.blocked,
      );
    }
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  bool leave() {
    if (!c.blocked) return true;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Confira ou encerre o protocolo pendente antes de sair.'),
      ),
    );
    return false;
  }

  Future<void> request() async {
    if (!c.canCreate) return;
    final password = await showDialog<String>(
      context: context,
      builder: (ctx) => const _PrivacyConfirm(),
    );
    if (password != null && mounted) await c.create(password);
  }

  Future<void> withdraw() async {
    if (!c.canWithdraw) return;
    final password = await showDialog<String>(
      context: context,
      builder: (ctx) => const _PrivacyConfirm(withdraw: true),
    );
    if (password != null && mounted) await c.withdraw(password);
  }

  Future<void> retire() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Encerrar esta tentativa?'),
        content: const Text(
          'Se o pedido não tiver sido registrado, a tentativa será encerrada. Se existir um protocolo, ele será recuperado e poderá ser acompanhado.',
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
    if (yes == true && mounted) await c.check(retire: true);
  }

  String date(DateTime? d) => d == null
      ? 'Data indisponível'
      : '${d.toLocal().day.toString().padLeft(2, '0')}/${d.toLocal().month.toString().padLeft(2, '0')}/${d.toLocal().year}';
  String status(PrivacyRequest r) => switch (r.status) {
    'pending' => 'Recebida',
    'acknowledged' => 'Em análise',
    'withdrawn' => 'Retirada',
    _ => 'Encerrada',
  };
  Widget history(PrivacyRequest r) => _panel(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.receipt_long_outlined, color: _accent),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'Solicitação de exclusão',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
            _status(status(r)),
          ],
        ),
        const SizedBox(height: 13),
        const Text('Protocolo', style: TextStyle(color: muted, fontSize: 12)),
        const SizedBox(height: 4),
        SelectableText(
          r.id,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            letterSpacing: .2,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Registrada em ${date(r.created)} • atualização ${date(r.updated)}',
          style: const TextStyle(fontSize: 12, color: muted),
        ),
        if (r.open) ...[
          const SizedBox(height: 12),
          _notice(
            'Nenhuma exclusão foi concluída. A equipe precisa verificar o escopo e eventuais retenções aplicáveis.',
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: c.canWithdraw ? withdraw : null,
            icon: const Icon(Icons.undo),
            label: const Text('Retirar solicitação'),
          ),
        ],
      ],
    ),
  );
  Widget requestCard() => _panel(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _title(
          'Solicitação de exclusão da conta',
          'Para a conta da organização e os dados associados, não apenas uma marca.',
        ),
        const SizedBox(height: 15),
        _notice(
          'A solicitação será registrada para análise e acompanhamento. Não exclui dados automaticamente.',
          icon: Icons.info_outline,
        ),
        const SizedBox(height: 14),
        _notice(
          'A confirmação exige sua senha atual. Não enviamos senha por e-mail nem mostramos a senha no protocolo.',
          icon: Icons.lock_outline,
        ),
        const SizedBox(height: 18),
        if (c.snapshot?.enabled == true && c.snapshot?.active == null)
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: c.canCreate ? request : null,
              icon: const Icon(Icons.person_remove_outlined),
              label: const Text('Solicitar exclusão da conta'),
            ),
          )
        else if (c.snapshot?.active != null)
          _status('Existe uma solicitação em andamento')
        else
          const Text(
            'Registro digital ainda não habilitado. Use o canal de privacidade publicado abaixo.',
            style: TextStyle(
              color: _warning,
              fontWeight: FontWeight.w600,
              fontSize: 13,
            ),
          ),
        const SizedBox(height: 10),
        TextButton(
          onPressed: () => Navigator.pushNamed(context, '/privacidade'),
          child: const Text('Ver política e canais de atendimento'),
        ),
      ],
    ),
  );
  Widget notices() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (c.pending != null) ...[
        _panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _title(
                'Protocolo pendente',
                'Não repita a solicitação até confirmar o resultado.',
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton(
                    onPressed: c.writing ? null : () => c.check(),
                    child: const Text('Verificar protocolo'),
                  ),
                  OutlinedButton(
                    onPressed: c.writing ? null : retire,
                    child: const Text('Encerrar tentativa'),
                  ),
                ],
              ),
            ],
          ),
          color: _mint,
        ),
        const SizedBox(height: 12),
      ],
      if (c.error != null) ...[
        _panel(_notice(c.error!, icon: Icons.error_outline)),
        const SizedBox(height: 12),
      ],
      if (c.info != null) ...[
        _panel(_notice(c.info!, icon: Icons.verified_outlined), color: _mint),
        const SizedBox(height: 12),
      ],
      if (c.snapshot?.available == false) ...[
        _panel(
          _notice(
            'Histórico indisponível no momento. Nenhum estado de exclusão foi inferido.',
          ),
        ),
        const SizedBox(height: 12),
      ],
    ],
  );
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (ctx, _) {
      return PopScope(
        canPop: !c.blocked,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) leave();
        },
        child: Scaffold(
          backgroundColor: _paper,
          body: SafeArea(
            child: Column(
              children: [
                Container(
                  color: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: 'Voltar para conta',
                        onPressed: () {
                          if (leave()) {
                            Navigator.pushNamedAndRemoveUntil(
                              context,
                              '/configuracoes',
                              (_) => false,
                              arguments: widget.session,
                            );
                          }
                        },
                        icon: const Icon(Icons.arrow_back),
                      ),
                      const Icon(Icons.shield_outlined, color: _accent),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Privacidade',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Sair',
                        onPressed: () async {
                          if (c.expired || leave()) await widget.onLogout();
                        },
                        icon: const Icon(Icons.logout),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                if (c.writing) const LinearProgressIndicator(),
                Expanded(
                  child: DesktopMenuFrame(
                    currentPath: '/privacidade/solicitacoes',
                    access: navigationAccess,
                    enabled: !c.blocked && !c.expired,
                    onPath: navigate,
                    child: LayoutBuilder(
                      builder: (ctx, b) {
                        final wide = b.maxWidth >= 900;
                        final left = Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _panel(
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _title(
                                    'Seus dados',
                                    'Controle e acompanhamento',
                                  ),
                                  const SizedBox(height: 12),
                                  _status('Conta da organização'),
                                  const SizedBox(height: 15),
                                  const Text(
                                    'O pedido é referente à sua conta. Dados que pertençam a outros titulares ou estejam sujeitos a retenção precisam de avaliação.',
                                    style: TextStyle(
                                      fontSize: 13,
                                      height: 1.5,
                                      color: muted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 14),
                            requestCard(),
                          ],
                        );
                        final right = Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            notices(),
                            Row(
                              children: [
                                const Expanded(
                                  child: Text(
                                    'Meus protocolos',
                                    style: TextStyle(
                                      color: _ink,
                                      fontWeight: FontWeight.w800,
                                      fontSize: 19,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Atualizar protocolos',
                                  onPressed: c.loading || c.writing
                                      ? null
                                      : c.load,
                                  icon: const Icon(Icons.refresh),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            if (c.loading && c.snapshot == null)
                              for (int i = 0; i < 3; i++)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 10),
                                  child: _panel(
                                    Container(
                                      height: 55,
                                      decoration: BoxDecoration(
                                        color: _line,
                                        borderRadius: BorderRadius.circular(9),
                                      ),
                                    ),
                                  ),
                                ),
                            if (!c.loading &&
                                c.snapshot?.requests.isEmpty == true)
                              _panel(
                                const Text(
                                  'Nenhum protocolo registrado.',
                                  style: TextStyle(color: muted, fontSize: 14),
                                ),
                              ),
                            for (final r
                                in c.snapshot?.requests ?? <PrivacyRequest>[])
                              Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: history(r),
                              ),
                            if (c.snapshot?.more == true)
                              const Text(
                                'Histórico recente de até 20 protocolos. Consulte o atendimento para outros registros.',
                                style: TextStyle(color: muted, fontSize: 12),
                              ),
                            if (c.expired)
                              FilledButton(
                                onPressed: widget.onLogout,
                                child: const Text('Entrar novamente'),
                              ),
                          ],
                        );
                        return SingleChildScrollView(
                          padding: EdgeInsets.all(wide ? 26 : 14),
                          child: Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 1150),
                              child: wide
                                  ? Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Expanded(child: left),
                                        const SizedBox(width: 20),
                                        Expanded(child: right),
                                      ],
                                    )
                                  : Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        if (c.pending != null ||
                                            c.snapshot?.requests.isNotEmpty ==
                                                true) ...[
                                          right,
                                          const SizedBox(height: 14),
                                          left,
                                        ] else ...[
                                          left,
                                          const SizedBox(height: 14),
                                          right,
                                        ],
                                      ],
                                    ),
                            ),
                          ),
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

class _PrivacyConfirm extends StatefulWidget {
  const _PrivacyConfirm({this.withdraw = false});
  final bool withdraw;
  @override
  State<_PrivacyConfirm> createState() => _PrivacyConfirmState();
}

class _PrivacyConfirmState extends State<_PrivacyConfirm> {
  final password = TextEditingController(), phrase = TextEditingController();
  String? error;
  @override
  void dispose() {
    password.dispose();
    phrase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.withdraw
          ? 'Retirar solicitação?'
          : 'Revisar solicitação de exclusão',
    ),
    content: SizedBox(
      width: 440,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.withdraw
                  ? 'O protocolo será marcado como retirado, não será apagado. Confirme a senha atual.'
                  : 'A solicitação vale para a conta da organização. Será registrada para análise, sem exclusão automática. Confirme a senha atual e digite a frase abaixo.',
            ),
            const SizedBox(height: 15),
            TextField(
              controller: password,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(
                labelText: 'Senha atual',
                prefixIcon: Icon(Icons.lock_outline),
              ),
            ),
            if (!widget.withdraw) ...[
              const SizedBox(height: 12),
              const Text(
                'SOLICITAR EXCLUSAO',
                style: TextStyle(fontWeight: FontWeight.w800, color: _ink),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: phrase,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                  labelText: 'Digite a frase de confirmação',
                ),
              ),
            ],
            if (error != null) ...[
              const SizedBox(height: 8),
              Text(
                error!,
                style: const TextStyle(color: _warning, fontSize: 12),
              ),
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Voltar'),
      ),
      FilledButton(
        onPressed: () {
          final value = password.text;
          if (value.trim().isEmpty ||
              utf8.encode(value).length > 72 ||
              !widget.withdraw && phrase.text != 'SOLICITAR EXCLUSAO') {
            setState(
              () => error = 'Confira a senha e a confirmação solicitada.',
            );
            return;
          }
          password.clear();
          phrase.clear();
          Navigator.pop(context, value);
        },
        child: Text(
          widget.withdraw ? 'Confirmar retirada' : 'Registrar solicitação',
        ),
      ),
    ],
  );
}
