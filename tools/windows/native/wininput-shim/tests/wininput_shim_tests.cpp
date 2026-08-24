#include "farframe/wininput_shim.h"

#include "wininput_shim_internal.hpp"

#if defined(NDEBUG)
#undef NDEBUG
#endif
#include <cassert>
#include <cstdint>
#include <utility>

namespace {

using farframe::wininput_shim::internal::DeviceOwner;

std::uint32_t g_destroy_calls = 0;

void fake_destroy(void* handle) noexcept
{
    assert(handle != nullptr);
    ++g_destroy_calls;
}

void test_abi_shape()
{
    const auto availability = ff_wininput_ptp_availability();
    assert(availability.struct_size == sizeof(FFWININPUT_PTP_AVAILABILITY));
    assert(availability.abi_version == FARFRAME_WININPUT_SHIM_ABI_VERSION);
    assert(sizeof(FFWININPUT_PTP_AVAILABILITY) == 16);
}

void test_c_argument_validation()
{
    FFWININPUT_PTP_DEVICE* device = reinterpret_cast<FFWININPUT_PTP_DEVICE*>(1);
    std::uint32_t error = 0;
    assert(ff_wininput_ptp_create(0, &device, &error) == FFWININPUT_PTP_INVALID_ARGUMENT);
    assert(device == nullptr);
    assert(error == 87);

    device = nullptr;
    assert(ff_wininput_ptp_create(6, &device, &error) == FFWININPUT_PTP_INVALID_ARGUMENT);
    assert(device == nullptr);

    assert(ff_wininput_ptp_create(2, nullptr, &error) == FFWININPUT_PTP_INVALID_ARGUMENT);
    assert(ff_wininput_ptp_lifecycle(0, nullptr, &error) == FFWININPUT_PTP_INVALID_ARGUMENT);
    assert(ff_wininput_ptp_lifecycle(10'001, nullptr, &error) == FFWININPUT_PTP_INVALID_ARGUMENT);
    ff_wininput_ptp_destroy(nullptr);
}

void test_raii_and_move()
{
    g_destroy_calls = 0;
    {
        DeviceOwner first(reinterpret_cast<void*>(1), &fake_destroy);
        assert(first.valid());
        DeviceOwner second(std::move(first));
        assert(!first.valid());
        assert(second.valid());

        DeviceOwner third;
        third = std::move(second);
        assert(!second.valid());
        assert(third.valid());
        third.reset();
        assert(!third.valid());
        third.reset();
    }
    assert(g_destroy_calls == 1);

    {
        DeviceOwner first(reinterpret_cast<void*>(2), &fake_destroy);
        DeviceOwner second(reinterpret_cast<void*>(3), &fake_destroy);
        second = std::move(first);
        assert(g_destroy_calls == 2);
    }
    assert(g_destroy_calls == 3);
}

} // namespace

int main()
{
    test_abi_shape();
    test_c_argument_validation();
    test_raii_and_move();
    return 0;
}
