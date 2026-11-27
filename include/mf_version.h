#ifndef MF_VERSION_H
#define MF_VERSION_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* =========================================================================
 * MetalForge Production Version & Binary ABI Contract
 * ========================================================================= */
#define MF_VERSION_MAJOR  6
#define MF_VERSION_MINOR  0
#define MF_VERSION_PATCH  0
#define MF_VERSION_STRING "6.0.0"
#define MF_ABI_VERSION    60000u

/* Runtime-exported library version & ABI contract (src/memory.zig) */
const char *mf_version_string(void);
uint32_t    mf_abi_version(void);

/* Header-vs-library ABI compatibility check */
static inline bool mf_abi_is_compatible(void) {
    return mf_abi_version() == MF_ABI_VERSION;
}

#ifdef __cplusplus
}
#endif

#endif /* MF_VERSION_H */
