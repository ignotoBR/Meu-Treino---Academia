-- Run in the disposable fixture only. Identities are generated per run.
DO $$
BEGIN
 IF current_database()<>'treinelo_qa33' OR EXISTS(SELECT FROM auth.users)
 THEN RAISE EXCEPTION 'Expected empty disposable QA33'; END IF;
END $$;
CREATE SCHEMA qa33;
CREATE TABLE qa33.people AS
 SELECT n, gen_random_uuid() AS id, gen_random_uuid() AS sid
 FROM generate_series(1,6) n;
CREATE FUNCTION qa33.uid(i int) RETURNS uuid LANGUAGE sql STABLE
 AS $$ SELECT id FROM qa33.people WHERE n=i $$;
CREATE FUNCTION qa33.claim(i int) RETURNS text LANGUAGE sql STABLE AS $$
 SELECT json_build_object('sub',id,'session_id',sid,'role','authenticated',
   'user_metadata',json_build_object('plan_tier','personal','is_pro',true))::text
 FROM qa33.people WHERE n=i
$$;
INSERT INTO auth.users(id,email,email_confirmed_at)
 SELECT id,n||'@example.invalid',now() FROM qa33.people;
INSERT INTO auth.sessions(id,user_id,not_after)
 SELECT sid,id,now()+interval '1 hour' FROM qa33.people;
UPDATE public.user_subscriptions SET is_pro=true,plan_tier='personal' WHERE user_id=qa33.uid(2);
UPDATE public.user_subscriptions SET is_pro=true,plan_tier='pro' WHERE user_id IN (qa33.uid(4),qa33.uid(5));
UPDATE public.user_subscriptions SET expires_at=now()-interval '1 day' WHERE user_id=qa33.uid(5);
INSERT INTO mt_coach.links(trainer,member,label,coach,goal,freq,status,share,code)
 VALUES(qa33.uid(2),qa33.uid(1),'QA','QA','QA',3,'active',true,null);
INSERT INTO mt_coach.receipts(member,plan_id,link_id)
 SELECT member,gen_random_uuid(),id FROM mt_coach.links;
INSERT INTO public.user_workouts(user_id,data)
 SELECT member,jsonb_build_object('history',jsonb_build_array(jsonb_build_object('item','qa')),
 'workouts',jsonb_build_array(jsonb_build_object('id','a'),jsonb_build_object('id','b'),
 jsonb_build_object('id','c'),jsonb_build_object('id',plan_id,'ptLink',link_id))) FROM mt_coach.receipts;
CREATE TABLE qa33.snapshot AS SELECT user_id,data FROM public.user_workouts;
CREATE FUNCTION qa33.link() RETURNS jsonb LANGUAGE sql STABLE AS $$
 SELECT jsonb_build_object('link',id) FROM mt_coach.links
$$;
CREATE FUNCTION qa33.ids() RETURNS jsonb LANGUAGE sql STABLE AS $$
 SELECT jsonb_build_array('a','b','c',plan_id) FROM mt_coach.receipts
$$;
GRANT USAGE ON SCHEMA qa33 TO authenticated,service_role;
GRANT SELECT ON qa33.people,qa33.snapshot TO authenticated,service_role;
SELECT qa32.assert((SELECT bool_and(NOT has_function_privilege(r,
 'public.workout_ai_checked(uuid,text,uuid,integer,boolean,integer,integer,jsonb)','EXECUTE'))
 FROM unnest(ARRAY['anon','authenticated']) r),'no direct AI');
SELECT qa32.assert((SELECT bool_and(NOT has_function_privilege(r,
 'mt_coach.require_session()','EXECUTE')) FROM unnest(ARRAY['anon','authenticated','service_role']) r),'private session guard');
DO $$
DECLARE rid uuid:=gen_random_uuid(); u uuid:=qa33.uid(1); ids jsonb:=qa33.ids(); x jsonb;
BEGIN
 IF (public.workout_ai_checked(u,'reserve',rid,1,false,0,1,ids)->>'code') IS DISTINCT FROM 'SYNC_REQUIRED'
 OR (public.workout_ai_checked(u,'reserve',rid,1,false,3,1,ids)->>'code') IS DISTINCT FROM 'PLAN_LIMIT'
 OR (public.workout_ai_checked(u,'reserve',rid,1,true,0,1,'[]')->>'code') IS DISTINCT FROM 'SYNC_REQUIRED'
 OR (public.workout_ai_checked(u,'reserve',rid,1,false,2,2,ids)->>'code') IS DISTINCT FROM 'SYNC_REQUIRED'
 THEN RAISE EXCEPTION 'counts';END IF;
 IF EXISTS(SELECT FROM public.user_subscriptions WHERE user_id=u AND (ai_pending_id IS NOT NULL OR ai_last_request IS NOT NULL OR ai_trial_used<>0))
 THEN RAISE EXCEPTION 'side effects';END IF;
 x:=public.workout_ai_checked(u,'reserve',rid,3,true,0,1,ids);
 IF x->>'allowed' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'replace'; END IF;
 IF public.workout_ai_checked(u,'reserve',rid,3,true,0,1,ids)->>'code' IS DISTINCT FROM 'AI_BUSY' THEN RAISE EXCEPTION 'repeat';END IF;
 IF public.workout_ai_checked(u,'complete',rid,3,true,0,1,ids)->>'allowed' IS DISTINCT FROM 'true'
 OR public.workout_ai_checked(u,'complete',rid,3,true,0,1,ids)->>'allowed' IS DISTINCT FROM 'false'
 THEN RAISE EXCEPTION 'settle'; END IF;
 IF (SELECT ai_trial_used FROM public.user_subscriptions WHERE user_id=u)<>1 THEN RAISE EXCEPTION 'credits'; END IF;
 IF public.workout_ai_checked(qa33.uid(5),'reserve',rid,4,false,0,0,'[]')->>'code' IS DISTINCT FROM 'PLAN_LIMIT' THEN RAISE EXCEPTION 'expired'; END IF;
 FOR i IN 2..4 LOOP
   IF i=3 THEN CONTINUE; END IF;
   IF public.workout_ai_checked(qa33.uid(i),'reserve',rid,7,false,0,0,'[]')->>'allowed' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'paid'; END IF;
   PERFORM public.workout_ai_quota(qa33.uid(i),'cancel',rid);
 END LOOP;
 RAISE NOTICE 'PASS: counts replace receipts repeat credits paid expired';
END $$;
SELECT set_config('request.jwt.claims',qa33.claim(1),false) IS NOT NULL;
SET ROLE authenticated;
DO $$
BEGIN
 BEGIN
  UPDATE public.user_workouts SET data=jsonb_set(data,'{workouts}',(data->'workouts')||'[{"id":"extra"}]') WHERE user_id=auth.uid();
  RAISE EXCEPTION 'limit failure';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE '%FREE%' THEN RAISE; END IF; END;
 BEGIN
  UPDATE public.user_workouts SET data=jsonb_set(data,'{workouts}','{}') WHERE user_id=auth.uid();
  RAISE EXCEPTION 'bad shape';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Invalid workouts' THEN RAISE; END IF; END;
END $$;
RESET ROLE;
SELECT qa32.assert((SELECT data FROM public.user_workouts WHERE user_id=qa33.uid(1))=(SELECT data FROM qa33.snapshot),'persisted after denial');
SELECT set_config('qa33.link',qa33.link()::text,false) IS NOT NULL;
SELECT set_config('request.jwt.claims',qa33.claim(2),false) IS NOT NULL;
SET ROLE authenticated;
SELECT qa32.assert(public.mt_personal('progress',current_setting('qa33.link')::jsonb) IS NOT NULL,'active progress');
SELECT qa32.assert(public.mt_personal_count()=0,'active count');
SELECT qa32.assert(public.mt_activity('sessions',current_setting('qa33.link')::jsonb) IS NOT NULL,'active activity');
RESET ROLE;
SELECT set_config('request.jwt.claims',qa33.claim(3),false) IS NOT NULL;
SET ROLE authenticated;
DO $$
BEGIN
 BEGIN PERFORM public.mt_personal('progress',current_setting('qa33.link')::jsonb);RAISE EXCEPTION 'unexpected';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'Vínculo%' THEN RAISE;END IF;END;
 BEGIN PERFORM public.mt_activity('sessions',current_setting('qa33.link')::jsonb);RAISE EXCEPTION 'unexpected';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'Atualize%' THEN RAISE;END IF;END;
END $$;
RESET ROLE;
SELECT qa32.assert((SELECT count(*)=1 AND bool_and(status='active') FROM mt_coach.links),'unrelated denied');
CREATE FUNCTION qa33.denied() RETURNS void LANGUAGE plpgsql AS $$
BEGIN
 BEGIN PERFORM public.mt_personal('invite','{"name":"QA","coach":"QA","goal":"QA","freq":3}');RAISE EXCEPTION 'invite';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.mt_activity('sessions',current_setting('qa33.link')::jsonb);RAISE EXCEPTION 'sessions';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.mt_personal_count();RAISE EXCEPTION 'inbox';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
BEGIN;
SELECT set_config('request.jwt.claims',qa33.claim(2),true) IS NOT NULL;
UPDATE auth.sessions SET not_after=now()-interval '1 minute' WHERE user_id=qa33.uid(2);
SET LOCAL ROLE authenticated;
SELECT qa33.denied();
RESET ROLE;
DELETE FROM auth.sessions WHERE user_id=qa33.uid(2);
SET LOCAL ROLE authenticated;
SELECT qa33.denied();
SET LOCAL request.jwt.claims='{}';
SELECT qa33.denied();
RESET ROLE;
SELECT set_config('request.jwt.claims',jsonb_set(qa33.claim(2)::jsonb,'{session_id}',to_jsonb((qa33.claim(1)::jsonb)->>'session_id'))::text,true) IS NOT NULL;
SET LOCAL ROLE authenticated;
SELECT qa33.denied();
RESET ROLE;
SELECT qa32.assert((SELECT count(*)=1 FROM mt_coach.links),'session denials no writes');
ROLLBACK;
