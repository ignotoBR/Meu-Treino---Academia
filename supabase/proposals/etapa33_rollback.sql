BEGIN;
SET LOCAL search_path=pg_catalog;
DO $patch$
DECLARE target regprocedure := 'mt_coach.run(text,jsonb)'::regprocedure; source text;
BEGIN
  SELECT replace(prosrc,chr(13)||chr(10),chr(10)) INTO STRICT source FROM pg_proc WHERE oid=target;
  IF encode(sha256(convert_to(source,'UTF8')),'hex') <> '1dacf25f7366b84d493bcc13a5f569cce542253f13cbde89da92dc52150fcb24' THEN
    RAISE EXCEPTION 'Unexpected source for %',target; END IF;
  EXECUTE replace(replace(pg_get_functiondef(target),chr(13)||chr(10),chr(10)),
    $old$begin
 perform mt_coach.require_session();
 if me is null$old$, $new$begin
 if me is null$new$);
  IF (SELECT encode(sha256(convert_to(prosrc,'UTF8')),'hex') FROM pg_proc WHERE oid=target)
     IS DISTINCT FROM 'f5320376403a27f9f30c0ed208c309152bcd0321bf9fdadc00b304ccab01170a' THEN RAISE EXCEPTION 'Patch failed for %',target; END IF;
END $patch$;
DO $patch$
DECLARE target regprocedure := 'mt_coach.activity(text,jsonb)'::regprocedure; source text;
BEGIN
  SELECT replace(prosrc,chr(13)||chr(10),chr(10)) INTO STRICT source FROM pg_proc WHERE oid=target;
  IF encode(sha256(convert_to(source,'UTF8')),'hex') <> '035c321d6724c2e943c009c4e32585ff7142a35e203d8e24d9a16879bb7c20a9' THEN
    RAISE EXCEPTION 'Unexpected source for %',target; END IF;
  EXECUTE replace(replace(pg_get_functiondef(target),chr(13)||chr(10),chr(10)),
    $old$begin
 if op is distinct from 'suggest' then perform mt_coach.require_session(); end if;
 if me is null$old$, $new$begin
 if me is null$new$);
  IF (SELECT encode(sha256(convert_to(prosrc,'UTF8')),'hex') FROM pg_proc WHERE oid=target)
     IS DISTINCT FROM '7fbd8c95b1041126af54d58c62f2444f5028edd81b49c31b8a6a29757ad9eb6a' THEN RAISE EXCEPTION 'Patch failed for %',target; END IF;
END $patch$;
DO $patch$
DECLARE target regprocedure := 'mt_coach.inbox_count()'::regprocedure; source text;
BEGIN
  SELECT replace(prosrc,chr(13)||chr(10),chr(10)) INTO STRICT source FROM pg_proc WHERE oid=target;
  IF encode(sha256(convert_to(source,'UTF8')),'hex') <> '6e531889cded3f933eef7bf2f96a15ab6da2b572dc84624b79fc82d75a0e8a81' THEN
    RAISE EXCEPTION 'Unexpected source for %',target; END IF;
  EXECUTE replace(replace(pg_get_functiondef(target),chr(13)||chr(10),chr(10)),
    $old$select case when mt_coach.require_session() then count(*)::int end from mt_coach.links$old$, $new$select count(*)::int from mt_coach.links$new$);
  IF (SELECT encode(sha256(convert_to(prosrc,'UTF8')),'hex') FROM pg_proc WHERE oid=target)
     IS DISTINCT FROM 'f28f1a1c18b190300251e910547b32e0c6622b1722eabd31bf187a44712fa177' THEN RAISE EXCEPTION 'Patch failed for %',target; END IF;
END $patch$;
DO $patch$
DECLARE target regprocedure := 'mt_coach.enforce_workout_count()'::regprocedure; source text;
BEGIN
  SELECT replace(prosrc,chr(13)||chr(10),chr(10)) INTO STRICT source FROM pg_proc WHERE oid=target;
  IF encode(sha256(convert_to(source,'UTF8')),'hex') <> 'd362b4890482ff1b971543e7d075d7a9e0006c5aa10438f3dc653b72ea79ce69' THEN
    RAISE EXCEPTION 'Unexpected source for %',target; END IF;
  EXECUTE replace(replace(pg_get_functiondef(target),chr(13)||chr(10),chr(10)),
    $old$begin
 if incoming is not null and jsonb_typeof(incoming)<>'array' then raise exception 'Invalid workouts'; end if;
 if jsonb_typeof(incoming)$old$, $new$begin
 if jsonb_typeof(incoming)$new$);
  IF (SELECT encode(sha256(convert_to(prosrc,'UTF8')),'hex') FROM pg_proc WHERE oid=target)
     IS DISTINCT FROM '1667b38f360337bf2292c6244be3ba908b813029a81e98614bb96918c505385c' THEN RAISE EXCEPTION 'Patch failed for %',target; END IF;
END $patch$;
DROP FUNCTION mt_coach.require_session();
DROP FUNCTION public.workout_ai_checked(uuid,text,uuid,integer,boolean,integer,integer,jsonb);
COMMIT;
