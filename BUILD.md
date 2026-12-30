# BUILD.md — "Regulars" (working name; the displayed app name comes from `APP_NAME` in `.env`, never hardcode it)

A Letterboxd-style diary for pubs, shared by a small invite-only group (max 5 people). Log every pub visit, rate it, tag what it's like, build lists, and see everyone's visits on one shared map. When you're somewhere new, the app tells you which nearby pubs **you specifically** are likely to rate highly, and why, based only on your own choices.

## How to work through this spec (Claude Code)

This project is built **unattended**. The owner completes `PREFLIGHT.md` first (accounts, keys, `.env`), then runs `scripts/build.sh`, which runs one fresh Claude Code session per phase, with a separate verifier session after each. Nobody is available to answer questions mid-run, so:

1. **One phase per session.** At the start of each session, read `CLAUDE.md`, this file and `PROGRESS.md`, then work only on the next unfinished phase in §6. Stop when that phase is done.
2. **Plan, then proceed.** Write a short plan for the phase into `PROGRESS.md` (files to create or change, migrations, tests to add), then carry on without waiting for approval. Stick to the plan; if you must deviate, record why.
3. **Build, then self-check.** Implement the phase, then run its VERIFIER checklist. Automated tests are the primary check. All checks must be runnable by command; do not leave anything for a human to eyeball.
4. **Fix at most twice.** If tests fail, make up to 2 focused fix attempts. If it still fails, do **not** continue and do not start the next phase: write `PHASE <n>: FAILED` in `PROGRESS.md` with the failing command, the error output and your diagnosis, then stop.
5. **Never ask, never guess secrets.** All credentials and settings come from `.env` (see §8). If a required value is missing or invalid, write `PHASE <n>: BLOCKED` in `PROGRESS.md` naming the exact variable, then stop. Never invent placeholder credentials for real services.
6. **Commit.** Once the VERIFIER passes, update `PROGRESS.md` (what was done, deviations and why), write the line `PHASE <n>: DONE`, and make one git commit on the current branch: `phase N: <summary>`.
7. **Verifier session.** A separate session (which did not write the code) re-runs the phase's checks from scratch, reviews the diff against this spec, and writes `VERIFY <n>: PASS` or `VERIFY <n>: FAIL` plus findings to `PROGRESS.md`. It may fix small issues and re-commit as `phase N: verifier fixes`; it must not add features.
8. **No deploying.** The build never deploys, never touches production, and never runs Phase 7. Deploying is a manual step by the owner.

---

## 0. Product scope (v1)

**Access model: invite-only, hard cap of 5 users.**
- Only email addresses on the allowlist can sign in. No public sign-up.
- The cap is a constant (`MAX_USERS = 5` in `lib/config.ts`) enforced server-side when a new user is created, and also by the allowlist size. Raising it later is a one-line change.
- The owner (first user) manages the allowlist from a simple settings screen.
- Everyone in the group sees everyone's visits, lists and the shared map. There are no follows, public profiles or per-account privacy toggles in v1.

**In scope**
- Log a visit: pub, date, overall rating (0.5–5 stars, half steps), optional short note, optional tags.
- Diary: chronological list of my visits; per-pub history ("visited 4 times").
- **Shared map:** every pub anyone in the group has logged, each user's visits in their own colour, with a filter by person. Pubs nobody has logged are shown faintly so gaps are obvious.
- Stats: pubs visited, areas covered, top-rated, per-person and group totals.
- Lists: ordered lists ("Best rugby pubs EC3"), visible to the group.
- Group feed: recent visits from everyone.
- **"For you" recommendations**: pubs near me (or near a searched place) ranked by predicted rating for me, with a one-line "why". **Personal only**: see §4.
- Onboarding taste quiz to seed recommendations before the user has logged anything.

**Out of scope for v1** (do not build): follows, public profiles, public sign-up, photos, comments/likes, pub-owner accounts, bookings, any recommendation that uses other users' ratings (community averages or collaborative filtering), native apps, payments.

**Launch region:** Greater London only. Data import must be region-parameterised so other cities can be added later by config.

---

## 1. Stack

- Next.js 15 (App Router, TypeScript, server actions), Tailwind CSS
- Prisma + Postgres
- Auth.js (NextAuth v5) with email magic-link sign-in via Resend, restricted to the allowlist
- Maps: MapLibre GL JS with OpenFreeMap tiles (no API key)
- Pub data: OpenStreetMap via the Overpass API (one-off import script + periodic refresh; no runtime dependency)
- Hosting: Railway (app + Postgres)
- PWA: installable, mobile-first layout; desktop is secondary
- Tests: Vitest for logic (especially the recommender), Playwright for 3–4 core flows

Design principle: **minimal ongoing API dependencies and cost.** No paid data sources. No runtime calls to Google.

---

## 2. Data model (Prisma)

```
AllowedEmail id, email (unique), addedAt, claimedByUserId?   -- the invite list; size <= MAX_USERS
User        id, email (unique), handle (unique), displayName, colour (hex, assigned from a fixed
            5-colour palette on creation), isOwner Boolean, homeArea?, createdAt
Pub         id, osmId (unique), name, lat, lng, addressLine?, postcode?, area (borough/district),
            brewery?/operator?, osmTags Json, isActive Boolean, updatedAt
Visit       id, userId, pubId, visitedOn Date, rating Decimal(2,1)?, note String? (max 500),
            createdAt
            -- rating optional: a visit can be logged without rating (like Letterboxd)
Tag         id, key (unique, e.g. "cask"), label, category (DRINK|ATMOSPHERE|SPORT|SPACE|FOOD|BUILDING)
VisitTag    visitId, tagId  (PK both)
PubTagStat  pubId, tagId, votes Int, visitsConsidered Int, share Float  -- materialised, recomputed on write
TastePref   userId, tagId, weight Float, source (QUIZ|LEARNED)          -- the user's taste vector
List        id, userId, title, description?, createdAt
ListItem    listId, pubId, position, note?
```

Indexes: `Pub(lat,lng)` (use a simple bounding-box query first; add PostGIS only if needed), `Visit(userId, visitedOn desc)`, `Visit(pubId)`.

### Seed tag taxonomy (~20, keep it tight)

| category | tags |
|---|---|
| DRINK | cask ales, craft beer, good Guinness, decent wine, cheap pints |
| ATMOSPHERE | proper local, quiet, lively/rowdy, friendly staff, after-work crowd, touristy |
| SPORT | shows football, shows rugby, sound on for big games, multiple screens |
| SPACE | beer garden, river/view, easy to get a seat, good for groups |
| FOOD | food-led, good bar snacks only |
| BUILDING | historic/old building, traditional interior |

"touristy" and "food-led" are deliberately included so the model can learn **negative** weights.

---

## 3. Pub data import

- `scripts/import-osm.ts --region=london`: Overpass query for `amenity=pub` (and `amenity=bar` with `pub=yes` if present) inside the Greater London boundary. Upsert by `osmId`. Store raw tags in `osmTags`.
- Derive initial PubTagStat priors from OSM where tags exist (e.g. `real_ale=yes` → cask ales, `beer_garden=yes`/`outdoor_seating=yes` → beer garden, `sport=*`/`screen` hints → shows sport, `food=yes` alone is **not** food-led). Mark these as weak priors (`votes` = 0, small `share`) so logged tags quickly override them.
- Pubs that disappear from OSM: set `isActive=false`, never hard-delete (visits reference them).
- Add OSM attribution ("© OpenStreetMap contributors", ODbL) in the footer and on map views.
- Do **not** scrape Google, WhatPub/CAMRA or any other site.
- Users can "suggest a missing pub" (name + map pin) → stored as a pending Pub, visible only to the suggester until the owner approves it.

---

## 4. Recommendation logic (the core — unit-test thoroughly)

Content-based, explainable, **personal only**: a user's recommendations are driven by their own quiz answers and their own ratings. Other users' ratings are never used in scoring.

**4.1 Pub tag profile.** Tags describe the *pub* (facts like "shows rugby" or "touristy"), not anyone's taste, so tags logged by any group member count towards a pub's profile. For each pub, `share(t) = (votes_t + α·prior_t) / (visitsWithAnyTags + α)` with α = 2, smoothing pubs with few tagged visits and falling back to the OSM prior when nobody has tagged it.

**4.2 User taste vector.** `w(t)` per tag, combining:
- QUIZ weights from onboarding (range −1…+1), and
- LEARNED weights from **this user's own visits only**: for each rated visit, residual `r = rating − userMeanRating`; for each tag on that pub (by pub share), accumulate `r · share(t)`. Divide by `(n_t + λ)` with λ = 3 (shrinkage toward 0).
- Blend: `w(t) = β·quiz(t) + (1−β)·learned(t)` where β = `5 / (5 + ratedVisits)`, so the quiz dominates at first and fades as real data arrives.

**4.3 Predicted score.** `score(pub) = userMean + Σ_t w(t)·share_pub(t)`. Clamp to 0.5–5. There is **no** community-rating term in v1. (If `userMean` is undefined because the user has no rated visits, use 3.5.)

**4.4 Ranking & filtering.** Candidate set = active pubs within radius (default 1.5 km, user-adjustable) of the user's location or a searched place/postcode. Exclude pubs the user has already visited unless "include visited" is on. Sort by score.

**4.5 Explanation.** Show the top 2 positive contributing tags and the worst negative one if its contribution < −0.2, e.g. *"Cask ales, shows rugby — but can be touristy."*

**4.6 Friends' ratings (display only).** On a recommendation card and pub page, show other group members' ratings for that pub ("Dave 4.5"). This is information for the reader and must **not** affect the score or ranking.

**4.7 Config.** All constants (α, λ, β numerator, default mean, radius) live in `lib/recommend/config.ts`.

**Tests required:** quiz-only user ranks pubs by quiz weights; a user who rates food-led pubs low gets a negative food-led weight after ~5 visits; shrinkage keeps a single extreme visit from dominating; explanations match the actual top contributors; distance filter works at boundaries; **another user's ratings never change this user's scores** (add a test that changes user B's ratings and asserts user A's ranking is identical).

---

## 5. Screens (mobile-first)

1. **Onboarding quiz** — 8–10 sliders ("How much does food matter?" not at all → a lot; "Sport on?" etc.) mapped to tag weights. Skippable.
2. **Home / For you** — map + ranked list of nearby recommendations with predicted stars, the "why" line and friends' ratings. Location permission prompt; fallback to postcode search.
3. **Pub page** — name, map, address, tag bars, everyone's visits and ratings, "Log a visit" button, lists it appears in.
4. **Log visit** (bottom sheet) — date (default today), star rating, tag chips, note. Must be completable in under 10 seconds.
5. **Diary** — my visits by month.
6. **Shared map** — all group visits, colour per person, person filter, faint markers for unvisited pubs.
7. **Stats** — personal and group totals.
8. **Lists** — create/reorder; visible to the group.
9. **Feed** — recent visits from everyone in the group.
10. **Search** — pubs by name or area.
11. **Settings** (owner only) — manage the allowlist (add/remove emails, respecting the cap).

---

## 6. Build phases

### Phase 1 — Scaffold
Next.js app, Tailwind, Prisma, lint/format, Vitest, Playwright, `.env.example`, `PROGRESS.md`, `lib/config.ts` with `MAX_USERS = 5`.
Uses `DATABASE_URL` for the dev database and `TEST_DATABASE_URL` for tests (tests must never run against the dev database). Read `APP_NAME`, `APP_URL`, `OWNER_EMAIL`, `ALLOWED_EMAILS` and `AUTH_SECRET` via one validated `lib/env.ts` (Zod) that fails loudly on missing values.
VERIFIER: `lib/env.ts` rejects a missing variable; app runs locally; `prisma migrate dev` succeeds against both databases; `npm test` and `npm run test:e2e` run.

### Phase 2 — Schema, tags, OSM import
Prisma schema from §2, seed tags, `import-osm.ts`, derived priors. The Overpass API can be slow or rate-limited: retry with backoff, and if the whole-region query times out, split it into tiles. If it still fails after retries, mark the phase `BLOCKED` rather than faking data.
VERIFIER: London import yields a plausible pub count (thousands, not tens or hundreds of thousands); 5 known pubs (e.g. The Hoop and Grapes EC3, The Minories EC3) exist with correct coordinates; re-running import is idempotent.

### Phase 3 — Allowlist auth & profiles
Auth.js magic link restricted to `AllowedEmail`. Seed the allowlist from `OWNER_EMAIL` and `ALLOWED_EMAILS` (the owner counts towards the cap). First sign-in by the owner email becomes the owner. Handle selection, colour assignment, profile edit, owner-only allowlist settings screen. Enforce `MAX_USERS` server-side.
Email transport: use Resend (`RESEND_API_KEY`, `EMAIL_FROM`) when `NODE_ENV=production` or `EMAIL_TRANSPORT=resend`; otherwise use a dev transport that prints the magic link to the server log and exposes it through a test-only endpoint, so Playwright can sign in without sending real email. **Never send real email from tests.**
VERIFIER (Playwright, using the dev transport): an allowlisted email can sign up → pick handle → sign out → sign in; a non-allowlisted email gets no link; a 6th user cannot be created even if added to the allowlist directly in the database; the owner can add and remove allowlist emails up to the cap.

### Phase 4 — Logging, pub pages, diary
Log-visit sheet, pub page (with everyone's visits), diary, PubTagStat recompute on visit write/edit/delete.
VERIFIER: logging a visit updates diary, pub page and tag stats; editing/deleting reverses correctly.

### Phase 5 — Recommender
Implement §4 with full unit tests (including the "other users' ratings never change my ranking" test); onboarding quiz; For-you screen with map, explanations and friends' ratings shown separately.
VERIFIER: all §4 tests pass, including an automated fixture test where a seeded user who rates food-led pubs low gets drink-led pubs ranked above food-led ones among the seeded pubs near Tower Hill.

### Phase 6 — Shared map, stats, lists, feed
Shared map with per-person colours and filter, group and personal stats, lists, group feed.
VERIFIER: map shows each user's visits in their colour and the filter works; list create/reorder; feed shows all members' recent visits; stats totals match the underlying visits.

### Phase 7 — PWA, polish, deploy (MANUAL, not run by `build.sh`)
Run only when the owner starts it deliberately, after trying the app locally. Manifest, icons, offline shell, OSM attribution, short privacy note (it holds friends' email addresses and visit history), basic rate limiting on writes. Prepare Railway config and a deploy checklist, but do not deploy; the owner confirms the production domain and triggers the deploy.
VERIFIER: Lighthouse PWA installable; a local production build (`npm run build && npm start`) passes the smoke test of sign-in → log visit → shared map → For you.

---

## 7. Non-functional

- Privacy: everything is visible within the group and nothing is public. Never expose exact timestamps, only dates. Keep a short privacy note since email addresses and visit history are stored.
- No real-time location storage; location used only for the query.
- Keep server costs near zero at low usage: no background workers beyond a weekly OSM refresh (Railway cron).

## 8. Environment variables (all supplied by the owner in `.env` during preflight)

| variable | purpose |
|---|---|
| `APP_NAME` | displayed app name |
| `APP_URL` | base URL (dev: `http://localhost:3000`) |
| `DATABASE_URL` | dev Postgres |
| `TEST_DATABASE_URL` | separate Postgres for tests only |
| `AUTH_SECRET` | Auth.js secret (owner generates with `openssl rand -base64 32`) |
| `OWNER_EMAIL` | first user and owner |
| `ALLOWED_EMAILS` | comma-separated list of the other invitees (owner + these ≤ `MAX_USERS`) |
| `RESEND_API_KEY`, `EMAIL_FROM` | real email sending (used on the phone/production, not in tests) |

`.env` is git-ignored. Keep `.env.example` in sync with this table.

## 9. Later (do not build now)
Raising the user cap and opening sign-up; follows and public profiles; adding a community-rating term to the score; collaborative filtering once there are enough active users; "year in pubs" shareable card; pub/brewery partnerships; integration with Syndicate venues.
