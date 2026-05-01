# trading-algo

Repo de référence pour les Expert Advisors XAUUSD M15.

## EA en LIVE
- **MABE 4V2 80** (`ea-live/MABE_4V2_80.mq5`)
  - Date de baseline : 2026-05-01
  - Compte broker : à renseigner
  - Paramètres en cours : à renseigner

## Bridge PropFirmGuard
- `bridge/PropFirmGuard_Bridge.mq5` — pont entre l'EA et le SaaS PropFirmGuard

## Convention
- `ea-live/` : la version qui tourne sur le compte broker en ce moment.
- `ea-history/` : historique chronologique de la famille MABE.
- `bridge/` : code de pont avec services externes.
- `docs/` : specs, prompts, notes.
- `backtests/` : rapports de backtest.

## Tags Git
- `v-live-AAAA-MM-JJ-NOMVERSION` pour chaque version qui passe en live.
