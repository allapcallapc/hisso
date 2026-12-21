# Hisso MCP server

An [MCP](https://modelcontextprotocol.io) server that exposes the Hisso
backend (see `../backend/README.md`) as tools for an LLM client (Claude
Desktop, Claude Code, etc.) - "copy this Garmin workout into Hisso",
"how has my squat progressed?", and so on.

It's a Cloudflare Worker, same as `../backend/` - deployed once, reachable
by URL, no local process to keep running. Like the Flutter app, it only
ever speaks HTTP to the backend Worker (`src/client.ts` mirrors
`../lib/services/hisso_service.dart`) - it has no direct D1/Cloudflare
access of its own.

## Auth

There's no separate secret for this Worker. The passphrase you configure
your MCP client with (the same one you'd enter on the app's connect
screen) is forwarded as-is on every backend request this session makes -
the Worker itself never stores or validates it. A wrong passphrase
surfaces as a normal 401 from the backend, turned into an MCP tool error.

## Talking to the backend: a service binding, not a plain fetch()

Staging/production route to `../backend` through a Cloudflare **service
binding** (`wrangler.toml`'s `[[env.staging.services]]`/
`[[env.production.services]]`, consumed in `src/worker.ts`), not a normal
`fetch()` to `BACKEND_URL`. Cloudflare blocks a Worker from `fetch()`-ing
another Worker's bare `*.workers.dev` URL directly - it fails with a 404
whose body is `error code: 1042`, which only ever shows up once deployed
(local dev's `BACKEND_URL` is a plain `http://localhost` address, which a
normal `fetch()` reaches fine, so this is easy to miss until staging).
`BACKEND_URL` is still read for path construction either way - only the
underlying transport changes.

If you ever see a tool fail with a bare 404 whose body contains
`error code: 1042` after deploying, this is almost certainly it: check
that the service binding in `wrangler.toml` is present for that
environment and that its `service` name matches the backend Worker's
actual deployed name (`hisso-api-staging` / `hisso-api-production`).

## One-time deploy setup

```
cd mcp-server
pnpm install
```

`wrangler.toml` needs one thing per environment: the backend Worker's URL
(not secret, just deployment-specific - see its own comment for why this
one isn't gitignored the way `../backend/wrangler.toml` is).

- **Local dev**: already points at `http://localhost:8787` (`wrangler
  dev`'s default, matching `../backend/README.md`'s local setup).
- **Staging/production**: once `../backend` has been deployed to that
  environment, replace `REPLACE_WITH_STAGING_BACKEND_URL` /
  `REPLACE_WITH_PRODUCTION_BACKEND_URL` in `wrangler.toml` with the real
  `*.workers.dev` URL, then:

  ```
  pnpm run deploy:staging
  pnpm run deploy:production
  ```

  CI (`.github/workflows/mcp-server-deploy.yml`) does this automatically
  instead, from two repo **variables** (not secrets, since the URL isn't
  sensitive) - `MCP_STAGING_BACKEND_URL` / `MCP_PRODUCTION_BACKEND_URL`
  (Settings > Secrets and variables > Actions > Variables) - reusing the
  same `CLOUDFLARE_API_TOKEN`/`CLOUDFLARE_ACCOUNT_ID` repo secrets
  `../backend` already needs.

## Adding it to your MCP client

Once deployed, point your client at `https://<worker-url>/mcp` with the
passphrase as a bearer token. For Claude Code:

```
claude mcp add --transport http hisso https://hisso-mcp-staging.<your-subdomain>.workers.dev/mcp \
  --header "Authorization: Bearer <your passphrase>"
```

For Claude Desktop (`claude_desktop_config.json`) or `.mcp.json`:

```json
{
  "mcpServers": {
    "hisso": {
      "url": "https://hisso-mcp-staging.<your-subdomain>.workers.dev/mcp",
      "headers": { "Authorization": "Bearer <your passphrase>" }
    }
  }
}
```

`GET /health` (no auth needed) is there to sanity-check the deployment
itself is reachable, same check the connect screen and backend both use.

## Tools

| Tool | Backend route | Notes |
| --- | --- | --- |
| `list_equipment` | `GET /equipment` | |
| `save_equipment` | `POST /equipment`, `PUT /equipment/:id` | Creates, or replaces when `id` is given. |
| `delete_equipment` | `DELETE /equipment/:id` | Exercises and logged sets on a deleted handle keep existing, without it. |
| `list_workouts` | `GET /workouts` | Rotation order; each workout's `rotation` label. |
| `save_workout` | `POST /workouts`, `PUT /workouts/:id` | Copies a Garmin workout in, with its rotation (e.g. Upper/Lower); replacing keeps history. |
| `delete_workout` | `DELETE /workouts/:id` | History is kept. |
| `get_workout_plan` | `GET /workouts/:id/plan`, `GET /plan/next?rotation=` | Suggested loads; the next workout (of a rotation) without an id. |
| `list_logged_exercises` | `GET /history/exercises` | |
| `get_exercise_history` | `GET /history?exercise=` | Newest first. |

Logging sets stays in the app: it happens mid-workout, on the phone.

## Local development

```
pnpm run dev        # wrangler dev on http://localhost:8787 by default (see wrangler.toml)
pnpm test           # vitest - client.test.ts mocks fetch; tools.test.ts drives a
                     # real MCP Client/Server over an in-memory transport; worker.test.ts
                     # drives a real MCP Client + StreamableHTTPClientTransport straight
                     # into the Worker's fetch handler (auth gate, routing, HTTP framing)
pnpm run typecheck
```

`pnpm run dev` starts the *real* Workers runtime (workerd via `wrangler
dev`), not a Node polyfill - worth testing against directly before
deploying, since some runtime behavior only shows up there (e.g.
Cloudflare's `fetch` throws if called detached from `globalThis`, which
Node's `fetch` happily allows - `src/client.ts` binds it explicitly for
exactly this reason). Point it at `../backend`'s own local dev server
(`cd ../backend && pnpm run dev`) running at the default
`http://localhost:8787`.
