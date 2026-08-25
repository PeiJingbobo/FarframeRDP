#ifndef FARFRAME_TOOLS_CHANNEL_H
#define FARFRAME_TOOLS_CHANNEL_H

#include "FarframeRDPBridgeInternal.h"

#include <freerdp/addin.h>
#include <freerdp/dvc.h>

enum {
    FFR_TOOLS_PROTOCOL_MAJOR = 1,
    FFR_TOOLS_PROTOCOL_MINOR = 0,
    FFR_TOOLS_MESSAGE_HELLO = 1,
    FFR_TOOLS_MESSAGE_HELLO_ACK = 2,
    FFR_TOOLS_MESSAGE_TOUCH_FRAME = 3,
    FFR_TOOLS_HEADER_BYTES = 16,
    FFR_TOOLS_HELLO_PAYLOAD_BYTES = 16,
    FFR_TOOLS_ACK_PAYLOAD_BYTES = 8,
    FFR_TOOLS_TOUCH_FRAME_FIXED_BYTES = 16,
    FFR_TOOLS_TOUCH_CONTACT_BYTES = 6,
    FFR_TOOLS_MAX_MESSAGE_BYTES = 256,
    FFR_TOOLS_CAPABILITY_TOUCH_INJECTION = 1U << 0U,
    FFR_TOOLS_SUPPORTED_CAPABILITIES = FFR_TOOLS_CAPABILITY_TOUCH_INJECTION
};

#define FFR_TOOLS_CHANNEL_NAME "Farframe"

typedef struct FFRToolsHello {
    uint16_t agentVersionMajor;
    uint16_t agentVersionMinor;
    uint16_t agentVersionPatch;
    uint32_t capabilities;
    uint16_t maximumContacts;
} FFRToolsHello;

bool FFRToolsDecodeHello(const uint8_t *bytes,
                         size_t length,
                         FFRToolsHello *hello);

size_t FFRToolsEncodeHelloAck(uint8_t bytes[FFR_TOOLS_HEADER_BYTES +
                                           FFR_TOOLS_ACK_PAYLOAD_BYTES],
                              uint32_t acceptedCapabilities);

size_t FFRToolsEncodeTouchFrame(uint8_t *bytes,
                                size_t capacity,
                                uint64_t generation,
                                FFRTouchPhase phase,
                                uint16_t desktopWidth,
                                uint16_t desktopHeight,
                                const FFRTouchContact *contacts,
                                size_t contactCount);

bool FFRToolsSendTouchFrame(FFRSession *session,
                            const FFRQueuedInput *event);
void FFRToolsReleaseTouches(FFRSession *session);

UINT VCAPITYPE farframe_DVCPluginEntry(IDRDYNVC_ENTRY_POINTS *entryPoints);

PVIRTUALCHANNELENTRY FFRLoadChannelAddinEntry(LPCSTR name,
                                               LPCSTR subsystem,
                                               LPCSTR type,
                                               DWORD flags);

#endif
