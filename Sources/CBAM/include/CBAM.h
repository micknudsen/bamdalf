#ifndef BAMDALF_CBAM_H
#define BAMDALF_CBAM_H
#include <stdint.h>
#include <stddef.h>

typedef struct bamdalf_bam bamdalf_bam;
bamdalf_bam *bamdalf_bam_open(const char *bam_path, const char *index_path,
                             char *error, size_t error_capacity, int *index_failed);
void bamdalf_bam_close(bamdalf_bam *bam);
int bamdalf_bam_same_source(const bamdalf_bam *first, const bamdalf_bam *second);
int bamdalf_reference_count(const bamdalf_bam *bam);
const char *bamdalf_reference_name(const bamdalf_bam *bam, int reference);
int64_t bamdalf_reference_length(const bamdalf_bam *bam, int reference);
/* 0 on success (NULL for absent M5). The value is borrowed until the next lookup. */
int bamdalf_reference_m5(bamdalf_bam *bam, int reference, const char **digest);
typedef struct bamdalf_query bamdalf_query;
bamdalf_query *bamdalf_query_open(bamdalf_bam *bam, const char *reference, int64_t start, int64_t end);
void bamdalf_query_close(bamdalf_query *query);
int bamdalf_query_next(bamdalf_query *query);
uint64_t bamdalf_record_id(const bamdalf_query *query);
const char *bamdalf_record_name(const bamdalf_query *query);
int bamdalf_record_read_group(const bamdalf_query *query, const char **read_group);
uint16_t bamdalf_record_flags(const bamdalf_query *query);
uint8_t bamdalf_record_mapq(const bamdalf_query *query);
/* Borrowed for the current record, one Phred byte per stored query base. */
const uint8_t *bamdalf_record_qualities(const bamdalf_query *query);
int64_t bamdalf_record_start(const bamdalf_query *query);
uint32_t bamdalf_record_cigar_count(const bamdalf_query *query);
uint32_t bamdalf_record_cigar(const bamdalf_query *query, uint32_t operation);
int32_t bamdalf_record_sequence_length(const bamdalf_query *query);
char bamdalf_record_base(const bamdalf_query *query, int32_t base);
typedef struct bamdalf_vcf bamdalf_vcf;
bamdalf_vcf *bamdalf_vcf_open(const char *vcf_path, const char *index_path,
                              char *error, size_t capacity, int *index_failed, int *empty);
int bamdalf_vcf_has_declarations(const bamdalf_vcf *source);
/* Shared name in the header or selected index. Optional metadata is borrowed from the header. */
int bamdalf_vcf_contig(const bamdalf_vcf *source, const char *name, const char **length, const char **md5);
typedef struct bamdalf_vcf_query bamdalf_vcf_query;
/* The viewer supplies 1-based inclusive endpoints. */
bamdalf_vcf_query *bamdalf_vcf_query_open(bamdalf_vcf *source, const char *name, int64_t start, int64_t end);
/* Reports whether the indexed record overlaps the requested endpoints, excluding edge padding.
 * 0 for the borrowed CHROM through FILTER columns, -1 at end, less than -1 for a read error. */
int bamdalf_vcf_query_next(bamdalf_vcf_query *query, const char **line, int *overlaps);
void bamdalf_vcf_query_close(bamdalf_vcf_query *query);
void bamdalf_vcf_close(bamdalf_vcf *vcf_file);
#endif
