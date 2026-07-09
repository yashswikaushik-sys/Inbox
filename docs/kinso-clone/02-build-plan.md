> Output (2) of 4 — the executable build plan. Companion docs:
> [`01-feasibility-flags.md`](./01-feasibility-flags.md) · [`03-data-schema.md`](./03-data-schema.md) · [`04-connector-integration-notes.md`](./04-connector-integration-notes.md) · [`00-overview.md`](./00-overview.md)

# Unified Inbox (Kinso.ai functional clone) — Definitive Build Plan

**Author:** Lead architect · **Date:** 2026-07-09 · **Status:** Executable v1

> **The single most important finding up front.** The marketing recon promises a five-platform unified inbox (Gmail, Slack, WhatsApp, LinkedIn, Instagram). The adversarially-verified feasibility research says that promise is **not compliantly buildable**. Only **Gmail** is a genuine full-mailbox API. **WhatsApp, Instagram, and LinkedIn have no official path** to read a consumer's personal inbox or send as them — every vendor that appears to do it (Unipile/Whapi/2Chat/etc.) is running ToS-violating reverse-engineered automation with active, ML-enforced ban risk. **Slack** is technically capable but commercially closed: bulk backfill is throttled to ~15 msgs/min for any distributable app, and the Marketplace is the only sanctioned distribution channel. This plan builds the product Kinso *markets* as far as the APIs *actually allow*, and is explicit at every step about where the spec's optimism breaks.

---

## 1. Architecture Overview

### 1.1 Stack (and why)

| Layer | Choice | Justification tied to the verified constraints |
|---|---|---|
| **Web/edge** | Next.js (App Router), RSC-first, on Vercel/Node | Webhook edge must verify + ack **within 3s (Slack)** and cannot do provider I/O inline; RSC gives fast server-rendered ranked inbox. |
| **API/service layer** | Node (TypeScript) service processes | Shared, long-lived, hold connection pools + Redis rate buckets. Not serverless — Gmail `history.list` walks and shared token buckets need persistent workers. |
| **Workers** | Node + **BullMQ (Redis)** | Native per-key grouping (serialize per account — required for Gmail `historyId` ordering), delayed jobs (backoff, `watch` renewal cron, adaptive polls), rate-limiter groups, DLQ. |
| **Primary DB** | **Postgres + pgvector** (`halfvec`, HNSW/cosine) | One system for messages, ACLs, **and** vectors → transactional indexing, native per-tenant filter predicates, RLS backstop. Comfortably >10M vectors/instance; MVP lives far below the ceiling. |
| **Cache/queue** | Redis | BullMQ backing store, shared token-bucket rate limiter, webhook delivery-id dedupe set, refresh-lock, short-lived DEK cache. |
| **Object store** | S3-compatible | Attachment bytes; encrypted-at-rest raw payloads too large for a row. |
| **Secrets** | **KMS (AWS/GCP/Vault Transit)** | Envelope encryption of OAuth tokens (per-record DEK under a KMS KEK). Non-negotiable given Google restricted-scope + CASA obligations. |
| **AI** | **Claude** (Haiku 4.5 classify/score, Sonnet 5 draft/summarize, Opus 4.8 style-build/VIP) + **Voyage** embeddings/rerank | Anthropic ships no first-party embedding model → Voyage `voyage-3-large`/`voyage-context-3` + `rerank-2.5`. |

**Language note:** Python is a fine alternative for the worker/AI tier (Celery/Dramatiq); interfaces below are TypeScript but language-agnostic.

### 1.2 Data-flow (text diagram)

```
                         ┌─────────────── PROVIDERS ───────────────┐
                         │ Gmail (Pub/Sub push)   Slack (Events)*   │  *Phase-2, self-owned WS only
                         └───────────────┬─────────────────────────┘
                                         ▼
   ┌──────────────────────────── WEBHOOK EDGE (Next.js) ───────────────────────────┐
   │ verify signature/OIDC → replay-window check → Redis SEEN(deliveryId)?          │
   │ → persist RawEvent envelope → enqueue → 200 (under platform ack deadline)      │
   └───────────────┬───────────────────────────────────────────────────────────────┘
                   ▼  (BullMQ, partitioned by accountId)
   ┌───────── WORKERS ─────────┐
   │ ingest.history  (Gmail history.list walk; SERIALIZED per account)             │
   │ ingest.hydrate  (messages.get → normalize() [pure] → upsert ON CONFLICT)      │
   │ attachments.fetch (lazy blob → object store)                                  │
   │ maintenance.watch (daily: re-issue users.watch before 7-day expiry)           │
   │ outbound.send  (idempotencyKey; Gmail RFC2822 In-Reply-To threading)          │
   └───────────────┬───────────────────────────────────────────────────────────────┘
                   ▼
   ┌────────── Postgres (messages, threads, contacts) + outbox event ─────────────┐
   └───────────────┬─────────────────────────────────┬─────────────────────────────┘
                   ▼ (message.ingested outbox)         ▼ (enrichment fan-out)
   ┌── embedding worker ──┐            ┌──────────── AI enrichment ───────────────┐
   │ clean+chunk → Voyage │            │ Haiku: label + priority-signals (1 call) │
   │ → pgvector upsert    │            │ Sonnet: contact memory (debounced batch) │
   └──────────────────────┘            │ Sonnet: morning briefing (nightly cron)  │
                   │                    │ Sonnet/Opus: draft reply (on-demand SSE) │
                   ▼                    └───────────────────┬──────────────────────┘
   ┌─────────── SEARCH: BM25 ⊕ dense → RRF → rerank-2.5 → recency re-score ───────┐
                                                           ▼
   ┌──────────── FRONTEND: RSC inbox + SSE realtime + streaming drafts ───────────┐
```

**Load-bearing invariants:** store `raw + normalized + normalizerVersion`; `normalize()` is a pure function; `UNIQUE(accountId, connector, dedupeKey)` upsert is the idempotency backstop under at-least-once delivery; **serialize per account, parallelize across accounts**; webhook edge only verifies+enqueues+acks; **the LLM never emits the final numeric priority score**.

---

## 2. Definitive Data Schema (Prisma + pgvector)

> The full schema (Prisma models + the pgvector/FTS/RLS raw migration + consistency notes)
> lives in **[`03-data-schema.md`](./03-data-schema.md)** and, as runnable artifacts, in
> `packages/db/prisma/schema.prisma` and `packages/db/prisma/migrations/0001_init_pgvector/migration.sql`.
>
> Entities: `User`, `ConnectedAccount`, `OAuthToken` (envelope-encrypted), `SyncState`,
> `Contact` / `ContactIdentity` / `ContactMemory`, `Thread`, `Message`, `Participant`,
> `Attachment`, `DeliveryState`, `Topic`, `Draft`, `StyleProfile`, `Briefing`, `MessageEmbedding` (pgvector).
> Load-bearing invariants: `UNIQUE(accountId, connector, dedupeKey)` idempotency backstop;
> `sentAt` orders within a thread; `prioritySignals` persisted for reproducible scores;
> `MessageEmbedding.userId` is the RLS tenant key.


## 3. Monorepo File/Folder Structure

```
kinso-clone/
├── turbo.json                       # Turborepo pipeline (build/lint/test/typecheck)
├── pnpm-workspace.yaml
├── docker-compose.yml               # postgres+pgvector, redis, minio (local dev)
├── .env.example
│
├── apps/
│   ├── web/                         # Next.js App Router (frontend + webhook edge)
│   │   ├── app/
│   │   │   ├── layout.tsx           # theme provider, fonts, Toaster
│   │   │   ├── (auth)/              # login, verify, onboarding, onboarding/connect
│   │   │   ├── (app)/
│   │   │   │   ├── layout.tsx       # RSC AppShell: user + connections + unread
│   │   │   │   ├── inbox/
│   │   │   │   │   ├── page.tsx            # RSC shell + ranked list
│   │   │   │   │   ├── @detail/            # parallel route: master-detail pane
│   │   │   │   │   │   ├── default.tsx
│   │   │   │   │   │   └── [threadId]/page.tsx
│   │   │   │   │   └── loading.tsx
│   │   │   │   ├── thread/[threadId]/page.tsx   # full-page (mobile/deep-link)
│   │   │   │   ├── search/page.tsx
│   │   │   │   ├── briefing/page.tsx           # RSC, cached daily
│   │   │   │   ├── contacts/[contactId]/page.tsx
│   │   │   │   └── settings/{connections,preferences,notifications}/page.tsx
│   │   │   ├── api/
│   │   │   │   ├── webhooks/[connector]/route.ts  # verify+dedupe+enqueue+ack (raw body!)
│   │   │   │   ├── stream/messages/route.ts        # SSE realtime (edge)
│   │   │   │   ├── drafts/generate/route.ts        # streaming draft (edge)
│   │   │   │   └── search/route.ts
│   │   │   └── actions/{drafts,triage,connections}.ts  # server actions (mutations)
│   │   ├── components/
│   │   │   ├── ui/                  # primitives: Button, Combobox, Dialog, Toast… (Radix+tokens)
│   │   │   ├── realtime/RealtimeProvider.tsx        # single EventSource → zustand
│   │   │   ├── inbox/               # MessageListClient, MessageCard, FilterBar, NewItemsPill
│   │   │   ├── thread/              # ThreadDetail, DraftComposer, DraftStreamView
│   │   │   ├── search/CommandPalette.tsx
│   │   │   └── briefing/, contacts/
│   │   ├── lib/{store.ts,keyboard.ts,api-client.ts}
│   │   └── styles/globals.css       # CSS-var token layer (fill hex from recon)
│   │
│   └── workers/                     # long-running Node worker processes (NOT serverless)
│       ├── src/
│       │   ├── index.ts             # BullMQ worker bootstrap, queue registration
│       │   ├── queues.ts            # ingest.webhook/history/hydrate, outbound.send, maintenance.watch…
│       │   ├── processors/
│       │   │   ├── ingest.history.ts    # Gmail history.list walk (serialized per account)
│       │   │   ├── ingest.hydrate.ts     # messages.get → normalize → upsert
│       │   │   ├── attachments.fetch.ts
│       │   │   ├── outbound.send.ts
│       │   │   ├── maintenance.watch.ts  # daily users.watch renewal (7-day expiry)
│       │   │   ├── embed.ts              # outbox → clean+chunk → Voyage → pgvector
│       │   │   └── ai/{label-score,contact-memory,briefing,style-build}.ts
│       │   └── scheduler.ts         # repeatable jobs (watch renew, nightly briefing, polls)
│       └── package.json
│
├── packages/
│   ├── db/                          # Prisma schema, migrations, generated client
│   │   ├── prisma/schema.prisma
│   │   └── src/{client.ts,rls.ts}   # rls.ts sets app.user_id per tx
│   ├── connectors/                  # ONE module per platform, Connector interface
│   │   ├── src/
│   │   │   ├── types.ts             # Connector, ConnectorCtx, RawEvent, NormalizedMessage
│   │   │   ├── registry.ts
│   │   │   ├── gmail/               # ✅ MVP: authorize, subscribe(watch), backfill,
│   │   │   │   ├── index.ts         #     streamInbound(history walk), normalize (pure), send
│   │   │   │   ├── normalize.ts     # golden-file tested; UNREAD→isRead, labels→booleans
│   │   │   │   └── webhook.ts       # Pub/Sub OIDC JWT verification
│   │   │   ├── slack/               # ⚠️ Phase-2, self-owned-workspace / internal-app ONLY
│   │   │   ├── whatsapp/            # ⛔ stub — infeasible via official API (see §4)
│   │   │   ├── linkedin/            # ⛔ stub — infeasible
│   │   │   └── instagram/           # ⛔ stub — infeasible
│   │   └── package.json
│   ├── ai/                          # Claude + Voyage clients, prompts, schemas
│   │   ├── src/
│   │   │   ├── claude.ts            # SDK wrapper, retry ladder, refusal handling
│   │   │   ├── routing.ts           # model selection (Haiku/Sonnet/Opus by priority/confidence)
│   │   │   ├── prompts/{taxonomy.ts,draft.ts,briefing.ts,style.ts}  # cached, frozen prefixes
│   │   │   ├── schemas.ts           # structured-output JSON schemas (Layer-A enum)
│   │   │   ├── priority.ts          # deterministic ⊕ LLM combination (LLM never emits score)
│   │   │   └── embeddings.ts        # Voyage voyage-3-large / rerank-2.5
│   │   └── package.json
│   ├── search/                      # hybrid retrieval: BM25 ⊕ dense → RRF → rerank → re-score
│   │   └── src/{query.ts,rrf.ts,rerank.ts,chunk.ts}
│   ├── crypto/                      # envelope encryption (KMS KEK + per-record DEK, AES-256-GCM)
│   │   └── src/{envelope.ts,kms.ts,dek-cache.ts}
│   ├── ratelimit/                   # Redis token-bucket, platform+account keyed, honors Retry-After
│   ├── core/                        # ULID, logger, normalized types shared web↔workers
│   └── config/                      # eslint (ban hex literals in components), tsconfig, tailwind preset
│
└── infra/
    ├── terraform/                   # KMS keys, Pub/Sub topic+subscription, Postgres, Redis, S3
    └── casa/                        # CASA DAST evidence, scope-justification docs, privacy policy
```

---

## 4. MVP vs Phase 2 — Scoped to Verified Feasibility

> **This is where the marketing spec and reality collide. Read the "Reality" column.**

### 4.1 Connectors

| Platform | Verified verdict | MVP? | Reality / what we actually ship |
|---|---|---|---|
| **Gmail** | `feasible_with_constraints` | ✅ **MVP (the only real connector)** | Full mailbox: backfill via `messages.list`, real-time via `users.watch`+Pub/Sub, send with RFC-2822 threading. **Blocker to public launch:** restricted scopes (`gmail.modify`) are hard-capped at **100 users** until OAuth app/brand verification **+ annual CASA** (~$540–$1k/yr, 4–12wk lead time). **Start CASA week 1.** |
| **Slack** | `heavily_restricted` | ❌ **Phase 2, degraded** | Technically reads own DMs/channels + sends as user. But: distributable apps throttled to **~15 msgs/min** on `conversations.history` (backfill infeasible) and **Marketplace is the only legal distribution channel** (5-install cold-start, ≤10wk review). **What we can ship in Phase 2:** live new-message ingest via Events API + send, with **no meaningful backfill**, and only for a workspace the user administers. Full backfill exists *only* as a self-hosted internal app that **cannot be commercially distributed**. Do not promise Slack history search. |
| **WhatsApp** | `infeasible` | ⛔ **Never (as marketed)** | **No official API reads a consumer's personal WhatsApp or sends as them.** Registering a number on the Cloud API *removes it from consumer WhatsApp*. Every "personal WhatsApp inbox" vendor uses ToS-violating QR reverse-engineering with active bans. Meta's 2026 AI policy also bars general-purpose LLM assistants from the Business Platform. **Do not build it. Do not imply it works.** |
| **LinkedIn** | `infeasible` | ⛔ **Never (as marketed)** | No official API for personal DMs. `w_member_social` = post/comment only. The only mailbox API (Compliance Events) is FINRA/SEC-gated, **closed to new partners**, and only a rolling ~28-day window. Vendor "solutions" = cookie-session scraping, ToS-violating, ban risk. |
| **Instagram** | `infeasible` | ⛔ **Never (as marketed)** | Messaging API requires a **Professional** account (personal accounts have **zero** API access) and backfill is capped at ~20 messages. No personal-inbox path. |

**Opinionated stance:** ship a **Gmail-first "AI email" product** (which Kinso's own primary headline actually is — *"the most productive email app"*), and market the multi-channel vision as roadmap. **Cross-channel unified inbox spanning WhatsApp/IG/LinkedIn is a compliance fiction** — any competitor "doing it" is one enforcement sweep from mass account bans. If a design partner insists on Slack, offer the **self-hosted internal-app** variant with the backfill and distribution caveats in writing.

### 4.2 Feature scoping (Gmail-centric)

| Feature | MVP | Phase 2 | Notes |
|---|---|---|---|
| Gmail connect + backfill + live sync + send | ✅ | | `newer_than:1y` first for fast time-to-value. |
| Normalized unified inbox (one connector) | ✅ | | Architecture is multi-connector; only Gmail populates it. |
| Auto-labelling (Layer-A fixed topics) | ✅ | | Haiku, cached taxonomy prefix, structured output. |
| Priority scoring (deterministic ⊕ LLM) | ✅ | | LLM never emits final score; signals persisted. |
| Universal semantic + hybrid search | ✅ | | BM25 ⊕ dense → RRF → `rerank-2.5`. Exact-match-heavy inbox needs hybrid. |
| Morning briefing | ✅ | | Nightly Sonnet cron per user timezone; consumes label+score. |
| Contact memory / pre-meeting cards | ✅ (basic) | ✅ (calendar-aware) | Rolling Sonnet summary; "before meetings" needs Calendar API (Phase 2). |
| AI-drafted replies + edit/approve/ignore | ✅ | | **Never auto-send.** Edit-diff feedback loop from day one. |
| Tone-matching style profile | ✅ (opt-in) | | Opus weekly build; **but see privacy/CASA constraint below.** |
| Layer-B dynamic tags (governed) | | ✅ | Nightly embedding-cluster + promote-on-recurrence. |
| Cross-platform "link related conversations" | | ✅ | Marketed as WA-contract-links-email; **impossible without WA.** Reframe as email-thread linking + attachment intelligence within Gmail. |
| Slack (live-only, self-admin workspace) | | ✅ | With backfill/distribution caveats. |
| Calendar/contacts intelligence | | ✅ | Google Calendar API (separate, lighter scope). |

---

## 5. Build Sequence / Milestones

**Critical path is Gmail restricted-scope verification** (4–12 weeks, external). It gates *public* launch, not development — you build against your own accounts (≤100-user cap) in parallel. **Kick off CASA + OAuth brand/app verification on day 1** or launch slips regardless of code readiness.

```
M0  Foundations (wk 1–2)
    Monorepo (Turbo/pnpm) · Postgres+pgvector+Prisma · Redis+BullMQ · KMS envelope-encryption
    package (crypto) · auth · Connector interface + registry.
    ▶ IN PARALLEL, START NOW: Google Cloud project, OAuth consent screen, brand verification,
      CASA Tier-2 engagement, privacy policy. (External clock.)

M1  Gmail ingestion end-to-end (wk 2–5)  ← core value
    authorize → token envelope-encrypt → users.watch → Pub/Sub webhook (OIDC verify) →
    ingest.history (serialized per account) → ingest.hydrate → normalize() [golden tests] →
    upsert ON CONFLICT. Backfill walk. maintenance.watch daily renewal.
    Failure edges: 404 historyId→bounded resync; 401→refresh→needs_reauth; 429→Retry-After.

M2  Inbox UI + realtime (wk 4–7)
    RSC inbox shell + MessageListClient island · SSE RealtimeProvider · parallel-route detail ·
    triage server actions (archive/snooze/read) with useOptimistic · design tokens from recon.

M3  AI enrichment lane (wk 6–9)   [build order per AI brief]
    (1) Haiku label+score (one call, cached taxonomy, structured output, LLM≠final score)
    (2) deterministic priority signals + combination formula (unit-tested golden set)
    (3) contact memory (debounced Sonnet)  (4) morning briefing (nightly cron)
    Graceful degradation: AI down ⇒ inbox still works, deterministic-only score, drafts disabled.

M4  Semantic search (wk 8–11)
    Transactional outbox → embed worker (Voyage voyage-3-large @1024 int8) → pgvector HNSW ·
    hybrid BM25⊕dense → RRF → rerank-2.5 → recency re-score · /v1/search (tenant from auth only).
    RLS enabled + per-tenant recall validation.

M5  Drafting + tone matching (wk 10–13)  [ship LAST — most sensitive]
    Opus weekly style-guide build (opt-in) + Voyage exemplar index · Sonnet streaming draft ·
    Haiku fact-check pass · edit/approve/ignore + edit-diff capture · per-user vector isolation.

M6  Launch-readiness (wk 12–16, gated by CASA)
    Complete OAuth verification + CASA Letter of Assessment · observability/alerting · cost caps ·
    load/replay tests · security review · lift 100-user cap → public.

Phase 2 (post-launch): Slack (live-only, self-admin, caveated) · Layer-B tags · calendar
    intelligence · pre-meeting cards.
```

**Dependency notes:** M4 search and M3 memory both consume M1 normalized messages; M3 label+score feeds M4 filters, M5 priority routing, and briefing. M5 drafting depends on M3 (recipient/priority routing) and Voyage index from M4.

---

## 6. Cross-Cutting Concerns

### 6.1 Security — token encryption / KMS
- **Envelope encryption, per-record DEK.** Random 256-bit DEK per token → AES-256-GCM encrypt token JSON → wrap DEK with KMS KEK → store `{ciphertext, iv, authTag, encryptedDek, kmsKeyId, keyVersion}`. GCM auth tag detects tampering. DEK cached in-memory (LRU, TTL seconds), **never persisted**.
- **Refresh behind a per-account Redis lock** (`lock:refresh:{accountId}`) so concurrent workers don't stampede/race-invalidate. Google rotates refresh tokens on use — always persist the returned one.
- **Explicit lifecycle states:** `active | needs_reauth | revoked`. On `invalid_grant` → `needs_reauth`, halt scheduling, surface reconnect. On disconnect → provider revoke + stop watch/subs + cancel repeatable jobs + purge/tombstone per policy.
- **Webhook verification (raw body only):** Gmail Pub/Sub OIDC JWT (verify `aud`/issuer/signature); Slack HMAC-SHA256 over `v0:{ts}:{rawBody}` + 5-min skew; Meta `X-Hub-Signature-256`. Read `await req.text()` **before** parsing.

### 6.2 Rate limiting
- **Shared Redis token-bucket, keyed by platform+account**, so all workers share budget. `ctx.rateLimiter.acquire(cost)` before every API call. On 429, feed the server's `Retry-After` back into the bucket and **requeue with that delay — do not count against the retry budget.**
- Gmail: ~250 quota units/user/sec + per-project daily; prefer `format=metadata`, batch `messages.get`. **Also enforce the daily *send* cap** (~500/day consumer, ~2,000/day Workspace) — separate from API quota, will bite a high-volume sender.
- **Forward-looking:** Gmail API is free today but Google added an 80M quota-unit/day billing threshold (effective 1 May 2026, charging later in 2026 w/ 90-day notice). Budget a possible future line item at scale.

### 6.3 Background jobs
- **BullMQ**, partition by `accountId` (groups / `lock:account:{id}`) → **Gmail history/hydrate never run concurrently per account** (historyId ordering); different accounts fully parallel. Hydrate is I/O-bound → high concurrency.
- Retry ladder: transient → exp backoff+jitter (base 1s, cap 5m, ~8 attempts) → DLQ; 429 → Retry-After (no budget burn); 401 → refresh+retry-once; 404 historyId → bounded resync (not a retry); 400 validation → DLQ+alert.
- Repeatable: daily `users.watch` renewal (7-day expiry, **renew daily** — a missed cycle stops push silently), nightly briefing per timezone, adaptive polls (Phase-2 Slack).

### 6.4 Observability
- Structured logs + trace IDs across edge→queue→worker. Metrics: webhook ack latency (must beat 3s Slack / platform deadlines), per-account backfill progress, `history.list` 404 rate, token-refresh failures, DLQ depth, per-platform 429 rate, **`cache_read_input_tokens` on the Haiku label endpoint** (alert if it trends to zero — a silent cache invalidator crept in), per-user/day AI spend, search p50/recall per tenant.

### 6.5 Cost controls
- **Batch API (50% off)** for all non-user-blocking AI: backfill labelling, memory updates, style rebuilds, embeddings.
- **Fold label+priority-signals into one Haiku call.** Decay is arithmetic — never re-call the LLM to age a message down.
- Prompt caching on frozen, sorted, timestamp-free prefixes (≥4096 tokens on Haiku to cache). Retrieval-bounded draft context (≤5 exemplars, last N turns). `count_tokens` (not tiktoken) before big batches. Per-user/day spend caps with graceful degradation (drop Opus→Sonnet, skip low-confidence re-draft) before hard-fail.
- pgvector: `halfvec`/int8 keeps HNSW RAM (the real cost driver) down; embed only *new* messages ongoing.

### 6.6 Privacy / compliance — **the part that constrains the AI feature set**
- **Google Limited Use is a hard constraint on the very AI features that define this product.** Restricted-scope Gmail data: **employees may NOT read it** (narrow security/legal/user-consented-debug only) → this limits manual QA, support tooling, and any staff-facing AI surface. Data **may not be used to train generalized/non-personalized AI models**, sold, or shared with ad/data brokers. **Design implication:** all tone-matching/style learning must be **per-user, in the user's own tenant, never pooled** to improve a shared model. Use Anthropic's zero-/low-retention config; the API is stateless and does not train on traffic.
- **Tone matching (using the user's own sent mail):** opt-in and revocable; the derived style guide is **human-readable and inspectable** (patterns + short snippets, not a private-corpus dump); full sent bodies live only in the user's own encrypted vector namespace (hard per-user isolation, never cross-pollinated); delete/purge → immediate rebuild-to-empty. Draft calls include only the current thread + the user's own exemplars + the compact style card.
- **CASA / restricted-scope operational reality:** annual re-assessment from the Letter-of-Assessment date or you lose access — a permanent recurring ops cost, not one-and-done. Unverified apps show scary "unverified app" warnings and are hard-capped at 100 users, so the MVP **cannot quietly scale past pilot** without finishing verification. A **send-only** posture (`gmail.send`, *sensitive* not *restricted*, no CASA) is a materially lighter gate — hold it as a fallback if CASA timing threatens launch, though it forfeits read/backfill (i.e. most of the product).
- **Never auto-send** any draft; every send is an explicit human action; drafts always visibly labeled AI-generated and editable; drafting toggleable per-contact/globally.

---

*End of build plan. The one recon item to fill before frontend polish: the concrete hex palette (brand ramp, priority-band colors, both-theme surfaces) — the token structure in `globals.css` is built to accept them with zero component edits.*