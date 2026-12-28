import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'backend.dart';
import 'design.dart';
import 'landing.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key, required this.backend, required this.store});
  final LeadBackend backend;
  final SessionStore store;
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _email = TextEditingController(),
      _password = TextEditingController(),
      _form = GlobalKey<FormState>();
  bool _show = false, _busy = false, _checking = true;
  String? _error, _retained;
  Session? _session;
  @override
  void initState() {
    super.initState();
    _restore();
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      final token = await widget.store.read();
      if (!mounted) return;
      if (token != null && token.isNotEmpty) {
        _retained = token;
        final s = await widget.backend.verify(token);
        if (mounted) setState(() => _session = s);
      }
    } on ApiFailure catch (e) {
      if (e.invalidSession) {
        await widget.store.clear();
        _retained = null;
      } else if (mounted) {
        setState(
          () => _error =
              'Não foi possível verificar sua sessão salva. Tente novamente ou entre com outra conta.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'Não foi possível acessar a sessão salva. Entre novamente.',
        );
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _login() async {
    if (_busy || !(_form.currentState?.validate() ?? false)) return;
    final email = _email.text.trim(), password = _password.text;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final session = await widget.backend.login(email, password);
      if (!mounted) return;
      await widget.store.write(session.token);
      if (!mounted) return;
      TextInput.finishAutofillContext(shouldSave: true);
      _password.clear();
      setState(() {
        _session = session;
        _retained = null;
      });
    } on ApiFailure catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'Não foi possível iniciar a sessão com segurança. Tente novamente.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _logout() async {
    try {
      await widget.store.clear();
      if (mounted) {
        setState(() {
          _session = null;
          _retained = null;
          _error = null;
        });
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Não foi possível remover a sessão local. Tente novamente.',
            ),
          ),
        );
      }
    }
  }

  void _openPlans() => Navigator.of(
    context,
  ).pushNamedAndRemoveUntil('/planos', (route) => false);
  void _openPublic() =>
      Navigator.of(context).pushNamedAndRemoveUntil('/', (route) => false);

  Future<void> _chooseAccess() async {
    FocusScope.of(context).unfocus();
    final compact = MediaQuery.sizeOf(context).width < 600;
    final selection = compact
        ? showModalBottomSheet<String>(
            context: context,
            showDragHandle: true,
            useSafeArea: true,
            isScrollControlled: true,
            backgroundColor: Colors.white,
            constraints: const BoxConstraints(maxWidth: 480),
            builder: (context) => const _AccessPicker(),
          )
        : showDialog<String>(
            context: context,
            builder: (context) => Dialog(
              backgroundColor: Colors.white,
              insetPadding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: const _AccessPicker(),
              ),
            ),
          );
    final path = await selection;
    if (path != null && mounted) await openExisting(context, path);
  }

  Widget _entryForm() => Form(
    key: _form,
    child: AutofillGroup(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextFormField(
            controller: _email,
            enabled: !_busy,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.email],
            decoration: const InputDecoration(
              labelText: 'E-mail',
              hintText: 'voce@suaempresa.com',
              prefixIcon: Icon(Icons.mail_outline),
            ),
            validator: (v) =>
                v == null ||
                    !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(v.trim())
                ? 'Informe um e-mail válido.'
                : null,
          ),
          const SizedBox(height: 13),
          TextFormField(
            controller: _password,
            enabled: !_busy,
            obscureText: !_show,
            textInputAction: TextInputAction.done,
            autofillHints: const [AutofillHints.password],
            decoration: InputDecoration(
              labelText: 'Senha',
              prefixIcon: const Icon(Icons.lock_outline),
              suffixIcon: IconButton(
                tooltip: _show ? 'Ocultar senha' : 'Mostrar senha',
                onPressed: () => setState(() => _show = !_show),
                icon: Icon(
                  _show
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                ),
              ),
            ),
            validator: (v) =>
                v == null || v.isEmpty ? 'Informe sua senha.' : null,
            onFieldSubmitted: (_) => _login(),
          ),
          const SizedBox(height: 19),
          FilledButton(
            onPressed: _busy ? null : _login,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (_busy) ...[
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 10),
                ],
                Flexible(
                  child: Text(
                    _busy ? 'Entrando…' : 'Entrar na organização',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontFamily: 'Inter',
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ),
                if (!_busy) ...[
                  const SizedBox(width: 12),
                  const Icon(Icons.arrow_forward_rounded, size: 19),
                ],
              ],
            ),
          ),
        ],
      ),
    ),
  );

  Widget _loginContent(bool mobile, bool tablet) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      if (tablet) ...[
        const SizedBox(height: 166, child: _LoginVisual(compact: true)),
        const SizedBox(height: 30),
      ],
      Align(
        alignment: Alignment.center,
        child: Container(
          width: 54,
          height: 54,
          decoration: BoxDecoration(
            color: const Color(0xffedf5ef),
            border: Border.all(color: const Color(0xffd8e8dc)),
            borderRadius: BorderRadius.circular(18),
          ),
          child: const Icon(Icons.business_outlined, size: 26, color: emerald),
        ),
      ),
      const SizedBox(height: 17),
      const Text(
        'Organização',
        textAlign: TextAlign.center,
        style: TextStyle(
          color: emerald,
          fontWeight: FontWeight.w600,
          fontSize: 13,
        ),
      ),
      const SizedBox(height: 7),
      Text(
        'Entrar no painel',
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: mobile ? 32 : 36,
          fontWeight: FontWeight.w700,
          letterSpacing: -1.4,
          height: 1.12,
        ),
      ),
      if (!mobile) ...[
        const SizedBox(height: 10),
        const Text(
          'Acesse sua conta LeadCapture.',
          textAlign: TextAlign.center,
          style: TextStyle(color: muted, fontSize: 15),
        ),
      ],
      const SizedBox(height: 25),
      if (_checking)
        const _LoginSkeleton()
      else ...[
        if (_retained != null && _error != null) ...[
          Center(
            child: TextButton(
              onPressed: _restore,
              child: const Text('Verificar sessão novamente'),
            ),
          ),
          const SizedBox(height: 8),
        ],
        if (_error != null) ...[
          Semantics(
            liveRegion: true,
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xfffff0ed),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xffe8b7ae)),
              ),
              child: Text(
                _error!,
                style: const TextStyle(color: Color(0xff982d24)),
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],
        _entryForm(),
      ],
      const SizedBox(height: 15),
      const Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.verified_user_outlined, size: 16, color: emerald),
          SizedBox(width: 7),
          Flexible(
            child: Text(
              'Acesso protegido',
              textAlign: TextAlign.center,
              style: TextStyle(color: muted, fontSize: 12),
            ),
          ),
        ],
      ),
      const SizedBox(height: 23),
      const Divider(color: line, height: 1),
      const SizedBox(height: 13),
      Center(
        child: TextButton.icon(
          onPressed: _busy ? null : _chooseAccess,
          icon: const Icon(Icons.expand_more_rounded, size: 21),
          iconAlignment: IconAlignment.end,
          label: const Text('Outros acessos'),
          style: TextButton.styleFrom(
            foregroundColor: ink,
            minimumSize: const Size(44, 48),
            textStyle: const TextStyle(
              fontFamily: 'Inter',
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
      Center(
        child: TextButton(
          onPressed: _openPlans,
          child: const Text('Conhecer os planos'),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final desktop = width >= 1000;
    final mobile = width < 600;
    if (_session != null) {
      return _SessionPage(session: _session!, onLogout: _logout);
    }
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (desktop)
              const Expanded(
                flex: 46,
                child: Padding(
                  padding: EdgeInsets.all(18),
                  child: _LoginVisual(),
                ),
              ),
            Expanded(
              flex: desktop ? 54 : 100,
              child: Column(
                children: [
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: mobile ? 20 : 36,
                      vertical: 12,
                    ),
                    child: mobile
                        ? Row(
                            children: [
                              IconButton(
                                tooltip: 'Voltar à página pública',
                                onPressed: _openPublic,
                                icon: const Icon(Icons.arrow_back_rounded),
                              ),
                              const Expanded(child: Center(child: Wordmark())),
                              const SizedBox(width: 48),
                            ],
                          )
                        : Row(
                            children: [
                              const Expanded(child: Wordmark()),
                              TextButton(
                                onPressed: _openPublic,
                                child: const Text('Página pública'),
                              ),
                            ],
                          ),
                  ),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, bounds) {
                        final inset = mobile ? 24.0 : 36.0;
                        return SingleChildScrollView(
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          padding: EdgeInsets.symmetric(
                            horizontal: inset,
                            vertical: 20,
                          ),
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              minHeight: (bounds.maxHeight - 40).clamp(
                                0.0,
                                double.infinity,
                              ),
                            ),
                            child: Center(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 430,
                                ),
                                child: _loginContent(
                                  mobile,
                                  !mobile && !desktop,
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  if (!mobile)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 17),
                      child: Text(
                        'LeadCapture · Organização',
                        style: TextStyle(color: muted, fontSize: 12),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LoginVisual extends StatelessWidget {
  const _LoginVisual({this.compact = false});
  final bool compact;
  @override
  Widget build(BuildContext c) => ClipRRect(
    borderRadius: BorderRadius.circular(26),
    child: Stack(
      fit: StackFit.expand,
      children: [
        Image.asset(
          'assets/login-panel.jpg',
          fit: BoxFit.cover,
          excludeFromSemantics: true,
        ),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x49000000), Color(0xf008100c)],
            ),
          ),
        ),
        Positioned(
          left: compact ? 22 : 36,
          right: compact ? 22 : 36,
          bottom: compact ? 21 : 40,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Organização',
                style: TextStyle(
                  color: green,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'O painel da sua operação comercial.',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: compact ? 25 : 40,
                  height: 1.1,
                  letterSpacing: -1.1,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (!compact) ...[
                const SizedBox(height: 22),
                for (final item in [
                  'Leads, WhatsApp e campanhas',
                  'Catálogo, pedidos e afiliados',
                  'Uma conta, toda a estrutura',
                ])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.check_circle_outline,
                          color: green,
                          size: 18,
                        ),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Text(
                            item,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 15,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ],
    ),
  );
}

class _LoginSkeleton extends StatelessWidget {
  const _LoginSkeleton();
  @override
  Widget build(BuildContext c) => Semantics(
    label: 'Verificando sessão',
    child: Column(
      children: [
        for (var i = 0; i < 3; i++)
          Container(
            height: 52,
            margin: const EdgeInsets.only(bottom: 16),
            decoration: BoxDecoration(
              color: canvas,
              borderRadius: BorderRadius.circular(14),
            ),
          ),
      ],
    ),
  );
}

class _AccessPicker extends StatelessWidget {
  const _AccessPicker();
  static const items = [
    (
      Icons.business_outlined,
      'Administrativo',
      'Financeiro e aprovações',
      '/app-administrativo/painel',
    ),
    (
      Icons.handshake_outlined,
      'Afiliado',
      'Programas e vendas',
      '/parceiros/entrar',
    ),
    (Icons.inventory_2_outlined, 'Estoque', 'Operação da loja', '/app-estoque'),
    (
      Icons.delivery_dining_outlined,
      'Entregador',
      'Rotas e entregas',
      '/mob/entrar',
    ),
    (
      Icons.local_shipping_outlined,
      'Cliente',
      'Acompanhar pedido',
      '/rastreio',
    ),
  ];
  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Escolha seu acesso',
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -.7,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Fechar acessos',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            'Entre no ambiente da sua função.',
            style: TextStyle(color: muted, fontSize: 14),
          ),
          const SizedBox(height: 14),
          for (final item in items)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 8,
                vertical: 4,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              leading: Icon(item.$1, color: emerald, size: 23),
              title: Text(
                item.$2,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                item.$3,
                style: const TextStyle(color: muted, fontSize: 12),
              ),
              trailing: const Icon(Icons.chevron_right, color: muted),
              onTap: () => Navigator.pop(context, item.$4),
            ),
        ],
      ),
    ),
  );
}

class _SessionPage extends StatelessWidget {
  const _SessionPage({required this.session, required this.onLogout});
  final Session session;
  final Future<void> Function() onLogout;
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: canvas,
    appBar: AppBar(
      title: const Wordmark(),
      actions: [TextButton(onPressed: onLogout, child: const Text('Sair'))],
    ),
    body: Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Card(
            color: Colors.white,
            elevation: 0,
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.verified_user_outlined,
                    size: 44,
                    color: emerald,
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Olá, ${session.name}',
                    style: const TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Sua conta foi validada pelo LeadCapture. A experiência interna do Assistente é a próxima etapa da migração.',
                    style: TextStyle(color: muted, height: 1.5),
                  ),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () => openExisting(context, '/assistente'),
                      child: const Text('Abrir sistema atual'),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'O sistema web pode solicitar nova autenticação. Nenhum token será enviado através de links.',
                    style: TextStyle(color: muted, fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
