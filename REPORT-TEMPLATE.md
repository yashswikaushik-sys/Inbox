# Reverse-Engineering Audit — Report

> Copy this file per target. Replace every `<…>` placeholder. Delete guidance
> comments as you fill them in. Mark reconstructed claims `[inferred]`; mark
> unobservable areas `[not auditable — <reason>]`.

- **Target URL:** `<url>`
- **Scope:** `<full site | page/flow | feature>`
- **Audit date:** `<yyyy-mm-dd>`
- **Auth required for core flows?** `<yes/no — what was and wasn't auditable>`

---

## Phase 1 — Reconnaissance (evidence)

> Raw observations only. Bullet-heavy, no interpretation yet.

### Rendering & flows
- <observed load behavior, flows walked, forms exercised>

### Frontend / DOM
- Framework: `<…>` — evidence: `<…>`
- Routing: `<…>`
- State management: `<…>`

### Network / API
| Endpoint | Method | Request (shape) | Response (shape) | Auth | Notes |
| --- | --- | --- | --- | --- | --- |
| `<path>` | `<GET>` | `<…>` | `<…>` | `<…>` | `<…>` |

- Third-party services: `<analytics / payments / CDN / …>`

### Styling / design tokens
- CSS approach: `<…>`
- Colors: `<…>`
- Type: `<…>`
- Spacing / radius: `<…>`

### Performance
- <bundle sizes, image handling, lazy loading, bottlenecks>

### Accessibility
- <alt text, contrast, keyboard nav, ARIA, headings>

### Backend / infra signals
- <headers, CDN/host, cookies, error pages, well-known files>

---

## Phase 2 — Analysis

### Architecture summary
- Stack: `<…>`
- Rendering strategy: `<SSR/CSR/SSG/hybrid>`
- Routing: `<…>`
- State management: `<…>`

### Feature inventory
- **`<feature>`** — `<one-line description>`

### Data model (inferred)
- Entities & relationships: `<…>` `[inferred]`
- Reconstructed API contracts: `<…>`

### UX patterns
- Navigation model: `<…>`
- Form patterns: `<…>`
- Feedback / error states: `<…>`
- Responsive behavior: `<…>`

### Weaknesses observed
- `<specific weakness>` — evidence: `<what you saw>` — impact: `<…>`

### Worth preserving
- `<what already works well and why>`

### Assumptions & gaps
- `<forced assumptions / auth-gated or server-side areas not auditable>`

---

## Phase 3 — Reengineering Prompt (deliverable)

> A single, standalone build prompt another coding agent can execute with zero
> further editing. Keep it inside the fenced block.

```
ROLE: Build <app name> from scratch.

1. TECH STACK (with justification vs. what was observed)
   <…>

2. FEATURES — MVP vs. Phase 2
   MVP:
   - <…>
   Phase 2:
   - <…>

3. DATA MODEL / SCHEMA
   <…>

4. API CONTRACT (endpoints, methods, request/response shapes)
   <…>

5. COMPONENT / PAGE BREAKDOWN
   <…>

6. DESIGN SYSTEM (colors, type scale, spacing — inferred from original)
   <…>

7. IMPROVEMENTS OVER THE ORIGINAL (each with reasoning)
   - Performance: <…>
   - Accessibility: <…>
   - UX: <…>

8. CONSTRAINTS & NON-GOALS (what NOT to change)
   <…>
```
