-- QA only. Compensating rollback after commit. No DROP or CASCADE.
-- Restores original effective grants and search_path, with explicit ACL
-- instead of the original NULL ACL. Before COMMIT use ROLLBACK for exact ACL.
BEGIN;
DO $guard$
BEGIN
 IF current_database() <> 'treinelo_qa32' OR current_setting('treinelo.qa.stage32',true) IS DISTINCT FROM 'isolated-fictitious'
 THEN RAISE EXCEPTION 'QA only'; END IF;
 IF (SELECT count(*) FROM pg_proc p JOIN qa32.baseline b USING(oid)
 WHERE p.oid IN ('public.handle_new_user_subscription()'::regprocedure,'public.set_subscription_updated_at()'::regprocedure)
 AND p.proowner=b.proowner AND p.prosecdef=b.prosecdef AND p.prorettype='trigger'::regtype
 AND p.prosrc=(SELECT s.prosrc FROM qa32.source_snapshot s WHERE s.oid=p.oid)) <> 2 THEN RAISE EXCEPTION 'Unexpected definition'; END IF;
END $guard$;

DO $qa$
BEGIN
  IF current_setting('treinelo.qa.stage32', true) IS DISTINCT FROM 'isolated-fictitious' THEN
    RAISE EXCEPTION 'QA32 guard: isolated test database required';
  END IF;
  IF (SELECT count(*) FROM pg_proc
      WHERE oid IN ('public.handle_new_user_subscription()'::regprocedure,
                    'public.set_subscription_updated_at()'::regprocedure)
      AND proowner = 'postgres'::regrole AND prorettype = 'trigger'::regtype) <> 2
    OR (SELECT proconfig FROM pg_proc WHERE oid = 'public.set_subscription_updated_at()'::regprocedure)
       IS DISTINCT FROM ARRAY['search_path=""']::text[]
    OR EXISTS (
      SELECT 1 FROM (VALUES ('anon'), ('authenticated'), ('service_role')) r(role)
      CROSS JOIN (VALUES ('public.handle_new_user_subscription()'), ('public.set_subscription_updated_at()')) f(signature)
      WHERE has_function_privilege(r.role, f.signature, 'EXECUTE')
    )
  THEN RAISE EXCEPTION 'QA32 guard: corrected baseline not found'; END IF;
END
$qa$;

ALTER FUNCTION public.set_subscription_updated_at() RESET search_path;

GRANT EXECUTE ON FUNCTION public.handle_new_user_subscription() TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.set_subscription_updated_at() TO PUBLIC;

SELECT qa32.assert((SELECT count(*)=22 FROM qa32.baseline b JOIN pg_proc p USING(oid)
 WHERE b.definition=pg_get_functiondef(b.oid) AND p.proowner=b.proowner AND b.effective =
 (SELECT jsonb_agg(has_function_privilege(r,p.oid,'EXECUTE') ORDER BY r)
 FROM unnest(ARRAY['anon','authenticated','service_role','postgres']) r)), 'restore-22');
COMMIT;
