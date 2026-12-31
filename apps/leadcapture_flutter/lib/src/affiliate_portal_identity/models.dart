typedef Obj = Map<String, dynamic>;
Obj obj(dynamic v) =>
    v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};
List<Obj> rows(dynamic v) => v is List
    ? v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
    : [];
String txt(dynamic v, [String fallback = '']) =>
    v is String && v.trim().isNotEmpty ? v : fallback;
bool yes(dynamic v) => v == true;
int num(dynamic v) => v is int ? v : 0;
String shortDate(dynamic v) {
  final d = DateTime.tryParse(txt(v));
  if (d == null) return 'Sem data';
  String pad(int n) => n.toString().padLeft(2, '0');
  final local = d.toLocal();
  return '${pad(local.day)}/${pad(local.month)} · ${pad(local.hour)}:${pad(local.minute)}';
}

String initials(String name) => name
    .trim()
    .split(RegExp(r'\s+'))
    .where((s) => s.isNotEmpty)
    .take(2)
    .map((e) => e[0].toUpperCase())
    .join();
bool phoneValid(String s) {
  final d = s.replaceAll(RegExp(r'\D'), '');
  return d.length >= 10 && d.length <= 15;
}

String passwordError(String current, String next, String confirmation) {
  if (current.isEmpty) return 'Informe a senha atual.';
  if (next.length < 8) return 'Use no mínimo 8 caracteres.';
  if (current == next) return 'Escolha uma senha diferente da atual.';
  if (next != confirmation) return 'As senhas não coincidem.';
  return '';
}
