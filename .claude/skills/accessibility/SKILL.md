---
name: accessibility
description: "WCAG 2.2 AA gate for Angular UI: keyboard, focus, labels, contrast, target size, dragging, login, live regions, axe."
when_to_use: "Before committing frontend UI."
paths:
  - "**/*.component.html"
  - "**/*.component.ts"
  - "**/*.component.scss"
user-invocable: false
---
# Accessibility — every UI ships usable by everyone (WCAG 2.2 AA)

Load this **before committing frontend UI** (Angular). Accessibility is not a polish pass;
it's part of done. Target **WCAG 2.2 AA**: everything in 2.1 AA
plus six criteria, marked *2.2* below.

## The checklist (run before commit)
- [ ] **Semantic HTML first** — `<button>`, `<a>`, `<nav>`, `<main>`, headings in order. Reach for ARIA
      only when no native element fits; a wrong ARIA role is worse than none.
- [ ] **Keyboard** — every interactive element is reachable and operable by keyboard alone; visible
      focus ring; logical tab order; no keyboard traps. Custom widgets handle Enter/Space/Esc/arrows.
- [ ] **Focus not hidden** *(2.2 — 2.4.11)* — tabbing through the page, the focused control is never entirely
      covered by a sticky header, footer, chat bubble or cookie bar (`scroll-padding`).
- [ ] **Target size** *(2.2 — 2.5.8)* — pointer targets are ≥ 24×24 CSS px, or spaced so that 24 px circles
      around them don't overlap. Links inside a sentence are exempt. Watch icon buttons and table actions.
- [ ] **Dragging** *(2.2 — 2.5.7)* — whatever is done by dragging (reorder, slider, kanban, map) also works with
      single clicks or taps. Keyboard support alone does not satisfy this.
- [ ] **Labels** — every input has a programmatic label (`<label for>` / `aria-label`); icon-only
      buttons have an accessible name. Errors are announced, not just colored.
- [ ] **Contrast** — text ≥ 4.5:1 (large ≥ 3:1); never use color alone to convey meaning.
- [ ] **Images / media** — meaningful images have `alt`; decorative ones have empty `alt=""`.
- [ ] **Dynamic content** — async updates, toasts, and validation use live regions (`aria-live`)
      so screen readers announce them; modals trap focus and restore it on close.
- [ ] **Forms** — required/invalid state is programmatic (`aria-required`, `aria-invalid`), not visual only.
- [ ] **Don't ask twice** *(2.2 — 3.3.7)* — data already given in the same process is filled in or selectable
      (billing = shipping address), except where re-entry is a security step.
- [ ] **Login** *(2.2 — 3.3.8)* — no memory or puzzle test without an alternative: password managers and paste
      work (`autocomplete="current-password"`, `one-time-code`), or a passkey / magic link is offered.
- [ ] **Help in one place** *(2.2 — 3.2.6)* — a contact or help link repeated across pages keeps the same order.
- [ ] **Motion / zoom** — respect `prefers-reduced-motion`; layout survives 200% zoom and reflow.

## Verify
Keyboard-only walkthrough of the feature + an automated axe pass **with the 2.2 tags on**
(`ui-e2e-playwright` → Accessibility): axe leaves its 2.2 rule (`target-size`) off by default. Axe can't see
the other five criteria — walk those by hand. A control you
can't reach or name with the keyboard alone is a blocker, not a nit.
