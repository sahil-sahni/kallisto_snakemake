#!/bin/bash
# Set up and submit one cohort.  Usage:  bash submit_cohort.sh PRJEB23709 [latest]
#   latest: keep only the most recently published run of each experiment (SRX). Use it when
#   SRA reloaded a study and every experiment lists the same reads twice (old + new SRR).
#   Leave it off when an experiment has several real lanes/runs, which must all be kept.
# Creates cohorts/<ACCESSION>/ with its own samples.tsv, config.yaml, logs and results,
# then submits a Slurm job that runs the shared Snakefile_sra inside that folder.
set -euo pipefail

ACC=$1
MODE=${2:-all}
BASE=/data1/chanj3/sahnis1/ICB_dataset/kallisto_snakemake
RUN=$BASE/Run_Kallisto
DIR=$RUN/cohorts/$ACC

mkdir -p "$DIR"
cd "$DIR"

# 1. sample list from ENA: RNA-seq runs only (WXS/WGS/ChIP etc. are skipped), paired- and single-end
curl -s "https://www.ebi.ac.uk/ena/portal/api/filereport?accession=${ACC}&result=read_run&fields=run_accession,library_layout,library_strategy,library_source,experiment_accession,library_name,sample_alias,sample_title,first_public&format=tsv" > runinfo.tsv
echo "$ACC: runs by library_strategy / library_source:"
awk -F'\t' 'NR>1 {print "   " $3 " / " $4}' runinfo.tsv | sort | uniq -c
# one row per run; runs of the same experiment (SRX/ERX) are merged into one sample
awk -F'\t' 'BEGIN{OFS="\t"; print "sample","run","layout"} NR>1 && $3=="RNA-Seq" && $4=="TRANSCRIPTOMIC" && ($2=="PAIRED" || $2=="SINGLE") {print $5, $1, $2}' runinfo.tsv > samples.tsv
if [ "$MODE" = "latest" ]; then
  # newest run per experiment: sort by experiment, then first_public and run, newest first
  awk -F'\t' 'BEGIN{OFS="\t"} NR>1 && $3=="RNA-Seq" && $4=="TRANSCRIPTOMIC" && ($2=="PAIRED" || $2=="SINGLE") {print $5, $9, $1, $2}' runinfo.tsv \
    | sort -t$'\t' -k1,1 -k2,2r -k3,3r | awk -F'\t' 'BEGIN{OFS="\t"; print "sample","run","layout"} !seen[$1]++ {print $1, $3, $4}' > samples.tsv
  echo "$ACC: mode 'latest': keeping one run per experiment"
fi
PE=$(awk -F'\t' '$3=="PAIRED"' samples.tsv | wc -l)
SE=$(awk -F'\t' '$3=="SINGLE"' samples.tsv | wc -l)
NS=$(awk -F'\t' 'NR>1 {print $1}' samples.tsv | sort -u | wc -l)
echo "$ACC: keeping $PE paired-end + $SE single-end RNA-Seq runs, from $NS samples (experiments)"
if [ $((PE + SE)) -eq 0 ]; then echo "No RNA-Seq runs found; nothing submitted. Check the counts above." >&2; exit 1; fi

# 2. config for this cohort
cat > config.yaml << CFG
sample_file: samples.tsv
KALLISTO_INDEX: $BASE/Kallisto_Index/gencode.v38.transcripts.idx
DATASET_PATH: data
OUTPUT_PATH: results
FRAG_LEN: 200   # single-end runs only
FRAG_SD: 20     # single-end runs only
CFG

# 3. submit the job
sbatch << JOB
#!/bin/bash
#SBATCH --time=3-00:00:00
#SBATCH --mem=100g
#SBATCH --partition=chanj3,gpu
#SBATCH --mail-type=BEGIN,END,TIME_LIMIT_50,TIME_LIMIT_80,FAIL
#SBATCH --mail-user=sahnis1@mskcc.org
#SBATCH --cpus-per-task=16
#SBATCH --job-name=kal_$ACC
#SBATCH --output=$DIR/kallisto_%j.log

source ~/miniforge3/etc/profile.d/conda.sh
conda activate kallisto
cd $DIR

snakemake -s $RUN/Snakefile_sra --configfile config.yaml --unlock
snakemake -s $RUN/Snakefile_sra --configfile config.yaml --cores 16 \\
  --set-threads kallisto=4 download_pe=2 download_se=2 \\
  --resources download=6 mem_mb=90000 \\
  --keep-going --rerun-incomplete

python $RUN/merge_tpm.py results $BASE/Kallisto_Index/gencode.v38.transcripts.fa
JOB
