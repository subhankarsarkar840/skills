# Project budget and per-user usage

The Budgets service lives on the internal host `wlm01`. Login shells export an
external HTTP proxy, which makes `amgr` fail with `Tunnel connection failed:
404 Not Found`. Disable the proxy variables for each `amgr` command; do not
remove the proxy exports from the shell profile.

```bash
amgr_direct() {
  env -u HTTP_PROXY -u HTTPS_PROXY -u http_proxy -u https_proxy \
      -u ALL_PROXY -u all_proxy amgr "$@"
}

amgr_direct login
amgr_direct checkbalance project --name neural-operator.spons
```

`checkbalance` returns the remaining allocation in `pragyaCost` units. To see
who has consumed the shared project allocation, use the project ledger. Do not
use `report user`, which reads a separate personal Budgets account.

```bash
amgr_direct report project --name neural-operator.spons --user-wise
```

Each row means the following:

| Field | Meaning |
| --- | --- |
| `total_debits_reconciled` | finalized actual cost |
| `total_debits_authorized` | budget held but not yet finalized |
| `total_used` | the sum of the two fields above |

The project-wide current spend is `total_credits - net_balance`, which should
equal the sum of all users' `total_used` values.
