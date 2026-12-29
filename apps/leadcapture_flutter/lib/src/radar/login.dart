import 'package:flutter/material.dart';
import '../backend.dart';
import '../design.dart';
import 'api.dart';

class RadarPilotLoginPage extends StatefulWidget {
  const RadarPilotLoginPage({
    super.key,
    required this.api,
    required this.store,
    this.warning = false,
  });
  final HttpRadarBackend api;
  final SessionStore store;
  final bool warning;
  @override
  State<RadarPilotLoginPage> createState() => _RadarPilotLoginPageState();
}

class _RadarPilotLoginPageState extends State<RadarPilotLoginPage> {
  final email = TextEditingController(),
      password = TextEditingController(),
      form = GlobalKey<FormState>();
  bool working = false, show = false;
  String? error;
  @override
  void dispose() {
    email.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> enter() async {
    if (working ||
        !widget.api.canPilotLogin ||
        form.currentState?.validate() != true) {
      return;
    }
    setState(() {
      working = true;
      error = null;
    });
    FocusScope.of(context).unfocus();
    Session? issued;
    try {
      issued = await widget.api.loginPilot(email.text, password.text);
      password.clear();
      if (!mounted) {
        await widget.api.logoutPilot(issued).catchError((_) {});
        return;
      }
      try {
        await widget.store.write(issued.token);
      } catch (_) {
        await widget.api.logoutPilot(issued).catchError((_) {});
        throw const ApiFailure(
          'Não foi possível armazenar a sessão com segurança.',
        );
      }
      if (!mounted) return;
      Navigator.of(
        context,
      ).pushNamedAndRemoveUntil('/busca', (r) => false, arguments: issued);
    } on ApiFailure catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Não foi possível iniciar a sessão Radar.');
      }
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Widget formCard() => Container(
    padding: const EdgeInsets.all(26),
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: line),
      borderRadius: BorderRadius.circular(24),
    ),
    child: Form(
      key: form,
      child: AutofillGroup(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 66,
                height: 66,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xffe0f3e7),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Icon(Icons.radar, size: 36, color: emerald),
              ),
            ),
            const SizedBox(height: 18),
            const Text(
              'Acesso ao Radar',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.w800,
                height: 1.2,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Captação independente',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, color: muted),
            ),
            const SizedBox(height: 22),
            if (widget.warning) ...[
              const Text(
                'A revogação remota anterior não foi confirmada. A sessão antiga expira em até 8 horas.',
                style: TextStyle(fontSize: 12, color: Color(0xff9b5f18)),
              ),
              const SizedBox(height: 12),
            ],
            if (!widget.api.canPilotLogin)
              const Text(
                'O acesso independente não está habilitado neste ambiente.',
                textAlign: TextAlign.center,
              )
            else ...[
              TextFormField(
                controller: email,
                enabled: !working,
                autofillHints: const [AutofillHints.email],
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'E-mail',
                  prefixIcon: Icon(Icons.mail_outline),
                ),
                validator: (v) => v == null || !v.contains('@')
                    ? 'Informe seu e-mail.'
                    : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: password,
                enabled: !working,
                autofillHints: const [AutofillHints.password],
                obscureText: !show,
                textInputAction: TextInputAction.done,
                onFieldSubmitted: (_) => enter(),
                decoration: InputDecoration(
                  labelText: 'Senha',
                  prefixIcon: const Icon(Icons.lock_outline),
                  suffixIcon: IconButton(
                    tooltip: show ? 'Ocultar senha' : 'Mostrar senha',
                    onPressed: working
                        ? null
                        : () => setState(() => show = !show),
                    icon: Icon(
                      show
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                    ),
                  ),
                ),
                validator: (v) =>
                    v == null || v.trim().isEmpty ? 'Informe sua senha.' : null,
              ),
              if (error != null) ...[
                const SizedBox(height: 11),
                Text(
                  error!,
                  style: const TextStyle(
                    color: Color(0xffa3382e),
                    fontSize: 12,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
              const SizedBox(height: 16),
              FilledButton(
                onPressed: working ? null : enter,
                style: FilledButton.styleFrom(backgroundColor: emerald),
                child: working
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text('Entrar no Radar'),
              ),
              const SizedBox(height: 13),
              const Text(
                'Usa sua conta de organização já habilitada. Sessão exclusiva do Radar por até 8 horas.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: muted, height: 1.4),
              ),
            ],
            const SizedBox(height: 8),
            TextButton(
              onPressed: working
                  ? null
                  : () => Navigator.of(
                      context,
                    ).pushNamedAndRemoveUntil('/login', (r) => false),
              child: const Text('Acesso completo da organização'),
            ),
          ],
        ),
      ),
    ),
  );
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xfff2f6f2),
    body: SafeArea(
      child: LayoutBuilder(
        builder: (context, b) => SingleChildScrollView(
          padding: EdgeInsets.symmetric(
            horizontal: b.maxWidth < 600 ? 18 : 30,
            vertical: 24,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: (b.maxHeight - 48)
                  .clamp(0.0, double.infinity)
                  .toDouble(),
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 960),
                child: b.maxWidth >= 860
                    ? Row(
                        children: [
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'LEADCAPTURE',
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 1.4,
                                      color: emerald,
                                    ),
                                  ),
                                  const SizedBox(height: 18),
                                  const Text(
                                    'Sua prospecção continua.',
                                    style: TextStyle(
                                      fontSize: 46,
                                      fontWeight: FontWeight.w800,
                                      height: 1.08,
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  const Text(
                                    'Acesse o Radar e capture para o CRM sem depender do processo residente na VPS.',
                                    style: TextStyle(
                                      fontSize: 16,
                                      color: muted,
                                      height: 1.5,
                                    ),
                                  ),
                                  const SizedBox(height: 22),
                                  for (final p in const [
                                    'Identidade e organização verificadas',
                                    'Captação com recibo e limites do plano',
                                    'Sem WhatsApp, mensagens ou outros módulos',
                                  ])
                                    Padding(
                                      padding: EdgeInsets.only(bottom: 10),
                                      child: Row(
                                        children: [
                                          const Icon(
                                            Icons.check_circle_outline,
                                            color: emerald,
                                            size: 20,
                                          ),
                                          const SizedBox(width: 9),
                                          Expanded(child: Text(p)),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 35),
                          SizedBox(width: 390, child: formCard()),
                        ],
                      )
                    : ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: formCard(),
                      ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
