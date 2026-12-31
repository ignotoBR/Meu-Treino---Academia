-- QA only. Read-only assessment. No request, cancellation or deletion.
BEGIN;
CREATE FUNCTION public.treinelo_account_review()
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = ''
AS $review$
DECLARE
  me uuid := auth.uid();
  profile jsonb;
BEGIN
  PERFORM mt_coach.require_session();
  SELECT data INTO profile FROM public.user_workouts WHERE user_id=me;
  RETURN jsonb_build_object(
    'subject', me,
    'workouts', CASE WHEN jsonb_typeof(profile->'workouts')='array'
                     THEN jsonb_array_length(profile->'workouts') ELSE NULL END,
    'history', CASE WHEN jsonb_typeof(profile->'history')='array'
                    THEN jsonb_array_length(profile->'history') ELSE NULL END,
    'relationships', (SELECT count(*) FROM mt_coach.links
                      WHERE (trainer=me OR member=me) AND status='active'),
    'receipts', (SELECT count(*) FROM mt_coach.receipts WHERE member=me),
    'reviewOnly', true
  );
END;
$review$;
REVOKE ALL ON FUNCTION public.treinelo_account_review() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.treinelo_account_review() TO authenticated;
COMMIT;
