# Portal de afiliados — Mercado, Aprendizado, Ranking / Premiações e adesão

## Auditoria do legado e paridade
| React original | Flutter | Contrato |
|---|---|---|
| AffiliateMarketplace | Mercado: busca de programas e ofertas, estados de participação, ficha de comissões e ofertas, atalho de etapas, proposta privada | GET growth-native/marketplace; growth_application |
| LearningPanel | Aprendizado: módulos publicados, obrigatórios, regra e termos da marca, detalhes, marcação de leitura privada | GET growth-native/learning; growth_learning |
| RankingAwardsHub | Ranking com mês/7 dias/30 dias/todo período, posição, indicadores, classificação; Premiações com metas e progresso, estados e regulamento | GET growth-native/ranking; GET growth-native/challenges |
| ChallengeDetail | Ficha de desafio, regulamento, elegibilidade e prazo, aceite/recusa privados | growth_challenge |
| ProgramOnboarding | Inscrição exata, termos e orientação, sequência de etapas, treinamento, revisão privada, recursos condicionados a registros oficiais | GET growth-native/onboarding/:id; growth_onboarding |
| FirstRunOnboarding | Guia opcional independente de inscrição, sem modificar participação ou assinar push automaticamente | Navegação nativa |

Os GETs legados de mercado sincronizam programa/configuração e podem escrever; o ranking grava snapshots e posição e a consulta de desafios pode avaliar ganhadores/notificar; aprendizado semeia módulos em certas situações. Deep links antigos podem iniciar candidatura automaticamente. A consulta de inscrição legada verifica usuário afiliado, mas não exige contexto de marca completo. Os novos GETs independentes são somente SELECT, com owner, brand, affiliate_user, credential e perfil verificados, respostas sem cache e erros explícitos. Inscrição, oferta e módulos de programa verificam relacionamentos canônicos. Scripts, iframes, HTML e URLs de mídia não são executados. Nenhum termo é aceito automaticamente.

Ranking usa registros do período, a fórmula canônica GMV + kg×8 + comissão×2 + vendas×50 + conversões×40 + oportunidades×15 + cliques×0,1; não representa saldo conciliado. O mês inicia em America/Fortaleza. Ranking não grava snapshots. Pares exibem nome de apresentação, pontuação e posição; o detalhe financeiro é exclusivo do próprio afiliado. As premiações exibem o progresso já persistido; progresso não registrado não é zero, e nenhuma vitória é inferida. Critérios adicionais desconhecidos não são interpretados como elegibilidade. Recursos de inscrição só são retornados quando existe registro de desbloqueio oficial, participação ativa/concluída e todas as etapas/treinos obrigatórios anteriores registrados concluídos. Uma proposta privada nunca altera esse estado.

## Limites e gates
Dados canônicos projetados; gravação somente pelo mecanismo central de rascunhos com opt-in e escopo, operação idempotente, revisão e recibo. Candidatura real, aceitação, conclusão/certificação, produção de código de afiliado, alteração de comissão, prêmio, avisos e saque não são executados neste piloto. Materiais externos não foram reproduzidos/baixados; conteúdo textual publicado é acessível e presença de mídia é sinalizada. Conferir integridade da mídia, fluxo real de aprovação, revisão/validade dos termos, cálculo oficial de rankings/premiações, sincronização de atualização, consentimento de push e operação real de afiliado no Supabase homologado antes de autorizar produção. O piloto não cria dados de exemplo em produção.

## Verificações locais
- 5 testes PGlite com schema e dados fictícios: escopo exato de marca/credencial/inscrição, oferta estrangeira, módulos e regiões, HTML inerte, códigos bloqueados, agregados do período e ausência de escrituras, desafio com progresso ausente/persistido.
- 4 testes Flutter: seis visões em 390×844, 820×1180 e 1440×1000 e proposta explícita com perda de resposta/recuperação idempotente. 18 capturas PNG de conteúdo Flutter, sem dados reais.
- Não executado contra produção. Capturas são fixtures, não homologação de conta ou publicação.
