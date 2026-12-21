# CLAUDE.md

Guidance for Claude Code when working in this repository.

## PR titles must follow Conventional Commits

Releases are automated by [release-please](https://github.com/googleapis/release-please-action) (`.github/workflows/release-please.yml`), which decides the next version and writes the changelog by parsing commit messages - specifically the PR title, since PRs are squash-merged into a single commit.

Every PR title must start with one of:

- `fix: ...` - bug fix, bumps the patch version (0.1.0 -> 0.1.1)
- `feat: ...` - new feature, bumps the minor version (0.1.0 -> 0.2.0)
- `feat!: ...` or `fix!: ...` - breaking change, bumps the major version (0.1.0 -> 1.0.0)
- `chore: ...`, `refactor: ...`, `docs: ...`, `test: ...`, `ci: ...` - no version bump, but still recorded

A PR title without one of these prefixes won't be picked up by release-please at all - the change merges normally but is invisible to the changelog/version bump.

## Release flow

1. Merging a correctly-titled PR updates release-please's running "Release PR" (changelog + next version).
2. Merging that Release PR is the only manual release step: it creates the release as a draft, `release-apk.yml` builds the APK and attaches it, then publishes the release; the same `release-please.yml` run then deploys production: the web build (`deploy.yml`), the backend and the MCP server. Every deploy workflow can also be run by hand from the Actions tab ("Run workflow").
3. Do not create GitHub Releases manually via the UI, and do not push tags directly - either bypasses release-please's version tracking and can conflict with GitHub's immutable-releases restriction (once a tag name has been used by a published release, it can never have a release re-attached to it, even if that release is deleted).

## Architecture: the app never talks to the data layer directly

The Flutter app (`lib/`) only ever speaks HTTP to a small backend-for-frontend
(`backend/`: a Cloudflare Worker running Hono, backed by D1/SQLite) - it has
no Supabase/Postgres/D1 client embedded in it, and no direct database
credentials. `lib/services/hisso_service.dart` is the *only* place that
makes network calls, and every one of them is a REST request to the Worker
(`GET/POST/PUT/DELETE`, see `backend/src/index.ts` for the routes). This
means the storage layer can change again later (D1 -> something else)
without the app changing at all beyond `HissoService`.

### Auth model

Single-user, not multi-tenant: one shared passphrase (`API_PASSPHRASE`, a
Wrangler secret - see `backend/README.md`) checked on every request
(`backend/src/auth.ts`). There's no sign-up/sign-in flow and no per-user
data isolation - this is intentionally "just for me," not a shared product.

The app itself never bakes a backend URL or passphrase into a build. Instead:

- `lib/services/backend_connection.dart` (`BackendConnection`) holds the
  currently-connected backend's URL + passphrase, persisted on-device via
  `flutter_secure_storage`.
- `lib/screens/connect_screen.dart` is shown whenever `BackendConnection` has
  nothing saved (first launch, or after disconnecting) - it verifies the
  URL/passphrase actually reach a Hisso backend (`GET /health`) before
  saving them.
- The home screen's menu has a **Disconnect** item
  (`lib/screens/home_screen.dart`), so you can switch backends
  (e.g. staging -> production) from within the app itself, not just at
  build time.
- `env/*.json`'s `BACKEND_URL` only *pre-fills* the connect screen's URL
  field for convenience (see `lib/config/backend_config.dart`) - it's never
  auto-connected, and the passphrase is never in `env/*.json` at all.

### Two environments: staging and production

Mirrors Frawly's prod/staging split: two D1 databases behind
one Worker (`backend/wrangler.toml.example`'s `[env.staging]`/`[env.production]`
- the real `wrangler.toml` is gitignored, see its own comment):

- `main` branch deploys are the staging preview app, pointed at the
  `hisso-api` Worker's `staging` environment (`env/staging.json`).
- Published releases deploy the production app, pointed at the
  `production` environment (`env/prod.json`).
- `backend-deploy.yml` deploys the Worker: `staging` on every push to
  `main` AND on every PR that touches `backend/**` (so a migration/deploy
  problem surfaces on the PR itself, against the real Cloudflare account,
  rather than only after merging), `production` right after every
  release - see `backend/README.md` for the one-time Cloudflare setup this
  needs (`CLOUDFLARE_API_TOKEN`/`CLOUDFLARE_ACCOUNT_ID` repo secrets).

### Schema changes: D1 migrations, applied by CI

D1 migrations (`backend/migrations/*.sql`) run through `wrangler d1
migrations apply`, which `backend-deploy.yml` calls automatically against
the right environment before every deploy - so merging a PR that adds a migration is enough for
it to reach staging/prod; nobody has to remember a separate manual step.

### mcp-server/: another REST client, not another way into the data

`mcp-server/` (see its own README) exposes the backend as MCP tools for an
LLM client, deployed as its own Cloudflare Worker (reachable by URL, no
local process to run) - a third Worker alongside `hisso-api`'s
staging/production, with its own `wrangler.toml`/deploy workflow. It's a
peer of the Flutter app, not a shortcut around it: like
`lib/services/hisso_service.dart`, `mcp-server/src/client.ts` only ever
speaks the Worker's REST API (no direct D1 access), so a new capability
here means a new/changed Worker route (see the CLAUDE.md rule below) plus
a matching client method and tool - not a separate data path.

### Avoid a new endpoint/migration when the existing ones can do the job

Prefer expressing a new client need as a call to an existing Worker route,
or a small addition to one, over a new bespoke endpoint - and prefer a
single plain statement over reaching for D1's `.batch()` transaction unless
the operation genuinely needs several statements to succeed or fail
together.

## The domain: what Hisso does

Requirements: the "Hisso - Requirements" doc. In short: Garmin Connect
stays the source of truth for workouts; Hisso mirrors them (Claude copies
them in through the MCP server - the app shows them read-only), knows the
user's equipment, and during a workout shows the number to type on the
Garmin and how to build it.

- **Equipment** (`equipment`) is an inventory of physical pieces, each
  listed once: `handle` (a bar or dumbbell handle: name, weight, count),
  `plate` (one plate weight and how many *plates*, not pairs; `fits` = the
  handle ids it goes on, `[]` = every handle and loose - e.g. a dumbbell's
  own small plates fit only that handle) and `dumbbell` (one fixed weight,
  count). Plates are one shared pool: the barbell and the dumbbell handles
  draw from the same plates. A plate and a dumbbell of the same weight
  stay separate pieces.
- **A set is a build** (`holding` + handle + `pieces`), not just a number:
  `balanced` = one handle, the same plates on both ends (barbell lifts);
  `pair` = the same build in each hand (two dumbbells, or two loaded
  handles: each plate counts x4); `stack` = anything held as one weight
  (10 + 8 in one hand or both hands together, everything on one end of a
  handle, a plate on the chest; empty = bodyweight). `pieces` is one end
  (balanced, and a pair on handles), one hand (a pair of dumbbells) or
  everything (stack). Each exercise has a default `holding` and handle
  (`workout_exercises.holding`/`equipment_id`); each set log keeps the
  build it was lifted with (`set_logs.holding`/`equipment_id`/`pieces`;
  null pieces = typed by hand, null holding = logged before builds). An
  `equipment_id` is always a handle, and a handle in use stays one
  (triggers in `0005_inventory.sql`).
- **Load vs Garmin number**: a set's `load` is the build's total (one hand
  for a pair). The Garmin number is the load times `garminCount` (1 unless
  the Garmin wants both dumbbells of a pair added).
- **Progression** (`backend/src/loads.ts` + `plan.ts`, both pure and unit
  tested): each set is logged with a status `up`/`keep`/`down`. Next time:
  every *planned* set logged `up` -> the next buildable load above the last
  set's load (a session cut short never goes up); any `down` -> the next one
  below; otherwise the same, built as last time. Buildable = every load the
  holding/handle can make from what's owned, with the fewest pieces; steps
  stay with the kind of piece in use (dumbbells don't turn into plates; with
  no recorded pieces, the kind that comes closest to the load) and a
  suggested build never mixes fixed dumbbells with plates. The next plan
  starts held like the last set; "built as last time" only if those pieces
  are still owned. `keep` keeps a typed weight even if it
  can't be built; `up`/`down` go to the nearest buildable load beyond it.
- **Sessions resume**: opening the same workout again within 4 hours
  (`RESUME_HOURS`, `POST /sessions`) resumes its session with the sets
  logged so far, instead of starting a new one.
- **History is keyed by exercise *name*** (`set_logs.exercise_name`,
  matched case-insensitively), not by workout-exercise row, so replacing a
  workout (`PUT /workouts/:id`, which rewrites its exercises) never loses
  history. "Last time" prefers a session of the same workout (same lift,
  different rep targets), then any workout.
- **Workout links**: a workout's `link` is any URL (`https:` or an app's
  own scheme, '' = none) that opens it elsewhere - e.g. its Garmin Connect
  page. Deliberately not Garmin-specific; the app shows it as an
  "open" button (`lib/widgets/workout_link_button.dart`).
- **Rotations**: `GET /plan/next` = the workout after the last one that got
  sets logged, in `position` order. A workout can belong to a named
  rotation (`workouts.rotation`, e.g. "Upper"/"Lower", '' = none);
  `?rotation=Upper` keeps to that rotation's workouts, so each rotation
  advances on its own however they're interleaved (lower-upper-upper).
  The home screen shows one "Next" card per rotation
  (`nextRotations` in `lib/models/workout.dart`). Once any workout has a
  rotation, one with none is outside the rotations (startable, never
  next); until then every workout is one rotation (no `?rotation`).
- The build math exists twice on purpose: `backend/src/loads.ts`
  (suggestions) and `lib/utils/loads.dart` (the set editor,
  `lib/widgets/load_editor.dart`, steps and builds sets on the phone). Keep
  them in step: `backend/test/loads.test.ts` and `test/utils/loads_test.dart`
  check the same inventory.

## CI setup still to do on a fresh clone of this repo

Everything degrades gracefully until these exist (see each workflow's
comments): `CLOUDFLARE_API_TOKEN`, `CLOUDFLARE_ACCOUNT_ID`,
`D1_STAGING_DATABASE_ID`, `D1_PRODUCTION_DATABASE_ID` secrets plus the
`CLOUDFLARE_DEPLOY_ENABLED=true` variable (backend + MCP deploys);
`MCP_STAGING_BACKEND_URL`/`MCP_PRODUCTION_BACKEND_URL` variables;
`ANDROID_KEYSTORE_BASE64`/`ANDROID_KEYSTORE_PASSWORD`/`ANDROID_KEY_ALIAS`/
`ANDROID_KEY_PASSWORD` (release signing - debug-signed until then);
`CODECOV_TOKEN`. `RELEASE_PLEASE_TOKEN` (a PAT) is optional - nothing
depends on it.
