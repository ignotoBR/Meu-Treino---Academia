-- QA only. Compensating rollback after COMMIT; no DROP or CASCADE.
-- Restores original effective grants and search_path, with explicit ACL
-- instead of the original NULL ACL. Before COMMIT use ROLLBACK for exact ACL.
BEGIN;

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

COMMIT;
