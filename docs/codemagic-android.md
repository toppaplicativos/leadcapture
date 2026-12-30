# LeadCapture: compilação Android no Codemagic

O `codemagic.yaml` fica na raiz do monorepo. As rotinas apontam para
`apps/leadcapture_flutter` e não habilitam webhooks, publicação ou cobrança.
Selecione a conta pessoal com saldo gratuito e faturamento desabilitado;
confirme o saldo no painel antes de iniciar. Em dezembro de 2026 são 250
minutos/mês no Mac mini M2, conforme [preços oficiais](https://codemagic.io/pricing/).
Não selecionar instâncias Linux/M4 ou plano pago sem autorização.

## Homologação R47
1. Após a rotação coordenada da antiga credencial de banco presente no
   histórico do repositório, conectar somente o repositório LeadCapture no
   Codemagic. Não enviar credenciais do Supabase nem configurar banco no CI.
2. Selecionar a branch `feat/flutter-entry-experience` e o workflow manual
   `leadcapture-android-local-qa`. Flutter 3.35.7, Java 17, Android 36 e NDK 27
   preservam a configuração da R47; o SHA-256 da distribuição Gradle
   8.12-all está fixado em gradle-wrapper.properties.
3. O APK ARM64 debug usa o perfil explicitamente local e ID separado, sem
   assinatura da loja. O CI verifica a assinatura debug, ID e alinhamento
   e gera comprovantes SHA-256 e commit. Se algum passo falhar, não divulgar
   APK como homologado. Instalação e jornada física ainda são independentes:
   ver [QA integrado](native-integrated-qa.md#android-local).

## Candidato de distribuição (não publicar)
A rotina `leadcapture-android-signed-release` fica bloqueada até homologação,
confirmação do backend e identificação do aplicativo existente no Play Console.
Configurar a identidade Android `leadcapture_upload` apenas com a chave de upload
confirmada do proprietário, preservando backup fora do Codemagic. Nunca criar
uma nova chave para um aplicativo existente sem verificar a chave registrada.

O grupo privado `leadcapture_release_approved` requer:
- `LC_STORE_RELEASE=YES` (somente depois da aprovação de release).
- `LC_ANDROID_APPLICATION_ID`: ID permanente verificado no Play Console.
- `LC_RELEASE_BUILD_NAME`, `LC_RELEASE_BUILD_NUMBER`: versão e código aprovados.
- `LC_UPLOAD_CERT_SHA256`: impressão digital SHA-256 da chave de upload,
  verificada independentemente; sem a chave privada.

O Codemagic fornece `CM_KEYSTORE_PATH`, `CM_KEYSTORE_PASSWORD`, `CM_KEY_ALIAS`
e `CM_KEY_PASSWORD` temporariamente ao build. A rotina converte os nomes para
as variáveis esperadas pelo Gradle, sem imprimir ou escrever senhas no
repositório. Não configurar chave de serviço/publicação da Play Store.
O APK e AAB devem usar a mesma identidade e versão. As verificações estáticas
de assinatura e alinhamento precedem a coleta dos artefatos. Validação final do
AAB com bundletool, instalação física, backend e Play Console continuam exigidas.
A configuração inicial não é evidência de que os builds concluíram: é preciso
observar o primeiro build real e os artefatos.
