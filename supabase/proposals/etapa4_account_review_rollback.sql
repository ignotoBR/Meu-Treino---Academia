-- QA only. Revert the client entry point before removing the new RPC.
BEGIN;
DROP FUNCTION public.treinelo_account_review() RESTRICT;
COMMIT;
