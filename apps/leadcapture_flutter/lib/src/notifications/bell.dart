import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../design.dart';
import '../workspace/api.dart';

typedef NotificationCount = ({int unread, bool partial});

abstract interface class NotificationSummaryBackend {
  Future<NotificationCount> summary(Session s, String brand);
}

class HttpNotificationSummaryBackend implements NotificationSummaryBackend {
  HttpNotificationSummaryBackend({
    http.Client? client,
    String origin = apiOrigin,
  }) : client = client ?? http.Client(),
       origin = Uri.parse(origin) {
    if (this.origin.userInfo.isNotEmpty ||
        this.origin.hasQuery ||
        this.origin.hasFragment ||
        !['', '/'].contains(this.origin.path) ||
        !(this.origin.scheme == 'https' ||
            this.origin.scheme == 'http' &&
                ['127.0.0.1', 'localhost'].contains(this.origin.host))) {
      throw ArgumentError('Origem inválida');
    }
  }
  final http.Client client;
  final Uri origin;
  @override
  Future<NotificationCount> summary(Session s, String brand) async {
    if (!RegExp(r'^[a-zA-Z0-9_-]{1,64}$').hasMatch(brand)) {
      throw const ApiFailure('Organização inválida.');
    }
    final req =
        http.Request(
            'POST',
            origin.resolve('/api/notifications-native/summary'),
          )
          ..followRedirects = false
          ..headers.addAll({
            'Accept': 'application/json',
            'Authorization': 'Bearer ${s.token}',
            'x-brand-id': brand,
            'Content-Type': 'application/json',
            'Cache-Control': 'no-store',
          })
          ..body = '{}';
    final res = await http.Response.fromStream(
      await client.send(req).timeout(const Duration(seconds: 10)),
    ).timeout(const Duration(seconds: 8));
    final j = object(jsonDecode(utf8.decode(res.bodyBytes)));
    if (res.statusCode != 200 ||
        j['success'] != true ||
        j['brand_id'] != brand ||
        j['unread'] is! int ||
        j['unread'] < 0 ||
        j['partial'] is! bool) {
      throw const ApiFailure('Contagem não confirmada.');
    }
    return (unread: j['unread'] as int, partial: j['partial'] as bool);
  }
}

class NotificationBell extends StatefulWidget {
  const NotificationBell({
    super.key,
    required this.session,
    required this.brand,
    required this.backend,
    required this.enabled,
    required this.onTap,
  });
  final Session session;
  final String? brand;
  final NotificationSummaryBackend? backend;
  final bool enabled;
  final VoidCallback onTap;
  @override
  State<NotificationBell> createState() => _NotificationBellState();
}

class _NotificationBellState extends State<NotificationBell>
    with WidgetsBindingObserver {
  NotificationCount? count;
  Timer? timer;
  int epoch = 0;
  bool foreground = true, busy = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    load();
    if (widget.backend != null) {
      timer = Timer.periodic(const Duration(seconds: 30), (_) => load());
    }
  }

  @override
  void didUpdateWidget(covariant NotificationBell old) {
    super.didUpdateWidget(old);
    if (old.brand != widget.brand ||
        old.session.token != widget.session.token ||
        old.backend != widget.backend ||
        old.enabled != widget.enabled) {
      if (old.backend != widget.backend) {
        timer?.cancel();
        timer = widget.backend == null
            ? null
            : Timer.periodic(const Duration(seconds: 30), (_) => load());
      }
      epoch++;
      busy = false;
      count = null;
      load();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (foreground) load();
  }

  Future<void> load() async {
    final b = widget.brand, api = widget.backend;
    if (!mounted ||
        !foreground ||
        !widget.enabled ||
        api == null ||
        b == null ||
        busy) {
      return;
    }
    final n = ++epoch;
    busy = true;
    try {
      final value = await api.summary(widget.session, b);
      if (mounted && n == epoch) setState(() => count = value);
    } catch (_) {
      if (mounted && n == epoch) setState(() => count = null);
    } finally {
      if (n == epoch) busy = false;
    }
  }

  @override
  void dispose() {
    epoch++;
    timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final value = count,
        label = value == null
            ? 'Notificações'
            : value.partial
            ? 'Notificações • contagem parcial'
            : 'Notificações • ${value.unread} não lidas';
    final icon = const Icon(Icons.notifications_none);
    return IconButton(
      tooltip: label,
      onPressed: widget.enabled ? widget.onTap : null,
      icon: Badge(
        backgroundColor: emerald,
        isLabelVisible: value != null && value.unread > 0,
        label: Text(
          value == null
              ? ''
              : value.unread > 99
              ? '99+'
              : value.partial
              ? '${value.unread}+'
              : '${value.unread}',
        ),
        child: icon,
      ),
    );
  }
}
