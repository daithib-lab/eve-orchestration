# ADR 0001 — Separate `/ledger/stock-at-station/{id}` endpoint

## Status

Accepted — 2026-05-23.

## Context

Trader needs the items held by ledger at a given station (a keepstar today) so it can discount recommended buy quantities by existing stock. Today this is implemented as raw SQL inside `trader/eve_trader/agent/nodes/calculate_quantities.py` (`_fetch_ledger_stock`) that reaches across the polyrepo seam into ledger-owned tables (`item_cost_basis`, `character_market_orders`, `tracked_containers`). Closing this leak requires a ledger-side interface.

Ledger already exposes `GET /ledger/stock` (`ledger/eve_ledger/api/stock.py`), but:

- it filters by `location_id` (a single tracked container), not `station_id` (all tracked containers at a station)
- it returns a UI-rich payload (`type_name`, `avg_buy_price`, `shelf_cost`, `cost_basis_source`, `last_arrival_at`) shaped for the HTMX templates under `ledger/eve_ledger/web/templates/stock.html`

The trader use case wants the opposite shape: an aggregated view across containers, and a lean payload (no prices, no names — just quantities by type).

## Decision

Add a new sibling endpoint, `GET /ledger/stock-at-station/{station_id}`, returning the lean station-aggregated shape. Existing `/ledger/stock` is unchanged.

Response shape:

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

The cross-module concept _station stock_ is defined in [`CONTEXT-MAP.md`](../../CONTEXT-MAP.md).

## Consequences

- Each endpoint has one consumer with one query shape. Neither needs optional `?group_by=` or `?fields=` switches.
- The SQL is shared via an internal helper in ledger; only the route layer differs.
- If a third consumer appears later with yet another shape, we revisit consolidation rather than accumulating optional parameters on a single endpoint.
- Trader's `LedgerClient` adapter binds to the lean shape; it never needs to know about cost basis, prices, or tracked-container identity.

## Alternatives considered

**Extend `/ledger/stock` with `?station_id=` and `?group_by=type`.** Smaller diff, but the endpoint becomes multi-purpose. The UI consumer wants per-container rows with rich fields; the trader consumer wants per-station aggregates with lean fields. Consolidating forces either one consumer to filter unused fields out of the payload or the other to inflate the response with fields it does not need. A future architecture review reading the optional-parameter sprawl will (correctly) ask whether it should be split.

**Trader aggregates across N `/ledger/stock?location_id=` calls.** Rejected. Either trader queries `tracked_containers` directly to discover the containers (same leak, different table) or ledger exposes a container-list endpoint (and trader's mental model now includes containers — ledger's internal concept). Either way the seam widens rather than narrows.

## Notes

A future architecture review will see two endpoints and want to consolidate. Read the **Alternatives considered** section before re-suggesting that.
