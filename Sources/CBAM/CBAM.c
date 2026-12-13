#include "CBAM.h"
#include <htslib/sam.h>
#include <htslib/tbx.h>
#include <htslib/vcf.h>
#include <htslib/bgzf.h>
#include <errno.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

struct bamdalf_bam {
    int bam_fd;
    int index_fd;
    samFile *file;
    sam_hdr_t *header;
    hts_idx_t *index;
    kstring_t tag;
};

static void describe_error(char *output, size_t capacity, const char *operation, int cause) {
    if (cause) snprintf(output, capacity, "%s: %s", operation, strerror(cause));
    else snprintf(output, capacity, "%s. HTSlib did not report a more specific cause.", operation);
}

void bamdalf_bam_close(bamdalf_bam *bam) {
    if (!bam) return;
    free(bam->tag.s);
    hts_idx_destroy(bam->index);
    sam_hdr_destroy(bam->header);
    if (bam->file) sam_close(bam->file);
    if (bam->bam_fd >= 0) close(bam->bam_fd);
    if (bam->index_fd >= 0) close(bam->index_fd);
    free(bam);
}

// Opening through this descriptor keeps HTSlib and identity checks on the
// same file even if a producer atomically replaces its pathname.
static int pin_path(const char *path, char descriptor_path[32]) {
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd >= 0) snprintf(descriptor_path, 32, "/dev/fd/%d", fd);
    return fd;
}

bamdalf_bam *bamdalf_bam_open(const char *bam_path, const char *index_path,
                             char *error, size_t capacity, int *index_failed) {
    *index_failed = 0;
    bamdalf_bam *result = calloc(1, sizeof(*result));
    if (!result) {
        describe_error(error, capacity, "Could not allocate BAM reader", ENOMEM);
        return NULL;
    }
    result->index_fd = -1;
    char descriptor_path[32];
    result->bam_fd = pin_path(bam_path, descriptor_path);
    if (result->bam_fd >= 0) {
        errno = 0;
        result->file = sam_open(descriptor_path, "rb");
    }
    if (!result->file) {
        describe_error(error, capacity, "Could not open BAM", errno);
        goto failed;
    }
    if (hts_get_format(result->file)->format != bam) {
        snprintf(error, capacity, "The selected file is not in BAM format.");
        goto failed;
    }
    errno = 0;
    result->header = sam_hdr_read(result->file);
    if (!result->header) {
        describe_error(error, capacity, "Could not read BAM header", errno);
        goto failed;
    }
    *index_failed = 1;
    result->index_fd = pin_path(index_path, descriptor_path);
    if (result->index_fd >= 0) {
        errno = 0;
        /* Explicit fnidx avoids HTSlib's automatic filename search and fallback. */
        result->index = sam_index_load3(result->file, bam_path, descriptor_path, 0);
    }
    if (!result->index) {
        describe_error(error, capacity, "Could not load the selected BAM index", errno);
        goto failed;
    }
    if (hts_idx_nseq(result->index) != sam_hdr_nref(result->header)) {
        snprintf(error, capacity, "The selected BAM index has a different reference count than the BAM header.");
        goto failed;
    }
    return result;

failed:
    bamdalf_bam_close(result);
    return NULL;
}

static int same_file(int first, int second) {
    struct stat a, b;
    return fstat(first, &a) == 0 && fstat(second, &b) == 0 &&
           a.st_dev == b.st_dev && a.st_ino == b.st_ino;
}

int bamdalf_bam_same_source(const bamdalf_bam *first, const bamdalf_bam *second) {
    return same_file(first->bam_fd, second->bam_fd) && same_file(first->index_fd, second->index_fd);
}

int bamdalf_reference_count(const bamdalf_bam *bam) { return sam_hdr_nref(bam->header); }
const char *bamdalf_reference_name(const bamdalf_bam *bam, int reference) {
    return sam_hdr_tid2name(bam->header, reference);
}
int64_t bamdalf_reference_length(const bamdalf_bam *bam, int reference) {
    return sam_hdr_tid2len(bam->header, reference);
}

int bamdalf_reference_m5(bamdalf_bam *bam, int reference, const char **digest) {
    const char *name = sam_hdr_tid2name(bam->header, reference);
    int status = sam_hdr_find_tag_id(bam->header, "SQ", "SN", name, "M5", &bam->tag);
    *digest = status == 0 ? bam->tag.s : NULL;
    return status == -1 ? 0 : status;
}

struct bamdalf_query {
    bamdalf_bam *bam;
    hts_itr_t *iterator;
    bam1_t *record;
};

bamdalf_query *bamdalf_query_open(bamdalf_bam *bam, const char *reference, int64_t start, int64_t end) {
    bamdalf_query *query = calloc(1, sizeof(*query));
    if (!query) return NULL;
    query->bam = bam;
    query->iterator = sam_itr_queryi(bam->index, sam_hdr_name2tid(bam->header, reference), start, end);
    query->record = bam_init1();
    if (!query->iterator || !query->record) {
        bamdalf_query_close(query);
        return NULL;
    }
    return query;
}

void bamdalf_query_close(bamdalf_query *query) {
    if (!query) return;
    hts_itr_destroy(query->iterator);
    bam_destroy1(query->record);
    free(query);
}

int bamdalf_query_next(bamdalf_query *query) {
    return sam_itr_next(query->bam->file, query->iterator, query->record);
}
uint64_t bamdalf_record_id(const bamdalf_query *query) { return bgzf_tell(query->bam->file->fp.bgzf); }
const char *bamdalf_record_name(const bamdalf_query *query) { return bam_get_qname(query->record); }
int bamdalf_record_read_group(const bamdalf_query *query, const char **read_group) {
    uint8_t *tag = bam_aux_get(query->record, "RG");
    *read_group = NULL;
    if (!tag) return 0;
    if (*tag != 'Z') return -1;
    *read_group = bam_aux2Z(tag);
    return *read_group ? 0 : -1;
}
uint16_t bamdalf_record_flags(const bamdalf_query *query) { return query->record->core.flag; }
uint8_t bamdalf_record_mapq(const bamdalf_query *query) { return query->record->core.qual; }
const uint8_t *bamdalf_record_qualities(const bamdalf_query *query) { return bam_get_qual(query->record); }
int64_t bamdalf_record_start(const bamdalf_query *query) { return query->record->core.pos; }
uint32_t bamdalf_record_cigar_count(const bamdalf_query *query) { return query->record->core.n_cigar; }
uint32_t bamdalf_record_cigar(const bamdalf_query *query, uint32_t operation) { return bam_get_cigar(query->record)[operation]; }
int32_t bamdalf_record_sequence_length(const bamdalf_query *query) { return query->record->core.l_qseq; }
char bamdalf_record_base(const bamdalf_query *query, int32_t base) { return seq_nt16_str[bam_seqi(bam_get_seq(query->record), base)]; }

struct bamdalf_vcf {
    htsFile *file;
    bcf_hdr_t *header;
    tbx_t *index;
    int declared_contigs;
};

void bamdalf_vcf_close(bamdalf_vcf *source) {
    if (!source) return;
    if (source->index) tbx_destroy(source->index);
    bcf_hdr_destroy(source->header);
    if (source->file) hts_close(source->file);
    free(source);
}

bamdalf_vcf *bamdalf_vcf_open(const char *vcf_path, const char *index_path,
                              char *error, size_t capacity, int *index_failed, int *empty) {
    *index_failed = 0;
    bamdalf_vcf *source = calloc(1, sizeof(*source));
    if (!source) {
        describe_error(error, capacity, "Could not allocate VCF reader", ENOMEM);
        return NULL;
    }
    // Reading the header through a descriptor prevents HTSlib from silently
    // importing contigs from another index discovered beside the original path.
    char descriptor_path[32];
    int fd = pin_path(vcf_path, descriptor_path);
    if (fd >= 0) {
        source->file = hts_open(descriptor_path, "r");
        close(fd);
    }
    if (!source->file || hts_get_format(source->file)->format != vcf ||
        hts_get_format(source->file)->compression != bgzf) {
        snprintf(error, capacity, "Expected a BGZF-compressed VCF file.");
        goto failed;
    }
    source->header = bcf_hdr_read(source->file);
    if (!source->header) {
        snprintf(error, capacity, "Could not read the VCF header.");
        goto failed;
    }
    // Reading the first record can add an undeclared CHROM to the HTSlib header.
    source->declared_contigs = source->header->n[BCF_DT_CTG];
    source->index = tbx_index_load3(vcf_path, index_path, 0);
    if (!source->index || source->index->conf.preset != TBX_VCF) {
        *index_failed = 1;
        snprintf(error, capacity, "Could not load the selected VCF index.");
        goto failed;
    }
    bcf1_t *record = bcf_init();
    if (!record) {
        describe_error(error, capacity, "Could not allocate VCF record", ENOMEM);
        goto failed;
    }
    int status = bcf_read(source->file, source->header, record);
    bcf_destroy(record);
    if (status < -1) {
        snprintf(error, capacity, "Could not read the first VCF record.");
        goto failed;
    }
    *empty = status == -1;
    return source;

failed:
    bamdalf_vcf_close(source);
    return NULL;
}

int bamdalf_vcf_has_declarations(const bamdalf_vcf *source) {
    return source->declared_contigs != 0;
}

static const char *contig_field(bcf_hrec_t *declaration, const char *key) {
    int field = bcf_hrec_find_key(declaration, key);
    return field < 0 ? NULL : declaration->vals[field];
}

int bamdalf_vcf_contig(const bamdalf_vcf *source, const char *name, const char **length, const char **md5) {
    *length = NULL;
    *md5 = NULL;
    int id = bcf_hdr_name2id(source->header, name);
    if (id < 0 || id >= source->declared_contigs) return tbx_name2id(source->index, name) >= 0;
    bcf_hrec_t *declaration = bcf_hdr_id2hrec(source->header, BCF_DT_CTG, 0, id);
    *length = contig_field(declaration, "length");
    *md5 = contig_field(declaration, "md5");
    return 1;
}

struct bamdalf_vcf_query {
    bamdalf_vcf *source;
    hts_itr_t *iterator;
    hts_pos_t visible_beg, visible_end; // HTSlib half-open range, before padding.
    int overlaps;
    kstring_t line;
};

// Keep Tabix's indexed extent, including INFO/END for symbolic records.
static int read_variant_extent(BGZF *fp, void *index, void *record, int *tid, hts_pos_t *beg, hts_pos_t *end) {
    bamdalf_vcf_query *query = record;
    int status = tbx_readrec(fp, index, &query->line, tid, beg, end);
    if (status >= 0) query->overlaps = *end > query->visible_beg && *beg < query->visible_end;
    return status;
}

bamdalf_vcf_query *bamdalf_vcf_query_open(bamdalf_vcf *source, const char *name, int64_t start, int64_t end) {
    bamdalf_vcf_query *query = calloc(1, sizeof(*query));
    if (!query) return NULL;
    query->source = source;
    query->visible_beg = start - 1;
    query->visible_end = end;
    int tid = tbx_name2id(source->index, name);
    if (tid >= 0) {
        // An insertion can touch the viewport boundary while its padding base is just outside.
        hts_pos_t beg = query->visible_beg > 0 ? query->visible_beg - 1 : 0;
        hts_pos_t padded_end = end < INT64_MAX ? end + 1 : end;
        query->iterator = hts_itr_query(source->index->idx, tid, beg, padded_end, read_variant_extent);
        if (!query->iterator) {
            free(query);
            return NULL;
        }
    }
    return query;
}

int bamdalf_vcf_query_next(bamdalf_vcf_query *query, const char **line, int *overlaps) {
    if (!query->iterator) return -1; // No records indexed on this contig.
    int status = tbx_itr_next(query->source->file, query->source->index, query->iterator, query);
    if (status < 0) return status;
    *overlaps = query->overlaps;
    // Expose the fixed site fields through FILTER; INFO and the sample columns
    // can be arbitrarily large and are not needed to draw sites.
    char *field = query->line.s;
    for (int i = 0; i < 7; ++i) {
        field = strchr(field, '\t');
        if (!field) return -2;
        ++field;
    }
    field[-1] = '\0';
    *line = query->line.s;
    return 0;
}

void bamdalf_vcf_query_close(bamdalf_vcf_query *query) {
    hts_itr_destroy(query->iterator);
    free(query->line.s);
    free(query);
}
