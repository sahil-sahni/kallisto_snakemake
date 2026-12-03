#!/bin/bash
# Set up and submit one cohort.  Usage:  bash submit_cohort.sh PRJEB23709
# Creates cohorts/<ACCESSION>/ with its own samples.tsv, config.yaml, logs and results,
# then submits a Slurm job that runs the shared Snakefile_sra inside that folder.
set -euo pipefail

ACC=$1
BASE=/data1/chanj3/sahnis1/ICB_dataset/kallisto_snakemake
RUN=$BASE/Run_Kallisto
DIR=$RUN/cohorts/$ACC

mkdir -p "$DIR"
cd "$DIR"

# 1. sample list from ENA (paired-end runs only)
curl -s "https://www.ebi.ac.uk/ena/portal/api/filereport?accession=${ACC}&result=read_run&fields=run_accession,library_layout,sample_alias,sample_title&format=tsv" > runinfo.tsv
awk -F'\t' 'BEGIN{OFS="\t"; print "sample","read1","read2"} NR>1 && $2=="PAIRED" {print $1, $1"_1.fastq.gz", $1"_2.fastq.gz"}' runinfo.tsv > samples.tsv
N=$(($(wc -l < samples.tsv) - 1))
TOTAL=$(($(wc -l < runinfo.tsv) - 1))
echo "$ACC: $N paired-end runs (of $TOTAL total)"
if [ "$N" -eq 0 ]; then echo "No paired-end runs found; nothing submitted." >&2; exit 1; fi

# 2. config for this cohort
cat > config.yaml << CFG
sample_file: samples.tsv
KALLISTO_INDEX: $BASE/Kallisto_Index/gencode.v40.transcripts.idx
DATASET_PATH: data
OUTPUT_PATH: results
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
  --set-threads kallisto=4 download=2 \\
  --resources download=6 mem_mb=90000 \\
  --keep-going --rerun-incomplete

python $RUN/merge_tpm.py results $BASE/Kallisto_Index/gencode.v40.transcripts.fa
JOB
