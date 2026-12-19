#pragma once
#include <cstddef>

/* Small messages between party members, over the Steam connection the game
 * already has. Nothing links against Steam: each function is looked up by name
 * in the game's own steam_api64.dll, and a missing one only leaves sharing off.
 * Struct layouts follow Valve's GameNetworkingSockets steamnetworkingtypes.h.
 * https://partner.steamgames.com/doc/api/ISteamNetworkingMessages
 * All entry points are called on the game thread. */
class PartyShare {
#pragma pack(push, 1)
    struct Identity {
        int32_t type;
        int32_t size;
        union { uint64_t steamId; uint8_t raw[128]; };
    };
#pragma pack(pop)
    struct Message {
        void *data;
        int32_t size;
        uint32_t connection;
        Identity peer;
        int64_t connectionUserData;
        int64_t received;
        int64_t number;
        void *freeData;
        void *release;
        int32_t channel;
        int32_t flags;
        int64_t userData;
        uint16_t lane;
        uint16_t padding;
    };
    static_assert(sizeof(Identity) == 136, "SteamNetworkingIdentity size");
    static_assert(offsetof(Message, peer) == 16, "SteamNetworkingMessage_t peer");
    static_assert(offsetof(Message, connectionUserData) == 152, "SteamNetworkingMessage_t user data");
    static_assert(offsetof(Message, channel) == 192, "SteamNetworkingMessage_t channel");

    static constexpr int32_t STEAM_ID = 16; // k_ESteamNetworkingIdentityType_SteamID
    // Individual account, desktop instance, public universe. The low half is the account.
    static constexpr uint64_t ACCOUNT_BASE = 0x0110000100000000ULL;
    static constexpr int SEND_FLAGS = 8 | 32; // Reliable | AutoRestartBrokenSession
    static constexpr int ICE_ENABLE = 104;    // k_ESteamNetworkingConfig_P2P_Transport_ICE_Enable
    static constexpr int CHANNEL = 0x4450;

    int32_t (*steamUser)() = nullptr;
    void *(*messages)() = nullptr;
    void *(*utils)() = nullptr;
    int (*sendToUser)(void *, const Identity *, const void *, uint32_t, int, int) = nullptr;
    int (*receiveOnChannel)(void *, int, Message **, int) = nullptr;
    void (*releaseMessage)(Message *) = nullptr;
    bool (*closeSession)(void *, const Identity *) = nullptr;
    bool (*setGlobalInt)(void *, int, int32_t) = nullptr;
    bool opened = false;

    template <typename Function> static bool find(HMODULE library, const char *name, Function &function) {
        FARPROC address = GetProcAddress(library, name);
        static_assert(sizeof(function) == sizeof(address), "Function pointer width");
        std::memcpy(&function, &address, sizeof(function));
        return address != nullptr;
    }
    static Identity identity(int account) {
        Identity result = {};
        result.type = STEAM_ID;
        result.size = sizeof(uint64_t);
        result.steamId = ACCOUNT_BASE | static_cast<uint32_t>(account);
        return result;
    }
    // Ask each time: Steam can shut down before the game closes its window.
    void *channel() const { return opened && steamUser() ? messages() : nullptr; }

public:
    int open() {
        if (opened) return 0;
        HMODULE library = GetModuleHandleW(L"steam_api64.dll");
        if (!library) return ERROR_MOD_NOT_FOUND;
        if (!find(library, "SteamAPI_GetHSteamUser", steamUser)
            || !find(library, "SteamAPI_SteamNetworkingMessages_SteamAPI_v002", messages)
            || !find(library, "SteamAPI_SteamNetworkingUtils_SteamAPI_v004", utils)
            || !find(library, "SteamAPI_ISteamNetworkingMessages_SendMessageToUser", sendToUser)
            || !find(library, "SteamAPI_ISteamNetworkingMessages_ReceiveMessagesOnChannel", receiveOnChannel)
            || !find(library, "SteamAPI_SteamNetworkingMessage_t_Release", releaseMessage)
            || !find(library, "SteamAPI_ISteamNetworkingMessages_CloseSessionWithUser", closeSession)
            || !find(library, "SteamAPI_ISteamNetworkingUtils_SetGlobalConfigValueInt32", setGlobalInt))
            return ERROR_PROC_NOT_FOUND;
        if (!steamUser() || !messages() || !utils()) return ERROR_NOT_READY;
        // Valve's relays only: party members never learn each other's IP
        // address. Without that guarantee, do not share at all.
        if (!setGlobalInt(utils(), ICE_ENABLE, 0)) return ERROR_ACCESS_DENIED;
        opened = true;
        return 0;
    }
    // Returns Steam's EResult: 1 is success.
    int send(int account, const uint8_t *bytes, int length) {
        void *steam = channel();
        if (!steam || !account || !bytes || length <= 0) return 0;
        Identity peer = identity(account);
        return sendToUser(steam, &peer, bytes, static_cast<uint32_t>(length), SEND_FLAGS, CHANNEL);
    }
    // Returns the next message's length and its sender's account, or 0.
    int receive(uint8_t *buffer, int capacity, uint8_t *sender) {
        void *steam = channel();
        if (!steam || !buffer || !sender || capacity <= 0) return 0;
        Message *message = nullptr;
        while (receiveOnChannel(steam, CHANNEL, &message, 1) == 1 && message) {
            int length = 0;
            if (message->peer.type == STEAM_ID && (message->peer.steamId & ~0xffffffffULL) == ACCOUNT_BASE
                && message->data && message->size > 0 && message->size <= capacity) {
                length = message->size;
                uint32_t account = static_cast<uint32_t>(message->peer.steamId);
                std::memcpy(buffer, message->data, static_cast<size_t>(length));
                std::memcpy(sender, &account, sizeof(account));
            }
            releaseMessage(message);
            message = nullptr;
            if (length) return length;
        }
        return 0;
    }
    int close(int account) {
        void *steam = channel();
        if (!steam || !account) return 0;
        Identity peer = identity(account);
        return closeSession(steam, &peer) ? 1 : 0;
    }
};

static PartyShare partyShare;
static int share_open() { return partyShare.open(); }
static int share_send(int account, const uint8_t *bytes, int length) { return partyShare.send(account, bytes, length); }
static int share_receive(uint8_t *buffer, int capacity, uint8_t *sender) { return partyShare.receive(buffer, capacity, sender); }
static int share_close(int account) { return partyShare.close(account); }
