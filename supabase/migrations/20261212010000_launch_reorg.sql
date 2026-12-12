BEGIN;

-- One scope and plan per transition. A stale receipt check must not delete a
-- subsequently finalized token or rewrite a newer confirmation for this hash.
DROP FUNCTION IF EXISTS public.musegod_mark_launch(text,text,text,text);
CREATE OR REPLACE FUNCTION public.musegod_mark_launch(
  p_scope text, p_hash text, p_status text, p_block_hash text, p_registration jsonb)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path = '' AS $$
DECLARE
  launch public.musegod_pending_launches%ROWTYPE;
  plan text;
  token jsonb := p_registration->'token';
  stamp bigint := (extract(epoch FROM clock_timestamp()) * 1000)::bigint;
BEGIN
  SELECT plan_id INTO STRICT plan FROM public.musegod_pending_launches WHERE scope=p_scope AND hash=p_hash;
  PERFORM pg_advisory_xact_lock(hashtextextended('musegod_launch:' || p_scope || ':' || plan, 0));
  SELECT * INTO STRICT launch FROM public.musegod_pending_launches
    WHERE scope=p_scope AND hash=p_hash AND plan_id=plan FOR UPDATE;

  IF p_status='confirmed' THEN
    IF coalesce(p_block_hash,'')='' OR (launch.block_hash IS NOT NULL AND launch.block_hash<>p_block_hash)
      OR (launch.finalized AND (launch.status<>'confirmed' OR launch.block_hash IS DISTINCT FROM p_block_hash))
      OR p_registration->>'planId' IS DISTINCT FROM plan
      OR token->>'transactionHash' IS DISTINCT FROM p_hash OR token->>'blockHash' IS DISTINCT FROM p_block_hash
      OR EXISTS (SELECT 1 FROM public.musegod_pending_launches
        WHERE scope=p_scope AND plan_id=plan AND hash<>p_hash AND (finalized OR status='confirmed'))
    THEN RAISE EXCEPTION 'Launch confirmation no longer matches the catalog'; END IF;
    INSERT INTO public.musegod_tokens(scope,address,tx_hash,created_at,payload)
    VALUES (p_scope,lower(token->>'address'),p_hash,(token->>'createdAt')::bigint,token)
    ON CONFLICT (scope,address) DO NOTHING;
    IF NOT EXISTS (SELECT 1 FROM public.musegod_tokens WHERE scope=p_scope AND tx_hash=p_hash
      AND (payload->>'blockHash' IS NULL OR payload->>'blockHash'=p_block_hash)
      AND address=lower(token->>'address') AND payload->>'blockNumber'=token->>'blockNumber')
    THEN RAISE EXCEPTION 'Launch confirmation no longer matches the catalog'; END IF;
    UPDATE public.musegod_pending_launches SET status='confirmed',block_hash=p_block_hash,updated_at=stamp
      WHERE scope=p_scope AND hash=p_hash;
    UPDATE public.musegod_pending_launches SET status='replaced',updated_at=stamp
      WHERE scope=p_scope AND plan_id=plan AND hash<>p_hash AND status='pending' AND NOT finalized;
  ELSIF p_status='pending' THEN
    -- p_block_hash identifies the old, proven orphan, never the new block.
    IF launch.finalized OR launch.status<>'confirmed' OR coalesce(p_block_hash,'')=''
      OR launch.block_hash IS DISTINCT FROM p_block_hash
    THEN RAISE EXCEPTION 'Launch changed while its receipt was checked'; END IF;
    DELETE FROM public.musegod_tokens WHERE scope=p_scope AND tx_hash=p_hash;
    UPDATE public.musegod_pending_launches SET status='pending',block_hash=NULL,retry_at=0,attempts=0,updated_at=stamp
      WHERE scope=p_scope AND plan_id=plan AND (hash=p_hash OR status='replaced') AND NOT finalized;
  ELSIF p_status='failed' AND launch.status='pending' AND NOT launch.finalized THEN
    DELETE FROM public.musegod_tokens WHERE scope=p_scope AND tx_hash=p_hash;
    UPDATE public.musegod_pending_launches SET status='failed',block_hash=NULL,updated_at=stamp
      WHERE scope=p_scope AND hash=p_hash;
  ELSE
    RAISE EXCEPTION 'Launch changed while its receipt was checked';
  END IF;
END $$;

REVOKE ALL ON FUNCTION public.musegod_mark_launch(text,text,text,text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.musegod_mark_launch(text,text,text,text,jsonb) TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;
