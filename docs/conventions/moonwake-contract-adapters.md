# MoonWake contract adapters (TBG → upstream contracts and skills)

**Problem:** TBG agents need to walk the upstream MoonWake contracts — the Foundry, Twelfth-Gear, and any other contract or skill registered in MoonWake — and invoke those skills to continue building BlacksmithGuild. Without adapters, each invocation means remembering file paths, CLI flags, state and receipt shapes, and the same knowledge gets copied into TBG where it goes stale.

**Rule:** TBG keeps no copied upstream bodies. It calls the upstream MoonWake files through one adapter command, `Invoke-MoonWakeContract.cmd` (script `scripts/tbg/Invoke-TbgMoonWakeContract.ps1`), and reads the canonical `SKILL.md` from MoonWake when a skill is invoked. MoonWake is read-only upstream: the adapter never writes there.

Machine-readable contract: `.tbg/workflows/moonwake-contract-adapters.contract.json`, checked by `scripts/tbg/Test-TbgMoonWakeContractAdapters.ps1`. Skills: `.tbg/skills/moonwake-contract-adapters/SKILL.md` and the compatibility shortcut `.tbg/skills/the-foundry/SKILL.md`. Repo-local shortcut command: `TheFoundry.cmd` (forwards to the adapter; it does not install a native host slash command).

Related: [`execution-entry-points.md`](execution-entry-points.md) · [`live-game-computer-use.md`](live-game-computer-use.md) · `.tbg/skills/manifest.json`

---

## 1. Locating MoonWake

The adapter resolves the MoonWake checkout in this order and requires `harness/contracts/operator-contracts.v1.json`, `scripts/operator_contract_foundry.py`, `scripts/twelfth_gear_entrypoint.cjs`, and `skills/`:

1. `-MoonWakeRoot <path>` (explicit; invalid path fails closed)
2. `MOONWAKE_ROOT` environment variable (invalid path fails closed)
3. `../MoonWake` next to the TBG repo root (the default developer layout)
4. `../../MoonWake`

If none resolves, the adapter prints `MOONWAKE_ADAPTER_BLOCKED: MOONWAKE_ROOT_NOT_FOUND` and exits 2. The expected upstream remote is `EndeavorEverlasting/Moonwake`.

## 2. Commands

| Command | What it does |
|---|---|
| `Invoke-MoonWakeContract.cmd help` | Usage summary and exit codes. |
| `Invoke-MoonWakeContract.cmd list` | JSON list of upstream contracts (id, owner, version, stages) from `operator-contracts.v1.json` and upstream skills (`skills/<name>/SKILL.md`) with sha256. |
| `Invoke-MoonWakeContract.cmd skill <name>` | Resolves `skills/<name>/SKILL.md`, verifies it exists, prints its path and sha256. Use it before invoking `the-foundry`, `twelfth-gear`, `the-closers`, or any other MoonWake skill. |
| `Invoke-MoonWakeContract.cmd resolve <contract>` | Wraps `python scripts/operator_contract_foundry.py resolve --contract <id>` (SOURCE_RESOLVED_NOT_EXECUTED). |
| `Invoke-MoonWakeContract.cmd start <contract> -ParentId <id>` | Wraps Foundry `start` with a fresh state file, by default under `artifacts/latest/moonwake-contracts/<contract>/<parent>.state.json`. |
| `Invoke-MoonWakeContract.cmd advance <contract> -ParentId <id> -Receipt <path>` | Wraps Foundry `advance` with `--workspace <TBG repo>`, so implementation and convergence observe deliverables in this workspace. |
| `Invoke-MoonWakeContract.cmd status <contract> -ParentId <id>` | Wraps Foundry `status` for the run state. |
| `Invoke-MoonWakeContract.cmd gear validate` | Runs `node scripts/twelfth_gear_entrypoint.cjs validate` (source structure check). |
| `Invoke-MoonWakeContract.cmd gear route -InputJson <json-or-file>` | Runs Twelfth-Gear `route` with stdin JSON; without a value it reads stdin. |

Options: `-State <path>` overrides the state file for `start/advance/status`; `-OutputPath <path>` copies the JSON result to a file; `-MoonWakeRoot <path>` overrides root discovery. Exit codes: `0` success, `1` upstream command failed, `2` adapter gate (missing root, unknown action/contract, missing parent id or receipt, existing state file).

## 3. Upstream contracts and skills

- **the Foundry** — operator contract `the-foundry` (v1.0.0) in `harness/contracts/operator-contracts.v1.json`; four stages `meaning-and-sources` → `authority-and-invariants` → `build-and-certify` → `reconcile-parent`; canonical skill `skills/the-foundry/SKILL.md`. Run: `resolve the-foundry`, `start the-foundry -ParentId <issue>`, then `advance` once per stage with a receipt.
- **Foundry closers** — operator contract `foundry-closers` (v1.0.0); five stages including the `the-closers` group; canonical skill `skills/the-closers/SKILL.md`.
- **Twelfth-Gear** — gear registry lifecycle in `harness/contracts/twelfth-gear-lifecycle.v1.json` with entrypoint `scripts/twelfth_gear_entrypoint.cjs` and skill `skills/twelfth-gear/SKILL.md`. `validate` and `route` are source-structure checks; `run`/`terminal` require the host adapter and fail with `EXECUTION_UNAVAILABLE` when it is absent.
- **Other contracts/skills** — anything listed by `list` (registry contracts and `skills/*/SKILL.md`) is reachable the same way; the adapter never hard-codes a closed list.

## 4. Rules

- **Read-only upstream.** The adapter never writes inside the MoonWake checkout.
- **No copied skill bodies.** TBG references canonical MoonWake skills by path and sha256; it does not duplicate their content.
- **Receipts are agent-attested.** Foundry receipts are written in TBG under `artifacts/latest/foundry/<run>/` (ignored local proof) or another caller-chosen path, and are `AGENT_ATTESTED`, never provider-certified.
- **Acceptance files are predeclared.** A Foundry acceptance file must be generated by the implementation step and left unchanged through implementation and convergence, because both stages re-observe the same file in this workspace.
- **No authority granted.** Adapters route work; they grant no runtime, gameplay, deployment, or certification authority.
- **Interoperability gate.** Upstream walks are the isolated background lifecycle `upstream-contract-walk` under [`interoperability-enforcement.md`](interoperability-enforcement.md). They never grant desktop, close, or restart authority, and a closeout request with an eligible lane is refused (`REJECTED_PREMATURE_TERMINATION`).

## 5. Proof boundary

Adapter validation covers: contract/doc/skill presence, adapter `list`/`skill`/`resolve`/`start`/`advance` (including fail-closed negative cases), and Twelfth-Gear `validate`/`route` source checks. It is local contract proof (`SOURCE_RESOLVED_NOT_EXECUTED` for upstream resolution) and does not prove native slash-command installation, provider-side readback, or execution of upstream skills in another host.
