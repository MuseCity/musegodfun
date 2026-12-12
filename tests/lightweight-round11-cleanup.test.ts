import test from "node:test";
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { mkdtempSync, readFileSync, readdirSync, rmSync } from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { Store } from "../server/store";
import { SupabaseStore } from "../server/supabase-store";
import { BaseFeeQuoteReader } from "../server/base-buyback";
import { checkFunctionalSmoke } from "../scripts/release";
import { ADMITTED_BASE_ASSET_COUNT } from "../src/lib/config";

test("release checks both chains and requires the aggregate endpoint", async t => {
  const paths: string[] = [];let failedPath:string|undefined;
  t.mock.method(globalThis,"fetch",async (url:string) => {
    const path=new URL(url).pathname;paths.push(path);
    if(path===failedPath)return new Response(null,{status:503});
    if(path.endsWith("/first-buy/prices"))return Response.json({assets:[{priceUsd:"1"},{priceUsd:null}]});
    if(path.endsWith("/stocks"))return Response.json(Array.from({length:path.includes("8453")?ADMITTED_BASE_ASSET_COUNT:1},()=>({verified:true})));
    if(path.endsWith("/buyback/engine"))return Response.json(path.includes("8453")?{kind:"base_splits_native",destinationChainId:4663}:{});
    if(path.endsWith("/tokens"))return Response.json({items:[]});
    return new Response(null,{status:404});
  });
  await assert.rejects(checkFunctionalSmoke("https://release.test"),/HTTP 404/);
  assert(paths.some(path=>path.includes("/8453/buyback/engine")));
  assert(paths.some(path=>path.includes("/4663/buyback/engine")));
  assert(paths.some(path=>path.includes("/4663/stocks")));
  assert(paths.some(path=>path.endsWith("/buyback/summary")));
  for (failedPath of ["/api/chains/4663/stocks","/api/chains/4663/buyback/engine","/api/chains/8453/buyback/engine"])
    await assert.rejects(checkFunctionalSmoke("https://release.test"),/HTTP 503/);
});
test("normal SQLite startup omits removed ledger schemas and backups tolerate their absence",()=>{
  const directory=mkdtempSync(join(tmpdir(),"round11-new-store-"));const store=new Store(directory,31337);
  try {
    const tables=store.db.prepare("SELECT name FROM sqlite_master WHERE type='table'").all() as {name:string}[];
    assert(!tables.some(row=>/^(vault|custody)_ledger_/.test(row.name)));
    const backup=store.backup() as {tables:Record<string,unknown>};
    assert(!Object.keys(backup.tables).some(name=>/^(vault|custody)_ledger_/.test(name)));
  }finally{store.close();rmSync(directory,{recursive:true,force:true});}
});
test("SQLite backup and restore carry active batches and leave unrelated tables alone",()=>{
  const directory=mkdtempSync(join(tmpdir(),"round11-old-store-")),restoreDirectory=mkdtempSync(join(tmpdir(),"round11-restored-"));
  let store=new Store(directory,31337);const restore=new Store(restoreDirectory,31337);
  try {
    store.db.exec("CREATE TABLE vault_ledger_state(id INTEGER PRIMARY KEY); INSERT INTO vault_ledger_state VALUES(7)");
    const batch={id:"active-example",status:"pending"};
    store.saveBuybackBatch(batch);
    store.close();store=new Store(directory,31337);
    const backup=store.backup() as {tables:Record<string,unknown>};
    assert(!Object.hasOwn(backup.tables,"vault_ledger_state"));
    backup.tables.vault_ledger_state=[{id:7}];
    restore.restore(backup);
    assert.deepEqual(restore.getBuybackBatch(batch.id),batch);
    assert.equal(restore.db.prepare("SELECT 1 FROM sqlite_master WHERE name='vault_ledger_state'").get(),undefined);
    assert.equal(store.db.prepare("SELECT id FROM vault_ledger_state").get()?.id,7);
    assert.throws(()=>restore.restore(backup),/not empty/);
  }finally{store.close();restore.close();rmSync(directory,{recursive:true,force:true});rmSync(restoreDirectory,{recursive:true,force:true});}
});
test("Supabase health queries active tables only",async t=>{
  const paths:string[]=[];t.mock.method(globalThis,"fetch",async(url:string)=>{
    const path=new URL(url).pathname;paths.push(path);return /ledger/.test(path)?new Response(null,{status:404}):Response.json([]);
  });
  await new SupabaseStore("https://fixture.supabase.co","test-only","verify-round11").health();
  assert.equal(paths.length,3);assert(!paths.some(path=>/ledger/.test(path)));
});
test("fresh migrations and database verification exclude retired ledger tables and RPCs",()=>{
  const migrations=new URL("../supabase/migrations/",import.meta.url);
  const files=readdirSync(migrations).filter(name=>name.endsWith(".sql")).map(name=>new URL(name,migrations));
  files.push(new URL("../scripts/verify-database.ts",import.meta.url));
  for(const file of files){
    const sql=readFileSync(file,"utf8").replace(/^DROP FUNCTION IF EXISTS public\.musegod_commit_(?:vault|custody)_ledger\(text,jsonb\);$/gm,"");
    assert.doesNotMatch(sql,/_ledger/i,file.pathname);
  }
});
test("the display reader has no unused graph accessor or hardcoded pause claim",()=>{
  assert.equal("graph" in BaseFeeQuoteReader.prototype,false);
  const source=readFileSync(new URL("../server/app.ts",import.meta.url),"utf8");
  assert(!/verifiedGraph:\s*\{[^}]*paused:\s*false/.test(source));
});
test("live publication has no obsolete pristine scanner or CI progress cache",()=>{
  const release=readFileSync(new URL("../scripts/release.ts",import.meta.url),"utf8"),workflow=readFileSync(new URL("../.github/workflows/deploy.yml",import.meta.url),"utf8");
  assert(!release.includes("pristineBaseCollector"));assert(!release.includes("base-pristine-audit"));
  assert(!workflow.includes("pristine-audit"));assert(!workflow.includes("actions/cache/"));
  assert(workflow.includes("forge test --root contracts"));assert(workflow.includes("git diff --exit-code -- contracts/artifacts/buyback-v2"));
});

test("the deployed Robinhood Vault's manual fork tool and evidence retain their original review hashes",()=>{
  const review=JSON.parse(readFileSync(new URL("../docs/evidence/buyback-v2-review.json",import.meta.url),"utf8"));
  const paths=["scripts/test-buyback-vault-fork.ts","docs/evidence/buyback-v2-vault-fixture.json"];
  const pins={...review.sourceHashes,...review.evidenceHashes};
  for(const path of paths)assert.equal(createHash("sha256").update(readFileSync(new URL(`../${path}`,import.meta.url))).digest("hex"),pins[path]);
  const fixture=JSON.parse(readFileSync(new URL(`../${paths[1]}`,import.meta.url),"utf8"));
  assert.equal(fixture.chainId,31337);assert.equal(fixture.upstreamChainId,4663);
  assert.equal(fixture.mainnetWrites,false);assert.equal(fixture.mainnetExecutableProof,false);
  assert.equal(fixture.sourceSha256,review.sourceHashes[paths[0]]);
  const acceptance=JSON.parse(readFileSync(new URL("../docs/evidence/base-splits-review.json",import.meta.url),"utf8"));
  for(const retired of [acceptance.historicalDesignCleanup.retiredFiles,acceptance.round11.cleanup.retiredDesignFiles])
    for(const path of paths)assert(!retired.includes(path),`${path} belongs to the retained deployed Vault evidence`);
});
