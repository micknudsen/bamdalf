#include <htslib/bgzf.h>
#include <htslib/tbx.h>
#include <stdio.h>

/* Preserve the VCF text, including a header without contig declarations. */
int main(int argc, char **argv) {
    if (argc != 3) return 1;
    FILE *input = fopen(argv[1], "rb");
    BGZF *output = bgzf_open(argv[2], "w");
    if (!input || !output) return 1;
    char buffer[8192];
    size_t count;
    while ((count = fread(buffer, 1, sizeof(buffer), input)) > 0) {
        if (bgzf_write(output, buffer, count) != (ssize_t) count) return 1;
    }
    if (ferror(input) || fclose(input) || bgzf_close(output)) return 1;
    if (tbx_index_build(argv[2], 0, &tbx_conf_vcf)) return 1;
    return tbx_index_build(argv[2], 14, &tbx_conf_vcf) != 0;
}
