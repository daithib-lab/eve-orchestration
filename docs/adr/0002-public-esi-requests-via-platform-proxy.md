# ADR 0002 — Public ESI requests cross the platform proxy, identity-less

## Status

Accepted — 2026-07-07.

## Context

All module ESI traffic is supposed to originate in platform ("no module calls ESI directly" — platform CLAUDE.md). Ledger already complies via `POST /platform/esi/proxy`. Trader's last live ESI consumer is `volume_history`, a weekly job fetching **public** market history (`/markets/{region_id}/history/`) — no token needed — through trader's forked ESI client (known debt EVE-TRADER-003/004). The proxy, however, requires a `character_id` and returns 404 when the character has no token, so public requests currently have no honest way through the seam.

## Decision

Extend the ESI proxy interface: `character_id` becomes optional. When null, the proxy makes an unauthenticated ESI request (platform's internal `ESIClient` already supports token-less calls). Trader's `volume_history` migrates onto the proxy via a thin adapter (ledger's `esi/proxy.py` is the template), after which trader's forked ESI stack (`esi/`, dead `collection/`, `maintenance/nightly`, `scripts/`, `systemd/`) is deleted — executing EVE-TRADER-003 and resolving EVE-TRADER-004.

## Alternatives considered

**Ride an existing character's token.** Zero platform change — public endpoints accept authenticated requests fine. Rejected: it couples a public-data job to an unrelated character's auth lifecycle; deactivating that character breaks volume collection for no discoverable reason, and the proxy's interface would lie about the request needing an identity.

**Trader calls public ESI directly with a minimal unauthenticated client.** Avoids the intra-compose HTTP hop. Rejected: trader retains a mini ESI client and rate limiter, and ESI's error budget (`X-ESI-Error-Limit-Remain`) is shared per-IP — two uncoordinated clients split one budget. Centralised rate limiting is the point of the proxy.

## Consequences

- The proxy's interface is now "an ESI request, optionally on behalf of a character" rather than "a character's ESI request." Rate limiting and error-budget tracking stay central for public and authenticated traffic alike.
- Proxy callers must check the **embedded** `status_code` in the always-HTTP-200 response envelope. For `volume_history` specifically, an embedded 4xx/5xx must count as a fetch *failure*, not as "no trades in window" — otherwise a degraded ESI day writes zero-volume rows into `fountain_weekly_volume` and poisons the metrics recalculation chained after it.
- A future reader seeing trader make zero direct ESI calls, even for public data, should find this ADR rather than "fix" it.
