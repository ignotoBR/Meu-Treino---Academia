BEGIN;
SET LOCAL search_path=pg_catalog;
-- SEG-006. Service-only gateway to the original locked AI ledger.
CREATE FUNCTION public.workout_ai_checked(
  p_user_id uuid, p_action text, p_request_id uuid, p_count integer,
  p_replace boolean, p_kept integer, p_received integer, p_ids jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $fn$
DECLARE
  result jsonb;
  plans jsonb;
  own_count int;
  received_count int;
  invalid boolean;
  ids jsonb;
BEGIN
  IF p_action IS NULL OR p_action NOT IN ('reserve','complete','complete_pro')
     OR p_count IS NULL OR p_count NOT BETWEEN 1 AND 7 OR p_replace IS NULL
     OR p_kept IS NULL OR p_received IS NULL OR p_kept < 0 OR p_received < 0
     OR (p_replace AND p_ids IS NULL) THEN
    RAISE EXCEPTION 'INVALID_INPUT';
  END IF;
  -- The existing ledger serializes requests by subscription. A rejection
  -- below aborts this subtransaction, including any credit or reservation.
  BEGIN
    result := public.workout_ai_quota(p_user_id,p_action,p_request_id);
    IF NOT (result->>'allowed')::boolean THEN RETURN result; END IF;

    SELECT data->'workouts' INTO plans FROM public.user_workouts
      WHERE user_id=p_user_id FOR SHARE;
    plans := coalesce(plans,'[]'::jsonb);
    IF jsonb_typeof(plans) <> 'array' THEN RAISE SQLSTATE 'PT409'; END IF;
    WITH items AS (
      SELECT w->>'id' AS id, w->>'ptLink' AS link, pos
      FROM jsonb_array_elements(plans) WITH ORDINALITY e(w,pos)
    )
    SELECT count(*) FILTER (WHERE r.plan_id IS NULL),
           count(r.plan_id),
           count(DISTINCT i.id) <> count(*) OR
           coalesce(bool_or(i.id='' OR (i.link IS NOT NULL AND r.plan_id IS NULL)),false),
           coalesce(jsonb_agg(i.id ORDER BY i.pos),'[]'::jsonb)
    INTO own_count,received_count,invalid,ids
    FROM items i LEFT JOIN mt_coach.receipts r
      ON r.member=p_user_id AND r.plan_id::text=i.id AND r.link_id::text=i.link;

    -- Replace means all own plans, never a client-selected exemption.
    IF p_replace THEN own_count := 0; END IF;
    IF invalid OR p_kept<>own_count OR p_received<>received_count
       OR (p_ids IS NOT NULL AND p_ids IS DISTINCT FROM ids) THEN
      RAISE SQLSTATE 'PT409';
    END IF;
    IF NOT (result->>'is_pro')::boolean AND own_count+p_count>3 THEN
      RAISE SQLSTATE 'PT403';
    END IF;
    RETURN result || jsonb_build_object('kept',own_count,'received',received_count);
  EXCEPTION
    WHEN SQLSTATE 'PT409' OR SQLSTATE 'PT403' THEN
      IF p_action <> 'reserve' THEN
        PERFORM public.workout_ai_quota(p_user_id,'cancel',p_request_id);
      END IF;
      RETURN jsonb_build_object('allowed',false,'code',
        CASE WHEN SQLSTATE='PT403' THEN 'PLAN_LIMIT' ELSE 'SYNC_REQUIRED' END);
  END;
END
$fn$;
REVOKE ALL ON FUNCTION public.workout_ai_checked(uuid,text,uuid,integer,boolean,integer,integer,jsonb)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.workout_ai_checked(uuid,text,uuid,integer,boolean,integer,integer,jsonb)
  TO service_role;
-- SEG-010. Invoked inside the existing definer functions only.
CREATE FUNCTION mt_coach.require_session() RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = ''
AS $fn$
BEGIN
  IF NOT EXISTS (
    SELECT FROM auth.users u JOIN auth.sessions s ON s.user_id=u.id
    WHERE u.id=auth.uid() AND s.id::text=auth.jwt()->>'session_id'
      AND u.deleted_at IS NULL AND NOT coalesce(u.is_anonymous,false)
      AND (u.banned_until IS NULL OR u.banned_until<=statement_timestamp())
      AND (s.not_after IS NULL OR s.not_after>statement_timestamp())
  ) THEN
    RAISE EXCEPTION 'Sessão indisponível. Entre novamente.' USING ERRCODE='42501';
  END IF;
  RETURN true;
END
$fn$;
REVOKE ALL ON FUNCTION mt_coach.require_session() FROM PUBLIC, anon, authenticated, service_role;
DO $patch$
DECLARE target regprocedure := 'mt_coach.run(text,jsonb)'::regprocedure; source text;
BEGIN
  SELECT replace(prosrc,chr(13)||chr(10),chr(10)) INTO STRICT source FROM pg_proc WHERE oid=target;
  IF encode(sha256(convert_to(source,'UTF8')),'hex') <> 'f5320376403a27f9f30c0ed208c309152bcd0321bf9fdadc00b304ccab01170a' THEN
    RAISE EXCEPTION 'Unexpected source for %',target; END IF;
  EXECUTE replace(replace(pg_get_functiondef(target),chr(13)||chr(10),chr(10)),
    $old$begin
 if me is null$old$, $new$begin
 perform mt_coach.require_session();
 if me is null$new$);
  IF (SELECT encode(sha256(convert_to(prosrc,'UTF8')),'hex') FROM pg_proc WHERE oid=target)
     IS DISTINCT FROM '1dacf25f7366b84d493bcc13a5f569cce542253f13cbde89da92dc52150fcb24' THEN RAISE EXCEPTION 'Patch failed for %',target; END IF;
END $patch$;
DO $patch$
DECLARE target regprocedure := 'mt_coach.activity(text,jsonb)'::regprocedure; source text;
BEGIN
  SELECT replace(prosrc,chr(13)||chr(10),chr(10)) INTO STRICT source FROM pg_proc WHERE oid=target;
  IF encode(sha256(convert_to(source,'UTF8')),'hex') <> '7fbd8c95b1041126af54d58c62f2444f5028edd81b49c31b8a6a29757ad9eb6a' THEN
    RAISE EXCEPTION 'Unexpected source for %',target; END IF;
  EXECUTE replace(replace(pg_get_functiondef(target),chr(13)||chr(10),chr(10)),
    $old$begin
 if me is null$old$, $new$begin
 if op is distinct from 'suggest' then perform mt_coach.require_session(); end if;
 if me is null$new$);
  IF (SELECT encode(sha256(convert_to(prosrc,'UTF8')),'hex') FROM pg_proc WHERE oid=target)
     IS DISTINCT FROM '035c321d6724c2e943c009c4e32585ff7142a35e203d8e24d9a16879bb7c20a9' THEN RAISE EXCEPTION 'Patch failed for %',target; END IF;
END $patch$;
DO $patch$
DECLARE target regprocedure := 'mt_coach.inbox_count()'::regprocedure; source text;
BEGIN
  SELECT replace(prosrc,chr(13)||chr(10),chr(10)) INTO STRICT source FROM pg_proc WHERE oid=target;
  IF encode(sha256(convert_to(source,'UTF8')),'hex') <> 'f28f1a1c18b190300251e910547b32e0c6622b1722eabd31bf187a44712fa177' THEN
    RAISE EXCEPTION 'Unexpected source for %',target; END IF;
  EXECUTE replace(replace(pg_get_functiondef(target),chr(13)||chr(10),chr(10)),
    $old$select count(*)::int from mt_coach.links$old$, $new$select case when mt_coach.require_session() then count(*)::int end from mt_coach.links$new$);
  IF (SELECT encode(sha256(convert_to(prosrc,'UTF8')),'hex') FROM pg_proc WHERE oid=target)
     IS DISTINCT FROM '6e531889cded3f933eef7bf2f96a15ab6da2b572dc84624b79fc82d75a0e8a81' THEN RAISE EXCEPTION 'Patch failed for %',target; END IF;
END $patch$;
DO $patch$
DECLARE target regprocedure := 'mt_coach.enforce_workout_count()'::regprocedure; source text;
BEGIN
  SELECT replace(prosrc,chr(13)||chr(10),chr(10)) INTO STRICT source FROM pg_proc WHERE oid=target;
  IF encode(sha256(convert_to(source,'UTF8')),'hex') <> '1667b38f360337bf2292c6244be3ba908b813029a81e98614bb96918c505385c' THEN
    RAISE EXCEPTION 'Unexpected source for %',target; END IF;
  EXECUTE replace(replace(pg_get_functiondef(target),chr(13)||chr(10),chr(10)),
    $old$begin
 if jsonb_typeof(incoming)$old$, $new$begin
 if incoming is not null and jsonb_typeof(incoming)<>'array' then raise exception 'Invalid workouts'; end if;
 if jsonb_typeof(incoming)$new$);
  IF (SELECT encode(sha256(convert_to(prosrc,'UTF8')),'hex') FROM pg_proc WHERE oid=target)
     IS DISTINCT FROM 'd362b4890482ff1b971543e7d075d7a9e0006c5aa10438f3dc653b72ea79ce69' THEN RAISE EXCEPTION 'Patch failed for %',target; END IF;
END $patch$;
COMMIT;
