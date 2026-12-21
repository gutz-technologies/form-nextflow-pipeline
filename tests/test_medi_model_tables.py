#!/usr/bin/env python3
"""Regression tests for MEDI's modeling tables (bin/medi_model_tables.py).

    python3 -m unittest tests/test_medi_model_tables.py

Needs pandas, numpy and biom-format. The fixtures in tests/medi_model are
synthetic: food_abundance.csv and food_content.csv are what MEDI 1.0.1's
quantify.R writes for the made-up tables in tests/medi_model/quantify_input
(synA has food hits, synB has classified reads but no food hits):

    docker run --rm --network none -v "$PWD:/w" -w /w --entrypoint quantify.R \\
        colinbrislawn/medi:1.0.1 food_matches.csv food_contents.csv S_counts.csv G_counts.csv
"""

import math
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

import numpy as np
import pandas as pd
from biom import load_table

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BIN = os.path.join(ROOT, 'bin')
FIX = os.path.join(ROOT, 'tests', 'medi_model')
SCRIPT = os.path.join(BIN, 'medi_model_tables.py')
sys.path.insert(0, BIN)

import medi_csv_to_biom as conv  # noqa: E402
import medi_model_tables as model  # noqa: E402

TABLES = ('medi_food_abundance.biom', 'medi_food_reads.biom',
          'medi_food_content_nutrients.biom', 'medi_food_content_compounds.biom')
ABUNDANCE = os.path.join(FIX, 'food_abundance.csv')
CONTENT = os.path.join(FIX, 'food_content.csv')
KNEADDATA = os.path.join(FIX, 'kneaddata_read_count_table.tsv')


class ModelCase(unittest.TestCase):

    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.out = os.path.join(self.tmp, 'out')

    def tearDown(self):
        shutil.rmtree(self.tmp)

    def write(self, name, text):
        path = os.path.join(self.tmp, name)
        with open(path, 'w') as fh:
            fh.write(text)
        return path

    def roster(self, rows):
        return self.write('roster.tsv', ''.join('\t'.join(r) + '\n' for r in rows))

    def run_model(self, *args, ok=True):
        proc = subprocess.run([sys.executable, SCRIPT, *args, '--outdir', self.out],
                              capture_output=True, text=True)
        if ok and proc.returncode != 0:
            self.fail(f"medi_model_tables.py failed:\n{proc.stdout}\n{proc.stderr}")
        if not ok:
            self.assertNotEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        return proc

    def table(self, name):
        return load_table(os.path.join(self.out, name))

    def status(self):
        return pd.read_csv(os.path.join(self.out, 'medi_sample_status.tsv'), sep='\t',
                           dtype={'sample_id': str}, keep_default_na=False, na_values=['NA'])

    def mixed(self, *extra, ok=True):
        roster = self.roster([('synA', 'unaligned_reads'), ('synB', 'unaligned_reads'),
                              ('synC', 'none', 'synthetic: no unaligned FASTA'),
                              ('synD', 'unaligned_reads')])
        completed = self.write('completed.txt', '# finished\nsynA\nsynB\nsynD\n')
        return self.run_model('--roster', roster, '--completed', completed,
                              '--food-abundance', ABUNDANCE, '--food-content', CONTENT, *extra, ok=ok)


class MixedCohort(ModelCase):
    """observed, no_food_hits (with and without MEDI totals) and no_input together."""

    def test_every_sample_in_all_four_tables(self):
        self.mixed()
        for name in TABLES:
            t = self.table(name)
            self.assertEqual(list(t.ids()), ['synA', 'synB', 'synC', 'synD'], name)
            md = {s: t.metadata(s, 'sample') for s in t.ids()}
            self.assertEqual([md[s]['medi_status'] for s in t.ids()],
                             ['observed', 'no_food_hits', 'no_input', 'no_food_hits'], name)
            self.assertEqual([md[s]['medi_input'] for s in t.ids()],
                             ['unaligned_reads', 'unaligned_reads', 'none', 'unaligned_reads'], name)
            for s in ('synB', 'synC', 'synD'):
                self.assertTrue(np.all(t.data(s, dense=True) == 0), f"{name} {s} not zero")

    def test_abundance_unchanged_from_original_converter(self):
        self.mixed()
        df = pd.read_csv(ABUNDANCE, dtype={'sample_id': str})
        original = conv.create_food_abundance_biom(df)
        new = self.table('medi_food_abundance.biom')
        self.assertEqual(list(new.ids('observation')), list(original.ids('observation')))
        np.testing.assert_array_equal(new.data('synA', dense=True), original.data('synA', dense=True))
        np.testing.assert_allclose(new.data('synA', dense=True), [50 / 240, 25 / 240])
        self.assertEqual(new.metadata('101', 'observation')['wikipedia_id'], 'Rice')

    def test_reads_table_uses_same_food_ids(self):
        self.mixed()
        ab = self.table('medi_food_abundance.biom')
        rd = self.table('medi_food_reads.biom')
        self.assertEqual(list(rd.ids('observation')), list(ab.ids('observation')))
        np.testing.assert_array_equal(rd.data('synA', dense=True), [50, 25])
        total = rd.metadata('synA', 'sample')['total_reads']
        np.testing.assert_allclose(rd.data('synA', dense=True) / total, ab.data('synA', dense=True))

    def test_denominators_measured_or_missing(self):
        self.mixed()
        t = self.table('medi_food_content_compounds.biom')
        a, b, c, d = (t.metadata(s, 'sample') for s in ('synA', 'synB', 'synC', 'synD'))
        self.assertEqual([a[k] for k in model.MEDI_TOTALS], [240, 194, 160, 5])
        # No food hits, but quantify.R measured the totals: keep them.
        self.assertEqual([b[k] for k in model.MEDI_TOTALS], [110, 94, 100, 10])
        # Not measured (no input; or no quantify.R row): missing, never zero.
        for md in (c, d):
            self.assertTrue(all(math.isnan(md[k]) for k in model.MEDI_TOTALS))
        st = self.status().set_index('sample_id')
        self.assertTrue(st.loc[['synC', 'synD'], 'total_reads'].isna().all())
        self.assertEqual(st.loc['synB', 'total_reads'], 110)

    def test_units_and_definitions_kept(self):
        self.mixed()
        nut = self.table('medi_food_content_nutrients.biom')
        # synA reports Proteins in mg/100g and g/100g: the mg/100g row is kept.
        self.assertEqual(list(nut.ids('observation')), ['1|mg/100g'])
        md = nut.metadata('1|mg/100g', 'observation')
        self.assertEqual((md['compound_id'], md['unit'], md['name'], md['source_type']),
                         ('1', 'mg/100g', 'Proteins', 'Nutrient'))
        self.assertAlmostEqual(nut.data('synA', dense=True)[0], 13333.3333333333)
        cmp_ = self.table('medi_food_content_compounds.biom')
        self.assertEqual(cmp_.metadata('9001|mg/100g', 'observation')['unit'], 'mg/100g')
        self.assertEqual(cmp_.metadata('9001|mg/100g', 'observation')['CAS'], '000-00-1')
        defs = pd.read_csv(os.path.join(self.out, 'medi_table_definitions.tsv'), sep='\t')
        self.assertTrue({'medi_food_reads.biom', 'medi_status', 'total_reads'} <= set(defs['name']))

    def test_no_input_logged(self):
        proc = self.mixed()
        self.assertIn('1 of 4 sample(s) had no MEDI input', proc.stderr)
        rows = Path(self.out, 'medi_no_input.tsv').read_text().splitlines()
        self.assertEqual(rows, ['sample_id\tnote', 'synC\tsynthetic: no unaligned FASTA'])

    def test_kneaddata_counts(self):
        self.mixed('--kneaddata-counts', KNEADDATA)
        t = self.table('medi_food_reads.biom')
        get = lambda s: [t.metadata(s, 'sample')[k] for k in model.KNEADDATA_FIELDS]
        self.assertEqual(get('synA'), [2000, 1870, 1590])   # pairs + reported orphans
        self.assertEqual(get('synB'), [1000, 900, 760])     # orphans measured as zero
        raw, qc, final = get('synC')                        # no input, still counted
        self.assertEqual((raw, final), (600, 385))
        self.assertTrue(math.isnan(qc))                     # an orphan count is NA
        self.assertEqual(get('synD'), [800, 700, 650])      # single-end
        # KneadData counts never replace MEDI's own totals.
        self.assertTrue(math.isnan(t.metadata('synD', 'sample')['total_reads']))

    def test_without_kneaddata_counts_no_fields(self):
        self.mixed()
        md = self.table('medi_food_reads.biom').metadata('synA', 'sample')
        self.assertFalse(set(model.KNEADDATA_FIELDS) & set(md))


class Failures(ModelCase):

    def test_unfinished_sample_with_input_fails(self):
        roster = self.roster([('synA', 'unaligned_reads'), ('synB', 'unaligned_reads'),
                              ('synX', 'unaligned_reads')])
        completed = self.write('completed.txt', 'synA\nsynB\n')
        proc = self.run_model('--roster', roster, '--completed', completed,
                              '--food-abundance', ABUNDANCE, '--food-content', CONTENT, ok=False)
        self.assertIn('no finished MEDI result', proc.stderr)
        self.assertIn('synX', proc.stderr)
        self.assertFalse(os.path.exists(os.path.join(self.out, 'medi_food_abundance.biom')))

    def test_completion_evidence_required(self):
        roster = self.roster([('synA', 'unaligned_reads')])
        proc = self.run_model('--roster', roster, '--food-abundance', ABUNDANCE, ok=False)
        self.assertIn('--completed or --bracken-dir', proc.stderr)

    def test_sample_outside_roster_fails(self):
        roster = self.roster([('synA', 'unaligned_reads')])
        completed = self.write('completed.txt', 'synA\n')
        proc = self.run_model('--roster', roster, '--completed', completed,
                              '--food-abundance', ABUNDANCE, '--food-content', CONTENT, ok=False)
        self.assertIn('not in the roster', proc.stderr)

    def test_missing_csv_fails(self):
        roster = self.roster([('synA', 'unaligned_reads')])
        completed = self.write('completed.txt', 'synA\n')
        proc = self.run_model('--roster', roster, '--completed', completed,
                              '--food-abundance', os.path.join(self.tmp, 'gone.csv'), ok=False)
        self.assertIn('not found', proc.stderr)

    def test_completed_requires_quantification_pair(self):
        roster = self.roster([('synA', 'unaligned_reads'), ('synB', 'unaligned_reads')])
        completed = self.write('c.txt', 'synA\nsynB\n')
        for args in ([], ['--food-content', CONTENT], ['--food-abundance', ABUNDANCE]):
            with self.subTest(args=args):
                proc = self.run_model('--roster', roster, '--completed', completed, *args, ok=False)
                self.assertIn('provide both', proc.stderr)

    def test_content_without_food_call_fails(self):
        path = self.write('content.csv', Path(CONTENT).read_text().replace('synA', 'synB'))
        proc = self.mixed('--food-content', path, ok=False)
        self.assertIn('without a matching food call', proc.stderr)
        self.assertFalse(os.path.exists(self.out))

    def test_invalid_food_values_fail_before_writing(self):
        for column, value in [('reads', 'bad'), ('reads', ''), ('reads', '-1'),
                              ('relative_abundance', 'inf'), ('relative_abundance', 'NaN')]:
            with self.subTest(column=column, value=value):
                df = pd.read_csv(ABUNDANCE, dtype=str, keep_default_na=False)
                df.loc[0, column] = value
                path = self.write('invalid.csv', df.to_csv(index=False))
                proc = self.mixed('--food-abundance', path, ok=False)
                self.assertIn(f'invalid {column}', proc.stderr)
                self.assertFalse(os.path.exists(self.out))

    def test_bad_medi_input_fails(self):
        roster = self.roster([('synA', 'kneaddata')])
        proc = self.run_model('--roster', roster, '--completed', self.write('c.txt', ''), ok=False)
        self.assertIn('expected one of', proc.stderr)

    def test_ambiguous_kneaddata_match_fails(self):
        counts = self.write('k.tsv', 'Sample\traw single\ttrimmed single\tfinal single\n'
                                     'synA\t1\t1\t1\nsynA_kneaddata\t2\t2\t2\n')
        proc = self.mixed('--kneaddata-counts', counts, ok=False)
        self.assertIn('unique match', proc.stderr)


class EdgeCohorts(ModelCase):

    def test_single_sample_without_features(self):
        roster = self.roster([('synA', 'none')])
        self.run_model('--roster', roster)
        for name in TABLES:
            table = self.table(name)
            self.assertEqual(table.shape, (0, 1), name)
            self.assertEqual(list(table.ids()), ['synA'])
            self.assertEqual(table.metadata('synA')['medi_status'], 'no_input')

    def test_all_no_input(self):
        """Nothing to classify: quantify.R never runs (Nextflow passes NO_FILE)."""
        no_file = self.write('NO_FILE', 'placeholder')
        roster = self.roster([('synA', 'none'), ('synB', 'none')])
        self.run_model('--roster', roster, '--completed', self.write('c.txt', '# none\n'),
                       '--food-abundance', no_file, '--food-content', no_file)
        for name in TABLES:
            t = self.table(name)
            self.assertEqual(t.shape, (0, 2), name)
            self.assertEqual({t.metadata(s, 'sample')['medi_status'] for s in t.ids()}, {'no_input'})

    def test_all_no_hits(self):
        ab = pd.read_csv(ABUNDANCE, dtype={'sample_id': str})
        ab = ab[ab['sample_id'] == 'synB']
        ab_path = os.path.join(self.tmp, 'food_abundance.csv')
        ab.to_csv(ab_path, index=False)
        ct_path = self.write('food_content.csv', Path(CONTENT).read_text().splitlines()[0] + '\nsynB' + ',' * 14 + '\n')
        roster = self.roster([('synB', 'unaligned_reads'), ('synD', 'unaligned_reads')])
        self.run_model('--roster', roster, '--completed', self.write('c.txt', 'synB\nsynD\n'),
                       '--food-abundance', ab_path, '--food-content', ct_path)
        for name in TABLES:
            t = self.table(name)
            self.assertEqual(t.shape, (0, 2), name)
            self.assertEqual(t.metadata('synB', 'sample')['total_reads'], 110)
            self.assertEqual(t.metadata('synD', 'sample')['medi_status'], 'no_food_hits')

    def test_empty_csv_files(self):
        roster = self.roster([('synA', 'unaligned_reads')])
        empty = self.write('empty.csv', '')
        self.run_model('--roster', roster, '--completed', self.write('c.txt', 'synA\n'),
                       '--food-abundance', empty, '--food-content', empty)
        self.assertEqual(self.status()['medi_status'].tolist(), ['no_food_hits'])

    def test_no_input_sample_with_substituted_output_is_excluded(self):
        """Output for a no-input sample came from other reads; drop it, zero-fill, warn."""
        ab = pd.read_csv(ABUNDANCE, dtype={'sample_id': str})
        sub = ab[ab['sample_id'] == 'synA'].assign(sample_id='synE')
        ab_path = os.path.join(self.tmp, 'food_abundance.csv')
        pd.concat([ab, sub]).to_csv(ab_path, index=False)
        ct = pd.read_csv(CONTENT, dtype={'sample_id': str})
        ct_path = os.path.join(self.tmp, 'food_content.csv')
        pd.concat([ct, ct[ct['sample_id'] == 'synA'].assign(sample_id='synE')]).to_csv(ct_path, index=False)
        roster = self.roster([('synA', 'unaligned_reads'), ('synB', 'unaligned_reads'), ('synE', 'none')])
        proc = self.run_model('--roster', roster, '--completed', self.write('c.txt', 'synA\nsynB\nsynE\n'),
                              '--food-abundance', ab_path, '--food-content', ct_path)
        self.assertIn('excluding MEDI output for 1 no-input sample', proc.stderr)
        for name in TABLES:
            t = self.table(name)
            self.assertTrue(np.all(t.data('synE', dense=True) == 0), name)
            self.assertEqual(t.metadata('synE', 'sample')['medi_status'], 'no_input')
            self.assertTrue(math.isnan(t.metadata('synE', 'sample')['total_reads']))

    def test_older_csv_without_bacteria_and_human(self):
        ab = pd.read_csv(ABUNDANCE, dtype={'sample_id': str}).drop(columns=['bacteria_reads', 'human_reads'])
        ab_path = os.path.join(self.tmp, 'food_abundance.csv')
        ab.to_csv(ab_path, index=False)
        roster = self.roster([('synA', 'unaligned_reads'), ('synB', 'unaligned_reads')])
        self.run_model('--roster', roster, '--completed', self.write('c.txt', 'synA\nsynB\n'),
                       '--food-abundance', ab_path, '--food-content', CONTENT)
        md = self.table('medi_food_abundance.biom').metadata('synA', 'sample')
        self.assertEqual(md['total_reads'], 240)
        self.assertTrue(math.isnan(md['bacteria_reads']) and math.isnan(md['human_reads']))

    def test_numeric_looking_sample_ids_stay_text(self):
        ab = pd.read_csv(ABUNDANCE, dtype={'sample_id': str})
        ab['sample_id'] = ab['sample_id'].map({'synA': '007', 'synB': '008'})
        ab_path = os.path.join(self.tmp, 'food_abundance.csv')
        ab.to_csv(ab_path, index=False)
        roster = self.roster([('007', 'unaligned_reads'), ('008', 'unaligned_reads')])
        self.run_model('--roster', roster, '--completed', self.write('c.txt', '007\n008\n'),
                       '--food-abundance', ab_path, '--food-content',
                       self.write('content.csv', Path(CONTENT).read_text()
                                  .replace('synA', '007').replace('synB', '008')))
        self.assertEqual(list(self.table('medi_food_reads.biom').ids()), ['007', '008'])


class LocalEntrypoint(ModelCase):
    """Re-read a published medi/ directory, as for existing MARBLES outputs."""

    def medi_dir(self, samples, partial=()):
        d = os.path.join(self.tmp, 'medi')
        for level in 'DGS':
            os.makedirs(os.path.join(d, 'bracken', level))
            for s in samples:
                if s in partial and level == 'D':
                    continue
                open(os.path.join(d, 'bracken', level, f'{level}_{s}.b2'), 'w').close()
        shutil.copy(ABUNDANCE, d)
        shutil.copy(CONTENT, d)
        return d

    def test_medi_dir_with_input_list(self):
        d = self.medi_dir(['synA', 'synB'])
        roster = self.write('roster.txt', 'sample_id\nsynA\nsynB\nsynC\n')
        inputs = self.write('inputs.txt', 'synA\nsynB\n')
        self.run_model('--roster', roster, '--input-samples', inputs, '--medi-dir', d,
                       '--kneaddata-counts', KNEADDATA)
        st = self.status()
        self.assertEqual(st['medi_status'].tolist(), ['observed', 'no_food_hits', 'no_input'])
        self.assertEqual(st['kneaddata_raw_reads'].tolist(), [2000, 1000, 600])

    def test_partial_bracken_output_is_not_finished(self):
        ab = pd.read_csv(ABUNDANCE, dtype={'sample_id': str})
        d = self.medi_dir(['synA', 'synD'], partial=('synD',))
        ab[ab['sample_id'] == 'synA'].to_csv(os.path.join(d, 'food_abundance.csv'), index=False)
        ct = pd.read_csv(CONTENT, dtype={'sample_id': str})
        ct[ct['sample_id'] == 'synA'].to_csv(os.path.join(d, 'food_content.csv'), index=False)
        roster = self.roster([('synA', 'unaligned_reads'), ('synD', 'unaligned_reads')])
        proc = self.run_model('--roster', roster, '--medi-dir', d, ok=False)
        self.assertIn('only some of D/G/S', proc.stderr)
        self.assertIn('no finished MEDI result', proc.stderr)

    def test_bare_roster_needs_inputs(self):
        d = self.medi_dir(['synA'])
        roster = self.write('roster.txt', 'synA\n')
        proc = self.run_model('--roster', roster, '--medi-dir', d, ok=False)
        self.assertIn('--input-samples', proc.stderr)


class OriginalConverter(ModelCase):

    def test_cli_still_writes_three_tables(self):
        os.makedirs(self.out)
        for kind, out in (('abundance', 'a.biom'), ('content', 'c.biom')):
            proc = subprocess.run([sys.executable, os.path.join(BIN, 'medi_csv_to_biom.py'),
                                   ABUNDANCE if kind == 'abundance' else CONTENT,
                                   os.path.join(self.out, out), '--type', kind],
                                  capture_output=True, text=True)
            self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        t = load_table(os.path.join(self.out, 'a.biom'))
        self.assertEqual(list(t.ids()), ['synA'])
        self.assertEqual(t.metadata('synA', 'sample')['total_reads'], 240)
        for f in ('c_nutrients.biom', 'c_compounds.biom'):
            self.assertTrue(os.path.exists(os.path.join(self.out, f)))


if __name__ == '__main__':
    unittest.main()
