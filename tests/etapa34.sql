-- Disposable QA33 after tests/etapa33.sql (initial data) and etapa34.sql.
-- Requires psql ON_ERROR_STOP. All test data rolls back.
BEGIN;
DO $$ BEGIN
 IF current_database()<>'treinelo_qa33' OR (SELECT count(*) FROM qa33.people)<>6
 THEN RAISE EXCEPTION 'Expected synthetic fixture'; END IF;
END $$;
SELECT set_config('qa33.link',(SELECT jsonb_build_object('link',link_id)::text FROM mt_coach.receipts),true) IS NOT NULL;
INSERT INTO mt_coach.plans(id,link,live) SELECT plan_id,link_id,'{}' FROM mt_coach.receipts;
UPDATE public.user_workouts SET data=jsonb_set(data,'{history}',(
 SELECT jsonb_agg(jsonb_build_object('id','row'||i,'ptLink',link_id,'workoutId',plan_id,
  'date',case when i<=8 then now() else '2024-02-10 12:00Z'::timestamptz end,
  'workoutName',case when i=208 then 'Treino Único' else 'Treino A' end,
  'completedSets',2,'totalVolume',30,'exercises','[{"name":"Flexão"}]'::jsonb) order by i)
 FROM mt_coach.receipts, generate_series(1,208) i)) WHERE user_id=qa33.uid(1);
INSERT INTO mt_coach.feedback(link,plan_id,session_id,session_date,rating,message)
 SELECT link_id,plan_id,'row208',data->'history'->207->>'date','Fácil','Ótimo'
 FROM mt_coach.receipts,public.user_workouts;
SELECT set_config('request.jwt.claims',qa33.claim(2),true) IS NOT NULL;
SET LOCAL ROLE authenticated;
DO $$
DECLARE a jsonb:=current_setting('qa33.link')::jsonb||'{"version":2}'::jsonb;
 b jsonb; ids text[]:='{}'; item jsonb;
BEGIN
 FOR i IN 0..41 LOOP
  b:=public.mt_activity('sessions',a||jsonb_build_object('page',i));
  IF (b->>'total')::int<>208 OR jsonb_array_length(b->'items')<> (case when i=41 then 3 else 5 end)
   OR (b->'week'->0->>'n')::int<>8 THEN RAISE EXCEPTION 'page %',i; END IF;
  ids:=ids||array(select v->>'id' from jsonb_array_elements(b->'items') v);
 END LOOP;
 IF (SELECT count(distinct id) FROM unnest(ids) id)<>208 THEN RAISE EXCEPTION 'unstable pages'; END IF;
 IF public.mt_activity('sessions',a||'{"month":"2024-02","query":"flexao"}') ->>'total'<>'200'
 OR public.mt_activity('sessions',a||'{"messages":true,"query":"otimo"}')->>'total'<>'1'
 OR public.mt_activity('sessions',a||'{"query":"nada"}')->>'total'<>'0'
 OR public.mt_activity('sessions',a||'{"page":999}')->>'page'<>'41'
 THEN RAISE EXCEPTION 'filters'; END IF;
 item:=public.mt_activity('sessions',a||'{"query":"unico"}')->'items'->0;
 b:=public.mt_activity('sessions',a||jsonb_build_object('focus',item));
 IF NOT (b->'items' @> jsonb_build_array(item)) THEN RAISE EXCEPTION 'focus'; END IF;
 BEGIN PERFORM public.mt_activity('sessions',a||'{"page":-1}');RAISE EXCEPTION 'negative page';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'Filtros%' THEN RAISE;END IF;END;
 RAISE NOTICE 'PASS 208/42 distinct, ties, week, focus, month, search, messages, bounds';
END $$;
-- Revision and authorization are evaluated anew for each page.
SELECT set_config('qa33.rev',(public.mt_activity('sessions',current_setting('qa33.link')::jsonb||'{"version":2}')->>'revision'),true) IS NOT NULL;
RESET ROLE;
UPDATE public.user_workouts SET data=jsonb_set(data,'{history}',
 jsonb_build_array((data->'history'->0)||'{"id":"new"}'::jsonb)||(data->'history'))
 WHERE user_id=qa33.uid(1);
SET LOCAL ROLE authenticated;
SELECT qa32.assert(public.mt_activity('sessions',current_setting('qa33.link')::jsonb||'{"version":2,"page":1}')->>'revision'<>current_setting('qa33.rev'),'revision changed');
RESET ROLE;
SELECT set_config('request.jwt.claims',qa33.claim(1),true) IS NOT NULL;
SET LOCAL ROLE authenticated;
SELECT qa32.assert(public.mt_activity('sessions',current_setting('qa33.link')::jsonb||'{"version":2,"messages":true}')->>'total'='1','member feedback');
RESET ROLE;
SAVEPOINT before_close;
UPDATE mt_coach.links SET status='closed',share=false WHERE member=qa33.uid(1);
SET LOCAL ROLE authenticated;
DO $$ BEGIN
 BEGIN PERFORM public.mt_activity('sessions',current_setting('qa33.link')::jsonb||'{"version":2,"page":1}');
 RAISE EXCEPTION 'closed'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'Atualize%' THEN RAISE;END IF;END;
END $$;
ROLLBACK TO before_close;
SELECT set_config('request.jwt.claims',qa33.claim(6),true) IS NOT NULL;
SET LOCAL ROLE authenticated;
DO $$ BEGIN
 BEGIN PERFORM public.mt_activity('sessions',current_setting('qa33.link')::jsonb||'{"version":2,"page":1}');
 RAISE EXCEPTION 'third party'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'Atualize%' THEN RAISE; END IF;END;
 BEGIN PERFORM public.mt_personal('leave',current_setting('qa33.link')::jsonb);
 RAISE EXCEPTION 'foreign link'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'Vínculo%' THEN RAISE; END IF;END;
END $$;
RESET ROLE;
SELECT set_config('request.jwt.claims',qa33.claim(2),true) IS NOT NULL;
UPDATE auth.sessions SET not_after=now()-interval '1 minute' WHERE user_id=qa33.uid(2);
SET LOCAL ROLE authenticated;
DO $$ BEGIN
 BEGIN PERFORM public.mt_activity('sessions',current_setting('qa33.link')::jsonb||'{"version":2,"page":1}');
 RAISE EXCEPTION 'expired'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;
UPDATE auth.sessions SET not_after=now()+interval '1 hour' WHERE user_id=qa33.uid(2);
DO $$
DECLARE action int; invite jsonb:='{"name":"QA","coach":"QA","goal":"QA","freq":3}';
 a jsonb; b jsonb; c jsonb;
BEGIN
 FOR action IN 1..4 LOOP
  PERFORM set_config('request.jwt.claims',qa33.claim(2),true);
  a:=public.mt_personal('invite',invite);
  b:=jsonb_build_object('link',a->>'id');
  SELECT jsonb_build_object('code',code) INTO c FROM mt_coach.links WHERE id=(a->>'id')::uuid;
  PERFORM public.mt_personal('renew',b);
  IF EXISTS(SELECT FROM mt_coach.links WHERE code=c->>'code') THEN RAISE EXCEPTION 'old code';END IF;
  SELECT jsonb_build_object('code',code) INTO c FROM mt_coach.links WHERE id=(a->>'id')::uuid;
  IF action=1 THEN PERFORM public.mt_personal('leave',b);
  ELSE
   PERFORM set_config('request.jwt.claims',qa33.claim(6),true);
   PERFORM public.mt_personal('lookup',c);
   IF action=2 THEN PERFORM public.mt_personal('decline',c);
   ELSE
    PERFORM public.mt_personal('join',c);
    IF action=3 THEN PERFORM public.mt_personal('leave',b); END IF;
   END IF;
  END IF;
  BEGIN PERFORM public.mt_personal('join',c);RAISE EXCEPTION 'replay';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'Convite inválido%' THEN RAISE;END IF;END;
 END LOOP;
 IF (SELECT count(*) FROM mt_coach.links WHERE member=qa33.uid(6) AND status='active')<>1
 OR (SELECT count(*) FROM mt_coach.links WHERE status='closed')<>3
 THEN RAISE EXCEPTION 'restore'; END IF;
 RAISE NOTICE 'PASS lifecycle, replay, history, rejoin, authorization';
END $$;
SELECT qa32.assert((SELECT data->'workouts' FROM public.user_workouts)=(SELECT data->'workouts' FROM qa33.snapshot),'workouts intact');
ROLLBACK;
