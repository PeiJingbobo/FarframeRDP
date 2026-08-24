#ifndef FARFRAME_WININPUT_SHIM_H
#define FARFRAME_WININPUT_SHIM_H

#include <stdint.h>

#if defined(_WIN32) && defined(FARFRAME_WININPUT_SHIM_BUILD_SHARED)
#define FARFRAME_WININPUT_SHIM_API __declspec(dllexport)
#elif defined(_WIN32) && defined(FARFRAME_WININPUT_SHIM_USE_SHARED)
#define FARFRAME_WININPUT_SHIM_API __declspec(dllimport)
#else
#define FARFRAME_WININPUT_SHIM_API
#endif

#ifdef __cplusplus
extern "C" {
#endif

/*
 * This is an observation-only boundary.  The probe resolves the documented
 * synthetic-pointer entry points and exercises create/destroy.  It does not
 * inject input, register a window, or claim that Windows Precision Touchpad
 * support is available end to end.
 */
#define FARFRAME_WININPUT_SHIM_ABI_VERSION UINT32_C(1)

typedef struct FFWININPUT_PTP_AVAILABILITY {
    uint32_t struct_size;
    uint32_t abi_version;
    uint8_t user32_loaded;
    uint8_t create_synthetic_pointer_device2;
    uint8_t inject_synthetic_pointer_input;
    uint8_t inject_touchpad_action;
    uint8_t destroy_synthetic_pointer_device;
    uint8_t reserved[3];
} FFWININPUT_PTP_AVAILABILITY;

typedef struct FFWININPUT_PTP_DEVICE FFWININPUT_PTP_DEVICE;

/* Stable return values for the C ABI.  Win32 failure detail is out-of-band. */
enum {
    FFWININPUT_PTP_OK = 0,
    FFWININPUT_PTP_INVALID_ARGUMENT = 1,
    FFWININPUT_PTP_UNAVAILABLE = 2,
    FFWININPUT_PTP_CREATE_FAILED = 3,
    FFWININPUT_PTP_INTERNAL_ERROR = 4,
};

/* Returns the currently resolved User32 exports without creating a device. */
FARFRAME_WININPUT_SHIM_API FFWININPUT_PTP_AVAILABILITY
ff_wininput_ptp_availability(void);

/*
 * Creates one synthetic touchpad handle.  max_contacts is bounded by the
 * shim and is intentionally used only to exercise the create ABI.  On
 * success, ownership is transferred to *out_device and must be released with
 * ff_wininput_ptp_destroy.  No C++ exception crosses this boundary.
 */
FARFRAME_WININPUT_SHIM_API int32_t
ff_wininput_ptp_create(
    uint32_t max_contacts,
    FFWININPUT_PTP_DEVICE** out_device,
    uint32_t* win32_error);

/* Releases a device returned by ff_wininput_ptp_create.  NULL is accepted. */
FARFRAME_WININPUT_SHIM_API void
ff_wininput_ptp_destroy(FFWININPUT_PTP_DEVICE* device);

/*
 * Repeats create/destroy without injection.  --yes is a CLI safety gate; the
 * C API itself remains a pure bounded lifecycle operation.
 */
FARFRAME_WININPUT_SHIM_API int32_t
ff_wininput_ptp_lifecycle(
    uint32_t iterations,
    uint32_t* completed_iterations,
    uint32_t* win32_error);

#ifdef __cplusplus
}
#endif

#endif /* FARFRAME_WININPUT_SHIM_H */
