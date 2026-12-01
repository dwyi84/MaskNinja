#ifndef CPDFIUM_SHIM_H
#define CPDFIUM_SHIM_H

#include "fpdfview.h"
#include "fpdf_text.h"
#include "fpdf_edit.h"
#include "fpdf_save.h"
#include "fpdf_annot.h"
#include "fpdf_attachment.h"
#include "fpdf_doc.h"

#ifdef __cplusplus
extern "C" {
#endif

/// Saves an FPDF_DOCUMENT to the given filesystem path using FPDF_SaveAsCopy.
/// Returns 1 on success, 0 on failure.
int maskninja_save_pdf_to_path(FPDF_DOCUMENT doc, const char *path);

/// Saves an FPDF_DOCUMENT into a newly malloc'd memory buffer.
/// Caller must free *out_data using maskninja_free_buffer.
/// Returns 1 on success, 0 on failure.
int maskninja_save_pdf_to_memory(FPDF_DOCUMENT doc, void **out_data, unsigned long *out_size);

void maskninja_free_buffer(void *buf);

#ifdef __cplusplus
}
#endif

#endif /* CPDFIUM_SHIM_H */
