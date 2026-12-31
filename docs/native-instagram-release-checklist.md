# Instagram Studio — revisão de paridade e homologação

Esta revisão saiu das funções React/Express existentes, redesenhadas no Flutter e verificadas em 390×844, 820×1180 e 1440×900. O usuário aprovou as quatro abas no rodapé fixo somente em telefone; tablet e PC preservam topo e PC preserva lateral interna. Nenhuma captura de React legado foi renderizada nesta sequência; a comparação visual antes/depois é entre versões Flutter, e a paridade com React foi auditada no código fonte.

| Área | Entrega em QA | O que falta para uso comercial real |
|---|---|---|
| Visão / conexão | Perfil registrado, links para ferramentas, navegação mobile; conexão nativa pela autorização no navegador, ticket único de 2 min em fragmento sem bearer e cookie SameSite Lax do navegador | Provar App ID, redirect HTTPS, permissões Meta e conexão real da conta exata, política de troca/desconexão, invalidar sessões e tokens antigos e verificar outros escritores legados |
| Compositor / mídia | 5 formatos, imagem privada existente, carrossel ordenável e prévia, templates padrão/custom por marca, detalhes, rascunho persistente | Upload real e leitura privada, vídeo >6 MB (TUS), capa, tags com coordenadas, ID Graph de local/colaboração, geração de criativos e limites reais |
| Vídeo | MP4/H.264/AAC opcional, SHA/tamanho, validação ffprobe e poster, signed storage adapter e player, clipe real em QA | Bucket e token de Storage dedicados, rotação, limpeza, sandbox de mídia, player físico/browser, maior limite conforme plano |
| Calendário / fila | Semana e mês, proposta Fortaleza, fila privada independente, testes de aprovação sintética, aceite com recibo recuperado, incerteza sem repetição e stale revision | Worker autorizado e durável com clock real, criação de containers e resolução de media_publish sem repetição, ID da publicação, webhook persistido antes do ACK; nenhum job QA se torna scheduled automaticamente |
| Performance | Períodos 7/30/90, dados históricos e ranking local, valores ausentes como ausentes | Coleta e validação da API Graph, frequência e evidência do provedor, diferencial entre alcance único e dados acumulados |
| Inbox | Registro por conexão exata, busca/conversa, rascunho da resposta, isolamento e recuperação, correções de assinatura e compartilhamento | Homologar histórico legado e entrada durável, Graph sync recente, anexos e mídia, botões interativos, janela real por entrada, consentimento, entrega e recibos sem duplicação |
| Automações | 7 regras do catálogo, estado legado distinto de proposta, editor, cenário sintético de consentimento/janela/limite | Vínculo do evento ao canal e destinatário, revisão aprovada, consentimento e quota reais, worker/recibo e regras de habilitação |
| Assistente IA | Persona, tom, diretrizes, FAQ, regras e limite, simulação determinística sem custos | Modelo/credencial/limite de orçamento e supervisão escolhidos, avaliação de respostas, geração real de criativos, revisão humana onde necessário |

## Portas de liberação

1. Backup criptografado e verificado do Supabase recuperado (259 tabelas), nova credencial de aplicação com escopo mínimo, revisão RLS, auditoria dos dados legados. Backup real ainda não verificado; não executar as migrations contra produção.
2. Publicar somente staging privado autenticado, separar API de homologação e mídia de produção, opções de piloto desligadas por padrão. Validar PWA com build e instalação, Android/iPhone em aparelho real; Codemagic apenas quando autorizado.
3. Conta Meta autorizada pelo próprio usuário, URL e App Secret corretos, assinatura estrita por conta e provedor, teste registrado de identidade/assinatura/consentimento. Não habilitar respostas automáticas, cobrança, publicação, IA nem mídia real sem autorização e validação da organização exata.
4. Migração real de filas/armazenamento, piloto controlado com aprovação do conteúdo e recibos. Nenhuma publicação externa aconteceu nesta sequência.
5. Testar a fonte React comparativa renderizada no mesmo fixture quando disponível, e revisar todas as funcionalidades acima com o usuário antes do merge.

## Evidência atual
32 testes Flutter do Instagram Studio (10 fluxos de três tamanhos, guarda de marca atrasada, validação de URL do OAuth), 13 Node/PGlite/Express/FFmpeg de composição/filas/storage/segurança, 10 testes independentes do OAuth durável (total 55 testes nesta suíte de homologação do Instagram), analisador Flutter sem issues. Dados fictícios e clipe sintético silencioso. Nada foi publicado em produção.
