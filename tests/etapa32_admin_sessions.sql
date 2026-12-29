-- QA only. Fresh synthetic fixture, before the main functional test.
-- The operator supplies the synthetic admin via the session setting.
BEGIN;
DO $guard$
BEGIN
  IF current_database() <> 'treinelo_qa32'
     OR current_setting('treinelo.qa.stage32', true) IS DISTINCT FROM 'isolated-fictitious'
     OR nullif(current_setting('qa32.test_admin', true), '') IS NULL
     OR EXISTS (SELECT FROM auth.users)
     OR EXISTS (SELECT FROM auth.sessions)
     OR EXISTS (SELECT FROM treinelo_admin.promotions)
  THEN RAISE EXCEPTION 'Expected empty QA fixture and synthetic admin'; END IF;
END
$guard$;

INSERT INTO auth.users(id,email,email_confirmed_at)
VALUES (current_setting('qa32.test_admin')::uuid,'session-test@example.invalid',now());
INSERT INTO auth.sessions(id,user_id,not_after)
VALUES (gen_random_uuid(),current_setting('qa32.test_admin')::uuid,now()+interval '1 hour');

DO $claims$
BEGIN
  PERFORM set_config('request.jwt.claims',
    (SELECT json_build_object('sub',user_id,'session_id',id,'role','authenticated')::text
     FROM auth.sessions),true);
END
$claims$;
SET LOCAL ROLE authenticated;
SELECT qa32.assert(public.treinelo_admin_access(), 'SEC08 valid session');

SAVEPOINT invalid_session;
SET LOCAL request.jwt.claims = '{}';
SELECT qa32.assert(NOT public.treinelo_admin_access(), 'SEC08 absent claims');
DO $invalid$
BEGIN
  PERFORM set_config('request.jwt.claims',json_build_object(
    'sub',current_setting('qa32.test_admin'),'role','authenticated',
    'session_id',gen_random_uuid())::text,true);
  IF public.treinelo_admin_access() IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'Invalid session accepted';
  END IF;
  BEGIN
    PERFORM public.treinelo_admin_report(30,0);
    RAISE EXCEPTION 'Invalid session received report';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  RAISE NOTICE 'PASS: SEC08 invalid session';
END
$invalid$;
ROLLBACK TO invalid_session;
RESET ROLE;
UPDATE auth.sessions SET not_after=now()-interval '1 minute';
SET LOCAL ROLE authenticated;
SELECT qa32.assert(NOT public.treinelo_admin_access(),'SEC08 expired session');
DO $expired$
BEGIN
  BEGIN
    PERFORM public.treinelo_admin_report(30,0);
    RAISE EXCEPTION 'Expired session received report';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  RAISE NOTICE 'PASS: SEC08 expired report denied';
END
$expired$;
RESET ROLE;
SELECT qa32.assert(NOT EXISTS (SELECT FROM treinelo_admin.promotions),'SEC08 no promotions');
ROLLBACK;
