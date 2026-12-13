#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
bash scripts/build-htslib.sh
xcrun clang -I .build/htslib/include scripts/generate-fixtures.c \
    .build/htslib/lib/libhts.a -lz -o .build/generate-fixtures
for fixture in opening coordinates alignments rows navigation zoom sampling sampling-unicode density malformed-rg bounded-tails rolling m5-matching m5-partial comparison inspection inspection-events overview-navigation panel-reads normal indels; do
    .build/generate-fixtures "Tests/BamdalfKitTests/Fixtures/$fixture.sam" "Tests/BamdalfKitTests/Fixtures/$fixture.bam"
done
xcrun clang -I .build/htslib/include scripts/generate-defect-fixtures.c \
    .build/htslib/lib/libhts.a -lz -o .build/generate-defect-fixtures
for defect in missing inconsistent; do
    .build/generate-defect-fixtures "Tests/BamdalfKitTests/Fixtures/$defect-cigar.bam" "$defect"
done
xcrun clang -I .build/htslib/include scripts/generate-vcf-fixtures.c \
    .build/htslib/lib/libhts.a -lz -o .build/generate-vcf-fixtures
for fixture in calls empty-declared empty-undeclared panel panel-index panel-length panel-md5 chr2-only substitutions indels split-sites site-selection regional-failure; do
    source_vcf="Tests/BamdalfKitTests/Fixtures/$fixture.vcf"
    .build/generate-vcf-fixtures "$source_vcf" "$source_vcf.gz"
done
