# Hisso

A mobile-first Flutter web + Android app for tracking lifts and progressive
overload: what weight to log on the Garmin watch, and when to go up.
Every request goes through a small backend (a Cloudflare Worker + D1, see
`backend/`) over HTTPS, gated by a single shared passphrase entered once on
the app's connect screen and then stored on-device. An MCP server
(`mcp-server/`) exposes the same backend to LLM clients like Claude.

> **Status: scaffold.** The app currently only lists/adds exercises, to
> prove the app ↔ backend ↔ MCP wiring and the release/update pipeline.
> The real workout features come next.

## Running locally

```
cd backend && pnpm install && cp wrangler.toml.example wrangler.toml \
  && echo "API_PASSPHRASE=dev-secret" > .dev.vars \
  && pnpm run migrate:local && pnpm run dev
# in another terminal
flutter run -d chrome --dart-define-from-file=env/local.json
```

The connect screen pre-fills `http://127.0.0.1:8787` (from
`env/local.json`); the passphrase is whatever is in `backend/.dev.vars`.

## Project structure

- `lib/models/` - `Exercise`
- `lib/services/` - `BackendConnection` (stores/tests the backend URL +
  passphrase), `ExerciseService` (the only layer making data requests),
  `UpdateService` (in-app updates from GitHub Release APKs)
- `lib/screens/` - Connect, Home
- `backend/` - Cloudflare Worker (Hono) + D1; see `backend/README.md`
- `mcp-server/` - MCP server Worker; see `mcp-server/README.md`

## Installing on Android

Each GitHub Release has an `app-release.apk` attached. Install it once
from the release page; after that the app checks for new releases on
launch and offers to update itself.

## Releases

Automated via release-please - see `CLAUDE.md` for the flow, PR title
conventions, and the repo secrets/variables CI expects.
