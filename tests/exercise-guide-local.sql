-- TESTE DE INTEGRAÇÃO PENDENTE DE EXECUÇÃO.
-- SOMENTE em clone Docker local descartável após aplicar a proposta de schema em QA.
-- psql -v ON_ERROR_STOP=1 -v isolated=1 -f tests/exercise-guide-local.sql
-- Não aponta para produção; requer conexão de administração local. Todos os dados sintéticos sofrem rollback.
\if :{?isolated}
\else
\echo 'Forneça -v isolated=1 somente para banco Docker local descartável.'
\quit 3
\endif
\if :isolated
\else
\quit 3
\endif
begin;

do $$
begin
  if exists(select 1 from exercise_guide_private.attempts)
     or exists(select 1 from exercise_guide_private.cache) then
    raise exception 'Use banco local descartável com schema de guia vazio.';
  end if;
  if has_function_privilege('anon','public.exercise_guide_begin(uuid,uuid,text,boolean)','EXECUTE')
     or has_function_privilege('authenticated','public.exercise_guide_begin(uuid,uuid,text,boolean)','EXECUTE')
     or has_function_privilege('anon','public.exercise_guide_finish(uuid,uuid,jsonb,integer)','EXECUTE')
     or has_function_privilege('authenticated','public.exercise_guide_finish(uuid,uuid,jsonb,integer)','EXECUTE')
     or not has_function_privilege('service_role','public.exercise_guide_begin(uuid,uuid,text,boolean)','EXECUTE')
     or not has_function_privilege('service_role','public.exercise_guide_finish(uuid,uuid,jsonb,integer)','EXECUTE')
     or has_schema_privilege('authenticated','exercise_guide_private','USAGE')
     or has_schema_privilege('anon','exercise_guide_private','USAGE')
     or has_table_privilege('authenticated','exercise_guide_private.attempts','SELECT')
     or has_table_privilege('anon','exercise_guide_private.cache','SELECT') then
    raise exception 'Grants incorretos';
  end if;
  if (select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace
      where n.nspname='exercise_guide_private' and c.relkind='r' and c.relrowsecurity) <> 2
    then raise exception 'RLS não ativa nas duas tabelas'; end if;
end $$;

insert into auth.users(id,email,aud,role,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
 values ('11111111-1111-4111-8111-111111111111','guide-test-1@example.invalid','authenticated','authenticated','{}','{}',now(),now()),
        ('22222222-2222-4222-8222-222222222222','guide-test-2@example.invalid','authenticated','authenticated','{}','{}',now(),now()),
        ('33333333-3333-4333-8333-333333333333','guide-test-3@example.invalid','authenticated','authenticated','{}','{}',now(),now());

-- Verifica execução como service_role e funcionamento do contrato RPC.
set local role service_role;
do $$
declare
 u uuid := '11111111-1111-4111-8111-111111111111';
 v uuid := '22222222-2222-4222-8222-222222222222';
 r uuid := gen_random_uuid();
 k text := repeat('a',64);
 g jsonb := '{"muscles":"Peito","setup":"Ajuste o banco.","steps":["Controle a descida."],"breathing":"Expire na subida.","mistakes":["Evite impulsos."]}';
 result jsonb;
begin
 result := public.exercise_guide_begin(u,r,k,true);
 if result->>'state' is distinct from 'reserved' then raise exception 'Reserva: %', result; end if;
 result := public.exercise_guide_begin(v,gen_random_uuid(),k,true);
 if result->>'code' is distinct from 'GUIDE_BUSY' then raise exception 'Deduplicação: %', result; end if;
 result := public.exercise_guide_begin(u,gen_random_uuid(),repeat('b',64),true);
 if result->>'code' is distinct from 'GUIDE_BUSY' then raise exception 'Concorrência conta: %', result; end if;
 if public.exercise_guide_finish(v,r,g,0) then raise exception 'Finalização de outra conta'; end if;
 if not public.exercise_guide_finish(u,r,g,0) then raise exception 'Finalização válida falhou'; end if;
 if public.exercise_guide_finish(u,r,g,0) then raise exception 'Finalização duplicada'; end if;
 result := public.exercise_guide_begin(v,gen_random_uuid(),k,false);
 if result->>'state' is distinct from 'cached' or result->'guide' is distinct from g
   then raise exception 'Cache: %', result; end if;
 if (select count(*) from exercise_guide_private.attempts) <> 1 then raise exception 'Cache cobrou geração'; end if;
 result := public.exercise_guide_begin(u,gen_random_uuid(),repeat('b',64),true);
 if result->>'code' is distinct from 'GUIDE_COOLDOWN' then raise exception 'Cooldown: %', result; end if;
 -- Segundo usuário recebe uma reserva e falha 429. Reserva continua no histórico de tentativas.
 r := gen_random_uuid();
 if public.exercise_guide_begin(v,r,repeat('b',64),true)->>'state' is distinct from 'reserved'
   then raise exception 'Segunda reserva'; end if;
 if not public.exercise_guide_finish(v,r,null,60) then raise exception 'Finalização 429'; end if;
 result := public.exercise_guide_begin(v,gen_random_uuid(),repeat('c',64),true);
 if result->>'code' is distinct from 'GUIDE_PROVIDER_LIMIT' then raise exception 'Pausa global: %', result; end if;
 if (select count(*) from exercise_guide_private.attempts) <> 2 then raise exception 'Falha não contabilizada'; end if;
end $$;
reset role;

-- Dados sintéticos para fronteiras do limite (não aguarda o relógio).
do $$
declare
 u uuid := '11111111-1111-4111-8111-111111111111';
 v uuid := '22222222-2222-4222-8222-222222222222';
 t timestamptz := clock_timestamp();
 result jsonb; r uuid;
begin
 delete from exercise_guide_private.attempts;
 delete from exercise_guide_private.cache;
 insert into exercise_guide_private.attempts
   select gen_random_uuid(),u,repeat('a',64),t-interval '5 minutes',t-interval '4 minutes',t-interval '4 minutes',null
   from generate_series(1,5);
 update public.user_subscriptions set plan_tier='free',is_pro=false,expires_at=null where user_id=u;
 result := public.exercise_guide_begin(u,gen_random_uuid(),repeat('b',64),true);
 if result->>'code' is distinct from 'GUIDE_USER_LIMIT' then raise exception 'FREE: %', result; end if;
 update public.user_subscriptions set plan_tier='pro',is_pro=true,expires_at=t+interval '1 day' where user_id=u;
 r:=gen_random_uuid();
 if public.exercise_guide_begin(u,r,repeat('b',64),true)->>'state' is distinct from 'reserved'
   then raise exception 'PRO deveria permitir'; end if;
 if not public.exercise_guide_finish(u,r,null,0) then raise exception 'Finalização sem cache'; end if;
 update exercise_guide_private.attempts set attempted_at=t-interval '5 minutes',lease_until=t-interval '4 minutes';
 insert into exercise_guide_private.attempts
   select gen_random_uuid(),u,repeat('a',64),t-interval '5 minutes',t-interval '4 minutes',t-interval '4 minutes',null
   from generate_series(1,4);
 result := public.exercise_guide_begin(u,gen_random_uuid(),repeat('b',64),true);
 if result->>'code' is distinct from 'GUIDE_USER_LIMIT' then raise exception 'PRO: %', result; end if;
 update public.user_subscriptions set plan_tier='personal',is_pro=true,expires_at=t+interval '1 day' where user_id=u;
 r:=gen_random_uuid();
 if public.exercise_guide_begin(u,r,repeat('b',64),true)->>'state' is distinct from 'reserved'
   then raise exception 'PERSONAL deveria permitir'; end if;
 if not public.exercise_guide_finish(u,r,null,0) then raise exception 'Finalização sem cache'; end if;
 update exercise_guide_private.attempts set attempted_at=t-interval '5 minutes',lease_until=t-interval '4 minutes';
 insert into exercise_guide_private.attempts
   select gen_random_uuid(),u,repeat('a',64),t-interval '5 minutes',t-interval '4 minutes',t-interval '4 minutes',null
   from generate_series(1,9);
 result := public.exercise_guide_begin(u,gen_random_uuid(),repeat('b',64),true);
 if result->>'code' is distinct from 'GUIDE_USER_LIMIT' then raise exception 'PERSONAL: %', result; end if;
 update public.user_subscriptions set expires_at=t-interval '1 day' where user_id=u;
 result := public.exercise_guide_begin(u,gen_random_uuid(),repeat('b',64),true);
 if result->>'code' is distinct from 'GUIDE_USER_LIMIT' then raise exception 'Plano expirado: %',result;end if;
 -- Contagem GLOBAL conserva tentativas com user_id null (conta excluída).
 insert into exercise_guide_private.attempts
   select gen_random_uuid(),null,repeat('a',64),t-interval '5 minutes',t-interval '4 minutes',t-interval '4 minutes',null
   from generate_series(1,10);
 result := public.exercise_guide_begin(v,gen_random_uuid(),repeat('c',64),true);
 if result->>'code' is distinct from 'GUIDE_GLOBAL_LIMIT' then raise exception 'Global 24h: %',result;end if;
 delete from exercise_guide_private.attempts;
 insert into exercise_guide_private.attempts
   select gen_random_uuid(),null,repeat('a',64),t-interval '10 seconds',t-interval '1 second',t-interval '1 second',null
   from generate_series(1,3);
 result := public.exercise_guide_begin(v,gen_random_uuid(),repeat('c',64),true);
 if result->>'code' is distinct from 'GUIDE_GLOBAL_LIMIT' then raise exception 'Global 60s: %',result;end if;
 delete from exercise_guide_private.attempts;
 -- Duas reservas globais podem coexistir; uma terceira é bloqueada.
 if public.exercise_guide_begin(u,gen_random_uuid(),repeat('a',64),true)->>'state' is distinct from 'reserved'
   then raise exception 'Primeira reserva global';end if;
 if public.exercise_guide_begin(v,gen_random_uuid(),repeat('b',64),true)->>'state' is distinct from 'reserved'
   then raise exception 'Segunda reserva global';end if;
 result := public.exercise_guide_begin('33333333-3333-4333-8333-333333333333',gen_random_uuid(),repeat('c',64),true);
 if result->>'code' is distinct from 'GUIDE_BUSY' then raise exception 'Concorrência global: %',result;end if;
 delete from exercise_guide_private.attempts;
 -- Expiração libera a reserva, mas não devolve a tentativa.
 r := gen_random_uuid();
 insert into exercise_guide_private.attempts values(r,u,repeat('a',64),t-interval '2 minutes',t-interval '1 minute',null,null);
 if public.exercise_guide_finish(u,r,null,0) then raise exception 'Reserva expirada aceita';end if;
 result := public.exercise_guide_begin(u,gen_random_uuid(),repeat('a',64),true);
 if result->>'state' is distinct from 'reserved' then raise exception 'Lease expirado bloqueou: %',result;end if;
 if (select count(*) from exercise_guide_private.attempts)<>2 then raise exception 'Lease expirado foi estornado';end if;
end $$;
rollback;
\echo 'PASS: integração de grants, papéis, reserva, cache, limites, falhas e expiração; dados sintéticos revertidos.'
