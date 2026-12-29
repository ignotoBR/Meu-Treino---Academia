# Etapa 3.2 — Permissões e segurança SQL (QA parcial)

Referência 47389290ac030d1c9f150adfd9f8bc533d3b673a; versão 1.10.4. Escopo SEG-001, SEG-002 e SEG-004. Nenhum deploy, nenhum dado real, nenhuma alteração de main ou produção.

- Propostas incrementais em `supabase/proposals/etapa32_permissions.sql` e `etapa32_permissions_rollback.sql`, protegidas por marcador de sessão QA. Não são migrations automáticas ou scripts de produção. Restrição apenas às duas funções RETURNS trigger, incluindo EXECUTE de service_role; proprietários e triggers preservados. Search_path de set_subscription_updated_at fixado em vazio. Nenhum GRANT/RLS/policy novo para promotions.
- Original: ambas ACL NULL, EXECUTE efetivo anon/authenticated/service_role/postgres. Após: só postgres. Reversão: todos voltam a executar efetivamente; ALTER FUNCTION RESET restaura proconfig anterior. A representação NULL da ACL original só permanece idêntica se a transação for abortada antes do COMMIT (ensaiado). Reversão compensatória usa ACL explícita equivalente; não recria função/trigger nem escreve catálogo.
- SHA-256 do inventário original confirmado; o inventário e a fixture derivados permanecem privados, com UUID administrativo substituído por UUID fictício. 22 funções, 10 tabelas, 9 políticas e 4 triggers reconstruídos. Auth mínimo simulado (claims locais e usuários fictícios); sem chaves nem sessões reais.
- QA: PostgreSQL 17.12 avulso confirmou o catálogo e aplicação, mas RLS inativa nessa execução; resultados de RLS descartados. PGlite PostgreSQL 17.5 em memória, RLS comprovadamente ativa com authenticated (row_security_active). 30 verificações de segurança (inclui guarda de ambiente), duas verificações antes, uma após rollback transacional e três após reversão compensatória: 36 verificações aprovadas, além de 24 observações individuais de ACL. Veja JSON com evidência por nome/etapa. Teste de search_path reproduziu substituição controlada de now() antes, corrigida depois. Não representa um exploit de produção.
- SEC15/16/17/18/19 passam no nível SQL com claims fictícios; SEC18 cobre consulta de progresso antes/depois do encerramento, SEC19 cobre anon e RPC protegidas, não verificação HTTP/JWT. IDs SQL01–22 são identificadores auxiliares de evidência, não renumeração dos SEC01–14 do planejamento.
- Data API: consulta exclusivamente de leitura a pg_db_role_setting para pgrst.db_schemas/db_extra_search_path retornou zero linhas; painel oficial exigiu login. Não inferir lista efetiva de schemas. Solicitar confirmação do painel Data API/Exposed schemas e executar QA HTTP contra PostgREST local. Não declarar fechamento definitivo nem implantar.
- SEG-001/002 parcialmente resolvidos (scripts e QA SQL aprovados, integração/produção pendentes). SEG-004 parcialmente resolvido: proteção existente confirmada em QA SQL; exposição e HTTP pendentes; não alterar promotions. 38 apontamentos preservados; outros itens não modificados.
- Teste em `tests/etapa32_permissions.sql` requer fixture privada descartável e marcador; executar exclusivamente no banco isolado. O pacote privado permite repetir no PostgreSQL 17.12 normal com psql, além de incluir evidências. Em falha, interromper, investigar ambiente e teste antes de mudar app. Não usar o modo single-user para RLS.


## Complemento de validação em QA — Etapa 3.2

A evidência acima é histórica. A revisão do catálogo confirmou as duas funções de trigger, seus vínculos e o modelo de acesso administrativo. As propostas são exclusivas de QA. Não são migrations. A API local expôs apenas public. A exposição efetiva dos schemas no serviço real ainda exige confirmação antes de qualquer implantação.

Em PostgreSQL 17.12 descartável, use a fixture sintética privada em banco vazio treinelo_qa32. Ative ON_ERROR_STOP no psql. Registre a origem uma única vez antes da correção, como proprietário do QA. Mantenha o marcador em cada conexão.

~~~sql
SET treinelo.qa.stage32 = 'isolated-fictitious';
CREATE TABLE qa32.source_snapshot AS
SELECT p.oid, p.prosrc FROM pg_proc p JOIN qa32.baseline b ON p.oid=b.oid;
~~~

1. Execute a proposta etapa32_permissions.sql. O estado inicial aceita ACL padrão ou sua representação explícita equivalente. O script restringe somente as duas assinaturas e fixa o caminho de busca da função de atualização.
2. Antes da bateria funcional, defina qa32.test_admin na sessão com o UUID exclusivamente sintético da fixture. Execute tests/etapa32_admin_sessions.sql em conexão dedicada. O teste desfaz a carga e não requer segredo nem sessão real.
3. Execute tests/etapa32_permissions.sql conforme o escopo aprovado. A validação HTTP separada em QA confirmou acesso direto indisponível, distinção entre membro e administrador e recusa do relatório ao membro.
4. Para compensar após commit, execute etapa32_permissions_rollback.sql. Confira definições, donos, EXECUTE efetivo, triggers e políticas. Uma ACL inicialmente nula passa a explícita equivalente. Para restauração física exata use ROLLBACK antes do commit em um ensaio transacional. A correção pode ser reaplicada após a compensação.

O conjunto de testes não comprova toda a matriz histórica, a configuração do serviço real ou implantação. Não incluir fixtures privadas, identificadores nem credenciais no repositório.
