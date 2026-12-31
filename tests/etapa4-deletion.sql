-- Exclusively for the disposable integration runner. Never deploy.
BEGIN;
DO $$ BEGIN
 IF current_database()<>'treinelo_qa32' OR current_setting('treinelo.qa.stage32',true) IS DISTINCT FROM 'isolated-fictitious'
 OR EXISTS(SELECT FROM auth.users) THEN RAISE EXCEPTION 'empty QA only'; END IF;
END $$;
CREATE SCHEMA delqa;
REVOKE ALL ON SCHEMA delqa FROM PUBLIC;
CREATE TABLE delqa.control(enabled boolean NOT NULL);
INSERT INTO delqa.control VALUES(true);
CREATE TABLE delqa.proof(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), who uuid NOT NULL, sid uuid NOT NULL,
 expires timestamptz NOT NULL DEFAULT now()+interval '3 minutes', used boolean NOT NULL DEFAULT false);
CREATE TABLE delqa.jobs(
 who uuid PRIMARY KEY, id uuid UNIQUE NOT NULL REFERENCES delqa.proof,
 phase text NOT NULL DEFAULT 'queued' CHECK(phase IN ('queued','prepared','completed')),
 closed int, cancelled int);
CREATE TABLE delqa.history(owner_id uuid REFERENCES auth.users ON DELETE CASCADE,
 session_id text, rating text, PRIMARY KEY(owner_id,session_id));
CREATE FUNCTION public.qa_access() RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF auth.uid() IS NOT NULL AND (EXISTS(SELECT FROM delqa.jobs WHERE who=auth.uid())
 OR NOT EXISTS(SELECT FROM auth.sessions WHERE user_id=auth.uid() AND id=(auth.jwt()->>'session_id')::uuid))
 THEN RAISE insufficient_privilege; END IF;
END $$;
CREATE FUNCTION delqa.enqueue(u uuid,s uuid,p uuid) RETURNS uuid LANGUAGE plpgsql AS $$
BEGIN
 IF NOT (SELECT enabled FROM delqa.control FOR SHARE) THEN RAISE insufficient_privilege; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,1));
 IF NOT EXISTS(SELECT FROM auth.sessions WHERE id=s AND user_id=u) THEN RAISE insufficient_privilege; END IF;
 UPDATE delqa.proof SET used=true WHERE who=u AND sid=s AND id=p AND NOT used AND expires>clock_timestamp();
 IF NOT FOUND THEN RAISE insufficient_privilege; END IF;
 INSERT INTO delqa.jobs(who,id) VALUES(u,p) ON CONFLICT(who) DO NOTHING;
 RETURN (SELECT id FROM delqa.jobs WHERE who=u);
END $$;
CREATE FUNCTION delqa.prepare(p uuid) RETURNS void LANGUAGE plpgsql AS $$
DECLARE u uuid; n int; m int;
BEGIN
 SELECT who INTO STRICT u FROM delqa.jobs WHERE id=p AND phase='queued' FOR UPDATE;
 IF EXISTS(SELECT FROM auth.sessions WHERE user_id=u) THEN RAISE EXCEPTION 'sessions'; END IF;
 LOCK TABLE mt_coach.links,mt_coach.receipts,mt_coach.feedback,public.user_workouts IN SHARE ROW EXCLUSIVE MODE;
 -- Only the synthetic QA vocabulary is classified. Unknown content stops processing.
 IF EXISTS(SELECT FROM mt_coach.feedback f JOIN mt_coach.links l ON l.id=f.link
 WHERE u IN (l.trainer,l.member) AND (f.message NOT IN ('','discard-qa') OR coalesce(f.reply,'') NOT IN ('','discard-qa')
 OR f.rating<>'Na medida' OR f.session_id<>'synthetic-session')) OR
 EXISTS(SELECT FROM treinelo_admin.promotions WHERE u IN(actor,recipient))
 THEN RAISE EXCEPTION 'retention review'; END IF;
 INSERT INTO delqa.history SELECT l.member,f.session_id,f.rating FROM mt_coach.feedback f
 JOIN mt_coach.links l ON f.link=l.id WHERE l.trainer=u AND l.member<>u;
 UPDATE mt_coach.links SET status='closed',share=false WHERE status='active' AND u IN(trainer,member);
 GET DIAGNOSTICS n=ROW_COUNT;
 UPDATE mt_coach.links SET status='closed',code=null WHERE status='waiting' AND u IN(trainer,member);
 GET DIAGNOSTICS m=ROW_COUNT;
 -- Keep the member's receipt triple and workout identifiers unchanged.
 IF EXISTS(SELECT FROM public.user_workouts w CROSS JOIN LATERAL jsonb_array_elements(w.data->'workouts') a
 JOIN mt_coach.links l ON l.id::text=a->>'ptLink'
 WHERE l.trainer=u AND w.user_id<>u AND (a - 'id' - 'ptLink'<>'{}'::jsonb OR NOT EXISTS(
 SELECT FROM mt_coach.receipts r WHERE r.member=w.user_id AND r.plan_id::text=a->>'id' AND r.link_id=l.id)))
 THEN RAISE EXCEPTION 'review shared data'; END IF;
 DELETE FROM mt_coach.links WHERE u IN(trainer,member);
 DELETE FROM mt_coach.sugestoes WHERE autor=u;
 UPDATE delqa.jobs SET phase='prepared',closed=n,cancelled=m WHERE id=p;
END $$;
COMMIT;
