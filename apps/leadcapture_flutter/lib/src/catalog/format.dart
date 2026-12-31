import '../workspace/api.dart';

const labels = {
  'physical': 'Produto físico',
  'physical_product': 'Produto físico',
  'digital_product': 'Digital',
  'service': 'Serviço',
  'vehicle': 'Veículo',
  'real_estate': 'Imóvel',
  'subscription': 'Assinatura',
  'consortium': 'Consórcio',
  'food': 'Alimentação',
  'custom_quote': 'Orçamento',
  'appointment': 'Agendamento',
  'course': 'Curso',
  'event': 'Evento',
  'bundle': 'Kit / combo',
};
String statusLabel(dynamic x) => switch (str(x)) {
  'active' => 'Ativo',
  'draft' => 'Rascunho',
  _ => 'Inativo',
};
String money(dynamic x) {
  final n = int.tryParse(str(x));
  if (n == null || n.abs() > 9007199254740991) return '—';
  final whole = (n.abs() ~/ 100).toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => '.',
  );
  return '${n < 0 ? '-' : ''}R\$ $whole,${(n.abs() % 100).toString().padLeft(2, '0')}';
}

int? cents(String x) {
  final s = x.trim().replaceAll(',', '.');
  if (!RegExp(r'^\d{1,10}(\.\d{1,2})?$').hasMatch(s)) return null;
  final p = s.split('.');
  return int.parse(p[0]) * 100 +
      (p.length == 2 ? int.parse(p[1].padRight(2, '0')) : 0);
}

String displayCents(dynamic x) {
  final n = int.tryParse(str(x));
  return n == null ? '' : '${n ~/ 100},${(n % 100).toString().padLeft(2, '0')}';
}
