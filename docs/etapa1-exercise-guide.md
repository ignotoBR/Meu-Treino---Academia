# Etapa 1 — candidato de proteção do guia de exercícios
Base 1.10.4, branch dev/treinelo-auditoria. **Não implantado.** Nenhuma alteração na função, banco ou PWA de produção.

## Comportamento
- Mesmo endpoint exercise-guide, entrada { exerciseName }, saída de sucesso { muscles, setup, steps, breathing, mistakes }. Sem alteração do frontend, da função generate-workout ou de seus créditos. Guias locais existentes continuam funcionando.
- Auth verificada pelo serviço de autenticação (GET /auth/v1/user, equivalente a auth.getUser). RPC somente service_role; plano lido de user_subscriptions, inclusive expiração, sem confiar no cliente. CORS mantém suporte a web/Capacitor. Nenhum secret de Supabase ou usuário é enviado à Groq.
- Cache de guias genéricos por hash do nome normalizado e versão de formato, TTL 30 dias. Cache válido não usa cota de IA; chave Groq ausente não impede leitura de cache. Nenhum nome de exercício bruto ou conteúdo de treino é gravado nos registros de tentativas. O nome fornecido é enviado à Groq como dado, com validação de tamanho e rejeição de padrões óbvios de dados pessoais. Não é garantia de anonimização: usuários não devem inserir dados pessoais em nomes de exercício.
- Reserva atômica por advisory lock, com 1 geração por conta e por chave de cache, até 2 globais simultâneas. Lease de 60s; toda reserva conta mesmo em falha/timeout/aborto, sem reembolso à cota de guia (não desconta crédito de fichas). Sem retry/fallback automático. IDs de reserva impedem finalização duplicada e cache de reserva vencida.
- Limites iniciais internos (configuração proposta, janelas móveis): FREE 5, PRO 10, PERSONAL 20 tentativas novas por 24h por conta; intervalo de 15s por conta; 3 tentativas por 60s e 30 por 24h para a função globalmente. Cada chamada tem 900 tokens de conclusão no máximo e timeout de 25s. 429 do provedor propaga mensagem genérica, respeita Retry-After, ativa pausa global; respostas inválidas não entram no cache. Em falha de Auth/RPC, não chama a IA. Erros internos não são retornados ao cliente.
- Dois objetos de dados em schema privado com RLS ativa, nenhuma policy direta e grants exclusivos do service_role; novas RPCs SECURITY INVOKER com search_path vazio. Limpeza oportunista de tentativas antigas e cache expirado. ID de conta é removido do registro quando a conta é excluída, preservando a contagem global até expirar (24h).

## Por que os limites
O quadro público da Groq para o modelo atual no plano gratuito indica 10 RPM, 100 RPD e 8K TPM na data da consulta. Os limites reais variam por organização. Mantemos o modelo e reservamos margem para generate-workout; **não é um teto financeiro nem um limite conjunto das duas Edge Functions**. O consumo agregado pode ainda alcançar o limite da Groq; o 429 e a pausa mitigam novas tentativas. A quota gratuita do Supabase conta invocações mesmo quando rejeitadas; autenticação e cache local reduzem consultas úteis à IA, mas um abuso direto ainda pode consumir invocações. Monitorar limites na conta e dimensionar antes da comercialização. Não contratar serviços.
Fontes: https://console.groq.com/docs/rate-limits ; https://supabase.com/docs/guides/platform/manage-your-usage/edge-function-invocations ; https://supabase.com/docs/guides/functions/auth-headers .

## Validação inicial (28/12/2026)
Comando: node --experimental-strip-types --test tests/exercise-guide.test.mjs

23/23 testes de Node com fetch mockado, sem rede, incluindo validação de entrada e stream, identidade, cache, negativas de quota, chamada única, 429, falhas, cancelamento, erros genéricos, tamanho e estrutura. Regressão da etapa 0: 18 positivos e 2 falhas conhecidas reproduzidas (SYN-002, TRN-002). Na validação inicial, o SQL não foi executado neste ambiente sem CLI, Docker, PostgreSQL ou Deno. Os resultados da validação local posterior estão registrados abaixo.

## Roteiro de validação (somente QA, sem deploy de produção)
1. Use banco Docker descartável e isolado com o schema 1.10.4; confirme a referência local e que não há conexão com produção. Não use dados reais em teste de carga nem a chave real Groq.
2. No computador com Supabase CLI, confirme supabase --version e supabase migration new --help. Gere a migration com supabase migration new exercise_guide_quota, copie o candidato de supabase/proposals/etapa1_exercise_guide.sql para o novo arquivo. Não foi criado arquivo de migration numerado automaticamente aqui porque não havia CLI e nenhuma migration foi aplicada. Aplique no banco **local** (por exemplo, psql local com --single-transaction -v ON_ERROR_STOP=1), nunca db push/link de produção.
3. Rode psql <conexão local> -v ON_ERROR_STOP=1 -v isolated=1 -f tests/exercise-guide-local.sql no banco descartável com as duas tabelas vazias. O script usa três contas sintéticas e desfaz os dados com ROLLBACK. Confira os grants, RLS e os advisors locais; para advisors do banco local, verificar supabase db advisors --help (não rodar contra produção). O teste checa limites e reservas sequenciais; para concorrência real, abrir duas conexões locais: reservar mesma chave com IDs diferentes em duas transações, manter a primeira brevemente aberta e confirmar que a segunda aguarda o lock e retorna GUIDE_BUSY após commit. Repetir com duas contas na mesma chave e com três reservas de chaves distintas. Fazer os ensaios em banco descartável e anotar resultados.
4. Servir a Edge Function em ambiente local (Deno/Supabase local; preservar verify_jwt=true e conferir configuração). Mockar Groq e executar smoke tests HTTP com JWTs sintéticos, papel service_role/RPCs, respostas 401/429, cache em dois clientes e timeout. Confirmar integração PostgREST de JSON e booleano (inclusive p_guide=null) e que nenhum serviço de produção foi acessado. Validar atual PWA e versão móvel quando houver Capacitor. Não publicar sem nova autorização.

## Reversão
Antes da publicação, basta não integrar este commit; main/produção intactos. Se em futura publicação autorizada houver regressão, redeploy da fonte anterior exercise-guide v4 preservada na Etapa 0, após validação em QA; manter as novas tabelas isoladas, sem apagar dados. Reverter commit específico com novo git revert, nunca force push; preservar compatibilidade com PWA. Uma eventual remoção de schema/RPCs requer análise de dados, backup e autorização expressa. Não executar DROP agora.

## Riscos residuais
- Groq e Supabase são recursos compartilhados; 30 chamadas de guia/24h é escolha conservadora inicial, pode restringir guias novos em picos. Cache e fallback YouTube existentes continuam disponíveis. Monitoramento de invocações e orçamento agregado de fichas/guia é trabalho futuro.
- A saída da IA pode errar técnica de exercício; limites e validação de forma não equivalem a validação profissional de conteúdo. Cache compartilhado exige reavaliação LGPD e política de retenção antes da comercialização. A limpeza ocorre quando há nova solicitação não cacheada; não é um job periódico.
- A validação HTTP abaixo em Deno direto usa Auth e PostgREST reais de QA e Groq simulada. O gateway/Edge Runtime completo, verify_jwt no gateway, regressão web ponta a ponta e Capacitor ainda não foram validados. Não iniciar etapa 2 ou utilizar em produção sem autorização.

## Validação integrada local — 29/12/2026

Evidências: comandos executados pelo desenvolvedor no Windows/PowerShell e resultados apresentados na conversa. Código avaliado: `6b305b9d6fe20b8e9044bcd706dc0b962ec1ea62` (base 1.10.4). Docker isolado, dados fictícios; nenhum deploy, chave real da Groq ou contratação. O hash SHA-256 do handler conferido pelo script foi `604e22992231e6ebf134adbfec04d1ad3650c8990056ef09fd483e303bd0f9e2`.

| Ensaio | Resultado |
|---|---|
| Node, fetch simulado | 23/23 aprovados |
| PostgreSQL 17.12, proposta SQL e testes de integração | Aprovados, incluindo expiração, limites, cache e permissões |
| RPC via PostgREST (bateria local) | 32/32 aprovados; anon/authenticated negados, service_role autorizado; concorrência mesma chave e até duas reservas de chaves distintas |
| Supabase Auth local | Serviço saudável; três contas fictícias autenticadas no ensaio HTTP |
| Deno 2.9.10, HTTP com Auth/PostgREST locais e Groq simulada | 12/12 aprovados; 3 chamadas simuladas, 0 reais; saída 0 |

Os 12 ensaios HTTP verificaram autenticação das três contas, ausência de token, token inválido, entrada inválida, geração/gravação, cache entre contas, intervalo por conta, timeout, 429 do fornecedor, ocultação de erro interno, pausa global e disponibilidade do cache durante a pausa. O handler original foi montado como somente leitura; um adaptador QA roteou exclusivamente Auth, RPC e o fornecedor simulado pela rede interna/loopback. Execução do último teste comprovada pelo print de 29/12/2026. O Deno emitiu aviso não fatal sobre comportamento legado de request.signal após respostas concluídas; registrar para futura revisão do runtime, sem alteração nesta etapa. O teste de timeout confirmou o retorno esperado (não aferiu o tempo exato).

**Situação:** candidato aprovado nos ensaios locais realizados. Manter SEG-005 e SEG-007 como parcialmente resolvidos no controle até revisão independente, verificação do gateway e autorização de implantação; outros endpoints de IA permanecem fora do escopo do SEG-007 nesta etapa. Main e Supabase de produção preservados. Não iniciar Etapa 2. Reversão: não integrar o candidato; em QA, descontinuar o ambiente descartável após arquivar evidências, sem alterar produção.
