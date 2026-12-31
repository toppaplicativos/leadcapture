# Studio de Criativos — resultados privados e preparação Atlas
Rodada de homologação, não publicação.

## Experiência
O lote concluído ou parcialmente concluído pode abrir a coleção privada. A seleção apresenta a peça 1:1, 4:5, 9:16 ou 16:9, versão e opção com/sem texto publicitário. O celular usa seleção horizontal; tablet e desktop usam lista lateral e prévia, preservando a navegação do app. Só peças concluídas podem solicitar arquivo. A prévia tem recuperação explícita após falha. A versão sem texto sempre conserva uma pequena marca QA.

A arte é uma fixture geométrica local, **não gerada por Atlas** e não apropriada para publicação/vitrine/Instagram. Nenhum dado de cliente foi enviado a um provedor. A exportação Web/desktop usa o arquivo verificado (seletor de arquivo no desktop; download via XFile no navegador); exportação Android/iOS permanece pendente de implementação/homologação. Capturas em três dimensões foram obtidas pelo código Flutter, não editadas para simular funcionamento. Os receipts de UI nos testes são fictícios.

## Persistência e recuperação
- Migração opcional `native-creative-lab-results.sql`, necessária apenas no laboratório inscrito; RLS habilitada, privilégios públicos revogados. Nenhuma alteração em produção.
- `POST /api/ai/creatives/native/lab/result` recebe apenas ID de lote e ordinal, sob a mesma autorização de proprietário/marca/feature e flags existentes. O resultado requer recibo QA concluído. A primeira leitura materializa WebP de resolução controlada; gravação confinada ao mesmo bloqueio de marca e transação. Decodificação e SHA-256 de bytes são verificadas no cliente e na leitura persistida. A resposta nunca inclui URL de provedor, caminho de disco, credencial ou conteúdo de cliente.
- Limite de 256 KiB por arquivo, até 320 resultados e 24 MiB por marca, sem expurgo automático. O limite não devolve créditos, reenvia tarefa ou muda seu aceite. Falha de migração, integridade ou permissão é explícita. Resultado já persistido retorna os mesmos bytes e recibo, inclusive após perda de resposta e troca de processo.
- Exportação somente por ação explícita e sem envio para outra pessoa. O acervo QA é separado da biblioteca comercial. Armazenamento e backup real, retenção e privilégio de execução de produção precisam de homologação.

## Atlas global
Documentação oficial consultada em 31/12/2026:
- [Billing mechanics and cost estimation](https://www.atlascloud.ai/docs/billing/model-billing): `POST /api/v1/model/calculate` permite consultar preço sem criar tarefa; preço estimado e valor ausente não equivalem a orçamento confirmado.
- [Predictions](https://www.atlascloud.ai/docs/predictions): a API retorna ID; consulta por ID é independente de nova submissão. Estado concluído não garante entrega de bytes.

`AtlasCreativeProtocol` implementa cotação por parâmetros exatos (hash da requisição, microusd, sem modelo alternativo) e consulta de ID de previsão, com origem HTTPS fixa, limite de resposta, tempo máximo e redirecionamento desabilitado. Apenas credencial ativa global estritamente resolvida por `IntegrationService.getStrictGlobalAtlasCredential`, sem fallback de outra conta, sem chave de ambiente, sem aceitar plaintext ou cifra inválida. Nenhum segredo é lido na homologação real ou devolvido via rota. Protocolo testado com transporte injetado e dados falsos, sem chamada a Atlas.

O identificador exato provisionado e seus parâmetros ainda precisam da validação no catálogo Atlas (não substituir alias automaticamente). O método **não** tem submissão de geração, endpoint pago, consulta de URLs arbitrárias, ou integração com o ledger sintético. A resposta de previsão apenas distingue processamento, falha e entrega ainda a armazenar; o localizador é interno, não é URL pública da aplicação. Para uso real, o executor deverá confirmar preço de cada formato, custo máximo de composição textual, reservar orçamento transacional por marca e mês, persistir tentativa antes da I/O e ID aceito antes da consulta, não repetir aceite ambíguo, resolver e validar a mídia em armazenamento privado com allowlist/anti-SSRF, verificar backup e homologar recebimento/retirada do arquivo. Não há chamada de cobrança autorizada nesta rodada.

## Verificação
- Testes Node/PGlite de reserva/recibo, recuperação dos oito WebP de quatro formatos, validação de dimensão/digest, isolamento, ausência de grants, falha/resultado parcial, corrupção e rota autenticada. PostgreSQL local com duas conexões e disputa de crédito e materialização concorrente.
- Testes do protocolo Atlas com respostas simuladas, credencial global cifrada e resolução fechada; preço incerto, mudança de parâmetros, ID divergente, saída ausente.
- Flutter: fluxo completo de recuperação e visualização em mobile/tablet/desktop, seleção com/sem texto, variante vertical, parser, e seleção assíncrona. Build web em origem QA, não publicação.
