#pragma once

#include <cstdint>

namespace farframe::wininput_shim::internal {

using DeviceHandle = void*;
using DestroyFunction = void (*)(DeviceHandle) noexcept;

/* Small move-only owner used by the C ABI and by deterministic RAII tests. */
class DeviceOwner final {
public:
    DeviceOwner() noexcept = default;
    DeviceOwner(DeviceHandle handle, DestroyFunction destroy) noexcept;
    ~DeviceOwner() noexcept;

    DeviceOwner(const DeviceOwner&) = delete;
    DeviceOwner& operator=(const DeviceOwner&) = delete;

    DeviceOwner(DeviceOwner&& other) noexcept;
    DeviceOwner& operator=(DeviceOwner&& other) noexcept;

    [[nodiscard]] bool valid() const noexcept;
    [[nodiscard]] DeviceHandle get() const noexcept;
    void reset() noexcept;

private:
    DeviceHandle handle_ = nullptr;
    DestroyFunction destroy_ = nullptr;
};

struct ApiExports final {
    bool user32_loaded = false;
    bool create = false;
    bool inject = false;
    bool inject_action = false;
    bool destroy = false;
};

[[nodiscard]] ApiExports resolved_exports() noexcept;
[[nodiscard]] DeviceOwner create_device(
    std::uint32_t max_contacts,
    std::uint32_t& win32_error) noexcept;

} // namespace farframe::wininput_shim::internal
