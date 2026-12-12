BEGIN;
SET LOCAL ROLE service_role;
INSERT INTO public.musegod_plans(scope,id,creator,data,prepared_at,payload)
  VALUES ('base','p','owner','data',1,'{}'),('robinhood','p','owner','data',1,'{}'),('base','other','owner','data',1,'{}');
INSERT INTO public.musegod_pending_launches(scope,hash,plan_id,status,updated_at,retry_at,attempts)
  VALUES ('base','a','p','pending',1,0,0),('base','b','p','pending',1,300000,6),
         ('base','failed','p','failed',1,0,0),('base','other','other','replaced',1,0,0),
         ('robinhood','b','p','replaced',1,0,0);
INSERT INTO public.musegod_tokens VALUES ('robinhood','coin','a',1,'{}');
DO $$ BEGIN
  IF to_regprocedure('public.musegod_mark_launch(text,text,text,text)') IS NOT NULL
    THEN RAISE EXCEPTION 'old transition is still installed'; END IF;
  BEGIN
    -- Fail after insert. The malformed catalog row must roll back with the transition.
    PERFORM public.musegod_mark_launch('base','a','confirmed','blockA',
      '{"planId":"p","token":{"address":"coin","transactionHash":"a","blockHash":"blockA","createdAt":1}}');
    RAISE EXCEPTION 'partial registration accepted';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM<>'Launch confirmation no longer matches the catalog' THEN RAISE; END IF;
  END;
  IF EXISTS (SELECT 1 FROM public.musegod_tokens WHERE scope='base')
    THEN RAISE EXCEPTION 'partial registration persisted'; END IF;
END $$;
SELECT public.musegod_mark_launch('base','a','confirmed','blockA','{"planId":"p","token":{"address":"coin","transactionHash":"a","blockNumber":"10","blockHash":"blockA","createdAt":1}}');
DO $$ BEGIN
  IF (SELECT status FROM public.musegod_pending_launches WHERE scope='base' AND hash='b')<>'replaced'
    THEN RAISE EXCEPTION 'missing replacement'; END IF;
  BEGIN
    PERFORM public.musegod_mark_launch('base','b','confirmed','blockB',NULL);
    RAISE EXCEPTION 'unpersisted confirmation';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM<>'Launch confirmation no longer matches the catalog' THEN RAISE; END IF;
  END;
  BEGIN
    PERFORM public.musegod_mark_launch('base','a','pending','wrongBlock',NULL);
    RAISE EXCEPTION 'unexpected stale reset';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM<>'Launch changed while its receipt was checked' THEN RAISE; END IF;
  END;
  IF NOT EXISTS (SELECT 1 FROM public.musegod_tokens WHERE scope='base' AND tx_hash='a')
    THEN RAISE EXCEPTION 'stale reset deleted valid token'; END IF;
END $$;
SELECT public.musegod_mark_launch('base','a','pending','blockA',NULL);
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM public.musegod_tokens WHERE scope='base') OR
     NOT EXISTS (SELECT 1 FROM public.musegod_tokens WHERE scope='robinhood') OR
     (SELECT count(*) FROM public.musegod_pending_launches WHERE scope='base' AND status='pending'
       AND plan_id='p' AND retry_at=0 AND attempts=0 AND block_hash IS NULL)<>2 OR
     (SELECT count(*) FROM public.musegod_pending_launches WHERE status='replaced')<>2 OR
     (SELECT status FROM public.musegod_pending_launches WHERE scope='base' AND hash='failed')<>'failed'
  THEN RAISE EXCEPTION 'orphan recovery crossed scope or failed to reactivate a candidate'; END IF;
END $$;
SELECT public.musegod_mark_launch('base','b','confirmed','blockB','{"planId":"p","token":{"address":"coin","transactionHash":"b","blockNumber":"10","blockHash":"blockB","createdAt":1}}');
UPDATE public.musegod_pending_launches SET finalized=true WHERE scope='base' AND hash='b';
DO $$ BEGIN
  BEGIN
    PERFORM public.musegod_mark_launch('base','b','pending','blockB',NULL);
    RAISE EXCEPTION 'unexpected finalized reset';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM<>'Launch changed while its receipt was checked' THEN RAISE; END IF;
  END;
  IF NOT EXISTS (SELECT 1 FROM public.musegod_tokens WHERE scope='base' AND tx_hash='b') OR
     (SELECT status FROM public.musegod_pending_launches WHERE scope='base' AND hash='a')<>'replaced'
  THEN RAISE EXCEPTION 'final confirmation not protected'; END IF;
END $$;
SET LOCAL ROLE anon;
DO $$ BEGIN
  BEGIN
    PERFORM public.musegod_mark_launch('base','b','pending','blockB',NULL);
    RAISE EXCEPTION 'public launch transition allowed';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END $$;
ROLLBACK;
