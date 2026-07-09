# Feasibility Flags — Per-Platform Integration

> Output (1) of 4. Every verdict below was produced by research against current (2026)
> official docs **and then adversarially fact-checked by a second independent pass that
> tried to refute it.** All five verdicts survived at **high confidence**. Ratings use the
> use case that actually matters for a unified inbox: *can a third-party app read a
> consumer/prosumer user's **own** inbox (inbound + existing history) and send as them,
> via an official, ToS-compliant API?*

## The one finding that reshapes the whole product

The marketing spec promises a five-platform unified inbox (Gmail, Slack, WhatsApp,
LinkedIn, Instagram). **Only Gmail supports that model via an official API.** The other four
range from *commercially gated* (Slack) to *outright infeasible for personal accounts*
(WhatsApp, LinkedIn, Instagram). Every product that appears to unify personal
WhatsApp/LinkedIn/Instagram DMs is running **unofficial reverse-engineered automation that
violates the platform's ToS and carries active, ML-enforced account-ban risk.** This is not
a gap you engineer around — it is a compliance wall. Build a **Gmail-first AI email product**
(which is Kinso's own primary headline — *"the most productive email app"*) and treat the
rest as roadmap with honest caveats.

## Summary table

| Platform | Rating | Read inbound? | Read existing history (backfill)? | Send as the user? | MVP stance |
|---|---|---|---|---|---|
| **Gmail** | 🟢 `feasible_with_constraints` | ✅ `users.watch` + Pub/Sub | ✅ full mailbox (`messages.list`) | ✅ `messages.send` (RFC-2822 threading) | **Build now** (the only real connector) |
| **Slack** | 🟠 `heavily_restricted` | ✅ Events API | ⚠️ throttled to ~15 msgs/min for any distributable app → backfill infeasible | ✅ `chat.postMessage` (user token) | **Defer to Phase 2**, live-only, self-admin workspace |
| **WhatsApp** | 🔴 `infeasible` | ❌ business-endpoint traffic only | ❌ no backfill endpoint anywhere | ❌ only from a provisioned business number, not the user | **Skip** |
| **LinkedIn** | 🔴 `infeasible` | ❌ no personal-inbox API | ❌ only a gated, ~28-day compliance changelog (closed to new partners) | ❌ `w_member_social` is post/comment only | **Skip** |
| **Instagram** | 🔴 `infeasible` | ❌ Professional accounts only; routed traffic only | ❌ ~20-message one-time cap, professional accounts only | ⚠️ Professional accounts only, 24h window | **Skip** |

---

## Gmail — 🟢 feasible_with_constraints · confidence: high

**Verdict held on adversarial review.** Gmail is the genuine outlier: a true full-mailbox API.

- **Read inbound:** `users.watch` registers the mailbox against a Cloud Pub/Sub topic you own; new mail publishes a lightweight `{emailAddress, historyId}` watermark (not the body). Then `users.history.list` fetches the delta. Polling `messages.list` is a supported fallback.
- **Read existing history (the differentiator):** `users.messages.list` enumerates the **entire** mailbox (all labels, 500/page, fully paginated); `messages.get`/`threads.get` return full content. A real personal-inbox backfill — not just endpoint traffic. `history.list` handles incremental delta sync afterward.
- **Send:** `users.messages.send` / `drafts.send` sends as the user with proper `In-Reply-To`/`References` threading. **No 24-hour window, no templates, no per-message fee.**

**Constraints (the real cost):**
- Read scopes (`gmail.readonly`, `gmail.modify`, `mail.google.com`) are **RESTRICTED** → hard-capped at **100 users** until OAuth app/brand verification **+ an annual CASA security assessment** (Tier-2 self-serve DAST ≈ **$540–$1k/yr**; older manual Tier-3 ran $15k–$75k). **Re-passed every 12 months** from the Letter-of-Assessment date or access is lost. End-to-end timeline ≈ **4–12+ weeks**.
- `gmail.send` alone is only **SENSITIVE** (no CASA) — a materially lighter gate. A send-only fallback posture exists if CASA timing threatens launch (but it forfeits read/backfill — i.e. most of the product).
- **Limited Use policy:** your employees generally **may not read** users' restricted-scope Gmail data; data **may not** be sold, sent to ad/data brokers, or used to **train generalized/non-personalized AI models**. → all tone-matching must be per-user, in-tenant, never pooled.
- `users.watch` **expires within 7 days** → renew **daily** (a missed cycle stops push silently, no error).
- Daily **send** cap (~500/day consumer, ~2,000/day Workspace), separate from API quota. Forward-looking: Google added an 80M quota-unit/day billing threshold effective 1 May 2026 (charging later in 2026 with 90-day notice) — free today, budget a future line item at scale.

---

## Slack — 🟠 heavily_restricted · confidence: high

**Verdict held.** Technically Slack *does* expose the user's own DMs/channels and can send as them — but the commercial path is deliberately closed.

- **Read/send are technically real:** `conversations.history`/`conversations.replies` with a **user token** (`channels/groups/im/mpim:history`) read the user's real messages; `chat.postMessage` with a user token posts as them (no window/templates/pricing); Events API delivers new inbound.
- **Why it's still "heavily restricted":**
  - Since **29 May 2025**, non-Marketplace/"unlisted" apps are throttled to **1 request/minute, 15 objects** on `conversations.history`/`.replies` — explicitly to stop bulk conversational-data export. **Real backfill is infeasible** for a distributable app. From **3 Mar 2026** this hits existing installs too.
  - The **Marketplace is the only sanctioned channel** to commercially distribute a Slack app (min 5 installs to submit, preliminary review ≤10 business days, functional review ≤10 weeks, least-privilege scrutiny that disfavors whole-inbox scopes). Chicken-and-egg cold start.
  - Slack is **workspace-scoped**: the highest-value messages live in **employer** workspaces where an admin must approve the app — a consumer can't self-clear that.
  - Slack's sanctioned 2026 path (RTS API / MCP server, GA Feb 2026) is **permissioned search-only**, explicitly designed so partners do **not** store/export Slack data externally — the opposite of a persistent external inbox mirror.
- **Narrow exemption:** an **internal/custom app** in a workspace the user personally administers is exempt from the throttle (full backfill possible) — but such an app **cannot be commercially distributed**.
- **MVP stance:** defer to Phase 2. If a design partner insists, ship a **live-only** connector (Events API ingest + send, **no meaningful backfill**) for a workspace the user administers, with the distribution caveat in writing. **Do not promise Slack history search.**

---

## WhatsApp — 🔴 infeasible · confidence: high

**Verdict held.** There is **no official, ToS-compliant Meta API** to read a consumer's own existing WhatsApp chats, mirror their personal inbound, or reply as their personal identity.

- The personal WhatsApp app has **no public API**. The only official surfaces (WhatsApp **Cloud API**, legacy On-Premises, Business Management, Business App) are strictly **business-to-customer**: you only receive messages sent **to a business number you control**, via forward-going webhooks.
- **No history-backfill endpoint exists anywhere.** Webhooks only deliver messages received **after** onboarding.
- Registering a number on the Cloud API **de-registers it from the consumer app** (mutually exclusive); migrating a number **does not transfer chat history**. E2E encryption means Meta itself has no plaintext to hand over.
- **Can't send as the user:** only from a provisioned business number, under that business's identity — gated by the **24-hour customer-service window** (free-form) + **pre-approved templates** for business-initiated messages, **billed per delivered message** (per-message model since 1 Jul 2025).
- Meta's **2026 AI policy** (all users 15 Jan 2026) additionally **bars general-purpose/assistant-style LLM chatbots** from the Business Platform — hostile even on the compliant path.
- Every "personal WhatsApp unified inbox" vendor (Unipile, Whapi, 2Chat) uses **unofficial WhatsApp Web/multi-device QR reverse-engineering** that violates ToS with active ban risk.
- **MVP stance:** skip. Do not build it; do not imply it works.

---

## LinkedIn — 🔴 infeasible · confidence: high

**Verdict held.** No official LinkedIn API lets an independent app read a consumer's personal message inbox, ingest inbound DMs, or send DMs on their behalf.

- `w_member_social` grants **post/comment/like (UGC) only** — it does **not** read or send messages. Assuming otherwise → `Not Enough Permissions` errors.
- The **only** mailbox-touching API is the **Compliance Events API** (Compliance Partner Program): private, paid, **FINRA/SEC-gated**, archival-only, a **rolling ~28-day changelog** (not a full backfill), and **currently not accepting new partners**. A productivity app doesn't qualify on eligibility, use case, or availability.
- Official messaging that exists is enterprise/seat-based (Recruiter System Connect, Sales Navigator) or Pages/organization-level — **never a personal member inbox**.
- Every practical "LinkedIn inbox" vendor (Unipile, ConnectSafely, nubela, HeyReach) uses **unofficial cookie/session browser automation** violating LinkedIn's User Agreement (anti-automation/anti-scraping) with account-ban risk.
- **MVP stance:** skip.

---

## Instagram — 🔴 infeasible · confidence: high

**Verdict held.** For pulling a consumer's **own** Instagram DMs (existing + live) into an external inbox and sending on their behalf, the official path is infeasible.

- Meta's messaging APIs work **only on Instagram Professional (Business/Creator) accounts**. **Personal accounts have zero API access** — and most consumers use personal accounts.
- **No official read of pre-existing personal DM history.** The Conversations API (`GET /me/conversations`, `GET /{conversation-id}/messages`) exposes only threads routed to the connected **professional** account, and its **one-time backfill is capped at ~20 most recent messages** per conversation. (New traffic accrues in full afterward — but a user's pre-existing personal history still can't be read.)
- **Send:** professional accounts only, `POST /{ig-id}/messages`, bounded by a **24-hour window**; the `human_agent` tag extends to 7 days but is **human-only** (automated sends outside the window are blocked, ~400 error, risk API loss). Legacy message tags deprecate (error 100) ≈ 27 Apr 2026. ~200 automated DMs/hour/account throttle.
- **App Review + Business Verification** (Advanced Access) required to serve accounts you don't own — weeks-to-months, frequently rejected. Only ~25 test users pre-approval. Unofficial DM libraries (instagrapi, etc.) violate Platform Terms, have drawn DMCA takedowns and bans.
- **MVP stance:** skip.

---

## What this means for the spec's Phase-2 items

- **#8 Contextual auto-linking across platforms** — the marketed example (a contract on WhatsApp surfaced next to the email that requested it) is **impossible without WhatsApp ingestion**, which is infeasible. **Reframe** as *email-thread linking + attachment intelligence within Gmail* (and, later, Slack-live + Gmail).
- **#9 Cross-platform reply-and-continue** — depends on platform send APIs that, for WhatsApp/LinkedIn/Instagram, either don't send as the user or don't exist for personal accounts. **Not a guaranteed build; largely infeasible as marketed.** Slack send works (Phase 2, caveated).
- **#10 Voice control / #11 keyboard shortcuts** — platform-agnostic UI features, feasible whenever prioritized (keyboard system is cheap and worth pulling earlier).
