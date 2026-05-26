# powerPosterior MPI stall — reproduction snapshot

Frozen reproduction state for **[revbayes/revbayes#991](https://github.com/revbayes/revbayes/pull/991)** (David Černý's *Checkpointing for power posterior analyses*). This repo is **not an active analysis** — it's a copy of one specific working directory captured at the moment the stall was triggered, so that PR reviewers can reproduce the failure end-to-end.

Discussion context: [PR #991 — "Asterisks proliferating" thread](https://github.com/revbayes/revbayes/pull/991#issuecomment-4542806582).

## Status

Confirmed reproduced **at 64 cores** on Hamilton on 2026-05-26 (job 17288360, 5-min `TIMEOUT`, 4.0 GB `.out` ≈ 820 MB/min, zero new stone checkpoints written during the run). See [`evidence/NOTES.md`](evidence/NOTES.md) and the slurm script at [`test-repro.sh`](test-repro.sh). The bug therefore reproduces well below the 128 cores of the original failure; the minimum process count that triggers it is not yet known (10 cores did not, per @davidcerny).

## Symptoms

When `marginal.Rev` is run against the resume state in this repo under MPI with ≥ 64 processes:

- `stdout` is flooded with `*` characters at multi-GB per minute. (Our original `.out` file reached **390 GB** before we noticed.)
- After the resume kicks in, no new `_stone_K.ckp` files are written and no new lines are added to the `_stone_K.pp` files — the power-posterior sampling halts.
- CPU usage stays at ~99% on the worker ranks.
- One MPI rank accumulates **orders of magnitude more `voluntary_ctxt_switches`** than the others. On the original run (job 17284288, cn087, ~7 h elapsed):

  | rank | voluntary_ctxt_switches | nonvoluntary_ctxt_switches |
  |------|------------------------:|---------------------------:|
  | A    |                   2,719 |                     94,184 |
  | B    |                   2,352 |                     99,647 |
  | C    |          **44,833,500** |                    204,777 |
  | D    |                   2,365 |                    118,028 |

  i.e. one rank yields ~1,700 times per second to the scheduler while peers don't yield at all. This pattern is the clearest diagnostic signature; it's visible within a minute or two of the run starting.

We initially hypothesised that the `*`s came from `mnScreen` and tried `monitors = VectorMonitors()` immediately before `powerPosterior(...)` to clear the monitor vector. The `.out` floods and the stall **both persisted** — confirming davidcerny's [observation](https://github.com/revbayes/revbayes/pull/991#issuecomment-4543286317) that the `*`s come from the burnin progress monitor hardcoded in the sampler, not from `mnScreen`.

## What's in this repo

Verbatim copy of `/nobackup/pjjg18/07206_hg_b_kv/` at the moment of the original failure (= [`neo-trans/07206_hg_b_kv@e3924ac`](https://github.com/neo-trans/07206_hg_b_kv/tree/e3924ac)). The relevant pieces:

| File(s) | Purpose |
|---|---|
| `marginal.Rev` | **Entry point.** Reads burnin checkpoint, enumerates per-stone checkpoints, calls `power_p.initializeFromCheckpoint(ckpRun, runStones)` with whichever stones are found, then `power_p.run(...)`. Do not edit. |
| `hg_b_kv.Rev` | Model definition; ends with `monitors = VectorMonitors()` + `mnScreen(printgen = 300, ...)`. Sourced by `marginal.Rev`. |
| `mcmcmc.Rev`, `ppsample.Rev` | Other entry points used elsewhere in this project; **not used by the reproduction** but kept for completeness. |
| `syab07206.neo.nex`, `syab07206.trans.nex` | Data matrices (~50 taxa, two partitions: a Neomorphic partition and a Transformational partition). |
| `07206_hg_b_kv.burnin.ckp`, `07206_hg_b_kv.burnin_moves.ckp`, `07206_hg_b_kv.burnin.done` | Pre-completed global pre-burnin (saves ~12 000 generations of warm-up — `marginal.Rev` short-circuits to `power_p.burnin(generations = 0, tuningInterval = 1)` when it sees `burnin.done`). |
| `07206_hg_b_kv.run_stone_K.{ckp,_mcmc.ckp,_moves.ckp,_stone_info.ckp}` for **K ∈ {96, 100, 104, 108, 112, 116, 120, 124}** | The **sparse stone checkpoints** that trigger the bug. 8 stones present, 120 absent. With `steps = 128`, `marginal.Rev` calls `power_p.initializeFromCheckpoint(ckpRun, [96, 100, 104, 108, 112, 116, 120, 124])`. |
| `07206_hg_b_kv_stone_K.pp` for K ∈ 0..127 | All 128 per-stone `.pp` files — most contain only the column header (no samples) or 3–4 rows. They're included for fidelity but `marginal.Rev` doesn't read them; only the `.ckp` quartets matter for resume. |

## RevBayes build

The original failure was produced with PR #991's branch at:

```
branch: power-posterior-checkpoint
commit: 65cd9551b1d7ba05da28c017b92938ad4d04d952
        "Make the non-base public checkpoint methods virtual, and let..."
```

On Hamilton this was built against `gcc/11.2`, `boost`, `openmpi/4.1.1`. The standard `cmake -B build-mpi -DMPI=ON` + `make -C build-mpi -j` recipe for that branch.

## Reproducing

> ⚠️ **Safety first.** `stdout` floods at multi-GB/min once the stall sets in. Set a short wall time (`#SBATCH --time=00:05:00`) for the first run, and watch `du -sh <outfile>` while it runs. Don't let it ride at the 3-day partition cap until you've confirmed it actually stalls — a single uncapped attempt can produce hundreds of GB of `*`s.

A minimal slurm script (Hamilton flavour; adapt paths for your cluster):

```bash
#!/bin/bash
#SBATCH -p shared
#SBATCH -n 128
#SBATCH --time=00:05:00
#SBATCH --mem=200834M
#SBATCH --gres=tmp:33M
#SBATCH --output=repro.out
#SBATCH --error=repro.err

module load gcc/11.2 boost openmpi/4.1.1

mpirun -map-by socket:PE=1 --rank-by core \
  /path/to/your/rb-mpi marginal.Rev
```

While it runs:

- `du -sh repro.out` should be growing at ≥ 100 MB/min within ~2 minutes.
- `ls 07206_hg_b_kv.run_stone_*.ckp | wc -l` should stay at **32** (no new `_stone_K.ckp` files appearing — i.e. no progress past the resume).
- On the compute node: pick any `rb-mpi` PID and run `grep voluntary_ctxt_switches /proc/<pid>/status`. One rank should be in the millions while peer ranks are in the thousands.

We've confirmed at **64 cores** (see `evidence/`). If you have fewer cores available, try N ∈ {16, 32} — the minimum process count that triggers the stall is still unknown (10 did not, per @davidcerny; 64 did, per us).

## What we tried that didn't fix it

| Attempt | Result |
|---|---|
| Insert `monitors = VectorMonitors()` immediately before `powerPosterior(mymodel, monitors, moves, ppFile, ...)` to clear the user-defined monitor vector | `.out` flood and stall both persisted. The asterisks are not from `mnScreen` (consistent with [#991 comment](https://github.com/revbayes/revbayes/pull/991#issuecomment-4543286317)). |
| Delete the in-flight `.out` file to reclaim disk space | Cosmetic only — the inode lives on; `rb-mpi`'s stdout fd keeps writing to it, just into a dead inode the user can't see. |

## What we have *not* tried (might be illuminating)

- Resuming with a **contiguous** set of stones (e.g. all of 0..127 or none) to see whether the gap pattern in the present `[96, 100, 104, ..., 124]` set is necessary.
- Running with fewer MPI processes than `steps`. Here we use 128 ranks for 128 stones (i.e. 1 stone per rank, 1 step). With fewer ranks each rank handles multiple stones; that may exercise a different code path.
- Running with `procPerLikelihood > 1`.

Happy to run any of these on Hamilton on request.
