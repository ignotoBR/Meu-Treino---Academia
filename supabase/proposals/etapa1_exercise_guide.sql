-- CANDIDATO de migration. Gerar arquivo oficial com "supabase migration new exercise_guide_quota".
-- Aplicar apenas em banco local/QA isolado após conferir target. Não executar em produção nesta etapa.
-- Novos objetos independentes. Não modifica user_subscriptions nem quotas de generate-workout.
create schema exercise_guide_private;
revoke all on schema exercise_guide_private from public, anon, authenticated;
grant usage on schema exercise_guide_private to service_role;

create table exercise_guide_private.attempts (
  request_id uuid primary key,
  user_id uuid references auth.users(id) on delete set null,
  cache_key text not null check (cache_key ~ '^[0-9a-f]{64}$'),
  attempted_at timestamptz not null,
  lease_until timestamptz not null,
  finished_at timestamptz,
  provider_retry_until timestamptz,
  check (lease_until > attempted_at)
);
create index exercise_guide_attempts_at_idx on exercise_guide_private.attempts(attempted_at);
create index exercise_guide_attempts_user_at_idx on exercise_guide_private.attempts(user_id, attempted_at);
create table exercise_guide_private.cache (
  cache_key text primary key check (cache_key ~ '^[0-9a-f]{64}$'),
  guide jsonb not null check (jsonb_typeof(guide) = 'object' and octet_length(guide::text) <= 8192),
  expires_at timestamptz not null
);
alter table exercise_guide_private.attempts enable row level security;
alter table exercise_guide_private.cache enable row level security;
-- Deny-by-default; service_role é o único consumidor de ambas as tabelas.
revoke all on all tables in schema exercise_guide_private from public, anon, authenticated;
grant select, insert, update, delete on all tables in schema exercise_guide_private to service_role;

create function public.exercise_guide_begin(
  p_user_id uuid, p_request_id uuid, p_cache_key text, p_allow_generation boolean
) returns jsonb
language plpgsql security invoker set search_path = ''
as $$
declare
  t timestamptz;
  record_guide jsonb;
  user_limit integer := 5;
  last_user timestamptz;
  earliest timestamptz;
  used_count integer;
  pause_until timestamptz;
  active_until timestamptz;
  response_code text;
  retry_at timestamptz;
begin
  if p_user_id is null or p_request_id is null or p_cache_key is null
     or p_cache_key !~ '^[0-9a-f]{64}$' or p_allow_generation is null then
    raise exception 'Invalid guide request';
  end if;
  -- Um lock global curto, restrito à transação da RPC. Nunca mantido durante a chamada à Groq.
  -- Serializa a leitura/reserva e a finalização, inclusive em instâncias Edge distintas.
  perform pg_catalog.pg_advisory_xact_lock(741092, 1);
  t := pg_catalog.clock_timestamp();

  select guide into record_guide from exercise_guide_private.cache
   where cache_key = p_cache_key and expires_at > t;
  if found then
    return pg_catalog.jsonb_build_object('state','cached','guide',record_guide);
  end if;
  if not p_allow_generation then
    return '{"state":"denied","code":"GUIDE_UNAVAILABLE"}'::jsonb;
  end if;

  -- Limpeza oportunista; conserva tentativas anônimas após exclusão de conta para proteger orçamento.
  delete from exercise_guide_private.attempts
   where attempted_at < t - interval '24 hours'
     and (provider_retry_until is null or provider_retry_until <= t);
  delete from exercise_guide_private.cache where expires_at <= t;

  -- A fonte de verdade do plano é o backend. Conta sem assinatura ou expirada recebe quota FREE.
  select case when s.is_pro and (s.expires_at is null or s.expires_at > t)
                   and s.plan_tier = 'personal' then 20
              when s.is_pro and (s.expires_at is null or s.expires_at > t) then 10
              else 5 end
    into user_limit from public.user_subscriptions s where s.user_id = p_user_id;
  user_limit := coalesce(user_limit, 5);

  -- Idempotência de reserva: um ID nunca pode ser utilizado para uma segunda chamada à IA.
  if exists(select 1 from exercise_guide_private.attempts where request_id = p_request_id) then
    return '{"state":"denied","code":"GUIDE_BUSY","retry_seconds":15}'::jsonb;
  end if;

  select max(provider_retry_until) into pause_until from exercise_guide_private.attempts
   where provider_retry_until > t;
  if pause_until is not null then
    response_code := 'GUIDE_PROVIDER_LIMIT'; retry_at := pause_until;
  else
    select min(lease_until) into active_until from exercise_guide_private.attempts
     where finished_at is null and lease_until > t
       and (user_id = p_user_id or cache_key = p_cache_key);
    if active_until is not null then
      response_code := 'GUIDE_BUSY'; retry_at := active_until;
    else
      select count(*)::int, min(lease_until) into used_count, active_until
        from exercise_guide_private.attempts where finished_at is null and lease_until > t;
      if used_count >= 2 then
        response_code := 'GUIDE_BUSY'; retry_at := active_until;
      end if;
    end if;
  end if;

  if response_code is null then
    select max(attempted_at), count(*)::int, min(attempted_at)
      into last_user, used_count, earliest from exercise_guide_private.attempts
      where user_id = p_user_id and attempted_at > t - interval '24 hours';
    if used_count >= user_limit then
      response_code := 'GUIDE_USER_LIMIT'; retry_at := earliest + interval '24 hours';
    elsif last_user > t - interval '15 seconds' then
      response_code := 'GUIDE_COOLDOWN'; retry_at := last_user + interval '15 seconds';
    end if;
  end if;
  if response_code is null then
    select count(*)::int, min(attempted_at) into used_count, earliest
      from exercise_guide_private.attempts where attempted_at > t - interval '24 hours';
    if used_count >= 30 then
      response_code := 'GUIDE_GLOBAL_LIMIT'; retry_at := earliest + interval '24 hours';
    else
      select count(*)::int, min(attempted_at) into used_count, earliest
        from exercise_guide_private.attempts where attempted_at > t - interval '60 seconds';
      if used_count >= 3 then
        response_code := 'GUIDE_GLOBAL_LIMIT'; retry_at := earliest + interval '60 seconds';
      end if;
    end if;
  end if;
  if response_code is not null then
    return pg_catalog.jsonb_build_object('state','denied','code',response_code,
      'retry_seconds', greatest(1, ceil(extract(epoch from (retry_at - t)))::integer));
  end if;

  -- Toda tentativa reservada conta, mesmo se o provedor falhar ou o cliente fechar o app.
  -- A janela excede os timeouts Edge e libera concorrência automaticamente após falha de processo.
  insert into exercise_guide_private.attempts(request_id,user_id,cache_key,attempted_at,lease_until)
    values (p_request_id,p_user_id,p_cache_key,t,t + interval '60 seconds');
  return '{"state":"reserved"}'::jsonb;
end;
$$;

create function public.exercise_guide_finish(
  p_user_id uuid, p_request_id uuid, p_guide jsonb, p_retry_seconds integer
) returns boolean
language plpgsql security invoker set search_path = ''
as $$
declare
  t timestamptz;
  result_key text;
begin
  if p_user_id is null or p_request_id is null or p_retry_seconds is null
     or p_retry_seconds not between 0 and 86400
     or (p_guide is not null and (p_retry_seconds <> 0 or jsonb_typeof(p_guide) <> 'object'
                                  or octet_length(p_guide::text) > 8192)) then
    raise exception 'Invalid guide completion';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(741092, 1);
  t := pg_catalog.clock_timestamp();
  update exercise_guide_private.attempts
     set finished_at = t,
         provider_retry_until = case when p_retry_seconds > 0
           then t + p_retry_seconds * interval '1 second' end
   where request_id = p_request_id and user_id = p_user_id
         and finished_at is null and lease_until > t
   returning cache_key into result_key;
  if not found then return false; end if;
  if p_guide is not null then
    insert into exercise_guide_private.cache(cache_key,guide,expires_at)
      values (result_key,p_guide,t + interval '30 days')
      on conflict (cache_key) do update set guide = excluded.guide, expires_at = excluded.expires_at;
  end if;
  return true;
end;
$$;

-- Impede RPC via anon/authenticated, inclusive herança PUBLIC. Não há SECURITY DEFINER.
revoke all on function public.exercise_guide_begin(uuid,uuid,text,boolean) from public,anon,authenticated;
revoke all on function public.exercise_guide_finish(uuid,uuid,jsonb,integer) from public,anon,authenticated;
grant execute on function public.exercise_guide_begin(uuid,uuid,text,boolean) to service_role;
grant execute on function public.exercise_guide_finish(uuid,uuid,jsonb,integer) to service_role;
