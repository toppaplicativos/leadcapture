import 'dart:io';

/// Hard fence for Dart HTTP connections in the native local QA candidate.
/// Use the numerical loopback address, never system proxies or remote hosts.
void restrictQaTransport(Uri origin) {
  HttpOverrides.global = LocalQaHttpOverrides(origin);
}

class LocalQaHttpOverrides extends HttpOverrides {
  LocalQaHttpOverrides(this.origin);
  final Uri origin;

  bool permits(Uri uri, String? proxyHost, int? proxyPort) =>
      proxyHost == null &&
      proxyPort == null &&
      uri.scheme == origin.scheme &&
      uri.host == origin.host &&
      uri.port == origin.port &&
      uri.userInfo.isEmpty;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.findProxy = (_) => 'DIRECT';
    client.connectionFactory = (uri, proxyHost, proxyPort) {
      if (!permits(uri, proxyHost, proxyPort)) {
        return Future.error(
          const SocketException('Destino bloqueado no QA local'),
        );
      }
      return Socket.startConnect(InternetAddress.loopbackIPv4, origin.port);
    };
    return client;
  }
}
