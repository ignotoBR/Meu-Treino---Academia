-- QA only. Apply after 3.3. Keep the original owners and grants.
BEGIN;
SET LOCAL search_path=pg_catalog;
DO $patch$
DECLARE target regprocedure := 'mt_coach.activity(text,jsonb)'::regprocedure;
 source text;
BEGIN
 SELECT replace(prosrc,chr(13)||chr(10),chr(10)) INTO STRICT source FROM pg_proc WHERE oid=target;
 IF encode(sha256(convert_to(source,'UTF8')),'hex') <> '445b4f47e346622dcd5d72a4806f6c5d31a5f402f6de02615ef60371b2a93cfa'
 THEN RAISE EXCEPTION 'Unexpected source for %',target; END IF;
 source:=replace(pg_get_functiondef(target),chr(13)||chr(10),chr(10));
 source:=replace(source,$old$ if op='sessions' then
  declare
   zone text:=coalesce(args->>'zone','UTC');
   q text:=btrim(coalesce(args->>'query',''));
   chats boolean:=coalesce((args->>'messages')::boolean,false);
   requested int:=coalesce((args->>'page')::int,0);
  begin
   if requested<0 or length(q)>100 or length(zone)>64 or
      (args ? 'version' and args->>'version' is distinct from '2') or
      (args ? 'page' and jsonb_typeof(args->'page')<>'number') or
      (args ? 'messages' and jsonb_typeof(args->'messages')<>'boolean') or
      not exists(select from pg_timezone_names where name=zone)
   then raise exception 'Filtros inválidos.'; end if;
   q:=lower(regexp_replace(normalize(q,NFD),U&'[\0300-\036f]','','g'));
   -- Expand only this member's JSON. Keep ordinality as the final tie breaker.
   with summaries as materialized (
    select ord, p.id pid,h->>'id' sid,h->>'date' stamp,
     case when pg_input_is_valid(h->>'date','timestamptz') then (h->>'date')::timestamptz end dt,
     left(h->>'workoutName',100) title,left(h->>'completedSets',6) sets,left(h->>'totalVolume',24) volume,
     (select string_agg(left(ex->>'name',90),' ') from jsonb_array_elements(
       case when jsonb_typeof(h->'exercises')='array' then h->'exercises' else '[]' end) ex) names,
     case when f.sent is not null then jsonb_build_object('rating',f.rating,'text',f.message,
       'at',f.sent,'reply',f.reply,'replied',f.replied) end feedback,
     f.sent is not null and (not is_trainer or nullif(f.reply,'') is null) chat,
     coalesce(f.replied,f.sent) recent
    from public.user_workouts w
    cross join lateral jsonb_array_elements(case when jsonb_typeof(w.data->'history')='array'
     then w.data->'history' else '[]' end) with ordinality a(h,ord)
    join mt_coach.plans p on p.link=l.id and p.id::text=h->>'workoutId' and p.live is not null
    left join mt_coach.feedback f on f.link=l.id and f.plan_id=p.id and f.session_id=h->>'id' and f.session_date=h->>'date'
    where w.user_id=l.member and h->>'ptLink'=l.id::text
   ), dated as materialized (
    select s.*, (dt at time zone zone)::date as day,
     to_char(dt at time zone zone,'YYYY-MM') mon
    from summaries s where isfinite(dt)
   ), found as materialized (
    select * from dated where (coalesce(args->>'month','')='' or mon=args->>'month')
     and (q='' or strpos(lower(regexp_replace(normalize(concat_ws(' ',
       regexp_replace(regexp_replace(title,'^Treino ','Ficha '),'\s*\([^)]+\)$',''),
       title,to_char(day,'DD/MM/YYYY'),feedback->>'rating',feedback->>'text',feedback->>'reply',names),
       NFD),U&'[\0300-\036f]','','g')),q)>0)
   ), ranked as (
    select *,row_number() over(order by case when chats then recent end desc nulls last,
      dt desc,sid,pid,ord) - 1 pos from found where not chats or chat
   ), meta as (
    select count(*) n,coalesce(max(pos/5) filter(where sid=args->'focus'->>'id' and
     pid::text=args->'focus'->>'pid' and stamp=args->'focus'->>'date'),
     least(requested, greatest(count(*)-1,0)/5)) pg from ranked
   ), week as (
    select day,count(*) n,sum(case when sets~'^[0-9]+$' then sets::numeric else 0 end) sets,
     sum(case when volume~'^[0-9]+([.][0-9]+)?$' then volume::numeric else 0 end) volume
    from dated where day between (now() at time zone zone)::date-6 and (now() at time zone zone)::date group by day
   )
   select jsonb_build_object('version',2,'page',pg,'total',n,'count',(select count(*) from found where chat),
    'months',(select coalesce(jsonb_agg(distinct mon order by mon desc),'[]') from dated),
    'week',(select coalesce(jsonb_agg(week),'[]') from week),
    'revision',(select coalesce(bit_xor(hashtextextended(s::text,0)),0)::text from summaries s),
    'items',(select coalesce(jsonb_agg(jsonb_build_object('id',sid,'pid',pid,'date',stamp,'title',title,
      'sets',sets,'volume',volume,'names',names,'feedback',feedback) order by pos),'[]')
      from ranked where pos between pg*5 and pg*5+4)) into result from meta;
   if not (args ? 'version') then
    if (result->>'total')::bigint>5 then raise exception 'Atualize o aplicativo para consultar todo o histórico.'; end if;
    return result->'items';
   end if;
   return result;
  end;
 end if;$old$,$new$ if op='sessions' then
  -- A lista usa só os resumos. Apenas a sessão aberta busca as séries.
  select coalesce(jsonb_agg(jsonb_build_object('id',h->>'id','pid',p.id,'date',h->>'date',
   'title',left(h->>'workoutName',100),'sets',left(h->>'completedSets',6),'volume',left(h->>'totalVolume',24),
   'names',(select string_agg(left(ex->>'name',90),' ') from jsonb_array_elements(case when jsonb_typeof(h->'exercises')='array' then h->'exercises' else '[]' end) ex),
   'feedback',case when f.sent is not null then jsonb_build_object('rating',f.rating,'text',f.message,'at',f.sent,'reply',f.reply,'replied',f.replied) end
   ) order by h->>'date' desc),'[]') into result
  from public.user_workouts w
  cross join lateral jsonb_array_elements(case when jsonb_typeof(w.data->'history')='array' then w.data->'history' else '[]' end) h
  join mt_coach.plans p on p.link=l.id and p.id::text=h->>'workoutId' and p.live is not null
  left join mt_coach.feedback f on f.link=l.id and f.plan_id=p.id and f.session_id=h->>'id' and f.session_date=h->>'date'
  where w.user_id=l.member and h->>'ptLink'=l.id::text;
  return result;
 end if;$new$);
 EXECUTE source;
 IF (SELECT encode(sha256(convert_to(prosrc,'UTF8')),'hex') FROM pg_proc WHERE oid=target)
 IS DISTINCT FROM '035c321d6724c2e943c009c4e32585ff7142a35e203d8e24d9a16879bb7c20a9' THEN RAISE EXCEPTION 'Patch failed for %',target; END IF;
END $patch$;
DO $patch$
DECLARE target regprocedure := 'mt_coach.run(text,jsonb)'::regprocedure;
 source text;
BEGIN
 SELECT replace(prosrc,chr(13)||chr(10),chr(10)) INTO STRICT source FROM pg_proc WHERE oid=target;
 IF encode(sha256(convert_to(source,'UTF8')),'hex') <> 'dde0c8d046dc03fa9550b4d55b106487f17c92775e201f50ddd34f6c25e0ee58'
 THEN RAISE EXCEPTION 'Unexpected source for %',target; END IF;
 source:=replace(pg_get_functiondef(target),chr(13)||chr(10),chr(10));
 source:=replace(source,$old$  if op<>'decline' and not exists(select from public.user_subscriptions where user_id=l.trainer
    and plan_tier='personal' and is_pro and (expires_at is null or expires_at>clock_timestamp()) for share) then$old$,$new$  if op<>'decline' and not mt_coach.can_coach(l.trainer) then$new$);
 source:=replace(source,$old$  if not found or l.expires<=clock_timestamp() then raise exception 'Convite inválido, expirado ou já utilizado.'; end if;$old$,$new$  if not found then raise exception 'Convite inválido, expirado ou já utilizado.'; end if;$new$);
 source:=replace(source,$old$  -- Serialize only invitation writers for this trainer. Count after waiting.
  if current_setting('transaction_isolation') not in ('read committed','read uncommitted') then
   raise exception 'Use READ COMMITTED para convites.';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(me::text,34));
  perform mt_coach.require_session();
  perform 1 from public.user_subscriptions where user_id=me and plan_tier='personal' and is_pro
   and (expires_at is null or expires_at>clock_timestamp()) for share;
  if not found then raise exception 'O plano PERSONAL está inativo.'; end if;
  if (select count(*) from mt_coach.links where trainer=me and status='waiting'
      and expires>clock_timestamp() and (op='invite' or id<>l.id))>=100 then
   raise exception 'Cancele um convite pendente antes de criar outro.';
  end if;
  update mt_coach.links set code=default,expires=default where id=l.id;$old$,$new$  update mt_coach.links set code=default,expires=default where id=l.id;$new$);
 source:=replace(source,$old$  -- Serialize only invitation writers for this trainer. Count after waiting.
  if current_setting('transaction_isolation') not in ('read committed','read uncommitted') then
   raise exception 'Use READ COMMITTED para convites.';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(me::text,34));
  perform mt_coach.require_session();
  perform 1 from public.user_subscriptions where user_id=me and plan_tier='personal' and is_pro
   and (expires_at is null or expires_at>clock_timestamp()) for share;
  if not found then raise exception 'O plano PERSONAL está inativo.'; end if;
  if (select count(*) from mt_coach.links where trainer=me and status='waiting'
      and expires>clock_timestamp() and (op='invite' or id<>l.id))>=100 then
   raise exception 'Cancele um convite pendente antes de criar outro.';
  end if;$old$,$new$  if (select count(*) from mt_coach.links where trainer=me and status='waiting' and expires>now())>=100 then raise exception 'Cancele um convite pendente antes de criar outro.';end if;$new$);
 EXECUTE source;
 IF (SELECT encode(sha256(convert_to(prosrc,'UTF8')),'hex') FROM pg_proc WHERE oid=target)
 IS DISTINCT FROM '1dacf25f7366b84d493bcc13a5f569cce542253f13cbde89da92dc52150fcb24' THEN RAISE EXCEPTION 'Patch failed for %',target; END IF;
END $patch$;
COMMIT;
