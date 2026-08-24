#include "farframe/wininput_shim.h"

#include "wininput_shim_internal.hpp"

#include <cstddef>
#include <cstdint>
#include <cstring>
#include <new>
#include <type_traits>
#include <utility>

#if defined(_WIN32)
#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#endif

namespace {

constexpr std::uint32_t kMaximumContacts = 5;
#if defined(_WIN32)
constexpr std::uint32_t kDeviceWidthHimetric = 10'000;
constexpr std::uint32_t kDeviceHeightHimetric = 6'000;
constexpr std::uint32_t kPointerTypeTouchpad = 5;
constexpr std::uint32_t kCreationOptionPhysicalSize = 0x1;
constexpr std::uint32_t kCreationOptionTouchpadGestureOnly = 0x2;
constexpr UINT kSpiGetTouchpadParameters = 0x00AE;
#endif

/*
 * Windows SDK 10.0.26100 does not declare this pre-release API.  Keep the
 * mirror local and integral where possible so a newer SDK cannot silently
 * change the C++ compile-time surface.  The HMONITOR slot is pointer-sized
 * and is represented by void* here for the same ABI reason.
 */
#if defined(_WIN32)
enum class SyntheticDeviceCreationOptionsAbi : ULONG {
    physical_size = 0x1,
    touchpad_gesture_only = 0x2,
};

struct SyntheticDeviceCreationParamsAbi final {
    POINTER_INPUT_TYPE pointer_type;
    ULONG max_count;
    POINTER_FEEDBACK_MODE feedback_mode;
    HMONITOR monitor;
    ULONG device_width;
    ULONG device_height;
    SyntheticDeviceCreationOptionsAbi options;
};
#else
struct SyntheticDeviceCreationParamsAbi final {
    std::uint32_t pointer_type;
    std::uint32_t max_count;
    std::uint32_t feedback_mode;
    void* monitor;
    std::uint32_t device_width;
    std::uint32_t device_height;
    std::uint32_t options;
};
#endif

static_assert(std::is_standard_layout_v<SyntheticDeviceCreationParamsAbi>);
static_assert(
    sizeof(SyntheticDeviceCreationParamsAbi) == (sizeof(void*) == 8 ? 40 : 28));
static_assert(
    offsetof(SyntheticDeviceCreationParamsAbi, monitor) == (sizeof(void*) == 8 ? 16 : 12));

#if defined(_WIN32)
using SyntheticPointerDeviceHandle = void*;
using CreateFunction = SyntheticPointerDeviceHandle(WINAPI*)(
    const SyntheticDeviceCreationParamsAbi*);
using DestroyFunctionWin32 = void(WINAPI*)(SyntheticPointerDeviceHandle);

template <typename Function>
Function load_function(HMODULE module, const char* name) noexcept
{
    const auto address = GetProcAddress(module, name);
    Function function = nullptr;
    static_assert(sizeof(function) == sizeof(address));
    std::memcpy(&function, &address, sizeof(function));
    return function;
}
#endif

} // namespace

namespace farframe::wininput_shim::internal {

DeviceOwner::DeviceOwner(DeviceHandle handle, DestroyFunction destroy) noexcept
    : handle_(handle)
    , destroy_(destroy)
{
}

DeviceOwner::~DeviceOwner() noexcept
{
    reset();
}

DeviceOwner::DeviceOwner(DeviceOwner&& other) noexcept
    : handle_(std::exchange(other.handle_, nullptr))
    , destroy_(std::exchange(other.destroy_, nullptr))
{
}

DeviceOwner& DeviceOwner::operator=(DeviceOwner&& other) noexcept
{
    if (this != &other) {
        reset();
        handle_ = std::exchange(other.handle_, nullptr);
        destroy_ = std::exchange(other.destroy_, nullptr);
    }
    return *this;
}

bool DeviceOwner::valid() const noexcept
{
    return handle_ != nullptr;
}

DeviceHandle DeviceOwner::get() const noexcept
{
    return handle_;
}

void DeviceOwner::reset() noexcept
{
    if (handle_ != nullptr && destroy_ != nullptr) {
        destroy_(handle_);
    }
    handle_ = nullptr;
    destroy_ = nullptr;
}

ApiExports resolved_exports() noexcept
{
#if defined(_WIN32)
    /* The preview API currently requires the per-session touchpad parameter
       surface to be initialized before device creation on the tested build. */
    TOUCHPAD_PARAMETERS_V1 touchpad_parameters{};
    touchpad_parameters.versionNumber = TOUCHPAD_PARAMETERS_VERSION_1;
    (void)SystemParametersInfoW(
        kSpiGetTouchpadParameters,
        sizeof(touchpad_parameters),
        &touchpad_parameters,
        0);

    const auto user32 = GetModuleHandleW(L"user32.dll");
    if (user32 == nullptr) {
        return {};
    }
    const ApiExports exports{
        .user32_loaded = true,
        .create = load_function<CreateFunction>(user32, "CreateSyntheticPointerDevice2") != nullptr,
        .inject = GetProcAddress(user32, "InjectSyntheticPointerInput") != nullptr,
        .inject_action = GetProcAddress(user32, "InjectTouchpadAction") != nullptr,
        .destroy = load_function<DestroyFunctionWin32>(user32, "DestroySyntheticPointerDevice") != nullptr,
    };
    return exports;
#else
    return {};
#endif
}

DeviceOwner create_device(std::uint32_t max_contacts, std::uint32_t& win32_error) noexcept
{
    win32_error = 0;
    if (max_contacts == 0 || max_contacts > kMaximumContacts) {
#if defined(_WIN32)
        win32_error = ERROR_INVALID_PARAMETER;
#else
        win32_error = 87;
#endif
        return {};
    }

#if defined(_WIN32)
    TOUCHPAD_PARAMETERS_V1 touchpad_parameters{};
    touchpad_parameters.versionNumber = TOUCHPAD_PARAMETERS_VERSION_1;
    (void)SystemParametersInfoW(
        kSpiGetTouchpadParameters,
        sizeof(touchpad_parameters),
        &touchpad_parameters,
        0);

    const auto user32 = GetModuleHandleW(L"user32.dll");
    if (user32 == nullptr) {
        win32_error = ERROR_MOD_NOT_FOUND;
        return {};
    }
    const auto create = load_function<CreateFunction>(user32, "CreateSyntheticPointerDevice2");
    const auto destroy = load_function<DestroyFunctionWin32>(user32, "DestroySyntheticPointerDevice");
    if (create == nullptr || destroy == nullptr) {
        win32_error = ERROR_PROC_NOT_FOUND;
        return {};
    }

    const SyntheticDeviceCreationParamsAbi params{
        .pointer_type = static_cast<POINTER_INPUT_TYPE>(kPointerTypeTouchpad),
        .max_count = static_cast<ULONG>(max_contacts),
        .feedback_mode = POINTER_FEEDBACK_NONE,
        .monitor = nullptr,
        .device_width = static_cast<ULONG>(kDeviceWidthHimetric),
        .device_height = static_cast<ULONG>(kDeviceHeightHimetric),
        .options = static_cast<SyntheticDeviceCreationOptionsAbi>(
            kCreationOptionPhysicalSize | kCreationOptionTouchpadGestureOnly),
    };

    SetLastError(ERROR_SUCCESS);
    const auto handle = create(&params);
    if (handle == nullptr) {
        win32_error = GetLastError();
        if (win32_error == ERROR_SUCCESS) {
            win32_error = ERROR_FUNCTION_FAILED;
        }
        return {};
    }

    /* The internal owner stores a C++ noexcept thunk to keep the ABI narrow. */
    struct DestroyThunk final {
        static void call(DeviceHandle raw) noexcept
        {
            const auto api = GetModuleHandleW(L"user32.dll");
            const auto function = api == nullptr
                ? nullptr
                : load_function<DestroyFunctionWin32>(api, "DestroySyntheticPointerDevice");
            if (function != nullptr) {
                function(raw);
            }
        }
    };
    return DeviceOwner(handle, &DestroyThunk::call);
#else
    (void)max_contacts;
    win32_error = 127;
    return {};
#endif
}

} // namespace farframe::wininput_shim::internal

namespace {

using farframe::wininput_shim::internal::ApiExports;
using farframe::wininput_shim::internal::DeviceOwner;
using farframe::wininput_shim::internal::create_device;
using farframe::wininput_shim::internal::resolved_exports;

constexpr std::uint32_t kDefaultMaximumContacts = 2;
constexpr std::uint32_t kMaximumIterations = 10'000;

void set_error(std::uint32_t* target, std::uint32_t value) noexcept
{
    if (target != nullptr) {
        *target = value;
    }
}

} // namespace

struct FFWININPUT_PTP_DEVICE final {
    DeviceOwner owner;
};

namespace {

int32_t create_status(
    std::uint32_t max_contacts,
    FFWININPUT_PTP_DEVICE** out_device,
    std::uint32_t* error) noexcept
{
    if (out_device == nullptr) {
        set_error(error, 87);
        return FFWININPUT_PTP_INVALID_ARGUMENT;
    }
    *out_device = nullptr;
    if (max_contacts == 0 || max_contacts > 5) {
        set_error(error, 87);
        return FFWININPUT_PTP_INVALID_ARGUMENT;
    }

    std::uint32_t error_value = 0;
    auto owner = create_device(max_contacts, error_value);
    if (!owner.valid()) {
        set_error(error, error_value);
        const auto exports = resolved_exports();
        return exports.create && exports.destroy
            ? FFWININPUT_PTP_CREATE_FAILED
            : FFWININPUT_PTP_UNAVAILABLE;
    }

    auto* device = new (std::nothrow) FFWININPUT_PTP_DEVICE;
    if (device == nullptr) {
        owner.reset();
        set_error(error, 8);
        return FFWININPUT_PTP_INTERNAL_ERROR;
    }
    device->owner = std::move(owner);
    *out_device = device;
    set_error(error, 0);
    return FFWININPUT_PTP_OK;
}

} // namespace

extern "C" FFWININPUT_PTP_AVAILABILITY ff_wininput_ptp_availability(void)
{
    try {
        const auto exports = resolved_exports();
        return FFWININPUT_PTP_AVAILABILITY{
            .struct_size = sizeof(FFWININPUT_PTP_AVAILABILITY),
            .abi_version = FARFRAME_WININPUT_SHIM_ABI_VERSION,
            .user32_loaded = static_cast<uint8_t>(exports.user32_loaded),
            .create_synthetic_pointer_device2 = static_cast<uint8_t>(exports.create),
            .inject_synthetic_pointer_input = static_cast<uint8_t>(exports.inject),
            .inject_touchpad_action = static_cast<uint8_t>(exports.inject_action),
            .destroy_synthetic_pointer_device = static_cast<uint8_t>(exports.destroy),
            .reserved = {0, 0, 0},
        };
    } catch (...) {
        return FFWININPUT_PTP_AVAILABILITY{
            .struct_size = sizeof(FFWININPUT_PTP_AVAILABILITY),
            .abi_version = FARFRAME_WININPUT_SHIM_ABI_VERSION,
        };
    }
}

extern "C" int32_t ff_wininput_ptp_create(
    std::uint32_t max_contacts,
    FFWININPUT_PTP_DEVICE** out_device,
    std::uint32_t* win32_error)
{
    try {
        return create_status(max_contacts, out_device, win32_error);
    } catch (...) {
        if (out_device != nullptr) {
            *out_device = nullptr;
        }
        set_error(win32_error, 1);
        return FFWININPUT_PTP_INTERNAL_ERROR;
    }
}

extern "C" void ff_wininput_ptp_destroy(FFWININPUT_PTP_DEVICE* device)
{
    try {
        delete device;
    } catch (...) {
        /* DeviceOwner::reset is noexcept; keep this C ABI defensive. */
    }
}

extern "C" int32_t ff_wininput_ptp_lifecycle(
    std::uint32_t iterations,
    std::uint32_t* completed_iterations,
    std::uint32_t* win32_error)
{
    try {
        set_error(completed_iterations, 0);
        set_error(win32_error, 0);
        if (iterations == 0 || iterations > kMaximumIterations) {
            set_error(win32_error, 87);
            return FFWININPUT_PTP_INVALID_ARGUMENT;
        }
        for (std::uint32_t index = 0; index < iterations; ++index) {
            FFWININPUT_PTP_DEVICE* device = nullptr;
            const auto status = ff_wininput_ptp_create(
                kDefaultMaximumContacts,
                &device,
                win32_error);
            if (status != FFWININPUT_PTP_OK) {
                set_error(completed_iterations, index);
                return status;
            }
            ff_wininput_ptp_destroy(device);
            set_error(completed_iterations, index + 1);
        }
        return FFWININPUT_PTP_OK;
    } catch (...) {
        set_error(win32_error, 1);
        return FFWININPUT_PTP_INTERNAL_ERROR;
    }
}
