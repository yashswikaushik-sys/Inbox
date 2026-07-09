# Unified Inbox (Kinso.ai functional clone) — From-Spec Build Plan

**Date:** 2026-07-09 · **Nature:** built FROM SPECIFICATION (marketing site + stated
features), not from an observed running app.

This directory is the deliverable for a from-spec build of an AI-powered unified-inbox
product modeled on [kinso.ai](https://www.kinso.ai). Read in this order:

| Doc | Output | What's in it |
|---|---|---|
| **00-overview.md** (this) | — | Access limitations, assumptions, tech-stack recommendation + justification |
| [**01-feasibility-flags.md**](./01-feasibility-flags.md) | (1) | Adversarially-verified per-platform API feasibility — **read this first, it reshapes the product** |
| [**02-build-plan.md**](./02-build-plan.md) | (2) | Architecture, monorepo file/folder structure, MVP↔Phase-2 scoping, build sequence, cross-cutting concerns |
| [**03-data-schema.md**](./03-data-schema.md) | (3) | Prisma schema + pgvector/FTS/RLS migration (mirrored in `packages/db/prisma/`) |
| [**04-connector-integration-notes.md**](./04-connector-integration-notes.md) | (4) | Per-platform API mechanics: scopes, endpoints, sync, send, gotchas |

## The headline finding

The marketing spec promises a five-platform unified inbox. **Only Gmail is buildable via an
official, ToS-compliant API.** Slack is technically capable but commercially gated (backfill
throttled, Marketplace-only distribution). **WhatsApp, LinkedIn, and Instagram have no
official path** to read a consumer's personal inbox or send as them — every vendor that
appears to is running reverse-engineered automation that violates ToS with active ban risk.
The recommended product is therefore a **Gmail-first AI email app** (which is Kinso's own
primary headline) with the multi-channel vision framed honestly as roadmap. Full reasoning
in [01-feasibility-flags.md](./01-feasibility-flags.md).

## Tech-stack recommendation (and why — tied to the verified constraints)

| Layer | Choice | Justification |
|---|---|---|
| Web/edge | **Next.js (App Router), RSC-first** | Webhook edge must verify+ack within platform deadlines (Slack 3s) and can't do provider I/O inline; RSC renders the ranked inbox fast server-side. |
| Service/workers | **Node (TS) long-lived processes + BullMQ (Redis)** | **Not serverless** — Gmail `history.list` walks and shared token-buckets need persistent workers. BullMQ gives per-account serialization (required for `historyId` ordering), delayed jobs (backoff, daily `watch` renewal), and a DLQ. |
| Primary DB | **Postgres + pgvector** (`halfvec`, HNSW/cosine) | One system for messages, ACLs, **and** vectors → transactional indexing, native per-tenant filter predicates, RLS backstop. Comfortably handles MVP scale. Avoids operating a separate vector DB early. |
| AI | **Claude** — Haiku 4.5 (classify/score), Sonnet 5 (draft/summarize), Opus 4.8 (style-build/VIP) + **Voyage** (`voyage-3-large`, `rerank-2.5`) | Task-tiered model routing controls cost/latency; Anthropic ships no first-party embedding model, so a dedicated embedding+rerank provider is required for search. |
| Secrets | **KMS envelope encryption** (per-record DEK under a KMS KEK, AES-256-GCM) | Non-negotiable given Google restricted-scope + CASA obligations on stored OAuth tokens. |

The original spec's stack suggestion (Next.js + Tailwind; Node/Python per-connector service
layer normalizing into one schema; LLM + vector DB; OAuth2 with encrypted tokens) is
**sound and adopted essentially as-is** — the refinements above are (a) *not serverless* for
the worker tier, (b) pgvector over a standalone vector DB for MVP simplicity, and (c) a
concrete model-routing + embeddings choice.

## Assumptions & access limitations — read before trusting the design details

Per the audit's own rules, here is what was and wasn't verifiable:

- **The live product was not observed.** This is a from-spec build; every feature traces to
  marketing copy, marked as *described, not verified behavior*.
- **The marketing site could not be fetched this session.** The environment's egress gateway
  **blocked all outbound HTTPS (403 CONNECT)** — kinso.ai, the Webflow mirror, and all demo
  URLs were unreachable. Only `WebSearch` worked. So the **feature list and positioning come
  from search-index summaries of kinso.ai and third-party coverage, not a direct page fetch.**
- **No design tokens were observed.** Color palette, hex values, typography, spacing, and
  light/dark scheme **could not be inspected** and are **deliberately not invented.** The
  frontend design system is built as a CSS-variable token layer with the concrete palette
  left as the one explicit fill-in (`globals.css`). Do **not** treat any color in this plan
  as authoritative — there are none.
- **The demo videos were not watched.** The `.webm` files and the YouTube walkthrough are not
  frame-analyzable; **no UI detail was derived from any video.** UX specifics in the frontend
  section are conventional patterns for this product category, not observations of Kinso's UI.
- **Tech signals are unconfirmed.** The site is *reported* to use Framer (demo assets on
  framerusercontent.com); a `kinso-site.webflow.io` mirror also appears in search, so even the
  marketing-site framework is unverified.
- **The platform feasibility claims are the most rigorously grounded part.** They were
  researched against official developer docs via search and then **adversarially re-verified**;
  all five held at high confidence. Where a primary Meta/Google doc URL was itself blocked by
  the egress gateway, that is noted inline (e.g. the exact Instagram tag-deprecation date is
  "high-but-not-primary-confirmed").
- **Nothing here is fabricated.** No API endpoint, scope, or data field is asserted that
  wasn't found in official docs or reasonably inferred; inferred items are marked as such.

## Two separate build targets (do not conflate)

1. **Marketing/landing page** — fully clonable now; a static Next.js/Framer-style page. Not
   detailed here because the site couldn't be fetched for its exact design; build it once the
   palette/copy are captured directly.
2. **The application** — the from-spec build this deliverable specifies.
