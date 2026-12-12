import { SwapQuotePrices } from "./swap-prices";
import express from "express";
import { SwapService, isWebhookPath, WEBHOOK_BODY_LIMIT, SWAP_BLOCK_TIMEOUT_MS } from "./swap-service";
import { MemorySwapStore, type SwapStore } from "./swap-store";
import { registeredPools, MUSE_POOL } from "./swap-stream";
import { createHash, randomUUID } from "node:crypto";
import { clientBucket, IngressLimiter, PreviewQueue, RiskChallenge } from "./abuse";
import { BudgetUnavailable, recoveryBudget, withRecoveryBudget } from "./runtime-policy";
import { sameAddress, listedTokens, type RuntimeConfig, type TokenRecord } from "../src/lib/config";
import { firstBuyPaymentInput, FIRST_BUY_SLIPPAGE_BPS } from "../src/lib/first-buy-payment";
import { securityHeaders, requestBodyLimitForPath, BODY_READ_DEADLINE_MS, webhookKindForPath } from "./http-security";
import { TokenImages } from "./token-images";
import { z } from "zod";
import { createPublicClient, http, parseAbi, parseUnits, type Address, type Hex } from "viem";
import { robinhood } from "viem/chains";
import { alchemyRpcTransport } from "./alchemy-rpc";
import baseCollectorDeployment from "../contracts/artifacts/base-collector-deployment.json";
import committedHiddenTokens from "../src/lib/hidden-tokens.json";
import { LaunchClaimUnavailable, LaunchpadService, runtimeFromEnv } from "./service";
import { redact, type Runtime, type DeploymentChainId } from "./config";
import { deploymentChain } from "../src/lib/config";
import { FirstBuyPaymentReader } from "./lifi";
import { MarketUnavailable, marketFetch } from "./snapshots";
import { MarketReader } from "./market";
import { MusegodReader } from "./musegod";
import { MusegodMarketReader } from "./musegod-market";
import { CHART_INTERVALS } from "../src/lib/market";
import { BuybackReader, BuybackError, RobinhoodBuybackSummaryReader } from "./buyback";
import { NftLaunchError, isBoundNftCoin } from "./nft-launch";
import { ProfileError } from "./token-profile";
import { PostError, TokenPosts } from "./token-posts";
import { BuybackBatchService } from "./buyback-batches";
import { BuybackEngineReader } from "./buyback-engine";
import { BaseFeeQuoteReader, readTrustedBaseRecoveryAssets, unavailableBaseCollectorStatus } from "./base-buyback";
import { BASE_BUYBACK_PROTOCOL, BASE_LEGACY_ACROSS_PROTOCOL } from "../src/lib/base-buyback";
import type { MUSEGODStats } from "../src/lib/buyback";
import type { LaunchPlan } from "../src/lib/launch-plan";
import {
  addressSchema,
  errorMessage,
  hashSchema,
  minimumOutput,
  parseNftQuery,
  assertSigningEnabled,
} from "../src/lib/validation";

export const knownPage = (path: string) =>
  /^\/(?:create|rewards|buyback)?$/.test(path) ||
  /^\/token\/(?:(?:base|robinhood)\/)?0x[0-9a-fA-F]{40}$/.test(path) ||
  /^\/nft\/(?:base|robinhood)\/0x[0-9a-fA-F]{40}\/(?:0|[1-9]\d{0,77})$/.test(path);

// The operator's hide list ships with the code (src/lib/hidden-tokens.json): chain id -> coin addresses. A hidden coin stays in the catalog,
// marked in the response only, so holders keep trading and sweeping; only the public ?nft= listing omits it.
const hideList = (list: Record<string, readonly string[]>) => new Map(Object.entries(list).map(([chain, addresses]) => [chain, new Set(addresses.map((a) => a.toLowerCase()))]));
let hiddenTokens = hideList(committedHiddenTokens);
/** Tests only. */
export function setHiddenTokens(list: Record<string, readonly string[]>) { hiddenTokens = hideList(list); }

export function legacyTokenPath(path: string): string | null {
  return /^\/token\/0x[0-9a-fA-F]{40}$/.test(path)
    ? path.replace("/token/", "/token/robinhood/") : null;
}

const recoveryPlanSchema = z.object({
  id: hashSchema, creator: addressSchema, tokenAddress: addressSchema, poolId: hashSchema,
  data: z.string().regex(/^0x(?:[0-9a-fA-F]{2})+$/).max(60_000),
  transaction: z.object({to: addressSchema, data: z.string().regex(/^0x(?:[0-9a-fA-F]{2})+$/).max(60_000), value: z.literal("0")}).passthrough(),
  draft: z.object({quoteAddress: addressSchema}).passthrough(),
}).passthrough();

export function chainApiRoute(path: string): { chainId: DeploymentChainId; path: string } | null {
  if (!path.startsWith("/api/chains")) return null;
  const match = /^\/api\/chains\/(8453|4663)(\/.*)?$/.exec(path);
  if (!match) throw new Error("Unsupported deployment network");
  const target = `/api${match[2] || ""}`;
  if (target === "/api/rpc/robinhood") throw new Error("Use the selected chain RPC endpoint");
  return { chainId: Number(match[1]) as DeploymentChainId, path: target };
}

export function createApp(
  configurePages?: (app: express.Express) => void,
  trustProxy: "loopback" | true = "loopback",
  runtime: Runtime = runtimeFromEnv(),
  shared: { ingressManaged?: boolean; previews?: PreviewQueue; challenge?: RiskChallenge;
    swapStore?: SwapStore; broadcast?: ConstructorParameters<typeof SwapService>[2]["broadcast"];
    chainConfig?: (chainId: DeploymentChainId) => Promise<RuntimeConfig>;
    /** The hosting runtime's maintenance cost record (Durable Object alarms); readiness reports it when present. */
    maintenance?: () => unknown } = {},
) {
const app = express(),
  service = new LaunchpadService(runtime);
const images = new TokenImages(runtime.secrets?.pinataJwt, service.store);
const posts = new TokenPosts({
  chainId: deploymentChain(runtime.config), store: service.store,
  token: address => service.token(address), uploadImage: body => images.upload(body),
  nftOwner: async token => {
    await service.assertNetwork();
    const blockNumber = await service.client.getBlockNumber({ cacheTime: 0 });
    return service.client.readContract({ address: token.nft!.contract, abi: parseAbi(["function ownerOf(uint256) view returns (address)"]),
      functionName: "ownerOf", args: [BigInt(token.nft!.tokenId)], blockNumber });
  },
  verifyContractSignature: async (signer, typedData, signature) => {
    await service.assertNetwork();
    const code = await service.client.getCode({ address: signer });
    if ((!code || code === "0x") && !signature.toLowerCase().endsWith("6492".repeat(16))) return false;
    return service.client.verifyTypedData({ address: signer, ...typedData, signature });
  },
});
const market = new MarketReader({
  store: service.store,
  apiKey: runtime.secrets?.coingeckoApiKey,
});
const musegod = new MusegodReader(service.client, service.runtime.config, () => service.assertNetwork(), undefined, service.store);
const musegodMarket = new MusegodMarketReader(service.runtime.config, service.store, { fetch: marketFetch("Bankr") });
const buyback = new BuybackReader(service.runtime.config.treasury, { environment: runtime.environment });
const robinhoodDisplayClient = runtime.config.mode === "fork" || deploymentChain(runtime.config) === 4663 ? service.client
  : createPublicClient({ chain: robinhood,transport: alchemyRpcTransport(4663,runtime.environment ?? {}) });
const buybackSummary = runtime.config.mode === "fork" ? null : new RobinhoodBuybackSummaryReader(robinhoodDisplayClient);
const buybackBatches = new BuybackBatchService(buyback, service.store, service.client, service.runtime.config, {
  environment: runtime.environment, robinhoodClient: robinhoodDisplayClient,
  destinationConfig: () => shared.chainConfig?.(4663) ?? Promise.reject(new BuybackError("SIGNING_DISABLED", "The explicit Robinhood recovery runtime is unavailable.")),
});
const buybackEngine = new BuybackEngineReader(service.client, (fresh = false) => service.config(fresh), () => service.tokens(), (address, engine, record) => service.engineClaimPreview(address, engine, record), service.store);
const baseCollector = deploymentChain(runtime.config) === 8453 && runtime.config.feeEngine && baseCollectorDeployment.constants.automationReceiver &&
  sameAddress(runtime.config.feeEngine,baseCollectorDeployment.collector.address ?? "") ? new BaseFeeQuoteReader({
  client:service.client,collector:runtime.config.feeEngine,verifiedGraph:{collector:runtime.config.feeEngine,
    automationReceiver:baseCollectorDeployment.constants.automationReceiver as Address},
  assets:()=>readTrustedBaseRecoveryAssets(service,runtime.config.feeEngine!),
}) : null;
const payments = new FirstBuyPaymentReader({ client: service.client, chainId: deploymentChain(runtime.config),
  rpcChainId: runtime.config.mode === "fork" && runtime.config.chainId === 31337 ? 31337 : deploymentChain(runtime.config), ...runtime.lifi, budget: service.store });
const swapPrices = new SwapQuotePrices(undefined,undefined,runtime.lifi.apiKey);
const swaps = new SwapService(deploymentChain(runtime.config), shared.swapStore ?? new MemorySwapStore(), {
  pools: async () => registeredPools(deploymentChain(runtime.config), await service.tokens()),
  token: shared.swapStore ? runtime.environment?.ALCHEMY_NOTIFY_API_KEY : undefined,
  broadcast: shared.broadcast,
  quote: pool => swapPrices.get(pool),
  quoteCached: pool => swapPrices.peek(pool),
  blockHash: async (block,signal) => (await createPublicClient({transport:http(runtime.rpcUrl,{retryCount:0,timeout:SWAP_BLOCK_TIMEOUT_MS,fetchOptions:{signal}})}).getBlock({blockNumber:BigInt(block)})).hash,
});
service.onTokensChanged = () => { void swaps.reconcile("https://musegod.fun").catch(() => {}); };
app.set("trust proxy", trustProxy);
app.disable("x-powered-by");
app.set("json replacer", (_key: string, value: unknown) =>
  typeof value === "bigint" ? value.toString() : value,
);

app.use((req, res, next) => {
  for (const [key, value] of Object.entries(securityHeaders(req.secure, runtime.environment?.NODE_ENV === "production")))
    res.setHeader(key, value);
  if(/^\/api\/webhooks\/alchemy(?:\/|$)/.test(req.path)&&!webhookKindForPath(req.path,deploymentChain(runtime.config))){res.status(404).json({error:'Not found'});return;}
  if (
    req.method === "POST" && !isWebhookPath(req.path) &&
    req.headers.origin &&
    req.headers.origin !== `${req.protocol}://${req.headers.host}`
  ) {
    res.status(403).json({ error: "Cross-site request rejected" });
    return;
  }
  next();
});
// Only this exact raw-body route bypasses browser Origin and challenge middleware.
const webhookRaw=express.raw({type:()=>true,limit:WEBHOOK_BODY_LIMIT,inflate:false});
app.post(["/api/webhooks/alchemy/v3","/api/webhooks/alchemy/v4"], (req,res,next) => {
  const kind=webhookKindForPath(req.path,deploymentChain(runtime.config))!;
  const ip=req.ip||"unknown",signature=typeof req.headers["x-alchemy-signature"]==="string"?req.headers["x-alchemy-signature"]:undefined;
  const admission=swaps.admitWebhook(ip,signature,req.headers["content-length"],req.headers["transfer-encoding"]);if(admission.status){res.setHeader("Retry-After","60");res.status(admission.status).json({accepted:false});return;}
  // Deadline, abort and raw-body errors (including length mismatches) before HMAC spend the source budget; HMAC releases first.
  const release=()=>{clearTimeout(timer);admission.release();},fail=()=>{clearTimeout(timer);admission.fail();},timer=setTimeout(()=>{fail();res.once('finish',()=>req.destroy());res.setHeader('Connection','close');res.status(408).json({accepted:false});},BODY_READ_DEADLINE_MS);
  req.once('aborted',fail);res.once('close',release);res.once('finish',release);
  webhookRaw(req,res,error=>{
    if(res.writableEnded)return;if(error){fail();next(error);return;}
    void swaps.ingest(req.body instanceof Uint8Array?req.body:new Uint8Array(),signature,kind,ip,release)
      .then(result=>{if(!res.destroyed)res.status(result.status).json({accepted:result.status===200});}).catch(next).finally(release);
  });
});

const ingress = new IngressLimiter(), challenges = shared.challenge ?? new RiskChallenge();
const previews = shared.previews ?? new PreviewQueue();
const uploadRate = new Map<string,{at:number;count:number}>();
app.use("/api", (req,res,next)=>{
  res.setHeader("Cache-Control","no-store");
  const admission=shared.ingressManaged ? null : ingress.admit(req.ip || "unknown",req.originalUrl,undefined,req.method);
  if(admission?.status) {res.setHeader("Retry-After","60");res.status(admission.status).json({error:"Service capacity is temporarily limited. Try again shortly."});return;}
  if(admission) {res.once("finish",admission.release);res.once("close",admission.release);}
  const risky=shared.ingressManaged ? req.headers["x-runtime-risk"] === "challenge" : admission?.challenge;
  if(!risky || runtime.config.mode === "fork") {next();return;}
  void challenges.verify(req.ip || "unknown",typeof req.headers["x-turnstile-token"] === "string" ? req.headers["x-turnstile-token"] : undefined,
    runtime.secrets?.turnstileSecret,req.hostname).then(valid=>{
    if(valid)next();
    else if(runtime.turnstileSiteKey && runtime.secrets?.turnstileSecret)res.status(403).json({error:"Please complete the security check to continue.",code:"CHALLENGE_REQUIRED",siteKey:runtime.turnstileSiteKey,action:"expensive_request"});
    else {res.setHeader("Retry-After","60");res.status(429).json({error:"Too many expensive requests. Try again shortly."});}
  }).catch(next);
});
const standardJson = express.json({limit:65_536}), recoveryJson = express.json({limit:262_144});
app.use((req,res,next) => (requestBodyLimitForPath(req.originalUrl) > 65_536 ? recoveryJson : standardJson)(req,res,next));
const route =
  (fn: (req: express.Request, res: express.Response) => Promise<unknown>) =>
  (req: express.Request, res: express.Response, next: express.NextFunction) => {
    Promise.resolve(fn(req, res)).catch(next);
  };
const isHidden = (record: TokenRecord) => hiddenTokens.get(String(record.deploymentChainId ?? deploymentChain(runtime.config)))?.has(record.address.toLowerCase()) === true;
const withHiddenFlag = (record: TokenRecord): TokenRecord => isHidden(record) ? { ...record, hidden: true } : record;
app.get("/healthz", (_req, res) => res.json({ status: "ok" }));
app.post("/api/token-images", route(async (req, res) => {
  const key = clientBucket(req.ip || "unknown"), now=Date.now();
  for(const [ip,row] of uploadRate)if(now-row.at>=60_000)uploadRate.delete(ip);
  if(uploadRate.size>=10_000)uploadRate.delete(uploadRate.keys().next().value!);
  const row=uploadRate.get(key)??{at:now,count:0};uploadRate.set(key,row);
  if(++row.count>10) {res.setHeader("Retry-After","60");res.status(429).json({error:"Too many image uploads. Try again in a minute."});return;}
  res.json(await images.upload(req.body));
}));
let readyCheck: Promise<boolean> | undefined,
  readyAt = 0;
app.get(
  ["/readyz", "/api/readyz"],
  route(async (_req, res) => {
    if (!readyCheck || Date.now() - readyAt > 15000) {
      readyAt = Date.now();
      readyCheck = Promise.all([
        service.assertNetwork(),
        service.store.health(),
      ])
        .then(() => true)
        .catch(() => false);
    }
    const ready = await readyCheck;
    const current = await service.config();
    res.status(ready ? 200 : 503).json({
      status: ready ? "ready" : "unavailable",
      chainId: service.runtime.config.chainId,
      writesEnabled: current.writesEnabled,
      signingPaused: current.signingPaused,
      controlRevision: current.controlRevision,
      blockReason: current.blockReason,
      swapStream: swaps.status(),
      ...(shared.maintenance ? { maintenance: shared.maintenance() } : {}),
      healthClass: !ready ? "site_unavailable" : current.signingPaused || !service.runtime.config.writesEnabled ? "expected_pause"
        : current.blockReason || service.runtime.config.feeEngine && !current.feeEngine ? "signing_dependency_unavailable" : "operational",
    });
  }),
);
app.get(
  "/api/market/summaries",
  route(async (req, res) => {
    const addresses = z
      .string()
      .max(1300)
      .parse(req.query.addresses)
      .split(",");
    if (addresses.length > 30) {
      res.status(400).json({ error: "At most 30 pools are allowed" });
      return;
    }
    const tokens = await Promise.all([...new Set(addresses)].map(a => service.token(addressSchema.parse(a))));
    const batch = await market.summaries(tokens);
    res.json(await Promise.all(batch.map(async row => {
      const token = tokens.find(t => t.address.toLowerCase() === row.address.toLowerCase())!;
      return swaps.store.coverage(token.poolId.toLowerCase()) ? { ...row, summary: await swaps.serve("summary",token.poolId.toLowerCase(),async () => row.summary) } : row;
    })));

  }),
);
app.post(
  "/api/launch/track",
  route(async (req, res) => {
    const { hash, planId } = z
      .object({ hash: hashSchema, planId: hashSchema })
      .parse(req.body);
    if (await service.store.pendingLaunchCount() >= 100) {
      res.status(429).json({ error: "The pending registration queue is full" });
      return;
    }
    try { await service.trackLaunch(hash as Hex, planId); }
    catch (error) {
      if (!(error instanceof LaunchClaimUnavailable)) throw error;
      // Queued, but its NFT claim is not yet held as submitted: a short 503 the client's API layer retries (src/lib/api.ts).
      res.setHeader("Retry-After", "1");
      res.status(503).json({ error: error.message, code: "LAUNCH_CLAIM_UNAVAILABLE" });
      return;
    }
    res.status(202).json({ status: "pending" });
  }),
);
app.get("/api/config", route(async (_req, res) => res.json(await service.config())));
app.get("/api/first-buy/prices", route(async (req, res) => {
  const pairedAsset = req.query.pairedAsset === undefined ? undefined : addressSchema.parse(req.query.pairedAsset);
  res.json(await payments.prices(pairedAsset));
}));
app.post("/api/first-buy/quote", route(async (req, res) => {
  const input = z.object({ account: addressSchema, fromToken: addressSchema, toToken: addressSchema,
    amount: z.string().max(40), slippageBps: z.number().int().refine(value => FIRST_BUY_SLIPPAGE_BPS.some(preset => preset === value)) }).strict().parse(req.body);
  firstBuyPaymentInput(deploymentChain(runtime.config),input);
  await service.preflightFirstBuyPayment(input.toToken, {fromToken:input.fromToken,account:input.account});
  res.json(await payments.quote(input));
}));
app.post("/api/first-buy/verify", route(async (req, res) => {
  const input = z.object({ quote: z.unknown(), hash: hashSchema }).strict().parse(req.body);
  res.json(await payments.verify({ quote: input.quote as Parameters<FirstBuyPaymentReader["verify"]>[0]["quote"], hash: input.hash as Hex }));
}));
app.get("/api/first-buy-lock/:address", route(async (req, res) =>
  res.json(await service.firstBuyLock(addressSchema.parse(req.params.address))),
));
app.get("/api/buyback/engine", route(async (_req, res) => {
  if (deploymentChain(runtime.config) === 4663) {
    const status = await buybackEngine.read();
    if (status.readId) res.setHeader("X-Buyback-Read-Id", status.readId);
    res.json(status); return;
  }
  res.json(baseCollector ? await baseCollector.status() : unavailableBaseCollectorStatus());
}));
app.get("/api/buyback/summary", route(async (_req,res) => {
  if (!buybackSummary) throw new BuybackError("FORK_UNAVAILABLE","Fork assets cannot use mainnet buyback totals.");
  res.json(await buybackSummary.read());
}));
let engineQuoting = false;
app.post("/api/buyback/engine/quote", route(async (req, res) => {
  if (deploymentChain(runtime.config) !== 4663) { res.status(410).json({ code: "AUTOMATIC_BASE_FEES", error: "Base fee conversion is managed by Splits native Automation. Public quote signing is unavailable." }); return; }
  const input = z.object({ token: addressSchema, amount: z.string().regex(/^[1-9]\d{0,77}$/), caller: addressSchema }).strict().parse(req.body);
  if (engineQuoting) { res.status(429).json({ error: "Another conversion preview is in progress. Try again shortly." }); return; }
  engineQuoting = true;
  try { res.json(await buybackEngine.conversionQuote(input.token, input.amount, input.caller)); }
  finally { engineQuoting = false; }
}));
function requireHistoricalBase() {
  if (runtime.config.mode !== "base" || runtime.config.chainId !== 8453)
    throw new BuybackError("WRONG_CHAIN", "Historical Relay recovery requires the explicit Base API.");
}
function publicBaseBatch(value: Record<string, unknown>) {
  const keys = ["id", "protocol", "sourceChainId", "destinationChainId", "collector", "kind", "status", "createdAt", "updatedAt", "poolId",
    "inputAsset", "amountIn", "receivedAmount", "refundedAmount", "burnedAmount", "claimHashes", "sourceHash", "sourceBlockNumber", "sourceBlockHash", "destinationHash"] as const;
  const result = Object.fromEntries(keys.filter(key => value[key] !== undefined).map(key => [key, value[key]]));
  return result;
}
app.get("/api/buyback/stats", route(async (_req, res) => {
  if (!buybackSummary) throw new BuybackError("FORK_UNAVAILABLE", "Fork assets cannot use mainnet data.");
  const summary = await buybackSummary.read();
  if (!summary.available || summary.totalSupply === null || summary.deadTotalMuse === null || summary.blockNumber === null)
    throw new BuybackError("STATS_UNAVAILABLE",summary.error ?? "Robinhood totals are unavailable.");
  const stats: MUSEGODStats = {source:"Robinhood Chain RPC",chainId:4663,tokenAddress:summary.tokenAddress,burnAddress:summary.burnAddress,
    symbol:"MUSEGOD",decimals:18,totalSupply:summary.totalSupply,deadBalance:summary.deadTotalMuse,blockNumber:summary.blockNumber,checkedAt:summary.checkedAt,scope:"global"};
  res.json({...stats,...(summary.stale?{stale:true}:{}),...(summary.error?{error:summary.error}:{})});
}));
app.post("/api/buyback/quote", route(async (_req, res) => res.status(410).json({ code: "MANUAL_BUYBACK_RETIRED", error: "New manual fee quotes have been replaced by Splits native Automation." })));
const buybackKind = z.enum(["approval", "deposit", "burn"]);
app.get("/api/buyback/batches", route(async (req, res) => {
  requireHistoricalBase();
  const limit = z.coerce.number().int().min(1).max(100).default(100).parse(req.query.limit);
  const before = req.query.before ? z.object({ sequence: z.string().regex(/^[1-9]\d{0,18}$/) }).strict().parse(JSON.parse(String(req.query.before))) : undefined;
  const rows = await service.store.buybackBatchPage(limit, before);
  const items = rows.filter(row=>!String(row.protocol).startsWith("internal_native_")).map(row => row.protocol === BASE_BUYBACK_PROTOCOL ? publicBaseBatch(row)
    : row.protocol === BASE_LEGACY_ACROSS_PROTOCOL ? publicBaseBatch(row)
    : !row.protocol && row.quote && row.hashes && row.steps ? buybackBatches.visible(row as any)
    : { id: row.id, protocol: "historical_unknown", status: "unknown" });
  const last = rows.at(-1);
  res.json(req.query.limit !== undefined ? { items, nextCursor: rows.length === limit && last ? { sequence: last.sequence } : null } : items);
}));
app.post("/api/buyback/batches", route(async (_req, res) => res.status(410).json({ code: "RELAY_RETIRED", error: "New manual Relay budgets and authorizations are retired." })));
app.get("/api/buyback/batches/:id/step", route(async (req, res) => {
  requireHistoricalBase();
  const id = hashSchema.parse(req.params.id), kind = buybackKind.parse(req.query.kind);
  const batch = await service.store.getBuybackBatch(id);
  if (kind !== "burn" && !(batch?.hashes as Record<string, string> | undefined)?.[kind])
    throw new BuybackError("RELAY_RETIRED", "Only a submitted historical source transaction may be replaced; new Relay spending is retired.");
  if (kind !== "burn") { res.json(await buybackBatches.submittedStep(id, kind)); return; }
  res.json(await buybackBatches.step(id, kind));
}));
app.post("/api/buyback/batches/:id/track", route(async (req, res) => {
  requireHistoricalBase();
  const body = z.object({ kind: buybackKind, hash: hashSchema }).strict().parse(req.body);
  res.json(await buybackBatches.track(hashSchema.parse(req.params.id), body.kind, body.hash));
}));
app.post("/api/buyback/batches/:id/reconcile", route(async (req, res) => {
  requireHistoricalBase();
  res.json(await buybackBatches.reconcile(hashSchema.parse(req.params.id)));
}));
app.get(
  "/api/stocks",
  route(async (_req, res) => res.json(await service.stocks())),
);
app.get(
  "/api/tokens",
  route(async (req, res) => {
    // Preserve the complete-array contract. New catalog clients opt in to
    // pagination; a truncated legacy array cannot signal its remaining rows.
    if(req.query.nft!==undefined){
      // The public, cross-origin listing of an NFT's coins (or of every NFT coin): never rejected or hidden ones.
      res.set("Access-Control-Allow-Origin","*");
      const nft=req.query.nft==="any" ? undefined : parseNftQuery(req.query.nft);
      res.json((await service.tokens()).filter(record=>isBoundNftCoin(record,nft) && !isHidden(record)));
      return;
    }
    if(req.query.limit===undefined && req.query.before===undefined){res.json((await service.tokens()).map(withHiddenFlag));return;}
    const limit=z.coerce.number().int().min(1).max(100).parse(req.query.limit ?? 50);
    const cursor=z.string().max(300).optional().parse(req.query.before);
    const before=cursor ? z.object({createdAt:z.number().int().nonnegative(),address:addressSchema}).strict().parse(JSON.parse(Buffer.from(cursor,"base64url").toString("utf8"))) : undefined;
    const rows=await service.store.tokenPage(limit,before);
    const items=listedTokens(rows,runtime.config.mode,deploymentChain(runtime.config)).map(withHiddenFlag);
    const last=rows.at(-1);
    const nextCursor=rows.length===limit && last ? Buffer.from(JSON.stringify({createdAt:last.createdAt,address:last.address})).toString("base64url") : null;
    res.json({items,nextCursor});
  }),
);
app.get("/api/musegod", route(async (_req, res) => res.json(await musegod.info())));
app.get("/api/musegod/market/:section", route(async (req, res) => {
  const section = z.enum(["summary", "candles", "trades"]).parse(req.params.section);
  const interval = section === "candles" ? z.enum(CHART_INTERVALS).parse(req.query.interval || "1h") : "1h";
  res.json(await swaps.serve(section, MUSE_POOL, () => section === "candles"
    ? musegodMarket.candles(interval, req.query.before) : musegodMarket[section](), interval,
    req.query.before === undefined ? undefined : Number(req.query.before)));
}));
app.post("/api/musegod/quote", route(async (req, res) => {
  const input = z.object({ side: z.enum(["buy", "sell"]), amount: z.string().max(100),
    slippageBps: z.number().int().min(1).max(500).default(100) }).strict().parse(req.body);
  res.json(await musegod.quote(input.side, input.amount, input.slippageBps));
}));
app.get(
  "/api/tokens/:address/market/:section",
  route(async (req, res) => {
    const token = await service.token(addressSchema.parse(req.params.address));
    const section = z
      .enum(["summary", "candles", "trades", "holders"])
      .parse(req.params.section);
    const interval = section === "candles" ? z.enum(CHART_INTERVALS).parse(req.query.interval || "1h") : "1h";
    const read = () => section === "candles" ? market.candles(token, interval, req.query.before) : market[section](token);
    const value = section === "holders" ? await read() : await swaps.serve(section, token.poolId.toLowerCase(), read, interval,
      req.query.before === undefined ? undefined : Number(req.query.before));
    res.json(value);
  }),
);
app.get(
  "/api/tokens/:address",
  route(async (req, res) => {
    const detail = await service.tokenDetail(addressSchema.parse(req.params.address));
    if (!detail) { res.status(404).json({ error: "Platform token not found", code: "TOKEN_NOT_REGISTERED" }); return; }
    res.json({ ...detail, token: withHiddenFlag(detail.token) });
  }),
);
// The coin owner's social links, saved by signing typed data (tasks/token-ip-detail-plan.md §5); no transaction, no gas.
app.post("/api/tokens/:address/profile", route(async (req, res) => res.json(await service.saveTokenProfile(req.params.address, req.body))));

app.get("/api/tokens/:address/posts", route(async (req, res) => res.json(await posts.list(req.params.address, req.query))));
app.post("/api/tokens/:address/posts", route(async (req, res) => {
  const result = await posts.publish(req.params.address, req.body, req.headers.authorization, req.headers["idempotency-key"]);
  res.status(result.duplicate ? 200 : 201).json(result);
}));
app.post("/api/tokens/:address/posts/images", route(async (req, res) => res.json(await posts.upload(req.params.address, req.body, req.headers.authorization))));
app.post("/api/tokens/:address/posts/:id/delete", route(async (req, res) => res.json(await posts.delete(req.params.address, req.params.id, req.body, req.headers.authorization))));
app.post("/api/tokens/:address/post-api-keys", route(async (req, res) => res.status(201).json(await posts.createKey(req.params.address, req.body, req.headers.authorization))));
app.post("/api/tokens/:address/post-api-keys/list", route(async (req, res) => res.json(await posts.listKeys(req.params.address, req.body, req.headers.authorization))));
app.post("/api/tokens/:address/post-api-keys/:id/revoke", route(async (req, res) => res.json(await posts.revokeKey(req.params.address, req.params.id, req.body, req.headers.authorization))));

app.get("/api/nft-treasury", route(async (req, res) => res.json(await service.nftTreasury(req.query.nft))));
// The create form's NFT check (holder or delegate, one coin per NFT, free tier); prepare re-checks everything.
app.get("/api/nft-status", route(async (req, res) => res.json(await service.nftStatus(req.query.nft, req.query.account))));
// The NFT step's wallet lists (tasks/nft-mode-wallet-picker.md §4); nft-status and prepare stay the authority.
app.get("/api/nft-collections", route(async (req, res) => res.json(await service.nftCollections(req.query.owner))));
app.get("/api/nft-tokens", route(async (req, res) => res.json(await service.nftTokens(req.query.owner, req.query.contract))));
// A platform-signed ETH price for the $10 NFT launch fee; the stablecoin fee needs no quote.
app.get("/api/launch-fee-quote", route(async (req, res) => res.json(await service.launchFeeQuote(req.query.payer))));
app.post(
  "/api/launch/validate",
  route(async (req, res) => {
    const { creator, data, signing } = z.object({
      creator: addressSchema,
      data: z.string().regex(/^0x(?:[0-9a-fA-F]{2})+$/).max(60_000),
      signing: z.boolean().optional(),
    }).strict().parse(req.body);
    res.json(await service.validateLaunch(creator, data as Hex, signing === true));
  }),
);
app.post(
  "/api/launch/prepare",
  route(async (req, res) => {
    const checkedConfig = await service.config(true);
    assertSigningEnabled(checkedConfig);
    const canonical=(value:unknown,depth=0):unknown=>{
      if(depth>30)throw new Error("Request nesting is too deep.");
      if(Array.isArray(value))return value.map(item=>canonical(item,depth+1));
      return value && typeof value==="object" ? Object.fromEntries(Object.entries(value).sort(([a],[b])=>a < b ? -1 : a > b ? 1 : 0).map(([key,item])=>[key,canonical(item,depth+1)])) : value;
    };
    const key=createHash("sha256").update(JSON.stringify(canonical(req.body))).digest("hex");
    const requestId=typeof req.headers["x-request-id"]==="string" && /^[a-f0-9-]{36}$/i.test(req.headers["x-request-id"]) ? req.headers["x-request-id"] : undefined;
    const plan=await previews.run(key,async()=>{
      let recovered=false;
      if(req.body.paymentRecovery) {
        const proof=z.object({quote:z.unknown(),hash:hashSchema}).strict().parse(req.body.paymentRecovery);
        const quote=proof.quote as Parameters<FirstBuyPaymentReader["verify"]>[0]["quote"];
        const checked=await payments.verify({quote,hash:proof.hash as Hex});
        if(checked.status!=="success" || typeof req.body.firstBuy?.amount!=="string" || !/^\d+(?:\.\d+)?$/.test(req.body.firstBuy.amount) || parseUnits(req.body.firstBuy.amount,quote.toToken.decimals).toString()!==checked.actualOutput || !sameAddress(quote.account,req.body.creator) || !sameAddress(quote.toToken.address,req.body.draft?.quoteAddress ?? ""))
          throw new Error("The recovery receipt does not match this creator and paired asset.");
        recovered=true;
      }
      return withRecoveryBudget(recovered,async()=>{
        const budget=await service.store.reserveBudget("prepare",Date.now(),recoveryBudget());
        if(!budget.allowed)throw new BudgetUnavailable(budget.retryAfter);
        const owner=randomUUID();
        if(!await service.store.reservePrepareSlot(owner))throw new BudgetUnavailable(2);
        let renewalWork:Promise<void>|undefined, leaseLost=false;
        // Keep the cross-chain slot while the SDK runs, including after a client disconnect.
        // A crashed runtime's lease expires after four minutes; a live long preview renews it.
        const renewal=setInterval(()=>{
          if(renewalWork || leaseLost)return;
          renewalWork=Promise.resolve().then(()=>service.store.reservePrepareSlot(owner)).then(held=>{if(!held)leaseLost=true;}).catch(()=>{leaseLost=true;}).finally(()=>{renewalWork=undefined;});
        },60_000);
        let plan;
        try {
          plan=await service.prepare(req.body.draft,req.body.creator,req.body.expectedCurvePolicy,req.body.firstBuy,req.body.options,checkedConfig);
        } finally {
          clearInterval(renewal);
          await renewalWork;
          await service.store.releasePrepareSlot(owner);
        }
        if(leaseLost)throw new BudgetUnavailable(2);
        return plan;
      });
    },requestId ? `${requestId}:${key}` : undefined);
    res.json({...plan,serverTime:Date.now()});
  }),
);
app.post("/api/launch/simulate", route(async (req, res) => {
  const { creator, data } = z.object({ creator: addressSchema,
    data: z.string().regex(/^0x(?:[0-9a-fA-F]{2})+$/).max(60_000) }).strict().parse(req.body);
  res.json(await service.simulateLaunch(creator, data as Hex));
}));
app.post(
  "/api/launch/register",
  route(async (req, res) => {
    const input = z.object({ hash: hashSchema, recoveryPlan: recoveryPlanSchema.optional() }).strict().parse(req.body);
    // The service re-encodes the frozen CreateParams and verifies exact
    // canonical transaction, receipt, fees and lock custody independently.
    res.json(await service.register(input.hash as Hex, input.recoveryPlan as LaunchPlan | undefined));
  }),
);
app.post(
  "/api/quote",
  route(async (req, res) => {
    const input = z
      .object({
        address: addressSchema,
        side: z.enum(["buy", "sell"]),
        amount: z.string(),
        slippageBps: z.number().int().min(1).max(500),
      })
      .parse(req.body);
    const quote = await service.quote(
      input.address,
      input.side,
      input.amount,
      input.slippageBps,
    );
    minimumOutput(BigInt(quote.amountOut), input.slippageBps);
    res.json(quote);
  }),
);
app.get(
  "/api/fees/:address",
  route(async (req, res) =>
    res.json(
      await service.fees(
        addressSchema.parse(req.params.address),
        addressSchema.parse(req.query.account),
      ),
    ),
  ),
);
const readMethods = new Set([
  "eth_chainId",
  "eth_blockNumber",
  "eth_call",
  "eth_getBalance",
  "eth_getCode",
  "eth_getTransactionReceipt",
  "eth_getTransactionByHash",
  "eth_getBlockByNumber",
  "eth_getTransactionCount",
  "eth_estimateGas",
  "eth_gasPrice",
  "eth_maxPriorityFeePerGas",
  "eth_feeHistory",
]);
app.post(
  ["/api/rpc", "/api/rpc/robinhood"],
  route(async (req, res) => {
    const body = z
      .object({
        jsonrpc: z.literal("2.0"),
        id: z.union([z.string(), z.number()]),
        method: z.string(),
        params: z.array(z.unknown()).max(10).default([]),
      })
      .parse(req.body);
    if (!readMethods.has(body.method)) {
      res.status(403).json({
        jsonrpc: "2.0",
        id: body.id,
        error: { code: -32601, message: "Read-only RPC method allowlist" },
      });
      return;
    }
    try {
      let result: unknown;
      if (req.path === "/api/rpc/robinhood") {
        if (service.runtime.config.mode === "fork") throw new Error("A local fork cannot query mainnet through the secondary RPC.");
        if (service.runtime.config.chainId === 4663) result = await service.rpcRequest(body.method, body.params);
        else result = await robinhoodDisplayClient.request({ method: body.method, params: body.params } as any);
      } else result = await service.rpcRequest(body.method, body.params);
      res.json({
        jsonrpc: "2.0",
        id: body.id,
        result,
      });
    } catch (error) {
      res.json({
        jsonrpc: "2.0",
        id: body.id,
        error: {
          code: -32000,
          message: redact(
            error instanceof z.ZodError ? errorMessage(error) : error,
          ),
        },
      });
    }
  }),
);
app.use("/api", (_req, res) => res.status(404).json({ error: "API endpoint not found" }));
configurePages?.(app);

app.use(
  (
    error: unknown,
    _req: express.Request,
    res: express.Response,
    _next: express.NextFunction,
  ) => {
    if (error && typeof error === "object" && "type" in error && error.type === "entity.too.large") {
      res.status(413).json({error:"Request body is too large"}); return;
    }
    if (error && typeof error === "object" && "type" in error && error.type === "entity.parse.failed") {
      res.status(400).json({error:"Invalid JSON request body"}); return;
    }
    if(error instanceof BudgetUnavailable){res.setHeader("Retry-After",String(error.retryAfter));res.status(429).json({error:error.message,code:"CAPACITY_LIMITED"});return;}
    if(error instanceof ProfileError){res.status(error.status).json({error:error.message,code:error.code});return;}
    if(error instanceof PostError){if(error.retryAfter)res.setHeader("Retry-After",String(error.retryAfter));res.status(error.status).json({error:error.message,code:error.code});return;}
    const status =
      error instanceof MarketUnavailable || (error instanceof NftLaunchError && error.code === "NFT_LIST_UNAVAILABLE")
        ? 503
        : error instanceof z.ZodError
          ? 400
          : 422;
    if (error instanceof MarketUnavailable)
      res.setHeader("Retry-After", String(Math.max(1, Math.ceil((Date.parse(error.nextRefreshAt) - Date.now()) / 1000))));
    res.status(status).json({
      error: redact(error instanceof z.ZodError ? errorMessage(error) : error, runtime.environment),
      ...(error instanceof BuybackError || error instanceof NftLaunchError
        ? { code: error instanceof NftLaunchError && error.code === "NFT_FEE_INVALID" && error.retry ? "NFT_FEE_PENDING" : error.code } : {}),
      ...(error instanceof MarketUnavailable
        ? {
            status: error.status,
            source: error.source,
            reason: error.reason,
            upstreamStatus: error.upstreamStatus,
            causes: error.causes,
            nextRefreshAt: error.nextRefreshAt,
          }
        : {}),
    });
  },
);
return { app, service, swaps };
}

export function createDualChainApp(
  configurePages?: (app: express.Express) => void,
  trustProxy: "loopback" | true = "loopback",
  runtimes: Runtime[] = process.env.CHAIN_MODE === "fork" ? [runtimeFromEnv()] : [runtimeFromEnv(4663), runtimeFromEnv(8453)],
) {
  const app = express();
  app.set("trust proxy", trustProxy);
  app.disable("x-powered-by");
  const chains = new Map<DeploymentChainId, ReturnType<typeof createApp>>();
  for (const runtime of runtimes) chains.set(deploymentChain(runtime.config), createApp(undefined, trustProxy, runtime, {
    chainConfig: async chainId => {
      const target = chains.get(chainId);
      if (!target) throw new BuybackError("SIGNING_DISABLED", "The explicit recovery network is unavailable.");
      return target.service.config(true);
    },
  }));
  const legacy = chains.get(4663) ?? (runtimes[0]?.config.mode === "fork" ? chains.get(deploymentChain(runtimes[0].config)) : undefined);
  if (!legacy) throw new Error("A Robinhood runtime is required for legacy API routes");
  app.use((req, res, next) => {
    for (const [key, value] of Object.entries(securityHeaders(req.secure, process.env.NODE_ENV === "production"))) res.setHeader(key, value);
    let selected: ReturnType<typeof chainApiRoute>;
    try { selected = chainApiRoute(req.path); }
    catch { res.status(400).json({ error: "Unsupported deployment network" }); return; }
    if (selected) {
      const target = chains.get(selected.chainId);
      if (!target) { res.status(422).json({ error: "The requested network is unavailable in this local fork" }); return; }
      const query = req.url.includes("?") ? req.url.slice(req.url.indexOf("?")) : "";
      req.url = selected.path + query;
      target.app(req, res, next);
    } else if (isWebhookPath(req.path)) { res.status(404).json({error:"Not found"}); return;
    } else if (req.path === "/api" || req.path.startsWith("/api/") || ["/healthz", "/readyz"].includes(req.path)) {
      legacy.app(req, res, next);
    } else next();
  });
  configurePages?.(app);
  return { app, swaps: new Map([...chains].map(([id, entry]) => [id, entry.swaps])), services: new Map([...chains].map(([chainId, entry]) => [chainId, entry.service])) };
}
