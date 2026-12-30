# PREFLIGHT.md — do all of this once, then run the build

The build runs unattended and cannot ask you anything, so every manual step happens here first. `scripts/build.sh` refuses to start until everything below is in place.

## 1. On your computer
- [ ] Node.js 20 or later (`node -v`)
- [ ] git (`git --version`)
- [ ] Claude Code installed and signed in (`claude --version`, and run `claude` once to confirm you're logged in)
- [ ] An empty project folder containing only `BUILD.md`, `CLAUDE.md`, `PREFLIGHT.md` and `scripts/build.sh`; run `git init` in it
- [ ] The computer won't sleep during the build (it can take a while)

## 2. Two Postgres databases
You need two separate empty databases. Tests wipe their database, so they must never share one with your dev data.
- [ ] `DATABASE_URL`: dev database (e.g. a Postgres service on Railway)
- [ ] `TEST_DATABASE_URL`: a second, separate database (a second Railway Postgres, or a local Postgres/Docker container)

## 3. Email (Resend)
Used for real sign-in emails when you try the app on your phone. Tests don't send real email.
- [ ] Resend account and API key → `RESEND_API_KEY`
- [ ] A sending domain verified in Resend, and a from-address on it → `EMAIL_FROM` (e.g. `Regulars <hello@yourdomain.com>`)

## 4. People and name
- [ ] `OWNER_EMAIL`: your email address
- [ ] `ALLOWED_EMAILS`: up to 4 other invitees, comma-separated (owner + invitees must be 5 or fewer)
- [ ] `APP_NAME`: the app's name (you can change this later; it's only a display name)
- [ ] `APP_URL`: `http://localhost:3000` for now
- [ ] `AUTH_SECRET`: generate with `openssl rand -base64 32`

## 5. Create `.env` in the project root

```
APP_NAME=
APP_URL=http://localhost:3000
DATABASE_URL=
TEST_DATABASE_URL=
AUTH_SECRET=
OWNER_EMAIL=
ALLOWED_EMAILS=
RESEND_API_KEY=
EMAIL_FROM=
```

Make sure `.env` is in `.gitignore` before the first commit (the build adds it too, but check).

## 6. Safety checks before you press go
- [ ] The two database URLs are different, and neither points at anything you care about
- [ ] You've run `git checkout -b build` (the script refuses to run on `main`/`master`)
- [ ] You know the build runs shell commands on your computer inside this folder without asking each time

## 7. Run it

```
bash scripts/build.sh          # phases 1-6, one fresh session each plus a verifier
bash scripts/build.sh 3 4      # or only a range, e.g. resume from phase 3 to 4
```

If a phase fails or is blocked, the script stops and prints the reason from `PROGRESS.md`. Fix the cause (or edit `.env`), then re-run from that phase number. Completed phases are skipped automatically.

Phase 7 (deploy prep) is deliberately not part of this. Try the app locally first.
