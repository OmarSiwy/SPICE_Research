/* The C face of src/device/model/abi.zig, version 15: what a model library exports and the core links. abi.zig is the source; docs/MODEL_COMPILER.md says what every
 * entry promises. The numbers at its end are those of abi.zig on a 64-bit machine. */
#ifndef MODEL_ABI_H
#define MODEL_ABI_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define MODEL_ABI_VERSION 15u
#define MODEL_NO_ROW 255u            /* no reference, no return row, no bounding state */
#define MODEL_NO_STATE 0xffffffffu   /* no events */
/* vera_v15_<model>__<entry>, for instance vera_v15_diode__linearize */
#define MODEL_SYMBOL(model, entry) vera_v15_##model##__##entry

typedef uint8_t model_status;        /* 0 ok, 1 unknown parameter, 2 not an integer, 4 out of range or a card the model stops at, 5 not real, 6 structure: another library */
typedef uint32_t model_flags;        /* of all elements: 1 nothing, 2 $fatal or a failed evaluation (outputs NaN), 4 limited, or this iterate is no solution (`rejects`), 8 $finish or $stop */
typedef uint8_t model_plane;         /* 0 f: current leaving a row, 1 g: its partial, 2 q: a site's charge, 3 c: its partial */
typedef uint8_t model_noise_kind;    /* 0 white, 1 flicker, 2 a table in straight lines, 3 one between the logarithms */

typedef struct { model_plane plane; uint8_t row, column; } model_output;
typedef struct { uint8_t site, row; bool minus; } model_q_stamp;
typedef struct { const char *name; uint8_t row, return_row; model_noise_kind kind; uint8_t first; } model_generator;
typedef struct { const char *name; } model_omitted;
typedef struct { uint8_t kind, site; } model_watch;                           /* a column of `watch`: VAMS_CORE_LEVEL and the others of VerA's vams_core.h; 255: of no event */
typedef struct { uint8_t unknown, delayed, ahead, input, delay; } model_delay; /* a delay line: its unknown, two of `field_names`, two columns of `watch` */
typedef struct { uint64_t columns, rows; } model_coupling;
typedef struct { uint32_t count; const char *const *list; } model_names;

typedef struct {
    uint32_t version, layout_bytes, chunk_bytes;
    const char *name;
    uint8_t unknown_count, terminal_count, row_count, site_count, field_count, generator_count, omitted_count;
    bool limits;
    bool copies;                     /* one of `mfactor` m is m side by side; 0 where the model reads $mfactor */
    bool constant;
    uint8_t reference;
    uint8_t return_row;              /* the unknown that most `ddt` contributions name second, before any merge: a MOS model's inner source; or MODEL_NO_ROW */
    uint64_t floating;
    model_coupling conductive, capacitive;
    uint64_t flows, seeds;
    uint32_t word_count, state_count;
    uint8_t bounding_states[3];
    uint8_t remembers;               /* 0 no state, 1 no output of `linearize` reads one, 2 charges alone do, 3 a current does, or nobody can say */
    uint32_t linearize_count, q_stamp_count;
    uint32_t prepared_words;         /* of a card after `prepare`: word_count, one that is the core's, and those it fills; or 0 */
    const model_output *outputs;
    const model_q_stamp *q_stamps;
    const model_generator *generators;
    const model_omitted *omitted;
    const double *field_defaults;
    const char *const *field_names;
    const double *state_defaults;
    const char *const *unknown_names;
    const model_watch *watches;
    const model_delay *delays;
    uint32_t jumped;                 /* the state that is 1 after an `accept` in which something happened; or MODEL_NO_STATE */
    uint8_t watch_count, delay_count;
    bool no_small_signal;            /* a filter in z: no small signal and no period with it */
    bool rejects;                    /* an evaluation can return the flag 4: $discontinuity(-1) */
} model_layout;

typedef struct {
    const double *const *inputs;
    double *const *outputs;
    const double *card;
    size_t first, end;
    uint32_t width;                  /* 1, 2, 4 or 8 */
    const double *const *iterate;    /* or null */
    const uint16_t *places;          /* or null */
    const double *mixed;             /* 4 doubles a constant, 32-byte aligned; or null */
} model_chunk;

/* A model exports these, each under MODEL_SYMBOL(model, <name>); `layout` and `names` are data. */
typedef void model_initialize(double *card);
typedef model_status model_set(double *card, const char *name, size_t name_len, double value); /* and set_simparam: $temperature (K), gmin, tnom (C), reltol and what else it asks by $simparam; 1: it does not ask */
typedef model_status model_finish(double *card);
typedef void model_prepare(double *card);    /* after finish: what the card decides of the model's own evaluations */
typedef model_status model_value(const double *card, const char *name, size_t name_len, double *into);
typedef bool model_same(const double *a, const double *b);
typedef model_status model_instance(double *fields, const char *name, size_t name_len, double value);
typedef uint64_t model_collapse(const double *card, uint8_t *roots);
typedef void model_dc_pattern(const double *card, uint64_t *rows);
typedef model_flags model_evaluate(const model_chunk *chunk);  /* linearize, linearize_static, seed, limit, accept, noise; and what a model with events, a table of noise or messages has beside them: VerA's vams_core.h */
typedef void model_values(const model_chunk *chunk);           /* `values`, of the object apart */
/* A kernel beside those that evaluate: */
typedef model_status model_example(double *card);
typedef bool model_admit(const double *card, double *table);

_Static_assert(sizeof(model_layout) == 208 && offsetof(model_layout, floating) == 40 && offsetof(model_layout, bounding_states) == 104 && offsetof(model_layout, state_defaults) == 168 && offsetof(model_layout, rejects) == 207, "abi.zig's Layout");
_Static_assert(sizeof(model_chunk) == 72 && offsetof(model_chunk, width) == 40 && offsetof(model_chunk, mixed) == 64, "abi.zig's Chunk");
_Static_assert(sizeof(model_output) == 3 && sizeof(model_q_stamp) == 3 && sizeof(model_generator) == 16 && sizeof(model_watch) == 2 && sizeof(model_delay) == 5, "abi.zig's lists");
#endif
