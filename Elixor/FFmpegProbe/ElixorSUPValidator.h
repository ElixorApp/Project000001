#ifndef ELIXOR_SUP_VALIDATOR_H
#define ELIXOR_SUP_VALIDATOR_H

#ifdef __cplusplus
extern "C" {
#endif

/* Returns 1 only for a fully framed SUP containing at least one PCS...END set. */
int elixor_validate_sup_file(const char *path, int *record_count, int *display_sets);

#ifdef __cplusplus
}
#endif
#endif
