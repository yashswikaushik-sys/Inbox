# Inbox — Reverse-Engineering Audit Toolkit

A small, reusable toolkit for running a full-scope reverse-engineering audit of a
live website or web app **before a rebuild**. It turns an ad-hoc "please analyze
this site" request into a repeatable, three-phase engineering process with a
fixed output contract.

## Why this exists

This repo was seeded from a reverse-engineering audit request whose **target URL
was never supplied** (the prompt still carried a `{{PASTE_URL_HERE}}` placeholder).
An audit is only as good as what was actually observed on the target, so rather
than invent a site and fabricate findings, the request was converted into the
tooling below. Point it at a real URL and it produces a real audit.

## Contents

| File | Purpose |
| --- | --- |
| [`AUDIT-PROMPT.md`](./AUDIT-PROMPT.md) | The reusable audit prompt. Fill in the target + scope and hand it to a capable coding/browsing agent. |
| [`REPORT-TEMPLATE.md`](./REPORT-TEMPLATE.md) | The fill-in report skeleton the audit must produce (Phase 1 recon → Phase 2 analysis → Phase 3 rebuild prompt). |
| [`RECON-CHECKLIST.md`](./RECON-CHECKLIST.md) | The Phase 1 reconnaissance checklist as concrete, tickable items so nothing gets skipped. |

## How to use

1. Open [`AUDIT-PROMPT.md`](./AUDIT-PROMPT.md), replace `{{TARGET_URL}}` and
   `{{SCOPE}}`, and give it to an agent that can fetch, render, and inspect a
   live page (DOM, network, headers).
2. Work top-to-bottom through [`RECON-CHECKLIST.md`](./RECON-CHECKLIST.md) during
   Phase 1 — do not skip recon to save time.
3. Capture output in a copy of [`REPORT-TEMPLATE.md`](./REPORT-TEMPLATE.md).

## Ground rules (non-negotiable)

- **Observe, don't guess.** Every claim must trace to something seen on the
  target. Mark anything reconstructed from visible behavior as `[inferred]`.
- **Never invent** an API endpoint, data field, or dependency that wasn't
  observed.
- **Name what you couldn't see.** Auth-gated pages and server-side logic are
  invisible from the outside — flag them explicitly rather than filling the gap
  with fiction.
