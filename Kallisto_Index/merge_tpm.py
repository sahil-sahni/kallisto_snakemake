#!/usr/bin/env python3
# Merge kallisto abundance.tsv files into transcript- and gene-level TPM matrices.
# Usage: python merge_tpm.py results ../Kallisto_Index/gencode.v38.transcripts.fa
import glob, os, sys
import pandas as pd

res_dir = sys.argv[1] if len(sys.argv) > 1 else "results"
fasta = sys.argv[2] if len(sys.argv) > 2 else None

tpm = {}
for f in sorted(glob.glob(os.path.join(res_dir, "*", "abundance.tsv"))):
    sample = os.path.basename(os.path.dirname(f))
    tpm[sample] = pd.read_table(f, index_col="target_id")["tpm"]
tx = pd.DataFrame(tpm)
tx.to_csv("transcript_tpm.tsv", sep="\t")
print(f"transcript_tpm.tsv: {tx.shape[0]} transcripts x {tx.shape[1]} samples")

if fasta:  # untrimmed GENCODE fasta: >ENST|ENSG|OTTHUMG|OTTHUMT|tx_name|gene_name|len|biotype|
    rows = [l[1:].split("|") for l in open(fasta) if l.startswith(">")]
    t2g = pd.DataFrame({"gene_id": [r[1] for r in rows], "gene_name": [r[5] for r in rows]},
                       index=[r[0] for r in rows])
    gene = tx.join(t2g).groupby(["gene_id", "gene_name"]).sum()
    gene.to_csv("gene_tpm.tsv", sep="\t")
    print(f"gene_tpm.tsv: {gene.shape[0]} genes x {gene.shape[1]} samples")
