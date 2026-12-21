#!/usr/bin/env python3
"""
Build MEDI's modeling tables: four BIOM files with one column per expected
sample, plus a per-sample status table.

    medi_food_abundance.biom            MEDI relative_abundance per food (unchanged meaning)
    medi_food_reads.biom                Bracken-estimated reads per food (same food IDs)
    medi_food_content_nutrients.biom    nutrient content, one `unit` per observation (ID <compound_id>|<unit>)
    medi_food_content_compounds.biom    compound content, one `unit` per observation (ID <compound_id>|<unit>)
    medi_sample_status.tsv              status, input and denominators per sample
    medi_no_input.tsv                   the samples MEDI had no reads for
    medi_table_definitions.tsv          what each table and metadata field means

Every sample in the roster gets a column in all four BIOM files. Its
`medi_status` says why:

    observed       MEDI ran and called at least one food
    no_food_hits   MEDI ran (Bracken finished) and called no food: a zero column
    no_input       there were no reads to classify (`medi_input` none): a zero column

A sample that had input but whose MEDI tasks did not finish is an error, not
a zero column. Denominators MEDI did not measure stay missing (NaN in BIOM,
NA in TSV); they are never filled with zero.

The Nextflow MEDI subworkflow runs this after quantify.R. It is also the
local entrypoint for re-reading a MEDI output directory an earlier run
published, without re-running any profiling:

    medi_model_tables.py --roster roster.tsv --medi-dir <outdir>/medi \\
        [--kneaddata-counts kneaddata_read_count_table.tsv] --outdir model/
"""

import argparse
import csv
import math
import os
import re
import sys

import numpy as np
import pandas as pd
from biom import Table
from biom.util import biom_open
from scipy.sparse import csr_matrix

import medi_csv_to_biom as conv

STATUSES = ('observed', 'no_food_hits', 'no_input')
INPUTS = ('unaligned_reads', 'cleaned_reads', 'none')
MEDI_TOTALS = ('total_reads', 'total_raw_reads', 'bacteria_reads', 'human_reads')
KNEADDATA_FIELDS = ('kneaddata_raw_reads', 'kneaddata_qc_reads', 'kneaddata_final_reads')

DEFINITIONS = [
    ('medi_food_abundance.biom', 'table',
     "MEDI's relative_abundance for each food: the Bracken-estimated reads of the food's "
     'matched taxon divided by the sample\'s total_reads. Same values as food_abundance.csv.'),
    ('medi_food_reads.biom', 'table',
     "Bracken-estimated reads (MEDI's `reads`) of each food's matched taxon; same food IDs "
     'and cells as medi_food_abundance.biom. A taxon matched by several foods counts toward each.'),
    ('medi_food_content_nutrients.biom', 'table',
     'Nutrient content of the sample\'s food mixture: sum over matched foods of the food\'s share '
     'of food reads times its standard content, in the observation\'s `unit`. Each sample keeps '
     'one row per nutrient (mg/100g preferred, else the first). Each observation is one '
     '(compound_id, unit) pair, ID `<compound_id>|<percent-encoded unit>`. Read the unit from metadata. The '
     'values come from the selected Nutrient rows of food_content.csv without conversion.'),
    ('medi_food_content_compounds.biom', 'table',
     'As the nutrient table, for the Compound rows of food_content.csv.'),
    ('compound_id', 'observation metadata',
     'Nutrient and compound tables: MEDI\'s compound_id, without the unit. Observations with the '
     'same compound_id and different `unit` are the same substance in units that must not be summed.'),
    ('medi_status', 'sample metadata',
     'observed: MEDI ran and called at least one food. no_food_hits: MEDI ran on the sample\'s '
     'reads and called no food (zero column). no_input: no reads to classify (zero column).'),
    ('medi_input', 'sample metadata',
     'Reads MEDI classified: unaligned_reads (HUMAnN 4 nucleotide-unaligned reads), '
     'cleaned_reads (KneadData output, --medi_input kneaddata) or none.'),
    ('total_reads', 'sample metadata',
     'MEDI: Bracken-estimated reads summed over species plus genera without a species call. '
     'Missing (NaN) when MEDI did not report it, including every no_input sample.'),
    ('total_raw_reads', 'sample metadata',
     'MEDI: Kraken2-assigned reads over the same taxa as total_reads. Missing when not reported.'),
    ('bacteria_reads', 'sample metadata',
     'MEDI: the part of total_reads in d__Bacteria. Missing when not reported.'),
    ('human_reads', 'sample metadata',
     'MEDI: the part of total_reads in g__Homo. Missing when not reported.'),
    ('kneaddata_raw_reads', 'sample metadata',
     'KneadData input reads (raw pair1 + raw pair2, or raw single). Missing when not reported.'),
    ('kneaddata_qc_reads', 'sample metadata',
     'Reads after trimming (trimmed pairs + reported trimmed orphans, or trimmed single).'),
    ('kneaddata_final_reads', 'sample metadata',
     'Cleaned reads after filtering and host removal (final pairs + reported final orphans, or final single).'),
]


def warn(msg):
    print(f"WARNING: {msg}", file=sys.stderr)


def fail(msg):
    print(f"ERROR: {msg}", file=sys.stderr)
    sys.exit(1)


def read_lines(path):
    with open(path) as fh:
        return [line.rstrip('\n\r') for line in fh
                if line.strip() and not line.lstrip().startswith('#')]


# ── Roster, inputs and completion ─────────────────────────────────────────────

def read_roster(path, input_samples=None, input_type='unaligned_reads'):
    """Return {sample: (medi_input, note)} in file order.

    A line is `sample`, or `sample<TAB>medi_input[<TAB>note]`. A header line
    starting with `sample_id` is skipped. Bare samples take their input from
    input_samples (input_type if listed, none otherwise).
    """
    roster = {}
    for line in read_lines(path):
        cols = line.split('\t')
        if cols[0] == 'sample_id':
            continue
        sample = cols[0].strip()
        if not sample:
            fail(f"{path}: empty sample ID in line: {line!r}")
        if sample in roster:
            fail(f"{path}: duplicate sample {sample}")
        medi_input = cols[1].strip() if len(cols) > 1 and cols[1].strip() else None
        note = cols[2].strip() if len(cols) > 2 else ''
        if medi_input is None:
            if input_samples is None:
                fail(f"{path}: sample {sample} has no medi_input column; "
                     "give one, or pass --input-samples")
            medi_input = input_type if sample in input_samples else 'none'
        elif input_samples is not None and (medi_input != 'none') != (sample in input_samples):
            fail(f"{path}: sample {sample} is {medi_input} in the roster but "
                 f"{'in' if sample in input_samples else 'not in'} --input-samples")
        if medi_input not in INPUTS:
            fail(f"{path}: sample {sample} has medi_input {medi_input!r}; expected one of {', '.join(INPUTS)}")
        roster[sample] = (medi_input, note)
    if not roster:
        fail(f"{path}: roster lists no samples")
    if input_samples is not None:
        extra = sorted(set(input_samples) - set(roster))
        if extra:
            fail(f"--input-samples lists {len(extra)} sample(s) missing from the roster: {', '.join(extra[:10])}")
    return roster


def completed_from_bracken_dir(path):
    """Samples with all three published Bracken files ({D,G,S}/<L>_<sample>.b2).

    count_taxa writes all three (empty when a level has no reads) once Bracken
    has run, so a partial set means the task did not finish.
    """
    found = {}
    for level in 'DGS':
        d = os.path.join(path, level)
        if not os.path.isdir(d):
            continue
        for name in os.listdir(d):
            m = re.fullmatch(rf'{level}_(.+)\.b2', name)
            if m:
                found.setdefault(m.group(1), set()).add(level)
    partial = sorted(s for s, levels in found.items() if levels != set('DGS'))
    if partial:
        warn(f"{len(partial)} sample(s) have only some of D/G/S Bracken files and count as not finished: "
             + ', '.join(partial[:10]))
    return {s for s, levels in found.items() if levels == set('DGS')}


# ── MEDI CSVs ─────────────────────────────────────────────────────────────────

def read_medi_csv(path):
    """quantify.R's CSV, with sample IDs kept as text.

    No path (or Nextflow's NO_FILE placeholder, when quantify.R had no species
    and genus tables to read) or an empty file is an empty table. A path that
    does not exist is an error: a lost CSV must not read as no food hits.
    """
    if not path or os.path.basename(path) == 'NO_FILE':
        return pd.DataFrame()
    if not os.path.exists(path):
        fail(f"{path} not found")
    try:
        return pd.read_csv(path, dtype={'sample_id': str})
    except pd.errors.EmptyDataError:
        return pd.DataFrame()


def has_food(df):
    """Rows with a real food call; quantify.R adds a food_id-NA row per no-hit sample."""
    if df.empty or 'food_id' not in df.columns:
        return pd.Series(False, index=df.index)
    return (df['food_id'].notna() & (df['food_id'].astype(str).str.strip() != '')
            & df['sample_id'].notna())


def medi_totals(df):
    """{sample: {total: float or nan}} from every row, including no-hit rows."""
    out = {}
    if df.empty or 'sample_id' not in df.columns:
        return out
    for sample, rows in df.groupby('sample_id', sort=False):
        vals = {}
        for col in MEDI_TOTALS:
            v = pd.to_numeric(rows[col], errors='coerce').dropna() if col in rows.columns else pd.Series(dtype=float)
            if v.nunique() > 1:
                fail(f"food_abundance.csv: sample {sample} has several {col} values: {sorted(v.unique())[:5]}")
            vals[col] = float(v.iloc[0]) if len(v) else math.nan
        out[str(sample)] = vals
    return out


# ── KneadData read counts ─────────────────────────────────────────────────────

def _count(row, col):
    """A count, or None for missing/NA/blank."""
    v = row.get(col)
    if v is None:
        return None
    v = v.strip()
    if v == '' or v.upper() in ('NA', 'NAN', 'NONE'):
        return None
    try:
        f = float(v)
    except ValueError:
        fail(f"KneadData counts: column {col!r} has non-numeric value {v!r}")
    if f < 0 or f != int(f):
        fail(f"KneadData counts: column {col!r} has invalid count {v!r}")
    return int(f)


def _stage(row, header, stage):
    """Reads at one stage: pair1 + pair2 + any reported orphans, or single.

    None when the stage is not reported, a mate count is missing, or a
    reported value is NA.
    """
    p1, p2, single = f'{stage} pair1', f'{stage} pair2', f'{stage} single'
    paired = (p1 in header or p2 in header) and any(_count(row, c) is not None for c in (p1, p2))
    if paired:
        cols = [p1, p2]
        if stage != 'raw':
            cols += [c for c in (f'{stage} orphan1', f'{stage} orphan2') if c in header]
        counts = [_count(row, c) for c in cols]
        return None if any(c is None for c in counts) else sum(counts)
    if single in header:
        return _count(row, single)
    return None


def read_kneaddata_counts(path, samples):
    """{sample: {kneaddata_*: float or nan}} for each roster sample.

    The table's Sample is the KneadData log name before its first dot, usually
    `<sample>_kneaddata`. A roster sample matches `<sample>` or
    `<sample>_kneaddata`; two matching rows stop the run. No match is missing.
    """
    with open(path, newline='') as fh:
        rows = list(csv.reader(fh, delimiter='\t'))
    rows = [r for r in rows if r and any(c.strip() for c in r)]
    if not rows:
        fail(f"{path}: empty KneadData read-count table")
    header = [h.strip() for h in rows[0]]
    if not header or header[0] != 'Sample':
        fail(f"{path}: first column must be 'Sample' (got {header[:1]})")
    used = [h for h in header if re.fullmatch(r'(raw|trimmed|final) (pair[12]|orphan[12]|single)', h)]
    dups = sorted({h for h in used if header.count(h) > 1})
    if dups:
        fail(f"{path}: duplicate columns {dups}")
    by_key = {}
    for r in rows[1:]:
        rec = dict(zip(header, r + [''] * (len(header) - len(r))))
        key = rec['Sample'].strip()
        by_key.setdefault(key, []).append(rec)
    hset = set(header)
    out = {}
    unmatched = []
    matched_keys = set()
    for s in samples:
        matches = []
        for key in (s, f'{s}_kneaddata'):
            matches += by_key.get(key, [])
        if len(matches) > 1:
            fail(f"{path}: sample {s} matches {len(matches)} rows; need a unique match")
        if not matches:
            unmatched.append(s)
            out[s] = {f: math.nan for f in KNEADDATA_FIELDS}
            continue
        rec = matches[0]
        key = rec['Sample'].strip()
        if key in matched_keys:
            fail(f"{path}: one KneadData row matches several roster entries")
        matched_keys.add(key)
        vals = [_stage(rec, hset, st) for st in ('raw', 'trimmed', 'final')]
        out[s] = {f: (math.nan if v is None else float(v)) for f, v in zip(KNEADDATA_FIELDS, vals)}
    if unmatched:
        warn(f"KneadData counts: no row for {len(unmatched)} of {len(samples)} sample(s); counts left missing")
    return out


# ── Tables ────────────────────────────────────────────────────────────────────

def widen(table, samples, sample_md, table_id, extra_obs_md=None):
    """Re-make `table` with one column per roster sample (zeros where absent)."""
    obs = list(table.ids(axis='observation'))
    idx = {s: i for i, s in enumerate(samples)}
    data = np.zeros((len(obs), len(samples)))
    for s in table.ids(axis='sample'):
        if s not in idx:
            fail(f"{table_id}: sample {s} is not in the roster")
        data[:, idx[s]] = table.data(s, axis='sample', dense=True)
    obs_md = None
    if obs:
        src = table.metadata(axis='observation')
        obs_md = [dict(m) if m else {} for m in src] if src is not None else [{} for _ in obs]
        if extra_obs_md:
            for m in obs_md:
                m.update(extra_obs_md)
    # biom-format collapses a dense (0, 1) array to (0, 0). A sparse
    # matrix preserves the single sample even when there are no features.
    return Table(csr_matrix(data), obs, list(samples),
                 observation_metadata=obs_md,
                 sample_metadata=[sample_md[s] for s in samples],
                 table_id=table_id, type='OTU table')


def write_biom(table, path, note):
    with biom_open(path, 'w') as fh:
        table.to_hdf5(fh, f"FORM medi_model_tables.py - {note}")
    print(f"Wrote {path}: {table.shape[0]} observations x {table.shape[1]} samples")


def fmt(v):
    if isinstance(v, float):
        if math.isnan(v):
            return 'NA'
        return str(int(v)) if v == int(v) else repr(v)
    return str(v)


def build(args):
    input_samples = set(read_lines(args.input_samples)) if args.input_samples else None
    roster = read_roster(args.roster, input_samples, args.input_type)
    samples = sorted(roster)

    completed = set()
    if args.completed:
        completed |= set(read_lines(args.completed))
    if args.bracken_dir:
        completed |= completed_from_bracken_dir(args.bracken_dir)
    if not args.completed and not args.bracken_dir and any(kind != 'none' for kind, _ in roster.values()):
        fail("give --completed or --bracken-dir (or --medi-dir) so a failed MEDI task is not read as no food hits")

    abundance = read_medi_csv(args.food_abundance)
    content = read_medi_csv(args.food_content)
    # Nextflow stages two NO_FILE placeholders when there are no ranks to
    # quantify. Bracken completion alone cannot establish a negative result.
    paths = (args.food_abundance, args.food_content)
    if (any(paths) or any(kind != 'none' for kind, _ in roster.values())) and not all(paths):
        fail("provide both --food-abundance and --food-content for samples with input")
    if sum(os.path.basename(path or '') == 'NO_FILE' for path in paths) == 1:
        fail("expected two quantification CSVs or two NO_FILE placeholders")
    for name, df in (('food_abundance.csv', abundance), ('food_content.csv', content)):
        if not df.empty and 'sample_id' not in df.columns:
            fail(f"{name} has no sample_id column")

    # Every sample MEDI reported must be expected.
    reported = set()
    for df in (abundance, content):
        if not df.empty:
            reported |= set(df['sample_id'].dropna().astype(str))
    unexpected = sorted((reported | completed) - set(roster))
    if unexpected:
        fail(f"MEDI output has {len(unexpected)} sample(s) not in the roster: {', '.join(unexpected[:10])}")

    # MEDI output for a no-input sample came from other reads (for example
    # cleaned reads substituted for missing unaligned reads). Drop it.
    no_input = [s for s in samples if roster[s][0] == 'none']
    dropped = sorted(set(no_input) & (reported | completed))
    if dropped:
        warn(f"excluding MEDI output for {len(dropped)} no-input sample(s): {', '.join(dropped[:20])}")
        drop = set(dropped)
        if not abundance.empty:
            abundance = abundance[~abundance['sample_id'].isin(drop)]
        if not content.empty:
            content = content[~content['sample_id'].isin(drop)]

    calls = abundance.loc[has_food(abundance)]
    observed = set()
    if not calls.empty:
        observed = set(calls['sample_id'])
        # The legacy converter skips bad cells. Validate before writing either
        # food matrix so malformed values cannot silently turn into zeros.
        for column in ('reads', 'relative_abundance'):
            if column not in calls:
                fail(f"food_abundance.csv is missing {column}")
            values = pd.to_numeric(calls[column], errors='coerce')
            if not (np.isfinite(values) & (values >= 0)).all():
                fail(f"food_abundance.csv: invalid {column} for a food call")
    if not content.empty:
        # quantify.R includes blank placeholders for samples without hits.
        called = content.loc[content['compound_id'].notna(), 'sample_id']
        if not called.isin(observed).all():
            fail("food_content.csv has content without a matching food call in food_abundance.csv")
    totals = medi_totals(abundance)

    status = {}
    unfinished = []
    for s in samples:
        medi_input = roster[s][0]
        if medi_input == 'none':
            status[s] = 'no_input'
        elif s in observed:
            status[s] = 'observed'
        elif s in completed or s in totals:
            status[s] = 'no_food_hits'
        else:
            unfinished.append(s)
    if unfinished:
        fail(f"{len(unfinished)} sample(s) had MEDI input but no finished MEDI result "
             f"(Bracken output or a quantify.R row): {', '.join(unfinished[:20])}. "
             "Re-run them, or mark them medi_input none if they truly had no input.")

    use_counts = args.kneaddata_counts and os.path.basename(args.kneaddata_counts) != 'NO_FILE'
    kneaddata = read_kneaddata_counts(args.kneaddata_counts, samples) if use_counts else None

    sample_md = {}
    nan_totals = {c: math.nan for c in MEDI_TOTALS}
    for s in samples:
        md = {'medi_status': status[s], 'medi_input': roster[s][0]}
        md.update(totals.get(s, nan_totals) if status[s] != 'no_input' else nan_totals)
        if kneaddata is not None:
            md.update(kneaddata[s])
        sample_md[s] = md

    os.makedirs(args.outdir, exist_ok=True)
    def out(name):
        return os.path.join(args.outdir, name)

    # The original converter's logic builds each table from the reported
    # samples; widen() adds the zero columns and the shared sample metadata.
    food_abundance = conv.build(conv.create_food_abundance_biom, abundance.copy(), 'MEDI Food Abundance')
    food_reads = conv.build(
        lambda df: conv.create_food_abundance_biom(df, 'reads', 'MEDI Food Reads'),
        abundance.copy(), 'MEDI Food Reads')
    nutrients = conv.build(conv.create_nutrient_biom, content.copy(), 'MEDI Food Content - Nutrients')
    compounds = conv.build(conv.create_compound_biom, content.copy(), 'MEDI Food Content - Compounds')

    if list(food_abundance.ids(axis='observation')) != list(food_reads.ids(axis='observation')):
        fail("food abundance and food reads tables have different food IDs")

    write_biom(widen(food_abundance, samples, sample_md, 'MEDI Food Abundance'),
               out('medi_food_abundance.biom'), 'food relative abundance')
    write_biom(widen(food_reads, samples, sample_md, 'MEDI Food Reads'),
               out('medi_food_reads.biom'), 'food Bracken-estimated reads')
    write_biom(widen(nutrients, samples, sample_md, 'MEDI Food Content - Nutrients', {'source_type': 'Nutrient'}),
               out('medi_food_content_nutrients.biom'), 'nutrients')
    write_biom(widen(compounds, samples, sample_md, 'MEDI Food Content - Compounds', {'source_type': 'Compound'}),
               out('medi_food_content_compounds.biom'), 'compounds')

    fields = ['sample_id', 'medi_status', 'medi_input', *MEDI_TOTALS]
    if kneaddata is not None:
        fields += list(KNEADDATA_FIELDS)
    with open(out('medi_sample_status.tsv'), 'w') as fh:
        fh.write('\t'.join(fields + ['note']) + '\n')
        for s in samples:
            note = roster[s][1] or ('MEDI output excluded: no input' if s in dropped else '')
            fh.write('\t'.join([s] + [fmt(sample_md[s][f]) for f in fields[1:]] + [note]) + '\n')

    with open(out('medi_no_input.tsv'), 'w') as fh:
        fh.write('sample_id\tnote\n')
        for s in no_input:
            fh.write(f"{s}\t{roster[s][1]}\n")

    with open(out('medi_table_definitions.tsv'), 'w') as fh:
        fh.write('name\tkind\tdefinition\n')
        for row in DEFINITIONS:
            fh.write('\t'.join(row) + '\n')

    counts = {k: sum(1 for s in samples if status[s] == k) for k in STATUSES}
    print(f"MEDI samples: {len(samples)} ({', '.join(f'{k} {v}' for k, v in counts.items())})")
    if no_input:
        warn(f"{len(no_input)} of {len(samples)} sample(s) had no MEDI input (medi_status no_input; "
             f"see medi_no_input.tsv): {', '.join(no_input[:20])}" + (' ...' if len(no_input) > 20 else ''))


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument('--roster', required=True,
                   help='expected samples: `sample<TAB>medi_input[<TAB>note]`, or bare samples with --input-samples')
    p.add_argument('--input-samples', help='samples that had MEDI input, one per line (others are no_input)')
    p.add_argument('--input-type', default='unaligned_reads', choices=[i for i in INPUTS if i != 'none'],
                   help='medi_input for samples in --input-samples (default unaligned_reads)')
    p.add_argument('--medi-dir', help='a published <outdir>/medi directory: sets --bracken-dir, '
                   '--food-abundance and --food-content unless given')
    p.add_argument('--completed', help='samples whose MEDI Bracken step finished, one per line')
    p.add_argument('--bracken-dir', help='published medi/bracken directory ({D,G,S}/<L>_<sample>.b2)')
    p.add_argument('--food-abundance', help="quantify.R's food_abundance.csv")
    p.add_argument('--food-content', help="quantify.R's food_content.csv")
    p.add_argument('--kneaddata-counts', help='kneaddata_read_count_table.tsv (optional)')
    p.add_argument('--outdir', default='.', help='output directory (default .)')
    args = p.parse_args(argv)
    if args.medi_dir:
        if not os.path.isdir(args.medi_dir):
            fail(f"--medi-dir {args.medi_dir} is not a directory")
        args.bracken_dir = args.bracken_dir or os.path.join(args.medi_dir, 'bracken')
        args.food_abundance = args.food_abundance or os.path.join(args.medi_dir, 'food_abundance.csv')
        args.food_content = args.food_content or os.path.join(args.medi_dir, 'food_content.csv')
    build(args)


if __name__ == '__main__':
    main()
