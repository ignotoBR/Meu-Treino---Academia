-- QA only, after the synthetic fixture of tests/etapa33.sql lines 1-41.
-- NO data change persists. The auth.sessions stub has no cascade.
BEGIN;
DO $$ BEGIN
 IF current_database()<>'treinelo_qa33' OR (SELECT count(*) FROM qa33.people)<>6
    OR EXISTS(SELECT id FROM auth.users EXCEPT SELECT id FROM qa33.people)
 THEN RAISE EXCEPTION 'Synthetic QA only'; END IF;
END $$;
SELECT qa32.assert(NOT has_function_privilege('anon','public.treinelo_account_review()','EXECUTE'),'anon denied');
SELECT set_config('request.jwt.claims',qa33.claim(1),true) IS NOT NULL;
SET LOCAL ROLE authenticated;
SELECT qa32.assert(public.treinelo_account_review() @>
 '{"reviewOnly":true,"relationships":1,"workouts":4,"receipts":1}'::jsonb,'member scope');
RESET ROLE;
SAVEPOINT revocation;
DELETE FROM auth.sessions WHERE user_id=qa33.uid(1);
SET LOCAL ROLE authenticated;
DO $$ BEGIN
 BEGIN PERFORM public.treinelo_account_review(); RAISE EXCEPTION 'invalid session accepted';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
ROLLBACK TO revocation;
-- Simulate the historical foreign keys, not an Auth admin endpoint.
CREATE TEMP TABLE saved AS SELECT user_id,data FROM public.user_workouts;
-- A failed step must roll back the whole local transaction, not leave
-- a partially removed user. No Auth admin request is issued here.
DO $$
BEGIN
 BEGIN
  DELETE FROM auth.sessions WHERE user_id=qa33.uid(2);
  DELETE FROM auth.users WHERE id=qa33.uid(2);
  RAISE EXCEPTION 'QA interruption' USING ERRCODE='QA004';
 EXCEPTION WHEN SQLSTATE 'QA004' THEN NULL;
 END;
END $$;
SELECT qa32.assert(EXISTS(SELECT FROM auth.sessions WHERE user_id=qa33.uid(2))
 AND EXISTS(SELECT FROM auth.users WHERE id=qa33.uid(2))
 AND EXISTS(SELECT FROM mt_coach.links WHERE trainer=qa33.uid(2))
 AND EXISTS(SELECT FROM mt_coach.feedback)
 AND NOT EXISTS(TABLE saved EXCEPT SELECT user_id,data FROM public.user_workouts),'interruption restored');
SAVEPOINT before_teacher;
DELETE FROM auth.sessions WHERE user_id=qa33.uid(2);
DELETE FROM auth.users WHERE id=qa33.uid(2);
WITH repeated AS (DELETE FROM auth.users WHERE id=qa33.uid(2) RETURNING id)
SELECT qa32.assert(NOT EXISTS(SELECT FROM repeated),'duplicate affected zero');
SELECT qa32.assert(NOT EXISTS(SELECT FROM mt_coach.links)
 AND NOT EXISTS(SELECT FROM mt_coach.plans) AND NOT EXISTS(SELECT FROM mt_coach.feedback)
 AND (SELECT count(*)=1 FROM mt_coach.receipts)
 AND NOT EXISTS(TABLE saved EXCEPT SELECT user_id,data FROM public.user_workouts)
 AND NOT EXISTS(SELECT user_id,data FROM public.user_workouts EXCEPT TABLE saved),'trainer cascade, member copy intact');
ROLLBACK TO before_teacher;
SAVEPOINT before_member;
DELETE FROM auth.sessions WHERE user_id=qa33.uid(1);
DELETE FROM auth.users WHERE id=qa33.uid(1);
SELECT qa32.assert(NOT EXISTS(SELECT FROM public.user_workouts WHERE user_id=qa33.uid(1))
 AND NOT EXISTS(SELECT FROM public.user_subscriptions WHERE user_id=qa33.uid(1))
 AND NOT EXISTS(SELECT FROM mt_coach.receipts)
 AND EXISTS(SELECT FROM public.user_subscriptions WHERE user_id=qa33.uid(2) AND plan_tier='personal'),
 'member cascade, trainer subscription intact');
ROLLBACK TO before_member;
SELECT qa32.assert((SELECT count(*)=6 FROM auth.users) AND (SELECT count(*)=6 FROM auth.sessions)
 AND (SELECT count(*)=1 FROM mt_coach.links) AND NOT EXISTS(TABLE saved EXCEPT SELECT user_id,data FROM public.user_workouts),'restored');
ROLLBACK;
