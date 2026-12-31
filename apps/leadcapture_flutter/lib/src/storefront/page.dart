import 'package:flutter/material.dart';
import 'public_legacy_handoff.dart';
import 'api.dart';
import 'controller.dart';
import 'checkout.dart';
import 'tracking.dart';
import 'install_platform.dart';
import 'referral.dart';

const _paper = Color(0xfffaf9f6),
    _text = Color(0xff202720),
    _sub = Color(0xff656b63),
    _stroke = Color(0xffe5e6e0);

class StorefrontPage extends StatefulWidget {
  const StorefrontPage({
    super.key,
    required this.slug,
    this.productSlug,
    required this.backend,
    this.storage = const SecureShoppingStore(),
    this.shared,
    this.referral = const StorefrontReferral(),
    this.initialCart = false,
  });
  final String slug;
  final String? productSlug;
  final StorefrontBackend backend;
  final ShoppingStore storage;
  final ShopController? shared;
  final StorefrontReferral referral;
  final bool initialCart;
  @override
  State<StorefrontPage> createState() => _StorefrontPageState();
}

class _StorefrontPageState extends State<StorefrontPage> {
  late final ShopController shop =
      widget.shared ??
      ShopController(widget.backend, widget.storage, widget.slug);
  final _search = TextEditingController();
  String category = 'Todos', search = '', sort = 'Destaques';
  String? collectionId;
  int visible = 24, photo = 0;
  bool _initialCartOpened = false;
  @override
  void initState() {
    super.initState();
    if (widget.initialCart) shop.addListener(_maybeOpenInitialCart);
    if (widget.shared == null) shop.load();
    if (widget.initialCart) _maybeOpenInitialCart();
  }

  void _maybeOpenInitialCart() {
    if (!mounted || _initialCartOpened || shop.loading || shop.data == null) {
      return;
    }
    _initialCartOpened = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !shop.loading && shop.data != null) _cart();
    });
  }

  @override
  void dispose() {
    if (widget.initialCart) shop.removeListener(_maybeOpenInitialCart);
    _search.dispose();
    if (widget.shared == null) shop.dispose();
    super.dispose();
  }

  Color get accent {
    final raw = shop.data?.store.primary ?? '';
    final code = int.tryParse(raw.replaceFirst('#', ''), radix: 16);
    if (code == null || raw.length != 7) return const Color(0xff294c39);
    final c = Color(0xff000000 | code);
    return c.computeLuminance() > .30 ? Color.lerp(c, Colors.black, .55)! : c;
  }

  String get base => '/vitrine/${shop.data?.store.slug ?? widget.slug}';
  String? legacy([String suffix = '']) {
    // Handoff uses the canonical identity returned by the exact store API.
    final slug = shop.data?.store.slug ?? widget.slug;
    return widget.referral.legacyPath('/catalogo/$slug$suffix');
  }

  Future<void> _openLegacy(BuildContext ctx, [String suffix = '']) async {
    final path = legacy(suffix);
    if (path == null) {
      ScaffoldMessenger.of(ctx).showSnackBar(
        const SnackBar(
          content: Text('Indicação inválida. Abra novamente o link original.'),
        ),
      );
      return;
    }
    await openLegacyPublicStore(ctx, path);
  }

  void detail(StoreProduct p) => Navigator.pushNamed(
    context,
    widget.referral.publicPath('$base/produto/${p.slug}'),
    arguments: StorefrontLaunch(shop),
  );
  void goHome() {
    if (widget.initialCart || widget.productSlug != null) {
      if (!widget.initialCart &&
          widget.shared != null &&
          Navigator.canPop(context)) {
        Navigator.pop(context);
      } else {
        Navigator.pushReplacementNamed(
          context,
          widget.referral.publicPath('$base/'),
        );
      }
    }
  }

  bool get _canInstall {
    final store = shop.data?.store;
    if (store == null || !store.pwaEnabled) return false;
    return ['prompt', 'ios', 'manual'].contains(storeInstallState(store.slug));
  }

  Future<void> _install() async {
    final store = shop.data?.store;
    if (store == null || !store.pwaEnabled) return;
    final current = storeInstallState(store.slug);
    if (current == 'hidden' || current == 'installed') return;
    if (!mounted) return;
    Future<void> runPrompt(BuildContext dialogContext) async {
      // Call the browser prompt from the explicit button gesture, not on load.
      final result = await promptStoreInstall(store.slug);
      if (!mounted || !dialogContext.mounted) return;
      Navigator.pop(dialogContext);
      if (result == 'accepted') {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Instalação solicitada pelo navegador.'),
          ),
        );
      } else if (result == 'unavailable') {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Use o menu do navegador para adicionar esta loja à tela inicial.',
            ),
          ),
        );
      }
      setState(() {});
    }

    Widget content(BuildContext ctx) => Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 66,
              height: 66,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: .1),
                borderRadius: BorderRadius.circular(18),
              ),
              clipBehavior: Clip.antiAlias,
              child: store.logo != null
                  ? _photo(store.logo!, fit: BoxFit.contain)
                  : Icon(Icons.install_mobile, color: accent, size: 32),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            store.pwaTitle.isNotEmpty ? store.pwaTitle : 'Instale a loja',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              color: _text,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            store.pwaSubtitle.isNotEmpty
                ? store.pwaSubtitle
                : '${store.name} sempre à mão, sem precisar buscar o link novamente.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: _sub, height: 1.4),
          ),
          const SizedBox(height: 20),
          if (current == 'prompt')
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: accent,
                foregroundColor: Colors.white,
              ),
              onPressed: () => runPrompt(ctx),
              icon: const Icon(Icons.download_outlined),
              label: const Text('Instalar agora'),
            )
          else ...[
            Container(
              padding: const EdgeInsets.all(15),
              decoration: BoxDecoration(
                color: _paper,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    current == 'ios' ? Icons.ios_share : Icons.more_vert,
                    color: accent,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      current == 'ios'
                          ? 'No Safari, toque em Compartilhar e depois em Adicionar à Tela de Início.'
                          : 'Abra o menu do navegador. Se disponível, escolha Instalar app ou Adicionar à tela inicial.',
                      style: const TextStyle(color: _text, height: 1.5),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Compras e atualização de pedidos continuam precisando de internet.',
              textAlign: TextAlign.center,
              style: TextStyle(color: _sub, fontSize: 12),
            ),
            const SizedBox(height: 12),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: accent,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Entendi'),
            ),
          ],
          if (current == 'prompt')
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Agora não'),
            ),
        ],
      ),
    );
    if (MediaQuery.sizeOf(context).width < 600) {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        backgroundColor: Colors.white,
        builder: (ctx) => SingleChildScrollView(child: content(ctx)),
      );
    } else {
      await showDialog<void>(
        context: context,
        builder: (ctx) => Dialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 450),
            child: SingleChildScrollView(child: content(ctx)),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: shop,
    builder: (context, _) {
      final data = shop.data;
      final product = widget.productSlug == null
          ? null
          : shop.bySlug(widget.productSlug!);
      final width = MediaQuery.sizeOf(context).width, mobile = width < 600;
      return Theme(
        data: Theme.of(context).copyWith(
          colorScheme: ColorScheme.fromSeed(
            seedColor: accent,
            primary: accent,
            surface: Colors.white,
          ),
          scaffoldBackgroundColor: _paper,
          filledButtonTheme: FilledButtonThemeData(
            style: FilledButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: Colors.white,
              minimumSize: const Size(45, 50),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
          dividerColor: _stroke,
        ),
        child: Title(
          title: data == null
              ? 'Vitrine'
              : product == null
              ? data.store.name
              : '${product.name} · ${data.store.name}',
          color: accent,
          child: Scaffold(
            backgroundColor: _paper,
            appBar: PreferredSize(
              preferredSize: Size.fromHeight(mobile ? 72 : 78),
              child: _header(data, mobile),
            ),
            body: shop.loading && data == null
                ? _skeleton(width)
                : data == null
                ? _error()
                : widget.productSlug != null && product == null
                ? _missing()
                : product != null
                ? _product(data, product, width)
                : _catalog(data, width),
            bottomNavigationBar: mobile && data != null
                ? (product != null ? _productBottom(product) : _mobileNav())
                : null,
          ),
        ),
      );
    },
  );
  Widget _header(StoreCatalog? data, bool mobile) => Material(
    color: Colors.white,
    child: SafeArea(
      bottom: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1240),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: mobile ? 18 : 36,
              vertical: 12,
            ),
            child: Row(
              children: [
                if (widget.productSlug != null || widget.initialCart)
                  IconButton(
                    tooltip: 'Voltar à vitrine',
                    onPressed: goHome,
                    icon: const Icon(Icons.arrow_back_rounded, size: 22),
                  ),
                if (data?.store.logo != null)
                  SizedBox(
                    width: 42,
                    height: 42,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(13),
                      child: _photo(data!.store.logo!, fit: BoxFit.contain),
                    ),
                  ),
                if (data?.store.logo != null) const SizedBox(width: 10),
                Expanded(
                  child: InkWell(
                    onTap: goHome,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          data?.store.name ?? 'Vitrine',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: mobile ? 19 : 23,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -.8,
                            color: _text,
                          ),
                        ),
                        const Text(
                          'LOJA OFICIAL',
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 1.7,
                            color: _sub,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (!mobile) ...[
                  TextButton(onPressed: goHome, child: const Text('Vitrine')),
                  const SizedBox(width: 20),
                  TextButton(
                    onPressed: data == null ? null : _tracking,
                    child: const Text('Meus pedidos'),
                  ),
                  const SizedBox(width: 20),
                ],
                if (_canInstall)
                  if (MediaQuery.sizeOf(context).width >= 1100)
                    OutlinedButton.icon(
                      onPressed: _install,
                      icon: const Icon(Icons.download_outlined, size: 18),
                      label: const Text('Instalar app'),
                    )
                  else
                    IconButton(
                      tooltip: 'Instalar app da loja',
                      onPressed: _install,
                      icon: const Icon(Icons.download_outlined, size: 23),
                    ),
                IconButton(
                  tooltip: 'Sacola (${shop.count})',
                  onPressed: data == null ? null : _cart,
                  icon: Badge(
                    isLabelVisible: shop.count > 0,
                    label: Text('${shop.count}'),
                    backgroundColor: accent,
                    child: const Icon(Icons.shopping_bag_outlined, size: 25),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  Widget _photo(String? url, {BoxFit fit = BoxFit.cover}) => url == null
      ? const ColoredBox(
          color: Color(0xffeeefe9),
          child: Center(
            child: Icon(
              Icons.image_outlined,
              color: Color(0xffa6aca4),
              size: 38,
            ),
          ),
        )
      : Image.network(
          url,
          fit: fit,
          width: double.infinity,
          height: double.infinity,
          filterQuality: FilterQuality.medium,
          errorBuilder: (context, error, stack) => const ColoredBox(
            color: Color(0xffeeefe9),
            child: Center(
              child: Icon(
                Icons.image_not_supported_outlined,
                color: Color(0xffa6aca4),
                size: 35,
              ),
            ),
          ),
          loadingBuilder: (context, child, progress) => progress == null
              ? child
              : const ColoredBox(color: Color(0xffeeefe9)),
        );
  Widget _tag(String label, {Color? bg, Color? fg}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: bg ?? const Color(0xffedf0ea),
      borderRadius: BorderRadius.circular(30),
    ),
    child: Text(
      label,
      style: TextStyle(
        fontSize: 10,
        fontWeight: FontWeight.w700,
        color: fg ?? accent,
      ),
    ),
  );
  Widget _catalog(StoreCatalog data, double width) {
    final mobile = width < 600,
        desktop = width >= 1050,
        pad = mobile
            ? 18.0
            : width < 1050
            ? 32.0
            : 40.0;
    final categories = [
      'Todos',
      ...data.products
          .map((p) => p.category)
          .where((c) => c.isNotEmpty)
          .toSet(),
    ];
    final collection = data.collections
        .where((c) => c.id == collectionId)
        .firstOrNull;
    final list = data.products
        .where(
          (p) =>
              (category == 'Todos' || p.category == category) &&
              (collection == null || collection.productIds.contains(p.id)) &&
              '${p.name} ${p.category} ${p.subtitle}'.toLowerCase().contains(
                search.toLowerCase(),
              ),
        )
        .toList();
    if (sort == 'Menor preço') {
      list.sort(
        (a, b) => a.currency == b.currency
            ? (a.price ?? 99999999999).compareTo(b.price ?? 99999999999)
            : a.currency.compareTo(b.currency),
      );
    }
    if (sort == 'Maior preço') {
      list.sort(
        (a, b) => a.currency == b.currency
            ? (b.price ?? -1).compareTo(a.price ?? -1)
            : a.currency.compareTo(b.currency),
      );
    }
    return RefreshIndicator(
      onRefresh: shop.load,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1240),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(pad, 18, pad, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!data.store.open ||
                          data.store.announcement.isNotEmpty)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          margin: const EdgeInsets.only(bottom: 12),
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: .09),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            !data.store.open
                                ? 'Loja fechada para novos pedidos • catálogo disponível'
                                : data.store.announcement,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: accent,
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      _hero(data.store, mobile, desktop),
                      SizedBox(height: mobile || desktop ? 14 : 22),
                      if (desktop)
                        Row(
                          children: [
                            Expanded(child: _searchBox()),
                            const SizedBox(width: 20),
                            _sortBox(),
                          ],
                        )
                      else
                        _searchBox(),
                      SizedBox(height: mobile ? 8 : 16),
                      if (data.collections.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.grid_view_rounded,
                                size: 18,
                                color: _sub,
                              ),
                              const SizedBox(width: 7),
                              Expanded(
                                child: PopupMenuButton<String>(
                                  tooltip: 'Selecionar coleção',
                                  onSelected: (v) => setState(() {
                                    collectionId = v.isEmpty ? null : v;
                                    category = 'Todos';
                                    visible = 24;
                                  }),
                                  itemBuilder: (_) => [
                                    const PopupMenuItem(
                                      value: '',
                                      child: Text('Todas as coleções'),
                                    ),
                                    ...data.collections.map(
                                      (c) => PopupMenuItem(
                                        value: c.id,
                                        child: Text(c.name),
                                      ),
                                    ),
                                  ],
                                  child: Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          collection?.name ??
                                              'Todas as coleções',
                                          style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                          ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      const Icon(Icons.expand_more, size: 19),
                                    ],
                                  ),
                                ),
                              ),
                              if (collection != null)
                                IconButton(
                                  tooltip: 'Limpar coleção',
                                  onPressed: () =>
                                      setState(() => collectionId = null),
                                  icon: const Icon(Icons.close, size: 18),
                                ),
                            ],
                          ),
                        ),
                      if (data.store.categoryCarousel)
                        SizedBox(
                          height: 43,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: categories.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(width: 8),
                            itemBuilder: (context, i) {
                              final cat = categories[i],
                                  active = cat == category;
                              return ChoiceChip(
                                label: Text(cat),
                                selected: active,
                                showCheckmark: false,
                                selectedColor: accent,
                                labelStyle: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: active ? Colors.white : _text,
                                ),
                                backgroundColor: Colors.white,
                                side: BorderSide(
                                  color: active ? accent : _stroke,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(
                                    data.store.categoryShape == 'square'
                                        ? 4
                                        : data.store.categoryShape == 'rounded'
                                        ? 12
                                        : 24,
                                  ),
                                ),
                                onSelected: (_) => setState(() {
                                  category = cat;
                                  visible = 24;
                                }),
                              );
                            },
                          ),
                        ),
                      SizedBox(height: mobile || desktop ? 14 : 26),
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  collection?.name ??
                                      (category == 'Todos'
                                          ? 'Explore a coleção'
                                          : category),
                                  style: TextStyle(
                                    fontSize: mobile ? 23 : 30,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -1,
                                    color: _text,
                                  ),
                                ),
                                Text(
                                  '${list.length} ${list.length == 1 ? 'produto' : 'produtos'}',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: _sub,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (!desktop) _sortBox(compact: true),
                        ],
                      ),
                      SizedBox(height: mobile ? 10 : 15),
                      if (shop.loading)
                        const LinearProgressIndicator(minHeight: 2),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (list.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Center(
                  child: Column(
                    children: [
                      const Icon(
                        Icons.search_off_rounded,
                        size: 40,
                        color: _sub,
                      ),
                      const SizedBox(height: 8),
                      const Text('Nada por aqui.'),
                      TextButton(
                        onPressed: () => setState(() {
                          category = 'Todos';
                          collectionId = null;
                          search = '';
                          _search.clear();
                        }),
                        child: const Text('Limpar filtros'),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else
            SliverToBoxAdapter(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1240),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: pad),
                    child: GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: list.length.clamp(0, visible),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: desktop
                            ? 4
                            : mobile
                            ? 2
                            : 3,
                        mainAxisSpacing: mobile ? 13 : 19,
                        crossAxisSpacing: mobile ? 12 : 19,
                        mainAxisExtent: mobile
                            ? 245
                            : desktop
                            ? 304
                            : 319,
                      ),
                      itemBuilder: (context, i) => _card(list[i], mobile),
                    ),
                  ),
                ),
              ),
            ),
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(pad, 24, pad, 32),
              child: Column(
                children: [
                  if (list.length > visible)
                    OutlinedButton(
                      onPressed: () => setState(() => visible += 24),
                      child: const Text('Ver mais produtos'),
                    ),
                  if (data.truncated || !data.collectionsAvailable)
                    TextButton(
                      onPressed: () => _openLegacy(context),
                      child: const Text('Ver a loja completa'),
                    ),
                  const SizedBox(height: 14),
                  const Divider(),
                  const SizedBox(height: 16),
                  Text(
                    data.store.name,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Confira as condições de compra na finalização.',
                    style: TextStyle(fontSize: 12, color: _sub),
                  ),
                  TextButton(
                    onPressed: () => _openLegacy(context),
                    child: const Text('Acessar a loja original'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _hero(PublicStore s, bool mobile, bool desktop) {
    final height = mobile
        ? 176.0
        : desktop
        ? 218.0
        : 245.0;
    return ClipRRect(
      borderRadius: BorderRadius.circular(mobile ? 20 : 26),
      child: SizedBox(
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: accent),
            if (s.cover != null)
              Positioned(
                right: 0,
                top: 0,
                bottom: 0,
                width: mobile
                    ? MediaQuery.sizeOf(context).width * .75
                    : desktop
                    ? 620
                    : 440,
                child: ShaderMask(
                  shaderCallback: (r) => const LinearGradient(
                    colors: [Colors.transparent, Colors.white],
                    stops: [0, .42],
                  ).createShader(r),
                  blendMode: BlendMode.dstIn,
                  child: _photo(s.cover),
                ),
              ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    accent,
                    accent.withValues(alpha: .97),
                    accent.withValues(alpha: .24),
                  ],
                  stops: const [0, .43, 1],
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: mobile ? 18 : 34,
                vertical: mobile ? 16 : 20,
              ),
              child: Align(
                alignment: Alignment.centerLeft,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: mobile ? 230 : 440),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.name,
                        style: TextStyle(
                          fontSize: mobile ? 28 : 46,
                          letterSpacing: -1.8,
                          height: 1.06,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        s.description.isEmpty
                            ? 'Conheça nossa seleção de produtos.'
                            : s.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: .92),
                          fontSize: mobile ? 12 : 15,
                          height: 1.45,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _searchBox() => TextField(
    controller: _search,
    onChanged: (v) => setState(() {
      search = v;
      visible = 24;
    }),
    decoration: InputDecoration(
      fillColor: Colors.white,
      hintText: 'O que você procura?',
      prefixIcon: const Icon(Icons.search_rounded),
      suffixIcon: search.isNotEmpty
          ? IconButton(
              tooltip: 'Limpar busca',
              onPressed: () => setState(() {
                _search.clear();
                search = '';
              }),
              icon: const Icon(Icons.close),
            )
          : null,
      contentPadding: const EdgeInsets.symmetric(vertical: 14, horizontal: 15),
    ),
  );
  Widget _sortBox({bool compact = false}) => PopupMenuButton<String>(
    tooltip: 'Ordenar produtos',
    onSelected: (v) => setState(() {
      sort = v;
      visible = 24;
    }),
    itemBuilder: (_) => [
      'Destaques',
      'Menor preço',
      'Maior preço',
    ].map((v) => PopupMenuItem(value: v, child: Text(v))).toList(),
    child: Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 9 : 16, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _stroke),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.tune_rounded, size: 18),
          if (!compact) ...[const SizedBox(width: 8), Text(sort)],
          const SizedBox(width: 5),
          const Icon(Icons.expand_more, size: 16),
        ],
      ),
    ),
  );
  Widget _card(StoreProduct p, bool mobile) => Material(
    color: Colors.white,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(18),
      side: const BorderSide(color: _stroke),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: () => detail(p),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                _photo(p.images.firstOrNull),
                if (p.unavailable || p.compare != null)
                  Positioned(
                    top: 10,
                    left: 10,
                    child: _tag(
                      p.unavailable
                          ? (p.availability == 'coming_soon'
                                ? 'Em breve'
                                : 'Indisponível')
                          : 'Oferta',
                      bg: Colors.white,
                      fg: accent,
                    ),
                  ),
                Positioned(
                  right: 10,
                  bottom: 10,
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      p.unavailable
                          ? Icons.info_outline_rounded
                          : p.canCart
                          ? Icons.shopping_bag_outlined
                          : Icons.arrow_outward_rounded,
                      color: accent,
                      size: 20,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.all(mobile ? 11 : 15),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  p.category.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 9,
                    letterSpacing: .8,
                    color: _sub,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                SizedBox(
                  height: mobile ? 34 : 39,
                  child: Text(
                    p.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: mobile ? 13 : 15,
                      height: 1.28,
                      fontWeight: FontWeight.w700,
                      color: _text,
                    ),
                  ),
                ),
                const SizedBox(height: 5),
                SizedBox(
                  height: 15,
                  child: p.compare == null
                      ? null
                      : Text(
                          moneyStore(p.compare, p.currency),
                          style: const TextStyle(
                            fontSize: 10,
                            decoration: TextDecoration.lineThrough,
                            color: _sub,
                          ),
                        ),
                ),
                Text(
                  p.priceLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: mobile ? 17 : 20,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -.5,
                    color: accent,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
  Widget _product(StoreCatalog data, StoreProduct p, double width) {
    final mobile = width < 700;
    final gallery = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AspectRatio(
          aspectRatio: mobile ? 1.2 : 1.15,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: _photo(
              p.images.isEmpty
                  ? null
                  : p.images[photo.clamp(0, p.images.length - 1)],
            ),
          ),
        ),
        if (p.images.length > 1) ...[
          const SizedBox(height: 12),
          SizedBox(
            height: 66,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: p.images.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, i) => InkWell(
                onTap: () => setState(() => photo = i),
                child: Container(
                  width: 66,
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: i == photo ? accent : _stroke,
                      width: i == photo ? 2 : 1,
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: _photo(p.images[i]),
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _tag(p.category),
        const SizedBox(height: 14),
        Text(
          p.name,
          style: TextStyle(
            fontSize: mobile ? 29 : 38,
            fontWeight: FontWeight.w800,
            letterSpacing: -1.3,
            height: 1.12,
            color: _text,
          ),
        ),
        if (p.subtitle.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(p.subtitle, style: const TextStyle(fontSize: 15, color: _sub)),
        ],
        const SizedBox(height: 20),
        if (p.compare != null)
          Text(
            moneyStore(p.compare, p.currency),
            style: const TextStyle(
              fontSize: 15,
              decoration: TextDecoration.lineThrough,
              color: _sub,
            ),
          ),
        Text(
          p.priceLabel,
          style: TextStyle(
            fontSize: 34,
            letterSpacing: -1.4,
            fontWeight: FontWeight.w800,
            color: accent,
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Icon(
              p.unavailable ? Icons.info_outline : Icons.info_outline_rounded,
              color: _sub,
              size: 19,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                p.availability == 'coming_soon'
                    ? 'Em breve'
                    : p.unavailable
                    ? 'Indisponível no momento'
                    : p.canCart
                    ? 'Disponibilidade consultada agora · sem reserva'
                    : 'Disponibilidade a confirmar na loja.',
                style: const TextStyle(fontSize: 12, color: _sub),
              ),
            ),
          ],
        ),
        if (!mobile) ...[
          const SizedBox(height: 22),
          SizedBox(width: double.infinity, child: _buy(p)),
        ],
        const SizedBox(height: 22),
        const Divider(),
        const SizedBox(height: 12),
        if (p.description.isNotEmpty) ...[
          const Text(
            'Sobre o produto',
            style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Text(
            p.description,
            style: const TextStyle(fontSize: 14, color: _sub, height: 1.6),
          ),
        ],
        for (final feature in p.features)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.check_rounded, size: 19, color: accent),
                const SizedBox(width: 10),
                Expanded(child: Text(feature)),
              ],
            ),
          ),
        const SizedBox(height: 20),
        if (!p.canCart)
          const Text(
            'Opções, agendamento ou condições especiais são tratados na loja original.',
            style: TextStyle(fontSize: 12, color: _sub),
          ),
      ],
    );
    return ListView(
      padding: EdgeInsets.symmetric(horizontal: mobile ? 18 : 32, vertical: 22),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1130),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!mobile) ...[
                  TextButton.icon(
                    onPressed: goHome,
                    icon: const Icon(Icons.arrow_back, size: 18),
                    label: const Text('Voltar à vitrine'),
                  ),
                  const SizedBox(height: 14),
                ],
                if (mobile) ...[
                  gallery,
                  const SizedBox(height: 24),
                  info,
                ] else
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: gallery),
                      const SizedBox(width: 42),
                      Expanded(child: info),
                    ],
                  ),
                const SizedBox(height: 30),
                const Text(
                  'Você também pode gostar',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 20),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  height: 260,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: data.products
                        .where((x) => x.id != p.id)
                        .take(8)
                        .length,
                    separatorBuilder: (_, __) => const SizedBox(width: 12),
                    itemBuilder: (context, i) => SizedBox(
                      width: 170,
                      child: _card(
                        data.products.where((x) => x.id != p.id).elementAt(i),
                        true,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buy(StoreProduct p) => FilledButton.icon(
    onPressed: shop.data?.store.open == false || p.unavailable
        ? null
        : p.canCart
        ? () async {
            await shop.change(p, (shop.cart[p.id] ?? 0) + 1);
            if (mounted) _cart();
          }
        : () => _openLegacy(context, '/produto/${p.slug}'),
    icon: Icon(
      p.canCart ? Icons.shopping_bag_outlined : Icons.arrow_outward_rounded,
    ),
    label: Text(
      shop.data?.store.open == false
          ? 'Loja fechada'
          : p.unavailable
          ? 'Indisponível'
          : p.canCart
          ? 'Adicionar à sacola'
          : p.cta == 'book' || p.type == 'appointment'
          ? 'Ver horários na loja'
          : 'Ver opções na loja',
    ),
  );
  Widget _productBottom(StoreProduct p) => SafeArea(
    top: false,
    child: Material(
      color: Colors.white,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 10),
        child: Row(
          children: [
            Expanded(
              child: Text(
                p.priceLabel,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: accent,
                ),
              ),
            ),
            Flexible(flex: 2, child: _buy(p)),
          ],
        ),
      ),
    ),
  );
  Widget _mobileNav() => SafeArea(
    top: false,
    child: Material(
      color: Colors.white,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          _nav(Icons.storefront_outlined, 'Vitrine', goHome),
          _nav(Icons.shopping_bag_outlined, 'Sacola (${shop.count})', _cart),
          _nav(Icons.receipt_long_outlined, 'Pedidos', _tracking),
        ],
      ),
    ),
  );
  Widget _nav(IconData icon, String label, VoidCallback onTap) => InkWell(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 22, color: accent),
          const SizedBox(height: 4),
          Text(
            label,
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    ),
  );

  void _tracking() {
    final backend = widget.backend;
    final store = shop.data?.store;
    if (backend is CheckoutBackend && store != null) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => PublicTrackingPage(
            store: store,
            backend: backend as CheckoutBackend,
            accent: accent,
          ),
        ),
      );
    } else {
      _openLegacy(context, '/historico');
    }
  }

  Future<void> _cart() async {
    if (shop.data == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      constraints: const BoxConstraints(maxWidth: 540),
      builder: (ctx) => SafeArea(
        child: AnimatedBuilder(
          animation: shop,
          builder: (ctx, _) {
            final cart = shop.cart;
            return ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(ctx).height * .85,
              ),
              child: Padding(
                padding: const EdgeInsets.all(22),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Sua sacola',
                            style: TextStyle(
                              fontSize: 27,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -1,
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(ctx),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      shop.data?.store.name ?? '',
                      style: const TextStyle(color: _sub),
                    ),
                    const SizedBox(height: 20),
                    if (cart.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: Text('Sua sacola está vazia.')),
                      )
                    else
                      Flexible(
                        child: ListView(
                          shrinkWrap: true,
                          children: cart.entries.map((e) {
                            final p = shop.find(e.key);
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 9),
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 66,
                                    height: 66,
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(13),
                                      child: _photo(p?.images.firstOrNull),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          p?.name ?? 'Produto não disponível',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        Text(
                                          p?.canCart == true
                                              ? p!.priceLabel
                                              : 'Revise este item',
                                          style: const TextStyle(
                                            fontSize: 12,
                                            color: _sub,
                                          ),
                                        ),
                                        Row(
                                          children: [
                                            IconButton(
                                              tooltip: 'Diminuir',
                                              onPressed: p == null
                                                  ? null
                                                  : () => shop.change(
                                                      p,
                                                      e.value - 1,
                                                    ),
                                              icon: const Icon(
                                                Icons.remove_circle_outline,
                                                size: 20,
                                              ),
                                            ),
                                            Text('${e.value}'),
                                            IconButton(
                                              tooltip: 'Aumentar',
                                              onPressed:
                                                  p?.canCart == true &&
                                                      e.value < p!.purchaseLimit
                                                  ? () => shop.change(
                                                      p,
                                                      e.value + 1,
                                                    )
                                                  : null,
                                              icon: const Icon(
                                                Icons.add_circle_outline,
                                                size: 20,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Remover item',
                                    onPressed: () => shop.remove(e.key),
                                    icon: const Icon(Icons.delete_outline),
                                  ),
                                ],
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                    const Divider(),
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Subtotal estimado',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        Text(
                          shop.cartValid
                              ? moneyStore(shop.subtotal, 'BRL')
                              : 'A conferir',
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Frete, preço final e disponibilidade serão revisados antes do pedido. Nenhuma reserva ou cobrança nesta etapa.',
                      style: TextStyle(fontSize: 12, color: _sub),
                    ),
                    const SizedBox(height: 16),
                    if (widget.backend is CheckoutBackend)
                      Center(
                        child: TextButton.icon(
                          onPressed: () {
                            Navigator.pop(ctx);
                            _openCheckout(widget.backend as CheckoutBackend);
                          },
                          icon: const Icon(Icons.receipt_long_outlined),
                          label: const Text('Consultar pedido pendente'),
                        ),
                      ),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: shop.cartValid && !shop.loading
                            ? () async {
                                final valid = await shop.review();
                                if (!ctx.mounted) return;
                                if (!valid) {
                                  ScaffoldMessenger.of(ctx).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                        'A loja ou os preços mudaram. Revise sua sacola.',
                                      ),
                                    ),
                                  );
                                  return;
                                }
                                if (mounted) {
                                  Navigator.pop(ctx);
                                  await _checkoutReview();
                                }
                              }
                            : null,
                        icon: const Icon(Icons.arrow_forward_rounded),
                        label: Text(
                          shop.loading
                              ? 'Conferindo sacola…'
                              : 'Revisar sacola',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _openCheckout(CheckoutBackend backend) async {
    if (!mounted || shop.data == null) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (ctx) => CheckoutPage(
          shop: shop,
          backend: backend,
          accent: accent,
          hasReferral: widget.referral.hasContext,
          referralInvalid: widget.referral.invalid,
          legacy: () => _openLegacy(ctx),
        ),
      ),
    );
    if (mounted) await shop.load();
  }

  Future<void> _checkoutReview() async {
    if (!mounted || !shop.cartValid) return;
    final backend = widget.backend;
    if (backend is CheckoutBackend) {
      await _openCheckout(backend as CheckoutBackend);
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      constraints: const BoxConstraints(maxWidth: 560),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 18, 24, 24),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Revisão da compra',
                        style: TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w800,
                          color: _text,
                          letterSpacing: -1,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(Icons.check_circle_outline_rounded, color: accent),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Preços e disponibilidade consultados',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                for (final e in shop.cart.entries)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 9),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${e.value} × ${shop.find(e.key)!.name}',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          moneyStore(shop.find(e.key)!.price! * e.value, 'BRL'),
                        ),
                      ],
                    ),
                  ),
                const Divider(),
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Subtotal',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Text(
                      moneyStore(shop.subtotal, 'BRL'),
                      style: TextStyle(
                        fontSize: 27,
                        fontWeight: FontWeight.w800,
                        color: accent,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: _paper,
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Próximo passo: finalizar na loja',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      SizedBox(height: 6),
                      Text(
                        'Esta sacola é uma revisão, ainda não é um pedido. Frete, descontos e pagamento não calculados. A loja original continua disponível; os itens não são transferidos automaticamente.',
                        style: TextStyle(
                          color: _sub,
                          fontSize: 12,
                          height: 1.5,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: () => _openLegacy(ctx),
                    icon: const Icon(Icons.arrow_outward_rounded),
                    label: const Text('Abrir loja original'),
                  ),
                ),
                const SizedBox(height: 5),
                Center(
                  child: TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Continuar explorando'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  bool get _connectionFailed =>
      !webOnline ||
      (shop.error?.toLowerCase().contains('sem conexão') ?? false);
  Widget _error() => Center(
    child: Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.storefront_outlined, size: 48, color: _sub),
          const SizedBox(height: 18),
          Text(
            _connectionFailed
                ? 'Sem conexão com a loja'
                : shop.error ?? 'Não foi possível abrir a vitrine.',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          if (_connectionFailed)
            const Padding(
              padding: EdgeInsets.only(top: 10),
              child: Text(
                'A loja precisa de internet para conferir preços, estoque e pedidos. Nenhuma compra foi enviada.',
                textAlign: TextAlign.center,
                style: TextStyle(color: _sub, height: 1.4),
              ),
            ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: shop.load,
            child: const Text('Tentar novamente'),
          ),
          TextButton(
            onPressed: () => _openLegacy(context),
            child: const Text('Abrir loja original'),
          ),
        ],
      ),
    ),
  );
  Widget _missing() => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('Produto não encontrado.'),
        const SizedBox(height: 12),
        FilledButton(onPressed: goHome, child: const Text('Voltar à vitrine')),
        TextButton(
          onPressed: () =>
              _openLegacy(context, '/produto/${widget.productSlug}'),
          child: const Text('Ver na loja original'),
        ),
      ],
    ),
  );
  Widget _skeleton(double width) => ListView(
    padding: const EdgeInsets.all(20),
    children: [
      Container(
        height: width < 600 ? 212 : 270,
        decoration: BoxDecoration(
          color: _stroke,
          borderRadius: BorderRadius.circular(23),
        ),
      ),
      const SizedBox(height: 18),
      Container(
        height: 52,
        decoration: BoxDecoration(
          color: _stroke,
          borderRadius: BorderRadius.circular(13),
        ),
      ),
      const SizedBox(height: 24),
      GridView.count(
        crossAxisCount: width < 600
            ? 2
            : width < 1050
            ? 3
            : 4,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        crossAxisSpacing: 13,
        mainAxisSpacing: 13,
        children: List.generate(
          8,
          (_) => Container(
            decoration: BoxDecoration(
              color: _stroke,
              borderRadius: BorderRadius.circular(18),
            ),
          ),
        ),
      ),
    ],
  );
}

class StorefrontLaunch {
  const StorefrontLaunch(this.shop);
  final ShopController shop;
}
