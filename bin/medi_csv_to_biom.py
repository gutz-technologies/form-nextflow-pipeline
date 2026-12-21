#!/usr/bin/env python3
"""
Convert MEDI CSV output files to BIOM format.
Supports both food_abundance.csv and food_content.csv formats.
"""

import argparse
from urllib.parse import quote
import pandas as pd
import numpy as np
from biom import Table
from biom.util import biom_open
import sys
import os


class NoData(ValueError):
    """The table has no rows to convert; written as an empty BIOM table."""


def filter_duplicates(df):
    """Filter out duplicate rows based on columns [2:], keeping the most complete row."""
    if len(df) == 0:
        return df

    # Check if we have enough columns to group by
    if len(df.columns) <= 2:
        return df  # Can't filter duplicates without enough columns

    # Group by all columns except the first two (food_id, wikipedia_id)
    grouped = df.groupby(list(df.columns[2:]), dropna=False)

    filtered_rows = []
    for name, group in grouped:
        if len(group) > 1:
            # Multiple rows with same data in columns [2:]
            # Keep the row with the most non-null values in the first two columns
            best_idx = group[['food_id', 'wikipedia_id']].notna().sum(axis=1).idxmax()
            filtered_rows.append(group.loc[best_idx])
        else:
            # Single row, keep it
            filtered_rows.append(group.iloc[0])

    if len(filtered_rows) == 0:
        return df  # Return original if filtering failed

    # Create DataFrame from series list
    result_df = pd.DataFrame(filtered_rows)
    return result_df.reset_index(drop=True)


def filter_compound_duplicates(df):
    """Filter compound duplicates, preferentially keeping mg/100g units."""
    # Stable selection without a Python loop over every sample/compound.
    # Keep the original order among equally preferred records.
    df = df.dropna(subset=['sample_id', 'compound_id']).copy()
    df['unit'] = df['unit'].map(content_unit)
    preferred = df['unit'].eq('mg/100g')
    return pd.concat([df[preferred], df[~preferred]]).drop_duplicates(
        ['sample_id', 'compound_id'], keep='first').reset_index(drop=True)


def create_food_abundance_biom(df, value_column='relative_abundance',
                               table_id='MEDI Food Abundance'):
    """Convert food_abundance.csv DataFrame to BIOM format.

    value_column picks the per-food value: MEDI's relative_abundance (the
    default, medi_food_abundance.biom) or its Bracken-estimated `reads`
    (medi_food_reads.biom). Row filtering and food IDs are the same for both,
    so the two tables share observations and cells.
    """
    if value_column not in df.columns:
        raise ValueError(f"food_abundance.csv has no '{value_column}' column")
    # Filter duplicates first
    print(f"Original rows: {len(df)}")
    df = filter_duplicates(df)
    print(f"After duplicate filtering: {len(df)}")

    # Filter out rows with missing, NaN, or empty critical data
    # Remove rows where food_id or sample_id are NaN, empty string, or whitespace-only
    valid_mask = (
        df['food_id'].notna() &
        df['sample_id'].notna() &
        (df['food_id'].astype(str).str.strip() != '') &
        (df['sample_id'].astype(str).str.strip() != '')
    )
    df = df[valid_mask]
    print(f"After cleaning invalid rows: {len(df)}")

    if len(df) == 0:
        raise NoData("No valid food abundance data found after filtering")

    # Get unique sample and observation IDs
    sample_ids = sorted(df['sample_id'].unique())
    # Convert food_id to int, handling numpy strings, floats, and scientific notation
    food_ids = []
    for fid in df['food_id'].unique():
        if pd.isna(fid):
            continue
        try:
            # Convert to float first (handles scientific notation), then to int
            food_id_int = int(float(fid))
            food_ids.append(str(food_id_int))
        except (ValueError, TypeError):
            print(f"Warning: Could not convert food_id '{fid}' to integer, skipping")
            continue
    observation_ids = sorted(food_ids)

    # Create data matrix initialized with zeros
    data_matrix = np.zeros((len(observation_ids), len(sample_ids)))

    # Fill in the data matrix
    sample_id_to_idx = {sid: i for i, sid in enumerate(sample_ids)}
    obs_id_to_idx = {str(oid): i for i, oid in enumerate(observation_ids)}

    for _, row in df.iterrows():
        try:
            # Convert food_id consistently
            food_id_int = int(float(row['food_id']))
            food_id_str = str(food_id_int)
            obs_idx = obs_id_to_idx[food_id_str]
            sample_idx = sample_id_to_idx[row['sample_id']]
            data_matrix[obs_idx, sample_idx] = row[value_column]
        except (ValueError, TypeError, KeyError) as e:
            print(f"Warning: Skipping row with invalid food_id '{row['food_id']}': {e}")
            continue

    # Create sample metadata (total_reads, total_raw_reads) as list
    sample_metadata = []
    for sample_id in sample_ids:
        sample_data = df[df['sample_id'] == sample_id].iloc[0]
        sample_metadata.append({
            'total_reads': int(sample_data['total_reads']),
            'total_raw_reads': int(sample_data['total_raw_reads'])
        })

    # Create observation metadata using direct taxonomy columns as list
    observation_metadata = []
    for obs_id_str in observation_ids:
        # Find matching food data by converting food_id to int consistently
        food_id = int(obs_id_str)
        matching_rows = df[df['food_id'].apply(lambda x: int(float(x)) if pd.notna(x) else None) == food_id]
        if len(matching_rows) == 0:
            print(f"Warning: No data found for food_id {food_id}")
            # Create default metadata
            observation_metadata.append({
                'taxonomy': ['', '', '', '', '', '', ''],
                'wikipedia_id': '',
                'food_group': '',
                'food_subgroup': '',
                'ncbi_taxonomy_id': ''
            })
            continue

        food_data = matching_rows.iloc[0]

        # Build taxonomy list from kingdom through species columns
        taxonomy_levels = ['kingdom', 'phylum', 'class', 'order', 'family', 'genus', 'species']
        taxonomy = []
        for level in taxonomy_levels:
            if level in food_data and pd.notna(food_data[level]) and str(food_data[level]).strip():
                taxonomy.append(str(food_data[level]).strip())
            else:
                taxonomy.append('')

        observation_metadata.append({
            'taxonomy': taxonomy,
            'wikipedia_id': str(food_data['wikipedia_id']) if pd.notna(food_data['wikipedia_id']) else '',
            'food_group': str(food_data['food_group']) if pd.notna(food_data['food_group']) else '',
            'food_subgroup': str(food_data['food_subgroup']) if pd.notna(food_data['food_subgroup']) else '',
            'ncbi_taxonomy_id': str(food_data['ncbi_taxonomy_id']) if pd.notna(food_data['ncbi_taxonomy_id']) else ''
        })

    # Create BIOM table
    biom_table = Table(
        data=data_matrix,
        observation_ids=observation_ids,
        sample_ids=sample_ids,
        observation_metadata=observation_metadata,
        sample_metadata=sample_metadata,
        table_id=table_id,
        type='OTU table'
    )

    return biom_table


def content_unit(unit):
    """The unit string used in observation IDs and metadata: verbatim, trimmed.
    Units are never converted or normalised beyond whitespace; a missing unit
    is ''."""
    return str(unit).strip() if pd.notna(unit) else ''


def content_observation_id(compound_id, unit):
    """Observation ID for a food content row: `<compound_id>|<unit>`.

    The ID depends only on the row itself, never on which other units a run
    happened to see, so tables built independently (one provider, delivery or
    batch at a time) give the same ID to the same quantity and different IDs to
    different units. Merging such tables therefore never mixes units within an
    observation. Raises ValueError/TypeError for a non-integer compound_id."""
    # biom-format decodes HDF5 IDs as ASCII. Escape '%' and '|' too so
    # e.g. a literal "%CE%B1" remains distinct from the Greek letter alpha.
    numeric = float(compound_id)
    if not numeric.is_integer():
        raise ValueError("expected an integer compound ID")
    return f"{int(numeric)}|{quote(content_unit(unit))}"


def create_content_biom(df, source_type, table_id, label, row_metadata):
    """Build the nutrient or compound BIOM table from food_content.csv rows.

    Within a sample, one row is kept per compound (mg/100g preferred, else the
    first row; see filter_compound_duplicates). Each observation is one
    (compound_id, unit) pair, so samples whose kept rows differ in unit land in
    different observations and no observation mixes units. Values are MEDI's
    `abundance`, unconverted."""
    content_df = df[df['source_type'] == source_type].copy()
    print(f"Processing {len(content_df)} {label} rows")

    if len(content_df) > 0:
        content_df = filter_compound_duplicates(content_df)
        print(f"After {label} duplicate filtering: {len(content_df)}")

    # Filter out rows with missing, NaN, or empty critical data
    valid_mask = (
        content_df['compound_id'].notna() &
        content_df['sample_id'].notna() &
        (content_df['compound_id'].astype(str).str.strip() != '') &
        (content_df['sample_id'].astype(str).str.strip() != '')
    )
    content_df = content_df[valid_mask]
    print(f"After cleaning invalid {label} rows: {len(content_df)}")

    if len(content_df) == 0:
        raise NoData(f"No valid {label} data found after filtering")

    sample_ids = sorted(content_df['sample_id'].unique())

    # One observation per (compound_id, unit); metadata from its first row
    keys = []
    first_row = {}
    for _, row in content_df.iterrows():
        try:
            key = content_observation_id(row['compound_id'], row['unit'])
        except (ValueError, TypeError):
            print(f"Warning: Could not convert compound_id '{row['compound_id']}' to integer, skipping")
            keys.append(None)
            continue
        keys.append(key)
        first_row.setdefault(key, row)
    content_df = content_df.assign(_obs_id=keys)
    content_df = content_df[content_df['_obs_id'].notna()]
    if len(content_df) == 0:
        raise NoData(f"No valid {label} data found after filtering")

    # Ordered by compound ID (as before), then unit
    observation_ids = sorted(first_row, key=lambda k: tuple(k.split('|', 1)))

    data_matrix = np.zeros((len(observation_ids), len(sample_ids)))
    sample_id_to_idx = {sid: i for i, sid in enumerate(sample_ids)}
    obs_id_to_idx = {oid: i for i, oid in enumerate(observation_ids)}
    for _, row in content_df.iterrows():
        data_matrix[obs_id_to_idx[row['_obs_id']], sample_id_to_idx[row['sample_id']]] = row['abundance']

    # No sample-specific metadata in food_content.csv
    sample_metadata = [{} for _ in sample_ids]
    observation_metadata = []
    for obs_id in observation_ids:
        compound_id = obs_id.split('|', 1)[0]
        unit = first_row[obs_id]['unit']
        md = {'compound_id': compound_id, 'unit': unit}
        md.update(row_metadata(first_row[obs_id]))
        observation_metadata.append(md)

    return Table(
        data=data_matrix,
        observation_ids=observation_ids,
        sample_ids=sample_ids,
        observation_metadata=observation_metadata,
        sample_metadata=sample_metadata,
        table_id=table_id,
        type='OTU table'
    )


def _text(row, column):
    return str(row[column]) if column in row and pd.notna(row[column]) else ''


def create_nutrient_biom(df):
    """Convert nutrient rows from food_content.csv DataFrame to BIOM format."""
    return create_content_biom(
        df, 'Nutrient', 'MEDI Food Content - Nutrients', 'nutrient',
        lambda row: {'name': _text(row, 'name')})


def create_compound_biom(df):
    """Convert compound rows from food_content.csv DataFrame to BIOM format."""
    if len(df[df['source_type'] == 'Compound']) == 0:
        raise NoData("No compound data found in input")

    def metadata(row):
        # Taxonomy from kingdom, superclass, class, subclass, name
        taxonomy = []
        for level in ['kingdom', 'superclass', 'class', 'subclass', 'name']:
            if level in row and pd.notna(row[level]) and str(row[level]).strip():
                taxonomy.append(str(row[level]).strip())
            else:
                taxonomy.append('')
        return {
            'taxonomy': taxonomy,
            'name': _text(row, 'name'),
            'monomer_mass': _text(row, 'monomer_mass'),
            'CAS': _text(row, 'CAS'),
        }

    return create_content_biom(df, 'Compound', 'MEDI Food Content - Compounds', 'compound', metadata)


def build(create, df, table_id):
    """Run a create_* function; with no rows to convert, return an empty table
    so the run still publishes all three BIOM files."""
    try:
        if df.empty:
            raise NoData("Input CSV has no rows")
        return create(df)
    except NoData as e:
        print(f"Warning: {e}; writing an empty BIOM table")
        return Table(np.zeros((0, 0)), [], [], table_id=table_id, type='OTU table')


def main():
    parser = argparse.ArgumentParser(description='Convert MEDI CSV files to BIOM format')
    parser.add_argument('input_csv', help='Input CSV file (food_abundance.csv or food_content.csv)')
    parser.add_argument('output_biom', help='Output BIOM file path (for food_content, will create _nutrients.biom and _compounds.biom)')
    parser.add_argument('--type', choices=['abundance', 'content'], required=True,
                       help='Type of CSV file: abundance for food_abundance.csv, content for food_content.csv')

    args = parser.parse_args()

    # Check if input file exists
    if not os.path.exists(args.input_csv):
        print(f"Error: Input file {args.input_csv} not found")
        sys.exit(1)

    try:
        # Read CSV file; a study with no food hits can leave it empty
        print(f"Reading CSV file: {args.input_csv}")
        try:
            df = pd.read_csv(args.input_csv, dtype={'sample_id': str})
        except pd.errors.EmptyDataError:
            df = pd.DataFrame()
        print(f"Loaded {len(df)} rows with columns: {list(df.columns)}")

        # Convert based on type
        if args.type == 'abundance':
            print("Converting food abundance data to BIOM format...")
            biom_table = build(create_food_abundance_biom, df, 'MEDI Food Abundance')

            # Write BIOM file
            print(f"Writing BIOM file: {args.output_biom}")
            with biom_open(args.output_biom, 'w') as f:
                biom_table.to_hdf5(f, "Generated by MEDI CSV to BIOM converter")

            print(f"Successfully created BIOM file with {biom_table.shape[0]} observations and {biom_table.shape[1]} samples")

        elif args.type == 'content':
            print("Converting food content data to BIOM format...")

            # Create nutrient BIOM
            nutrient_biom = build(create_nutrient_biom, df, 'MEDI Food Content - Nutrients')
            nutrient_output = args.output_biom.replace('.biom', '_nutrients.biom')
            print(f"Writing nutrient BIOM file: {nutrient_output}")
            with biom_open(nutrient_output, 'w') as f:
                nutrient_biom.to_hdf5(f, "Generated by MEDI CSV to BIOM converter - Nutrients")
            print(f"Successfully created nutrient BIOM file with {nutrient_biom.shape[0]} observations and {nutrient_biom.shape[1]} samples")

            # Create compound BIOM
            compound_biom = build(create_compound_biom, df, 'MEDI Food Content - Compounds')
            compound_output = args.output_biom.replace('.biom', '_compounds.biom')
            print(f"Writing compound BIOM file: {compound_output}")
            with biom_open(compound_output, 'w') as f:
                compound_biom.to_hdf5(f, "Generated by MEDI CSV to BIOM converter - Compounds")
            print(f"Successfully created compound BIOM file with {compound_biom.shape[0]} observations and {compound_biom.shape[1]} samples")

        else:
            print(f"Error: Unknown type {args.type}")
            sys.exit(1)

    except Exception as e:
        print(f"Error processing file: {e}")
        sys.exit(1)


if __name__ == "__main__":
    main()
