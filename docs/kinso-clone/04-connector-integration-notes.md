# Connector-by-Connector API Integration Notes

> Output (4) of 4. The practical integration mechanics per platform: official APIs, OAuth
> scopes, auth/review gates, how you actually get inbound + backfill + send, rate limits,
> and the gotchas that bite. Feasibility ratings and the "why" live in
> [`01-feasibility-flags.md`](./01-feasibility-flags.md); this doc is the how.

## The shared abstraction: `Connector`

Every platform implements one interface so the rest of the system never learns platform
quirks. `normalize()` is a **pure function** (raw provider payload → `NormalizedMessage`),
golden-file tested per connector.

```ts
// packages/connectors/src/types.ts
export interface Connector {
  type: ConnectorType
  authorize(ctx): Promise<{ externalId: string; scopes: string[] }>   // OAuth exchange
  subscribe?(ctx): Promise<{ watchExpiresAt?: Date }>                  // register push (Gmail watch)
  backfill(ctx, cursor?): AsyncIterable<RawEvent>                      // historical sync
  streamInbound(ctx, cursor): AsyncIterable<RawEvent>                  // deltas after a webhook ping
  send(ctx, msg: OutboundMessage, idempotencyKey: string): Promise<{ providerMsgId: string }>
  normalize(raw: RawEvent): NormalizedMessage                          // PURE, versioned
  verifyWebhook?(rawBody: string, headers): boolean
}
```

**Invariants that hold across all connectors:** the webhook edge only *verify → dedupe →
persist envelope → enqueue → ack* (never provider I/O inline); store `raw + normalized +
normalizerVersion`; `UNIQUE(accountId, connector, dedupeKey)` upsert is the idempotency
backstop under at-least-once delivery; **serialize work per account, parallelize across
accounts**; honor each platform's ack deadline (Slack 3s is the tightest).

---

## 1. Gmail ✅ (MVP — the reference implementation)

**Official APIs:** Gmail REST v1 (`users.messages.list/get`, `users.threads`,
`users.history.list`, `users.watch`, `users.messages.send`, `users.drafts`) + Google Cloud
**Pub/Sub** (required transport for push) + IMAP/SMTP legacy alternative.

**Scopes** (request the minimum that covers the product):
- `gmail.modify` **(restricted)** — read + label + send; the typical unified-inbox scope.
- `gmail.readonly` **(restricted)** — read/backfill only.
- `gmail.send` **(sensitive, no CASA)** — send-only fallback posture.
- `mail.google.com` **(restricted)** — full incl. IMAP/SMTP/delete; avoid unless needed.

**Auth / review gates:** Google Cloud project + OAuth consent screen → OAuth **app/brand
verification** (identity, homepage, privacy policy, scope justification, demo video) → **CASA
security assessment** (Tier-2 self-serve DAST) for restricted scopes → **annual
re-assessment**. Timeline 4–12+ weeks; **start day 1**. Until verified: "unverified app"
warning + hard 100-user cap.

**Inbound (real-time):**
1. `users.watch` → registers mailbox to your Pub/Sub topic; returns a `historyId` + expiry.
2. New mail → Pub/Sub push (OIDC-JWT-signed) carries `{emailAddress, historyId}` (no body).
3. Webhook edge verifies the OIDC JWT (`aud`/issuer/signature), dedupes on Pub/Sub
   `messageId`, enqueues `ingest.history`, acks.
4. Worker: `users.history.list(startHistoryId=lastKnown)` → new message IDs → `ingest.hydrate`
   (`messages.get`, `format=metadata` first for speed, then full) → `normalize()` → upsert.
- **Renew `watch` daily** (7-day expiry; a missed cycle stops push silently). `maintenance.watch` repeatable job.
- Max 1 notification/sec/user (excess dropped) — the `history.list` walk reconciles gaps.

**Backfill:** `messages.list` (500/page, paginate all), start with `newer_than:1y` for fast
time-to-value, then walk older. **Serialize per account** (historyId ordering); parallelize
across accounts.

**Send:** `users.messages.send` with an RFC-2822 MIME message; set `In-Reply-To`/`References`
+ `threadId` for correct threading. Idempotency key on `outbound.send`. **No window/templates/pricing.**

**Rate limits:** ~250 quota units/user/sec + per-project daily; batch `messages.get`. Enforce
the **daily send cap** (~500 consumer / ~2,000 Workspace) separately from API quota.

**Gotchas:** restricted-scope 100-user cap until CASA; Limited Use forbids staff reading
user mail + training generalized models on it; refresh tokens rotate on use (persist the new
one); `history.list` 404 (historyId too old) → bounded full resync, not a retry.

---

## 2. Slack ⚠️ (Phase 2 — live-only, self-admin workspace, caveated)

**Official APIs:** Web API (`conversations.list/history/replies`, `chat.postMessage`,
`search.messages`, `users.info`); **Events API** (real-time inbound via webhook/Socket Mode);
**RTS API + Slack MCP server** (GA Feb 2026, permissioned search-only, *not* for external
storage); **Discovery API** (eDiscovery/compliance only, Enterprise Grid, admin-granted).

**Scopes (user token `xoxp-`):** `channels:history`, `groups:history`, `im:history`,
`mpim:history`, matching `:read` scopes, `search:read`, `chat:write`, `users:read`, `team:read`.
Reading a user's own DMs requires **user** tokens — bot tokens cannot.

**Auth / review gates:** **Slack Marketplace** listing is effectively mandatory to escape the
non-Marketplace throttle and to comply with the Marketplace-only distribution term. Min **5
active installs** to submit; preliminary review ≤10 business days; functional review ≤10
weeks; per-workspace **admin approval** where org policy requires it.

**Inbound (real-time):** Events API `message.*` events → verify **HMAC-SHA256** over
`v0:{ts}:{rawBody}` (5-min skew) → **ack within 3s** → enqueue.

**Backfill:** `conversations.history`/`.replies`. **The wall:** non-Marketplace apps are
throttled to **1 req/min, 15 objects** (from 29 May 2025; existing installs 3 Mar 2026) →
meaningful backfill infeasible for a distributable app. `search.messages` (Tier-2, ~20/min,
~1000-result cap) is a partial supplement, not a full mirror. Full backfill only via an
**internal/custom app** (50+ req/min, 1000 objects) in a self-administered workspace — which
**cannot be commercially distributed**.

**Send:** `chat.postMessage` with the user token posts **as the user** (modern OAuth: token
type decides authorship; legacy `as_user` is classic-app only). No window/templates/pricing.

**Gotchas:** workspace-scoped, not a consumer inbox; employer workspaces gate on admin
approval; the sanctioned AI path (RTS/MCP) forbids external storage — antithetical to a
persistent inbox mirror. **Do not promise history search.**

---

## 3. WhatsApp ⛔ (stub — infeasible via official API)

**Official APIs:** WhatsApp **Cloud API** / legacy On-Premises / Business Management /
Business App — **all business-to-customer only.** The personal app has **no public API.**

- **Inbound:** webhooks deliver only messages sent **to a business number you control**,
  received **after** onboarding. No access to a user's peer-to-peer chats.
- **Backfill:** **no history endpoint exists.** None.
- **Send:** only from a provisioned business number (business identity, not the user);
  24-hour service window for free-form, **pre-approved templates** + **per-message billing**
  (since 1 Jul 2025) outside it. Media URLs expire (~5 min) → fetch attachments promptly.
- **Blockers:** number registration is mutually exclusive with the consumer app; migration
  doesn't transfer history; **2026 AI policy bars general-purpose LLM assistants**; every
  "personal WhatsApp inbox" vendor uses ToS-violating QR reverse-engineering.
- **Build action:** ship a `whatsapp/` stub implementing `Connector` that throws
  `NotSupportedError` with a link to this note. **Do not implement ingestion.** If a
  business-messaging (customer-service) product is ever in scope, that is a *different
  product* on the Cloud API, not a personal-inbox connector.

---

## 4. LinkedIn ⛔ (stub — infeasible)

**Official APIs:** Marketing Developer Platform (`w_member_social` = **UGC post/comment
only**); **Compliance Events API** (Compliance Partner Program); Recruiter System Connect /
Sales Navigator (enterprise seats); Pages/organization messaging (partner integration).

- **Inbound / backfill / send of personal DMs:** **not offered to third parties.** The
  Messaging API is **not part of** the Marketing Developer Platform and is unavailable for
  commercial/self-serve integrations.
- The only mailbox-touching surface (Compliance Events) is **FINRA/SEC-gated, paid,
  archival-only, a ~28-day rolling changelog, and closed to new partners.**
- Vendor "solutions" = cookie/session browser automation → ToS violation, ban risk.
- **Build action:** `linkedin/` stub throwing `NotSupportedError`. An official
  **organization/Page** messaging integration exists but is not a personal inbox — out of scope.

---

## 5. Instagram ⛔ (stub — infeasible)

**Official APIs:** Messenger Platform for Instagram / Instagram Graph API — **Professional
(Business/Creator) accounts only.** Personal accounts: **zero API access.**

- **Inbound:** only messages routed to the connected **professional** account.
- **Backfill:** one-time **~20-message** cap per conversation; no personal-history read.
- **Send:** professional accounts only, `POST /{ig-id}/messages`, **24-hour window**;
  `human_agent` tag → 7 days but **human-only**; ~200 automated DMs/hour throttle; legacy
  tags deprecate (error 100) ≈ 27 Apr 2026.
- **Gates:** App Review + Business Verification (Advanced Access) to serve accounts you don't
  own — weeks-to-months, often rejected; ~25 test users pre-approval. Unofficial libs → bans.
- **Build action:** `instagram/` stub throwing `NotSupportedError`.

---

## Practical connector build order

1. **Gmail, end-to-end** — it *is* the product's core value and the reference for the
   `Connector` interface, the webhook edge, the per-account serialized worker, and
   `normalize()` golden tests.
2. **Stubs** for WhatsApp / LinkedIn / Instagram that fail loudly and point here — so the
   registry, UI "connect" states, and settings can render the roadmap honestly without
   pretending these work.
3. **Slack (Phase 2)** — Events API live ingest + `chat.postMessage` send, **no backfill**,
   self-admin workspace only, with the Marketplace/distribution caveats surfaced in the
   connect flow.
