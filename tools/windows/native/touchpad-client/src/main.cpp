#include <windows.h>

#include <array>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <limits>
#include <vector>

namespace {

constexpr std::uint16_t kProtocolMajor = 1;
constexpr std::uint16_t kMessageTouchFrame = 3;
constexpr std::size_t kHeaderBytes = 16;
constexpr std::size_t kFixedPayloadBytes = 16;
constexpr std::size_t kContactBytes = 6;
constexpr std::size_t kMaximumMessageBytes = 256;
constexpr ULONG kDeviceWidth = 10'000;
constexpr ULONG kDeviceHeight = 6'000;
constexpr auto kPointerTypeTouchpad = static_cast<POINTER_INPUT_TYPE>(5);

enum class CreationOptions : ULONG {
    physicalSize = 0x1,
    gestureOnly = 0x2,
};

struct CreationParameters final {
    POINTER_INPUT_TYPE pointerType;
    ULONG maxCount;
    POINTER_FEEDBACK_MODE feedbackMode;
    HMONITOR monitor;
    ULONG deviceWidth;
    ULONG deviceHeight;
    CreationOptions options;
};

static_assert(sizeof(CreationParameters) == (sizeof(void*) == 8 ? 40 : 28));
static_assert(offsetof(CreationParameters, monitor) == (sizeof(void*) == 8 ? 16 : 12));

using DeviceHandle = void*;
using CreateFunction = DeviceHandle(WINAPI*)(const CreationParameters*);
using InjectFunction = BOOL(WINAPI*)(DeviceHandle, const POINTER_TYPE_INFO*, UINT32);
using DestroyFunction = void(WINAPI*)(DeviceHandle);

template <typename Function>
Function load(HMODULE module, const char* name) noexcept
{
    const auto address = GetProcAddress(module, name);
    Function function = nullptr;
    static_assert(sizeof(function) == sizeof(address));
    std::memcpy(&function, &address, sizeof(function));
    return function;
}

std::uint16_t readU16(const std::uint8_t* bytes) noexcept
{
    return static_cast<std::uint16_t>(bytes[0]) |
        static_cast<std::uint16_t>(static_cast<std::uint16_t>(bytes[1]) << 8U);
}

std::uint32_t readU32(const std::uint8_t* bytes) noexcept
{
    return static_cast<std::uint32_t>(bytes[0]) |
        (static_cast<std::uint32_t>(bytes[1]) << 8U) |
        (static_cast<std::uint32_t>(bytes[2]) << 16U) |
        (static_cast<std::uint32_t>(bytes[3]) << 24U);
}

std::uint64_t readU64(const std::uint8_t* bytes) noexcept
{
    return static_cast<std::uint64_t>(readU32(bytes)) |
        (static_cast<std::uint64_t>(readU32(bytes + 4U)) << 32U);
}

enum class ReadResult {
    success,
    endOfStream,
    error,
};

ReadResult readExact(void* target, std::size_t length) noexcept
{
    const auto input = GetStdHandle(STD_INPUT_HANDLE);
    if (input == nullptr || input == INVALID_HANDLE_VALUE) {
        return ReadResult::error;
    }
    auto* bytes = static_cast<std::uint8_t*>(target);
    std::size_t completed = 0;
    while (completed < length) {
        DWORD count = 0;
        const auto remaining = static_cast<DWORD>(length - completed);
        if (ReadFile(input, bytes + completed, remaining, &count, nullptr) == FALSE) {
            const auto error = GetLastError();
            return completed == 0 && error == ERROR_BROKEN_PIPE
                ? ReadResult::endOfStream
                : ReadResult::error;
        }
        if (count == 0U) {
            return completed == 0 ? ReadResult::endOfStream : ReadResult::error;
        }
        completed += count;
    }
    return ReadResult::success;
}

struct Contact final {
    std::uint16_t id;
    std::uint16_t x;
    std::uint16_t y;
};

struct Frame final {
    std::uint64_t generation;
    std::uint16_t phase;
    std::uint16_t width;
    std::uint16_t height;
    std::vector<Contact> contacts;
};

bool decode(const std::vector<std::uint8_t>& bytes, Frame& frame) noexcept
{
    if (bytes.size() < kHeaderBytes + kFixedPayloadBytes ||
        bytes.size() > kMaximumMessageBytes ||
        std::memcmp(bytes.data(), "FFTL", 4) != 0 ||
        readU16(bytes.data() + 4U) != kProtocolMajor ||
        readU16(bytes.data() + 8U) != kMessageTouchFrame ||
        readU16(bytes.data() + 10U) != 0U ||
        readU32(bytes.data() + 12U) != bytes.size() - kHeaderBytes) {
        return false;
    }
    const auto* payload = bytes.data() + kHeaderBytes;
    const auto count = readU16(payload + 10U);
    frame = Frame{
        .generation = readU64(payload),
        .phase = readU16(payload + 8U),
        .width = readU16(payload + 12U),
        .height = readU16(payload + 14U),
    };
    if (frame.generation == 0U || frame.phase < 1U || frame.phase > 4U ||
        count == 0U || count > 2U || frame.width < 2U || frame.height < 2U ||
        bytes.size() != kHeaderBytes + kFixedPayloadBytes + count * kContactBytes) {
        return false;
    }
    std::array<bool, 2> seen{false, false};
    for (std::uint16_t index = 0; index < count; ++index) {
        const auto* source = payload + kFixedPayloadBytes + index * kContactBytes;
        Contact contact{readU16(source), readU16(source + 2U), readU16(source + 4U)};
        if (contact.id >= seen.size() || seen[contact.id] ||
            contact.x >= frame.width || contact.y >= frame.height) {
            return false;
        }
        seen[contact.id] = true;
        frame.contacts.push_back(contact);
    }
    return true;
}

LONG scale(std::uint16_t value, std::uint16_t sourceSize, ULONG targetSize) noexcept
{
    return static_cast<LONG>(
        (static_cast<std::uint64_t>(value) * (targetSize - 1U)) / (sourceSize - 1U));
}

class Injector final {
public:
    bool initialize() noexcept
    {
        TOUCHPAD_PARAMETERS_V1 parameters{};
        parameters.versionNumber = TOUCHPAD_PARAMETERS_VERSION_1;
        (void)SystemParametersInfoW(0x00AE, sizeof(parameters), &parameters, 0);
        const auto module = GetModuleHandleW(L"user32.dll");
        create_ = module == nullptr ? nullptr : load<CreateFunction>(module, "CreateSyntheticPointerDevice2");
        inject_ = module == nullptr ? nullptr : load<InjectFunction>(module, "InjectSyntheticPointerInput");
        destroy_ = module == nullptr ? nullptr : load<DestroyFunction>(module, "DestroySyntheticPointerDevice");
        if (create_ == nullptr || inject_ == nullptr || destroy_ == nullptr) {
            return false;
        }
        const CreationParameters creation{
            .pointerType = kPointerTypeTouchpad,
            .maxCount = 2,
            .feedbackMode = POINTER_FEEDBACK_NONE,
            .monitor = nullptr,
            .deviceWidth = kDeviceWidth,
            .deviceHeight = kDeviceHeight,
            .options = static_cast<CreationOptions>(
                static_cast<ULONG>(CreationOptions::physicalSize) |
                static_cast<ULONG>(CreationOptions::gestureOnly)),
        };
        device_ = create_(&creation);
        return device_ != nullptr;
    }

    ~Injector() noexcept
    {
        cancel();
        if (device_ != nullptr && destroy_ != nullptr) {
            destroy_(device_);
        }
    }

    bool submit(const Frame& frame) noexcept
    {
        const bool starts = frame.phase == 1U;
        const bool continues = frame.phase == 2U;
        const bool terminates = frame.phase == 3U || frame.phase == 4U;
        if ((starts && active_) || (!starts && !active_) ||
            (active_ && frame.generation != generation_)) {
            return false;
        }
        std::vector<POINTER_TYPE_INFO> infos(frame.contacts.size());
        for (std::size_t index = 0; index < frame.contacts.size(); ++index) {
            auto& info = infos[index];
            info.type = kPointerTypeTouchpad;
            auto& pointer = info.touchInfo.pointerInfo;
            pointer.pointerType = kPointerTypeTouchpad;
            pointer.pointerId = frame.contacts[index].id;
            pointer.ptHimetricLocation.x = scale(frame.contacts[index].x, frame.width, kDeviceWidth);
            pointer.ptHimetricLocation.y = scale(frame.contacts[index].y, frame.height, kDeviceHeight);
            if (starts || continues) {
                pointer.pointerFlags = static_cast<POINTER_FLAGS>(
                    POINTER_FLAG_CONFIDENCE | POINTER_FLAG_INRANGE | POINTER_FLAG_INCONTACT);
            } else if (frame.phase == 4U) {
                pointer.pointerFlags = static_cast<POINTER_FLAGS>(
                    POINTER_FLAG_CANCELED | POINTER_FLAG_UP);
            }
        }
        if (inject_(device_, infos.data(), static_cast<UINT32>(infos.size())) == FALSE) {
            return false;
        }
        active_ = !terminates;
        generation_ = active_ ? frame.generation : 0U;
        lastInfos_ = active_ ? infos : std::vector<POINTER_TYPE_INFO>{};
        return true;
    }

private:
    void cancel() noexcept
    {
        if (!active_ || inject_ == nullptr || device_ == nullptr) {
            return;
        }
        for (auto& info : lastInfos_) {
            info.touchInfo.pointerInfo.pointerFlags = static_cast<POINTER_FLAGS>(
                POINTER_FLAG_CANCELED | POINTER_FLAG_UP);
        }
        (void)inject_(device_, lastInfos_.data(), static_cast<UINT32>(lastInfos_.size()));
        active_ = false;
        generation_ = 0U;
        lastInfos_.clear();
    }

    CreateFunction create_ = nullptr;
    InjectFunction inject_ = nullptr;
    DestroyFunction destroy_ = nullptr;
    DeviceHandle device_ = nullptr;
    bool active_ = false;
    std::uint64_t generation_ = 0;
    std::vector<POINTER_TYPE_INFO> lastInfos_;
};

} // namespace

int WINAPI wWinMain(HINSTANCE, HINSTANCE, PWSTR, int)
{
    Injector injector;
    if (!injector.initialize()) {
        return 3;
    }
    for (;;) {
        std::uint32_t length = 0;
        const auto lengthResult = readExact(&length, sizeof(length));
        if (lengthResult != ReadResult::success) {
            return lengthResult == ReadResult::endOfStream ? 0 : 4;
        }
        if (length == 0U || length > kMaximumMessageBytes) {
            return 5;
        }
        std::vector<std::uint8_t> bytes(length);
        if (readExact(bytes.data(), bytes.size()) != ReadResult::success) {
            return 6;
        }
        Frame frame{};
        if (!decode(bytes, frame) || !injector.submit(frame)) {
            return 7;
        }
    }
}
