# LeadCapture — front door de recuperação PWA (candidato, não publicado)

O objetivo é servir o Flutter Web e encaminhar as rotas de primeiro acesso já testadas ao Supabase protegido, sem a VPS cancelada. Não altera a produção, não conecta conta, não transfere DNS e não registra serviço pago.

Vercel Hobby é exclusivamente pessoal/não comercial; não é a opção para liberar uma operação comercial. Cloudflare Workers Static Assets é um candidato: a [documentação](https://developers.cloudflare.com/workers/static-assets/) e [preços](https://developers.cloudflare.com/workers/platform/pricing/) indicam assets estáticos gratuitos e cota de Worker Free. Verificar termos/conta e cotas antes de contratar/deploy; nenhuma promessa de gratuidade ilimitada para API/Edge. Não habilitar plano pago ou criar conta sem decisão específica.

## Escopo
- `wrangler.recovery.jsonc`: sem workers.dev, sem preview público, sem rotas/DNS; `LC_RECOVERY_ENABLED=false`.
- O host aprovado serve apenas o shell de organização Flutter. `/api/*` (inclusive navegação) vai primeiro para o gateway; nunca responde HTML da SPA a uma API. Só a origem exata do projeto Supabase e os hosts autorizados podem receber chamadas. Supabase continua com Data API pública desativada; runtime do piloto ainda não foi ativado.
- Vitrine e catálogo público **não** são entregues pelo shell genérico neste corte; retornam 503 explícito. Preservar a implementação R21 existente de metadata, alias, manifest/identidade por loja e modo de instalação. Antes de expor clientes, recuperar fotos e testar o roteador público real. Layouts internos existentes não foram alterados.
- Boot, index, manifest e shell worker sem cache de edge. O worker offline do Flutter é o existente, não cacheia API/credenciais. Origem de API no build deve ser a origem HTTPS de homologação realmente autorizada, nunca a VPS antiga por engano; não reutilizar um build compilado para outra origem. Preview noindex.
- Tratar caminhos de mídia antiga, API direta, caminhos reservados e assets inexistentes com erros explícitos, sem proxy arbitrário ou fallback disfarçado.
- O Worker local e o gateway não são prova do Supabase hospedado ou de instalação física.

## Preparar build (somente quando origem de homologação estiver definida)
`flutter build web --release --no-web-resources-cdn --dart-define=LEADCAPTURE_API_ORIGIN=https://<host-de-homologacao>`
Depois, na raiz do repositório, com diretório staging novo e separado:
```
node scripts/stage-recovery-web-assets.mjs apps/leadcapture_flutter/build/web apps/leadcapture_flutter/build/recovery-web
node scripts/validate-recovery-web-assets.mjs apps/leadcapture_flutter/build/recovery-web
node --test scripts/test-cloudflare-recovery-worker.mjs scripts/test-recovery-web-assets.mjs
```
O staging não modifica o build original e retira apenas .last_build_id, símbolos de depuração CanvasKit e o worker legado gerado não usado pelo bootstrap (verifica registro do shell worker customizado e loader sem worker legado). Recusa symlinks, arquivos estranhos, colisões de API, mapas de fonte e nomes sensíveis. Inventário de arquivos não constitui auditoria integral de segredos; revisar conteúdo antes de distribuir. Um host novo de QA evita migração inadvertida de service worker instalado; antes de migração real, validar atualização e desregistro seguro do worker legado em dispositivos reais.

Verificação opcional local, com Wrangler 4.177.0 fixado, sem login/upload:
```
wrangler deploy --dry-run --config wrangler.recovery.jsonc --outdir <diretorio-temporario>
```
O CLI não está vinculado ao projeto e não pode publicar sem decisão e credenciais de hospedagem. O teste do runtime local Wrangler requer sistema que permita enumerar interfaces e iniciar workerd; este ambiente cloud negou a enumeração de rede. Os testes Node não são substituto por homologação HTTP real com workerd.

## Evidência desta rodada
- 13 testes Node aprovados: oito front door e cinco inventário/staging. Fixtures sintéticas, nenhuma chamada a serviço real.
- ZIP R47 previamente entregue, SHA-256 f3afe3d0045c65d79b54f343497628051685865e850d3f11681898db8b516a6b: somente candidato web extraído, original intacto. 46 arquivos originais; 40 entregáveis estáticos (30.617.161 bytes), maior 7.052.864 bytes, seis artefatos descartáveis retirados. Wrangler dry-run verificou configuração/bundle (12,18 KiB, 4,01 KiB gzip) usando esses assets; saiu explicitamente sem upload. R47 não é build publicado nem foi aberto com APIs reais, e precisa ser recompilado para a origem aprovada.

Próximos gates continuam backup do Supabase, criação/validação restrita do runtime e login/CRM, host comercial elegível e autorizado, build novo com origem exata, Chrome/Safari Android/iOS físicos, testes offline e isolamento. Semanticamente, uma tela que abre sem o backend não constitui app disponível para uso.
