import 'dart:async';
import 'package:flutter/material.dart';
import 'storefront/install_platform.dart';

/// Installation for the LeadCapture app itself, never a merchant storefront.
/// On installed/native surfaces no redundant action is shown.
class MainPwaInstall extends StatefulWidget {
  const MainPwaInstall({
    super.key,
    this.dark = false,
    this.readState = appInstallState,
    this.prompt = promptAppInstall,
    this.isOnline,
  });
  final bool dark;
  final String Function() readState;
  final Future<String> Function() prompt;
  final bool Function()? isOnline;
  @override
  State<MainPwaInstall> createState() => _MainPwaInstallState();
}

class _MainPwaInstallState extends State<MainPwaInstall> {
  late String state = widget.readState();
  Timer? timer;
  bool prompting = false;
  bool get online => widget.isOnline?.call() ?? webOnline;
  @override
  void initState() {
    super.initState();
    // A browser can deliver beforeinstallprompt after the first Flutter frame.
    // Avoid polling on native surfaces and stop work when the page is disposed.
    if (state != 'hidden' && state != 'installed') {
      timer = Timer.periodic(const Duration(seconds: 2), (_) => refresh());
    }
  }

  void refresh() {
    if (!mounted) return;
    final next = widget.readState();
    if (next != state) setState(() => state = next);
    if (next == 'installed' || next == 'hidden') timer?.cancel();
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Future<void> open() async {
    if (prompting) return;
    final current = widget.readState();
    if (current == 'hidden' || current == 'installed') {
      refresh();
      return;
    }
    if (!online) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Conecte-se à internet para instalar o app.'),
        ),
      );
      return;
    }
    if (current == 'prompt') {
      setState(() => prompting = true);
      // Call the JS prompt synchronously before the first await.
      final result = await widget.prompt();
      if (!mounted) return;
      setState(() => prompting = false);
      refresh();
      if (result == 'accepted' || result == 'dismissed') return;
    }
    if (!mounted) return;
    final ios = current == 'ios';
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Instalar LeadCapture'),
        content: Text(
          ios
              ? 'No Safari, abra o menu Compartilhar e escolha Adicionar à Tela de Início. Se disponível, confirme Abrir como App da Web.'
              : 'Abra o menu do navegador e procure Instalar aplicativo ou Adicionar à tela inicial. Se a opção não aparecer, continue usando a versão web.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Entendi'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!['prompt', 'ios', 'manual'].contains(state)) {
      return const SizedBox.shrink();
    }
    return TextButton.icon(
      onPressed: prompting ? null : open,
      icon: const Icon(Icons.install_mobile_outlined, size: 19),
      label: const Text('Instalar LeadCapture'),
      style: TextButton.styleFrom(
        foregroundColor: widget.dark ? Colors.white : const Color(0xff176347),
        minimumSize: const Size(44, 42),
      ),
    );
  }
}
