-- QA only; not an automatic migration. Execute in a single transaction.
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
  IF (SELECT count(*) FROM pg_proc p
      WHERE p.oid IN ('public.handle_new_user_subscription()'::regprocedure,
                      'public.set_subscription_updated_at()'::regprocedure)
        AND p.proowner = 'postgres'::regrole AND NOT EXISTS (
 SELECT 1 FROM (
 (SELECT * FROM aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) EXCEPT SELECT * FROM aclexplode(acldefault('f',p.proowner)))
 UNION ALL
 (SELECT * FROM aclexplode(acldefault('f',p.proowner)) EXCEPT SELECT * FROM aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))))
 ) diff
)
        AND p.prorettype = 'trigger'::regtype) <> 2
     OR (SELECT proconfig FROM pg_proc WHERE oid = 'public.set_subscription_updated_at()'::regprocedure) IS NOT NULL
     OR NOT (SELECT prosecdef FROM pg_proc WHERE oid = 'public.handle_new_user_subscription()'::regprocedure)
     OR (SELECT prosecdef FROM pg_proc WHERE oid = 'public.set_subscription_updated_at()'::regprocedure)
     OR (SELECT proconfig FROM pg_proc WHERE oid = 'public.handle_new_user_subscription()'::regprocedure)
        IS DISTINCT FROM ARRAY['search_path=public']::text[]
  THEN RAISE EXCEPTION 'QA32 guard: baseline changed'; END IF;
END
$qa$;

REVOKE EXECUTE ON FUNCTION public.handle_new_user_subscription()
FROM PUBLIC, anon, authenticated, service_role;

REVOKE EXECUTE ON FUNCTION public.set_subscription_updated_at()
FROM PUBLIC, anon, authenticated, service_role;

ALTER FUNCTION public.set_subscription_updated_at() SET search_path = '';

DO $qa$
BEGIN
  IF EXISTS (
    SELECT 1 FROM (VALUES ('anon'), ('authenticated'), ('service_role')) r(role)
    CROSS JOIN (VALUES ('public.handle_new_user_subscription()'), ('public.set_subscription_updated_at()')) f(signature)
    WHERE has_function_privilege(r.role, f.signature, 'EXECUTE')
  ) THEN RAISE EXCEPTION 'QA32: unexpected inherited EXECUTE'; END IF;
END
$qa$;

COMMIT;
