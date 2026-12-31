import 'package:flutter/material.dart';
import 'api.dart';
import 'checkout.dart';
import 'controller.dart';
import 'page.dart';
import 'public_destination.dart';
import 'public_legacy_handoff.dart';
import 'referral.dart';
import 'tracking.dart';

const _paper = Color(0xfffaf9f6),
    _ink = Color(0xff202720),
    _muted = Color(0xff656b63);

/// Direct public payment route. No auto submit, no customer PII in URL.
/// Checks the persisted operation first, then a verified cart before opening
/// the existing checkout. The checkout owns its existing order guards.
class PublicCheckoutEntry extends StatefulWidget {
  const PublicCheckoutEntry({
    super.key,
    required this.slug,
    required this.backend,
    required this.storage,
    this.shared,
    this.referral = const StorefrontReferral(),
    this.checkoutStorage = const SecureCheckoutStorage(),
    this.trackingStorage = const SecureTrackingStorage(),
  });
  final String slug;
  final StorefrontBackend backend;
  final ShoppingStore storage;
  final ShopController? shared;
  final StorefrontReferral referral;
  final CheckoutStorage checkoutStorage;
  final TrackingStorage trackingStorage;
  @override
  State<PublicCheckoutEntry> createState() => _PublicCheckoutEntryState();
}

class _PublicCheckoutEntryState extends State<PublicCheckoutEntry> {
  late final ShopController shop =
      widget.shared ??
      ShopController(widget.backend, widget.storage, widget.slug);
  bool loading = true, ready = false;
  String? issue;
  int epoch = 0;
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    epoch++;
    if (widget.shared == null) shop.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final e = ++epoch;
    setState(() {
      loading = true;
      ready = false;
      issue = null;
    });
    try {
      if (widget.shared == null || shop.data == null) await shop.load();
      if (!mounted || e != epoch) return;
      final data = shop.data;
      if (data == null || widget.backend is! CheckoutBackend) {
        setState(() => issue = 'Compra indisponível nesta loja.');
        return;
      }
      final pending = await widget.checkoutStorage.read(data.store.id);
      if (!mounted || e != epoch) return;
      // Recovery precedes cart validation and referral gating, but does not
      // create another order. Existing checkout validates local marker shape.
      if (pending != null) {
        setState(() => ready = true);
        return;
      }
      if (widget.referral.invalid) {
        setState(
          () => issue = 'Indicação inválida. Abra novamente o link original.',
        );
        return;
      }
      if (widget.referral.hasContext) {
        setState(
          () => issue =
              'Compras com indicação precisam ser concluídas na loja original.',
        );
        return;
      }
      if (shop.cart.isEmpty) {
        setState(() => issue = 'Sua sacola está vazia.');
        return;
      }
      if (!shop.cartValid) {
        setState(
          () => issue =
              'Revise os itens, quantidades ou disponibilidade na sacola.',
        );
        return;
      }
      final valid = await shop.review();
      if (!mounted || e != epoch) return;
      if (valid) {
        setState(() => ready = true);
      } else {
        setState(
          () => issue = 'A loja ou os preços mudaram. Revise sua sacola.',
        );
      }
    } catch (_) {
      if (mounted && e == epoch) {
        setState(
          () => issue = 'Não foi possível confirmar a recuperação ou a compra.',
        );
      }
    } finally {
      if (mounted && e == epoch) setState(() => loading = false);
    }
  }

  String get canonicalSlug => shop.data?.store.slug ?? widget.slug;
  Color get accent => _brandColor(shop.data?.store);
  void catalog() => Navigator.pushReplacementNamed(
    context,
    widget.referral.publicPath('/vitrine/$canonicalSlug/'),
  );
  void cart() => Navigator.pushReplacementNamed(
    context,
    widget.referral.publicPath('/vitrine/$canonicalSlug/sacola'),
  );
  @override
  Widget build(BuildContext context) {
    final backend = widget.backend;
    if (ready && shop.data != null && backend is CheckoutBackend) {
      return CheckoutPage(
        shop: shop,
        backend: backend as CheckoutBackend,
        accent: accent,
        storage: widget.checkoutStorage,
        trackingStorage: widget.trackingStorage,
        onPublicExit: catalog,
        hasReferral: widget.referral.hasContext,
        referralInvalid: widget.referral.invalid,
        legacy: () => openLegacyPublicStore(
          context,
          widget.referral.publicPath('/catalogo/$canonicalSlug/checkout'),
        ),
      );
    }
    return _PublicStatusPage(
      store: shop.data?.store,
      title: 'Finalizar compra',
      icon: Icons.shopping_bag_outlined,
      loading: loading,
      message: issue ?? 'Conferindo a sacola desta loja.',
      actions: [
        FilledButton.icon(
          onPressed: loading ? null : catalog,
          icon: const Icon(Icons.storefront_outlined),
          label: const Text('Voltar à vitrine'),
        ),
        OutlinedButton.icon(
          onPressed: loading ? null : cart,
          icon: const Icon(Icons.shopping_bag_outlined),
          label: const Text('Abrir sacola'),
        ),
        if (widget.referral.hasContext && !widget.referral.invalid)
          OutlinedButton.icon(
            onPressed: loading
                ? null
                : () => openLegacyPublicStore(
                    context,
                    widget.referral.publicPath(
                      '/catalogo/$canonicalSlug/checkout',
                    ),
                  ),
            icon: const Icon(Icons.open_in_new),
            label: const Text('Loja original'),
          ),
        TextButton(
          onPressed: loading ? null : load,
          child: const Text('Tentar novamente'),
        ),
      ],
    );
  }
}

/// Public club alias continuity only. Legacy /club/lookup and /club/join
/// collect personal identifiers or send e-mail and are NOT called here.
/// The active store identity is verified; benefits and membership are not.
class PublicClubEntry extends StatefulWidget {
  const PublicClubEntry({
    super.key,
    required this.slug,
    required this.backend,
    this.referral = const StorefrontReferral(),
  });
  final String slug;
  final StorefrontBackend backend;
  final StorefrontReferral referral;
  @override
  State<PublicClubEntry> createState() => _PublicClubEntryState();
}

class _PublicClubEntryState extends State<PublicClubEntry> {
  late Future<StoreCatalog> future;
  @override
  void initState() {
    super.initState();
    future = widget.backend.catalog(widget.slug);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<StoreCatalog>(
    future: future,
    builder: (c, s) {
      final store = s.data?.store;
      final waiting = s.connectionState != ConnectionState.done;
      final slug = store?.slug ?? widget.slug;
      return _PublicStatusPage(
        store: store,
        title: 'Clube da loja',
        icon: Icons.workspace_premium_outlined,
        loading: waiting,
        message: s.hasError
            ? 'Não foi possível confirmar a loja.'
            : store == null
            ? 'Carregando a loja…'
            : 'Os benefícios, a adesão e o acesso de membros ainda não estão confirmados nesta versão. Não é necessário informar dados pessoais.',
        actions: [
          FilledButton.icon(
            onPressed: waiting
                ? null
                : () => Navigator.pushReplacementNamed(
                    context,
                    widget.referral.publicPath('/vitrine/$slug/'),
                  ),
            icon: const Icon(Icons.storefront_outlined),
            label: const Text('Voltar à vitrine'),
          ),
          if (store != null && !widget.referral.invalid)
            OutlinedButton.icon(
              onPressed: () => openLegacyPublicStore(
                context,
                widget.referral.publicPath('/catalogo/$slug/clube'),
              ),
              icon: const Icon(Icons.open_in_new),
              label: const Text('Consultar clube na loja original'),
            ),
          if (s.hasError)
            TextButton(
              onPressed: () =>
                  setState(() => future = widget.backend.catalog(widget.slug)),
              child: const Text('Tentar novamente'),
            ),
        ],
      );
    },
  );
}

Color _brandColor(PublicStore? store) {
  final raw = store?.primary ?? '';
  final rgb = int.tryParse(raw.replaceFirst('#', ''), radix: 16);
  if (rgb == null || raw.length != 7) return const Color(0xff315443);
  final color = Color(0xff000000 | rgb);
  return color.computeLuminance() > .3
      ? Color.lerp(color, Colors.black, .55)!
      : color;
}

class _PublicStatusPage extends StatelessWidget {
  const _PublicStatusPage({
    required this.store,
    required this.title,
    required this.icon,
    required this.loading,
    required this.message,
    required this.actions,
  });
  final PublicStore? store;
  final String title, message;
  final IconData icon;
  final bool loading;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) {
    final accent = _brandColor(store);
    return Theme(
      data: Theme.of(context).copyWith(
        colorScheme: ColorScheme.fromSeed(seedColor: accent),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: accent,
            foregroundColor: Colors.white,
            minimumSize: const Size(45, 50),
          ),
        ),
      ),
      child: Scaffold(
        backgroundColor: _paper,
        appBar: AppBar(
          backgroundColor: Colors.white,
          automaticallyImplyLeading: false,
          title: Text(
            store?.name ?? 'Vitrine',
            style: const TextStyle(fontWeight: FontWeight.w800, color: _ink),
          ),
        ),
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Container(
                  padding: const EdgeInsets.all(26),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: const Color(0xffe5e6e0)),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 68,
                          height: 68,
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: .1),
                            borderRadius: BorderRadius.circular(22),
                          ),
                          child: Icon(icon, color: accent, size: 34),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        title,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w800,
                          color: _ink,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        message,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: _muted, height: 1.5),
                      ),
                      if (loading)
                        const Padding(
                          padding: EdgeInsets.only(top: 15),
                          child: LinearProgressIndicator(),
                        ),
                      const SizedBox(height: 18),
                      for (final action in actions)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: action,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Route factory for cold links and in-store navigation. Parsed route names
/// retain only canonical paths and validated referral fields.
Route<dynamic>? publicStoreRoute(
  RouteSettings settings, {
  required StorefrontBackend backend,
  required ShoppingStore shoppingStore,
  Uri? capturedUri,
  CheckoutStorage checkoutStorage = const SecureCheckoutStorage(),
  TrackingStorage trackingStorage = const SecureTrackingStorage(),
}) {
  final d = PublicStoreDestination.parse(
    settings.name,
    capturedUri: capturedUri,
  );
  if (d == null) return null;
  final arg = settings.arguments;
  final shop =
      arg is StorefrontLaunch &&
          !arg.shop.disposed &&
          (arg.shop.slug == d.slug || arg.shop.data?.store.slug == d.slug)
      ? arg.shop
      : null;
  return MaterialPageRoute(
    settings: RouteSettings(name: d.routeName),
    builder: (context) => switch (d.kind) {
      PublicStoreKind.tracking ||
      PublicStoreKind.history => PublicTrackingEntry(
        slug: d.slug,
        backend: backend,
        initialCode: d.trackingCode,
        storage: trackingStorage,
        onPublicExit: (slug) =>
            Navigator.pushReplacementNamed(context, '/vitrine/$slug/'),
      ),
      PublicStoreKind.checkout => PublicCheckoutEntry(
        slug: d.slug,
        backend: backend,
        storage: shoppingStore,
        shared: shop,
        referral: d.referral,
        checkoutStorage: checkoutStorage,
        trackingStorage: trackingStorage,
      ),
      PublicStoreKind.club => PublicClubEntry(
        slug: d.slug,
        backend: backend,
        referral: d.referral,
      ),
      _ => StorefrontPage(
        slug: d.slug,
        productSlug: d.productSlug,
        backend: backend,
        storage: shoppingStore,
        shared: shop,
        referral: d.referral,
        initialCart: d.kind == PublicStoreKind.cart,
      ),
    },
  );
}
