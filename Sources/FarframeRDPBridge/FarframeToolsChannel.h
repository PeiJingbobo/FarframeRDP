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
    FFR_TOOLS_HEADER_BYTES = 16,
    FFR_TOOLS_HELLO_PAYLOAD_BYTES = 16,
    FFR_TOOLS_ACK_PAYLOAD_BYTES = 8,
    FFR_TOOLS_MAX_MESSAGE_BYTES = 256,
    FFR_TOOLS_CAPABILITY_WINDOWS_PRECISION_TOUCHPAD = 1U << 0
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

UINT VCAPITYPE farframe_DVCPluginEntry(IDRDYNVC_ENTRY_POINTS *entryPoints);

PVIRTUALCHANNELENTRY FFRLoadChannelAddinEntry(LPCSTR name,
                                               LPCSTR subsystem,
                                               LPCSTR type,
                                               DWORD flags);

#endif
