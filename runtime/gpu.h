#ifndef LINEA_GPU_H
#define LINEA_GPU_H

/* Compiler-owned handles. A device owner and every buffer keep a reference
 * to the device. A failed constructor answers a negated errno and owns no
 * resource. These entries are not an unchecked foreign interface for Linea. */
/* Try the platform Vulkan loader soname first. LINEA_VULKAN_LIBRARY, when
 * supplied by the build, is only a fallback if that loader cannot be opened.
 * Missing loaders/devices remain errors; no CPU execution is substituted. */
long linea_gpu_open(void);
void linea_gpu_close(unsigned long device);
/* Report the enabled shader feature before running optional qualification. */
int linea_gpu_supports_int64(unsigned long device);
/* Arena limits charge actual VkDeviceMemory commitments. Views are arena-owned;
 * reset/drop park until native pins detach, then invalidate every old view.
 * Empty views reserve one descriptor element, eight bytes when the device
 * supports a wide numerical profile and four bytes otherwise.
 * Failed transfers after reservation consume that space until reset. Dropping
 * an individual arena view is a no-op; the arena owns all view metadata. */
long linea_gpu_arena_new(unsigned long device, unsigned long byte_limit);
long linea_gpu_arena_buffer_new(unsigned long arena, unsigned long bytes);
long linea_gpu_arena_reset(unsigned long arena);
void linea_gpu_arena_drop(unsigned long arena);
long linea_gpu_buffer_new(unsigned long device, unsigned long bytes);
void linea_gpu_buffer_drop(unsigned long buffer);

/* Copy exactly bytes between host storage and a buffer. The caller lends
 * host storage for the duration of the call. Extents beyond the buffer are
 * refused before any host memory is accessed. Zero bytes needs no storage.
 * The caller keeps the buffer owner alive throughout the call. Host copies
 * and cache visibility operations serialize with submission reservations. */
long linea_gpu_buffer_write(unsigned long buffer, const void *source, unsigned long bytes);
long linea_gpu_buffer_read(unsigned long buffer, void *destination, unsigned long bytes);

/* Submit a compiler-generated Float32 map image, with storage bindings 0
 * (input) and 1 (output), a UInt32 count push constant and local size 64.
 * Both buffers belong to one device. The image is borrowed only by submit;
 * buffers are retained through completion. Host access while pending is
 * refused. The library must exclusively lend output for the submission. */
long linea_gpu_submit(unsigned long input, unsigned long output, const void *image,
                      unsigned long image_bytes, unsigned long count);

/* Waiting parks the current Linea fiber, or its native thread outside a
 * fiber. Dropping settles the submission and releases its retained buffers.
 * Success and device loss establish settlement. Any other fence-wait result
 * leaves queued resource use indeterminate and aborts the process; it is not
 * answered as a recoverable error followed by unsafe resource destruction. */
long linea_gpu_wait(unsigned long submission);
void linea_gpu_submission_drop(unsigned long submission);

/* Library adapters keep addresses confined to checked mem operations. */
long linea_gpu_buffer_like(unsigned long buffer);
long linea_gpu_buffer_sized_like(unsigned long input, unsigned long bytes);
/* Private job output. Publish only after a successful full write. */
long linea_gpu_result_buffer_sized_like(unsigned long input, unsigned long bytes);
long linea_gpu_upload(unsigned long buffer, unsigned long at, unsigned long bytes);
/* The caller lends at least bytes writable host bytes for this call. */
long linea_gpu_download_into(unsigned long buffer, unsigned long at, unsigned long bytes);
/* Allocate and fill the host snapshot before returning its owned address.
 * Zero logical bytes still reserve one byte for ordinary linea_free. */
long linea_gpu_download_owned(unsigned long buffer, unsigned long bytes);
long linea_gpu_upload_bool(unsigned long buffer, unsigned long at, unsigned long count);
long linea_gpu_download_bool_into(unsigned long buffer, unsigned long at, unsigned long count);
long linea_gpu_download_bool_owned(unsigned long buffer, unsigned long count);
long linea_gpu_map(unsigned long input, unsigned long output, unsigned long kernel, unsigned long count);
/* Queue a map on the predecessor's result. Success consumes the predecessor
 * reference, while failure leaves it available for the caller to settle. */
long linea_gpu_map_after(unsigned long predecessor, unsigned long input, unsigned long output,
                         unsigned long kernel, unsigned long count, unsigned long use_uniform,
                         unsigned long uniform_bits);
#define LINEA_GPU_PIPELINE_BATCH_LIMIT 16
/* A stage is nine words: kind (map 0, uniform 1, mapped reduction 2, zip 3,
 * matrix 4), kernel, scalar bits, right operand, rows/inner/columns, and
 * optional unary map and ordered-combine kernels. Zip and matrix require
 * a right operand; dimensions are used only for matrix. Only reductions
 * accept optional kernels and always write one element, even for empty input.
 * External right operands are borrowed by the caller until submission
 * returns; accepted work pins them through settlement.
 * Success consumes a nonzero predecessor, publishes the owned output
 * and its byte extent, and replaces the offered length with the number
 * of complete stages accepted within the dispatch and scratch limits.
 * Failure leaves all inout slots and the predecessor untouched.
 * -EAGAIN means the first logical stage requires unavailable scratch. */
long linea_gpu_pipeline_batch(unsigned long predecessor, unsigned long input, unsigned long *output,
                              unsigned long *output_bytes, unsigned long stages_at, unsigned long *offered,
                              unsigned long count);

/* The compiler's immutable image descriptor, retained for the program's life. */
struct linea_gpu_kernel {
    const void *image;
    unsigned long bytes;
    /* Unary map (0), binary callable (1), matrix multiplication (2), or
     * UInt32-result zip (3), with optional flags for additional images. */
    unsigned long kind;
};

#define LINEA_GPU_KERNEL_ZIP_WORDS 3ul

/* Only a tagged descriptor carries these two optional SPIR-V images. Both
 * request Float32 RTE and preservation of signed zero, infinities and NaNs.
 * The native image additionally requests Float32 denormal preservation. */
#define LINEA_GPU_KERNEL_VARIANTS 4ul
#define LINEA_GPU_KERNEL_FMA_VARIANTS 8ul
/* Elementwise entries flatten a two-dimensional dispatch to linear indices. */
#define LINEA_GPU_KERNEL_LINEAR_GRID 16ul
/* The guarded FMA matrix image has classifier and tiled entry points. The
 * upper 32 bits carry the classifier's minimum nonzero magnitude encoding
 * for calibration. The classifier itself certifies every tiled launch. */
#define LINEA_GPU_KERNEL_CLASSIFIED_MATRIX 32ul
/* Wide descriptors default to homogeneous eight-byte storage elements.
 * F64 requires strict Float64 and uses Int64 for word storage or arithmetic
 * unless F64_DIRECT is set. I64 requires only Int64. Both carry one image. */
#define LINEA_GPU_KERNEL_F64 64ul
#define LINEA_GPU_KERNEL_I64 128ul
/* Independent input, right input and output byte strides occupy bytes 4–6
 * of kind. Unary entries repeat the input stride for the unused right binding. */
#define LINEA_GPU_KERNEL_BINDING_WIDTHS 256ul
/* A native precision conversion requires strict modes for both widths. */
#define LINEA_GPU_KERNEL_MIXED_CONVERSION 512ul
/* Float64 bindings and seeds use native floating-point representations,
 * and the image has no Int64. */
#define LINEA_GPU_KERNEL_F64_DIRECT 2048ul
/* Elementwise entry points additionally carry 32- and 128-lane variants. */
#define LINEA_GPU_KERNEL_WORKGROUP_VARIANTS 1024ul
struct linea_gpu_image {
    const void *image;
    unsigned long bytes;
};
struct linea_gpu_kernel_variants {
    struct linea_gpu_kernel base;
    struct linea_gpu_image guarded, native;
};
/* FMA images additionally require FloatControls2 and correctly rounded
 * Float32 FmaKHR. Each preserves the corresponding profile's guarantees. */
struct linea_gpu_kernel_fma_variants {
    struct linea_gpu_kernel_variants variants;
    struct linea_gpu_image guarded_fma, native_fma;
};

/* Reduction dispatches one fixed 64-lane tree, writes one element and
 * combines initial_bits exactly once, last. A wide seed uses the raw low
 * and high words at push offsets 8 and 12. Matrix dimensions are row-major
 * M,K,N. Both operations retain every input through completion. */
long linea_gpu_reduce(unsigned long input, unsigned long output, unsigned long kernel,
                      unsigned long count, unsigned long initial_bits);
long linea_gpu_reduce_after(unsigned long predecessor, unsigned long input, unsigned long output,
                            unsigned long kernel, unsigned long count, unsigned long initial_bits);
/* Binary images also expose elementwise entry points. The uniform's raw
 * bits use the same push layout as a reduction seed. */
long linea_gpu_map_uniform(unsigned long input, unsigned long output, unsigned long kernel,
                           unsigned long count, unsigned long uniform_bits);
long linea_gpu_zip(unsigned long left, unsigned long right, unsigned long output,
                   unsigned long kernel, unsigned long count);
/* On success, the queued zip owns the predecessor reference and pins both inputs. */
long linea_gpu_zip_after(unsigned long predecessor, unsigned long left, unsigned long right,
                         unsigned long output, unsigned long kernel, unsigned long count);
/* On success, the queued zip consumes two independently owned pending handles. */
long linea_gpu_zip_join(unsigned long left_pending, unsigned long right_pending,
                        unsigned long left, unsigned long right, unsigned long output,
                        unsigned long kernel, unsigned long count);
long linea_gpu_outer_words(unsigned long columns, unsigned long rows, unsigned long output,
                           unsigned long kernel, unsigned long width, unsigned long height);
/* The checked host indices are copied before a successful submission returns. */
long linea_gpu_gather_rows(unsigned long input, unsigned long output, unsigned long indices_at,
                           unsigned long index_count, unsigned long rows, unsigned long columns,
                           unsigned long element_bytes);
/* Successful admission consumes the predecessor when its handle is nonzero. */
long linea_gpu_scatter_add_rows(unsigned long predecessor, unsigned long input, unsigned long output,
                                unsigned long indices_at, unsigned long index_count, unsigned long rows,
                                unsigned long columns);
/* The two host arrays hold rank dimensions and element strides for one
 * checked copy. The origin first is an element index in the input buffer.
 * The submission retains its own uploaded metadata. */
long linea_gpu_copy_strided(unsigned long input, unsigned long output, unsigned long shape_at,
                         unsigned long strides_at, unsigned long rank, unsigned long element_bytes, unsigned long first);
long linea_gpu_reduce_axes(unsigned long input, unsigned long output, unsigned long kernel,
                           unsigned long input_shape_at, unsigned long kept_shape_at,
                           unsigned long rank, unsigned long initial_bits);
long linea_gpu_scan_axis(unsigned long input, unsigned long output, unsigned long kernel,
                         unsigned long width, unsigned long stride, unsigned long initial_bits,
                         unsigned long exclusive);
long linea_gpu_argmax(unsigned long input, unsigned long output, unsigned long width, unsigned long stride, unsigned long order);
long linea_gpu_axis_sort(unsigned long input, unsigned long output, unsigned long width,
                         unsigned long stride, unsigned long descending);
long linea_gpu_top_k(unsigned long input, unsigned long output, unsigned long coordinates,
                     unsigned long width, unsigned long stride, unsigned long selected);
long linea_gpu_random_uniform(unsigned long output, unsigned long seed, unsigned long stream);
long linea_gpu_window(unsigned long input, unsigned long output, unsigned long shape_at,
                           unsigned long window_at, unsigned long strides_at, unsigned long rank,
                           unsigned long operation);
long linea_gpu_concat(unsigned long left, unsigned long right, unsigned long output,
                      unsigned long left_words, unsigned long right_words);
long linea_gpu_pad(unsigned long input, unsigned long output, unsigned long input_at,
                   unsigned long output_at, unsigned long low_at, unsigned long rank,
                   unsigned long element_bytes, unsigned long fill_bits);
/* Successful admission consumes both independently owned pending handles. */
long linea_gpu_outer_join(unsigned long column_pending, unsigned long row_pending,
                          unsigned long columns, unsigned long rows, unsigned long output,
                          unsigned long kernel, unsigned long width, unsigned long height);
long linea_gpu_matmul(unsigned long left, unsigned long right, unsigned long output,
                      unsigned long kernel, unsigned long rows, unsigned long inner,
                      unsigned long columns);
long linea_gpu_batched_matmul(unsigned long left, unsigned long right, unsigned long output,
                              unsigned long kernel, unsigned long batches, unsigned long rows,
                              unsigned long inner, unsigned long columns);
/* Successful admission consumes two independently owned pending handles. */
long linea_gpu_batched_matmul_join(unsigned long left_pending, unsigned long right_pending,
                                  unsigned long left, unsigned long right, unsigned long output,
                                  unsigned long kernel, unsigned long batches, unsigned long rows,
                                  unsigned long inner, unsigned long columns);
long linea_gpu_matmul_after(unsigned long predecessor, unsigned long left, unsigned long right,
                            unsigned long output, unsigned long kernel, unsigned long rows,
                            unsigned long inner, unsigned long columns);
/* Successful admission consumes two independently owned pending handles. */
long linea_gpu_matmul_join(unsigned long left_pending, unsigned long right_pending,
                           unsigned long left, unsigned long right, unsigned long output,
                           unsigned long kernel, unsigned long rows, unsigned long inner,
                           unsigned long columns);

#endif
