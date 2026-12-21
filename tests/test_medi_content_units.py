#!/usr/bin/env python3
"""Units in MEDI's food content BIOM tables (bin/medi_csv_to_biom.py).

    python3 -m unittest tests/test_medi_content_units.py

Synthetic rows only. Each nutrient/compound observation is one
(compound_id, unit) pair with ID `<compound_id>|<unit>`: no observation mixes
units, values are never converted, and the ID does not depend on which other
units a table happened to see.
"""

import math
import os
import sys
import unittest
import tempfile

import biom
from biom.util import biom_open

import numpy as np
import pandas as pd

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), 'bin'))
import medi_csv_to_biom as conv  # noqa: E402

COLUMNS = ['sample_id', 'compound_id', 'source_type', 'unit', 'abundance', 'name',
           'monomer_mass', 'kingdom', 'superclass', 'class', 'subclass', 'CAS']


def content(rows):
    """rows: (sample, compound_id, source_type, unit, abundance[, name])."""
    full = []
    for r in rows:
        sample, cid, stype, unit, value = r[:5]
        name = r[5] if len(r) > 5 else f'Synthetic {cid}'
        full.append([sample, cid, stype, unit, value, name, 100.0,
                     'Organic compounds', 'Synthetic superclass', 'Synthetic class', '', f'000-{cid}'])
    return pd.DataFrame(full, columns=COLUMNS)


def cells(table):
    """{(observation, sample): value} for non-zero (or NaN) cells."""
    out = {}
    for o in table.ids('observation'):
        for s in table.ids():
            v = table.get_value_by_ids(o, s)
            if v != 0:
                out[(o, s)] = v
    return out


def units_by_observation(table):
    return {o: table.metadata(o, 'observation')['unit'] for o in table.ids('observation')}


class MixedUnitsAcrossSamples(unittest.TestCase):

    def test_compound_units_split_not_mixed(self):
        # synA has mg/100g and mg/kg rows (mg/100g kept); synB only mg/kg.
        df = content([('synA', 9001, 'Compound', 'mg/100g', 1.5),
                      ('synA', 9001, 'Compound', 'mg/kg', 15.0),
                      ('synB', 9001, 'Compound', 'mg/kg', 7.0),
                      ('synB', 9002, 'Compound', 'mg/100g', 0.25)])
        t = conv.create_compound_biom(df)
        self.assertEqual(list(t.ids('observation')), ['9001|mg/100g', '9001|mg/kg', '9002|mg/100g'])
        self.assertEqual(list(t.ids()), ['synA', 'synB'])
        self.assertEqual(cells(t), {('9001|mg/100g', 'synA'): 1.5,
                                    ('9001|mg/kg', 'synB'): 7.0,
                                    ('9002|mg/100g', 'synB'): 0.25})
        md = t.metadata('9001|mg/kg', 'observation')
        self.assertEqual((md['compound_id'], md['unit'], md['CAS']), ('9001', 'mg/kg', '000-9001'))
        self.assertEqual(md['taxonomy'][:2], ['Organic compounds', 'Synthetic superclass'])

    def test_nutrient_units_split_not_mixed(self):
        df = content([('synA', 1, 'Nutrient', 'g/100g', 4.0, 'Proteins'),
                      ('synA', 1, 'Nutrient', 'mg/100g', 4000.0, 'Proteins'),
                      ('synB', 1, 'Nutrient', 'g/100g', 2.0, 'Proteins'),
                      ('synB', 9001, 'Compound', 'mg/100g', 1.0)])
        t = conv.create_nutrient_biom(df)
        self.assertEqual(list(t.ids('observation')), ['1|g/100g', '1|mg/100g'])
        self.assertEqual(cells(t), {('1|mg/100g', 'synA'): 4000.0, ('1|g/100g', 'synB'): 2.0})
        self.assertEqual(units_by_observation(t), {'1|g/100g': 'g/100g', '1|mg/100g': 'mg/100g'})
        self.assertEqual(t.metadata('1|g/100g', 'observation')['name'], 'Proteins')

    def test_without_mg_per_100g_first_row_kept(self):
        df = content([('synA', 9001, 'Compound', 'ug/g', 3.0),
                      ('synA', 9001, 'Compound', 'mg/kg', 3.0)])
        t = conv.create_compound_biom(df)
        self.assertEqual(cells(t), {('9001|ug/g', 'synA'): 3.0})

    def test_every_observation_has_one_unit(self):
        rng = np.random.default_rng(0)
        units = ['mg/100g', 'mg/kg', 'ug/g', 'IU']
        rows = [(f's{s}', int(c), 'Compound', units[int(u)], float(rng.uniform(0, 10)))
                for s in range(6) for c in rng.integers(1, 5, 4) for u in rng.integers(0, 4, 2)]
        df = content(rows)
        t = conv.create_compound_biom(df)
        kept = conv.filter_compound_duplicates(df)
        for (o, s), v in cells(t).items():
            cid, unit = o.split('|', 1)
            row = kept[(kept['sample_id'] == s) & (kept['compound_id'] == int(cid))]
            self.assertEqual(len(row), 1)
            self.assertEqual(row['unit'].iloc[0], unit)
            self.assertEqual(row['abundance'].iloc[0], v)
        self.assertEqual(len(cells(t)), len(kept))


class IndependentProviders(unittest.TestCase):
    """Tables built separately (one provider or delivery each) and merged later."""

    def test_single_but_different_units_get_different_ids(self):
        a = conv.create_compound_biom(content([('provA_1', 9001, 'Compound', 'mg/100g', 2.0)]))
        b = conv.create_compound_biom(content([('provB_1', 9001, 'Compound', 'mg/kg', 20.0)]))
        self.assertEqual(list(a.ids('observation')), ['9001|mg/100g'])
        self.assertEqual(list(b.ids('observation')), ['9001|mg/kg'])
        merged = a.merge(b)
        self.assertEqual(sorted(merged.ids('observation')), ['9001|mg/100g', '9001|mg/kg'])
        self.assertEqual(cells(merged), {('9001|mg/100g', 'provA_1'): 2.0,
                                         ('9001|mg/kg', 'provB_1'): 20.0})
        for o, unit in units_by_observation(merged).items():
            self.assertEqual(o.split('|', 1)[1], unit)

    def test_same_unit_gets_same_id_whatever_else_is_seen(self):
        alone = conv.create_nutrient_biom(content([('p1', 1, 'Nutrient', 'mg/100g', 5.0)]))
        with_other = conv.create_nutrient_biom(content([('p2', 1, 'Nutrient', 'mg/100g', 6.0),
                                                        ('p3', 1, 'Nutrient', 'g/100g', 0.007)]))
        self.assertIn('1|mg/100g', with_other.ids('observation'))
        merged = alone.merge(with_other)
        self.assertEqual(sorted(merged.ids('observation')), ['1|g/100g', '1|mg/100g'])
        self.assertEqual(cells(merged), {('1|mg/100g', 'p1'): 5.0, ('1|mg/100g', 'p2'): 6.0,
                                         ('1|g/100g', 'p3'): 0.007})


class Preserved(unittest.TestCase):

    def test_ids_values_and_missingness(self):
        df = content([('s2', '9001.0', 'Compound', ' mg/100g ', 1.25),
                      ('s1', 9001, 'Compound', 'mg/100g', float('nan')),
                      ('s1', 9003, 'Compound', None, 4.0),
                      ('s3', None, None, None, None)])
        t = conv.create_compound_biom(df)
        # The blank placeholder (s3) has no compound and no column, as before.
        self.assertEqual(list(t.ids()), ['s1', 's2'])
        self.assertEqual(list(t.ids('observation')), ['9001|mg/100g', '9003|'])
        self.assertTrue(math.isnan(t.get_value_by_ids('9001|mg/100g', 's1')))
        self.assertEqual(t.get_value_by_ids('9001|mg/100g', 's2'), 1.25)
        self.assertEqual(t.get_value_by_ids('9003|', 's1'), 4.0)
        self.assertEqual(t.metadata('9003|', 'observation')['unit'], '')

    def test_unicode_and_literal_escape_round_trip(self):
        for kind, builder in [('Nutrient', conv.create_nutrient_biom),
                              ('Compound', conv.create_compound_biom)]:
            with self.subTest(kind=kind), tempfile.TemporaryDirectory() as work:
                table = builder(content([('001', 8, kind, 'α-TE', 2.0),
                                         ('002', 8, kind, '%CE%B1-TE', 7.0),
                                         ('003', 8, kind, 'other|unit', 4.0)]))
                path = os.path.join(work, 'content.biom')
                with biom_open(path, 'w') as handle:
                    table.to_hdf5(handle, 'test')
                saved = biom.load_table(path)
                for key, unit, sample, value in [
                        ('8|%CE%B1-TE', 'α-TE', '001', 2.0),
                        ('8|%25CE%25B1-TE', '%CE%B1-TE', '002', 7.0),
                        ('8|other%7Cunit', 'other|unit', '003', 4.0)]:
                    self.assertEqual(saved.metadata(key, 'observation')['unit'], unit)
                    self.assertEqual(saved.get_value_by_ids(key, sample), value)

    def test_prefer_first_canonical_unit_after_trimming(self):
        t = conv.create_compound_biom(content([('s', 1, 'Compound', 'ppb', 3),
                                              ('s', 1, 'Compound', ' mg/100g ', 4),
                                              ('s', 1, 'Compound', 'mg/100g', 5)]))
        self.assertEqual(cells(t), {('1|mg/100g', 's'): 4.0})

    def test_bad_compound_id_skipped(self):
        df = content([('s1', 'not-a-number', 'Compound', 'mg/100g', 1.0),
                      ('s1', 9001, 'Compound', 'mg/100g', 2.0)])
        t = conv.create_compound_biom(df)
        self.assertEqual(cells(t), {('9001|mg/100g', 's1'): 2.0})

    def test_no_rows_still_no_data(self):
        df = content([('s1', 9001, 'Compound', 'mg/100g', 2.0)])
        with self.assertRaises(conv.NoData):
            conv.create_nutrient_biom(df)
        with self.assertRaises(conv.NoData):
            conv.create_compound_biom(content([('s1', 1, 'Nutrient', 'mg/100g', 2.0)]))


if __name__ == '__main__':
    unittest.main()
