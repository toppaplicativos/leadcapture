# Central do Afiliado — Conta, Conexões, Mensagens e Alertas Flutter

Auditoria do React no commit `911bf9f4b1134c3219cebd94cee640d0db1834d1`.

| Tela React / componente | Flutter |
| --- | --- |
| AffiliateProfilePanel | Identidade e contatos, campos editáveis em prévia privada, imagem carregada somente no aparelho, validação local de formato de senha, sem alterar conta |
| AffiliateConnections + AffiliateWhatsAppHeaderIcon | Número cadastrado mascarado, verificação local de formato, sessões exclusivas com status do último registro persistido, orientação de vinculação opcional |
| AffiliateMessages / MessagesPage inline | Lista das próprias sessões, filtro por sessão/não lidas/grupos, busca em registros carregados, histórico paginado, bolhas e estado de entrega registrado; compositor de prévia local |
| AffiliateAlertsPanel + NotificationCenter | Caixa de entrada, não lidos/críticos/ação/arquivados, aviso de cobertura parcial, leitura e arquivamento locais reversíveis, sem mudança no servidor |
| AffiliateNotificationPrefsPanel + PushNotificationSettings | Eventos por categoria, canal, som, período silencioso, aviso obrigatório, proposta privada versionada e recuperação por recibo |

## Segurança e integração

`createAffiliatePortalIdentityRouter(resolve, db?)` em
`src/routes/nativeAffiliateIdentity.ts`, montado em
`/api/affiliate-app/native-identity` sob autenticação do portal.
Seis GETs: `/profile`, `/connections`, `/conversations`,
`/conversations/:id`, `/alerts`, `/preferences`. Cada requisição compara
credencial ativa, ator afiliado, dono, marca ativa e cabeçalho; sem aceitar
escopo de um ID recebido do cliente. Cache-Control no-store; projeções
limitadas; sem DDL, sync de fundo ou alterações de estado.

O legado `/me` consulta o perfil completo, inclusive Pix;
`/distribution/status` dispara sincronização de fundo; `/instances` pode
executar inicialização e backfill; `/notifications` originalmente filtra
apenas por conta. A nova rota não chama esses endpoints. Conversas
exigem o vínculo exato da sessão (owner, brand, actor, owner_type), e
mensagens também correspondência de ID de conversa, instância e JID.
Não expõe JID, dados de pareamento, URLs de mídia, chave Pix, metadata
arbitrária ou links profundos não confiáveis. Alertas genéricos exigem
`app_target='affiliate'`, conta e marca; os de distribuição exigem também
o dono e ID de afiliado. Registros sem marca comprovada ficam excluídos.
Preferências legadas de eventos são da própria conta no contexto
affiliate (não por marca); a tela distingue leitura dessa configuração
de proposta privada especificamente da marca. Dados ausentes não são
apresentados como confirmados.

A proposta `identity_preferences` usa o serviço compartilhado do portal:
`events[{key,push,in_app,sound,quiet}]` e
`quiet_hours{enabled,start_minute,end_minute}`. Somente booleans, chaves
do catálogo e minutos válidos, sem PII. Gate global + marca, titular,
revisão, identificador estável de tentativa e recibo. A seleção de imagem
e formulário de conta ficam em memória; senha é validada apenas por
formato, não autenticada; rascunho de resposta fica em memória.

## Homologação e limites

O teste `node --test scripts/native-affiliate-identity.test.mjs`
executa consultas com PGlite isolado e registros fictícios, incluindo
credencial inativa, ator/dono/marca trocados, sessão de admin, JID
incompatível, alertas sem marca, isolamento de preferências e degradação
de fontes. Nenhum dado de produção. O teste Flutter
`test/affiliate_portal_identity_test.dart` usa backend de teste e gera
capturas do widget em 390×844, 820×1180 e 1440×900 com
`LC_ORG_CAPTURE_DIR`.

Não foi realizada mudança real de perfil/avatar/senha/número, conexão
ou desconexão de WhatsApp, leitura/arquivo persistidos no servidor,
envio de mensagem, sincronização ao vivo, teste de som, permissão push
ou registro de dispositivo. Permanecem gates para homologação do
dispositivo, transições funcionais de conta, consentimento e segurança
de envio/mídia, manutenção de sessões, persistência segura de leitura/
arquivo, e preferências operacionais/push. O app não solicita saldo,
credenciais do provedor ou publicação de produção.
