#include "FarframeToolsChannel.h"

#include <freerdp/client/channels.h>
#include <freerdp/channels/log.h>
#include <winpr/error.h>
#include <winpr/stream.h>

#include <stdlib.h>
#include <string.h>

#define FFR_TOOLS_TAG CHANNELS_TAG("farframe.client")

typedef struct FFRToolsPlugin {
    GENERIC_DYNVC_PLUGIN base;
    FFRSession *session;
} FFRToolsPlugin;

typedef struct FFRToolsChannelCallback {
    GENERIC_CHANNEL_CALLBACK base;
    bool primary;
} FFRToolsChannelCallback;

static uint16_t FFRReadUInt16LE(const uint8_t *bytes)
{
    return (uint16_t)bytes[0] | (uint16_t)((uint16_t)bytes[1] << 8U);
}

static uint32_t FFRReadUInt32LE(const uint8_t *bytes)
{
    return (uint32_t)bytes[0] |
           ((uint32_t)bytes[1] << 8U) |
           ((uint32_t)bytes[2] << 16U) |
           ((uint32_t)bytes[3] << 24U);
}

static void FFRWriteUInt16LE(uint8_t *bytes, uint16_t value)
{
    bytes[0] = (uint8_t)(value & 0xFFU);
    bytes[1] = (uint8_t)((value >> 8U) & 0xFFU);
}

static void FFRWriteUInt32LE(uint8_t *bytes, uint32_t value)
{
    bytes[0] = (uint8_t)(value & 0xFFU);
    bytes[1] = (uint8_t)((value >> 8U) & 0xFFU);
    bytes[2] = (uint8_t)((value >> 16U) & 0xFFU);
    bytes[3] = (uint8_t)((value >> 24U) & 0xFFU);
}

static bool FFRToolsDecodeHeader(const uint8_t *bytes,
                                 size_t length,
                                 uint16_t expectedType,
                                 uint32_t expectedPayloadLength)
{
    static const uint8_t magic[4] = {'F', 'F', 'T', 'L'};
    if (bytes == NULL || length < FFR_TOOLS_HEADER_BYTES ||
        length > FFR_TOOLS_MAX_MESSAGE_BYTES ||
        memcmp(bytes, magic, sizeof(magic)) != 0 ||
        FFRReadUInt16LE(bytes + 4U) != FFR_TOOLS_PROTOCOL_MAJOR ||
        FFRReadUInt16LE(bytes + 6U) > FFR_TOOLS_PROTOCOL_MINOR ||
        FFRReadUInt16LE(bytes + 8U) != expectedType ||
        FFRReadUInt16LE(bytes + 10U) != 0U ||
        FFRReadUInt32LE(bytes + 12U) != expectedPayloadLength) {
        return false;
    }
    return length == FFR_TOOLS_HEADER_BYTES + expectedPayloadLength;
}

bool FFRToolsDecodeHello(const uint8_t *bytes,
                         size_t length,
                         FFRToolsHello *hello)
{
    if (hello == NULL ||
        !FFRToolsDecodeHeader(bytes, length, FFR_TOOLS_MESSAGE_HELLO,
                              FFR_TOOLS_HELLO_PAYLOAD_BYTES)) {
        return false;
    }
    const uint8_t *payload = bytes + FFR_TOOLS_HEADER_BYTES;
    if (FFRReadUInt16LE(payload + 6U) != 0U ||
        FFRReadUInt16LE(payload + 14U) != 0U) {
        return false;
    }
    hello->agentVersionMajor = FFRReadUInt16LE(payload);
    hello->agentVersionMinor = FFRReadUInt16LE(payload + 2U);
    hello->agentVersionPatch = FFRReadUInt16LE(payload + 4U);
    hello->capabilities = FFRReadUInt32LE(payload + 8U);
    hello->maximumContacts = FFRReadUInt16LE(payload + 12U);
    if ((hello->capabilities & ~FFR_TOOLS_CAPABILITY_WINDOWS_PRECISION_TOUCHPAD) != 0U ||
        ((hello->capabilities & FFR_TOOLS_CAPABILITY_WINDOWS_PRECISION_TOUCHPAD) == 0U &&
         hello->maximumContacts != 0U) ||
        hello->maximumContacts > 5U) {
        return false;
    }
    return true;
}

size_t FFRToolsEncodeHelloAck(uint8_t bytes[FFR_TOOLS_HEADER_BYTES +
                                           FFR_TOOLS_ACK_PAYLOAD_BYTES],
                              uint32_t acceptedCapabilities)
{
    if (bytes == NULL ||
        (acceptedCapabilities & ~FFR_TOOLS_CAPABILITY_WINDOWS_PRECISION_TOUCHPAD) != 0U) {
        return 0U;
    }
    memset(bytes, 0, FFR_TOOLS_HEADER_BYTES + FFR_TOOLS_ACK_PAYLOAD_BYTES);
    memcpy(bytes, "FFTL", 4U);
    FFRWriteUInt16LE(bytes + 4U, FFR_TOOLS_PROTOCOL_MAJOR);
    FFRWriteUInt16LE(bytes + 6U, FFR_TOOLS_PROTOCOL_MINOR);
    FFRWriteUInt16LE(bytes + 8U, FFR_TOOLS_MESSAGE_HELLO_ACK);
    FFRWriteUInt32LE(bytes + 12U, FFR_TOOLS_ACK_PAYLOAD_BYTES);
    FFRWriteUInt32LE(bytes + FFR_TOOLS_HEADER_BYTES, acceptedCapabilities);
    return FFR_TOOLS_HEADER_BYTES + FFR_TOOLS_ACK_PAYLOAD_BYTES;
}

static FFRToolsPlugin *FFRToolsPluginFromCallback(
    IWTSVirtualChannelCallback *channelCallback)
{
    if (channelCallback == NULL) {
        return NULL;
    }
    FFRToolsChannelCallback *callback = (FFRToolsChannelCallback *)channelCallback;
    return (FFRToolsPlugin *)callback->base.plugin;
}

static UINT FFRToolsOnOpen(IWTSVirtualChannelCallback *channelCallback)
{
    FFRToolsPlugin *plugin = FFRToolsPluginFromCallback(channelCallback);
    if (plugin == NULL || plugin->session == NULL) {
        return ERROR_INVALID_HANDLE;
    }
    FFRToolsChannelCallback *callback = (FFRToolsChannelCallback *)channelCallback;
    if (plugin->session->toolsChannelCallback != NULL) {
        callback->primary = false;
        return CHANNEL_RC_OK;
    }
    callback->primary = true;
    plugin->session->toolsChannelCallback = channelCallback;
    plugin->session->toolsReady = false;
    FFREmitEvent(plugin->session, FFR_EVENT_TOOLS_CHANNEL_OPENED, FFR_RESULT_OK,
                 FFR_CONNECTION_FAILURE_NONE, 0U, NULL);
    return CHANNEL_RC_OK;
}

static UINT FFRToolsOnDataReceived(IWTSVirtualChannelCallback *channelCallback,
                                   wStream *data)
{
    FFRToolsPlugin *plugin = FFRToolsPluginFromCallback(channelCallback);
    if (plugin == NULL || plugin->session == NULL || data == NULL) {
        return ERROR_INVALID_HANDLE;
    }
    FFRToolsChannelCallback *callback = (FFRToolsChannelCallback *)channelCallback;
    if (!callback->primary ||
        plugin->session->toolsChannelCallback != channelCallback) {
        return CHANNEL_RC_OK;
    }
    if (plugin->session->toolsReady) {
        return ERROR_ALREADY_EXISTS;
    }
    const size_t length = Stream_GetRemainingLength(data);
    const uint8_t *bytes = Stream_ConstPointer(data);
    FFRToolsHello hello = {0};
    if (!FFRToolsDecodeHello(bytes, length, &hello)) {
        return ERROR_INVALID_DATA;
    }

    /* The control channel exists before the outbound PTP pipeline. Never
       negotiate a capability that this client cannot service end to end. */
    const uint32_t acceptedCapabilities = 0U;
    uint8_t response[FFR_TOOLS_HEADER_BYTES + FFR_TOOLS_ACK_PAYLOAD_BYTES] = {0};
    const size_t responseLength =
        FFRToolsEncodeHelloAck(response, acceptedCapabilities);
    if (responseLength == 0U || callback->base.channel == NULL ||
        callback->base.channel->Write == NULL || responseLength > UINT32_MAX) {
        return ERROR_INVALID_HANDLE;
    }
    const UINT result = callback->base.channel->Write(
        callback->base.channel, (ULONG)responseLength, response, NULL);
    if (result != CHANNEL_RC_OK) {
        return result;
    }

    plugin->session->toolsReady = true;
    plugin->session->toolsCapabilities = acceptedCapabilities;
    FFREmitEvent(plugin->session, FFR_EVENT_TOOLS_READY, FFR_RESULT_OK,
                 FFR_CONNECTION_FAILURE_NONE, acceptedCapabilities, NULL);
    return CHANNEL_RC_OK;
}

static UINT FFRToolsOnClose(IWTSVirtualChannelCallback *channelCallback)
{
    FFRToolsPlugin *plugin = FFRToolsPluginFromCallback(channelCallback);
    if (plugin != NULL && plugin->session != NULL &&
        plugin->session->toolsChannelCallback == channelCallback) {
        plugin->session->toolsChannelCallback = NULL;
        plugin->session->toolsReady = false;
        plugin->session->toolsCapabilities = 0U;
        FFREmitEvent(plugin->session, FFR_EVENT_TOOLS_CHANNEL_CLOSED, FFR_RESULT_OK,
                     FFR_CONNECTION_FAILURE_NONE, 0U, NULL);
    }
    free(channelCallback);
    return CHANNEL_RC_OK;
}

static const IWTSVirtualChannelCallback g_toolsChannelCallbacks = {
    FFRToolsOnDataReceived,
    FFRToolsOnOpen,
    FFRToolsOnClose,
    NULL
};

static UINT FFRToolsPluginInitialize(GENERIC_DYNVC_PLUGIN *base,
                                     rdpContext *context,
                                     rdpSettings *settings)
{
    (void)settings;
    if (base == NULL || context == NULL) {
        return ERROR_INVALID_PARAMETER;
    }
    FFRRdpContext *farframeContext = (FFRRdpContext *)context;
    FFRToolsPlugin *plugin = (FFRToolsPlugin *)base;
    plugin->session = farframeContext->session;
    return plugin->session != NULL ? CHANNEL_RC_OK : ERROR_INVALID_HANDLE;
}

static void FFRToolsPluginTerminate(GENERIC_DYNVC_PLUGIN *base)
{
    FFRToolsPlugin *plugin = (FFRToolsPlugin *)base;
    if (plugin == NULL || plugin->session == NULL) {
        return;
    }
    if (plugin->session->toolsChannelCallback != NULL) {
        plugin->session->toolsChannelCallback = NULL;
        plugin->session->toolsReady = false;
        plugin->session->toolsCapabilities = 0U;
        FFREmitEvent(plugin->session, FFR_EVENT_TOOLS_CHANNEL_CLOSED, FFR_RESULT_OK,
                     FFR_CONNECTION_FAILURE_NONE, 0U, NULL);
    }
    plugin->session = NULL;
}

UINT VCAPITYPE farframe_DVCPluginEntry(IDRDYNVC_ENTRY_POINTS *entryPoints)
{
    return freerdp_generic_DVCPluginEntry(
        entryPoints, FFR_TOOLS_TAG, FFR_TOOLS_CHANNEL_NAME,
        sizeof(FFRToolsPlugin), sizeof(FFRToolsChannelCallback),
        &g_toolsChannelCallbacks, FFRToolsPluginInitialize,
        FFRToolsPluginTerminate);
}

PVIRTUALCHANNELENTRY FFRLoadChannelAddinEntry(LPCSTR name,
                                               LPCSTR subsystem,
                                               LPCSTR type,
                                               DWORD flags)
{
    if (name != NULL && strcmp(name, FFR_TOOLS_CHANNEL_NAME) == 0 &&
        (flags & FREERDP_ADDIN_CHANNEL_DYNAMIC) != 0U) {
        return WINPR_FUNC_PTR_CAST(&farframe_DVCPluginEntry, PVIRTUALCHANNELENTRY);
    }
    return freerdp_channels_load_static_addin_entry(name, subsystem, type, flags);
}
