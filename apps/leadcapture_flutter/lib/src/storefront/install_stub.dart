String storeInstallState(String slug) => 'hidden';
Future<String> promptStoreInstall(String slug) async => 'unavailable';
bool get webOnline => true;
String appInstallState() => 'hidden';
Future<String> promptAppInstall() async => 'unavailable';
String affiliateInstallState(String slug) => 'hidden';
Future<String> promptAffiliateInstall(String slug) async => 'unavailable';
