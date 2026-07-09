# Phase 1 — Reconnaissance Checklist

Tick every item before moving to Phase 2. If an item can't be checked (e.g.
auth-gated), mark it `N/A — <reason>` rather than leaving it blank. Record raw
evidence (header dumps, request URLs, screenshots) alongside each section in your
report.

## 0. Setup

- [ ] Confirm the exact target URL and scope.
- [ ] Note date/time of audit (sites change).
- [ ] Note whether login is required for core flows; capture what is and isn't
      auditable without credentials.

## 1. Rendering & flows

- [ ] Load the page; record time-to-first-paint / time-to-interactive if
      available.
- [ ] Walk the primary nav and every key CTA.
- [ ] Exercise each form (valid + invalid input) and note validation/feedback.
- [ ] Walk any multi-step flow end to end (onboarding, checkout, wizard).
- [ ] Test responsive behavior at mobile / tablet / desktop widths.

## 2. Frontend / DOM

- [ ] Identify framework (React/Vue/Svelte/Angular/vanilla) and version signals.
- [ ] Identify build tool / bundler signals (Vite, Next, Webpack, etc.).
- [ ] Map component boundaries and reusable UI primitives.
- [ ] Identify routing approach (client-side router vs. full page loads; URL
      patterns).
- [ ] Identify state management (Redux/Zustand/Context/signals/none).

## 3. Network / API

- [ ] Capture all XHR/fetch/GraphQL calls made during the flows.
- [ ] For each endpoint: method, path, request shape, response shape, status.
- [ ] Identify auth mechanism (cookies, JWT in header, session, OAuth).
- [ ] List third-party calls (analytics, payments, CDN, email, maps, feature
      flags).
- [ ] Note caching headers, pagination style, rate-limit signals.

## 4. Styling / design tokens

- [ ] Identify CSS approach (Tailwind, CSS-in-JS, CSS Modules, BEM, plain CSS).
- [ ] Extract color palette (primary, secondary, neutrals, semantic states).
- [ ] Extract type scale (font families, sizes, weights, line heights).
- [ ] Extract spacing scale and border-radius conventions.
- [ ] Note icon set and imagery style.

## 5. Performance

- [ ] Estimate JS/CSS bundle size (transfer sizes from network panel).
- [ ] Note image formats/sizes and whether they're optimized (WebP/AVIF, srcset).
- [ ] Note lazy loading, code splitting, prefetch/preload usage.
- [ ] Flag obvious bottlenecks (render-blocking resources, oversized payloads,
      waterfalls).

## 6. Accessibility

- [ ] Images have meaningful `alt` text.
- [ ] Sufficient color contrast on text and interactive elements.
- [ ] Full keyboard navigability; visible focus states.
- [ ] Correct semantic landmarks and ARIA roles; labeled form fields.
- [ ] Heading hierarchy is logical.

## 7. Backend / infra signals

- [ ] Server / framework hints from response headers (`Server`, `X-Powered-By`).
- [ ] CDN / hosting hints (`CF-*`, `X-Vercel-*`, `X-Amz-*`, etc.).
- [ ] Cookie names and attributes (`Secure`, `HttpOnly`, `SameSite`).
- [ ] Error-page behavior (404/500) and any leaked stack traces or metadata.
- [ ] `robots.txt`, `sitemap.xml`, `/.well-known/`, `security.txt` if present.

## Evidence hygiene

- [ ] Every finding in the report cites concrete evidence.
- [ ] Every reconstructed-not-observed claim is marked `[inferred]`.
- [ ] Every gap caused by inaccessible content is explicitly flagged.
