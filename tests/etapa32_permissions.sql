-- QA ONLY. Synthetic identities; auth.uid()/auth.jwt() shim in private fixture.
-- Run after applying etapa32_permissions.sql; run a separate baseline/rollback snapshot.
-- Fail fast in psql with -v ON_ERROR_STOP=1. No real JWT, API key or production data.
SELECT qa32.assert(current_setting('treinelo.qa.stage32',true)='isolated-fictitious','QA guard');

SELECT qa32.assert((SELECT count(*) FROM qa32.baseline)=22 AND (SELECT count(*) FROM qa32.baseline_tables)=10 AND (SELECT count(*) FROM qa32.baseline_triggers)=4,'SQL01 inventory 22/10/4');

SELECT qa32.assert(NOT EXISTS (SELECT 1 FROM pg_proc p JOIN qa32.baseline b ON b.oid=p.oid WHERE b.proname IN ('handle_new_user_subscription','set_subscription_updated_at') AND (p.proowner<>b.proowner OR p.prosecdef<>b.prosecdef OR EXISTS(SELECT 1 FROM unnest(ARRAY['anon','authenticated','service_role']) r WHERE has_function_privilege(r,p.oid,'EXECUTE')) OR NOT has_function_privilege('postgres',p.oid,'EXECUTE'))),'SQL02 internal trigger EXECUTE restricted owner retained');

SELECT qa32.assert((SELECT proconfig FROM pg_proc WHERE oid='public.set_subscription_updated_at()'::regprocedure)=ARRAY['search_path=""']::text[],'SQL03 fixed search_path');

SELECT qa32.assert(NOT EXISTS (SELECT 1 FROM qa32.baseline b JOIN pg_proc p ON p.oid=b.oid WHERE b.proname NOT IN ('handle_new_user_subscription','set_subscription_updated_at') AND (pg_get_functiondef(p.oid)<>b.definition OR p.proacl IS DISTINCT FROM b.proacl OR p.proowner<>b.proowner)),'SQL04 other 20 functions unchanged');

SELECT qa32.assert(NOT EXISTS ((SELECT * FROM qa32.table_state EXCEPT SELECT * FROM qa32.baseline_tables) UNION ALL (SELECT * FROM qa32.baseline_tables EXCEPT SELECT * FROM qa32.table_state)) AND NOT EXISTS ((SELECT * FROM qa32.trigger_state EXCEPT SELECT * FROM qa32.baseline_triggers) UNION ALL (SELECT * FROM qa32.baseline_triggers EXCEPT SELECT * FROM qa32.trigger_state)),'SQL05 ACL/RLS/policies and 4 triggers unchanged');

CREATE ROLE qa_signup_writer NOLOGIN;

GRANT USAGE ON SCHEMA auth TO qa_signup_writer;

GRANT INSERT ON auth.users TO qa_signup_writer;

SET ROLE qa_signup_writer;

INSERT INTO auth.users(id,email,email_confirmed_at) VALUES
('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','admin@example.invalid',now()),
('11111111-1111-4111-8111-111111111111','a@example.invalid',now()),
('22222222-2222-4222-8222-222222222222','b@example.invalid',now()),
('33333333-3333-4333-8333-333333333333','c@example.invalid',now());

RESET ROLE;

SELECT qa32.assert((SELECT count(*) FROM public.user_subscriptions WHERE plan_tier='free' AND NOT is_pro AND plan_source='signup_default')=4,'SQL06 signup writer without EXECUTE creates FREE');

BEGIN;

SET LOCAL ROLE qa_signup_writer;

INSERT INTO auth.users(id,email) VALUES('44444444-4444-4444-8444-444444444444','rollback@example.invalid');

ROLLBACK;

SELECT qa32.assert(NOT EXISTS(SELECT 1 FROM public.user_subscriptions WHERE user_id='44444444-4444-4444-8444-444444444444'),'SQL07 signup rollback atomic');

CREATE FUNCTION qa32.now() RETURNS timestamptz LANGUAGE sql AS $$ SELECT '2000-01-01 UTC'::timestamptz $$;

SET ROLE service_role;

SET search_path=qa32,pg_catalog,public;

UPDATE public.user_subscriptions SET ai_trial_used=1 WHERE user_id='11111111-1111-4111-8111-111111111111';

SELECT qa32.assert((SELECT updated_at > '2020-01-01 UTC' AND ai_trial_used=1 FROM public.user_subscriptions WHERE user_id='11111111-1111-4111-8111-111111111111'),'SQL08 subscription update ignores shadow now()');

SET search_path=public;

RESET ROLE;

INSERT INTO auth.sessions(id,user_id,not_after) VALUES
('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaab','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',now()+interval '1 day'),
('11111111-1111-4111-8111-111111111112','11111111-1111-4111-8111-111111111111',now()+interval '1 day');

INSERT INTO public.user_workouts(user_id,data) VALUES ('11111111-1111-4111-8111-111111111111','{"workouts":[],"history":[]}'),('22222222-2222-4222-8222-222222222222','{"workouts":[],"history":[]}');

SET ROLE anon;

SET request.jwt.claims='{}';

DO $$ BEGIN
 BEGIN PERFORM * FROM treinelo_admin.promotions; RAISE EXCEPTION 'unexpected direct select'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN INSERT INTO treinelo_admin.promotions(actor,recipient,tier,starts_at,ends_at) VALUES('11111111-1111-4111-8111-111111111111','22222222-2222-4222-8222-222222222222','pro',now(),now()); RAISE EXCEPTION 'unexpected insert'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RAISE NOTICE 'PASS: SQL09 anon promotions read/write denied';
END $$;

DO $$ BEGIN
 BEGIN PERFORM public.treinelo_admin_access(); RAISE EXCEPTION 'unexpected access'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.treinelo_admin_report(30,0); RAISE EXCEPTION 'unexpected report'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.treinelo_grant_trial('a@example.invalid','pro',10); RAISE EXCEPTION 'unexpected grant'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.workout_ai_quota('11111111-1111-4111-8111-111111111111','reserve',gen_random_uuid()); RAISE EXCEPTION 'unexpected quota'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.mt_personal('list','{}'); RAISE EXCEPTION 'unexpected personal'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.handle_new_user_subscription(); RAISE EXCEPTION 'unexpected trigger'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RAISE NOTICE 'PASS: SEC19-SQL six protected RPCs/trigger denied as anon (HTTP pending)';
END $$;

RESET ROLE;

SET ROLE authenticated;

SET request.jwt.claims='{"sub":"11111111-1111-4111-8111-111111111111","session_id":"11111111-1111-4111-8111-111111111112","role":"authenticated"}';

SELECT qa32.assert(row_security_active('public.user_workouts') AND row_security_active('public.user_subscriptions') AND row_security_active('treinelo_admin.promotions'),'SQL10A RLS genuinely active');

SELECT qa32.assert(NOT public.treinelo_admin_access(),'SQL10 non-admin false');

DO $$ BEGIN
 BEGIN PERFORM * FROM treinelo_admin.promotions; RAISE EXCEPTION 'unexpected select'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN UPDATE treinelo_admin.promotions SET tier='personal'; RAISE EXCEPTION 'unexpected update'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN DELETE FROM treinelo_admin.promotions; RAISE EXCEPTION 'unexpected delete'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN INSERT INTO treinelo_admin.promotions(actor,recipient,tier,starts_at,ends_at) VALUES(auth.uid(),auth.uid(),'pro',now(),now()); RAISE EXCEPTION 'unexpected insert'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.treinelo_admin_report(30,0); RAISE EXCEPTION 'unexpected report'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM treinelo_admin.report(30,0); RAISE EXCEPTION 'unexpected internal report'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RAISE NOTICE 'PASS: SQL11 non-admin direct CRUD and reports denied';
END $$;

DO $$ DECLARE n integer;
BEGIN
 UPDATE public.user_subscriptions SET plan_tier='personal',is_pro=true WHERE user_id=auth.uid();
 GET DIAGNOSTICS n=ROW_COUNT; IF n<>0 THEN RAISE EXCEPTION 'subscription update performed'; END IF;
 BEGIN INSERT INTO public.user_subscriptions(user_id,plan_tier,is_pro) VALUES(auth.uid(),'pro',true); RAISE EXCEPTION 'unexpected insert'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.treinelo_grant_trial('a@example.invalid','pro',10); RAISE EXCEPTION 'unexpected grant'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM treinelo_admin.grant_trial('a@example.invalid','personal',10); RAISE EXCEPTION 'unexpected internal grant'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.consume_ai_trial(auth.uid()); RAISE EXCEPTION 'unexpected quota'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 SET LOCAL request.jwt.claims='{"sub":"11111111-1111-4111-8111-111111111111","session_id":"11111111-1111-4111-8111-111111111112","role":"authenticated","user_metadata":{"plan_tier":"personal","is_pro":true}}';
 IF public.treinelo_admin_access() THEN RAISE EXCEPTION 'metadata elevation'; END IF;
 RAISE NOTICE 'PASS: SEC15-SQL elevation rejected (table, RPC and forged metadata)';
END $$;

SELECT qa32.assert((SELECT count(*) FROM public.user_workouts)=1 AND (SELECT count(*) FROM public.user_subscriptions)=1 AND NOT EXISTS(SELECT 1 FROM public.user_workouts WHERE user_id='22222222-2222-4222-8222-222222222222'),'SEC16-SQL own only');

DO $$ DECLARE n integer; BEGIN
 UPDATE public.user_workouts SET data='{"changed":true}' WHERE user_id='22222222-2222-4222-8222-222222222222'; GET DIAGNOSTICS n=ROW_COUNT; IF n<>0 THEN RAISE EXCEPTION 'cross update'; END IF;
 DELETE FROM public.user_workouts WHERE user_id='22222222-2222-4222-8222-222222222222'; GET DIAGNOSTICS n=ROW_COUNT; IF n<>0 THEN RAISE EXCEPTION 'cross delete'; END IF;
 BEGIN UPDATE public.user_workouts SET user_id='33333333-3333-4333-8333-333333333333' WHERE user_id=auth.uid(); RAISE EXCEPTION 'unexpected reassignment'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RAISE NOTICE 'PASS: SEC17-SQL cross update/delete and reassignment blocked';
END $$;

RESET ROLE;

SELECT qa32.assert((SELECT count(*) FROM public.user_workouts)=2 AND (SELECT data FROM public.user_workouts WHERE user_id='22222222-2222-4222-8222-222222222222')='{"workouts":[],"history":[]}'::jsonb AND (SELECT plan_tier FROM public.user_subscriptions WHERE user_id='11111111-1111-4111-8111-111111111111')='free' AND NOT EXISTS(SELECT 1 FROM treinelo_admin.promotions),'SQL12 denied attempts no side effects');

SET ROLE authenticated;

SET request.jwt.claims='{"sub":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa","session_id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaab","role":"authenticated"}';

SELECT qa32.assert(public.treinelo_admin_access() AND jsonb_typeof(public.treinelo_admin_report(30,0))='object','SQL13 authorized admin report');

DO $$ BEGIN
 BEGIN PERFORM * FROM treinelo_admin.promotions; RAISE EXCEPTION 'unexpected direct admin select'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RAISE NOTICE 'PASS: SQL14 admin direct table denied (RPC only)';
END $$;

SELECT qa32.assert(public.treinelo_grant_trial('b@example.invalid','pro',10)>now(),'SQL15 admin PRO legitimate');

SELECT qa32.assert(public.treinelo_grant_trial('c@example.invalid','personal',10)>now(),'SQL16 admin PERSONAL legitimate');

DO $$ BEGIN
 BEGIN PERFORM public.treinelo_grant_trial('b@example.invalid','personal',10); RAISE EXCEPTION 'unexpected overwrite'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'ACTIVE_PLAN' THEN RAISE; END IF; END;
 RAISE NOTICE 'PASS: SQL17 existing active plan protected';
END $$;

RESET ROLE;

SELECT qa32.assert((SELECT count(*) FROM treinelo_admin.promotions)=2 AND (SELECT plan_tier FROM public.user_subscriptions WHERE user_id='22222222-2222-4222-8222-222222222222')='pro' AND (SELECT plan_tier FROM public.user_subscriptions WHERE user_id='33333333-3333-4333-8333-333333333333')='personal','SQL18 promotion audit atomic');

DELETE FROM auth.sessions WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaab';

SET ROLE authenticated;

SELECT qa32.assert(NOT public.treinelo_admin_access(),'SQL19 admin session absent despite claims');

DO $$ BEGIN
 BEGIN PERFORM public.treinelo_admin_report(30,0); RAISE EXCEPTION 'unexpected report'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.treinelo_grant_trial('a@example.invalid','pro',10); RAISE EXCEPTION 'unexpected grant'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RAISE NOTICE 'PASS: SQL20 admin RPCs revoked session denied';
END $$;

RESET ROLE;

RESET request.jwt.claims;

SELECT qa32.assert((SELECT count(*) FROM treinelo_admin.promotions)=2,'SQL21 no revoked-session side effects');

INSERT INTO mt_coach.links(id,trainer,member,label,coach,goal,freq,status,share,code)
VALUES('66666666-6666-4666-8666-666666666666','33333333-3333-4333-8333-333333333333','22222222-2222-4222-8222-222222222222','QA aluno','QA personal','QA',3,'active',true,null);

SET ROLE authenticated;

SET request.jwt.claims='{"sub":"33333333-3333-4333-8333-333333333333","role":"authenticated"}';

SELECT qa32.assert(public.mt_personal('progress','{"link":"66666666-6666-4666-8666-666666666666"}') IS NOT NULL,'SEC18-SQL active shared link access');

SET request.jwt.claims='{"sub":"22222222-2222-4222-8222-222222222222","role":"authenticated"}';

SELECT public.mt_personal('leave','{"link":"66666666-6666-4666-8666-666666666666"}');

SET request.jwt.claims='{"sub":"33333333-3333-4333-8333-333333333333","role":"authenticated"}';

DO $$ BEGIN
 BEGIN PERFORM public.mt_personal('progress','{"link":"66666666-6666-4666-8666-666666666666"}'); RAISE EXCEPTION 'unexpected closed link access'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Vínculo indisponível. Atualize a lista.' THEN RAISE; END IF; END;
 RAISE NOTICE 'PASS: SEC18-SQL closed link rejects progress';
END $$;

RESET ROLE;

RESET request.jwt.claims;

SET ROLE service_role;

DO $$ BEGIN
 BEGIN PERFORM * FROM treinelo_admin.promotions; RAISE EXCEPTION 'unexpected service direct access'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RAISE NOTICE 'PASS: SQL22 service_role without private schema grant denied';
END $$;

RESET ROLE;

SET search_path=public;
