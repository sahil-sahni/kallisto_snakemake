# kallisto_snakemake: SRA/ENA cohorts → kallisto TPM

Snakemake pipeline that downloads paired-end RNA-seq runs for a public BioProject
(SRA/ENA), quantifies them with **kallisto v0.46.1** against **GENCODE v40**, and
writes transcript- and gene-level TPM tables. Each cohort runs as its own Slurm job.

Adapted from [LupienLab/kallisto_snakemake](https://github.com/LupienLab/kallisto_snakemake)
(originally forked from [bhklab/Snakemake](https://github.com/bhklab/Snakemake/tree/master/Kallisto_Snakemake)).
The index build and the `kallisto quant` command are unchanged from the original;
the additions are the download step, per-cohort runs and the TPM merge.

## Repository layout

```
kallisto_snakemake/
├── kallisto_envr.yml          # condo environment for repository
├── Kallisto_Index/
│   └── Snakemake              # downloads GENCODE v40 transcripts and builds the kallisto index
└── Run_Kallisto/
    ├── Snakefile_sra          # download (prefetch/fasterq-dump) → kallisto quant → delete FASTQs
    ├── submit_cohort.sh       # sets up cohorts/<ACCESSION>/ and submits its Slurm job
    ├── merge_tpm.py           # merges abundance.tsv files into TPM matrices
    ├── Snakefile, sbatch.sh,  # original pipeline files, kept for reference (from LupienLab/kallisto_snakemake)
    │   cluster_config.yaml
    └── cohorts/
        └── <ACCESSION>/
            ├── runinfo.tsv    # run list from ENA            
            ├── samples.tsv    # paired-end runs to process    
            ├── config.yaml    # paths for this cohort         
            ├── data/          # temporary FASTQs              
            ├── logs/          # per-sample logs               
            ├── results/       # <run>/abundance.tsv           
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
2. downloads the run list from ENA and writes `samples.tsv` with the paired-end runs
   (it prints how many runs were found out of the total);
3. writes `config.yaml` for the cohort;
4. submits a Slurm job named `kal_<ACCESSION>`, which runs `Snakefile_sra` and then
   `merge_tpm.py`.

To run several cohorts at once, run the script once per accession. Each job runs up
to 6 downloads at a time, so 2–3 cohorts at once is a reasonable limit. Each running
cohort needs about 100 GB of free disk for temporary FASTQs.

Only public data works with this script. dbGaP (controlled-access) cohorts need their
own `samples.tsv` and `--ngc <key.ngc>` added to `prefetch` in `Snakefile_sra`.

## Step 4: Monitor

```bash
squeue -u $USER
for d in cohorts/*/; do
  echo "$d $(ls $d/results/*/abundance.tsv 2>/dev/null | wc -l) / $(($(wc -l < $d/samples.tsv)-1))"
done
```

Logs are in `cohorts/<ACCESSION>/kallisto_<jobid>.log` and
`cohorts/<ACCESSION>/logs/{download,kallisto}/<run>.log`.

## Step 5 (optional): Stop, retry or redo

| Task | Command |
|---|---|
| Stop a cohort | `scancel -u $USER -n kal_<ACCESSION>` |
| Retry after a stop, time-out or failures | `rm -rf cohorts/<ACCESSION>/data/tmp && bash submit_cohort.sh <ACCESSION>` |
| Redo one finished sample | `rm -rf cohorts/<ACCESSION>/results/<run>`, then resubmit |
| Find failed samples | `grep -l -i -E "error|fail" cohorts/<ACCESSION>/logs/*/*.log` |

Finished samples are skipped on a retry. The job runs `--unlock` and
`--rerun-incomplete`, so no other cleanup is needed.

## Output

When a cohort finishes, its folder contains:

- `transcript_tpm.tsv`: transcripts × runs
- `gene_tpm.tsv`: genes × runs, with `gene_id` (versioned Ensembl) and `gene_name`,
  made by summing transcript TPMs per gene

Columns are run accessions (SRR/ERR). Use `runinfo.tsv` (`sample_alias`,
`sample_title`) to map runs to patients and timepoints.

When combining these tables with datasets annotated with a different GENCODE release
(for example v19), match genes on the Ensembl ID without the version suffix, or on
the gene symbol.

### Disclaimer
README and some portion of the code was modified using AI for parallelization purposes
