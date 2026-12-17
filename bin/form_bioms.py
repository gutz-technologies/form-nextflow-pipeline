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
gene family or pathway header. These become sample metadata. Units come
from --units, then the table type (_relab or MetaPhlAn), then the HUMAnN
header if it names a unit.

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


def numbers(fields, line):
    try:
        values = np.asarray(fields, dtype=float)
    except ValueError:
        raise SystemExit(f"line {line}: non-numeric value") from None
    if not np.isfinite(values).all() or (values < 0).any():
        raise SystemExit(f"line {line}: negative or non-finite value")
    return values


def clean_ids(columns, kind, suffixes):
    samples = []
    for column in columns:
        sample = HUMANN_SUFFIX.sub("", column) if kind == "humann" else column
        for suffix in suffixes:
            if suffix and sample.endswith(suffix):
                sample = sample[:-len(suffix)]
        if not sample.strip() or "\x00" in sample:
            raise SystemExit("empty or invalid sample ID after removing suffixes")
        samples.append(sample)
    if len(set(samples)) != len(samples):
        raise SystemExit("duplicate sample ID after removing suffixes")
    return samples


def read_header(rows, kind, suffixes):
    meta = {}
    index = None
    for line, fields in rows:
        label = fields[0].lstrip("#").strip()
        columns = fields[1:]
        if kind == "humann" and re.fullmatch(r"READS_[A-Z0-9_]+", label):
            key = label.lower()
            if key in meta:
                raise SystemExit(f"line {line}: duplicate read metadata")
            meta[key] = numbers(columns, line)
            continue
        if kind == "metaphlan" and fields[0].startswith("#mpa_v"):
            index = "_" + label
            continue
        if kind == "humann":
            header = re.match(r"^(Gene Family|Pathway)\b", label)
        elif kind == "metaphlan":
            header = label == "clade_name"
        else:
            header = bool(columns)
        if not header and fields[0].startswith("#"):
            continue
        if not header or not columns:
            raise SystemExit(f"line {line}: expected a header with sample columns")
        if any(len(values) != len(columns) for values in meta.values()):
            raise SystemExit(f"line {line}: read metadata width differs from header")
        if index and index not in suffixes:
            suffixes = [index, *suffixes]
        return label, clean_ids(columns, kind, suffixes), meta
    raise SystemExit("missing header")


def table_units(kind, name, path, label):
    if kind == "metaphlan":
        return "relative abundance (%)"
    if kind == "humann":
        # Renormalisation leaves the original CPM header intact.
        if name.endswith("_relab") or re.search(r"_relab_humann_[^/]+\.tsv$", os.path.basename(path)):
            return "relative abundance (HUMAnN renorm relab)"
        match = re.search(r"\bHUMAnN\s+\S+\s+(.+)$", label)
        if match:
            return match.group(1)
    return None


class Part:
    """Build CSR directly, storing one offset per row, including all-zero rows."""

    def __init__(self, name, ncols):
        self.name = name
        self.features = {}
        self.offsets = array("i", [0])
        self.cols = array("i")
        self.vals = array("d")
        self.totals = np.zeros(ncols)

    def add(self, feature, values, line):
        if feature in self.features:
            raise SystemExit(f"line {line}: repeated feature row")
        self.features[feature] = None
        with np.errstate(over="raise"):
            self.totals += values
        nz = np.flatnonzero(values)
        if len(self.vals) + len(nz) > np.iinfo(np.int32).max:
            raise SystemExit("too many nonzero entries for BIOM 2.1 indices")
        self.cols.frombytes(nz.astype(np.int32).tobytes())
        self.vals.frombytes(values[nz].tobytes())
        self.offsets.append(len(self.vals))

    def write(self, path, samples, metadata, generated_by):
        matrix = sparse.csr_matrix((np.frombuffer(self.vals),
                                    np.frombuffer(self.cols, np.int32),
                                    np.frombuffer(self.offsets, np.int32)),
                                   shape=(len(self.features), len(samples)))
        table = biom.Table(matrix, observation_ids=list(self.features),
                           sample_ids=samples, sample_metadata=metadata)
        with biom_open(path, "w") as fh:
            table.to_hdf5(fh, generated_by)


def check_totals(path, expected):
    # Sum the stored values per sample, reading the file in bounded chunks.
    got = np.zeros_like(expected)
    step = 1 << 20
    with biom_open(path, "r") as fh:
        matrix = fh["observation/matrix"]
        for start in range(0, len(matrix["data"]), step):
            # Match Part.add's addition order even across chunk boundaries.
            np.add.at(got, matrix["indices"][start:start + step],
                      matrix["data"][start:start + step])
    if not np.allclose(got, expected, rtol=RTOL, atol=0):
        raise SystemExit("column totals changed in the BIOM")


def read_parts(name, kind, path, args):
    with open(path, encoding="utf-8-sig") as fh:
        rows = ((n, line.rstrip("\n").split("\t")) for n, line in enumerate(fh, 1)
                if line != "\n")
        label, samples, meta = read_header(rows, kind, args.strip_suffix)
        if args.expect_samples is not None and len(samples) != args.expect_samples:
            raise SystemExit(f"expected {args.expect_samples} samples, found {len(samples)}")
        parts = [Part(name, len(samples))]
        if kind == "humann" and args.stratified:
            parts.append(Part(name + "_stratified", len(samples)))
        for line, fields in rows:
            if len(fields) != len(samples) + 1:
                raise SystemExit(f"line {line}: {len(fields)-1} values, expected {len(samples)}")
            feature = fields[0]
            if not feature.strip() or "\x00" in feature:
                raise SystemExit(f"line {line}: empty or invalid feature ID")
            if kind == "humann" and feature.startswith("#"):
                raise SystemExit(f"line {line}: unexpected header or metadata after header")
            stratified = kind == "humann" and "|" in feature
            if not stratified or args.stratified:
                part = parts[1] if stratified else parts[0]
                part.add(feature, numbers(fields[1:], line), line)
    return label, samples, meta, parts


def convert(name, kind, path, args):
    label, samples, meta, parts = read_parts(name, kind, path, args)
    metadata = [dict(zip(meta, row)) for row in zip(*meta.values())] if meta else None
    default = args.units.get(name, table_units(kind, name, path, label))
    source = os.path.basename(path)
    digest = sha256(path)
    records = []
    for i, part in enumerate(parts):
        out = os.path.join(args.out_dir, part.name + ".biom")
        part.write(out, samples, metadata, f"FORM {kind} {source}")
        check_totals(out, part.totals)
        records.append({
            "name": part.name, "kind": kind, "stratified": i == 1,
            "source": source, "source_sha256": digest,
            "biom": os.path.basename(out), "biom_sha256": sha256(out),
            "samples": len(samples), "features": len(part.features), "nonzero": len(part.vals),
            "units": args.units.get(part.name, default),
            "header": label, "sample_metadata": sorted(meta),
        })
        print(f"{part.name}: {len(samples)} samples, {len(part.features)} features", flush=True)
    return records, set(samples)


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


class Parser(argparse.ArgumentParser):
    def error(self, message):
        # argparse normally repeats invalid argument values, including paths.
        self.exit(2, "Invalid BIOM arguments. See --help for usage.\n")


def parse_args():
    ap = Parser(description=__doc__.split("\n")[0])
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

    try:
        args.units = dict(u.split("=", 1) for u in args.units)
        args.note = [n.split("=", 1) for n in args.note]
        if any(len(note) != 2 for note in args.note):
            raise ValueError
    except ValueError:
        ap.exit(2, "expected KEY=VALUE for --units and --note\n")

    tables = []
    outputs = set()
    for spec in args.tables:
        name, _, rest = spec.partition("=")
        kind, _, path = rest.partition(":")
        if not name or "/" in name or kind not in ("humann", "metaphlan", "tsv") or not path:
            ap.exit(2, "expected NAME=KIND:PATH with kind humann, metaphlan or tsv\n")
        names = {name}
        if kind == "humann" and args.stratified:
            names.add(name + "_stratified")
        if outputs & names:
            ap.exit(2, "duplicate BIOM output name\n")
        outputs.update(names)
        tables.append((name, kind, path))

    args.tables = tables
    return args


def main():
    args = parse_args()
    os.makedirs(args.out_dir, exist_ok=True)
    summary = {"generated_by": "form-nextflow-pipeline bin/form_bioms.py", "biom_format": biom.__version__,
               "tables": [], "same_samples_in_every_table": True}
    ref = None
    for number, spec in enumerate(args.tables, 1):
        try:
            records, samples = convert(*spec, args)
        except SystemExit as error:
            raise SystemExit(f"table {number}: {error}") from None
        except FloatingPointError:
            raise SystemExit(f"table {number}: column total overflow") from None
        summary["tables"].extend(records)
        if ref is None:
            ref = samples
        elif samples != ref:
            summary["same_samples_in_every_table"] = False
    summary["samples"] = len(ref)
    with open(args.summary, "w") as fh:
        json.dump(summary, fh, indent=2)
        fh.write("\n")
    if args.readme:
        readme(args.readme, summary, args.note)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except OSError as error:
        sys.exit(f"BIOM input/output failure (errno {error.errno})")
    except Exception as error:
        # Library exceptions can include controlled field values and file names.
        sys.exit(f"BIOM conversion failed ({type(error).__name__})")
