import 'dart:js_interop';

@JS('leadCaptureInstallState')
external JSString _state(JSString slug);
@JS('leadCaptureInstallPrompt')
external JSPromise<JSString> _prompt(JSString slug);
@JS('navigator.onLine')
external JSBoolean? get _online;

String storeInstallState(String slug) {
  try {
    return _state(slug.toJS).toDart;
  } catch (_) {
    // A generic/static or older shell has no per-store manifest.
    return 'hidden';
  }
}

Future<String> promptStoreInstall(String slug) async {
  try {
    final result = await _prompt(slug.toJS).toDart;
    return result.toDart;
  } catch (_) {
    return 'unavailable';
  }
}

bool get webOnline {
  try {
    return _online?.toDart ?? true;
  } catch (_) {
    return true;
  }
}

@JS('leadCaptureAppInstallState')
external JSString _appState();
@JS('leadCaptureAppInstallPrompt')
external JSPromise<JSString> _appPrompt();
String appInstallState() {
  try {
    return _appState().toDart;
  } catch (_) {
    return 'hidden';
  }
}

Future<String> promptAppInstall() async {
  try {
    return (await _appPrompt().toDart).toDart;
  } catch (_) {
    return 'unavailable';
  }
}
