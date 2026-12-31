# LeadCapture Organização — Experiência da loja (Flutter)

Complementa `/loja` em `/loja/experiencia`, sem substituir identidade,
pagamentos, entrega, cupons, configuração do checkout ou publicação.
O aplicativo usa uma prévia ilustrativa, não uma renderização do catálogo
real. Os três layouts separam tarefas: navegação inferior no celular,
edição e prévia conforme o espaço no tablet/desktop, menu lateral existente.

## Correspondência auditada

| React legado | Flutter |
| --- | --- |
| StoreStudioPage / StoreConversionSection | Conversão: barra de aviso, confiança, badges, CTA, carrinho, urgência e contador. |
| WhatsAppButtonStyleSection / store-marketing | Contato: posição, âmbito, dimensões, forma, cores, conteúdo, rótulo e efeitos, mensagem inicial. |
| useStoreStudio / store-design / storefrontPageMeta | Links: título/descrição/imagem proposta, categorias, seletor de modelo, preferência de indexação. |
| store-pwa-install | App: preferências do convite e seus textos/benefícios. |
| StoreClientTypesSection | Clientes: consulta de tipos do tenant e propostas privadas de criação, edição ou retirada. |

A implementação respeita a resolução de contato legado quando
`marketing.whatsapp` ainda não existe. Os tipos integrais da conta
(`brand_id IS NULL`) não são reatribuídos à marca em uso. Não há inferência
de classificação de clientes, execução de mensagens, publicação de produtos,
instalação de PWA, indexação ou conexão com provedor.

## Contrato

Integração: export default de `src/routes/nativeOrgStoreExperience.ts`,
montado em `/api/org-store-experience-native`.

- GET `/stores` e `/stores/:id`: acesso autenticado, plano catálogo, marca
  ativa, permissões e titular exato; retorna apenas projeção permitida.
- POST `/stores/:id/draft`: marca habilitada + flag global
  `NATIVE_ORG_STORE_EXPERIENCE_ENABLED=true`. Proposta privada com revisão,
  hash da origem, identificador de tentativa e recibo idempotente.
- POST `/stores/:id/apply`: gate **separado** e desligado por padrão
  `NATIVE_ORG_STORE_EXPERIENCE_APPLY_ENABLED=true`, `apply_enabled` da
  marca, confirmação explícita, revisão e hash da origem. Transação
  compara origem atual e preserva dados desconhecidos; revisão e recibo
  permitem retomar resposta perdida.
- Aplique `docs/migrations/native-org-store-experience.sql` somente
  após homologação, em instância isolada. Nenhuma mudança no banco de
  produção ocorreu.

Revisão de alterações: apenas os campos cosméticos e de conversão
explicitamente suportados são mesclados; chaves desconhecidas permanecem,
incluindo valores de gateway/checkout. Slug, publicação, estoque,
pagamento, frete, cupons e credenciais nunca são alterados. As alterações
de itens da faixa de confiança, imagem do cartão de compartilhamento,
modelo de layout e classificação de clientes ficam privadas, assim como
uma alteração apenas visual de WhatsApp quando não existe a configuração
canônica (evita suprimir o contato legado).

## Homologação

`node --test scripts/native-org-store-experience.test.mjs` usa PostgreSQL
em memória via PGlite, incluindo migração, escopo, bloqueios, recibos,
preservação de chaves desconhecidas, conflito de revisão e aplicação
autorizada de alterações cosméticas na fixture. Não há chamada externa.

`flutter test --no-pub test/org_store_experience_test.dart` usa backend
fictício claramente identificado, e permite capturas reais dos widgets
nas resoluções 390×844, 820×1180, 1440×900 com `LC_ORG_CAPTURE_DIR`.
Nenhuma imagem de referência afirma que a vitrine publicada mudou.
Ainda requer prova de autorização no ambiente real, validação do catálogo,
imagens/publicação de modelos, classificação sem romper referências
permanentes, SEO e PWA instalável em dispositivo, antes de ativação.
