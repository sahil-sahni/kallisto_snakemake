# kallisto_snakemake: SRA/ENA cohorts → kallisto TPM
 
Snakemake pipeline that downloads the RNA-seq runs of a public BioProject (SRA/ENA),
paired-end and single-end, quantifies them with **kallisto v0.46.1** against
**GENCODE v40**, and writes transcript- and gene-level TPM tables. Runs that belong to
the same experiment (SRX/ERX) are quantified together as one sample. Each cohort runs
as its own Slurm job.
 
Adapted from [LupienLab/kallisto_snakemake](https://github.com/LupienLab/kallisto_snakemake)
(originally forked from [bhklab/Snakemake](https://github.com/bhklab/Snakemake/tree/master/Kallisto_Snakemake)).
The index build and the `kallisto quant` command are unchanged from the original;
the additions are the download step, single-end support, merging of multi-run
samples, per-cohort runs and the TPM merge.
 
## Repository layout
 
```
kallisto_snakemake/
├── kallisto_envr.yml          # conda environment for the repository
├── Kallisto_Index/
│   └── Snakemake              # downloads GENCODE v40 transcripts and builds the kallisto index
└── Run_Kallisto/
    ├── Snakefile_sra          # download (prefetch/fasterq-dump) → kallisto quant → delete FASTQs
    │                          #   (paired- and single-end; runs merged per experiment)
    ├── submit_cohort.sh       # sets up cohorts/<ACCESSION>/ and submits its Slurm job
    ├── merge_tpm.py           # merges abundance.tsv files into TPM matrices
    ├── Snakefile, sbatch.sh,  # original pipeline files, kept for reference (from LupienLab/kallisto_snakemake)
    │   cluster_config.yaml
    └── cohorts/
        └── <ACCESSION>/
            ├── runinfo.tsv    # run list from ENA            
            ├── samples.tsv    # RNA-seq runs to process: sample, run, layout
            ├── config.yaml    # paths and single-end settings for this cohort
            ├── data/          # temporary FASTQs
            ├── logs/          # download/<run>.log, kallisto/<sample>.log
            ├── results/       # <sample>/abundance.tsv (one folder per SRX/ERX)
            └── gene_tpm.tsv, transcript_tpm.tsv
```
 
## Requirements
 
- Slurm cluster
- Conda/mamba environment named `kallisto`:
 
```bash
mamba env create -f kallisto_envr.yml
conda activate kallisto
```
 
Check the version with `kallisto version`. The index and the quantification must be
run with the same kallisto version; indexes built by 0.50+ cannot be read by 0.46.1.
 
## Configure
 
Before the first run, edit these lines in `Run_Kallisto/submit_cohort.sh`:
 
- `BASE=`: full path to this repository on your cluster
- `#SBATCH --partition`, `--mail-user`, and the other `#SBATCH` lines in the job section
- `KALLISTO_INDEX` and the FASTA passed to `merge_tpm.py`: these must point to the index
  and FASTA you build in Step 2 (`gencode.v40.transcripts.idx` / `.fa` by default)
- `FRAG_LEN` / `FRAG_SD` (optional): fragment length mean and SD used for single-end
  runs; see [Single-end runs](#single-end-runs)
 
## Step 1: Clone repository (once)
 
```bash
cd /path/to/your/project/space
git clone https://github.com/sahil-sahni/kallisto_snakemake.git kallisto_snakemake
cd kallisto_snakemake
```
 
## Step 2: Build the index (once)
 
```bash
cd Kallisto_Index
sbatch --mem=40g -c 1 -t 4:00:00 -o index_v40.log --wrap \
  "source ~/miniforge3/etc/profile.d/conda.sh && conda activate kallisto && snakemake --snakefile Snakemake --cores 1"
```
 
This produces `gencode.v40.transcripts.idx` and `gencode.v40.transcripts.fa`.
Building the index needs about 30 GB of memory; with less, it is killed (exit status 137).
 
## Step 3: Submit a cohort
 
```bash
cd Run_Kallisto
bash submit_cohort.sh PRJEB23709
```
 
For each accession, the script:
 
1. creates `cohorts/<ACCESSION>/`;
2. downloads the run list from ENA into `runinfo.tsv` and prints how many runs there
   are of each library strategy / source (RNA-Seq, WXS, WGS, ...);
3. writes `samples.tsv` with the runs whose library strategy is `RNA-Seq` and source
   is `TRANSCRIPTOMIC`, paired-end and single-end, one row per run:
 
   | sample | run | layout |
   |---|---|---|
   | SRX3241167 | SRR6077741 | PAIRED |
   | ERX2155512 | ERR2208891 | SINGLE |
 
   `sample` is the run's experiment accession (SRX/ERX). It then prints how many
   paired-end and single-end runs it kept and how many samples they make, and stops
   without submitting if no RNA-seq runs were found;
4. writes `config.yaml` for the cohort;
5. submits a Slurm job named `kal_<ACCESSION>`, which runs `Snakefile_sra` and then
   `merge_tpm.py`.
 
To run several cohorts at once, run the script once per accession. Each job runs up
to 6 downloads at a time, so 2–3 cohorts at once is a reasonable limit. Each running
cohort needs about 100 GB of free disk for temporary FASTQs.
 
Only public data works with this script. dbGaP (controlled-access) cohorts need their
own `samples.tsv` (same `sample`, `run`, `layout` columns) and `--ngc <key.ngc>` added
to both `prefetch` commands in `Snakefile_sra`.
 
### Single-end runs
 
kallisto cannot estimate fragment length from single-end reads, so single-end samples
are quantified with `--single -l FRAG_LEN -s FRAG_SD` (200 and 20 by default, set in
the cohort's `config.yaml`). If the library prep reports a mean fragment size (for
example from a Bioanalyzer trace), set these to match before submitting. Paired-end
samples ignore both values.
 
### Samples sequenced over several runs
 
When an experiment (SRX/ERX) was sequenced over several runs, all of its runs are
downloaded and passed to one `kallisto quant` call, so the sample gets one
`abundance.tsv`. A sample whose runs mix `PAIRED` and `SINGLE` stops the pipeline
with an error naming it; split or drop those rows in `samples.tsv` and resubmit.
 
`Snakefile_sra` still accepts a `samples.tsv` with only a `sample` column (each row is
its own run, all paired-end), as written by earlier versions of `submit_cohort.sh`.
 
## Step 4: Monitor
 
```bash
squeue -u $USER
for d in cohorts/*/; do
  echo "$d $(ls $d/results/*/abundance.tsv 2>/dev/null | wc -l) / $(awk 'NR>1 {print $1}' $d/samples.tsv | sort -u | wc -l) samples"
done
```
 
Logs are in `cohorts/<ACCESSION>/kallisto_<jobid>.log`,
`cohorts/<ACCESSION>/logs/download/<run>.log` (one per run) and
`cohorts/<ACCESSION>/logs/kallisto/<sample>.log` (one per SRX/ERX sample).
 
## Step 5 (optional): Stop, retry or redo
 
| Task | Command |
|---|---|
| Stop a cohort | `scancel -u $USER -n kal_<ACCESSION>` |
| Retry after a stop, time-out or failures | `rm -rf cohorts/<ACCESSION>/data/tmp && bash submit_cohort.sh <ACCESSION>` |
| Redo one finished sample | `rm -rf cohorts/<ACCESSION>/results/<sample>` (the SRX/ERX), then resubmit |
| Find failed downloads or samples | `grep -l -i "error\|fail" cohorts/<ACCESSION>/logs/*/*.log` (download logs are named by run, kallisto logs by sample) |
 
Finished samples are skipped on a retry. The job runs `--unlock` and
`--rerun-incomplete`, so no other cleanup is needed.
 
## Output
 
When a cohort finishes, its folder contains:
 
- `transcript_tpm.tsv`: transcripts × samples
- `gene_tpm.tsv`: genes × samples, with `gene_id` (versioned Ensembl) and `gene_name`,
  made by summing transcript TPMs per gene
 
Columns are experiment accessions (SRX/ERX), not run accessions: a sample sequenced
over several runs appears once. To map columns to patients and timepoints, join on
`experiment_accession` in `runinfo.tsv`, which also has `run_accession`,
`library_name`, `sample_alias` and `sample_title`.
 
Cohort tables from before this change have run accessions (SRR/ERR) as columns and
paired-end runs only; rerun the cohort to get the new format.
 
When combining these tables with datasets annotated with a different GENCODE release
(for example v19), match genes on the Ensembl ID without the version suffix, or on
the gene symbol.
 
### Disclaimer
README and some portion of the code was modified using AI for parallelization purposes
 
