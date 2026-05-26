# Reproduction evidence — job 17288360

## Configuration

- **Cluster**: Durham University Hamilton 8 (Rocky Linux 8, Slurm)
- **Node**: cn085 (AMD EPYC 7702, 128 cores, 256 GB RAM, single-node allocation)
- **Cores**: **64** (note: below the 128 of the original failure — bug still reproduces)
- **Partition**: `shared`
- **Wall time**: 00:05:00 hard cap (terminated by `TIMEOUT`)
- **RevBayes**: branch `power-posterior-checkpoint`, commit `65cd9551b1d7ba05da28c017b92938ad4d04d952`
- **Module env**: `gcc/13.2 boost openmpi/4.1.8`
- **Launch**: `mpirun /nobackup/$USER/revbayes/projects/cmake/build-mpi/rb-mpi marginal.Rev`

## Outcome

| Metric | Value |
|---|---|
| Job state | `TIMEOUT` (killed at 5 min wall limit) |
| Elapsed | 00:05:06 |
| `.out` size at TIMEOUT | **4,325,500,312 B = 4.03 GB** |
| Growth rate | ≈ **820 MB/min** |
| MaxRSS (batch step) | 78.3 GB |
| New `_stone_K.ckp` files written during the run | **0** (count stayed at 32) |

A 5-minute run produced **4 GB** of stdout. Extrapolated to the full 3-day wall time, this is ~3.4 TB of `*`s — consistent with the original 390 GB observed in ~6 hours.

## What stdout shows (see `repro_17288360_head_1M.out` for full)

The opening of the `.out` file establishes that RevBayes started normally:

```
Timestamp:	2026	146	18.43306
   Successfully read one character matrix from file 'syab07206.neo.nex'
   Successfully read one character matrix from file 'syab07206.trans.nex'
   Processing file "hg_b_kv.Rev"
89	characters in partition with	3	states
41	characters in partition with	4	states
13	characters in partition with	5	states
7	characters in partition with	6	states
   Processing of file "hg_b_kv.Rev" completed
  - Created powerPosterior object
  - Burnin previously completed; loading post-burnin state

Extending global pre-burnin phase of previous power posterior sampler by 0 iterations.
The simulator uses 10 different moves in a random move schedule with 239.425 moves per iteration


Progress:
0---------------25---------------50---------------75--------------100
**************************************************************************************************************************************************************************************************************************************
```

— after which the file is uniformly `*` characters (verified at tail via `od -c`).

The 64 `Unknown user setting with key 'collapseSampledAncestors'.` lines preceding RevBayes startup are one per MPI rank — harmless setting-name notice for an unused config key.

The sequence of recognisable script-driven events in the `.out`:

1. `Created powerPosterior object` — `powerPosterior(mymodel, monitors, moves, ppFile, cats = 127)` succeeded.
2. `Burnin previously completed; loading post-burnin state` — the `fileExists(ckpBurninDone)` branch fired, `initializeFromCheckpoint(ckpBurnin)` succeeded, then `power_p.burnin(generations = 0, tuningInterval = 1)` was called per the workaround for restoring the sampler state.
3. `Extending global pre-burnin phase ... by 0 iterations.` — RevBayes acknowledged the 0-generation `.burnin()`.
4. *(absent from `.out`)* — there is **no** `Resuming run phase from 8 stone checkpoint(s)` or `Commencing powerPosterior run at ...` line. Either the resume-from-stones initialisation never returned, or it did and the subsequent `power_p.run(...)` call produced the progress bar above and then nothing else.

The progress bar line (`0---------------25...100`) corresponds to the burnin progress bar in the [PR #991 cover letter screenshot](https://github.com/revbayes/revbayes/pull/991), which is hardcoded into the sampler and runs independently of the `monitors` vector — consistent with @davidcerny's [diagnosis](https://github.com/revbayes/revbayes/pull/991#issuecomment-4543286317) that `mnScreen` is not the culprit. (Note: in this run `mnScreen` is still in the `monitors` vector — we did *not* apply the `monitors = VectorMonitors()` workaround here, since the workaround did not change the symptom on job 17284288 either.)

## Stone-checkpoint progress

```
$ ls 07206_hg_b_kv.run_stone_*.ckp | wc -l
32
```

This matches the 8 stones × 4-file checkpoint quartets that were present at job start. **Zero new stone checkpoint files were written during the run** — confirming that whatever loop is producing the `*`s, it is not advancing the MCMC.

## Files in this directory

- `repro_17288360_head_1M.out` — first 1 MB of stdout (script-driven messages + start of `*` flood)
- `repro_17288360_tail_1M.out` — last 1 MB of stdout (pure `*`s)
- `repro_17288360.err` — slurmstepd termination message
- `sacct.txt` — `sacct -j 17288360 -P` output
- `../test-repro.sh` — the slurm script that produced this run

## What this does not yet establish

- We have not measured `voluntary_ctxt_switches` for the individual ranks during this run (the job ended before we could grab them — sampling was active for only ~5 minutes and the bug fires immediately).
- We have not yet tried fewer than 64 cores; the minimum process count that triggers the bug is still unknown. (At 10 cores @davidcerny did not observe it.)
- We have not yet tested resumes from a *contiguous* stone checkpoint set; the present `[96, 100, …, 124]` gap pattern may or may not be necessary.
