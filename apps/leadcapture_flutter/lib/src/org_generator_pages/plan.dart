import '../workspace/api.dart';
import 'package:flutter/material.dart';

const studioForest = Color(0xff163b32),
    studioGold = Color(0xffc9a870),
    studioBg = Color(0xfff2f5f2);
const imageTemplates = {
  'launch': 'Lançamento',
  'discount': 'Oferta',
  'black-friday': 'Black Friday',
  'premium': 'Premium',
};
const videoTemplates = {
  'BrandPromo': 'Identidade da marca',
  'ProductShowcase': 'Vitrine de produtos',
  'StoryReel': 'Story / Reels',
  'CinematicReveal': 'Reveal cinematográfico',
  'KineticTypography': 'Tipografia cinética',
  'NeonGlow': 'Neon Glow',
};
const videoModes = {
  'text-to-video': 'Texto → vídeo',
  'image-to-video': 'Imagem → vídeo',
  'video-to-video': 'Vídeo → vídeo (pendente)',
};
const roles = {
  'product': 'Produto',
  'reference': 'Estilo',
  'background': 'Fundo',
  'logo': 'Logomarca',
};
const dimensions = {
  '1:1': '1080 × 1080',
  '9:16': '1080 × 1920',
  '4:5': '1080 × 1350',
  '16:9': '1920 × 1080',
};
const ratios = {'1:1': 1.0, '9:16': 9 / 16, '4:5': 4 / 5, '16:9': 16 / 9};
const transitions = {
  'cut': 'Corte',
  'fade': 'Dissolver',
  'slide': 'Deslizar',
  'scale': 'Zoom',
};
const fonts = {
  'inter': 'Inter',
  'serif': 'Serifada',
  'sans': 'Sans',
  'mono': 'Monoespaçada',
};
Color studioColor(dynamic v, Color fallback) {
  final value = v is String && RegExp(r'^#[a-fA-F0-9]{6}$').hasMatch(v)
      ? int.tryParse(v.substring(1), radix: 16)
      : null;
  return value == null ? fallback : Color(0xff000000 | value);
}

String safeColor(dynamic v, String fallback) =>
    v is String && RegExp(r'^#[a-fA-F0-9]{6}$').hasMatch(v) ? v : fallback;
JsonMap emptyPlan(String kind, JsonMap brand) {
  final common = <String, dynamic>{
    'title': kind == 'image' ? 'Nova campanha visual' : 'Novo storyboard',
    'prompt': '',
    'format': kind == 'image' ? '1:1' : '16:9',
    'primary': safeColor(brand['primary'], '#163b32'),
    'secondary': safeColor(brand['secondary'], '#c9a870'),
    'references': <JsonMap>[],
  };
  if (kind == 'image') {
    return {
      ...common,
      'objective': 'brand',
      'audience': '',
      'offer': '',
      'tone': 'premium',
      'style': 'luxury',
      'template': 'premium',
      'headline': 'Conheça nossa marca',
      'subheadline': '',
      'cta': 'Saiba mais',
      'rules': '',
      'font': 'inter',
      'text_color': '#ffffff',
      'cta_color': '#c9a870',
      'cta_text_color': '#163b32',
      'text_x': 8,
      'text_y': 65,
      'logo_x': 8,
      'logo_y': 8,
      'logo_size': 13,
      'logo_opacity': 95,
      'logo_variant': 'original',
      'with_text': true,
      'overlay': true,
      'variations': 2,
    };
  }
  return {
    ...common,
    'template': 'BrandPromo',
    'mode': 'text-to-video',
    'scenes': [
      {
        'title': 'Abertura',
        'caption': str(brand['name'], 'Sua marca'),
        'seconds': 4,
        'transition': 'fade',
      },
      {
        'title': 'Mensagem principal',
        'caption': '',
        'seconds': 7,
        'transition': 'slide',
      },
      {
        'title': 'Chamada para ação',
        'caption': 'Saiba mais',
        'seconds': 4,
        'transition': 'fade',
      },
    ],
  };
}

int planSeconds(JsonMap plan) => objects(
  plan['scenes'],
).fold(0, (n, s) => n + ((s['seconds'] as num?)?.toInt() ?? 0));
int sceneAt(JsonMap plan, double seconds) {
  var total = 0.0;
  final scenes = objects(plan['scenes']);
  for (var i = 0; i < scenes.length; i++) {
    total += (scenes[i]['seconds'] as num?)?.toDouble() ?? 0;
    if (seconds < total) return i;
  }
  return scenes.isEmpty ? 0 : scenes.length - 1;
}

double sceneStart(JsonMap plan, int index) => objects(plan['scenes'])
    .take(index)
    .fold(0.0, (n, s) => n + ((s['seconds'] as num?)?.toDouble() ?? 0));
String? validatePlan(JsonMap p, String kind) {
  if (str(p['title']).trim().isEmpty) return 'Dê um nome ao rascunho.';
  if (kind == 'video') {
    final scenes = objects(p['scenes']);
    if (scenes.isEmpty || scenes.any((s) => str(s['title']).trim().isEmpty)) {
      return 'Preencha o título de todas as cenas.';
    }
    if (planSeconds(p) > 120) return 'O storyboard deve ter até 120 segundos.';
  }
  return null;
}
