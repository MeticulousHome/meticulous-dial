#include "profile_sync.h"

#include "crypto.h"
#include "model.h"
#include "service.h"
#include "storage.h"

#include <QCryptographicHash>
#include <QFile>
#include <QMutexLocker>
#include <QSet>
#include <QStringList>

#include <algorithm>
#include <charconv>
#include <cmath>
#include <string>

namespace community {

namespace {
const QByteArray kJsonType = QByteArrayLiteral("application/json");
const QStringList kVolatileKeys = {QStringLiteral("isLast"), QStringLiteral("last_changed"), QStringLiteral("temporary")};

QStringList uniqueSortedKeys(const JsonValue &object)
{
    QStringList keys;
    QSet<QString> seen;
    for (int i = 0; i < object.size(); ++i) {
        const QString key = object.keyAt(i);
        if (!seen.contains(key)) {
            seen.insert(key);
            keys.append(key);
        }
    }
    // JavaScript's default sort compares UTF-16 code units, as QString's operator< does.
    std::sort(keys.begin(), keys.end());
    return keys;
}

void writeCanonical(QByteArray &out, const JsonValue &value, bool topLevel)
{
    switch (value.type()) {
    case JsonValue::Type::Null: out.append("null"); return;
    case JsonValue::Type::Bool: out.append(*value.asBool() ? "true" : "false"); return;
    case JsonValue::Type::PosInt:
    case JsonValue::Type::NegInt:
    case JsonValue::Type::Float: out.append(javascriptNumber(*value.asF64())); return;
    case JsonValue::Type::String: writeJsonString(out, value.stringRef()); return;
    case JsonValue::Type::Array:
        out.append('[');
        for (int i = 0; i < value.size(); ++i) {
            if (i)
                out.append(',');
            writeCanonical(out, value.at(i), false);
        }
        out.append(']');
        return;
    case JsonValue::Type::Object: {
        out.append('{');
        bool first = true;
        for (const QString &key : uniqueSortedKeys(value)) {
            if (topLevel && kVolatileKeys.contains(key))
                continue;
            if (!first)
                out.append(',');
            first = false;
            writeJsonString(out, key);
            out.append(':');
            writeCanonical(out, *value.get(key), false);
        }
        out.append('}');
        return;
    }
    }
}

QByteArray idTarget(const QString &id)
{
    return "/api/v1/profile/get/" + QUrl::toPercentEncoding(id);
}

std::optional<QString> stringField(const JsonValue &value, const char *key)
{
    const JsonValue *field = value.get(QString::fromLatin1(key));
    return field ? field->asString() : std::nullopt;
}
}   // namespace

// --- pure rules -------------------------------------------------------------------------------

QByteArray javascriptNumber(double value)
{
    if (!std::isfinite(value))
        return QByteArrayLiteral("null");
    if (value == 0)
        return QByteArrayLiteral("0");   // -0 too
    QByteArray sign;
    if (value < 0) {
        sign = "-";
        value = -value;
    }
    // The shortest digits that round-trip, as ECMAScript's Number::toString picks them.
    char buffer[64];
    const auto result = std::to_chars(buffer, buffer + sizeof buffer, value, std::chars_format::scientific);
    const std::string text(buffer, result.ptr);
    const auto e = text.find('e');
    std::string digits;
    for (char c : text.substr(0, e))
        if (c != '.')
            digits.push_back(c);
    while (digits.size() > 1 && digits.back() == '0')
        digits.pop_back();
    const int exponent = std::stoi(text.substr(e + 1));
    const int k = int(digits.size());
    const int n = exponent + 1;
    std::string out;
    if (k <= n && n <= 21) {
        out = digits + std::string(size_t(n - k), '0');
    } else if (0 < n && n <= 21) {
        out = digits.substr(0, size_t(n)) + "." + digits.substr(size_t(n));
    } else if (-6 < n && n <= 0) {
        out = "0." + std::string(size_t(-n), '0') + digits;
    } else {
        const int shown = n - 1;
        out = digits.substr(0, 1);
        if (k > 1)
            out += "." + digits.substr(1);
        out += shown >= 0 ? "e+" : "e-";
        out += std::to_string(std::abs(shown));
    }
    return sign + QByteArray::fromStdString(out);
}

QString profileChecksum(const JsonValue &profile)
{
    QByteArray canonical;
    writeCanonical(canonical, profile, true);
    return QString::fromLatin1(QCryptographicHash::hash(canonical, QCryptographicHash::Md5).toHex());
}

QString profileChangeIdempotencyKey(const QString &installationId, const QString &machineProfileId,
                                    const QString &state)
{
    const QString message = QStringLiteral("meticulous-machine-profile-change-v1\n") + installationId.toLower() +
                            QLatin1Char('\n') + machineProfileId + QLatin1Char('\n') + state + QLatin1Char('\n');
    return crypto::sha256Hex(message.toUtf8());
}

JsonValue fillFromMachineCopy(JsonValue delivered, const JsonValue *machineCopy)
{
    if (!delivered.isObject() || !machineCopy || !machineCopy->isObject())
        return delivered;
    for (const char *key : {"author", "author_id"}) {
        const QString name = QString::fromLatin1(key);
        const JsonValue *mine = delivered.get(name);
        const JsonValue *theirs = machineCopy->get(name);
        if ((!mine || mine->isNull()) && theirs && !theirs->isNull())
            delivered.insert(name, *theirs);
    }
    const JsonValue *machineDisplay = machineCopy->get(QStringLiteral("display"));
    if (machineDisplay && machineDisplay->isObject()) {
        const JsonValue *existing = delivered.get(QStringLiteral("display"));
        JsonValue display = existing && existing->isObject() ? *existing : JsonValue::object();
        for (const char *key : {"image", "accentColor"}) {
            const QString name = QString::fromLatin1(key);
            const JsonValue *mine = display.get(name);
            const JsonValue *theirs = machineDisplay->get(name);
            const bool missing = !mine || mine->isNull() || (mine->isString() && mine->stringRef().isEmpty());
            if (missing && theirs && theirs->isString() && !theirs->stringRef().isEmpty())
                display.insert(name, *theirs);
        }
        delivered.insert(QStringLiteral("display"), display);
    }
    return delivered;
}

JsonValue withMachineBootDefaults(JsonValue profile)
{
    if (!profile.isObject())
        return profile;
    if (!profile.get(QStringLiteral("author")))
        profile.insert(QStringLiteral("author"), JsonValue::string(QString()));
    const JsonValue *authorId = profile.get(QStringLiteral("author_id"));
    if (!authorId || (authorId->isString() && authorId->stringRef().isEmpty()))
        profile.insert(QStringLiteral("author_id"), JsonValue::string(QString::fromLatin1(kZeroAuthorId)));
    const JsonValue *stages = profile.get(QStringLiteral("stages"));
    if (!stages) {
        profile.insert(QStringLiteral("stages"), JsonValue::array());
    } else if (stages->isArray()) {
        JsonValue keyed = JsonValue::array();
        for (int i = 0; i < stages->size(); ++i) {
            JsonValue stage = stages->at(i);
            if (stage.isObject() && !stage.get(QStringLiteral("key")))
                stage.insert(QStringLiteral("key"), JsonValue::string(crypto::newUuid()));
            keyed.append(stage);
        }
        profile.insert(QStringLiteral("stages"), keyed);
    }
    return profile;
}

std::optional<QHash<QString, JsonValue>> parseMachineProfileList(const JsonValue &value)
{
    if (!value.isArray())
        return std::nullopt;
    QHash<QString, JsonValue> profiles;
    for (int i = 0; i < value.size(); ++i) {
        const JsonValue &profile = value.at(i);
        if (!profile.isObject())
            continue;
        const auto id = stringField(profile, "id");
        if (!id || id->isEmpty() || id->size() > 500)
            continue;
        const auto brewType = stringField(profile, "brewType");
        const auto brewTypeSnake = stringField(profile, "brew_type");
        if ((brewType && *brewType != QLatin1String("espresso")) ||
            (brewTypeSnake && *brewTypeSnake != QLatin1String("espresso")))
            continue;
        profiles.insert(*id, profile);
    }
    return profiles;
}

QByteArray serializeProfileSyncState(const ProfileSyncState &state)
{
    JsonValue root = JsonValue::object();
    root.insert(QStringLiteral("version"), JsonValue::fromU64(1));
    root.insert(QStringLiteral("authorizationId"), JsonValue::optional(state.authorizationId));
    root.insert(QStringLiteral("enabled"), JsonValue::boolean(state.enabled));
    root.insert(QStringLiteral("baselined"), JsonValue::boolean(state.baselined));
    JsonValue profiles = JsonValue::object();
    for (auto it = state.profiles.constBegin(); it != state.profiles.constEnd(); ++it) {
        JsonValue entry = JsonValue::object();
        entry.insert(QStringLiteral("checksum"), JsonValue::string(it.value().checksum));
        entry.insert(QStringLiteral("communityVersionId"), JsonValue::optional(it.value().communityVersionId));
        profiles.insert(it.key(), entry);
    }
    root.insert(QStringLiteral("profiles"), profiles);
    return root.toJson(true);
}

std::optional<ProfileSyncState> parseProfileSyncState(const QByteArray &bytes)
{
    const auto parsed = parseJson(bytes);
    if (!parsed || !parsed->isObject() || (*parsed)[QStringLiteral("version")].asU64() != 1u)
        return std::nullopt;
    ProfileSyncState state;
    state.authorizationId = (*parsed)[QStringLiteral("authorizationId")].asString();
    state.enabled = (*parsed)[QStringLiteral("enabled")].asBool().value_or(false);
    state.baselined = (*parsed)[QStringLiteral("baselined")].asBool().value_or(false);
    const JsonValue &profiles = (*parsed)[QStringLiteral("profiles")];
    for (int i = 0; i < profiles.size() && profiles.isObject(); ++i) {
        const JsonValue &entry = profiles.valueAt(i);
        const auto checksum = entry[QStringLiteral("checksum")].asString();
        if (!checksum)
            return std::nullopt;
        state.profiles.insert(profiles.keyAt(i),
                              SyncedProfile{*checksum, entry[QStringLiteral("communityVersionId")].asString()});
    }
    return state;
}

// --- the worker step --------------------------------------------------------------------------

ProfileSync::ProfileSync(Config config) : m_config(std::move(config))
{
    QFile file(m_config.statePath);
    if (file.open(QIODevice::ReadOnly)) {
        if (const auto state = parseProfileSyncState(file.readAll()))
            m_state = *state;
    }
}

void ProfileSync::noteActivity()
{
    const qint64 now = m_config.clock();
    m_lastActivityAt.store(now);
    QMutexLocker locker(&m_mutex);
    // Bring an idle wait forward, but never cut a failure backoff short.
    if (m_failures == 0 && m_notBefore > now + kProfileSyncActiveSeconds)
        m_notBefore = now + kProfileSyncActiveSeconds;
}

ProfileSyncStatus ProfileSync::status() const
{
    QMutexLocker locker(&m_mutex);
    return ProfileSyncStatus{m_state.enabled, m_waiting, m_lastSyncAt, m_lastError};
}

ProfileSyncState ProfileSync::stateSnapshot() const
{
    QMutexLocker locker(&m_mutex);
    return m_state;
}

void ProfileSync::setStateForTests(const ProfileSyncState &state)
{
    QMutexLocker locker(&m_mutex);
    m_state = state;
}

qint64 ProfileSync::notBefore() const
{
    QMutexLocker locker(&m_mutex);
    return m_notBefore;
}

void ProfileSync::persist(const ProfileSyncState &next)
{
    {
        QMutexLocker locker(&m_mutex);
        if (next == m_state)
            return;
        m_state = next;
    }
    if (!storage::writePrivateFileAtomic(m_config.statePath, serializeProfileSyncState(next)))
        qWarning("[ProfileSync] state_persist_failed");
}

void ProfileSync::schedule(qint64 delaySeconds)
{
    QMutexLocker locker(&m_mutex);
    m_notBefore = m_config.clock() + std::max<qint64>(delaySeconds, 1);
}

void ProfileSync::fail(const QString &category, std::optional<qint64> retryAfter)
{
    QMutexLocker locker(&m_mutex);
    m_failures = std::min<quint32>(m_failures + 1, 16);
    const qint64 backoff = std::min<qint64>(qint64(1) << std::min<quint32>(m_failures + 2, 9), kProfileSyncMaxBackoffSeconds);
    m_notBefore = m_config.clock() + std::max<qint64>(retryAfter.value_or(backoff), 1);
    m_lastError = category;
    qWarning("[ProfileSync] failed category=%s", qUtf8Printable(category));
}

void ProfileSync::clearPass()
{
    QMutexLocker locker(&m_mutex);
    m_pass.reset();
    m_passExpiresAt = 0;
}

void ProfileSync::tick(HttpClient &http)
{
    const qint64 now = m_config.clock();
    {
        QMutexLocker locker(&m_mutex);
        if (now < m_notBefore)
            return;
    }
    const auto identity = m_config.identity();
    if (!identity) {
        schedule(kProfileSyncActiveSeconds);
        return;
    }
    // A new pairing (or a disconnect and re-pair) starts from a fresh baseline.
    ProfileSyncState state = stateSnapshot();
    if (state.authorizationId != identity->authorizationId) {
        ProfileSyncState fresh;
        fresh.authorizationId = identity->authorizationId;
        persist(fresh);
        clearPass();
    }

    const Step step = run(http, *identity);
    switch (step) {
    case Step::Failed:
        return;   // fail() scheduled the backoff
    case Step::Off:
        schedule(kProfileSyncOffRecheckSeconds);
        break;
    case Step::Again:
        schedule(1);
        break;
    case Step::Done: {
        const bool active = m_config.clock() - m_lastActivityAt.load() < kProfileSyncActivityWindowSeconds;
        schedule(active ? kProfileSyncActiveSeconds : kProfileSyncIdleSeconds);
        break;
    }
    }
    QMutexLocker locker(&m_mutex);
    m_failures = 0;
    if (step != Step::Off) {
        m_lastSyncAt = m_config.clock();
        m_lastError.reset();
    }
}

ProfileSync::Step ProfileSync::run(HttpClient &http, const SigningIdentity &identity)
{
    Step step = Step::Done;
    const auto pass = ensurePass(http, identity, &step);
    if (!pass)
        return step;

    const auto machine = fetchMachineProfiles(http);
    if (!machine) {
        fail(QStringLiteral("machine_profiles_unavailable"), std::nullopt);
        return Step::Failed;
    }
    ProfileSyncState state = stateSnapshot();
    if (!state.enabled || !state.baselined) {
        // First scan with sync on: record what is on the machine, upload nothing.
        state.enabled = true;
        state.baselined = true;
        state.profiles.clear();
        for (auto it = machine->constBegin(); it != machine->constEnd(); ++it)
            state.profiles.insert(it.key(), SyncedProfile{profileChecksum(it.value()), std::nullopt});
        persist(state);
    } else {
        const Step uploaded = uploadChanges(http, identity, *pass, *machine);
        if (uploaded != Step::Done)
            return uploaded;
    }
    return pollAndDeliver(http, identity, *pass);
}

std::optional<QString> ProfileSync::ensurePass(HttpClient &http, const SigningIdentity &identity, Step *step)
{
    {
        QMutexLocker locker(&m_mutex);
        if (m_pass && m_passExpiresAt > m_config.clock() + 20)
            return m_pass;
    }
    HttpRequest request;
    request.method = "POST";
    request.url = urlWithPath(m_config.communityBase, QString::fromLatin1(kTokenPath));
    request.headers.append({"Content-Type", kJsonType});
    const QByteArray body = QByteArray(kProfileSyncTokenBody);
    RequestFailure failure;
    if (!signedHeaders(identity.keyId, identity.keyVersion, identity.privateSeed, identity.timestamp,
                       QStringLiteral("POST"), QString::fromLatin1(kTokenPath), body, &request.headers, &failure)) {
        fail(failure.category, std::nullopt);
        *step = Step::Failed;
        return std::nullopt;
    }
    request.body = body;
    request.hasBody = true;
    request.maxBodyBytes = kMaxControlResponseBytes;
    const HttpResponse response = http.send(request);
    if (!response.received) {
        fail(QStringLiteral("profile_sync_network"), std::nullopt);
        *step = Step::Failed;
        return std::nullopt;
    }
    m_config.serverTime(response);
    if (response.status == 403 || response.status == 400 || response.status == 404) {
        // Sync is off for this machine (403), or this Community predates profile sync (400/404).
        resetBaseline();
        *step = Step::Off;
        return std::nullopt;
    }
    const auto parsed = parseControlResponse(response);
    const auto token = response.isSuccess() && parsed ? parseTokenResponse(*parsed) : std::nullopt;
    if (!token) {
        const auto retryAfter = response.header("retry-after");
        fail(QStringLiteral("profile_sync_pass_failed"), retryAfter ? parseI64(*retryAfter) : std::nullopt);
        *step = Step::Failed;
        return std::nullopt;
    }
    QMutexLocker locker(&m_mutex);
    m_pass = *token;
    m_passExpiresAt = m_config.clock() + kAccessTokenLifetimeSeconds;
    return token;
}

std::optional<QHash<QString, JsonValue>> ProfileSync::fetchMachineProfiles(HttpClient &http)
{
    HttpRequest request;
    request.url = m_config.machineBase;
    request.target = QByteArrayLiteral("/api/v1/profile/list?full=true");
    request.maxBodyBytes = kMaxMachineProfileListBytes;
    for (int attempt = 0; attempt < 2; ++attempt) {   // the machine writes profile files non-atomically
        const HttpResponse response = http.send(request);
        if (!response.received || !response.isSuccess() || response.bodyCut || response.bodyFailed)
            return std::nullopt;
        if (const auto parsed = parseJson(response.body))
            return parseMachineProfileList(*parsed);
    }
    return std::nullopt;
}

std::optional<JsonValue> ProfileSync::fetchMachineProfile(HttpClient &http, const QString &id, bool *missing)
{
    // Read through the full list: /api/v1/profile/get/{id} only matches hex-and-dash ids on both backends.
    *missing = false;
    const auto profiles = fetchMachineProfiles(http);
    if (!profiles)
        return std::nullopt;
    const auto found = profiles->constFind(id);
    if (found == profiles->constEnd()) {
        *missing = true;
        return std::nullopt;
    }
    return found.value();
}

void ProfileSync::resetBaseline()
{
    clearPass();
    ProfileSyncState state = stateSnapshot();
    if (state.enabled || state.baselined || !state.profiles.isEmpty()) {
        state.enabled = false;
        state.baselined = false;
        state.profiles.clear();
        persist(state);
    }
}

bool ProfileSync::signedPost(HttpClient &http, const SigningIdentity &identity, const QString &pass,
                             const QString &path, const QByteArray &body, const QByteArray &idempotencyKey,
                             HttpResponse *response)
{
    HttpRequest request;
    request.method = "POST";
    request.url = urlWithPath(m_config.communityBase, path);
    request.headers.append({"Content-Type", kJsonType});
    request.headers.append({"Authorization", QByteArrayLiteral("Bearer ") + pass.toUtf8()});
    RequestFailure failure;
    const auto fresh = m_config.identity();
    const qint64 timestamp = fresh ? fresh->timestamp : identity.timestamp;
    if (!signedHeaders(identity.keyId, identity.keyVersion, identity.privateSeed, timestamp, QStringLiteral("POST"),
                       path, body, &request.headers, &failure)) {
        fail(failure.category, std::nullopt);
        return false;
    }
    if (!idempotencyKey.isEmpty())
        request.headers.append({"x-meticulous-idempotency-key", idempotencyKey});
    request.body = body;
    request.hasBody = true;
    request.maxBodyBytes = kMaxControlResponseBytes;
    *response = http.send(request);
    if (!response->received) {
        fail(QStringLiteral("profile_sync_network"), std::nullopt);
        return false;
    }
    m_config.serverTime(*response);
    return true;
}

ProfileSync::Step ProfileSync::uploadChanges(HttpClient &http, const SigningIdentity &identity, const QString &pass,
                                             const QHash<QString, JsonValue> &machine)
{
    const ProfileSyncState state = stateSnapshot();
    QStringList changed;
    for (auto it = machine.constBegin(); it != machine.constEnd(); ++it) {
        const auto known = state.profiles.constFind(it.key());
        if (known == state.profiles.constEnd() || known->checksum != profileChecksum(it.value()))
            changed.append(it.key());
    }
    QStringList removed;
    for (auto it = state.profiles.constBegin(); it != state.profiles.constEnd(); ++it)
        if (!machine.contains(it.key()))
            removed.append(it.key());
    changed.sort();
    removed.sort();
    {
        QMutexLocker locker(&m_mutex);
        m_waiting = int(changed.size() + removed.size());
    }
    if (!changed.isEmpty() || !removed.isEmpty())
        noteActivity();

    int sent = 0;
    const qint64 started = m_config.clock();
    const auto overBudget = [&] { return m_config.clock() - started >= kProfileSyncTickBudgetSeconds; };
    for (const QString &id : changed) {
        if (sent++ >= kMaxChangeUploadsPerTick || overBudget())
            return Step::Again;
        const auto entry = machine.constFind(id);
        const Step step = uploadChange(http, identity, pass, id, &entry.value());
        if (step != Step::Done)
            return step;
    }
    for (const QString &id : removed) {
        if (sent++ >= kMaxChangeUploadsPerTick || overBudget())
            return Step::Again;
        const Step step = uploadChange(http, identity, pass, id, nullptr);
        if (step != Step::Done)
            return step;
    }
    QMutexLocker locker(&m_mutex);
    m_waiting = 0;
    return Step::Done;
}

ProfileSync::Step ProfileSync::uploadChange(HttpClient &http, const SigningIdentity &identity, const QString &pass,
                                            const QString &id, const JsonValue *profile)
{
    const ProfileSyncState before = stateSnapshot();
    JsonValue body = JsonValue::object();
    QString stateKey;
    QString checksum;
    if (profile) {
        checksum = profileChecksum(*profile);
        stateKey = checksum;
        const auto known = before.profiles.constFind(id);
        body.insert(QStringLiteral("op"), JsonValue::string(QStringLiteral("upsert")));
        body.insert(QStringLiteral("machineProfileId"), JsonValue::string(id));
        body.insert(QStringLiteral("profileJson"), *profile);
        body.insert(QStringLiteral("baseCommunityVersionId"),
                    JsonValue::optional(known != before.profiles.constEnd() ? known->communityVersionId
                                                                            : std::optional<QString>()));
    } else {
        stateKey = QStringLiteral("delete");
        body.insert(QStringLiteral("op"), JsonValue::string(QStringLiteral("delete")));
        body.insert(QStringLiteral("machineProfileId"), JsonValue::string(id));
    }
    const QByteArray bytes = body.toJson(false);
    if (bytes.size() > 1024 * 1024) {
        // Too large for Community (images live as paths on the machine, so this is unusual): record it
        // as synced so it is not retried every tick.
        qWarning("[ProfileSync] change_too_large id=%s", qUtf8Printable(id));
        ProfileSyncState next = before;
        next.profiles.insert(id, SyncedProfile{checksum, std::nullopt});
        persist(next);
        return Step::Done;
    }
    HttpResponse response;
    if (!signedPost(http, identity, pass, QString::fromLatin1(kProfileSyncChangesPath), bytes,
                    profileChangeIdempotencyKey(identity.installationId, id, stateKey).toLatin1(), &response))
        return Step::Failed;

    if (response.status == 403) {
        resetBaseline();   // sync was turned off: the next time it is on starts from a fresh baseline
        return Step::Off;
    }
    if (response.status == 401) {
        clearPass();
        fail(QStringLiteral("profile_sync_unauthorized"), std::nullopt);
        return Step::Failed;
    }
    ProfileSyncState next = stateSnapshot();
    if (response.isSuccess()) {
        const auto parsed = parseControlResponse(response);
        const auto version = parsed ? (*parsed)[QStringLiteral("communityVersionId")].asString() : std::nullopt;
        if (profile) {
            const auto known = next.profiles.constFind(id);
            next.profiles.insert(id, SyncedProfile{checksum, version ? version
                                                     : known != next.profiles.constEnd() ? known->communityVersionId
                                                                                         : std::nullopt});
        } else {
            next.profiles.remove(id);
        }
        persist(next);
        return Step::Done;
    }
    if (response.status >= 400 && response.status < 500 && response.status != 408 && response.status != 409 &&
        response.status != 429) {
        // Community refused this body for good: do not resend it every tick.
        qWarning("[ProfileSync] change_rejected id=%s status=%d", qUtf8Printable(id), response.status);
        if (profile)
            next.profiles.insert(id, SyncedProfile{checksum, std::nullopt});
        else
            next.profiles.remove(id);
        persist(next);
        return Step::Done;
    }
    const auto retryAfter = response.header("retry-after");
    fail(QStringLiteral("profile_sync_change_failed"), retryAfter ? parseI64(*retryAfter) : std::nullopt);
    return Step::Failed;
}

ProfileSync::Step ProfileSync::pollAndDeliver(HttpClient &http, const SigningIdentity &identity, const QString &pass)
{
    HttpRequest request;
    request.url = urlWithPath(m_config.communityBase, QString::fromLatin1(kProfileSyncPath));
    request.headers.append({"Authorization", QByteArrayLiteral("Bearer ") + pass.toUtf8()});
    request.maxBodyBytes = kMaxDeliveryResponseBytes;
    const HttpResponse response = http.send(request);
    if (!response.received) {
        fail(QStringLiteral("profile_sync_network"), std::nullopt);
        return Step::Failed;
    }
    m_config.serverTime(response);
    if (response.status == 401) {
        clearPass();
        fail(QStringLiteral("profile_sync_unauthorized"), std::nullopt);
        return Step::Failed;
    }
    if (!response.isSuccess() || response.bodyCut || response.bodyFailed) {
        const auto retryAfter = response.header("retry-after");
        fail(QStringLiteral("profile_sync_poll_failed"), retryAfter ? parseI64(*retryAfter) : std::nullopt);
        return Step::Failed;
    }
    const auto parsed = parseJson(response.body);
    if (!parsed || !parsed->isObject()) {
        fail(QStringLiteral("profile_sync_poll_invalid"), std::nullopt);
        return Step::Failed;
    }
    if ((*parsed)[QStringLiteral("enabled")].asBool() == false) {
        resetBaseline();
        return Step::Off;
    }
    if ((*parsed)[QStringLiteral("retry")].asBool() == true)
        return Step::Again;
    const JsonValue &delivery = (*parsed)[QStringLiteral("delivery")];
    if (!delivery.isObject())
        return Step::Done;

    const auto id = delivery[QStringLiteral("id")].asString();
    const auto slot = delivery[QStringLiteral("machineProfileId")].asString();
    const auto mode = delivery[QStringLiteral("mode")].asString();
    const bool force = delivery[QStringLiteral("force")].asBool().value_or(false);
    const auto version = delivery[QStringLiteral("communityVersionId")].asString();
    const JsonValue &recipe = delivery[QStringLiteral("profileJson")];
    if (!id) {
        fail(QStringLiteral("profile_sync_delivery_invalid"), std::nullopt);
        return Step::Failed;
    }
    if (!slot || !mode || !recipe.isObject() || stringField(recipe, "id") != slot) {
        // Never retry a delivery that can never be installed: report it so the queue moves.
        return report(http, identity, pass, *id, QStringLiteral("refused"), std::nullopt,
                      QStringLiteral("invalid_delivery"))
                   ? Step::Again : Step::Failed;
    }
    noteActivity();
    if (m_extracting.load())
        return Step::Done;   // never write while brewing; the next tick tries again

    bool missing = false;
    const auto current = fetchMachineProfile(http, *slot, &missing);
    if (!current && !missing) {
        fail(QStringLiteral("machine_profile_unavailable"), std::nullopt);
        return Step::Failed;
    }
    const ProfileSyncState state = stateSnapshot();
    if (missing && *mode == QLatin1String("update")) {
        return report(http, identity, pass, *id, QStringLiteral("not_installed"), std::nullopt, std::nullopt)
                   ? Step::Again : Step::Failed;
    }
    if (current && !force) {
        const auto known = state.profiles.constFind(*slot);
        const QString machineChecksum = profileChecksum(*current);
        const bool alreadyThere = machineChecksum == profileChecksum(recipe);
        const bool untouched = known != state.profiles.constEnd() && known->checksum == machineChecksum;
        if (!alreadyThere && !untouched) {
            return report(http, identity, pass, *id, QStringLiteral("conflict"), machineChecksum, std::nullopt)
                       ? Step::Again : Step::Failed;
        }
        if (alreadyThere) {
            // The machine already holds this recipe (e.g. saved by the browser): no write needed.
            ProfileSyncState next = stateSnapshot();
            next.profiles.insert(*slot, SyncedProfile{machineChecksum, version});
            persist(next);
            return report(http, identity, pass, *id, QStringLiteral("delivered"), machineChecksum, std::nullopt)
                       ? Step::Again : Step::Failed;
        }
    }

    const JsonValue toSave = withMachineBootDefaults(fillFromMachineCopy(recipe, current ? &*current : nullptr));
    HttpRequest save;
    // One line, so scripts/check-backend-contract.mjs reads the method with the path.
    save.method = "POST"; save.url = urlWithPath(m_config.machineBase, QStringLiteral("/api/v1/profile/save"));
    save.headers.append({"Content-Type", kJsonType});
    save.headers.append({"X-Change-Id", QByteArray(kProfileSyncChangePrefix) + id->toLatin1()});
    save.body = toSave.toJson(false);
    save.hasBody = true;
    save.maxBodyBytes = kMaxControlResponseBytes;
    const HttpResponse saved = http.send(save);
    if (!saved.received || saved.status >= 500) {
        fail(QStringLiteral("machine_profile_save_unavailable"), std::nullopt);
        return Step::Failed;
    }
    if (!saved.isSuccess()) {
        QString reason = QString::fromUtf8(saved.body.left(400)).trimmed();
        if (const auto body = parseJson(saved.body)) {
            // The Rust backend: {"error":"failed to save profile","cause":"Image file too large"}.
            if (const auto cause = stringField(*body, "cause"))
                reason = *cause;
            else if (const auto error = stringField(*body, "error"))
                reason = *error;
            else if (const auto message = stringField(*body, "message"))
                reason = *message;
        }
        return report(http, identity, pass, *id, QStringLiteral("refused"), std::nullopt,
                      reason.isEmpty() ? std::nullopt : std::optional<QString>(reason.left(400)))
                   ? Step::Again : Step::Failed;
    }

    bool goneAgain = false;
    const auto readBack = fetchMachineProfile(http, *slot, &goneAgain);
    if (!readBack) {
        fail(QStringLiteral("machine_profile_readback_failed"), std::nullopt);
        return Step::Failed;
    }
    const QString readBackChecksum = profileChecksum(*readBack);
    ProfileSyncState next = stateSnapshot();
    next.profiles.insert(*slot, SyncedProfile{readBackChecksum, version});
    persist(next);
    return report(http, identity, pass, *id, QStringLiteral("delivered"), readBackChecksum, std::nullopt)
               ? Step::Again : Step::Failed;
}

bool ProfileSync::report(HttpClient &http, const SigningIdentity &identity, const QString &pass,
                         const QString &deliveryId, const QString &status, const std::optional<QString> &checksum,
                         const std::optional<QString> &reason)
{
    JsonValue body = JsonValue::object();
    body.insert(QStringLiteral("status"), JsonValue::string(status));
    body.insert(QStringLiteral("machineChecksum"), JsonValue::optional(checksum));
    body.insert(QStringLiteral("reason"), JsonValue::optional(reason));
    HttpResponse response;
    const QString path = QString::fromLatin1(kProfileSyncDeliveriesPath) + QLatin1Char('/') + deliveryId.toLower();
    if (!signedPost(http, identity, pass, path, body.toJson(false), QByteArray(), &response))
        return false;
    // Recorded, already recorded, or no longer pending: all mean "move on".
    if (response.isSuccess() || response.status == 400 || response.status == 404 || response.status == 409)
        return true;
    if (response.status == 401)
        clearPass();
    const auto retryAfter = response.header("retry-after");
    fail(QStringLiteral("profile_sync_report_failed"), retryAfter ? parseI64(*retryAfter) : std::nullopt);
    return false;
}

}   // namespace community
