#!/bin/bash
#SBATCH -n 64
#SBATCH -p shared
#SBATCH --time=00:05:00
#SBATCH --mem=128G
#SBATCH --gres=tmp:1G
#SBATCH --nodes=1
#SBATCH --job-name=repro-pp-stall
#SBATCH --output=/nobackup/%u/repro-pp-stall/repro_%j.out
#SBATCH --error=/nobackup/%u/repro-pp-stall/repro_%j.err

set -uo pipefail

cd /nobackup/$USER/repro-pp-stall/source

# Sanity check: confirm we have the resume state we expect.
echo "[harness] start at $(date -Iseconds)"
echo "[harness] cwd: $(pwd)"
echo "[harness] burnin files:"
ls 07206_hg_b_kv.burnin* 2>/dev/null
echo "[harness] stone-checkpoint count (expect 32):"
ls 07206_hg_b_kv.run_stone_*.ckp 2>/dev/null | wc -l
echo "[harness] launching rb-mpi"

module load gcc/13.2 boost openmpi/4.1.8

mpirun /nobackup/$USER/revbayes/projects/cmake/build-mpi/rb-mpi marginal.Rev

echo "[harness] mpirun exit: $? at $(date -Iseconds)"
