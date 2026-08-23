# Testing it locally

Everything below runs against the live Neon warehouse, which is already loaded and
modelled — there is nothing to generate or build first.

## Start it

```powershell
cd C:\Code\powervisualize_fresh
npm run gtm:dev
```

Then open:

**http://localhost:5199/data-projects/gtm-analytics-warehouse**

`vercel dev` is needed rather than `npm run dev` — plain Vite serves the React app but not
the `/api` routes, so every tile would sit empty. First start takes ~20 seconds.

If port 5199 is busy:

```powershell
Get-NetTCPConnection -LocalPort 5199 -State Listen | ForEach-Object { Stop-Process -Id $_.OwningProcess -Force }
```

## What to try

**The dashboard loads populated.** No empty state, no "pick a metric" — 19 tiles across
Revenue, Retention, Funnel & pipeline, and Acquisition & efficiency, plus the scenario planner.

- **The ⓘ on any tile** opens that metric's dictionary entry — including Includes and
  Excludes, which is where metric arguments actually live. Try it on *Win rate by contract
  type*: it excludes renewals, expansions and the pre-window installed base, and says so.
- **The ▤ toggles a table view**, which is also the accessibility path and the thing to copy a
  number out of.
- **The ⤢ opens the underlying rows.** On *Where deals stall* you get the individual deals with
  their dwell time **and their segment's own norm beside it**, so the "stuck" flag is auditable
  rather than magic.
- **The filter row** applies globally. Tiles whose metric cannot carry a dimension say
  *"not sliceable by region — showing all"* instead of blanking or, worse, silently showing
  unfiltered numbers as if they were filtered.

**The scenario planner** is the piece worth playing with:

- Drag **churn rate** up — the whole projection redraws instantly. It recomputes in the
  browser against the same forecast module the MCP server runs, so there is no round trip.
- Click **Municipal** under Segments to break it open: inflow, opportunity→won, foothold share
  (labelled with the measured 2.01× uplift), ACV and cycle. Each shows what moving it is worth
  in dollars over the horizon.
- **Reset to base** restores exactly — the base case is never mutated by a scenario.

**RyAgent**, on the right. The suggested questions are real ones:

- *"Is our NRR healthy because of expansion or low churn?"* — answers in points, not adjectives.
- *"Where do deals stall, and which segment is worst?"*
- *"Show me the actual deals stuck for municipal agencies"* — opens the drill panel.
- *"Filter the whole dashboard to military deals"* — it drives the same state you do.
- *"What if municipal conversion went to 15%?"* — updates the planner and quotes the delta.
- *"What is the foothold uplift for the West region only?"* — it will tell you that metric
  **cannot** be sliced by region rather than inventing a regional number. Worth checking.

## Connect an MCP client

Point Claude Desktop or Cursor at:

```
http://localhost:5199/api/gtm-mcp
```

Eleven tools, the same ones the in-app agent uses — that is the point, the interface is not
app-locked. Try *"create a metric called municipal_win_rate"*, then *"run it"*: it is
validated against an allow-list, executed before being stored, namespaced `custom__*`, and
queryable immediately.

## Run the checks

```powershell
npm run gtm:check      # semantic layer, MCP protocol + governance, forecast engine
npm run gtm:check:ui   # renders in a real browser, then drives it
```

`gtm:check:ui` needs the dev server already running. It writes screenshots to
`scratch/gtm-shots/`.

Warehouse-side:

```powershell
cd C:\Code\gtm_analytics
python scripts/smoke_check.py                       # headline numbers out of the marts
cd dbt\gtm_warehouse; $env:DBT_PROFILES_DIR = "$PWD"; dbt build
```

## Known gaps

- **Not deployed.** The production deploy is blocked on two Vercel limits, both since fixed in
  the code but not yet confirmed live: a 106 MB LFS file that breaks CLI upload, and the
  twelve-Serverless-Function cap on the Hobby plan (the site had eleven; the four GTM
  endpoints are now consolidated behind one). Local is unaffected.
- **Cube is not running.** `com.docker.service` will not start without elevation, so the
  container has never come up. The model files are written and committed; the dashboard and
  MCP server read Neon directly and do not need it. To try it:

  ```powershell
  # in an Administrator PowerShell, once
  Set-Service com.docker.service -StartupType Automatic
  Start-Service com.docker.service
  ```

  then `cd C:\Code\gtm_analytics\cube; docker compose up`.
- **NPS and Rule of 40** are in the metric dictionary with `is_available = false` — defined,
  deliberately not instrumented, and flagged rather than silently returning zero.
