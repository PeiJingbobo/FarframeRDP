#include "farframe/wininput_shim.h"

#include <stddef.h>

#define FFWININPUT_C_ASSERT(condition, name) \
    typedef char name[(condition) ? 1 : -1]

FFWININPUT_C_ASSERT(sizeof(FFWININPUT_PTP_AVAILABILITY) == 16, ffwininput_abi_size_must_be_16);
FFWININPUT_C_ASSERT(offsetof(FFWININPUT_PTP_AVAILABILITY, struct_size) == 0, ffwininput_struct_size_offset_must_be_0);
FFWININPUT_C_ASSERT(offsetof(FFWININPUT_PTP_AVAILABILITY, abi_version) == 4, ffwininput_abi_version_offset_must_be_4);

int farframe_wininput_shim_c_abi_compile(void)
{
    FFWININPUT_PTP_AVAILABILITY availability = ff_wininput_ptp_availability();
    FFWININPUT_PTP_DEVICE* device = NULL;
    uint32_t error = 0;
    (void)ff_wininput_ptp_create(2, &device, &error);
    ff_wininput_ptp_destroy(device);
    (void)ff_wininput_ptp_lifecycle(1, NULL, &error);
    return availability.abi_version == FARFRAME_WININPUT_SHIM_ABI_VERSION ? 0 : 1;
}
