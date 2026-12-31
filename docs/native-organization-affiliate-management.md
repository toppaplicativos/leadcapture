# Gestão de afiliados da organização — migração Flutter

**Escopo:** organização/administrador, complemento à central `/afiliados`.
Não é a migração do aplicativo dos afiliados. Rota Flutter `/afiliados/gestao`;
API `/api/affiliate-management-native`. Fonte auditada: árvore
`205b12ccbf239a1b86aad4dc729225e315237922`, commit
`ecdc203c8b7b11686b9a30dfb5b6fd12884979ef`.

## Correspondência de ferramentas

| React / contrato anterior | Flutter / cobertura entregue |
|---|---|
| Programas, ofertas, requisitos e treinamento inicial | Catálogo real escopado e propostas privadas de comissão, termos, requisitos, etapas e treinamento. |
| AffiliateProductsSection | Produtos e estado do guia existente por marca; configuração privada de oferta/guia, sem executar geração de IA. |
| AffiliateMaterials | Materiais existentes, status de publicação, rascunho privado de título/cópia/formato/referência e edição canônica limitada descrita abaixo. |
| AffiliateLearning | Cursos e conteúdo existentes, preparação de treinamento e roteiro privado. |
| AffiliateMessageTemplates | Modelos C1–C8 e texto/variáveis, sem envio de mensagens. |
| AffiliateDistribution | Resumo da fila por estado sem exportar contatos; proposta privada de limites e regras. |
| AffiliateTrackingDomains | Domínio e regras de rastreamento existentes, propostas de domínio/caminhos; nenhuma alteração DNS. |
| AffiliateRankingAwards | Regras e contagens agregadas, proposta de desafio/premiação, sem prêmios nem pagamentos. |
| AffiliatePushCenter | Eventos/tipos de campanha, estado da configuração, rascunhos de mensagem/evento e segmentação, sem disparo. |

São 13 tipos de ferramenta. Cada seção tem metadados atuais (quando fonte disponível),
lista de rascunhos por marca, formulário por tipo, revisão, prévia e recibo da operação.
Não há lista fictícia em execução real: fixtures são exclusivamente de testes.
A ausência/incompatibilidade de uma tabela é indicada, não interpretada como zero.
As rotas não retornam dados de clientes, contatos da distribuição nem identidades
de afiliados para os resumos de ranking.

## Segurança e persistência

A API verifica usuário/organização/marca; afiliados não têm esta autorização
administrativa. A gravação de rascunhos exige, cumulativamente, a flag
`NATIVE_AFFILIATE_MANAGEMENT_ENABLED=true` e adesão explícita da marca à tabela
de piloto criada na migração SQL. Campos desconhecidos e fora do esquema são
recusados. Referências e revisão de origem são conferidas no servidor; revisões de
rascunhos têm controle otimista. Recibos imutáveis e identificadores de operação
evitam duplicação. O marcador seguro do cliente não guarda textos do rascunho:
após perda de ACK/reinício, recupera o recibo ou encerra a operação ainda não
confirmada por tombstone, sem repetir cegamente.

### Edição canônica limitada e reversível

Por padrão não habilitada. Exige adicionalmente
`NATIVE_AFFILIATE_MANAGEMENT_CANONICAL_ENABLED=true`, rascunho existente,
revisão exata, confirmação explícita e operação idempotente:

* Programa já existente, não padrão, em rascunho, oculto do marketplace, com
  inscrições/aprovação automática desabilitadas e sem aplicações, vínculos,
  matrículas ou convites. Somente nome e descrição; o código legado de sincronização
  de programas não é executado. 
* Material já existente, inativo e não publicado: somente título e texto;
  não ativa, publica, envia, anexa mídia ou muda visibilidade.
* Se fonte, relacionamentos obrigatórios ou garantias não estiverem disponíveis,
  houver trigger ativa não interna, estado tiver mudado ou a revisão estiver
  desatualizada, a alteração é recusada. O rascunho privado permanece independente.

O serviço antigo de listagem de programas pode executar sincronização e criação
automática de programa padrão; este módulo usa consultas de leitura direta
escopadas e não chama tais rotinas. A edição antiga de materiais nem sempre
filtra marca, razão pela qual a rota nova faz dupla validação owner/brand.

## O que não está autorizado/operacional nesta rodada

Rascunho privado não é publicação. Nenhum novo programa canônico é criado;
programas ativos, comissão/repasse/aprovação e vínculo de ofertas reais exigem
homologação das sincronizações e regras em produção. Não se executaram
convites, inscrições reais, aprovação de afiliados, distribuição de leads,
premiação financeira, PIX, disparos push/WhatsApp, alteração de provedor,
DNS, geração de conteúdo/guia por IA ou publicação de cursos, materiais e
campanhas. Referências de mídia são notas privadas, não upload/galeria efetiva.
Não houve leitura de registros reais, migração em produção, deploy ou mudança
de credenciais. A disponibilidade de tabelas, flags e políticas reais deve ser
validada no ambiente de homologação antes de habilitação.

## Verificação

- 6 testes backend PGlite/Express (isolamento, 13 descritores, leitura real
  sintética, revisão/recibo, edição canônica limitada, bloqueio de fonte ativa/
  vínculo, retirement de operação e permissões).
- 6 testes Flutter (13 ferramentas em 390/820/1440 px, recuperação sem duplicação,
  confirmação de edição canônica, recuperação pós-reinício, escopo HTTP).
- 42 capturas sintéticas (13 telas em três dimensões + editor de programa em três).
  Podem ser reproduzidas com `LC_AFFILIATE_ADMIN_CAPTURE_DIR` e
  `LC_MATERIAL_ICONS` apontando para o artefato MaterialIcons-Regular.otf do SDK.
