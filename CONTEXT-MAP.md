# Context Map

This is a multi-context repo. Each module owns its domain language in its own `CONTEXT.md`. Terms that cross module seams are pinned here so the language stays the same on both sides.

## Modules

- `platform/CONTEXT.md` — shared infrastructure: ESI client, OAuth, market data collection, scheduling, config
- `trader/CONTEXT.md` — market arbitrage analysis, AI shopping recommendations
- `ledger/CONTEXT.md` — wallet, assets, cost basis, P&L

(Per-module files are created lazily as terms get resolved. So far: `ledger/CONTEXT.md`.)

## Cross-module concepts

Terms that appear at seams between modules. They must read the same in every module's `CONTEXT.md`.

### station stock

The items held by ledger at a given **station**, summed across all `tracked_containers` at that station, decomposed into the on-hand component and the open-sell-order ("listed") component.

Returned by `GET /ledger/stock-at-station/{station_id}` as:

```json
{
  "stock": [
    {
      "type_id": 34,
      "quantity_on_hand": 1100,
      "quantity_listed": 400,
      "quantity_total": 1500
    }
  ]
}
```

Trader uses station stock to discount recommended buy quantities by existing holdings before presenting recommendations to the user.

**Avoid**:

- _"keepstar stock"_ — too narrow; a keepstar is one kind of station that can host tracked containers, not the only kind.
- _"inventory"_ — ambiguous with ESI `character_assets`, which include untracked items.
- _"holdings"_ — used by wallet/P&L for ISK and asset value; reserve it for that.

**Not**: items in untracked containers; items at other stations; items belonging to characters without the `asset_tracked` role.

### ESI proxy

The single seam through which all module ESI traffic flows: `POST /platform/esi/proxy`. Platform owns tokens, refresh, rate limiting, and the shared ESI error budget behind it; consuming modules (ledger, trader) each hold a thin proxy adapter and never call ESI directly — not even for public endpoints (see [ADR-0002](docs/adr/0002-public-esi-requests-via-platform-proxy.md)).

Request: `{character_id?, method, url, params?, body?, if_none_match?}` — `character_id` null means an identity-less public request. Response is always HTTP 200 with the ESI result embedded: `{status_code, data, etag, total_pages, expires_at}`; callers must check the embedded `status_code`.

**Avoid**:

- _"ESI client"_ for the module-side thing — the client lives in platform; modules hold a **proxy adapter**.
- _"direct ESI call"_ as a design option — it's the anti-pattern this seam exists to prevent.

**Not**: a general HTTP proxy; a cache (etag pass-through only); a place for module business logic.
