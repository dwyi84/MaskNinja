#include "shim.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    FPDF_FILEWRITE base;
    FILE *fp;
} FileWriteContext;

static int write_file_block(FPDF_FILEWRITE *pThis, const void *pData, unsigned long size) {
    FileWriteContext *ctx = (FileWriteContext *)pThis;
    if (!ctx || !ctx->fp) return 0;
    size_t written = fwrite(pData, 1, size, ctx->fp);
    return written == size ? 1 : 0;
}

int maskninja_save_pdf_to_path(FPDF_DOCUMENT doc, const char *path) {
    if (!doc || !path) return 0;
    FILE *fp = fopen(path, "wb");
    if (!fp) return 0;

    FileWriteContext ctx;
    ctx.base.version = 1;
    ctx.base.WriteBlock = write_file_block;
    ctx.fp = fp;

    FPDF_BOOL ok = FPDF_SaveAsCopy(doc, &ctx.base, FPDF_NO_INCREMENTAL);
    fclose(fp);
    return ok ? 1 : 0;
}

typedef struct {
    FPDF_FILEWRITE base;
    unsigned char *buf;
    unsigned long size;
    unsigned long capacity;
} MemWriteContext;

static int write_mem_block(FPDF_FILEWRITE *pThis, const void *pData, unsigned long size) {
    MemWriteContext *ctx = (MemWriteContext *)pThis;
    if (!ctx) return 0;
    if (ctx->size + size > ctx->capacity) {
        unsigned long newCap = ctx->capacity == 0 ? 65536 : ctx->capacity * 2;
        while (newCap < ctx->size + size) {
            newCap *= 2;
        }
        unsigned char *newBuf = (unsigned char *)realloc(ctx->buf, newCap);
        if (!newBuf) return 0;
        ctx->buf = newBuf;
        ctx->capacity = newCap;
    }
    memcpy(ctx->buf + ctx->size, pData, size);
    ctx->size += size;
    return 1;
}

int maskninja_save_pdf_to_memory(FPDF_DOCUMENT doc, void **out_data, unsigned long *out_size) {
    if (!doc || !out_data || !out_size) return 0;
    MemWriteContext ctx;
    ctx.base.version = 1;
    ctx.base.WriteBlock = write_mem_block;
    ctx.buf = NULL;
    ctx.size = 0;
    ctx.capacity = 0;

    FPDF_BOOL ok = FPDF_SaveAsCopy(doc, &ctx.base, FPDF_NO_INCREMENTAL);
    if (!ok) {
        free(ctx.buf);
        return 0;
    }
    *out_data = ctx.buf;
    *out_size = ctx.size;
    return 1;
}

void maskninja_free_buffer(void *buf) {
    free(buf);
}
