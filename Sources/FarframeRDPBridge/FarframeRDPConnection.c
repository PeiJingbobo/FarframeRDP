#include "FarframeRDPBridgeInternal.h"
#include "FarframeToolsChannel.h"

#include <freerdp/client/cmdline.h>
#include <freerdp/channels/cliprdr.h>
#include <freerdp/channels/audin.h>
#include <freerdp/channels/disp.h>
#include <freerdp/channels/rdpsnd.h>
#include <freerdp/channels/rdpei.h>
#include <freerdp/error.h>
#include <freerdp/input.h>
#include <freerdp/client/rail.h>
#include <freerdp/rail.h>
#include <freerdp/scancode.h>
#include <freerdp/settings.h>
#include <freerdp/settings_types.h>
#include <winpr/error.h>
#include <winpr/input.h>
#include <winpr/synch.h>

#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#ifndef E_PROXY_RAP_ACCESSDENIED
#define E_PROXY_RAP_ACCESSDENIED 0x800759DAU
#endif
#ifndef E_PROXY_NAP_ACCESSDENIED
#define E_PROXY_NAP_ACCESSDENIED 0x800759DBU
#endif
#ifndef E_PROXY_QUARANTINE_ACCESSDENIED
#define E_PROXY_QUARANTINE_ACCESSDENIED 0x800759EDU
#endif
#ifndef E_PROXY_COOKIE_AUTHENTICATION_ACCESS_DENIED
#define E_PROXY_COOKIE_AUTHENTICATION_ACCESS_DENIED 0x800759F8U
#endif
#ifndef E_PROXY_REAUTH_AUTHN_FAILED
#define E_PROXY_REAUTH_AUTHN_FAILED 0x000059FAU
#endif

enum {
    FFR_MAX_HOSTNAME_LENGTH = 255,
    FFR_MAX_USERNAME_LENGTH = 512,
    FFR_MAX_DOMAIN_LENGTH = 512,
    FFR_MAX_PASSWORD_LENGTH = 4096,
    FFR_MAX_CERTIFICATE_STORE_PATH_LENGTH = 4096,
    FFR_MAX_MICROPHONE_DEVICE_NAME_LENGTH = 512,
    FFR_MAX_REDIRECTED_DIRECTORY_PATH_LENGTH = 4096,
    FFR_MAX_GATEWAY_HOSTNAME_LENGTH = 255,
    FFR_MAX_GATEWAY_USERNAME_LENGTH = 512,
    FFR_MAX_GATEWAY_DOMAIN_LENGTH = 512,
    FFR_MAX_GATEWAY_PASSWORD_LENGTH = 4096,
    FFR_MAX_REMOTE_APP_FIELD_LENGTH = 4096,
    FFR_MAX_EVENT_HANDLES = 64
};

static bool FFRStringIsValid(const char *value, size_t maximumLength, bool allowEmpty)
{
    if (value == NULL) {
        return false;
    }
    const size_t length = strnlen(value, maximumLength + 1U);
    return length <= maximumLength && (allowEmpty || length > 0U);
}

static bool FFROptionalStringIsValid(const char *value, size_t maximumLength)
{
    if (value == NULL) {
        return true;
    }
    return FFRStringIsValid(value, maximumLength, false);
}

static bool FFROptionalPossiblyEmptyStringIsValid(const char *value,
                                                  size_t maximumLength)
{
    if (value == NULL) {
        return true;
    }
    return FFRStringIsValid(value, maximumLength, true);
}

static bool FFRResolveExistingDirectory(const char *path,
                                        char resolvedPath[PATH_MAX])
{
    if (path == NULL) {
        return true;
    }
    if (realpath(path, resolvedPath) == NULL) {
        return false;
    }
    struct stat info;
    if (stat(resolvedPath, &info) != 0) {
        return false;
    }
    return S_ISDIR(info.st_mode);
}

static bool FFRAddStaticChannel(rdpSettings *settings, const char *channelName)
{
    const char *params[] = { channelName };
    return freerdp_client_add_static_channel(settings, 1U, params);
}

static bool FFRAddDynamicChannel(rdpSettings *settings, const char *channelName)
{
    const char *params[] = { channelName };
    return freerdp_client_add_dynamic_channel(settings, 1U, params);
}

static bool FFRAddAudinChannel(rdpSettings *settings, const char *deviceName)
{
    if (deviceName != NULL && deviceName[0] != '\0') {
        const char *params[] = { AUDIN_CHANNEL_NAME, "sys:mac", deviceName };
        char deviceArgument[FFR_MAX_MICROPHONE_DEVICE_NAME_LENGTH + 5U] = {0};
        if (snprintf(deviceArgument, sizeof(deviceArgument), "dev:%s", deviceName) < 0) {
            return false;
        }
        params[2] = deviceArgument;
        return freerdp_client_add_dynamic_channel(settings, 3U, params);
    }
    const char *params[] = { AUDIN_CHANNEL_NAME, "sys:mac" };
    return freerdp_client_add_dynamic_channel(settings, 2U, params);
}

static BOOL FFRLoadChannels(freerdp *instance)
{
    if (instance == NULL || instance->context == NULL ||
        instance->context->channels == NULL || instance->context->settings == NULL) {
        return FALSE;
    }
    return freerdp_client_load_addins(instance->context->channels,
                                      instance->context->settings);
}

static FFRSecurityProtocol FFRMapSecurityProtocol(uint32_t selected)
{
    switch (selected) {
    case 0x00000000U:
        return FFR_SECURITY_PROTOCOL_RDP;
    case 0x00000001U:
        return FFR_SECURITY_PROTOCOL_TLS;
    case 0x00000002U:
    case 0x00000008U:
        return FFR_SECURITY_PROTOCOL_NLA;
    case 0x00000004U:
        return FFR_SECURITY_PROTOCOL_RDSTLS;
    default:
        return FFR_SECURITY_PROTOCOL_UNKNOWN;
    }
}

FFRConnectionFailure FFRMapConnectionFailure(uint32_t error)
{
    switch (error) {
    case FREERDP_ERROR_DNS_ERROR:
    case FREERDP_ERROR_DNS_NAME_NOT_FOUND:
        return FFR_CONNECTION_FAILURE_DNS;
    case FREERDP_ERROR_CONNECT_FAILED:
    case FREERDP_ERROR_CONNECT_TRANSPORT_FAILED:
        return FFR_CONNECTION_FAILURE_NETWORK;
    case FREERDP_ERROR_TLS_CONNECT_FAILED:
        return FFR_CONNECTION_FAILURE_TLS;
    case FREERDP_ERROR_SECURITY_NEGO_CONNECT_FAILED:
        return FFR_CONNECTION_FAILURE_SECURITY_NEGOTIATION;
    case RPC_S_INVALID_AUTH_IDENTITY:
    case E_PROXY_REAUTH_AUTHN_FAILED:
    case E_PROXY_COOKIE_AUTHENTICATION_ACCESS_DENIED:
        return FFR_CONNECTION_FAILURE_GATEWAY_AUTHENTICATION;
    case RPC_S_PROXY_ACCESS_DENIED:
    case E_PROXY_RAP_ACCESSDENIED:
    case E_PROXY_NAP_ACCESSDENIED:
    case E_PROXY_QUARANTINE_ACCESSDENIED:
        return FFR_CONNECTION_FAILURE_GATEWAY_ACCESS_DENIED;
    case FREERDP_ERROR_AUTHENTICATION_FAILED:
    case FREERDP_ERROR_CONNECT_LOGON_FAILURE:
    case FREERDP_ERROR_CONNECT_WRONG_PASSWORD:
    case FREERDP_ERROR_CONNECT_NO_OR_MISSING_CREDENTIALS:
    case FREERDP_ERROR_CONNECT_PASSWORD_EXPIRED:
    case FREERDP_ERROR_CONNECT_PASSWORD_CERTAINLY_EXPIRED:
    case FREERDP_ERROR_CONNECT_PASSWORD_MUST_CHANGE:
    case FREERDP_ERROR_CONNECT_ACCOUNT_DISABLED:
    case FREERDP_ERROR_CONNECT_ACCOUNT_RESTRICTION:
    case FREERDP_ERROR_CONNECT_ACCOUNT_LOCKED_OUT:
    case FREERDP_ERROR_CONNECT_ACCOUNT_EXPIRED:
        return FFR_CONNECTION_FAILURE_AUTHENTICATION;
    case FREERDP_ERROR_INSUFFICIENT_PRIVILEGES:
    case FREERDP_ERROR_CONNECT_ACCESS_DENIED:
    case FREERDP_ERROR_CONNECT_LOGON_TYPE_NOT_GRANTED:
        return FFR_CONNECTION_FAILURE_SERVER_REFUSED;
    case MAKE_FREERDP_ERROR(ERRINFO, ERRINFO_REMOTEAPP_NOT_ENABLED):
        return FFR_CONNECTION_FAILURE_REMOTE_APP;
    case FREERDP_ERROR_CONNECT_CANCELLED:
        return FFR_CONNECTION_FAILURE_CANCELLED;
    default:
        return FFR_CONNECTION_FAILURE_PROTOCOL;
    }
}

static bool FFRConnectionEndedNormally(uint32_t error)
{
    switch (error) {
    case FREERDP_ERROR_SUCCESS:
    case FREERDP_ERROR_RPC_INITIATED_LOGOFF:
    case FREERDP_ERROR_RPC_INITIATED_DISCONNECT_BY_USER:
    case FREERDP_ERROR_LOGOFF_BY_USER:
        return true;
    default:
        return false;
    }
}

FFRConnectionFailure FFRMapConnectionFailureForState(uint32_t error,
                                                      CONNECTION_STATE state)
{
    /* FreeRDP can report rejected CredSSP credentials as a transport error. */
    if (error == FREERDP_ERROR_CONNECT_TRANSPORT_FAILED &&
        state == CONNECTION_STATE_NLA) {
        return FFR_CONNECTION_FAILURE_AUTHENTICATION;
    }
    return FFRMapConnectionFailure(error);
}

static uint32_t FFRRemoteAppNativeError(const FFRSession *session)
{
    const uint32_t executionResult = (uint32_t)atomic_load_explicit(
        &session->remoteAppExecutionResult, memory_order_acquire);
    if (executionResult != 0U) {
        return executionResult;
    }
    const uint32_t rawResult = (uint32_t)atomic_load_explicit(
        &session->remoteAppRawResult, memory_order_acquire);
    return rawResult;
}

static void FFRRecordRemoteAppFailure(FFRSession *session,
                                      uint32_t executionResult,
                                      uint32_t rawResult)
{
    if (session == NULL) {
        return;
    }
    atomic_store_explicit(&session->remoteAppExecutionResult, executionResult,
                          memory_order_release);
    atomic_store_explicit(&session->remoteAppRawResult, rawResult,
                          memory_order_release);
    atomic_store_explicit(&session->remoteAppExecutionFailed, true,
                          memory_order_release);
}

static UINT FFRRemoteAppServerExecuteResult(
    RailClientContext *rail,
    const RAIL_EXEC_RESULT_ORDER *executionResult)
{
    if (rail == NULL || rail->custom == NULL || executionResult == NULL) {
        return ERROR_INVALID_PARAMETER;
    }
    FFRSession *session = (FFRSession *)rail->custom;
    if (executionResult->execResult != RAIL_EXEC_S_OK) {
        FFRRecordRemoteAppFailure(session, executionResult->execResult,
                                  executionResult->rawResult);
        FFREmitEvent(session, FFR_EVENT_REMOTE_APP_EXECUTION_FAILED,
                     FFR_RESULT_OK,
                     FFR_CONNECTION_FAILURE_REMOTE_APP,
                     executionResult->execResult, NULL);
    }
    return CHANNEL_RC_OK;
}

static UINT FFRSendRemoteAppLaunch(FFRSession *session)
{
    if (session == NULL || session->rail == NULL || session->instance == NULL ||
        session->instance->context == NULL ||
        session->instance->context->settings == NULL) {
        return ERROR_INVALID_PARAMETER;
    }
    RailClientContext *rail = session->rail;
    rdpSettings *settings = session->instance->context->settings;

    RAIL_CLIENT_STATUS_ORDER status = {
        .flags = freerdp_settings_get_uint32(settings,
                                             FreeRDP_RemoteAppFeatureFlags),
    };
    if (freerdp_settings_get_bool(settings, FreeRDP_AutoReconnectionEnabled)) {
        status.flags |= TS_RAIL_CLIENTSTATUS_AUTORECONNECT;
    } else {
        status.flags &= ~TS_RAIL_CLIENTSTATUS_AUTORECONNECT;
    }
    UINT result = rail->ClientInformation(rail, &status);
    if (result != CHANNEL_RC_OK) {
        return result;
    }

    const RAIL_SYSPARAM_ORDER parameters = {
        .params = SPI_MASK_SET_HIGH_CONTRAST | SPI_MASK_SET_MOUSE_BUTTON_SWAP |
                  SPI_MASK_SET_KEYBOARD_PREF | SPI_MASK_SET_DRAG_FULL_WINDOWS |
                  SPI_MASK_SET_KEYBOARD_CUES | SPI_MASK_SET_WORK_AREA,
        .highContrast.flags = 0x7EU,
        .workArea.right = (UINT16)freerdp_settings_get_uint32(
            settings, FreeRDP_DesktopWidth),
        .workArea.bottom = (UINT16)freerdp_settings_get_uint32(
            settings, FreeRDP_DesktopHeight),
    };
    result = rail->ClientSystemParam(rail, &parameters);
    if (result != CHANNEL_RC_OK) {
        return result;
    }

    const RAIL_EXEC_ORDER execution = {
        .RemoteApplicationProgram = freerdp_settings_get_string(
            settings, FreeRDP_RemoteApplicationProgram),
        .RemoteApplicationWorkingDir = freerdp_settings_get_string(
            settings, FreeRDP_RemoteApplicationWorkingDir),
        .RemoteApplicationArguments = freerdp_settings_get_string(
            settings, FreeRDP_RemoteApplicationCmdLine),
    };
    return rail->ClientExecute(rail, &execution);
}

static bool FFRStartRemoteAppIfReady(FFRSession *session)
{
    if (session == NULL || !session->remoteAppConfigured ||
        !session->remoteAppActivationCompleted || session->rail == NULL ||
        session->remoteAppLaunchRequested) {
        return session != NULL;
    }

    session->remoteAppLaunchRequested = true;
    const UINT result = FFRSendRemoteAppLaunch(session);
    if (result != CHANNEL_RC_OK) {
        session->remoteAppLaunchRequested = false;
        FFRRecordRemoteAppFailure(session, result, 0U);
        return false;
    }
    return true;
}

bool FFRRemoteAppAttach(FFRSession *session, RailClientContext *rail)
{
    if (session == NULL || rail == NULL || !session->remoteAppConfigured ||
        rail->ClientInformation == NULL || rail->ClientSystemParam == NULL ||
        rail->ClientExecute == NULL) {
        return false;
    }
    session->rail = rail;
    rail->custom = session;
    rail->ServerExecuteResult = FFRRemoteAppServerExecuteResult;
    return FFRStartRemoteAppIfReady(session);
}

void FFRRemoteAppDetach(FFRSession *session, RailClientContext *rail)
{
    if (session == NULL || session->rail == NULL ||
        (rail != NULL && session->rail != rail)) {
        return;
    }
    session->rail->custom = NULL;
    session->rail->ServerExecuteResult = NULL;
    session->rail = NULL;
}

bool FFRRemoteAppActivate(FFRSession *session)
{
    if (session == NULL || !session->remoteAppConfigured) {
        return false;
    }
    session->remoteAppActivationCompleted = true;
    return FFRStartRemoteAppIfReady(session);
}

BOOL FFRRemoteAppMonitoredDesktop(
    rdpContext *context,
    const WINDOW_ORDER_INFO *orderInfo,
    const MONITORED_DESKTOP_ORDER *monitoredDesktop)
{
    (void)monitoredDesktop;
    if (context == NULL || orderInfo == NULL) {
        return FALSE;
    }
    if ((orderInfo->fieldFlags & WINDOW_ORDER_FIELD_DESKTOP_ARC_COMPLETED) == 0U) {
        return TRUE;
    }
    FFRRdpContext *farframeContext = (FFRRdpContext *)context;
    return FFRRemoteAppActivate(farframeContext->session) ? TRUE : FALSE;
}

BOOL FFRRemoteAppNonMonitoredDesktop(rdpContext *context,
                                     const WINDOW_ORDER_INFO *orderInfo)
{
    return context != NULL && orderInfo != NULL;
}

static bool FFRSetIdentity(rdpSettings *settings,
                           FreeRDP_Settings_Keys_String usernameKey,
                           FreeRDP_Settings_Keys_String domainKey,
                           const char *username,
                           const char *domain)
{
    if (domain[0] != '\0' || strchr(username, '\\') == NULL) {
        return freerdp_settings_set_string(settings, usernameKey, username) &&
               freerdp_settings_set_string(settings, domainKey, domain);
    }

    char *parsedUsername = NULL;
    char *parsedDomain = NULL;
    const BOOL parsed = freerdp_parse_username(username, &parsedUsername, &parsedDomain);
    const bool updated = parsed && parsedUsername != NULL && parsedDomain != NULL &&
        freerdp_settings_set_string(settings, usernameKey, parsedUsername) &&
        freerdp_settings_set_string(settings, domainKey, parsedDomain);
    free(parsedUsername);
    free(parsedDomain);
    return updated;
}

static DWORD FFRWaitForCertificateDecision(FFRSession *session,
                                           const FFRCertificateInfo *certificate)
{
    if (pthread_mutex_lock(&session->decisionMutex) != 0) {
        return (DWORD)FFR_CERTIFICATE_REJECT;
    }
    session->waitingForCertificate = true;
    session->certificateDecisionReady = false;
    session->certificateDecision = FFR_CERTIFICATE_REJECT;
    pthread_mutex_unlock(&session->decisionMutex);

    FFREmitEvent(session, FFR_EVENT_AUTHENTICATING, FFR_RESULT_OK,
                 FFR_CONNECTION_FAILURE_NONE, 0U, NULL);
    FFREmitEvent(session, FFR_EVENT_CERTIFICATE_REQUESTED, FFR_RESULT_OK,
                 FFR_CONNECTION_FAILURE_NONE, 0U, certificate);

    if (pthread_mutex_lock(&session->decisionMutex) != 0) {
        return (DWORD)FFR_CERTIFICATE_REJECT;
    }
    while (!session->certificateDecisionReady &&
           !atomic_load_explicit(&session->cancellationRequested, memory_order_acquire)) {
        if (pthread_cond_wait(&session->decisionCondition, &session->decisionMutex) != 0) {
            break;
        }
    }

    const FFRCertificateDecision decision =
        session->certificateDecisionReady ? session->certificateDecision : FFR_CERTIFICATE_REJECT;
    session->waitingForCertificate = false;
    session->certificateDecisionReady = false;
    pthread_mutex_unlock(&session->decisionMutex);

    if (decision == FFR_CERTIFICATE_REJECT) {
        session->certificateRejected = true;
    }
    return (DWORD)decision;
}

static DWORD FFRVerifyCertificate(freerdp *instance,
                                  const char *host,
                                  UINT16 port,
                                  const char *commonName,
                                  const char *subject,
                                  const char *issuer,
                                  const char *fingerprint,
                                  DWORD flags)
{
    FFRSession *session = FFRSessionFromInstance(instance);
    if (session == NULL) {
        return (DWORD)FFR_CERTIFICATE_REJECT;
    }

    const FFRCertificateInfo certificate = {
        .hostname = host,
        .port = port,
        .commonName = commonName,
        .subject = subject,
        .issuer = issuer,
        .fingerprint = fingerprint,
        .oldSubject = NULL,
        .oldIssuer = NULL,
        .oldFingerprint = NULL,
        .hostnameMismatch = (flags & VERIFY_CERT_FLAG_MISMATCH) != 0U,
        .changed = false,
    };
    return FFRWaitForCertificateDecision(session, &certificate);
}

static DWORD FFRVerifyChangedCertificate(freerdp *instance,
                                         const char *host,
                                         UINT16 port,
                                         const char *commonName,
                                         const char *subject,
                                         const char *issuer,
                                         const char *newFingerprint,
                                         const char *oldSubject,
                                         const char *oldIssuer,
                                         const char *oldFingerprint,
                                         DWORD flags)
{
    FFRSession *session = FFRSessionFromInstance(instance);
    if (session == NULL) {
        return (DWORD)FFR_CERTIFICATE_REJECT;
    }
    session->certificateWasChanged = true;

    const FFRCertificateInfo certificate = {
        .hostname = host,
        .port = port,
        .commonName = commonName,
        .subject = subject,
        .issuer = issuer,
        .fingerprint = newFingerprint,
        .oldSubject = oldSubject,
        .oldIssuer = oldIssuer,
        .oldFingerprint = oldFingerprint,
        .hostnameMismatch = (flags & VERIFY_CERT_FLAG_MISMATCH) != 0U,
        .changed = true,
    };
    return FFRWaitForCertificateDecision(session, &certificate);
}

static BOOL FFRAuthenticate(freerdp *instance,
                            char **username,
                            char **password,
                            char **domain,
                            rdp_auth_reason reason)
{
    (void)reason;
    FFRSession *session = FFRSessionFromInstance(instance);
    if (session == NULL || username == NULL || password == NULL || domain == NULL) {
        return FALSE;
    }

    FFREmitEvent(session, FFR_EVENT_AUTHENTICATING, FFR_RESULT_OK,
                 FFR_CONNECTION_FAILURE_NONE, 0U, NULL);

    /* Permit the original values, including an intentional empty password,
       once. A second callback means those credentials were rejected. */
    session->authenticationCallbacks += 1U;
    return session->authenticationCallbacks == 1U && *username != NULL &&
           *password != NULL && *domain != NULL;
}

static FFRResult FFREnqueueInput(FFRSession *session,
                                 const FFRQueuedInput *events,
                                 size_t count,
                                 bool replacesPendingInput)
{
    if (session == NULL || events == NULL || count == 0U ||
        count > FFR_INPUT_QUEUE_CAPACITY) {
        return FFR_RESULT_INVALID_ARGUMENT;
    }
    if (!atomic_load_explicit(&session->inputEnabled, memory_order_acquire)) {
        return FFR_RESULT_INVALID_STATE;
    }
    if (pthread_mutex_lock(&session->inputMutex) != 0) {
        return FFR_RESULT_INVALID_STATE;
    }
    if (!atomic_load_explicit(&session->inputEnabled, memory_order_acquire)) {
        pthread_mutex_unlock(&session->inputMutex);
        return FFR_RESULT_INVALID_STATE;
    }

    if (replacesPendingInput) {
        session->inputQueueHead = 0U;
        session->inputQueueCount = 0U;
    }

    bool canCoalesceTouchUpdate = false;
    if (count == 1U && events[0].type == FFR_QUEUED_INPUT_TOUCH &&
        events[0].touchPhase == FFR_TOUCH_PHASE_UPDATE &&
        session->inputQueueCount > 0U) {
        const size_t tail = (session->inputQueueHead + session->inputQueueCount - 1U) %
                            FFR_INPUT_QUEUE_CAPACITY;
        const FFRQueuedInput *pending = &session->inputQueue[tail];
        canCoalesceTouchUpdate = pending->type == FFR_QUEUED_INPUT_TOUCH &&
            pending->touchPhase == FFR_TOUCH_PHASE_UPDATE &&
            pending->touchGeneration == events[0].touchGeneration;
    }
    if (count > FFR_INPUT_QUEUE_CAPACITY - session->inputQueueCount &&
        !canCoalesceTouchUpdate) {
        pthread_mutex_unlock(&session->inputMutex);
        return FFR_RESULT_INPUT_QUEUE_FULL;
    }

    for (size_t index = 0U; index < count; index += 1U) {
        const FFRQueuedInput *event = &events[index];
        if (event->type == FFR_QUEUED_INPUT_POINTER_MOVE &&
            session->inputQueueCount > 0U) {
            const size_t tail = (session->inputQueueHead + session->inputQueueCount - 1U) %
                                FFR_INPUT_QUEUE_CAPACITY;
            if (session->inputQueue[tail].type == FFR_QUEUED_INPUT_POINTER_MOVE) {
                session->inputQueue[tail] = *event;
                continue;
            }
        }
        if (event->type == FFR_QUEUED_INPUT_TOUCH &&
            event->touchPhase == FFR_TOUCH_PHASE_UPDATE &&
            session->inputQueueCount > 0U) {
            const size_t tail = (session->inputQueueHead + session->inputQueueCount - 1U) %
                                FFR_INPUT_QUEUE_CAPACITY;
            FFRQueuedInput *pending = &session->inputQueue[tail];
            if (pending->type == FFR_QUEUED_INPUT_TOUCH &&
                pending->touchPhase == FFR_TOUCH_PHASE_UPDATE &&
                pending->touchGeneration == event->touchGeneration) {
                for (size_t incoming = 0U;
                     incoming < event->touchContactCount;
                     incoming += 1U) {
                    const FFRTouchContact contact = event->touchContacts[incoming];
                    bool replaced = false;
                    for (size_t existing = 0U;
                         existing < pending->touchContactCount;
                         existing += 1U) {
                        if (pending->touchContacts[existing].id == contact.id) {
                            pending->touchContacts[existing] = contact;
                            replaced = true;
                            break;
                        }
                    }
                    if (!replaced &&
                        pending->touchContactCount < FFR_MAX_TOUCH_CONTACTS) {
                        pending->touchContacts[pending->touchContactCount] = contact;
                        pending->touchContactCount += 1U;
                    }
                }
                continue;
            }
        }
        const size_t tail = (session->inputQueueHead + session->inputQueueCount) %
                            FFR_INPUT_QUEUE_CAPACITY;
        session->inputQueue[tail] = *event;
        session->inputQueueCount += 1U;
    }
    (void)SetEvent(session->inputEvent);
    pthread_mutex_unlock(&session->inputMutex);
    return FFR_RESULT_OK;
}

FFRResult FFRSessionRequestTouchCancellation(FFRSession *session)
{
    if (session == NULL ||
        !atomic_load_explicit(&session->inputEnabled, memory_order_acquire)) {
        return FFR_RESULT_INVALID_STATE;
    }
    if (pthread_mutex_lock(&session->inputMutex) != 0) {
        return FFR_RESULT_INVALID_STATE;
    }
    size_t preserved = 0U;
    for (size_t read = 0U; read < session->inputQueueCount; read += 1U) {
        const size_t source = (session->inputQueueHead + read) %
                              FFR_INPUT_QUEUE_CAPACITY;
        if (session->inputQueue[source].type == FFR_QUEUED_INPUT_TOUCH) {
            continue;
        }
        const size_t destination = (session->inputQueueHead + preserved) %
                                   FFR_INPUT_QUEUE_CAPACITY;
        if (destination != source) {
            session->inputQueue[destination] = session->inputQueue[source];
        }
        preserved += 1U;
    }
    session->inputQueueCount = preserved;
    if (session->inputQueueCount >= FFR_INPUT_QUEUE_CAPACITY) {
        pthread_mutex_unlock(&session->inputMutex);
        /* A full non-touch queue leaves no safe slot for touch cancellation.
           Fall back to the existing emergency release, which replaces pending
           input and is processed by the owner thread. */
        return FFRSessionReleaseAllInput(session);
    }
    const size_t tail = (session->inputQueueHead + session->inputQueueCount) %
                        FFR_INPUT_QUEUE_CAPACITY;
    session->inputQueue[tail] = (FFRQueuedInput) {
        .type = FFR_QUEUED_INPUT_CANCEL_TOUCHES,
    };
    session->inputQueueCount += 1U;
    (void)SetEvent(session->inputEvent);
    pthread_mutex_unlock(&session->inputMutex);
    return FFR_RESULT_OK;
}

FFRResult FFRSessionSendScanCode(FFRSession *session,
                                 uint32_t scanCode,
                                 bool down,
                                 bool repeat)
{
    if (scanCode == RDP_SCANCODE_UNKNOWN || (scanCode & ~0x01FFU) != 0U ||
        (!down && repeat)) {
        return FFR_RESULT_INVALID_ARGUMENT;
    }
    const FFRQueuedInput event = {
        .type = FFR_QUEUED_INPUT_SCAN_CODE,
        .scanCode = scanCode,
        .down = down,
        .repeat = repeat,
    };
    return FFREnqueueInput(session, &event, 1U, false);
}

FFRResult FFRSessionSendUnicode(FFRSession *session,
                                const uint16_t *utf16CodeUnits,
                                size_t length)
{
    if (utf16CodeUnits == NULL || length == 0U || length > 64U) {
        return FFR_RESULT_INVALID_ARGUMENT;
    }
    FFRQueuedInput events[64] = { 0 };
    for (size_t index = 0U; index < length; index += 1U) {
        if (utf16CodeUnits[index] == 0U) {
            return FFR_RESULT_INVALID_ARGUMENT;
        }
        events[index].type = FFR_QUEUED_INPUT_UNICODE;
        events[index].codeUnit = utf16CodeUnits[index];
    }
    return FFREnqueueInput(session, events, length, false);
}

FFRResult FFRSessionSendPointerMove(FFRSession *session, uint16_t x, uint16_t y)
{
    const FFRQueuedInput event = {
        .type = FFR_QUEUED_INPUT_POINTER_MOVE,
        .x = x,
        .y = y,
    };
    return FFREnqueueInput(session, &event, 1U, false);
}

FFRResult FFRSessionSendPointerButton(FFRSession *session,
                                      FFRPointerButton button,
                                      bool down,
                                      uint16_t x,
                                      uint16_t y)
{
    if (button < FFR_POINTER_BUTTON_LEFT || button > FFR_POINTER_BUTTON_X2) {
        return FFR_RESULT_INVALID_ARGUMENT;
    }
    const FFRQueuedInput event = {
        .type = FFR_QUEUED_INPUT_POINTER_BUTTON,
        .x = x,
        .y = y,
        .button = button,
        .down = down,
    };
    return FFREnqueueInput(session, &event, 1U, false);
}

FFRResult FFRSessionSendPointerWheel(FFRSession *session,
                                     int16_t delta,
                                     bool horizontal,
                                     uint16_t x,
                                     uint16_t y)
{
    if (delta == 0 || delta < -255 || delta > 255) {
        return FFR_RESULT_INVALID_ARGUMENT;
    }
    const FFRQueuedInput event = {
        .type = FFR_QUEUED_INPUT_POINTER_WHEEL,
        .x = x,
        .y = y,
        .wheelDelta = delta,
        .horizontal = horizontal,
    };
    return FFREnqueueInput(session, &event, 1U, false);
}

FFRResult FFRSessionSendTouchContacts(FFRSession *session,
                                      FFRTouchPhase phase,
                                      const FFRTouchContact *contacts,
                                      size_t count)
{
    if (session == NULL || contacts == NULL || count == 0U ||
        count > FFR_MAX_TOUCH_CONTACTS ||
        phase < FFR_TOUCH_PHASE_BEGIN || phase > FFR_TOUCH_PHASE_CANCEL) {
        return FFR_RESULT_INVALID_ARGUMENT;
    }
    bool seen[FFR_MAX_TOUCH_CONTACTS] = { false };
    FFRQueuedInput event = {
        .type = FFR_QUEUED_INPUT_TOUCH,
        .touchPhase = phase,
        .touchContactCount = count,
    };
    const uint64_t generation = atomic_load_explicit(
        &session->rdpeiGeneration, memory_order_acquire);
    for (size_t index = 0U; index < count; index += 1U) {
        if (contacts[index].id >= FFR_MAX_TOUCH_CONTACTS || seen[contacts[index].id]) {
            return FFR_RESULT_INVALID_ARGUMENT;
        }
        seen[contacts[index].id] = true;
        event.touchContacts[index] = contacts[index];
    }
    event.touchGeneration = generation;
    if (!atomic_load_explicit(&session->rdpeiReady, memory_order_acquire) ||
        atomic_load_explicit(&session->rdpeiSuspended, memory_order_acquire)) {
        return FFR_RESULT_INVALID_STATE;
    }
    return FFREnqueueInput(session, &event, 1U, false);
}

FFRResult FFRSessionSendToolsTouchContacts(FFRSession *session,
                                           FFRTouchPhase phase,
                                           uint16_t desktopWidth,
                                           uint16_t desktopHeight,
                                           const FFRTouchContact *contacts,
                                           size_t count)
{
    if (session == NULL || contacts == NULL || count == 0U || count > 2U ||
        desktopWidth == 0U || desktopHeight == 0U ||
        phase < FFR_TOUCH_PHASE_BEGIN || phase > FFR_TOUCH_PHASE_CANCEL) {
        return FFR_RESULT_INVALID_ARGUMENT;
    }
    if (!atomic_load_explicit(&session->toolsReady, memory_order_acquire) ||
        (atomic_load_explicit(&session->toolsCapabilities, memory_order_acquire) &
         FFR_TOOLS_CAPABILITY_TOUCH_INJECTION) == 0U) {
        return FFR_RESULT_INVALID_STATE;
    }
    bool seen[FFR_MAX_TOUCH_CONTACTS] = { false };
    FFRQueuedInput event = {
        .type = FFR_QUEUED_INPUT_TOOLS_TOUCH,
        .touchPhase = phase,
        .touchContactCount = count,
        .touchGeneration = atomic_load_explicit(
            &session->toolsGeneration, memory_order_acquire),
        .touchDesktopWidth = desktopWidth,
        .touchDesktopHeight = desktopHeight,
    };
    for (size_t index = 0U; index < count; index += 1U) {
        if (contacts[index].id >= FFR_MAX_TOUCH_CONTACTS || seen[contacts[index].id] ||
            contacts[index].x >= desktopWidth || contacts[index].y >= desktopHeight) {
            return FFR_RESULT_INVALID_ARGUMENT;
        }
        seen[contacts[index].id] = true;
        event.touchContacts[index] = contacts[index];
    }
    return FFREnqueueInput(session, &event, 1U, false);
}

FFRResult FFRSessionSynchronizeLocks(FFRSession *session,
                                     bool capsLock,
                                     bool numLock,
                                     bool scrollLock)
{
    uint32_t flags = 0U;
    if (capsLock) {
        flags |= KBD_SYNC_CAPS_LOCK;
    }
    if (numLock) {
        flags |= KBD_SYNC_NUM_LOCK;
    }
    if (scrollLock) {
        flags |= KBD_SYNC_SCROLL_LOCK;
    }
    const FFRQueuedInput event = {
        .type = FFR_QUEUED_INPUT_SYNCHRONIZE,
        .toggleFlags = flags,
    };
    return FFREnqueueInput(session, &event, 1U, false);
}

FFRResult FFRSessionReleaseAllInput(FFRSession *session)
{
    const FFRQueuedInput event = { .type = FFR_QUEUED_INPUT_RELEASE_ALL };
    return FFREnqueueInput(session, &event, 1U, true);
}

FFRResult FFRSessionRequestResize(FFRSession *session, uint32_t width, uint32_t height)
{
    const FFRMonitorLayout monitor = {
        .left = 0,
        .top = 0,
        .width = width,
        .height = height,
        .desktopScaleFactor = 0,
        .deviceScaleFactor = 0,
        .primary = true,
    };
    return FFRSessionRequestMonitorLayout(session, &monitor, 1U);
}

FFRResult FFRSessionRequestMonitorLayout(FFRSession *session,
                                         const FFRMonitorLayout *monitors,
                                         size_t monitorCount)
{
    if (!FFRValidateMonitorLayout(monitors, monitorCount)) {
        return FFR_RESULT_INVALID_ARGUMENT;
    }
    FFRQueuedInput event = { .type = FFR_QUEUED_INPUT_RESIZE };
    event.monitorCount = monitorCount;
    memcpy(event.monitors, monitors, monitorCount * sizeof(FFRMonitorLayout));
    return FFREnqueueInput(session, &event, 1U, false);
}

FFRResult FFRSessionPublishClipboardText(FFRSession *session,
                                         const uint16_t *utf16CodeUnits,
                                         size_t length)
{
    enum { FFR_MAX_CLIPBOARD_TEXT_CODE_UNITS = ((1024 * 1024) / 2) - 1 };
    if (session == NULL || length > FFR_MAX_CLIPBOARD_TEXT_CODE_UNITS ||
        (length > 0U && utf16CodeUnits == NULL)) {
        return FFR_RESULT_INVALID_ARGUMENT;
    }
    if (!atomic_load_explicit(&session->inputEnabled, memory_order_acquire)) {
        return FFR_RESULT_INVALID_STATE;
    }
    for (size_t index = 0U; index < length; index += 1U) {
        if (utf16CodeUnits[index] == 0U) {
            return FFR_RESULT_INVALID_ARGUMENT;
        }
    }

    uint64_t generation = 1U;
    if (pthread_mutex_lock(&session->clipboardMutex) != 0) {
        return FFR_RESULT_INVALID_STATE;
    }
    if (session->localClipboardGeneration != UINT64_MAX) {
        generation = session->localClipboardGeneration + 1U;
    }
    pthread_mutex_unlock(&session->clipboardMutex);

    if (length == 0U) {
        return FFRSessionPublishClipboardOffer(session, generation, NULL, 0U);
    }
    if (length > (SIZE_MAX / sizeof(uint16_t)) - 1U) {
        return FFR_RESULT_INVALID_ARGUMENT;
    }
    uint16_t *wire = calloc(length + 1U, sizeof(uint16_t));
    if (wire == NULL) {
        return FFR_RESULT_ALLOCATION_FAILED;
    }
    memcpy(wire, utf16CodeUnits, length * sizeof(uint16_t));
    const FFRClipboardPayload payload = {
        .kind = FFR_CLIPBOARD_FORMAT_UNICODE_TEXT,
        .bytes = (const uint8_t *)wire,
        .length = (length + 1U) * sizeof(uint16_t),
    };
    const FFRResult result = FFRSessionPublishClipboardOffer(session, generation, &payload, 1U);
    free(wire);
    return result;
}

static size_t FFRClipboardPublishedMaximum(FFRClipboardFormatKind kind)
{
    switch (kind) {
    case FFR_CLIPBOARD_FORMAT_UNICODE_TEXT:
        return 1024U * 1024U;
    case FFR_CLIPBOARD_FORMAT_HTML:
    case FFR_CLIPBOARD_FORMAT_RTF:
        return 8U * 1024U * 1024U;
    case FFR_CLIPBOARD_FORMAT_DIB:
    case FFR_CLIPBOARD_FORMAT_DIBV5:
    case FFR_CLIPBOARD_FORMAT_PNG:
        return 32U * 1024U * 1024U;
    case FFR_CLIPBOARD_FORMAT_FILE_LIST:
        return 128U * 1024U;
    default:
        return 0U;
    }
}

static uint32_t FFRClipboardPublishedFormatId(FFRClipboardFormatKind kind)
{
    switch (kind) {
    case FFR_CLIPBOARD_FORMAT_UNICODE_TEXT:
        return CF_UNICODETEXT;
    case FFR_CLIPBOARD_FORMAT_HTML:
        return 0xC100U;
    case FFR_CLIPBOARD_FORMAT_RTF:
        return 0xC101U;
    case FFR_CLIPBOARD_FORMAT_DIB:
        return CF_DIB;
    case FFR_CLIPBOARD_FORMAT_DIBV5:
        return CF_DIBV5;
    case FFR_CLIPBOARD_FORMAT_PNG:
        return 0xC103U;
    case FFR_CLIPBOARD_FORMAT_FILE_LIST:
        return 0xC102U;
    default:
        return 0U;
    }
}

FFRResult FFRSessionPublishClipboardOffer(FFRSession *session,
                                          uint64_t generation,
                                          const FFRClipboardPayload *payloads,
                                          size_t payloadCount)
{
    if (session == NULL || generation == 0U || payloadCount > FFR_MAX_CLIPBOARD_FORMATS ||
        (payloadCount > 0U && payloads == NULL)) {
        return FFR_RESULT_INVALID_ARGUMENT;
    }
    if (!atomic_load_explicit(&session->inputEnabled, memory_order_acquire)) {
        return FFR_RESULT_INVALID_STATE;
    }

    FFRStoredClipboardPayload copies[FFR_MAX_CLIPBOARD_FORMATS] = { 0 };
    for (size_t index = 0U; index < payloadCount; index += 1U) {
        const FFRClipboardPayload *source = &payloads[index];
        const size_t maximum = FFRClipboardPublishedMaximum(source->kind);
        const uint32_t formatId = FFRClipboardPublishedFormatId(source->kind);
        if (maximum == 0U || formatId == 0U || source->bytes == NULL ||
            source->length == 0U || source->length > maximum || source->length > UINT32_MAX) {
            goto invalid;
        }
        for (size_t previous = 0U; previous < index; previous += 1U) {
            if (copies[previous].kind == source->kind) {
                goto invalid;
            }
        }
        if (source->kind == FFR_CLIPBOARD_FORMAT_UNICODE_TEXT) {
            const size_t textLength = FFRClipboardUTF16Length(source->bytes,
                                                              (UINT32)source->length);
            if (textLength == SIZE_MAX ||
                textLength + 1U != source->length / sizeof(uint16_t)) {
                goto invalid;
            }
        }
        copies[index].bytes = malloc(source->length);
        if (copies[index].bytes == NULL) {
            for (size_t cleanup = 0U; cleanup < index; cleanup += 1U) {
                free(copies[cleanup].bytes);
            }
            return FFR_RESULT_ALLOCATION_FAILED;
        }
        memcpy(copies[index].bytes, source->bytes, source->length);
        copies[index].kind = source->kind;
        copies[index].formatId = formatId;
        copies[index].length = source->length;
    }

    if (pthread_mutex_lock(&session->clipboardMutex) != 0) {
        for (size_t cleanup = 0U; cleanup < payloadCount; cleanup += 1U) {
            free(copies[cleanup].bytes);
        }
        return FFR_RESULT_INVALID_STATE;
    }
    if (generation <= session->localClipboardGeneration) {
        pthread_mutex_unlock(&session->clipboardMutex);
        for (size_t cleanup = 0U; cleanup < payloadCount; cleanup += 1U) {
            free(copies[cleanup].bytes);
        }
        return FFR_RESULT_INVALID_ARGUMENT;
    }
    for (size_t index = 0U; index < session->localClipboardPayloadCount; index += 1U) {
        free(session->localClipboardPayloads[index].bytes);
    }
    memset(session->localClipboardPayloads, 0, sizeof(session->localClipboardPayloads));
    for (size_t index = 0U; index < FFR_MAX_CLIPBOARD_FILE_REQUESTS; index += 1U) {
        free(session->localFileRequests[index].responseBytes);
        memset(&session->localFileRequests[index], 0,
               sizeof(session->localFileRequests[index]));
    }
    memcpy(session->localClipboardPayloads, copies,
           payloadCount * sizeof(FFRStoredClipboardPayload));
    session->localClipboardPayloadCount = payloadCount;
    session->localClipboardGeneration = generation;
    pthread_mutex_unlock(&session->clipboardMutex);

    const FFRQueuedInput event = { .type = FFR_QUEUED_INPUT_CLIPBOARD_OFFER };
    return FFREnqueueInput(session, &event, 1U, false);

invalid:
    for (size_t cleanup = 0U; cleanup < payloadCount; cleanup += 1U) {
        free(copies[cleanup].bytes);
    }
    return FFR_RESULT_INVALID_ARGUMENT;
}

FFRResult FFRSessionRequestClipboardData(FFRSession *session,
                                         uint64_t generation,
                                         uint32_t remoteFormatId,
                                         FFRClipboardFormatKind format)
{
    if (session == NULL || generation == 0U || remoteFormatId == 0U ||
        FFRClipboardPublishedMaximum(format) == 0U) {
        return FFR_RESULT_INVALID_ARGUMENT;
    }
    const FFRQueuedInput event = {
        .type = FFR_QUEUED_INPUT_CLIPBOARD_REQUEST,
        .clipboardGeneration = generation,
        .clipboardFormatId = remoteFormatId,
        .clipboardFormat = format,
    };
    return FFREnqueueInput(session, &event, 1U, false);
}

FFRResult FFRSessionRespondLocalFileRequest(FFRSession *session,
                                            uint64_t fileRequestId,
                                            bool success,
                                            const uint8_t *bytes,
                                            size_t length)
{
    if (session == NULL || fileRequestId == 0U || length > UINT32_MAX ||
        (success && length > 0U && bytes == NULL) || (!success && length != 0U)) {
        return FFR_RESULT_INVALID_ARGUMENT;
    }
    uint8_t *copy = NULL;
    if (success && length > 0U) {
        copy = malloc(length);
        if (copy == NULL) {
            return FFR_RESULT_ALLOCATION_FAILED;
        }
        memcpy(copy, bytes, length);
    }
    if (pthread_mutex_lock(&session->clipboardMutex) != 0) {
        free(copy);
        return FFR_RESULT_INVALID_STATE;
    }
    FFRClipboardLocalFileRequest *request = NULL;
    for (size_t index = 0U; index < FFR_MAX_CLIPBOARD_FILE_REQUESTS; index += 1U) {
        FFRClipboardLocalFileRequest *candidate = &session->localFileRequests[index];
        if (candidate->active && candidate->requestId == fileRequestId &&
            !candidate->responseReady) {
            request = candidate;
            break;
        }
    }
    const bool validLength = request != NULL && (!success ||
        (request->kind == FFR_CLIPBOARD_FILE_REQUEST_SIZE
             ? length == sizeof(uint64_t)
             : length <= request->requestedBytes &&
               length <= FFR_MAX_CLIPBOARD_FILE_RANGE_BYTES));
    if (!validLength) {
        pthread_mutex_unlock(&session->clipboardMutex);
        free(copy);
        return FFR_RESULT_INVALID_ARGUMENT;
    }
    request->success = success;
    request->responseReady = true;
    request->responseBytes = copy;
    request->responseLength = success ? length : 0U;
    pthread_mutex_unlock(&session->clipboardMutex);
    const FFRQueuedInput event = {
        .type = FFR_QUEUED_INPUT_CLIPBOARD_FILE_RESPONSE,
        .fileRequestId = fileRequestId,
    };
    const FFRResult result = FFREnqueueInput(session, &event, 1U, false);
    if (result != FFR_RESULT_OK && pthread_mutex_lock(&session->clipboardMutex) == 0) {
        for (size_t index = 0U; index < FFR_MAX_CLIPBOARD_FILE_REQUESTS; index += 1U) {
            FFRClipboardLocalFileRequest *candidate = &session->localFileRequests[index];
            if (candidate->active && candidate->requestId == fileRequestId) {
                free(candidate->responseBytes);
                memset(candidate, 0, sizeof(*candidate));
                break;
            }
        }
        pthread_mutex_unlock(&session->clipboardMutex);
    }
    return result;
}

FFRResult FFRSessionRequestRemoteFileContents(FFRSession *session,
                                              uint64_t generation,
                                              uint32_t streamId,
                                              uint32_t listIndex,
                                              FFRClipboardFileRequestKind kind,
                                              uint64_t offset,
                                              uint32_t requestedBytes)
{
    if (session == NULL || generation == 0U || streamId == 0U ||
        (kind != FFR_CLIPBOARD_FILE_REQUEST_SIZE &&
         kind != FFR_CLIPBOARD_FILE_REQUEST_RANGE) ||
        (kind == FFR_CLIPBOARD_FILE_REQUEST_RANGE &&
         (requestedBytes == 0U || requestedBytes > FFR_MAX_CLIPBOARD_FILE_RANGE_BYTES ||
          UINT64_MAX - offset < requestedBytes))) {
        return FFR_RESULT_INVALID_ARGUMENT;
    }
    const FFRQueuedInput event = {
        .type = FFR_QUEUED_INPUT_CLIPBOARD_FILE_REQUEST,
        .clipboardGeneration = generation,
        .streamId = streamId,
        .fileListIndex = listIndex,
        .fileRequestKind = kind,
        .fileOffset = offset,
        .fileRequestedBytes = requestedBytes,
    };
    return FFREnqueueInput(session, &event, 1U, false);
}

FFRResult FFRSessionLockRemoteClipboard(FFRSession *session, uint64_t generation)
{
    if (session == NULL || generation == 0U) {
        return FFR_RESULT_INVALID_ARGUMENT;
    }
    if (pthread_mutex_lock(&session->clipboardMutex) != 0) {
        return FFR_RESULT_INVALID_STATE;
    }
    const bool supported = session->remoteClipboardLockSupported;
    const bool current = generation == session->remoteClipboardGeneration;
    pthread_mutex_unlock(&session->clipboardMutex);
    if (!supported || !current) {
        return FFR_RESULT_INVALID_STATE;
    }
    const FFRQueuedInput event = {
        .type = FFR_QUEUED_INPUT_CLIPBOARD_LOCK,
        .clipboardGeneration = generation,
    };
    return FFREnqueueInput(session, &event, 1U, false);
}

FFRResult FFRSessionUnlockRemoteClipboard(FFRSession *session, uint64_t generation)
{
    if (session == NULL || generation == 0U) {
        return FFR_RESULT_INVALID_ARGUMENT;
    }
    const FFRQueuedInput event = {
        .type = FFR_QUEUED_INPUT_CLIPBOARD_UNLOCK,
        .clipboardGeneration = generation,
    };
    return FFREnqueueInput(session, &event, 1U, false);
}

static uint16_t FFRPointerButtonBit(FFRPointerButton button)
{
    return (uint16_t)(1U << ((unsigned int)button - 1U));
}

static bool FFRSendPointerButton(rdpInput *input,
                                 FFRPointerButton button,
                                 bool down,
                                 uint16_t x,
                                 uint16_t y)
{
    uint16_t flags = down ? PTR_FLAGS_DOWN : 0U;
    switch (button) {
    case FFR_POINTER_BUTTON_LEFT:
        flags |= PTR_FLAGS_BUTTON1;
        return freerdp_input_send_mouse_event(input, flags, x, y);
    case FFR_POINTER_BUTTON_RIGHT:
        flags |= PTR_FLAGS_BUTTON2;
        return freerdp_input_send_mouse_event(input, flags, x, y);
    case FFR_POINTER_BUTTON_MIDDLE:
        flags |= PTR_FLAGS_BUTTON3;
        return freerdp_input_send_mouse_event(input, flags, x, y);
    case FFR_POINTER_BUTTON_X1:
        flags = (down ? PTR_XFLAGS_DOWN : 0U) | PTR_XFLAGS_BUTTON1;
        return freerdp_input_send_extended_mouse_event(input, flags, x, y);
    case FFR_POINTER_BUTTON_X2:
        flags = (down ? PTR_XFLAGS_DOWN : 0U) | PTR_XFLAGS_BUTTON2;
        return freerdp_input_send_extended_mouse_event(input, flags, x, y);
    default:
        return false;
    }
}

void FFRReleaseActiveTouchesOnOwnerThread(FFRSession *session)
{
    if (session == NULL) {
        return;
    }
    if (pthread_mutex_lock(&session->rdpeiMutex) != 0) {
        return;
    }
    bool deliveryFailed = false;
    const bool suspended = atomic_load_explicit(&session->rdpeiSuspended,
                                                memory_order_acquire);
    for (uint8_t id = 0U; id < FFR_MAX_TOUCH_CONTACTS; id += 1U) {
        if (!session->activeTouchContacts[id]) {
            continue;
        }
        if (!suspended && session->rdpei != NULL &&
            session->rdpei->TouchCancel != NULL &&
            atomic_load_explicit(&session->rdpeiReady, memory_order_acquire)) {
            INT32 contactId = -1;
            const UINT result = session->rdpei->TouchCancel(
                session->rdpei, id, session->lastTouchX[id],
                session->lastTouchY[id], &contactId);
            if (result != 0U || contactId < 0 ||
                contactId != session->nativeTouchContactIds[id]) {
                deliveryFailed = true;
            }
        } else if (!suspended && session->rdpei != NULL &&
                   atomic_load_explicit(&session->rdpeiReady,
                                        memory_order_acquire)) {
            deliveryFailed = true;
        }
        session->activeTouchContacts[id] = false;
        session->nativeTouchContactIds[id] = -1;
    }
    if (deliveryFailed) {
        /* A failed forced release makes the channel unsafe for subsequent
           contacts. Keep the desktop session alive, but require a fresh RDPEI
           ready generation before accepting more touch input. */
        atomic_store_explicit(&session->rdpeiReady, false, memory_order_release);
        atomic_store_explicit(&session->rdpeiQuarantined, true,
                              memory_order_release);
        (void)atomic_fetch_add_explicit(&session->rdpeiGeneration, 1U,
                                        memory_order_acq_rel);
    }
    pthread_mutex_unlock(&session->rdpeiMutex);
}

void FFRReleasePressedInputOnOwnerThread(FFRSession *session)
{
    if (session == NULL) {
        return;
    }
    FFRReleaseActiveTouchesOnOwnerThread(session);
    FFRToolsReleaseTouches(session);
    if (session->instance == NULL ||
        session->instance->context == NULL || session->instance->context->input == NULL) {
        return;
    }
    rdpInput *input = session->instance->context->input;
    for (uint32_t scanCode = 1U; scanCode < 512U; scanCode += 1U) {
        if (session->pressedScanCodes[scanCode]) {
            (void)freerdp_input_send_keyboard_event_ex(input, FALSE, FALSE, scanCode);
            session->pressedScanCodes[scanCode] = false;
        }
    }
    for (FFRPointerButton button = FFR_POINTER_BUTTON_LEFT;
         button <= FFR_POINTER_BUTTON_X2;
         button = (FFRPointerButton)((int)button + 1)) {
        const uint16_t bit = FFRPointerButtonBit(button);
        if ((session->pressedPointerButtons & bit) != 0U) {
            (void)FFRSendPointerButton(input, button, false,
                                       session->lastPointerX, session->lastPointerY);
            session->pressedPointerButtons &= (uint16_t)~bit;
        }
    }
}

static bool FFRProcessTouchContact(FFRSession *session,
                                   FFRTouchPhase phase,
                                   const FFRTouchContact *touchContact)
{
    if (session == NULL || touchContact == NULL || session->rdpei == NULL) {
        return false;
    }
    const uint8_t id = touchContact->id;
    if (id >= FFR_MAX_TOUCH_CONTACTS) {
        return false;
    }
    const bool active = session->activeTouchContacts[id];
    if ((phase == FFR_TOUCH_PHASE_BEGIN && active) ||
        (phase != FFR_TOUCH_PHASE_BEGIN && !active)) {
        return false;
    }

    INT32 contactId = -1;
    UINT result = 1U;
    switch (phase) {
    case FFR_TOUCH_PHASE_BEGIN:
        if (session->rdpei->TouchBegin == NULL) {
            return false;
        }
        result = session->rdpei->TouchBegin(session->rdpei, id,
                                            touchContact->x,
                                            touchContact->y, &contactId);
        break;
    case FFR_TOUCH_PHASE_UPDATE:
        if (session->rdpei->TouchUpdate == NULL) {
            return false;
        }
        result = session->rdpei->TouchUpdate(session->rdpei, id,
                                             touchContact->x,
                                             touchContact->y, &contactId);
        break;
    case FFR_TOUCH_PHASE_END:
        if (session->rdpei->TouchEnd == NULL) {
            return false;
        }
        result = session->rdpei->TouchEnd(session->rdpei, id,
                                          touchContact->x,
                                          touchContact->y, &contactId);
        break;
    case FFR_TOUCH_PHASE_CANCEL:
        if (session->rdpei->TouchCancel == NULL) {
            return false;
        }
        result = session->rdpei->TouchCancel(session->rdpei, id,
                                             touchContact->x,
                                             touchContact->y, &contactId);
        break;
    default:
        return false;
    }
    if (result != 0U || contactId < 0 ||
        (phase != FFR_TOUCH_PHASE_BEGIN &&
         session->nativeTouchContactIds[id] != contactId)) {
        return false;
    }
    session->lastTouchX[id] = touchContact->x;
    session->lastTouchY[id] = touchContact->y;
    session->activeTouchContacts[id] =
        phase == FFR_TOUCH_PHASE_BEGIN || phase == FFR_TOUCH_PHASE_UPDATE;
    session->nativeTouchContactIds[id] = session->activeTouchContacts[id]
        ? contactId
        : -1;
    return true;
}

static bool FFRProcessTouchEvent(FFRSession *session, const FFRQueuedInput *event)
{
    if (pthread_mutex_lock(&session->rdpeiMutex) != 0) {
        return false;
    }
    if (session->rdpei == NULL ||
        !atomic_load_explicit(&session->rdpeiReady, memory_order_acquire) ||
        atomic_load_explicit(&session->rdpeiSuspended, memory_order_acquire) ||
        atomic_load_explicit(&session->rdpeiQuarantined, memory_order_acquire) ||
        event->touchGeneration != atomic_load_explicit(
            &session->rdpeiGeneration, memory_order_acquire)) {
        /* Channel teardown, suspend and reconnect race with queued input. These
           stale batches are intentionally dropped and must not fail the RDP session. */
        pthread_mutex_unlock(&session->rdpeiMutex);
        return true;
    }
    if (event->touchContactCount == 0U ||
        event->touchContactCount > FFR_MAX_TOUCH_CONTACTS) {
        pthread_mutex_unlock(&session->rdpeiMutex);
        return false;
    }
    for (size_t index = 0U; index < event->touchContactCount; index += 1U) {
        if (!FFRProcessTouchContact(session, event->touchPhase,
                                    &event->touchContacts[index])) {
            pthread_mutex_unlock(&session->rdpeiMutex);
            return false;
        }
    }
    pthread_mutex_unlock(&session->rdpeiMutex);
    return true;
}

static bool FFRProcessInputEvent(FFRSession *session, const FFRQueuedInput *event)
{
    rdpInput *input = session->instance->context->input;
    switch (event->type) {
    case FFR_QUEUED_INPUT_SCAN_CODE: {
        const bool sent = freerdp_input_send_keyboard_event_ex(
            input, event->down, event->repeat, event->scanCode);
        if (sent) {
            session->pressedScanCodes[event->scanCode] = event->down;
        }
        return sent;
    }
    case FFR_QUEUED_INPUT_UNICODE:
        return freerdp_input_send_unicode_keyboard_event(input, 0U, event->codeUnit) &&
               freerdp_input_send_unicode_keyboard_event(input, KBD_FLAGS_RELEASE,
                                                         event->codeUnit);
    case FFR_QUEUED_INPUT_POINTER_MOVE:
        session->lastPointerX = event->x;
        session->lastPointerY = event->y;
        return freerdp_input_send_mouse_event(input, PTR_FLAGS_MOVE, event->x, event->y);
    case FFR_QUEUED_INPUT_POINTER_BUTTON: {
        session->lastPointerX = event->x;
        session->lastPointerY = event->y;
        const bool sent = FFRSendPointerButton(input, event->button, event->down,
                                               event->x, event->y);
        if (sent) {
            const uint16_t bit = FFRPointerButtonBit(event->button);
            if (event->down) {
                session->pressedPointerButtons |= bit;
            } else {
                session->pressedPointerButtons &= (uint16_t)~bit;
            }
        }
        return sent;
    }
    case FFR_QUEUED_INPUT_POINTER_WHEEL: {
        const uint16_t magnitude = (uint16_t)(event->wheelDelta < 0
            ? -event->wheelDelta : event->wheelDelta);
        uint16_t flags = event->horizontal ? PTR_FLAGS_HWHEEL : PTR_FLAGS_WHEEL;
        if (event->wheelDelta < 0) {
            flags |= PTR_FLAGS_WHEEL_NEGATIVE;
            flags |= (uint16_t)((0x100U - magnitude) & WheelRotationMask);
        } else {
            flags |= magnitude & WheelRotationMask;
        }
        session->lastPointerX = event->x;
        session->lastPointerY = event->y;
        return freerdp_input_send_mouse_event(input, flags, event->x, event->y);
    }
    case FFR_QUEUED_INPUT_SYNCHRONIZE:
        return freerdp_input_send_focus_in_event(input, (uint16_t)event->toggleFlags) &&
               freerdp_input_send_synchronize_event(input, event->toggleFlags);
    case FFR_QUEUED_INPUT_RELEASE_ALL:
        FFRReleasePressedInputOnOwnerThread(session);
        return true;
    case FFR_QUEUED_INPUT_CANCEL_TOUCHES:
        FFRReleaseActiveTouchesOnOwnerThread(session);
        return true;
    case FFR_QUEUED_INPUT_TOOLS_TOUCH:
        return FFRToolsSendTouchFrame(session, event);
    case FFR_QUEUED_INPUT_RESIZE:
        FFRReleaseActiveTouchesOnOwnerThread(session);
        FFRToolsReleaseTouches(session);
        (void)atomic_fetch_add_explicit(&session->rdpeiGeneration, 1U,
                                        memory_order_acq_rel);
        (void)atomic_fetch_add_explicit(&session->toolsGeneration, 1U,
                                        memory_order_acq_rel);
        memcpy(session->pendingMonitorLayout, event->monitors,
               event->monitorCount * sizeof(FFRMonitorLayout));
        session->pendingMonitorCount = event->monitorCount;
        session->hasPendingResize = true;
        return FFRSendPendingResize(session);
    case FFR_QUEUED_INPUT_CLIPBOARD_OFFER:
        return FFRSendClipboardFormatList(session);
    case FFR_QUEUED_INPUT_CLIPBOARD_REQUEST:
        return FFRSendClipboardDataRequest(session, event->clipboardGeneration,
                                           event->clipboardFormatId,
                                           event->clipboardFormat);
    case FFR_QUEUED_INPUT_CLIPBOARD_FILE_RESPONSE:
        return FFRSendClipboardFileResponse(session, event->fileRequestId);
    case FFR_QUEUED_INPUT_CLIPBOARD_FILE_REQUEST:
        return FFRSendClipboardFileRequest(session,
                                           event->clipboardGeneration,
                                           event->streamId,
                                           event->fileListIndex,
                                           event->fileRequestKind,
                                           event->fileOffset,
                                           event->fileRequestedBytes);
    case FFR_QUEUED_INPUT_CLIPBOARD_LOCK:
        return FFRSendClipboardLock(session, event->clipboardGeneration);
    case FFR_QUEUED_INPUT_CLIPBOARD_UNLOCK:
        return FFRSendClipboardUnlock(session, event->clipboardGeneration);
    case FFR_QUEUED_INPUT_TOUCH:
        return FFRProcessTouchEvent(session, event);
    default:
        return false;
    }
}

bool FFRProcessPendingInput(FFRSession *session)
{
    if (session == NULL || !FFRSessionIsOwnedByCurrentThread(session) ||
        session->instance == NULL || session->instance->context == NULL ||
        session->instance->context->input == NULL) {
        return false;
    }

    bool result = true;
    size_t processed = 0U;
    enum { FFR_INPUT_PROCESSING_BUDGET = 128 };
    while (processed < FFR_INPUT_PROCESSING_BUDGET) {
        if (pthread_mutex_lock(&session->inputMutex) != 0) {
            return false;
        }
        if (session->inputQueueCount == 0U) {
            (void)ResetEvent(session->inputEvent);
            pthread_mutex_unlock(&session->inputMutex);
            break;
        }
        const FFRQueuedInput event = session->inputQueue[session->inputQueueHead];
        session->inputQueueHead = (session->inputQueueHead + 1U) % FFR_INPUT_QUEUE_CAPACITY;
        session->inputQueueCount -= 1U;
        pthread_mutex_unlock(&session->inputMutex);
        processed += 1U;

        if (!FFRProcessInputEvent(session, &event)) {
            if (event.type == FFR_QUEUED_INPUT_TOUCH) {
                FFRReleaseActiveTouchesOnOwnerThread(session);
                /* Malformed or rejected touch input is isolated to RDPEI. It
                   must not tear down an otherwise healthy desktop session. */
                continue;
            }
            result = false;
        }
    }
    return result;
}

FFRResult FFRSessionConfigure(FFRSession *session,
                              const FFRConnectionSettings *settings)
{
    if (session == NULL || settings == NULL ||
        !FFRStringIsValid(settings->hostname, FFR_MAX_HOSTNAME_LENGTH, false) ||
        !FFRStringIsValid(settings->username, FFR_MAX_USERNAME_LENGTH, false) ||
        !FFRStringIsValid(settings->domain, FFR_MAX_DOMAIN_LENGTH, true) ||
        !FFRStringIsValid(settings->password, FFR_MAX_PASSWORD_LENGTH, true) ||
        !FFRStringIsValid(settings->certificateStorePath,
                          FFR_MAX_CERTIFICATE_STORE_PATH_LENGTH, false) ||
        !FFROptionalStringIsValid(settings->redirectedDirectoryPath,
                                  FFR_MAX_REDIRECTED_DIRECTORY_PATH_LENGTH) ||
        !FFROptionalPossiblyEmptyStringIsValid(
            settings->microphoneDeviceName,
            FFR_MAX_MICROPHONE_DEVICE_NAME_LENGTH) ||
        !FFROptionalStringIsValid(settings->gatewayHostname,
                                  FFR_MAX_GATEWAY_HOSTNAME_LENGTH) ||
        !FFROptionalStringIsValid(settings->remoteAppProgram,
                                  FFR_MAX_REMOTE_APP_FIELD_LENGTH) ||
        !FFROptionalPossiblyEmptyStringIsValid(
            settings->remoteAppArguments, FFR_MAX_REMOTE_APP_FIELD_LENGTH) ||
        !FFROptionalPossiblyEmptyStringIsValid(
            settings->remoteAppWorkingDirectory, FFR_MAX_REMOTE_APP_FIELD_LENGTH) ||
        settings->port == 0U) {
        return FFR_RESULT_INVALID_ARGUMENT;
    }
    const bool hasGateway = settings->gatewayHostname != NULL;
    const bool hasRemoteApp = settings->remoteAppProgram != NULL;
    const bool hasMicrophone = settings->microphoneRedirection;
    const bool hasInitialDesktopSize = settings->desktopWidth != 0U ||
        settings->desktopHeight != 0U;
    if (hasInitialDesktopSize &&
        !FFRValidateResizeDimensions(settings->desktopWidth,
                                     settings->desktopHeight)) {
        return FFR_RESULT_INVALID_ARGUMENT;
    }
    if (settings->desktopScaleFactor > 500U ||
        settings->deviceScaleFactor > 500U) {
        return FFR_RESULT_INVALID_ARGUMENT;
    }
    const bool enableGraphicsPipeline = !hasRemoteApp;
    const bool hasClipboard = settings->clipboardText ||
        settings->clipboardFormattedText || settings->clipboardImages ||
        settings->clipboardFiles;
    const bool hasExplicitClipboardDirection = settings->clipboardLocalToRemote ||
        settings->clipboardRemoteToLocal;
    const bool clipboardLocalToRemote = hasClipboard &&
        (settings->clipboardLocalToRemote || !hasExplicitClipboardDirection);
    const bool clipboardRemoteToLocal = hasClipboard &&
        (settings->clipboardRemoteToLocal || !hasExplicitClipboardDirection);
    uint32_t clipboardFeatureMask =
        (clipboardLocalToRemote ? CLIPRDR_FLAG_LOCAL_TO_REMOTE : 0U) |
        (clipboardRemoteToLocal ? CLIPRDR_FLAG_REMOTE_TO_LOCAL : 0U);
    if (settings->clipboardFiles) {
        clipboardFeatureMask |=
            (clipboardLocalToRemote ? CLIPRDR_FLAG_LOCAL_TO_REMOTE_FILES : 0U) |
            (clipboardRemoteToLocal ? CLIPRDR_FLAG_REMOTE_TO_LOCAL_FILES : 0U);
    }
    if (hasGateway) {
        if (settings->gatewayPort == 0U ||
            (!settings->gatewayUseSameCredentials &&
             (!FFRStringIsValid(settings->gatewayUsername,
                                FFR_MAX_GATEWAY_USERNAME_LENGTH, false) ||
              !FFRStringIsValid(settings->gatewayDomain,
                                FFR_MAX_GATEWAY_DOMAIN_LENGTH, true) ||
              !FFRStringIsValid(settings->gatewayPassword,
                                FFR_MAX_GATEWAY_PASSWORD_LENGTH, true)))) {
            return FFR_RESULT_INVALID_ARGUMENT;
        }
    }
    if (!FFRSessionIsOwnedByCurrentThread(session)) {
        return FFR_RESULT_THREAD_VIOLATION;
    }
    if (session->state != FFR_SESSION_STATE_CREATED &&
        session->state != FFR_SESSION_STATE_CONFIGURED) {
        return FFR_RESULT_INVALID_STATE;
    }

    rdpSettings *target = session->instance->context->settings;
    char resolvedRedirectedDirectory[PATH_MAX] = {0};
    if (!FFRResolveExistingDirectory(settings->redirectedDirectoryPath,
                                     resolvedRedirectedDirectory)) {
        return FFR_RESULT_INVALID_ARGUMENT;
    }
    const bool hasRedirectedDirectory = settings->redirectedDirectoryPath != NULL;
    const BOOL updated =
        freerdp_settings_set_string(target, FreeRDP_ServerHostname, settings->hostname) &&
        freerdp_settings_set_uint32(target, FreeRDP_ServerPort, settings->port) &&
        FFRSetIdentity(target, FreeRDP_Username, FreeRDP_Domain,
                       settings->username, settings->domain) &&
        freerdp_settings_set_string(target, FreeRDP_Password, settings->password) &&
        freerdp_settings_set_string(target, FreeRDP_ConfigPath,
                                    settings->certificateStorePath) &&
        freerdp_settings_set_bool(target, FreeRDP_TlsSecurity, TRUE) &&
        freerdp_settings_set_bool(target, FreeRDP_NlaSecurity, TRUE) &&
        freerdp_settings_set_bool(target, FreeRDP_RdpSecurity, FALSE) &&
        freerdp_settings_set_bool(target, FreeRDP_IgnoreCertificate, FALSE) &&
        freerdp_settings_set_bool(target, FreeRDP_AutoAcceptCertificate, FALSE) &&
        freerdp_settings_set_bool(target, FreeRDP_CertificateCallbackPreferPEM, FALSE) &&
        freerdp_settings_set_bool(target, FreeRDP_NetworkAutoDetect, FALSE) &&
        freerdp_settings_set_bool(target, FreeRDP_SupportHeartbeatPdu, FALSE) &&
        freerdp_settings_set_bool(target, FreeRDP_SupportMultitransport, FALSE) &&
        freerdp_settings_set_bool(target, FreeRDP_SupportGraphicsPipeline,
                                  enableGraphicsPipeline) &&
        freerdp_settings_set_bool(target, FreeRDP_GfxProgressive,
                                  enableGraphicsPipeline) &&
        freerdp_settings_set_bool(target, FreeRDP_GfxProgressiveV2,
                                  enableGraphicsPipeline) &&
        freerdp_settings_set_bool(target, FreeRDP_GfxH264,
                                  enableGraphicsPipeline) &&
        freerdp_settings_set_bool(target, FreeRDP_GfxAVC444,
                                  enableGraphicsPipeline) &&
        freerdp_settings_set_bool(target, FreeRDP_GfxAVC444v2,
                                  enableGraphicsPipeline) &&
        freerdp_settings_set_bool(target, FreeRDP_FastPathOutput, TRUE) &&
        freerdp_settings_set_bool(target, FreeRDP_FrameMarkerCommandEnabled, TRUE) &&
        freerdp_settings_set_bool(target, FreeRDP_SupportDynamicTimeZone, TRUE) &&
        freerdp_settings_set_uint32(target, FreeRDP_KeyboardLayout, 0U) &&
        freerdp_settings_set_uint32(target, FreeRDP_KeyboardType,
                                    WINPR_KBD_TYPE_IBM_ENHANCED) &&
        freerdp_settings_set_uint32(target, FreeRDP_KeyboardSubType, 0U) &&
        freerdp_settings_set_uint32(target, FreeRDP_KeyboardFunctionKey, 12U) &&
        freerdp_settings_set_bool(target, FreeRDP_DeviceRedirection,
                                  settings->audioPlayback || hasRedirectedDirectory) &&
        freerdp_settings_set_bool(target, FreeRDP_AudioPlayback,
                                  settings->audioPlayback) &&
        freerdp_settings_set_bool(target, FreeRDP_AudioCapture,
                                  hasMicrophone) &&
        freerdp_settings_set_bool(target, FreeRDP_RedirectDrives, FALSE) &&
        freerdp_settings_set_bool(target, FreeRDP_RedirectHomeDrive, FALSE) &&
        freerdp_settings_set_bool(target, FreeRDP_RedirectClipboard,
                                  hasClipboard) &&
        freerdp_settings_set_uint32(target, FreeRDP_ClipboardFeatureMask,
                                    clipboardFeatureMask) &&
        freerdp_settings_set_bool(target, FreeRDP_SupportDynamicChannels,
                                  TRUE) &&
        freerdp_settings_set_bool(target, FreeRDP_SupportDisplayControl,
                                  settings->dynamicResolution) &&
        freerdp_settings_set_bool(target, FreeRDP_DynamicResolutionUpdate,
                                  settings->dynamicResolution) &&
        (!hasInitialDesktopSize ||
         (freerdp_settings_set_uint32(target, FreeRDP_DesktopWidth,
                                      settings->desktopWidth) &&
          freerdp_settings_set_uint32(target, FreeRDP_DesktopHeight,
                                      settings->desktopHeight))) &&
        (settings->desktopScaleFactor == 0U ||
         freerdp_settings_set_uint32(target, FreeRDP_DesktopScaleFactor,
                                     settings->desktopScaleFactor)) &&
        (settings->deviceScaleFactor == 0U ||
         freerdp_settings_set_uint32(target, FreeRDP_DeviceScaleFactor,
                                     settings->deviceScaleFactor)) &&
        freerdp_settings_set_bool(target, FreeRDP_GatewayEnabled, hasGateway) &&
        freerdp_settings_set_bool(target, FreeRDP_GatewayBypassLocal, FALSE) &&
        freerdp_settings_set_uint32(target, FreeRDP_GatewayUsageMethod,
                                    hasGateway ? TSC_PROXY_MODE_DIRECT
                                               : TSC_PROXY_MODE_NONE_DIRECT) &&
        freerdp_settings_set_uint32(target, FreeRDP_GatewayCredentialsSource,
                                    TSC_PROXY_CREDS_MODE_USERPASS) &&
        freerdp_settings_set_bool(target, FreeRDP_GatewayUseSameCredentials,
                                  hasGateway && settings->gatewayUseSameCredentials) &&
        freerdp_settings_set_bool(target, FreeRDP_GatewayRpcTransport, hasGateway) &&
        freerdp_settings_set_bool(target, FreeRDP_GatewayHttpTransport, hasGateway) &&
        freerdp_settings_set_bool(target, FreeRDP_GatewayUdpTransport, FALSE) &&
        freerdp_settings_set_bool(target, FreeRDP_GatewayHttpUseWebsockets, FALSE) &&
        freerdp_settings_set_bool(target, FreeRDP_GatewayArmTransport, FALSE) &&
        freerdp_settings_set_bool(target, FreeRDP_RemoteApplicationMode,
                                  hasRemoteApp) &&
        freerdp_settings_set_uint32(target, FreeRDP_RemoteApplicationExpandCmdLine,
                                    0U) &&
        freerdp_settings_set_uint32(target,
                                    FreeRDP_RemoteApplicationExpandWorkingDir,
                                    0U);
    if (!updated) {
        return FFR_RESULT_SETTINGS_FAILED;
    }
    if (hasGateway) {
        const BOOL gatewayUpdated =
            freerdp_settings_set_string(target, FreeRDP_GatewayHostname,
                                        settings->gatewayHostname) &&
            freerdp_settings_set_uint32(target, FreeRDP_GatewayPort,
                                        settings->gatewayPort);
        if (!gatewayUpdated) {
            return FFR_RESULT_SETTINGS_FAILED;
        }
        if (!settings->gatewayUseSameCredentials) {
            const BOOL gatewayCredentialsUpdated =
                FFRSetIdentity(target, FreeRDP_GatewayUsername, FreeRDP_GatewayDomain,
                               settings->gatewayUsername, settings->gatewayDomain) &&
                freerdp_settings_set_string(target, FreeRDP_GatewayPassword,
                                            settings->gatewayPassword);
            if (!gatewayCredentialsUpdated) {
                return FFR_RESULT_SETTINGS_FAILED;
            }
        }
    }
    if (hasRedirectedDirectory) {
        const char *driveParams[] = {"drive", "Farframe", resolvedRedirectedDirectory};
        if (!freerdp_client_add_device_channel(target, 3U, driveParams)) {
            return FFR_RESULT_SETTINGS_FAILED;
        }
    }
    if (hasRemoteApp) {
        const BOOL remoteAppUpdated =
            freerdp_settings_set_string(target, FreeRDP_RemoteApplicationProgram,
                                        settings->remoteAppProgram) &&
            freerdp_settings_set_string(target, FreeRDP_RemoteApplicationCmdLine,
                                        settings->remoteAppArguments != NULL
                                            ? settings->remoteAppArguments
                                            : "") &&
            freerdp_settings_set_string(target,
                                        FreeRDP_RemoteApplicationWorkingDir,
                                        settings->remoteAppWorkingDirectory != NULL
                                            ? settings->remoteAppWorkingDirectory
                                            : "");
        if (!remoteAppUpdated) {
            return FFR_RESULT_SETTINGS_FAILED;
        }
    }
    if (settings->dynamicResolution &&
        !FFRAddDynamicChannel(target, DISP_CHANNEL_NAME)) {
        return FFR_RESULT_SETTINGS_FAILED;
    }
    if (!FFRAddDynamicChannel(target, FFR_TOOLS_CHANNEL_NAME)) {
        return FFR_RESULT_SETTINGS_FAILED;
    }
    if (hasClipboard &&
        !FFRAddStaticChannel(target, CLIPRDR_SVC_CHANNEL_NAME)) {
        return FFR_RESULT_SETTINGS_FAILED;
    }
    if (settings->audioPlayback &&
        (!FFRAddStaticChannel(target, RDPSND_CHANNEL_NAME) ||
         !FFRAddDynamicChannel(target, RDPSND_CHANNEL_NAME))) {
        return FFR_RESULT_SETTINGS_FAILED;
    }
    if (hasMicrophone &&
        !FFRAddAudinChannel(target, settings->microphoneDeviceName)) {
        return FFR_RESULT_SETTINGS_FAILED;
    }
    if (settings->rdpeiTouch &&
        !FFRAddDynamicChannel(target, RDPEI_CHANNEL_NAME)) {
        return FFR_RESULT_SETTINGS_FAILED;
    }
    if (hasRemoteApp && !FFRAddStaticChannel(target, RAIL_SVC_CHANNEL_NAME)) {
        return FFR_RESULT_SETTINGS_FAILED;
    }

    atomic_store_explicit(&session->cancellationRequested, false, memory_order_release);
    session->authenticationCallbacks = 0U;
    session->certificateRejected = false;
    session->certificateWasChanged = false;
    session->negotiatedSecurityProtocol = FFR_SECURITY_PROTOCOL_UNKNOWN;
    session->dynamicResolutionEnabled = settings->dynamicResolution;
    session->clipboardEnabled = hasClipboard;
    session->clipboardTextAllowed = settings->clipboardText;
    session->clipboardFormattedTextAllowed = settings->clipboardFormattedText;
    session->clipboardImagesAllowed = settings->clipboardImages;
    session->clipboardFilesAllowed = settings->clipboardFiles;
    session->clipboardLocalToRemote = clipboardLocalToRemote;
    session->clipboardRemoteToLocal = clipboardRemoteToLocal;
    FFRClearClipboardState(session);
    session->displayControl = NULL;
    session->displayControlActivated = false;
    session->graphicsPipeline = NULL;
    session->graphicsPipelineActive = false;
    session->rail = NULL;
    session->remoteAppConfigured = hasRemoteApp;
    session->remoteAppActivationCompleted = false;
    session->remoteAppLaunchRequested = false;
    atomic_store_explicit(&session->remoteAppExecutionFailed, false,
                          memory_order_release);
    atomic_store_explicit(&session->remoteAppExecutionResult, 0U,
                          memory_order_release);
    atomic_store_explicit(&session->remoteAppRawResult, 0U,
                          memory_order_release);
    session->rdpei = NULL;
    session->rdpeiEnabled = settings->rdpeiTouch;
    atomic_store_explicit(&session->rdpeiReady, false, memory_order_release);
    atomic_store_explicit(&session->rdpeiSuspended, false, memory_order_release);
    atomic_store_explicit(&session->rdpeiQuarantined, false, memory_order_release);
    session->toolsChannelCallback = NULL;
    atomic_store_explicit(&session->toolsReady, false, memory_order_release);
    atomic_store_explicit(&session->toolsCapabilities, 0U, memory_order_release);
    atomic_store_explicit(&session->toolsGeneration, 1U, memory_order_release);
    session->toolsTouchActive = false;
    session->toolsLastTouchContactCount = 0U;
    session->toolsLastTouchDesktopWidth = 0U;
    session->toolsLastTouchDesktopHeight = 0U;
    atomic_store_explicit(&session->rdpeiGeneration, 0U, memory_order_release);
    memset(session->activeTouchContacts, 0, sizeof(session->activeTouchContacts));
    for (size_t index = 0U; index < FFR_MAX_TOUCH_CONTACTS; index += 1U) {
        session->nativeTouchContactIds[index] = -1;
    }
    session->hasPendingResize = false;
    session->pendingResizeWidth = 0U;
    session->pendingResizeHeight = 0U;
    memset(session->pendingMonitorLayout, 0, sizeof(session->pendingMonitorLayout));
    session->pendingMonitorCount = 0U;
    session->instance->AuthenticateEx = FFRAuthenticate;
    session->instance->VerifyCertificateEx = FFRVerifyCertificate;
    session->instance->VerifyChangedCertificateEx = FFRVerifyChangedCertificate;
    /*
     * freerdp_connect() recreates context->channels immediately before the
     * protocol pre-connect phase. Loading addins here would populate the old
     * manager and then silently discard every channel. FreeRDP invokes this
     * callback after creating each replacement manager, including redirects.
     */
    session->instance->LoadChannels = FFRLoadChannels;
    session->state = FFR_SESSION_STATE_CONFIGURED;
    return FFR_RESULT_OK;
}

FFRResult FFRSessionConnect(FFRSession *session)
{
    if (session == NULL) {
        return FFR_RESULT_INVALID_ARGUMENT;
    }
    if (!FFRSessionIsOwnedByCurrentThread(session)) {
        return FFR_RESULT_THREAD_VIOLATION;
    }
    if (session->state != FFR_SESSION_STATE_CONFIGURED) {
        return FFR_RESULT_INVALID_STATE;
    }

    session->state = FFR_SESSION_STATE_CONNECTING;
    atomic_store_explicit(&session->connectionActive, true, memory_order_release);
    FFREmitEvent(session, FFR_EVENT_RESOLVING, FFR_RESULT_OK,
                 FFR_CONNECTION_FAILURE_NONE, 0U, NULL);
    FFREmitEvent(session, FFR_EVENT_CONNECTING, FFR_RESULT_OK,
                 FFR_CONNECTION_FAILURE_NONE, 0U, NULL);

    if (!freerdp_connect(session->instance)) {
        const uint32_t nativeError = freerdp_get_last_error(session->instance->context);
        const CONNECTION_STATE connectionState =
            freerdp_get_state(session->instance->context);
        const bool cancelled =
            atomic_load_explicit(&session->cancellationRequested, memory_order_acquire) ||
            nativeError == FREERDP_ERROR_CONNECT_CANCELLED;
        FFRConnectionFailure failure =
            FFRMapConnectionFailureForState(nativeError, connectionState);
        if (session->certificateRejected) {
            failure = session->certificateWasChanged
                ? FFR_CONNECTION_FAILURE_CERTIFICATE_CHANGED
                : FFR_CONNECTION_FAILURE_CERTIFICATE_REJECTED;
        } else if (cancelled) {
            failure = FFR_CONNECTION_FAILURE_CANCELLED;
        }
        const FFRResult result = cancelled ? FFR_RESULT_CANCELLED : FFR_RESULT_CONNECTION_FAILED;
        session->state = FFR_SESSION_STATE_FINISHED;
        atomic_store_explicit(&session->connectionActive, false, memory_order_release);
        FFREmitEvent(session, cancelled ? FFR_EVENT_DISCONNECTED : FFR_EVENT_FAILED,
                     result, failure, nativeError, NULL);
        return result;
    }

    const uint32_t selectedProtocol = freerdp_settings_get_uint32(
        session->instance->context->settings, FreeRDP_SelectedProtocol);
    session->negotiatedSecurityProtocol = FFRMapSecurityProtocol(selectedProtocol);
    session->state = FFR_SESSION_STATE_CONNECTED;
    atomic_store_explicit(&session->inputEnabled, true, memory_order_release);
    FFREmitEvent(session, FFR_EVENT_CONNECTED, FFR_RESULT_OK,
                 FFR_CONNECTION_FAILURE_NONE, 0U, NULL);

    FFRResult result = FFR_RESULT_OK;
    FFRConnectionFailure failure = FFR_CONNECTION_FAILURE_NONE;
    uint32_t nativeError = 0U;

    while (!atomic_load_explicit(&session->cancellationRequested, memory_order_acquire) &&
           !freerdp_shall_disconnect_context(session->instance->context)) {
        if (!FFRProcessPendingInput(session)) {
            result = FFR_RESULT_CONNECTION_FAILED;
            failure = FFR_CONNECTION_FAILURE_PROTOCOL;
            break;
        }
        if (!FFRSendPendingResize(session)) {
            result = FFR_RESULT_CONNECTION_FAILED;
            failure = FFR_CONNECTION_FAILURE_PROTOCOL;
            break;
        }

        HANDLE events[FFR_MAX_EVENT_HANDLES] = { 0 };
        const DWORD protocolCount = freerdp_get_event_handles(
            session->instance->context, events, FFR_MAX_EVENT_HANDLES - 1U);
        if (protocolCount == 0U || protocolCount >= FFR_MAX_EVENT_HANDLES) {
            result = FFR_RESULT_CONNECTION_FAILED;
            failure = FFR_CONNECTION_FAILURE_PROTOCOL;
            break;
        }
        events[protocolCount] = session->inputEvent;
        const DWORD count = protocolCount + 1U;

        const DWORD waitResult = WaitForMultipleObjects(count, events, FALSE, 100U);
        if (waitResult == WAIT_FAILED) {
            result = FFR_RESULT_CONNECTION_FAILED;
            failure = FFR_CONNECTION_FAILURE_PROTOCOL;
            break;
        }
        if (waitResult == WAIT_OBJECT_0 + protocolCount) {
            continue;
        }
        if (waitResult != WAIT_TIMEOUT &&
            !freerdp_check_event_handles(session->instance->context)) {
            result = FFR_RESULT_CONNECTION_FAILED;
            if (atomic_load_explicit(&session->remoteAppExecutionFailed,
                                     memory_order_acquire)) {
                nativeError = FFRRemoteAppNativeError(session);
                failure = FFR_CONNECTION_FAILURE_REMOTE_APP;
            } else {
                nativeError = freerdp_get_last_error(session->instance->context);
                failure = FFRMapConnectionFailure(nativeError);
            }
            break;
        }
        FFRRefreshRDPEIReady(session);
    }

    if (result == FFR_RESULT_OK &&
        atomic_load_explicit(&session->remoteAppExecutionFailed,
                             memory_order_acquire)) {
        nativeError = FFRRemoteAppNativeError(session);
        result = FFR_RESULT_CONNECTION_FAILED;
        failure = FFR_CONNECTION_FAILURE_REMOTE_APP;
    }

    if (result == FFR_RESULT_OK &&
        !atomic_load_explicit(&session->cancellationRequested,
                              memory_order_acquire)) {
        nativeError = freerdp_get_last_error(session->instance->context);
        if (!FFRConnectionEndedNormally(nativeError)) {
            result = FFR_RESULT_CONNECTION_FAILED;
            failure = FFRMapConnectionFailure(nativeError);
        }
    }

    atomic_store_explicit(&session->inputEnabled, false, memory_order_release);
    (void)FFRProcessPendingInput(session);
    FFRReleasePressedInputOnOwnerThread(session);

    const bool cancelled =
        atomic_load_explicit(&session->cancellationRequested, memory_order_acquire);
    FFREmitEvent(session, FFR_EVENT_DISCONNECTING, FFR_RESULT_OK,
                 FFR_CONNECTION_FAILURE_NONE, 0U, NULL);
    (void)freerdp_disconnect(session->instance);
    session->state = FFR_SESSION_STATE_FINISHED;
    atomic_store_explicit(&session->connectionActive, false, memory_order_release);

    if (cancelled) {
        result = FFR_RESULT_CANCELLED;
        failure = FFR_CONNECTION_FAILURE_CANCELLED;
    }
    FFREmitEvent(session,
                 result == FFR_RESULT_CONNECTION_FAILED ? FFR_EVENT_FAILED : FFR_EVENT_DISCONNECTED,
                 result, failure, nativeError, NULL);
    return result;
}

FFRResult FFRSessionRequestCancellation(FFRSession *session)
{
    if (session == NULL) {
        return FFR_RESULT_INVALID_ARGUMENT;
    }

    atomic_store_explicit(&session->cancellationRequested, true, memory_order_release);
    if (session->inputEvent != NULL) {
        (void)SetEvent(session->inputEvent);
    }
    if (pthread_mutex_lock(&session->decisionMutex) == 0) {
        pthread_cond_broadcast(&session->decisionCondition);
        pthread_mutex_unlock(&session->decisionMutex);
    }
    if (atomic_load_explicit(&session->connectionActive, memory_order_acquire) &&
        session->instance != NULL && session->instance->context != NULL) {
        (void)freerdp_abort_connect_context(session->instance->context);
    }
    return FFR_RESULT_OK;
}

FFRResult FFRSessionResolveCertificate(FFRSession *session,
                                       FFRCertificateDecision decision)
{
    if (session == NULL || decision < FFR_CERTIFICATE_REJECT ||
        decision > FFR_CERTIFICATE_ACCEPT_FOR_SESSION) {
        return FFR_RESULT_INVALID_ARGUMENT;
    }
    if (pthread_mutex_lock(&session->decisionMutex) != 0) {
        return FFR_RESULT_INVALID_STATE;
    }
    if (!session->waitingForCertificate || session->certificateDecisionReady) {
        pthread_mutex_unlock(&session->decisionMutex);
        return FFR_RESULT_INVALID_STATE;
    }

    session->certificateDecision = decision;
    session->certificateDecisionReady = true;
    pthread_cond_broadcast(&session->decisionCondition);
    pthread_mutex_unlock(&session->decisionMutex);
    return FFR_RESULT_OK;
}

FFRSecurityProtocol FFRSessionNegotiatedSecurityProtocol(const FFRSession *session)
{
    return session == NULL ? FFR_SECURITY_PROTOCOL_UNKNOWN
                           : session->negotiatedSecurityProtocol;
}

bool FFRSessionGraphicsPipelineRequested(const FFRSession *session)
{
    return session != NULL && session->instance != NULL &&
           session->instance->context != NULL &&
           session->instance->context->settings != NULL &&
           freerdp_settings_get_bool(session->instance->context->settings,
                                     FreeRDP_SupportGraphicsPipeline);
}

bool FFRSessionRDPEIRequested(const FFRSession *session)
{
    return session != NULL && session->rdpeiEnabled;
}

bool FFRSessionRDPEIAvailable(const FFRSession *session)
{
    if (session == NULL ||
        pthread_mutex_lock((pthread_mutex_t *)&session->rdpeiMutex) != 0) {
        return false;
    }
    const bool available = session->rdpei != NULL;
    pthread_mutex_unlock((pthread_mutex_t *)&session->rdpeiMutex);
    return available;
}

bool FFRSessionRDPEIReady(const FFRSession *session)
{
    return session != NULL &&
           atomic_load_explicit(&session->rdpeiReady, memory_order_acquire);
}

bool FFRSessionRDPEISuspended(const FFRSession *session)
{
    return session != NULL &&
           atomic_load_explicit(&session->rdpeiSuspended, memory_order_acquire);
}
