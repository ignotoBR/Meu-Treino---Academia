# Etapa 2 — Integridade dos dados e sincronização — 29/12/2026

**Escopo:** candidato 1.10.4, branch dev/treinelo-auditoria. Base imutável:
`6afa797ce7d1a13932a4d6a6c68f9541ee2425c6`. Nenhuma migração SQL, alteração
de Edge Function, serviço pago ou publicação. Dados, autenticação e backend
simulados; sem acesso à produção. A Etapa 1 permanece validada em QA e não implantada.

## Reprodução e solução
- B09 na base: erro de quota → série e descanso ativos apesar de não gravados.
- Marcar, desmarcar, edição de carga/reps, confirmação de faixa, inclusão de série e
  ação do relógio com janela aberta exigem confirmação do armazenamento local.
  Falha reverte os valores de memória e mantém a última gravação; rascunho válido
  em "Uma por vez" pode ser reenviado. Sem avanço do descanso quando a gravação falha.
- Envelope existente por conta, mesmo formato: armazenamento encapsulado em
  workoutStorage, snapshot confirmado independente da memória, falhas de leitura e
  serialização tratadas. Token, attempt, CAS e resolução de conflitos existentes
  preservados; sincronização manual verifica se houve alteração real antes de
  gerar novo token. Não se promete sincronização imediata sem conexão.
- Ainda não se substituiu localStorage por SQLite/IndexedDB; a interface síncrona
  precisará de adaptação assíncrona transacional ao integrar Capacitor.

## Evidências
- Base: 18/20 aprovados; B09 (SYN-002) e B15 (TRN-002) reproduzidos.
- Candidato: 34/35 aprovados (19/20 referência, 15/15 falhas adicionais);
  B15 continua falha conhecida fora do escopo. Veja etapa2-baseline-results.json
  e etapa2-test-results.json. Node VM com DOM, armazenamento, rede e Supabase
  simulados. Não são testes em Supabase real nem dispositivos nativos.
- Teste Chromium de interface preparado, mas **não executado**: binário
  ausente; nenhuma asserção de interface validada. Veja etapa2-browser-results.json.
  A auditoria deverá executar antes da aprovação definitiva.
- Execução (raiz do repositório, PowerShell ou terminal):
  `node tests/etapa2-sync.test.cjs`
  Para browser, ambiente descartável com Playwright e Chromium já instalados:
  `node tests/etapa2-browser.test.cjs` (CHROMIUM aponta para executável local).
  O teste intercepta requisições, bloqueia service worker e usa SDK sintético.
- B15 continua conhecido: comando descartado sem janela; não corrigido nesta etapa.

## Riscos e limites
SYN-002 parcialmente resolvido até validação de interface; SYN-001 parcialmente
resolvido. Persistência física não garantida se navegador/SO purgar os dados,
armazenamento indisponível não permite confirmar novas operações, e a proteção
entre abas por comparação de bytes não é uma transação multiaba. Outras ações
de edição de fichas/ajustes ainda podem ter tratamento de falha incompleto.
Capacitor, storage nativo, backoff e tratamento abrangente de conflitos não
foram adicionados. Não se repetiram testes de integração SQL/Deno/gateway da
Etapa 1; B10 é somente regressão do cache do cliente.

## Reversão
Somente na branch de desenvolvimento, criar commit de reversão do commit da
Etapa 2 (`git revert <SHA>`) e repetir regressões. A base imutável acima
preserva toda a Etapa 1. Nenhuma reversão SQL ou na produção é necessária.
