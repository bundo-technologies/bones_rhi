/* RSX translation unit for the shared UI command generators.
 *
 * The implementation moved to src/ui.c when the Vulkan backend started using
 * it; the RSX build (and tools/build_ps3.sh in the game) still compiles this
 * path, so this file only pulls the shared source in. Do not add RSX-specific
 * code here: the UI layer must stay backend-neutral.
 */
#include "../ui.c"
