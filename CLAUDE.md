# CLAUDE.md — Regulars

Standing rules for every session on this project. `BUILD.md` says *what* to build; this file says *how* to work.

## Session routine (unattended)
This project is built by `scripts/build.sh`, one fresh session per phase plus a separate verifier session. Nobody is available to answer questions.
- Start: read `BUILD.md` and `PROGRESS.md`; work on the phase you were given and no other.
- Write a short plan into `PROGRESS.md`, then proceed without waiting for approval.
- Fix failing checks at most twice. Then stop: write `PHASE <n>: FAILED` with the command, error and diagnosis.
- If a value from `.env` is missing or invalid, write `PHASE <n>: BLOCKED` naming the variable, and stop. Never invent credentials.
- End: VERIFIER passes → update `PROGRESS.md` → write `PHASE <n>: DONE` → one commit `phase N: <summary>`.
- Verifier sessions write `VERIFY <n>: PASS` or `VERIFY <n>: FAIL` and must not add features.
- If something in `BUILD.md` looks wrong or ambiguous, choose the most conservative reading, and record the choice in `PROGRESS.md`.

## Commands
- Dev server: `npm run dev`
- Tests: `npm test` (Vitest), `npm run test:e2e` (Playwright)
- Lint/format: `npm run lint`, `npm run format`
- DB: `npx prisma migrate dev`, `npx prisma studio`
- Pub import: `npx tsx scripts/import-osm.ts --region=london`

## Conventions
- TypeScript strict; no `any` without a comment explaining why.
- Server actions for writes; validate all input with Zod.
- Recommender constants only in `lib/recommend/config.ts`; recommender logic must stay pure and unit-tested.
- Access limits (`MAX_USERS`) only in `lib/config.ts`, enforced server-side, never only in the UI.
- Mobile-first UI; test at 390px width.
- Never commit secrets; `.env` is git-ignored; keep `.env.example` in sync with `BUILD.md` §8.
- Tests use `TEST_DATABASE_URL` only, and never send real email (use the dev email transport).
- The app name always comes from `APP_NAME`; never hardcode it.

## Do not
- Add public sign-up: sign-in is allowlist-only and capped at `MAX_USERS` (5).
- Use other users' ratings in recommendation scores. Friends' ratings are display-only.
- Build follows, public profiles or per-account privacy toggles (v1 is one shared group).
- Add paid APIs or new third-party services without asking.
- Scrape Google, WhatPub/CAMRA or any other site.
- Hard-delete pubs (set `isActive=false`).
- Build anything listed as out of scope in `BUILD.md` §0 or §9.
- Deploy, touch production, or run Phase 7 (manual, owner only).
- Run more than one phase in a session.
- Ask the user questions or wait for input.
