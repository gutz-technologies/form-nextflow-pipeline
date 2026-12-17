#!/usr/bin/env python3
"""Write one BIOM file per merged table of a FORM run (one sequencing delivery).

Each table argument is NAME=KIND:PATH:
  humann     a humann_join_tables matrix (merged_<feature>_<version>.tsv). Writes
             NAME.biom from the unstratified rows (no "|"), and with --stratified
             also NAME_stratified.biom from the "|" rows. UNMAPPED, UNGROUPED and
             UNINTEGRATED rows are kept as HUMAnN wrote them.
  metaphlan  merge_metaphlan_tables.py output: every clade row as written.
  tsv        a plain matrix: header row of sample IDs, then feature<TAB>values
             (for example GBM module abundance).

HUMAnN 4 writes "# READS_INITIAL" and "# READS_UNMAPPED" rows above its
"# Gene Family ..." header; they become BIOM sample metadata (reads_initial,
reads_unmapped). A HUMAnN table's units are taken from its header (HUMAnN 4:
"Adjusted CPMs") unless --units names them.

Sample IDs are the column names with the tool's suffix removed: HUMAnN's
_Abundance[-RPKs|-RELAB|-CPM] and any --strip-suffix (MetaPhlAn adds
_<index>). IDs are never otherwise changed. Values are written as the tool
wrote them (CPM, relative abundance, ...); nothing is renormalised.

Checks (exit 1 on failure): unique sample and feature IDs, finite and
non-negative values, and every sample's column total equal in the table and
in the BIOM (relative tolerance 1e-12). The summary JSON names files, counts,
units and SHA256 checksums; it carries no sample IDs. With --readme, a
README.md for the deposit says who wrote it and lists the BIOMs (no sample IDs).
"""
import argparse
import hashlib
import json
import os
import re
import sys
from array import array

import numpy as np
from scipy import sparse
import biom
from biom.util import biom_open

HUMANN_SUFFIX = re.compile(r"_Abundance(-RPKs|-RELAB|-CPM)?$")
RTOL = 1e-12


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


class Part:
    """Sparse rows of one output table, filled while the matrix streams by."""

    def __init__(self, name, ncols):
        self.name, self.ncols = name, ncols
        self.features = []
        self.rows, self.cols, self.vals = array("q"), array("q"), array("d")
        self.seen = set()
        self.totals = np.zeros(ncols)

    def add(self, feat, values):
        if feat in self.seen:
            raise SystemExit(f"{self.name}: repeated feature row")
        self.seen.add(feat)
        i = len(self.features)
        self.features.append(feat)
        v = np.array(values, dtype=float)
        if not np.all(np.isfinite(v)) or np.any(v < 0):
            raise SystemExit(f"{self.name}: negative or non-finite value")
        self.totals += v
        nz = np.nonzero(v)[0]
        self.rows.extend([i] * len(nz))
        self.cols.extend(nz.tolist())
        self.vals.extend(v[nz].tolist())  # compact arrays: large merged tables fit in memory

    def table(self, samples, sample_metadata=None):
        m = sparse.coo_matrix((np.frombuffer(self.vals), (np.frombuffer(self.rows, dtype=np.int64), np.frombuffer(self.cols, dtype=np.int64))),
                              shape=(len(self.features), self.ncols)).tocsr()
        t = biom.Table(m, observation_ids=self.features, sample_ids=samples,
                       sample_metadata=sample_metadata)
        got = np.asarray(t.sum(axis="sample")).ravel()
        if not np.allclose(got, self.totals, rtol=RTOL, atol=1e-9):
            raise SystemExit(f"{self.name}: column totals changed in the BIOM")
        return t


READS_ROW = re.compile(r"^# (READS_[A-Z_]+)\t")


def stream(path, kind, name, stratified):
    """(column names, [Part], header label, {metadata row: values}) for one merged matrix.

    Before the header, a comment line without a tab (MetaPhlAn's '#mpa_v...') is
    skipped, and a HUMAnN '# READS_*' row is kept as per-sample metadata.
    """
    header, parts, label, meta = None, None, None, {}
    with open(path) as fh:
        for n, line in enumerate(fh, 1):
            line = line.rstrip("\n")
            if not line:
                continue
            if header is None:
                if line.startswith("#") and "\t" not in line:
                    continue  # '#mpa_vOct22_...' database line
                m = READS_ROW.match(line) if kind == "humann" else None
                if m:
                    meta[m.group(1).lower()] = line.split("\t")[1:]
                    continue
                label = line.split("\t")[0].lstrip("#").strip()
                header = line.split("\t")[1:]
                parts = [Part(name, len(header))]
                if kind == "humann" and stratified:
                    parts.append(Part(f"{name}_stratified", len(header)))
                continue
            cols = line.split("\t")
            if len(cols) != len(header) + 1:
                raise SystemExit(f"{os.path.basename(path)} line {n}: {len(cols) - 1} values, "
                                 f"expected {len(header)}")
            if kind == "humann" and "|" in cols[0]:
                if stratified:
                    parts[1].add(cols[0], cols[1:])
                continue
            parts[0].add(cols[0], cols[1:])
    if header is None:
        raise SystemExit(f"{os.path.basename(path)}: no header line")
    for key, values in meta.items():
        if len(values) != len(header):
            raise SystemExit(f"{os.path.basename(path)}: {key} row has {len(values)} values, "
                             f"expected {len(header)}")
        try:
            meta[key] = [float(v) for v in values]
        except ValueError:
            raise SystemExit(f"{os.path.basename(path)}: {key} row is not numeric") from None
    return header, parts, label, meta


def clean_ids(columns, kind, strip):
    out = []
    for c in columns:
        s = HUMANN_SUFFIX.sub("", c) if kind == "humann" else c
        for suf in strip:
            if suf and s.endswith(suf):
                s = s[: -len(suf)]
        out.append(s)
    if len(set(out)) != len(out):
        raise SystemExit("two columns give the same sample ID after removing suffixes")
    return out


def write(table, path, generated_by):
    with biom_open(path, "w") as fh:
        table.to_hdf5(fh, generated_by)


def readme(path, summary, notes):
    lines = ["# BIOM tables of one FORM run", "",
             "Written by form-nextflow-pipeline (`bin/form_bioms.py`, `modules/bioms`).",
             "One run covers one sequencing delivery: the samples of that delivery are",
             "merged; tables of other deliveries are not joined here.", ""]
    lines += [f"- {k}: {v}" for k, v in notes]
    lines += [f"- samples: {summary['samples']} (same in every table: "
              f"{str(summary['same_samples_in_every_table']).lower()})",
              f"- biom-format: {summary['biom_format']}", "",
              "| BIOM | From | Features | Units |", "| --- | --- | --- | --- |"]
    lines += [f"| `{t['biom']}` | `{t['source']}` | {t['features']} | {t['units'] or ''} |"
              for t in summary["tables"]]
    lines += ["", "Checksums and counts: `biom_summary.json`."]
    with open(path, "w") as fh:
        fh.write("\n".join(lines) + "\n")


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("tables", nargs="+", help="NAME=KIND:PATH (KIND humann | metaphlan | tsv)")
    ap.add_argument("--out-dir", default="bioms")
    ap.add_argument("--summary", default="biom_summary.json")
    ap.add_argument("--stratified", action="store_true", help="also write HUMAnN stratified rows")
    ap.add_argument("--strip-suffix", action="append", default=[],
                    help="remove this suffix from sample IDs (repeatable)")
    ap.add_argument("--units", action="append", default=[], help="NAME=units, recorded in the summary")
    ap.add_argument("--expect-samples", type=int, help="fail unless every table has this many samples")
    ap.add_argument("--readme", help="also write a README.md for the deposit here")
    ap.add_argument("--note", action="append", default=[],
                    help="KEY=VALUE line for the README, such as the pipeline version (repeatable)")
    args = ap.parse_args()

    units = dict(u.split("=", 1) for u in args.units)
    os.makedirs(args.out_dir, exist_ok=True)
    summary = {"generated_by": "form-nextflow-pipeline bin/form_bioms.py", "biom_format": biom.__version__,
               "tables": []}
    sample_sets = {}
    for spec in args.tables:
        name, rest = spec.split("=", 1)
        kind, path = rest.split(":", 1)
        if kind not in ("humann", "metaphlan", "tsv"):
            raise SystemExit(f"unknown kind {kind!r}")
        columns, parts, label, meta = stream(path, kind, name, args.stratified)
        samples = clean_ids(columns, kind, args.strip_suffix)
        sample_md = [{k: v[j] for k, v in meta.items()} for j in range(len(samples))] if meta else None
        default_units = None
        if kind == "humann":
            m = re.search(r"HUMAnN \S+ (.+)$", label or "")
            default_units = m.group(1) if m else None
        for part in parts:
            table = part.table(samples, sample_md)
            out = os.path.join(args.out_dir, f"{part.name}.biom")
            write(table, out, f"FORM {kind} {os.path.basename(path)}")
            summary["tables"].append({
                "name": part.name, "kind": kind, "stratified": part.name.endswith("_stratified"),
                "source": os.path.basename(path), "source_sha256": sha256(path),
                "biom": os.path.basename(out), "biom_sha256": sha256(out),
                "samples": len(samples), "features": len(part.features), "nonzero": int(table.nnz),
                "units": units.get(part.name, units.get(name, default_units)),
                "header": label, "sample_metadata": sorted(meta),
            })
            sample_sets[part.name] = set(samples)
            print(f"{part.name}: {len(samples)} samples, {len(part.features)} features", flush=True)
    sizes = {len(s) for s in sample_sets.values()}
    if args.expect_samples is not None and sizes != {args.expect_samples}:
        raise SystemExit(f"expected {args.expect_samples} samples in every table, found {sorted(sizes)}")
    ref = next(iter(sample_sets.values()))
    summary["same_samples_in_every_table"] = all(s == ref for s in sample_sets.values())
    summary["samples"] = len(ref)
    with open(args.summary, "w") as fh:
        json.dump(summary, fh, indent=2)
        fh.write("\n")
    if args.readme:
        readme(args.readme, summary, [n.split("=", 1) for n in args.note])
    return 0


if __name__ == "__main__":
    sys.exit(main())
