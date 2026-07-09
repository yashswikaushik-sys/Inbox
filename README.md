# Inbox

A from-spec engineering plan to build a **functional clone of an AI-powered unified inbox**
product (modeled on [kinso.ai](https://www.kinso.ai)), plus the reusable audit toolkit that
produced it.

## 📐 The build plan — [`docs/kinso-clone/`](./docs/kinso-clone/)

Built FROM SPECIFICATION (marketing site + stated features), not from an observed running
app. The four deliverables:

1. **[Feasibility flags](./docs/kinso-clone/01-feasibility-flags.md)** — adversarially-verified
   per-platform API feasibility. **Start here.**
2. **[Build plan](./docs/kinso-clone/02-build-plan.md)** — architecture, monorepo file/folder
   structure, MVP↔Phase-2 scoping, build sequence, cross-cutting concerns.
3. **[Data schema](./docs/kinso-clone/03-data-schema.md)** — Prisma + pgvector/RLS
   (runnable copy in [`packages/db/prisma/`](./packages/db/prisma/)).
4. **[Connector integration notes](./docs/kinso-clone/04-connector-integration-notes.md)** —
   per-platform API mechanics.

Start with the **[overview](./docs/kinso-clone/00-overview.md)** for the tech-stack
justification and — importantly — the access limitations that qualify the analysis.

> **The headline finding:** the marketed five-platform unified inbox is **not compliantly
> buildable**. Only **Gmail** has an official full-mailbox API. Slack is commercially gated;
> **WhatsApp, LinkedIn, and Instagram have no official path** to a consumer's personal inbox —
> the vendors who appear to do it use ToS-violating reverse-engineering. The recommended
> product is a **Gmail-first AI email app** with the rest as honest roadmap.

## 🔍 The audit toolkit — reusable

The reusable reverse-engineering audit toolkit that framed this work:

| File | Purpose |
| --- | --- |
| [`AUDIT-PROMPT.md`](./AUDIT-PROMPT.md) | Reusable three-phase audit prompt. |
| [`RECON-CHECKLIST.md`](./RECON-CHECKLIST.md) | Phase 1 reconnaissance checklist. |
| [`REPORT-TEMPLATE.md`](./REPORT-TEMPLATE.md) | Fill-in findings/report skeleton. |

## Ground rules (non-negotiable)

- **Observe, don't guess.** Every claim traces to something verifiable; reconstructed items
  are marked `[inferred]`, and things that couldn't be verified are flagged, not invented.
- **Never fabricate** an API endpoint, data field, or capability that wasn't observed or
  confirmed against official docs.
