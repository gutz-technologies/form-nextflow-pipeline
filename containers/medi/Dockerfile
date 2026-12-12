# FORM MEDI 1.0.1 image (x86 and arm): MEDI tag 1.0.1 = c1166dc, the same
# version as the AWS baseline image colinbrislawn/medi:1.0.1. Adapted from
# nf-reads-profiler docker/medi (branch medi-1.0.1); base pinned by digest.
# Build: docker buildx build --platform linux/amd64 - < containers/medi/Dockerfile
FROM condaforge/miniforge3@sha256:006e761a6dcdb6e19e885c54616cad054c960a1191ce92fdf6fbbb9b34e9a279

ARG MEDI_VERSION=1.0.1

RUN mamba install -y -c conda-forge -c bioconda \
    "python>=3.8" \
    "nextflow>=23.10.0" \
    fastp \
    "kraken2==2.1.3" \
    prodigal \
    "multiqc>=1.28.0" \
    "typeguard<=4.4.0" \
    biopython \
    sourmash \
    pandas \
    r-base \
    r-data.table \
    r-reutils \
    r-r.utils \
    r-rcurl \
    r-magrittr \
    r-futile.logger \
    bioconductor-biostrings \
    "taxonkit>=0.20.0" \
    "architeuthis>=0.5.0" \
    gxx \
    && mamba clean --all --yes

# Build Bracken v2.6.0 from source (no ARM build on bioconda)
RUN git clone --branch v2.6.0 --depth 1 https://github.com/jenniferlu717/Bracken.git /opt/bracken \
    && cd /opt/bracken \
    && bash install_bracken.sh

ENV PATH="/opt/bracken:${PATH}"

# Install MEDI pipeline scripts and compile kraken2-report from source
# (pre-built binary in repo is x86; Makefile recompiles for the target arch)
RUN git clone --branch ${MEDI_VERSION} --depth 1 https://github.com/Gibbons-Lab/medi.git /opt/medi \
    && cd /opt/medi && test "$(git rev-parse --short=7 HEAD)" = c1166dc \
    && make repo \
    && make report \
    && cp                  bin/fixk2report.R            bin/quantify.R            bin/kraken2-report /usr/local/bin/ \
    && chmod +x /usr/local/bin/fixk2report.R /usr/local/bin/quantify.R /usr/local/bin/kraken2-report \
    && kraken2-report 2>&1 | grep -q "malformed taxonomy file"

# BIOM conversion (bin/medi_csv_to_biom.py) runs in this image too, so one
# image covers every MEDI step: Kraken2, Architeuthis, Bracken, R, MultiQC, BIOM.
RUN mamba install -y -c conda-forge -c bioconda "biom-format>=2.1.15" h5py \
    && mamba clean --all --yes \
    && python -c "import biom, h5py, pandas, numpy"
