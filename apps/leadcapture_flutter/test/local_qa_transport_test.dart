import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:leadcapture_flutter/src/qa_transport_io.dart';

void main() {
  test(
    'QA native transport accepts only exact fixture origin and no proxy',
    () {
      final origin = Uri.parse('http://127.0.0.1:8797');
      final guard = LocalQaHttpOverrides(origin);
      expect(guard.permits(origin.resolve('/api/auth/me'), null, null), isTrue);
      for (final url in [
        'https://app.leadcapture.online/api/auth/login',
        'http://localhost:8797/',
        'http://127.0.0.1:8796/',
        'https://127.0.0.1:8797/',
        'http://user@127.0.0.1:8797/',
        'http://10.0.2.2:8797/',
      ]) {
        expect(guard.permits(Uri.parse(url), null, null), isFalse);
      }
      expect(guard.permits(origin, '127.0.0.1', 8797), isFalse);
    },
  );

  test(
    'actual QA socket allows fixture and denies a different loopback port',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final decoy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var decoyCalls = 0;
      server.listen((request) async {
        request.response.write('QA');
        await request.response.close();
      });
      decoy.listen((request) async {
        decoyCalls++;
        await request.response.close();
      });
      final guard = LocalQaHttpOverrides(
        Uri.parse('http://127.0.0.1:${server.port}'),
      );
      final client = guard.createHttpClient(null);
      try {
        final request = await client.getUrl(guard.origin);
        final response = await request.close();
        expect(response.statusCode, 200);
        await response.drain<void>();
        await expectLater(
          client.getUrl(Uri.parse('http://127.0.0.1:${decoy.port}')),
          throwsA(isA<SocketException>()),
        );
        expect(decoyCalls, 0);
      } finally {
        client.close(force: true);
        await server.close(force: true);
        await decoy.close(force: true);
      }
    },
  );
}
