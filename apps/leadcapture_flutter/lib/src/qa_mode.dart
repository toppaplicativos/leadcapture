import 'package:flutter/material.dart';
import 'qa_transport_stub.dart'
    if (dart.library.io) 'qa_transport_io.dart'
    as transport;

/// Explicit, local-only installable homologation profile. The ordinary app
/// is unchanged unless the compiler is deliberately given this define.
const localQa = bool.fromEnvironment('LEADCAPTURE_LOCAL_QA');
const qaOrigin = 'http://127.0.0.1:8797';

void configureLocalQa(String origin, String radarUrl, bool radarLogin) {
  if (!localQa) return;
  if (origin != qaOrigin || radarUrl.isNotEmpty || radarLogin) {
    throw StateError(
      'Homologação exige a API local isolada, sem piloto externo.',
    );
  }
  transport.restrictQaTransport(Uri.parse(qaOrigin));
}

bool permitsQaNavigation(BuildContext context) {
  if (!localQa) return true;
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
    const SnackBar(content: Text('Links externos desativados na homologação.')),
  );
  return false;
}

Widget qaFrame(BuildContext context, Widget? child) {
  if (!localQa) return child ?? const SizedBox.shrink();
  return Column(
    children: [
      Material(
        color: const Color(0xfff8e4b6),
        child: SafeArea(
          bottom: false,
          child: SizedBox(
            width: double.infinity,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 12),
              child: Text(
                'HOMOLOGAÇÃO LOCAL • use apenas dados fictícios',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: const Color(0xff684716),
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ),
      ),
      Expanded(child: child ?? const SizedBox.shrink()),
    ],
  );
}
