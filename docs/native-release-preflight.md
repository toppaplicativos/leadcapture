# Pré-voo: PWA, Android, iOS e desktop — R31 (29/12/2026)

## O que foi implementado e comprovado

- PWA principal agora tem instalação explícita no login/entrada, separada da
  instalação de cada vitrine. O botão utiliza o manifest da superfície atual;
  prompt apenas após gesto, instruções para Safari/menus quando indisponível,
  sem tentativa automática. A tela estática inicial usa a marca e skeleton,
  removido no primeiro frame Flutter; o servidor de vitrines substitui o bloco
  pela identidade específica. Cache versionado apenas de shell; APIs, bearer,
  checkout e mídia privada nunca entram no cache.
- Chromium local em 390×844, 820×1180 e 1440×900: manifest LeadCapture correto,
  zero erros de instalabilidade do navegador, inicialização e remoção do shell,
  cache 15–17 recursos estáticos, recarga offline direta /login. O cenário de
  gesto de instalação foi testado com evento sintético, **não** instalação OS.
- Build web release sem CDN de recursos: auditoria de manifest, ícones, shell
  e marcadores conhecidos de fixture; 46 arquivos, ~35,9 MB brutos no
  diretório (inclui variantes do CanvasKit). JS ~5,09 MB bruto / ~1,29 MB
  Brotli estimado, CanvasKit Chromium ~5,68 MB bruto / ~1,90 MB Brotli.
  Medir compressão HTTP real em staging, cache e primeiro frame em rede
  móvel. A compilação JS é válida; o dry-run Wasm sinaliza dependências
  de storage e JS interop incompatíveis com build Wasm puro.
- Android: release não usa mais debug signing; ID permanente, keystore de
  upload e canal precisam ser explícitos. Debug tem ID separado, cleartext
  permitido apenas no manifesto Debug para QA local, release bloqueia
  cleartext e excludes dados de backup/transporte. SDK/target ≥36,
  AGP 8.9.1. Splash usa a marca existente, incluindo API 31+.
- iOS: Release requer ID de App Store Connect, team, assinatura,
  iPhoneOS SDK 26+/Xcode 26+, API de produção, sem defines de piloto.
  Configuração local ignorada com exemplo, sem segredos; splash usa
  exatamente o símbolo da marca, dimensões de assets verificadas.
- macOS: sandbox com acesso de rede cliente e leitura/gravação apenas
  de arquivos escolhidos pelo usuário; capability Keychain conforme
  plugin. Nenhum acesso amplo de disco ou servidor em Release.
- Testes de configuração/guardas, incluindo shell de iOS executado com
  variáveis fictícias no Linux, e verificador estático ELF/APK de 16 KiB
  com fixtures. Não confundir essas verificações com compilação nativa.

## Comandos de verificação

No repositório: `node --test scripts/native-release-preflight.test.mjs`,
`python scripts/test-native-package-alignment.py`.
Para o build web local: `flutter build web --release --no-web-resources-cdn`
no projeto Flutter, seguido de
`node scripts/audit-flutter-web-build.mjs apps/leadcapture_flutter/build/web`
na raiz. A auditoria é local; não faz deploy.

### Android (em máquina com SDK autorizado)

Verificar primeiro a propriedade do ID no Play Console; não criar ou
reservar um package ID por suposição. Fornecer por canal seguro as variáveis
LC_ANDROID_APPLICATION_ID, LC_ANDROID_KEYSTORE (arquivo absoluto de upload),
LC_ANDROID_STORE_PASSWORD, LC_ANDROID_KEY_ALIAS, LC_ANDROID_KEY_PASSWORD,
LC_STORE_RELEASE=YES apenas durante a construção de release aprovada.
Alternativamente usar propriedades Gradle privadas correspondentes.
Nunca comitar arquivos de chave. Debug funciona sem as credenciais.
Instalar SDK 36 e ferramentas aprovadas em ambiente autorizado, construir
debug para aparelhos, depois AAB assinado; validar a assinatura do
bundle (`jarsigner -verify` e fingerprint real no Play Console),
`bundletool dump config --bundle=...` (PAGE_ALIGNMENT_16K),
`bundletool build-apks`, `zipalign -c -P 16 -v 4` / apksigner nos APKs
produzidos, e `python scripts/check-android-native-alignment.py nome.aab`.
Testar instalação, recompilação e uso em emulador/dispositivo 16 KiB,
arm64 e x86_64 conforme disponibilizados. O verificador local não substitui
bundletool, assinatura ou runtime.

### iOS (Mac autorizado)

Copiar exemplo para `ios/Flutter/LeadCaptureRelease.local.xcconfig`, preencher
LC_IOS_BUNDLE_ID e LC_IOS_TEAM_ID verificados; habilitar LC_STORE_RELEASE=YES
apenas para release autorizado, com identidade/certificado/provisionamento
corretos. Usar Xcode 26/SDK 26+ de origem oficial, verificar CocoaPods e
PrivacyInfo.xcprivacy de todos os SDKs/plugins. Testar iPhone/iPad,
Keychain, câmera, seletor de arquivos, links, retorno do background,
instalação, notificações quando implementadas, política de privacidade,
sandbox e estabilidade. Exportar archive/IPA após assinatura real.

### Pendências reais

Ambiente atual Linux cloud: Flutter 3.35.7 e Dart 3.9.2, Chromium local usado
via automação; Flutter doctor confirmou **ausência do Android SDK** e
não há Xcode/SDK iOS nem toolchain desktop completa. Nenhum APK/AAB/IPA
assinável ou app nativo instalado; IDs/contas e fingerprints precisam ser
confirmados. O SDK Flutter local foi preparado para QA, em canal não
identificado pelo doctor; para release pin de distribuição oficial
reprodutível. Nenhum merge, deploy, DNS, chamada de provider, cobrança ou
submissão a loja.

Antes da loja: homologar backend e migrações de forma isolada, login e
todas as telas em aparelhos, PWA de cada loja, captação sem VPS real,
pagamentos de teste, WhatsApp e notificações com consentimento, rollout
de flags e reversão; implementar processamento integral e verificação
de exclusão de conta (R30 só intake), política/declarações de dados,
revisar regras de cobrança/assinatura/créditos das lojas, classificação
etária, conteúdo, demo de revisão e fluxos ainda no legado. Não marcar
pronto para publicação antes disso.

Referências oficiais consultadas:
[Google Play target API](https://support.google.com/googleplay/android-developer/answer/11926878?hl=en-GB_ALL),
[Android AGP e APIs](https://developer.android.com/build/releases/about-agp),
[compatibilidade de 16 KiB](https://developer.android.com/guide/practices/page-sizes),
[backup Android](https://developer.android.com/identity/data/autobackup),
[Apple SDK e Xcode mínimos](https://developer.apple.com/support/upcoming-requirements/requirement-20260428a/).
