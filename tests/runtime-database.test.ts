import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import { execFileSync, spawn } from "node:child_process";
import { once } from "node:events";

const postgresImage="postgres@sha256:18cfe3ef5e6815560c98237d6216d1e5119702fb0f3894c8785dd58b8bbe5d73";
let dockerAvailable=false;
try {execFileSync("docker",["image","inspect",postgresImage],{stdio:"ignore"});dockerAvailable=true;}catch{}
test("runtime migration enforces service-only control, shared quotas and compatible recovery restore, and the NFT single-use guards and launch claims",{skip:!dockerAvailable,timeout:60_000},async()=>{
  let container="";
  const sql=(source:string)=>execFileSync("docker",["exec","-i",container,"psql","-U","postgres","-X","-v","ON_ERROR_STOP=1"],{encoding:"utf8",input:source,stdio:["pipe","pipe","pipe"]});
  try {
    // A disposable, network-isolated database; no host port, mounted data or production credentials.
    container=execFileSync("docker",["run","--detach","--rm","--network","none","--tmpfs","/var/lib/postgresql/data","--env","POSTGRES_HOST_AUTH_METHOD=trust",postgresImage,"-c","listen_addresses="],{encoding:"utf8"}).trim();
    execFileSync("docker",["exec",container,"sh","-c","for i in $(seq 1 100); do test \"$(cat /proc/1/comm)\" = postgres && pg_isready -U postgres >/dev/null && exit 0; sleep 0.1; done; exit 1"],{stdio:"pipe"});
    sql("CREATE ROLE anon; CREATE ROLE authenticated; CREATE ROLE service_role BYPASSRLS;");
    for(const migration of readdirSync("supabase/migrations").filter(file=>file.endsWith(".sql")).sort())
      sql(readFileSync(`supabase/migrations/${migration}`,"utf8"));
    sql(`DO $$ BEGIN
      IF to_regprocedure('public.musegod_commit_vault_ledger(text,jsonb)') IS NOT NULL
         OR to_regprocedure('public.musegod_commit_custody_ledger(text,jsonb)') IS NOT NULL
         OR to_regclass('public.musegod_vault_ledger_events') IS NOT NULL
         OR to_regclass('public.musegod_custody_ledger_events') IS NOT NULL
         THEN RAISE EXCEPTION 'retired ledger still installed'; END IF;
    END $$;`);
    sql(readFileSync("tests/fixtures/launch-reorg.sql","utf8"));
    sql(`SET ROLE service_role;
      DO $$ BEGIN IF NOT (SELECT paused FROM public.musegod_runtime_controls WHERE scope='robinhood') THEN RAISE EXCEPTION 'default must pause'; END IF; END $$;
      SELECT public.musegod_update_runtime_control('robinhood',false,'local fixture',0);
      SELECT public.musegod_update_runtime_control('robinhood',true,'incident fixture',1);
      DO $$ BEGIN BEGIN PERFORM public.musegod_update_runtime_control('robinhood',false,'stale',0); RAISE EXCEPTION 'CAS failed'; EXCEPTION WHEN raise_exception THEN IF SQLERRM='CAS failed' THEN RAISE; END IF; END; END $$;
      DO $$ DECLARE r jsonb; BEGIN FOR i IN 1..64 LOOP r:=public.musegod_reserve_runtime_budget('lifi',1000000,false); IF NOT (r->>'allowed')::boolean THEN RAISE EXCEPTION 'early budget denial'; END IF; END LOOP; IF (public.musegod_reserve_runtime_budget('lifi',1000000,false)->>'allowed')::boolean THEN RAISE EXCEPTION 'budget exceeded'; END IF; IF NOT (public.musegod_reserve_runtime_budget('lifi',1000000,true)->>'allowed')::boolean THEN RAISE EXCEPTION 'missing recovery reserve'; END IF; END $$;
      SELECT public.musegod_block_runtime_budget('lifi',1090000);
      DO $$ BEGIN IF (public.musegod_reserve_runtime_budget('lifi',1061000,true)->>'allowed')::boolean THEN RAISE EXCEPTION 'circuit bypass'; END IF; END $$;
      DO $$ BEGIN
        FOR i IN 1..4 LOOP IF NOT public.musegod_reserve_prepare_slot(('00000000-0000-0000-0000-'||lpad(i::text,12,'0'))::uuid,1000000) THEN RAISE EXCEPTION 'early slot denial'; END IF; END LOOP;
        IF public.musegod_reserve_prepare_slot('00000000-0000-0000-0000-000000000005',1000000) THEN RAISE EXCEPTION 'slot limit bypass'; END IF;
        IF NOT public.musegod_reserve_prepare_slot('00000000-0000-0000-0000-000000000001',1100000) THEN RAISE EXCEPTION 'slot renewal failed'; END IF;
        IF NOT public.musegod_reserve_prepare_slot('00000000-0000-0000-0000-000000000005',1240001) THEN RAISE EXCEPTION 'expired slots not released'; END IF;
      END $$;
      INSERT INTO public.musegod_plans(scope,id,creator,data,prepared_at,payload,protected_at) VALUES('base','plan','creator','data',1,'{}',10);
      INSERT INTO public.musegod_pending_launches(scope,hash,plan_id,status,updated_at,retry_at,attempts,finalized) VALUES('base','tx','plan','confirmed',1,20,3,true);
      SELECT public.musegod_restore('restore-fixture',public.musegod_backup('base'));
      DO $$ BEGIN IF (SELECT protected_at FROM public.musegod_plans WHERE scope='restore-fixture' AND id='plan')<>10 THEN RAISE EXCEPTION 'protected plan lost'; END IF; IF NOT (SELECT finalized FROM public.musegod_pending_launches WHERE scope='restore-fixture' AND hash='tx') THEN RAISE EXCEPTION 'queue state lost'; END IF; END $$;
      RESET ROLE; SET ROLE anon;
      DO $$ BEGIN BEGIN PERFORM * FROM public.musegod_runtime_controls; RAISE EXCEPTION 'public table access'; EXCEPTION WHEN insufficient_privilege THEN NULL; END; BEGIN PERFORM public.musegod_update_runtime_control('robinhood',false,'attack',2); RAISE EXCEPTION 'public function access'; EXCEPTION WHEN insufficient_privilege THEN NULL; END; END $$;
      RESET ROLE; SET ROLE authenticated;
      DO $$ BEGIN BEGIN PERFORM public.musegod_reserve_runtime_budget('lifi',1000000,true); RAISE EXCEPTION 'public budget access'; EXCEPTION WHEN insufficient_privilege THEN NULL; END; END $$;
      RESET ROLE;`);
    const rls=sql("SELECT bool_and(relrowsecurity) FROM pg_class WHERE relname IN ('musegod_runtime_controls','musegod_runtime_budget','musegod_runtime_circuit','musegod_prepare_slots');");
    assert.match(rls,/\bt\b/);
    // NFT single-use guards (20261014120000): each index refuses exactly what the store lookups treat as equal, per scope, and the readiness
    // function sees both, is service-only, and reports a missing guard.
    sql(`SET ROLE service_role;
      DO $$ BEGIN IF public.musegod_nft_guards_ready() IS NOT TRUE THEN RAISE EXCEPTION 'guards not ready'; END IF; END $$;
      INSERT INTO public.musegod_tokens VALUES('base','0xa1','0xt1',1,'{"launchFee":{"asset":"stable","txHash":"0xAB"},"nft":{"chainId":4663,"contract":"0xC0","tokenId":"1"},"nftVerification":{"status":"verified"}}');
      INSERT INTO public.musegod_tokens VALUES('base','0xa1','0xt1',1,'{"launchFee":{"asset":"stable","txHash":"0xAB"},"nft":{"chainId":4663,"contract":"0xC0","tokenId":"1"},"nftVerification":{"status":"verified"}}') ON CONFLICT(scope,address) DO NOTHING;
      DO $$ BEGIN
        BEGIN INSERT INTO public.musegod_tokens VALUES('base','0xa2','0xt2',2,'{"launchFee":{"asset":"stable","txHash":"0xab"}}') ON CONFLICT(scope,address) DO NOTHING; RAISE EXCEPTION 'fee spent twice';
        EXCEPTION WHEN unique_violation THEN IF SQLERRM NOT LIKE '%"musegod_tokens_launch_fee_once"%' THEN RAISE; END IF; END;
        BEGIN INSERT INTO public.musegod_tokens VALUES('base','0xa3','0xt3',3,'{"nft":{"chainId":4663,"contract":"0xc0","tokenId":"1"},"nftVerification":{"status":"verified"}}'); RAISE EXCEPTION 'second verified coin';
        EXCEPTION WHEN unique_violation THEN IF SQLERRM NOT LIKE '%"musegod_tokens_nft_verified_once"%' THEN RAISE; END IF; END;
      END $$;
      INSERT INTO public.musegod_tokens VALUES('base','0xa4','0xt4',4,'{"nft":{"chainId":4663,"contract":"0xc0","tokenId":"1"},"nftVerification":{"status":"rejected","reason":"already_launched"}}');
      INSERT INTO public.musegod_tokens VALUES('base','0xa5','0xt5',5,'{"nft":{"chainId":4663,"contract":"0xC0","tokenId":"1"},"nftVerification":{"status":"unverified","reason":"fee_unconfirmed","feeClaim":{"asset":"stable","txHash":"0xab"}}}');
      INSERT INTO public.musegod_tokens VALUES('base','0xa6','0xt6',6,'{"nft":{"chainId":4663,"contract":"0xc0","tokenId":"2"},"nftVerification":{"status":"verified"}}');
      DO $$ BEGIN
        BEGIN UPDATE public.musegod_tokens SET payload=jsonb_set(payload,'{nftVerification}','{"status":"verified"}') WHERE scope='base' AND address='0xa5'; RAISE EXCEPTION 'verified by compare-and-swap';
        EXCEPTION WHEN unique_violation THEN NULL; END;
      END $$;
      INSERT INTO public.musegod_tokens VALUES('verify-other','0xa1','0xt1',1,'{"launchFee":{"asset":"stable","txHash":"0xab"},"nft":{"chainId":4663,"contract":"0xc0","tokenId":"1"},"nftVerification":{"status":"verified"}}');
      DO $$ BEGIN IF (SELECT count(*) FROM public.musegod_tokens) <> 5 THEN RAISE EXCEPTION 'unexpected token rows'; END IF; END $$;
      RESET ROLE; SET ROLE anon;
      DO $$ BEGIN BEGIN PERFORM public.musegod_nft_guards_ready(); RAISE EXCEPTION 'public guard function'; EXCEPTION WHEN insufficient_privilege THEN NULL; END; END $$;
      RESET ROLE;
      BEGIN; DROP INDEX public.musegod_tokens_nft_verified_once;
      DO $$ BEGIN IF public.musegod_nft_guards_ready() THEN RAISE EXCEPTION 'a missing guard was not reported'; END IF; END $$;
      ROLLBACK;
      SET ROLE service_role;
      DO $$ BEGIN IF public.musegod_nft_guards_ready() IS NOT TRUE THEN RAISE EXCEPTION 'guards lost'; END IF; END $$;
      RESET ROLE;`);
    // Pre-sign launch claims (20261014120000): all or nothing per scope, renewed by the same owner, refused to another owner until they expire
    // unless the holder is an unsubmitted plan in the claimant's lineage, never moved or taken over once submitted until the safety expiry,
    // released by a scoped DELETE, service-only, and required by the readiness check.
    sql(`SET ROLE service_role;
      DO $$ DECLARE r text[]; BEGIN
        r:=public.musegod_claim_launch('robinhood','0xa',ARRAY['nft:4663:0xc0:1','fee:0xab'],'{}',false,1300000,1000000); IF r<>'{}' THEN RAISE EXCEPTION 'free claim refused: %',r; END IF;
        r:=public.musegod_claim_launch('robinhood','0xa',ARRAY['nft:4663:0xc0:1','fee:0xab'],'{}',false,1300010,1000010); IF r<>'{}' THEN RAISE EXCEPTION 'same plan refused: %',r; END IF;
        r:=public.musegod_claim_launch('robinhood','0xb',ARRAY['nft:4663:0xc0:2','fee:0xab'],'{}',false,1300020,1000020); IF r<>ARRAY['fee:0xab'] THEN RAISE EXCEPTION 'held fee not reported: %',r; END IF;
        IF EXISTS(SELECT 1 FROM public.musegod_launch_claims WHERE claim='nft:4663:0xc0:2') THEN RAISE EXCEPTION 'a refused claim took its free key'; END IF;
        r:=public.musegod_claim_launch('base','0xb',ARRAY['nft:4663:0xc0:1','fee:0xab'],'{}',false,1300020,1000020); IF r<>'{}' THEN RAISE EXCEPTION 'scopes share claims: %',r; END IF;
        r:=public.musegod_claim_launch('robinhood','0xb',ARRAY['nft:4663:0xc0:1'],'{}',false,1600009,1300009); IF r<>ARRAY['nft:4663:0xc0:1'] THEN RAISE EXCEPTION 'renewal lost: %',r; END IF;
        r:=public.musegod_claim_launch('robinhood','0xb',ARRAY['nft:4663:0xc0:1'],'{}',false,1600010,1300010); IF r<>'{}' THEN RAISE EXCEPTION 'expired claim not taken over: %',r; END IF;
        IF (SELECT owner FROM public.musegod_launch_claims WHERE scope='robinhood' AND claim='nft:4663:0xc0:1')<>'0xb' THEN RAISE EXCEPTION 'takeover not recorded'; END IF;
        IF EXISTS(SELECT 1 FROM public.musegod_launch_claims WHERE scope='robinhood' AND owner='0xa') THEN RAISE EXCEPTION 'expired claims kept'; END IF;
      END $$;
      DO $$ DECLARE r text[]; k text[]:=ARRAY['nft:4663:0xc0:3','fee:0xcd']; held text[]:=ARRAY['fee:0xcd','nft:4663:0xc0:3']; BEGIN
        r:=public.musegod_claim_launch('robinhood','0x1',k,'{}',false,2300000,2000000); IF r<>'{}' THEN RAISE EXCEPTION 'lineage root refused: %',r; END IF;
        r:=public.musegod_claim_launch('robinhood','0x2',k,ARRAY['0x9'],false,2300001,2000001); IF r<>held THEN RAISE EXCEPTION 'a lineage without the holder moved it: %',r; END IF;
        r:=public.musegod_claim_launch('robinhood','0x2',k,ARRAY['0x1'],false,2300002,2000002); IF r<>'{}' THEN RAISE EXCEPTION 'a refresh did not take its parent''s claim: %',r; END IF;
        r:=public.musegod_claim_launch('robinhood','0x3',k,ARRAY['0x1'],false,2300003,2000003); IF r<>held THEN RAISE EXCEPTION 'a racing sibling took the claim: %',r; END IF;
        r:=public.musegod_claim_launch('robinhood','0x2',k,'{}',true,2600003,2000003); IF r<>'{}' THEN RAISE EXCEPTION 'submission refused: %',r; END IF;
        r:=public.musegod_claim_launch('robinhood','0x2',k,'{}',false,2300004,2000004); IF r<>'{}' THEN RAISE EXCEPTION 'own renewal refused: %',r; END IF;
        IF (SELECT count(*) FROM public.musegod_launch_claims WHERE scope='robinhood' AND owner='0x2' AND submitted AND expires_at=2600003)<>2 THEN
          RAISE EXCEPTION 'a renewal unsubmitted or shortened the claims'; END IF;
        r:=public.musegod_claim_launch('robinhood','0x4',k,ARRAY['0x2'],false,2300005,2000005); IF r<>held THEN RAISE EXCEPTION 'a submitted claim moved: %',r; END IF;
        r:=public.musegod_claim_launch('robinhood','0x4',k,'{}',false,2600005,2300005); IF r<>held THEN RAISE EXCEPTION 'a submitted claim was taken over: %',r; END IF;
        DELETE FROM public.musegod_launch_claims WHERE scope='robinhood' AND owner='0x2' AND NOT submitted;
        IF (SELECT count(*) FROM public.musegod_launch_claims WHERE scope='robinhood' AND owner='0x2')<>2 THEN RAISE EXCEPTION 'an unsubmitted release removed a submission'; END IF;
        r:=public.musegod_claim_launch('robinhood','0x4',k,'{}',false,2900003,2600003); IF r<>'{}' THEN RAISE EXCEPTION 'the safety expiry did not free it: %',r; END IF;
        r:=public.musegod_claim_launch('robinhood','0x4',k,'{}',true,3500004,2900004); IF r<>'{}' THEN RAISE EXCEPTION 'a sent plan could not revive its expired claim: %',r; END IF;
        r:=public.musegod_claim_launch('robinhood','0x1',k,'{}',true,3500005,2900005); IF r<>held THEN RAISE EXCEPTION 'a submission took another plan''s claim: %',r; END IF;
      END $$;
      DO $$ DECLARE bad record; BEGIN
        FOR bad IN SELECT * FROM (VALUES ('robinhood','0xc',ARRAY[]::text[],'{}'::text[],false,1300000::bigint,1000000::bigint),
          ('robinhood','0xc',ARRAY['nft:a','nft:a'],'{}',false,1300000,1000000),('robinhood','0xc',ARRAY['nft:a','fee:b','nft:c'],'{}',false,1300000,1000000),
          ('robinhood','0xc',ARRAY['coin:a'],'{}',false,1300000,1000000),('robinhood','0xc',ARRAY['nft:a',NULL],'{}',false,1300000,1000000),
          ('robinhood','0xc',ARRAY['nft:a'],'{}',false,1000000,1000000),('robinhood','',ARRAY['nft:a'],'{}',false,1300000,1000000),
          ('other','0xc',ARRAY['nft:a'],'{}',false,1300000,1000000),('robinhood','0xc',ARRAY['nft:a'],NULL,false,1300000,1000000),
          ('robinhood','0xc',ARRAY['nft:a'],ARRAY['0xc'],false,1300000,1000000),('robinhood','0xc',ARRAY['nft:a'],ARRAY['0xd',NULL],false,1300000,1000000),
          ('robinhood','0xc',ARRAY['nft:a'],'{}',NULL,1300000,1000000)) AS v(s,o,c,l,sub,e,n) LOOP
          BEGIN PERFORM public.musegod_claim_launch(bad.s,bad.o,bad.c,bad.l,bad.sub,bad.e,bad.n); RAISE EXCEPTION 'accepted: %',bad;
          EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Invalid launch claim' THEN RAISE; END IF; END;
        END LOOP;
      END $$;
      DELETE FROM public.musegod_launch_claims WHERE scope='robinhood' AND owner='0xb';
      DO $$ BEGIN IF public.musegod_claim_launch('robinhood','0xc',ARRAY['nft:4663:0xc0:1','fee:0xab'],'{}',false,1600020,1300020)<>'{}' THEN RAISE EXCEPTION 'release did not free the claims'; END IF;
        IF (SELECT count(*) FROM public.musegod_launch_claims WHERE scope='base' AND owner='0xb')<>2 THEN RAISE EXCEPTION 'release crossed scopes'; END IF; END $$;
      RESET ROLE; SET ROLE anon;
      DO $$ BEGIN BEGIN PERFORM public.musegod_claim_launch('robinhood','0xd',ARRAY['nft:a'],'{}',false,2,1); RAISE EXCEPTION 'public claim function'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
        BEGIN PERFORM * FROM public.musegod_launch_claims; RAISE EXCEPTION 'public claim table'; EXCEPTION WHEN insufficient_privilege THEN NULL; END; END $$;
      RESET ROLE; SET ROLE authenticated;
      DO $$ BEGIN BEGIN PERFORM public.musegod_claim_launch('robinhood','0xd',ARRAY['nft:a'],'{}',false,2,1); RAISE EXCEPTION 'authenticated claim function'; EXCEPTION WHEN insufficient_privilege THEN NULL; END; END $$;
      RESET ROLE;
      BEGIN; DROP FUNCTION public.musegod_claim_launch(text,text,text[],text[],boolean,bigint,bigint);
      DO $$ BEGIN IF public.musegod_nft_guards_ready() THEN RAISE EXCEPTION 'a missing claim function was not reported'; END IF; END $$;
      ROLLBACK;
      BEGIN; ALTER TABLE public.musegod_launch_claims DROP COLUMN submitted;
      DO $$ BEGIN IF public.musegod_nft_guards_ready() THEN RAISE EXCEPTION 'a missing submitted column was not reported'; END IF; END $$;
      ROLLBACK;
      BEGIN; DROP TABLE public.musegod_launch_claims;
      DO $$ BEGIN IF public.musegod_nft_guards_ready() THEN RAISE EXCEPTION 'a missing claim table was not reported'; END IF; END $$;
      ROLLBACK;
      SET ROLE service_role;
      DO $$ BEGIN IF public.musegod_nft_guards_ready() IS NOT TRUE THEN RAISE EXCEPTION 'claim guards lost'; END IF; END $$;
      RESET ROLE;`);
    assert.match(sql("SELECT relrowsecurity FROM pg_class WHERE relname='musegod_launch_claims';"),/\bt\b/);
    // Atomic across sessions: while one session's claim is still uncommitted, another owner's claim of the same key waits for it and is then
    // refused. A check-then-insert without the function's lock would instead overwrite the first owner's row once it commits.
    const psql=["exec","-i",container,"psql","-U","postgres","-X","-tA","-v","ON_ERROR_STOP=1"];
    const holder=spawn("docker",psql,{stdio:["pipe","pipe","pipe"]});let holderOutput="";
    holder.stdout.on("data",chunk=>{holderOutput+=chunk;});holder.stderr.on("data",chunk=>{holderOutput+=chunk;});
    const holderExit=once(holder,"close");
    // The pipe is written asynchronously: let the session receive its statements before the synchronous polling below.
    await new Promise<void>(resolve=>holder.stdin.end("SET ROLE service_role; BEGIN; SELECT public.musegod_claim_launch('robinhood','0xe',ARRAY['nft:4663:0xc0:9'],'{}',false,1700000,1400000); SELECT pg_sleep(3); COMMIT;",()=>resolve()));
    // Wait until the first session has made its claim and sleeps inside its still-open transaction.
    let claimed=false;
    for(let i=0;i<100&&!claimed;i++)claimed=execFileSync("docker",[...psql,"-c","SELECT count(*) FROM pg_stat_activity WHERE state='active' AND query LIKE 'SELECT pg_sleep(3)%'"],{encoding:"utf8"}).trim()==="1";
    assert.equal(claimed,true,`the first session holds its uncommitted claim: ${holderOutput}`);
    const contender=execFileSync("docker",[...psql,"-c","SET ROLE service_role; SELECT public.musegod_claim_launch('robinhood','0xf',ARRAY['nft:4663:0xc0:9'],'{}',false,1700000,1400000);"],{encoding:"utf8"});
    assert.match(contender,/^\{nft:4663:0xc0:9\}$/m,"the contending plan is refused once the first commits");
    assert.equal((await holderExit)[0],0,holderOutput);
    assert.match(holderOutput,/^\{\}$/m,"the first plan's claim was granted");
    assert.equal(execFileSync("docker",[...psql,"-c","SELECT owner FROM public.musegod_launch_claims WHERE scope='robinhood' AND claim='nft:4663:0xc0:9'"],{encoding:"utf8"}).trim(),"0xe");
  }finally{
    if(container)try{execFileSync("docker",["rm","-f",container],{stdio:"ignore"});}catch{}
  }
});
