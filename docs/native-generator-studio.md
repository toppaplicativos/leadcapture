# Migração Flutter — Video Studio e estúdio avançado de imagens

Auditoria do legado no commit `ecdc203c8b7b11686b9a30dfb5b6fd12884979ef`, páginas `frontend/src/pages/VideoStudioPage.tsx` e `BrandImageGeneratorPage.tsx`.

## Video Studio (/video-studio)

| Recurso legado | Entrega Flutter |
| --- | --- |
| BrandPromo, ProductShowcase, StoryReel, CinematicReveal, KineticTypography, NeonGlow | Seis opções de intenção visual e narrativa; formatos 1:1, 4:5, 9:16, 16:9. |
| Chat IA compose/refine via /api/video-studio/compose | Briefing manual editável; não chama LLM nem representa composição IA. |
| Remotion player e gerenciador de componentes/timeline | Storyboard visual Flutter, cenas editáveis com título/caption, ordem, duração e transição planejada; reprodução manual e busca temporal, até 120s. Não replica motor Remotion/fidelidade dos templates. |
| Atlas modelos e referências, text/image/video-to-video | Metadados do Atlas Global e algoritmo de vídeo efetivamente cadastrado (sem live API). Referência de imagem privada validada por bytes e digest. Modalidade prevista e claramente não executável; ingestão privada de vídeo ainda pendente. |
| Render e download MP4 | Plano JSON exportável no Web/desktop, sem mídia e sem IDs privados de referência. Render real, áudio, export MP4 e integração com executor seguro ainda pendentes. |
| Estado React em memória / jobs per-process | Rascunhos privados persistentes por proprietário/marca/ferramenta, revisões concorrentes e recibo idempotente; retomada de confirmação incerta com marcador local seguro. |

## Estúdio avançado (/criativos/avancado)

| Recurso legado | Entrega Flutter |
| --- | --- |
| Fontes produto, referência e fundo | Biblioteca privada/capas de produtos ativos autorizados, seleção por papel, inclusive logomarca; até 5 por plano. Verifica SHA-256 dos bytes e recusa fontes arquivadas/alteradas. Upload utiliza a Galeria existente, sem endpoint de upload público legado. |
| Direção, copy, formatos, variações | Objetivo, público, oferta explícita, tom, estilo, template, prompt, headline/subtítulo/CTA, tipografia, cores, formatos e variações previstos em rascunho. |
| Brand kit e posição/opacidade | Paleta da marca como sugestão; cores, regras, posição de texto e logo, tamanho, opacidade e variante da logo editáveis na composição privada. Salvar não modifica identidade global. |
| Canvas/Download | Prévia manual Flutter com fontes privadas, camadas de texto e CTA e aviso visual fixo. Exportação PNG dessa prévia manual preparada apenas Web/desktop; não é imagem de IA nem peça final homologada. |
| API /api/ai/creatives/studio/generate, upload e publicação | Sem chamadas legadas: preço e execução real não confirmados; não consome créditos, não publica, não envia plano a Atlas. Link ao Studio de Criativos já migrado, onde existe laboratório isolado. |

## Escopo, persistência e portões

- Novo `/api/generator-studio-native/{image|video}`, `POST /reference`, `POST /save` com auth existente, contexto de marca e cabeçalho exato, proprietário da organização (não afiliado/plataforma), módulo correspondente e marca ativa. Imagem exige entitlement creative_ai para mutações/referência. Sem endpoint de execução.
- `NATIVE_GENERATOR_STUDIO_ENABLED=true` mais inscrição por par exato em `native_generator_brands` (default false). Migração voluntária `docs/migrations/native-generator-studio.sql`, RLS habilitado e roles públicas revogadas. Não executar em produção até backup/homologação. Tabelas privadas nunca são consumidas por workers legados.
- Brand-row lock e revisão otimista. 50 rascunhos por marca/ferramenta, até 2000 recibos; rejeição explícita no limite, sem expurgo ou perda automática. Operação aleatória armazenada no marcador criptografado local antes de envio; resposta perdida repete exatamente o mesmo corpo e recebe o mesmo recibo. Lista recupera rascunhos persistidos em outro dispositivo autenticado.
- Metadados somente: prova de registro global ativo com key_encrypted não vazia, sem selecionar a chave; algoritmo exato habilitado e não coming-soon. Não prova saldo, modelo funcional, preço ou validade do token. Se global indisponível, não usa outra conta. Nenhum uso de provedor, gasto, publicação, migração ou dados reais ocorreu.
- Mantém menu desktop existente (ícones, expandido, agêntico); no mobile Prévia, Editar e Salvos, no tablet/desktop painel duplo quando há largura suficiente; esqueletos e falhas honestas. Exportação local de esboço apenas em Web/desktop; homologação física e efetiva download/arquivo do sistema ainda necessárias.
- Testes PGlite usam fonte WebP sintética real local, validação de bytes, isolamento e reexecução; testes Flutter de telas 390×844, 820×1180, 1440×900 e retomada de resposta perdida usam fixtures identificadas QA, sem Atlas. Capturas por código no teste, não screenshots de produção.
