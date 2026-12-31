# Radar: trava preventiva de licença e orçamento (29/12/2026)

Revisão final do piloto revelou uma incompatibilidade relevante para a
captação comercial. O adaptador anterior usa Google Places Text Search
diretamente ou uma API Rapid com resposta e campos do Google; o CRM grava
nome/endereço/telefone/coordenadas/avaliação e o Flutter exibe em OpenFreeMap.
As condições padrão do Google restringem guardar/copiar dados de negócios
de forma persistente e combinar o conteúdo Places com mapa não Google.
A exceção do ID do lugar não abrange o restante do registro. Não foi
confirmada licença independente do provedor Rapid para armazenamento,
exportação comercial e uso em mapa de terceiros. Não assumir que um
intermediário remove os termos da origem.

Preço global publicado em 29/12/2026: Text Search Enterprise, acionado pelo
campo rating da máscara anterior, tinha franquia mensal de 1.000 eventos,
depois US$35 por 1.000 no primeiro nível pago. O contador por marca anterior
não é limite compartilhado da conta do provedor. Um alerta de orçamento
não interrompe cobranças sozinho.

**Decisão no código:** captura começa desativada por padrão em createHandler;
a entrada Edge gerenciada fixa captureEnabled=false e não inicializa nem
invoca adaptador de provedor. Bloqueia pesquisa, emissão de tickets/captura,
novo agendamento e worker antes de IO/escrita/reserva. Login restrito, leitura,
recuperação de recibos e cancelamento de tarefas continuam disponíveis para
QA isolado. Os testes sintéticos habilitam a captação explicitamente,
preservando a prova do fluxo com dados fictícios. Não existe flag de ambiente
para sobrepor essa trava. Nenhum deploy houve.

## Próximo passo técnico
- Selecionar fonte que permita expressamente armazenamento de nomes, endereço,
  telefone e coordenadas, exportação CRM e uso no mapa escolhido; revisar
  também atribuição/dados de origem e privacidade.
- Geoapify (já familiar em outro projeto) é uma **candidata**, porque oferece
  dados abertos com armazenamento/reutilização permitidos segundo seus
  termos e integração MapLibre. Documenta 3.000 créditos/dia no plano
  gratuito, sujeito a termos e limites. Não foi testada cobertura de
  telefone ou qualidade em Fortaleza. Antes de migrar, usar amostra
  pequena e autorizada de QA sem gravar CRM, sem contatar empresas e sem
  gerar custos; medir cobertura/duplicatas e verificar direitos e quotas.
- Implementar limite compartilhado e atômico de requisições/créditos no
  provedor/projeto inteiro (não só por marca), configurar limite externo
  de cobrança quando disponível e impedir chamadas simultâneas fora do
  envelope. Testar exaustão e recuperação sem retry oculto; só então abrir
  captação live em staging com o novo adaptador auditado.

Fontes oficiais:
[Google Places — políticas de uso e armazenamento](https://developers.google.com/maps/documentation/places/web-service/policies),
[Google Maps — termos específicos](https://cloud.google.com/maps-platform/terms/maps-service-terms),
[Google Places — faturamento](https://developers.google.com/maps/documentation/places/web-service/usage-and-billing),
[preços Google](https://developers.google.com/maps/billing-and-pricing/pricing),
[Geoapify — armazenamento e busca](https://www.geoapify.com/solutions/location-intelligence-for-place-search/),
[termos Geoapify](https://www.geoapify.com/terms-and-conditions/),
[créditos e Places API](https://apidocs.geoapify.com/docs/places/).
