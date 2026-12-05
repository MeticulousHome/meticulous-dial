#pragma once

// Remote brew profile sync through the Dial's Community connection (Community's
// docs/machine-upload-v1.md, "Profile sync"). Espresso profiles only.
//
// Two directions, both started by the Dial:
//   * Community -> machine: poll GET /api/machine-uploads/v1/profile-sync with a profiles:sync pass;
//     install the one waiting recipe on the local backend (never while brewing, never over a machine
//     copy that changed since the last sync unless the member chose it), read it back, report.
//   * machine -> Community: compare the machine's espresso profiles with the checksums of the last
//     sync; upload each edit with the Community version it started from. The first scan after sync is
//     turned on (or after a new pairing) only records the baseline, so a resold machine never uploads
//     the previous owner's recipes.
//
// Independent of the shot uploader: its own pass, its own state file (profile-sync.json, so state.json
// stays byte-compatible with the Tauri Dial) and its own backoff, so a profile-sync failure never
// pauses shot uploads. Runs on the uploader's worker thread.

#include "http.h"
#include "json.h"

#include <QHash>
#include <QMutex>
#include <QString>
#include <QUrl>

#include <atomic>
#include <functional>
#include <optional>

namespace community {

class UploadService;

inline constexpr char kProfileSyncPath[] = "/api/machine-uploads/v1/profile-sync";
inline constexpr char kProfileSyncChangesPath[] = "/api/machine-uploads/v1/profile-sync/changes";
inline constexpr char kProfileSyncDeliveriesPath[] = "/api/machine-uploads/v1/profile-sync/deliveries";
inline constexpr char kProfileSyncTokenBody[] = "{\"contractVersion\":2,\"scope\":\"profiles:sync\"}";
inline constexpr char kProfileSyncChangePrefix[] = "community-sync:";
constexpr qint64 kProfileSyncActiveSeconds = 30;       // while someone is using the machine
constexpr qint64 kProfileSyncIdleSeconds = 300;        // otherwise
constexpr qint64 kProfileSyncActivityWindowSeconds = 30 * 60;
// Sync off, or a Community without it. A brew or a profile edit brings the next check forward to 30 s,
// so turning sync on reaches a machine in use quickly.
constexpr qint64 kProfileSyncOffRecheckSeconds = 15 * 60;
constexpr qint64 kProfileSyncTickBudgetSeconds = 20;   // then yield to the shot uploader
inline constexpr char kZeroAuthorId[] = "00000000-0000-0000-0000-000000000000";
constexpr qint64 kProfileSyncMaxBackoffSeconds = 300;
constexpr qint64 kMaxDeliveryResponseBytes = 12 * 1024 * 1024;
constexpr qint64 kMaxMachineProfileListBytes = 16 * 1024 * 1024;
constexpr int kMaxChangeUploadsPerTick = 5;

// --- pure rules (public for the unit tests) ---------------------------------------------------

// Community's profileContentChecksum: md5 hex of the key-sorted JSON (JavaScript JSON.stringify number
// and string rules, keys in UTF-16 order) after removing the top-level isLast, last_changed and temporary.
QString profileChecksum(const JsonValue &profile);
// JSON.stringify of a JavaScript number (every JSON number is a double in JavaScript).
QByteArray javascriptNumber(double value);
// sha256 of "meticulous-machine-profile-change-v1\n<installation id>\n<machine profile id>\n<state>\n".
QString profileChangeIdempotencyKey(const QString &installationId, const QString &machineProfileId,
                                    const QString &state);
// Fields the machine would otherwise randomize (picture, accent colour, author ids), taken from the
// machine's current copy when the delivery lacks them.
JsonValue fillFromMachineCopy(JsonValue delivered, const JsonValue *machineCopy);
// The defaults the machine backend adds when it loads profiles at boot (normalize_loaded_profile):
// author "", author_id the zero id when missing or empty, stages [] and a key on every stage. Applied
// before saving so a reboot does not rewrite a delivered profile into a "machine edit".
JsonValue withMachineBootDefaults(JsonValue profile);
// The espresso profiles of /api/v1/profile/list?full=true: id -> profile. Pour Over and entries
// without an id are skipped. nullopt when the body is not a list.
std::optional<QHash<QString, JsonValue>> parseMachineProfileList(const JsonValue &value);

struct SyncedProfile {
    QString checksum;
    std::optional<QString> communityVersionId;
    bool operator==(const SyncedProfile &o) const
    {
        return checksum == o.checksum && communityVersionId == o.communityVersionId;
    }
};

struct ProfileSyncState {
    std::optional<QString> authorizationId;   // the pairing this baseline belongs to
    bool enabled = false;
    bool baselined = false;
    QHash<QString, SyncedProfile> profiles;
    bool operator==(const ProfileSyncState &o) const
    {
        return authorizationId == o.authorizationId && enabled == o.enabled && baselined == o.baselined &&
               profiles == o.profiles;
    }
};
QByteArray serializeProfileSyncState(const ProfileSyncState &state);
std::optional<ProfileSyncState> parseProfileSyncState(const QByteArray &bytes);

struct ProfileSyncStatus {
    bool enabled = false;
    int waiting = 0;   // machine edits not yet uploaded
    std::optional<qint64> lastSyncAt;
    std::optional<QString> lastError;
};

// What a tick needs from the shot uploader: the pairing's signing identity.
struct SigningIdentity {
    QString installationId;
    QString authorizationId;
    QString keyId;
    quint32 keyVersion = 0;
    QString privateSeed;
    qint64 timestamp = 0;   // now + the server clock offset
};

class ProfileSync
{
public:
    struct Config {
        QString statePath;   // <root>/profile-sync.json
        QUrl communityBase;
        QUrl machineBase;
        std::function<qint64()> clock;
        // The pairing's identity, nullopt when not paired or uploads are paused.
        std::function<std::optional<SigningIdentity>()> identity;
        // The server's clock from a Community response.
        std::function<void(const HttpResponse &)> serverTime;
    };
    explicit ProfileSync(Config config);

    // One step when due: scan the machine, upload edits, fetch and install one delivery.
    void tick(HttpClient &http);

    // Someone is using the machine (a brew, a profile edit): sync every 30 s for a while.
    void noteActivity();
    // The machine is extracting: deliveries wait.
    void setExtracting(bool extracting) { m_extracting.store(extracting); }
    ProfileSyncStatus status() const;

    // For the tests.
    ProfileSyncState stateSnapshot() const;
    void setStateForTests(const ProfileSyncState &state);
    qint64 notBefore() const;

private:
    enum class Step { Done, Again, Off, Failed };
    Step run(HttpClient &http, const SigningIdentity &identity);
    std::optional<QString> ensurePass(HttpClient &http, const SigningIdentity &identity, Step *step);
    std::optional<QHash<QString, JsonValue>> fetchMachineProfiles(HttpClient &http);
    std::optional<JsonValue> fetchMachineProfile(HttpClient &http, const QString &id, bool *missing);
    void resetBaseline();
    Step uploadChanges(HttpClient &http, const SigningIdentity &identity, const QString &pass,
                       const QHash<QString, JsonValue> &machine);
    Step uploadChange(HttpClient &http, const SigningIdentity &identity, const QString &pass, const QString &id,
                      const JsonValue *profile);
    Step pollAndDeliver(HttpClient &http, const SigningIdentity &identity, const QString &pass);
    bool report(HttpClient &http, const SigningIdentity &identity, const QString &pass, const QString &deliveryId,
                const QString &status, const std::optional<QString> &checksum, const std::optional<QString> &reason);
    bool signedPost(HttpClient &http, const SigningIdentity &identity, const QString &pass, const QString &path,
                    const QByteArray &body, const QByteArray &idempotencyKey, HttpResponse *response);
    void persist(const ProfileSyncState &next);
    void schedule(qint64 delaySeconds);
    void fail(const QString &category, std::optional<qint64> retryAfter);
    void clearPass();

    const Config m_config;
    std::atomic<bool> m_extracting{false};
    std::atomic<qint64> m_lastActivityAt{0};

    mutable QMutex m_mutex;
    ProfileSyncState m_state;
    std::optional<QString> m_pass;
    qint64 m_passExpiresAt = 0;
    qint64 m_notBefore = 0;
    quint32 m_failures = 0;
    int m_waiting = 0;
    std::optional<qint64> m_lastSyncAt;
    std::optional<QString> m_lastError;
};

}   // namespace community
