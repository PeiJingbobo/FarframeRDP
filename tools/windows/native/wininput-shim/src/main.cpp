#include "farframe/wininput_shim.h"

#include <charconv>
#include <cstdint>
#include <iostream>
#include <string_view>

#if defined(_WIN32)
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <wtsapi32.h>
#endif

namespace {

constexpr int kSuccess = 0;
constexpr int kUsageError = 2;
constexpr int kProbeError = 1;
constexpr std::uint32_t kMaximumIterations = 10'000;

const char* json_boolean(bool value) noexcept
{
    return value ? "true" : "false";
}

struct SessionProbe final {
    const char* type = "unsupported";
    std::uint32_t protocol = 0;
    bool available = false;
};

SessionProbe current_session() noexcept
{
#if defined(_WIN32)
    DWORD session_id = 0;
    if (ProcessIdToSessionId(GetCurrentProcessId(), &session_id) == FALSE) {
        return {"unknown", 0, false};
    }
    LPWSTR buffer = nullptr;
    DWORD bytes = 0;
    if (WTSQuerySessionInformationW(
            WTS_CURRENT_SERVER_HANDLE,
            session_id,
            WTSClientProtocolType,
            &buffer,
            &bytes) == FALSE ||
        buffer == nullptr || bytes < sizeof(USHORT)) {
        if (buffer != nullptr) {
            WTSFreeMemory(buffer);
        }
        return {"unknown", 0, false};
    }
    const auto protocol = static_cast<std::uint32_t>(*reinterpret_cast<const USHORT*>(buffer));
    WTSFreeMemory(buffer);
    if (protocol == 0) {
        return {"console", protocol, true};
    }
    if (protocol == 2) {
        return {"rdp", protocol, true};
    }
    return {"other", protocol, true};
#else
    return {};
#endif
}

bool parse_u32(std::string_view text, std::uint32_t& value) noexcept
{
    if (text.empty()) {
        return false;
    }
    std::uint32_t parsed = 0;
    const auto result = std::from_chars(text.data(), text.data() + text.size(), parsed);
    if (result.ec != std::errc{} || result.ptr != text.data() + text.size()) {
        return false;
    }
    value = parsed;
    return true;
}

void print_usage(std::ostream& stream)
{
    stream
        << "Usage:\n"
        << "  farframe-tools-ptp.exe status\n"
        << "  farframe-tools-ptp.exe lifecycle --iterations N --yes\n"
        << "  farframe-tools-ptp.exe --help\n";
}

int run_status()
{
    const auto availability = ff_wininput_ptp_availability();
    const auto session = current_session();
    FFWININPUT_PTP_DEVICE* device = nullptr;
    std::uint32_t error = 0;
    const auto create_status = ff_wininput_ptp_create(2, &device, &error);
    const bool created = create_status == FFWININPUT_PTP_OK && device != nullptr;
    if (created) {
        ff_wininput_ptp_destroy(device);
    }

    std::cout
        << "{\n"
        << "  \"schema\": \"farframe.tools.ptp.probe.v1\",\n"
        << "  \"assessment\": \"api_create_destroy_only\",\n"
        << "  \"route\": \"unverified\",\n"
        << "  \"end_to_end_support\": \"not_assessed\",\n"
        << "  \"injection_performed\": false,\n"
        << "  \"session\": {\"available\": " << json_boolean(session.available)
        << ", \"type\": \"" << session.type << "\", \"protocol\": "
        << session.protocol << "},\n"
        << "  \"api\": {\n"
        << "    \"abi_version\": " << availability.abi_version << ",\n"
        << "    \"struct_size\": " << availability.struct_size << ",\n"
        << "    \"user32_loaded\": " << json_boolean(availability.user32_loaded != 0) << ",\n"
        << "    \"CreateSyntheticPointerDevice2\": "
        << json_boolean(availability.create_synthetic_pointer_device2 != 0) << ",\n"
        << "    \"InjectSyntheticPointerInput\": "
        << json_boolean(availability.inject_synthetic_pointer_input != 0) << ",\n"
        << "    \"InjectTouchpadAction\": "
        << json_boolean(availability.inject_touchpad_action != 0) << ",\n"
        << "    \"DestroySyntheticPointerDevice\": "
        << json_boolean(availability.destroy_synthetic_pointer_device != 0) << "\n"
        << "  },\n"
        << "  \"create\": {\n"
        << "    \"attempted\": true,\n"
        << "    \"success\": " << json_boolean(created) << ",\n"
        << "    \"status\": " << create_status << ",\n"
        << "    \"win32_error\": " << error << "\n"
        << "  },\n"
        << "  \"destroy\": {\n"
        << "    \"attempted\": " << json_boolean(created) << ",\n"
        << "    \"performed\": " << json_boolean(created) << "\n"
        << "  }\n"
        << "}\n";

    return created ? kSuccess : kProbeError;
}

int run_lifecycle(int argc, char** argv)
{
    std::uint32_t iterations = 0;
    bool has_iterations = false;
    bool confirmed = false;

    for (int index = 2; index < argc; ++index) {
        const std::string_view argument(argv[index]);
        if (argument == "--yes") {
            if (confirmed) {
                std::cerr << "error: duplicate --yes\n";
                return kUsageError;
            }
            confirmed = true;
            continue;
        }
        if (argument == "--iterations") {
            if (has_iterations || index + 1 >= argc ||
                !parse_u32(argv[++index], iterations)) {
                std::cerr << "error: --iterations requires an unsigned integer\n";
                return kUsageError;
            }
            has_iterations = true;
            continue;
        }
        constexpr std::string_view prefix = "--iterations=";
        if (argument.starts_with(prefix)) {
            if (has_iterations || !parse_u32(argument.substr(prefix.size()), iterations)) {
                std::cerr << "error: --iterations requires an unsigned integer\n";
                return kUsageError;
            }
            has_iterations = true;
            continue;
        }
        if (argument == "--help") {
            print_usage(std::cout);
            return kSuccess;
        }
        std::cerr << "error: unknown lifecycle argument: " << argument << '\n';
        return kUsageError;
    }

    if (!has_iterations || iterations == 0 || iterations > kMaximumIterations || !confirmed) {
        std::cerr << "error: lifecycle requires --iterations 1..10000 and --yes\n";
        return kUsageError;
    }

    std::uint32_t completed = 0;
    std::uint32_t error = 0;
    const auto status = ff_wininput_ptp_lifecycle(iterations, &completed, &error);

    std::cout
        << "{\n"
        << "  \"schema\": \"farframe.tools.ptp.lifecycle.v1\",\n"
        << "  \"assessment\": \"bounded_create_destroy_only\",\n"
        << "  \"end_to_end_support\": \"not_assessed\",\n"
        << "  \"injection_performed\": false,\n"
        << "  \"iterations_requested\": " << iterations << ",\n"
        << "  \"iterations_completed\": " << completed << ",\n"
        << "  \"destroy_calls\": " << completed << ",\n"
        << "  \"status\": " << status << ",\n"
        << "  \"win32_error\": " << error << "\n"
        << "}\n";

    return status == FFWININPUT_PTP_OK ? kSuccess : kProbeError;
}

} // namespace

int main(int argc, char** argv)
{
    if (argc == 2 && std::string_view(argv[1]) == "status") {
        return run_status();
    }
    if (argc >= 2 && std::string_view(argv[1]) == "lifecycle") {
        return run_lifecycle(argc, argv);
    }
    if ((argc == 1) || (argc == 2 && std::string_view(argv[1]) == "--help")) {
        print_usage(std::cout);
        return argc == 1 ? kUsageError : kSuccess;
    }

    std::cerr << "error: expected status or lifecycle\n";
    print_usage(std::cerr);
    return kUsageError;
}
