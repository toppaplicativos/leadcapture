import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';
import 'backend.dart';
import 'qa_mode.dart';
import 'design.dart';
import 'pwa_install.dart';

Future<void> openExisting(
  BuildContext context,
  String path, {
  bool marketing = false,
}) async {
  if (!permitsQaNavigation(context)) return;
  final uri = Uri.parse(
    marketing ? marketingOrigin : commercialOrigin,
  ).resolve(path);
  bool opened = false;
  try {
    opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {}
  if (!opened && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Não foi possível abrir a página. Tente novamente.'),
      ),
    );
  }
}

class LandingPage extends StatefulWidget {
  const LandingPage({
    super.key,
    required this.backend,
    required this.onLogin,
    this.showPlans = false,
  });
  final LeadBackend backend;
  final VoidCallback onLogin;
  final bool showPlans;
  @override
  State<LandingPage> createState() => _LandingPageState();
}

class _LandingPageState extends State<LandingPage> {
  final _product = GlobalKey(),
      _affiliates = GlobalKey(),
      _audience = GlobalKey(),
      _plans = GlobalKey(),
      _faq = GlobalKey();
  late Future<List<PublicPlan>> _future;
  @override
  void initState() {
    super.initState();
    _future = _requestPlans();
    if (widget.showPlans) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) plans();
      });
    }
  }

  Future<List<PublicPlan>> _requestPlans() {
    final attempt = widget.backend.plans();
    unawaited(
      attempt.then<void>((_) {}, onError: (Object error, StackTrace stack) {}),
    );
    return attempt;
  }

  void jump(GlobalKey key) {
    final c = key.currentContext;
    if (c != null) _scrollTo(c);
  }

  void _scrollTo(BuildContext c) => Scrollable.ensureVisible(
    c,
    duration: MediaQuery.disableAnimationsOf(c)
        ? Duration.zero
        : const Duration(milliseconds: 350),
    alignment: 0.06,
  );
  void plans() => jump(_plans);
  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Column(
          children: [
            if (localQa)
              TextButton.icon(
                onPressed: () =>
                    Navigator.pushNamed(context, '/vitrine/aurora/produto/kit'),
                icon: const Icon(Icons.storefront_outlined),
                label: const Text('Abrir vitrine fictícia de homologação'),
              ),
            Material(
              color: obsidian,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1260),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: width < 600 ? 20 : 36,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        const Expanded(child: Wordmark(dark: true)),
                        if (width >= 1000) ...[
                          _NavLink('Produto', () => jump(_product)),
                          _NavLink('Afiliados', () => jump(_affiliates)),
                          _NavLink('Para quem', () => jump(_audience)),
                          _NavLink('Planos', plans),
                          _NavLink('FAQ', () => jump(_faq)),
                          const SizedBox(width: 14),
                        ] else
                          PopupMenuButton<GlobalKey>(
                            tooltip: 'Navegar pela página',
                            icon: const Icon(Icons.menu, color: Colors.white),
                            onSelected: jump,
                            itemBuilder: (_) => [
                              PopupMenuItem(
                                value: _product,
                                child: const Text('Produto'),
                              ),
                              PopupMenuItem(
                                value: _affiliates,
                                child: const Text('Afiliados'),
                              ),
                              PopupMenuItem(
                                value: _audience,
                                child: const Text('Para quem'),
                              ),
                              PopupMenuItem(
                                value: _plans,
                                child: const Text('Planos'),
                              ),
                              PopupMenuItem(
                                value: _faq,
                                child: const Text('FAQ'),
                              ),
                            ],
                          ),
                        OutlinedButton(
                          onPressed: widget.onLogin,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Color(0xff626763)),
                            minimumSize: const Size(0, 44),
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                          ),
                          child: const Text('Entrar'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    Container(
                      color: obsidian,
                      child: SectionWidth(
                        vertical: width < 600 ? 28 : 64,
                        child: LayoutBuilder(
                          builder: (c, b) {
                            final desktop = b.maxWidth >= 840;
                            final mobile = width < 600;
                            final copy = Column(
                              crossAxisAlignment: mobile
                                  ? CrossAxisAlignment.center
                                  : CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment: mobile
                                      ? MainAxisAlignment.center
                                      : MainAxisAlignment.start,
                                  children: [
                                    const Icon(
                                      Icons.circle,
                                      color: green,
                                      size: 9,
                                    ),
                                    const SizedBox(width: 8),
                                    Flexible(
                                      child: Text(
                                        'Sistema operacional de crescimento',
                                        textAlign: mobile
                                            ? TextAlign.center
                                            : TextAlign.start,
                                        style: const TextStyle(
                                          color: green,
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 24),
                                Text(
                                  'O mundo inteiro pode ser sua próxima fonte de clientes.',
                                  textAlign: mobile
                                      ? TextAlign.center
                                      : TextAlign.start,
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                    fontSize: desktop
                                        ? 58
                                        : width >= 600
                                        ? 50
                                        : 35,
                                    letterSpacing: desktop ? -3.1 : -1.8,
                                    height: 1.045,
                                  ),
                                ),
                                SizedBox(height: mobile ? 16 : 22),
                                Text(
                                  mobile
                                      ? 'Encontre clientes, organize contatos e venda em uma só operação.'
                                      : 'Encontre oportunidades em qualquer mercado. Transforme captação em relacionamento, negociação e venda, num só sistema.',
                                  textAlign: mobile
                                      ? TextAlign.center
                                      : TextAlign.start,
                                  style: const TextStyle(
                                    color: Color(0xffc9ccca),
                                    fontSize: 16,
                                    height: 1.6,
                                  ),
                                ),
                                SizedBox(height: mobile ? 23 : 30),
                                Wrap(
                                  alignment: mobile
                                      ? WrapAlignment.center
                                      : WrapAlignment.start,
                                  spacing: 12,
                                  runSpacing: 12,
                                  children: [
                                    LightButton('Escolher plano', plans),
                                    LightButton(
                                      'Já tenho conta',
                                      widget.onLogin,
                                      secondary: true,
                                    ),
                                  ],
                                ),
                                Align(
                                  alignment: mobile
                                      ? Alignment.center
                                      : Alignment.centerLeft,
                                  child: const MainPwaInstall(dark: true),
                                ),
                                if (!mobile) const SizedBox(height: 24),
                                if (!mobile)
                                  const Row(
                                    children: [
                                      Icon(
                                        Icons.check_circle_outline,
                                        color: green,
                                        size: 18,
                                      ),
                                      SizedBox(width: 9),
                                      Expanded(
                                        child: Text(
                                          'Da prospecção à venda, em uma única operação.',
                                          style: TextStyle(
                                            color: Color(0xffa7b0aa),
                                            fontSize: 13,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                              ],
                            );
                            final visual = AspectRatio(
                              aspectRatio: desktop
                                  ? 1.04
                                  : width >= 600
                                  ? 1.85
                                  : 1.27,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(24),
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    Image.asset(
                                      'assets/hero-city.jpg',
                                      fit: BoxFit.cover,
                                      semanticLabel:
                                          'Mapa urbano de oportunidades',
                                    ),
                                    const Positioned.fill(
                                      child: CustomPaint(
                                        painter: _RadarIllustration(),
                                      ),
                                    ),
                                    const DecoratedBox(
                                      decoration: BoxDecoration(
                                        gradient: LinearGradient(
                                          begin: Alignment.topCenter,
                                          end: Alignment.bottomCenter,
                                          colors: [
                                            Colors.transparent,
                                            Color(0xd9000905),
                                          ],
                                        ),
                                      ),
                                    ),
                                    Positioned(
                                      left: 20,
                                      right: 20,
                                      bottom: 20,
                                      child: Container(
                                        padding: const EdgeInsets.all(16),
                                        decoration: BoxDecoration(
                                          color: const Color(0xed102019),
                                          borderRadius: BorderRadius.circular(
                                            14,
                                          ),
                                          border: Border.all(
                                            color: const Color(0xff38694e),
                                          ),
                                        ),
                                        child: const Row(
                                          children: [
                                            Icon(
                                              Icons.radar,
                                              color: green,
                                              size: 30,
                                            ),
                                            SizedBox(width: 12),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    'Radar de oportunidades',
                                                    style: TextStyle(
                                                      color: Colors.white,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      fontSize: 16,
                                                    ),
                                                  ),
                                                  Text(
                                                    'Captação inteligente por região',
                                                    style: TextStyle(
                                                      color: Color(0xffb2c9b9),
                                                      fontSize: 12,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                            return desktop
                                ? Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.center,
                                    children: [
                                      Expanded(flex: 10, child: copy),
                                      const SizedBox(width: 44),
                                      Expanded(flex: 9, child: visual),
                                    ],
                                  )
                                : Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      copy,
                                      const SizedBox(height: 34),
                                      visual,
                                    ],
                                  );
                          },
                        ),
                      ),
                    ),
                    Container(
                      key: _product,
                      child: SectionWidth(
                        vertical: width < 600 ? 52 : 76,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SectionTitle(
                              'Uma operação. Todas as ferramentas.',
                              'Da primeira oportunidade ao pedido concluído, os módulos trabalham juntos.',
                            ),
                            const SizedBox(height: 30),
                            _FeatureGrid(
                              items: const [
                                (
                                  Icons.radar,
                                  'Captação inteligente',
                                  'Radar geográfico, busca de empresas e importação inteligente.',
                                ),
                                (
                                  Icons.chat_bubble_outline,
                                  'WhatsApp e atendimento',
                                  'Relacionamento, conversas e campanhas em uma só operação.',
                                ),
                                (
                                  Icons.people_outline,
                                  'CRM com memória',
                                  'Organize leads, clientes, histórico e contexto.',
                                ),
                                (
                                  Icons.handshake_outlined,
                                  'Rede de afiliados',
                                  'Publique programas e encontre parceiros para ampliar vendas.',
                                ),
                                (
                                  Icons.shopping_bag_outlined,
                                  'Vendas e catálogo',
                                  'Produtos, loja, pedidos, checkout e gestão de estoque.',
                                ),
                                (
                                  Icons.auto_awesome_outlined,
                                  'Criativos e automações',
                                  'IA, campanhas, conteúdo, fluxos e integrações.',
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    Container(
                      key: _affiliates,
                      color: const Color(0xff121815),
                      child: SectionWidth(
                        vertical: width < 600 ? 48 : 70,
                        child: _SplitFeature(
                          image: 'assets/affiliate-network.jpg',
                          title: 'Cresça com uma rede de parceiros.',
                          description:
                              'Programas de afiliados, divulgação, treinamento e acompanhamento de comissões dentro do ecossistema LeadCapture.',
                          dark: true,
                          actions: [
                            LightButton(
                              'Conhecer parceiros',
                              () => openExisting(context, '/parceiros'),
                            ),
                          ],
                        ),
                      ),
                    ),
                    SectionWidth(
                      vertical: width < 600 ? 48 : 70,
                      child: _SplitFeature(
                        image: 'assets/commerce-desk.jpg',
                        title: 'Do contato ao pedido.',
                        description:
                            'Catálogo, checkout, pedidos, estoque, vendas e gestão administrativa conectados no mesmo fluxo. Uma operação comercial sem trocar de ferramenta a cada tarefa.',
                        actions: [
                          FilledButton(
                            onPressed: plans,
                            child: const Text('Conhecer os planos'),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      key: _audience,
                      color: canvas,
                      child: SectionWidth(
                        vertical: width < 600 ? 48 : 70,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SectionTitle(
                              'Feito para quem faz negócio.',
                              'Uma experiência para diferentes operações, em qualquer tamanho de tela.',
                            ),
                            const SizedBox(height: 24),
                            _FeatureGrid(
                              items: const [
                                (
                                  Icons.storefront_outlined,
                                  'Lojistas',
                                  'Venda, organize catálogo e acompanhe pedidos.',
                                ),
                                (
                                  Icons.business_center_outlined,
                                  'Prestadores de serviço',
                                  'Encontre oportunidades e cuide do relacionamento.',
                                ),
                                (
                                  Icons.groups_outlined,
                                  'Agências e equipes',
                                  'Conecte campanhas, parceiros e várias marcas.',
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    Container(
                      key: _plans,
                      child: SectionWidth(
                        vertical: width < 600 ? 48 : 76,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SectionTitle(
                              'Escolha o plano da sua operação.',
                              'Valores, limites e módulos são consultados diretamente no cadastro comercial do LeadCapture.',
                            ),
                            const SizedBox(height: 24),
                            FutureBuilder<List<PublicPlan>>(
                              future: _future,
                              builder: (context, snapshot) {
                                if (snapshot.connectionState !=
                                    ConnectionState.done) {
                                  return const _PlanSkeleton();
                                }
                                if (snapshot.hasError) {
                                  return _PlanNotice(
                                    'Não foi possível carregar os planos agora. Nenhum valor foi estimado.',
                                    () => setState(
                                      () => _future = _requestPlans(),
                                    ),
                                  );
                                }
                                final items = snapshot.data ?? [];
                                if (items.isEmpty) {
                                  return _PlanNotice(
                                    'Nenhum plano disponível neste momento.',
                                    () => setState(
                                      () => _future = _requestPlans(),
                                    ),
                                  );
                                }
                                return LayoutBuilder(
                                  builder: (c, b) {
                                    final cols = b.maxWidth >= 900
                                        ? 3
                                        : b.maxWidth >= 560
                                        ? 2
                                        : 1;
                                    final itemWidth =
                                        (b.maxWidth - 16 * (cols - 1)) / cols;
                                    return Wrap(
                                      spacing: 16,
                                      runSpacing: 16,
                                      children: items
                                          .map(
                                            (plan) => SizedBox(
                                              width: itemWidth,
                                              child: _PlanCard(
                                                plan: plan,
                                                onSelect: () => !kIsWeb
                                                    ? widget.onLogin()
                                                    : plan.consultation
                                                    ? jump(_faq)
                                                    : openExisting(
                                                        context,
                                                        '/cadastro?plano=${Uri.encodeQueryComponent(plan.slug)}',
                                                      ),
                                              ),
                                            ),
                                          )
                                          .toList(),
                                    );
                                  },
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                    Container(
                      key: _faq,
                      color: canvas,
                      child: SectionWidth(
                        vertical: width < 600 ? 48 : 70,
                        child: LayoutBuilder(
                          builder: (c, b) => Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const SectionTitle(
                                'Perguntas frequentes',
                                'Informações essenciais antes de começar.',
                              ),
                              const SizedBox(height: 24),
                              ...const [
                                (
                                  'O que conta como lead captado?',
                                  'Cada empresa única salva no CRM via Radar ou importação conta como um lead. O limite mensal é definido pelo seu plano.',
                                ),
                                (
                                  'Qual a diferença entre os planos?',
                                  'Os limites de captação, marcas, WhatsApp e módulos vêm da configuração comercial publicada.',
                                ),
                                (
                                  'Preciso saber programar?',
                                  'Não. As ferramentas foram construídas para a operação comercial, sem exigir código.',
                                ),
                                (
                                  'Como funciona o mercado de afiliados?',
                                  'A organização cria programas com comissão, termos e produtos; parceiros podem se candidatar e acompanhar suas vendas.',
                                ),
                                (
                                  'Como começo?',
                                  'Escolha um plano disponível e siga o fluxo de ativação oficial. Se já tem conta, entre na organização.',
                                ),
                              ].map(
                                (f) => Container(
                                  margin: const EdgeInsets.only(bottom: 10),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    border: Border.all(color: line),
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: ExpansionTile(
                                    title: Text(
                                      f.$1,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    childrenPadding: const EdgeInsets.fromLTRB(
                                      20,
                                      0,
                                      20,
                                      18,
                                    ),
                                    expandedAlignment: Alignment.centerLeft,
                                    children: [
                                      Text(
                                        f.$2,
                                        style: const TextStyle(
                                          color: muted,
                                          height: 1.55,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Container(
                      color: obsidian,
                      child: SectionWidth(
                        vertical: 46,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Wordmark(dark: true),
                            const SizedBox(height: 18),
                            const Text(
                              'Sistema operacional de crescimento para negócios.',
                              style: TextStyle(color: Color(0xffc4c4c4)),
                            ),
                            const SizedBox(height: 20),
                            Wrap(
                              spacing: 12,
                              runSpacing: 8,
                              children: [
                                _NavLink('Entrar', widget.onLogin),
                                _NavLink('Planos', plans),
                                _NavLink(
                                  'Parceiros',
                                  () => openExisting(context, '/parceiros'),
                                ),
                                _NavLink(
                                  'Privacidade',
                                  () => Navigator.pushNamed(
                                    context,
                                    '/privacidade',
                                  ),
                                ),
                                _NavLink(
                                  'Termos',
                                  () => openExisting(context, '/terms'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            const Text(
                              'LeadCapture',
                              style: TextStyle(
                                color: Color(0xff999999),
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NavLink extends StatelessWidget {
  const _NavLink(this.label, this.action);
  final String label;
  final VoidCallback action;
  @override
  Widget build(BuildContext c) => TextButton(
    onPressed: action,
    style: TextButton.styleFrom(
      foregroundColor: Colors.white,
      minimumSize: const Size(44, 44),
      padding: const EdgeInsets.symmetric(horizontal: 10),
    ),
    child: Text(label),
  );
}

class _FeatureGrid extends StatelessWidget {
  const _FeatureGrid({required this.items});
  final List<(IconData, String, String)> items;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (c, b) {
      final cols = b.maxWidth >= 880
          ? 3
          : b.maxWidth >= 530
          ? 2
          : 1;
      final w = (b.maxWidth - 14 * (cols - 1)) / cols;
      return Wrap(
        spacing: 14,
        runSpacing: 14,
        children: items
            .map(
              (i) => SizedBox(
                width: w,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 156),
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    border: Border.all(color: line),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(i.$1, color: emerald, size: 27),
                      const SizedBox(height: 15),
                      Text(
                        i.$2,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 17,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        i.$3,
                        style: const TextStyle(
                          color: muted,
                          height: 1.45,
                          fontSize: 14,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            )
            .toList(),
      );
    },
  );
}

class _SplitFeature extends StatelessWidget {
  const _SplitFeature({
    required this.image,
    required this.title,
    required this.description,
    required this.actions,
    this.dark = false,
  });
  final String image, title, description;
  final List<Widget> actions;
  final bool dark;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (c, b) {
      final copy = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionTitle(title, description, dark: dark),
          const SizedBox(height: 24),
          Wrap(spacing: 10, runSpacing: 10, children: actions),
        ],
      );
      final figure = ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: AspectRatio(
          aspectRatio: 1.55,
          child: Image.asset(image, fit: BoxFit.cover, semanticLabel: title),
        ),
      );
      return b.maxWidth >= 780
          ? Row(
              children: [
                Expanded(child: figure),
                const SizedBox(width: 40),
                Expanded(child: copy),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [copy, const SizedBox(height: 24), figure],
            );
    },
  );
}

class _PlanSkeleton extends StatelessWidget {
  const _PlanSkeleton();
  @override
  Widget build(BuildContext c) => Semantics(
    label: 'Carregando planos',
    child: ExcludeSemantics(
      child: LayoutBuilder(
        builder: (c, b) => Wrap(
          spacing: 16,
          runSpacing: 16,
          children: List.generate(
            b.maxWidth > 700 ? 3 : 1,
            (i) => Container(
              width: b.maxWidth > 700 ? (b.maxWidth - 32) / 3 : b.maxWidth,
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                border: Border.all(color: line),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final w in [0.5, 0.8, 1.0, 0.65]) ...[
                    FractionallySizedBox(
                      widthFactor: w,
                      child: Container(
                        height: 18,
                        decoration: BoxDecoration(
                          color: canvas,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _PlanNotice extends StatelessWidget {
  const _PlanNotice(this.message, this.retry);
  final String message;
  final VoidCallback retry;
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      border: Border.all(color: line),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(message, style: const TextStyle(color: muted)),
        const SizedBox(height: 14),
        OutlinedButton(onPressed: retry, child: const Text('Tentar novamente')),
      ],
    ),
  );
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({required this.plan, required this.onSelect});
  final PublicPlan plan;
  final VoidCallback onSelect;
  @override
  Widget build(BuildContext c) => Container(
    padding: const EdgeInsets.all(22),
    decoration: BoxDecoration(
      color: plan.featured ? const Color(0xff102319) : Colors.white,
      border: Border.all(color: plan.featured ? const Color(0xff38694e) : line),
      borderRadius: BorderRadius.circular(20),
    ),
    child: DefaultTextStyle(
      style: TextStyle(
        color: plan.featured ? Colors.white : ink,
        fontSize: 14,
        height: 1.45,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (plan.featured)
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: Text(
                'Destaque',
                style: TextStyle(color: green, fontWeight: FontWeight.w600),
              ),
            ),
          Text(
            plan.name,
            style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w700),
          ),
          if (plan.tagline.isNotEmpty) Text(plan.tagline),
          const SizedBox(height: 18),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              Text(
                plan.price,
                style: const TextStyle(
                  fontSize: 29,
                  letterSpacing: -1,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(plan.period),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            '${plan.limit('leads_per_month')} leads/mês · ${plan.limit('brands')} marcas',
          ),
          const SizedBox(height: 15),
          for (final f in plan.features) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.check,
                  size: 18,
                  color: plan.featured ? green : emerald,
                ),
                const SizedBox(width: 8),
                Expanded(child: Text(f)),
              ],
            ),
            const SizedBox(height: 8),
          ],
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: plan.featured
                ? LightButton(
                    !kIsWeb
                        ? 'Entrar na organização'
                        : plan.consultation
                        ? 'Falar com vendas'
                        : 'Escolher plano',
                    onSelect,
                  )
                : FilledButton(
                    onPressed: onSelect,
                    child: Text(
                      !kIsWeb
                          ? 'Entrar na organização'
                          : plan.consultation
                          ? 'Falar com vendas'
                          : 'Escolher plano',
                    ),
                  ),
          ),
        ],
      ),
    ),
  );
}

class _RadarIllustration extends CustomPainter {
  const _RadarIllustration();
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * .52, size.height * .43);
    final span = size.shortestSide * .42;
    final line = Paint()
      ..color = const Color(0x6684e8aa)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (final factor in [.35, .66, 1.0]) {
      canvas.drawCircle(center, span * factor, line);
    }
    canvas.drawLine(
      center.translate(-span, 0),
      center.translate(span, 0),
      line,
    );
    canvas.drawLine(
      center.translate(0, -span),
      center.translate(0, span),
      line,
    );
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: span),
      -1.15,
      .76,
      true,
      Paint()..color = const Color(0x3065dfa9),
    );
    for (final p in [
      const Offset(-.48, -.28),
      const Offset(.39, -.36),
      const Offset(.56, .18),
      const Offset(-.17, .39),
    ]) {
      final pt = center + Offset(p.dx * span, p.dy * span);
      canvas.drawCircle(pt, 8, Paint()..color = const Color(0x4465dfa9));
      canvas.drawCircle(pt, 3, Paint()..color = const Color(0xff65dfa9));
    }
    canvas.drawCircle(center, 4, Paint()..color = const Color(0xff65dfa9));
  }

  @override
  bool shouldRepaint(covariant _RadarIllustration oldDelegate) => false;
}
