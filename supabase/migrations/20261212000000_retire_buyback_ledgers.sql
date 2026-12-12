BEGIN;
-- Retire the unused write surface on previously provisioned databases too.
-- Preserve archived data in place. Active backups contain only live tables.
DROP FUNCTION IF EXISTS public.musegod_commit_vault_ledger(text,jsonb);
DROP FUNCTION IF EXISTS public.musegod_commit_custody_ledger(text,jsonb);
DROP FUNCTION IF EXISTS public.musegod_validate_custody_fragments(jsonb,text);
DROP FUNCTION IF EXISTS public.musegod_validate_vault_base_fill(jsonb,jsonb,jsonb);
DROP FUNCTION IF EXISTS public.musegod_validate_legacy_vault_base_fill(jsonb,jsonb,jsonb);

CREATE OR REPLACE FUNCTION public.musegod_backup(p_scope text)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path='' AS $$
 SELECT jsonb_build_object('version',3,'scope',p_scope,
 'post_api_keys',(select coalesce(jsonb_agg(to_jsonb(t)),'[]') from public.musegod_post_api_keys t where scope=p_scope),
 'posts',(select coalesce(jsonb_agg(to_jsonb(t)),'[]') from public.musegod_posts t where scope=p_scope),
 'post_media',(select coalesce(jsonb_agg(to_jsonb(t)),'[]') from public.musegod_post_media t where scope=p_scope),
 'post_rates',(select coalesce(jsonb_agg(to_jsonb(t)),'[]') from public.musegod_post_rates t where scope=p_scope),
 -- A production scope also carries the shared cross-chain image counter; restore merges it by maximum.
 'post_global_rates',CASE WHEN p_scope IN ('base','robinhood') THEN (select coalesce(jsonb_agg(to_jsonb(t)),'[]') from public.musegod_post_rates t where scope='global') ELSE '[]'::jsonb END,
 'plans',(select coalesce(jsonb_agg(to_jsonb(t)),'[]') from public.musegod_plans t where scope=p_scope),
 'tokens',(select coalesce(jsonb_agg(to_jsonb(t)),'[]') from public.musegod_tokens t where scope=p_scope),
 'snapshots',(select coalesce(jsonb_agg(to_jsonb(t)),'[]') from public.musegod_snapshots t where scope=p_scope),
 'quota',(select coalesce(jsonb_agg(to_jsonb(t)),'[]') from public.musegod_quota t where scope=p_scope),
 'pending_launches',(select coalesce(jsonb_agg(to_jsonb(t)),'[]') from public.musegod_pending_launches t where scope=p_scope),
 'buyback_batches',(select coalesce(jsonb_agg(to_jsonb(t)-'sequence'||jsonb_build_object('sequence',t.sequence::text)),'[]') from public.musegod_buyback_batches t where scope=p_scope),
 'runtime_controls',(select coalesce(jsonb_agg(to_jsonb(t)),'[]') from public.musegod_runtime_controls t where scope=p_scope));
$$;
CREATE OR REPLACE FUNCTION public.musegod_restore(p_scope text,p_backup jsonb)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
BEGIN
 PERFORM pg_advisory_xact_lock(hashtextextended('musegod_market:'||p_scope,0));
 IF jsonb_typeof(p_backup) IS DISTINCT FROM 'object' OR coalesce(p_backup->>'version','') NOT IN ('1','2','3') THEN RAISE EXCEPTION 'Unsupported backup'; END IF;
 IF EXISTS(select 1 from public.musegod_post_api_keys where scope=p_scope) OR EXISTS(select 1 from public.musegod_posts where scope=p_scope) OR EXISTS(select 1 from public.musegod_post_media where scope=p_scope) OR EXISTS(select 1 from public.musegod_post_rates where scope=p_scope) OR EXISTS(select 1 from public.musegod_plans where scope=p_scope) OR EXISTS(select 1 from public.musegod_tokens where scope=p_scope) OR
  EXISTS(select 1 from public.musegod_snapshots where scope=p_scope) OR EXISTS(select 1 from public.musegod_quota where scope=p_scope) OR
  EXISTS(select 1 from public.musegod_pending_launches where scope=p_scope) OR EXISTS(select 1 from public.musegod_buyback_batches where scope=p_scope) THEN RAISE EXCEPTION 'Restore target is not empty'; END IF;
 INSERT INTO public.musegod_plans SELECT p_scope,id,creator,data,prepared_at,payload,protected_at FROM jsonb_populate_recordset(null::public.musegod_plans,coalesce(p_backup->'plans','[]'));
 INSERT INTO public.musegod_tokens SELECT p_scope,address,tx_hash,created_at,payload FROM jsonb_populate_recordset(null::public.musegod_tokens,coalesce(p_backup->'tokens','[]'));
 INSERT INTO public.musegod_snapshots SELECT p_scope,key,at,payload FROM jsonb_populate_recordset(null::public.musegod_snapshots,coalesce(p_backup->'snapshots','[]'));
 INSERT INTO public.musegod_quota SELECT p_scope,key,count FROM jsonb_populate_recordset(null::public.musegod_quota,coalesce(p_backup->'quota','[]'));
 INSERT INTO public.musegod_pending_launches SELECT p_scope,hash,plan_id,status,block_hash,updated_at,coalesce(retry_at,0),coalesce(attempts,0),coalesce(finalized,false) FROM jsonb_populate_recordset(null::public.musegod_pending_launches,coalesce(p_backup->'pending_launches','[]'));
 INSERT INTO public.musegod_buyback_batches(scope,id,updated_at,payload,sequence) SELECT p_scope,id,updated_at,payload,coalesce(sequence,nextval('public.musegod_buyback_batches_sequence_seq'::regclass)) FROM jsonb_populate_recordset(null::public.musegod_buyback_batches,coalesce(p_backup->'buyback_batches','[]'));
 -- Existing controls are never overwritten by recovery. Isolated restore scopes retain their backed-up revision.
 INSERT INTO public.musegod_runtime_controls SELECT p_scope,paused,revision,updated_at,reason FROM jsonb_populate_recordset(null::public.musegod_runtime_controls,coalesce(p_backup->'runtime_controls','[]')) ON CONFLICT(scope) DO NOTHING;
 -- A restore never restores bearer authority. Keep nonce and audit history, but require fresh keys.
 INSERT INTO public.musegod_post_api_keys SELECT p_scope,id,token,created_at,
  payload||jsonb_build_object('revokedAt',coalesce(nullif(payload->'revokedAt','null'::jsonb),to_jsonb(floor(extract(epoch from clock_timestamp())*1000)::bigint)))
  FROM jsonb_populate_recordset(null::public.musegod_post_api_keys,coalesce(p_backup->'post_api_keys','[]'));
 INSERT INTO public.musegod_posts SELECT p_scope,id,token,created_at,idempotency_key,request_hash,payload FROM jsonb_populate_recordset(null::public.musegod_posts,coalesce(p_backup->'posts','[]'));
 INSERT INTO public.musegod_post_media SELECT p_scope,token,id,payload FROM jsonb_populate_recordset(null::public.musegod_post_media,coalesce(p_backup->'post_media','[]'));
 INSERT INTO public.musegod_post_rates SELECT p_scope,key,count,expires_at FROM jsonb_populate_recordset(null::public.musegod_post_rates,coalesce(p_backup->'post_rates','[]'));
 -- The shared image counter merges by maximum: idempotent, never lowers a live window, and two chain backups count each day once.
 -- An isolated restore scope keeps the counter inside its own scope, away from live global state.
 PERFORM pg_advisory_xact_lock(hashtextextended('musegod_post_global_images',0));
 INSERT INTO public.musegod_post_rates SELECT CASE WHEN p_scope IN ('base','robinhood') THEN 'global' ELSE p_scope END,key,count,expires_at
  FROM jsonb_populate_recordset(null::public.musegod_post_rates,coalesce(p_backup->'post_global_rates','[]'))
  ON CONFLICT(scope,key) DO UPDATE SET count=greatest(musegod_post_rates.count,excluded.count),expires_at=greatest(musegod_post_rates.expires_at,excluded.expires_at);
PERFORM pg_catalog.setval('public.musegod_buyback_batches_sequence_seq',greatest((SELECT last_value FROM public.musegod_buyback_batches_sequence_seq),(SELECT coalesce(max(sequence),1) FROM public.musegod_buyback_batches)));
END $$;
REVOKE ALL ON FUNCTION public.musegod_backup(text),public.musegod_restore(text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.musegod_backup(text),public.musegod_restore(text,jsonb) TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;
