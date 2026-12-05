// Remote profile sync (src/community/profile_sync.*) against an in-process fake machine and fake
// Community.
//
// 1. Regressions a member at the machine would see without these tests: a background delivery that
//    overwrites a recipe they just edited on the Dial, a delivery written mid-brew, their own machine
//    edit bounced back as a "new" edit, a resold machine uploading the previous owner's recipes, or a
//    sync failure that stops shot uploads (the step never touches the uploader's backoff).
// 2. Expected values come from Community's contract (docs/machine-upload-v1.md "Profile sync": paths,
//    the community-sync: change id, the report statuses) and from Community's own checksum function,
//    pinned by qt/tests/test-vectors/profile-checksum-v1.json (generated from
//    src/lib/profiles/profile-checksum.ts).
// 3. The existing suite has no profile sync at all; each case below fails if its rule is removed.

#include "community/json.h"
#include "community/model.h"
#include "community/profile_sync.h"

#include <QFile>
#include <QTemporaryDir>
#include <QtTest>

#include <functional>

using namespace community;

namespace {

struct Recorded {
    QByteArray method;
    QString path;
    QHash<QByteArray, QByteArray> headers;
    QByteArray body;
};

class FakeHttp final : public HttpClient
{
public:
    std::function<HttpResponse(const Recorded &)> handler;
    QVector<Recorded> requests;

    HttpResponse send(const HttpRequest &request) override
    {
        Recorded recorded;
        recorded.method = request.method;
        recorded.path = request.target.isEmpty() ? request.url.path() : QString::fromUtf8(request.target);
        for (const auto &header : request.headers)
            recorded.headers.insert(header.first.toLower(), header.second);
        recorded.body = request.body;
        requests.append(recorded);
        return handler ? handler(recorded) : reply(404, "{}");
    }

    static HttpResponse reply(int status, const QByteArray &body)
    {
        HttpResponse response;
        response.received = true;
        response.status = status;
        response.body = body;
        response.contentLength = body.size();
        return response;
    }

    QVector<Recorded> matching(const QString &path) const
    {
        QVector<Recorded> out;
        for (const auto &request : requests)
            if (request.path.startsWith(path))
                out.append(request);
        return out;
    }
};

JsonValue json(const QByteArray &text)
{
    const auto parsed = parseJson(text);
    return parsed ? *parsed : JsonValue();
}

const QByteArray kRecipe = "{\"id\":\"slot-1\",\"name\":\"Bloom\",\"stages\":[],\"display\":{\"image\":\"/api/v1/profile/image/a.png\"}}";
const QByteArray kEdited = "{\"id\":\"slot-1\",\"name\":\"Bloom\",\"stages\":[{\"name\":\"Brew\"}],\"display\":{\"image\":\"/api/v1/profile/image/a.png\"}}";

}   // namespace

class TestProfileSync : public QObject
{
    Q_OBJECT

    QTemporaryDir m_dir;
    qint64 m_now = 1800000000;
    std::optional<SigningIdentity> m_identity;
    QHash<QString, QByteArray> m_machine;   // id -> profile json on the fake machine
    QByteArray m_poll = "{\"enabled\":true,\"delivery\":null}";
    int m_tokenStatus = 200;
    int m_saveStatus = 200;
    int http_saved = 0;

    std::unique_ptr<ProfileSync> make()
    {
        ProfileSync::Config config;
        config.statePath = m_dir.path() + QStringLiteral("/profile-sync.json");
        config.communityBase = QUrl(QStringLiteral("https://community.test"));
        config.machineBase = QUrl(QStringLiteral("http://127.0.0.1:8080"));
        config.clock = [this] { return m_now; };
        config.identity = [this] { return m_identity; };
        config.serverTime = [](const HttpResponse &) {};
        return std::make_unique<ProfileSync>(std::move(config));
    }

    HttpResponse route(const Recorded &request)
    {
        if (request.path == QLatin1String(kTokenPath)) {
            if (m_tokenStatus != 200)
                return FakeHttp::reply(m_tokenStatus, "{\"error\":\"profile_sync_not_enabled\"}");
            return FakeHttp::reply(200, "{\"contractVersion\":2,\"scope\":\"profiles:sync\",\"tokenType\":\"Bearer\",\"accessToken\":\"a.b.c\",\"expiresAt\":\"x\"}");
        }
        if (request.path.startsWith(QLatin1String("/api/v1/profile/list"))) {
            QByteArray list = "[";
            bool first = true;
            for (auto it = m_machine.constBegin(); it != m_machine.constEnd(); ++it) {
                if (!first)
                    list += ",";
                first = false;
                list += it.value();
            }
            return FakeHttp::reply(200, list + "]");
        }
        if (request.path.startsWith(QLatin1String("/api/v1/profile/get/"))) {
            const QString id = QUrl::fromPercentEncoding(request.path.mid(20).toUtf8());
            return m_machine.contains(id) ? FakeHttp::reply(200, m_machine.value(id)) : FakeHttp::reply(404, "{}");
        }
        if (request.path == QLatin1String("/api/v1/profile/save")) {
            if (m_saveStatus != 200)
                return FakeHttp::reply(m_saveStatus, "{\"error\":\"Invalid profile: stage 1\"}");
            JsonValue saved = json(request.body);
            // The machine rewrites what it stores (here: an accent colour it picked).
            JsonValue display = saved[QStringLiteral("display")];
            if (!display.get(QStringLiteral("accentColor")))
                display.insert(QStringLiteral("accentColor"), JsonValue::string(QStringLiteral("#123456")));
            saved.insert(QStringLiteral("display"), display);
            m_machine.insert(*saved[QStringLiteral("id")].asString(), saved.toJson(false));
            return FakeHttp::reply(200, "{\"change_id\":\"x\"}");
        }
        if (request.path == QLatin1String(kProfileSyncPath))
            return FakeHttp::reply(200, m_poll);
        if (request.path == QLatin1String(kProfileSyncChangesPath))
            return FakeHttp::reply(200, "{\"outcome\":\"versioned\",\"communityVersionId\":\"v-new\"}");
        if (request.path.startsWith(QLatin1String(kProfileSyncDeliveriesPath)))
            return FakeHttp::reply(200, "{\"recorded\":true}");
        return FakeHttp::reply(404, "{}");
    }

    void tickDue(ProfileSync &sync, FakeHttp &http)
    {
        m_now = std::max(m_now, sync.notBefore());
        sync.tick(http);
    }

    QByteArray delivery(const char *mode, bool force = false, const QByteArray &recipe = kEdited)
    {
        return QByteArray("{\"enabled\":true,\"delivery\":{\"id\":\"11111111-2222-4333-8444-555555555555\",\"op\":\"upsert\",\"mode\":\"") +
               mode + "\",\"force\":" + (force ? "true" : "false") +
               ",\"machineProfileId\":\"slot-1\",\"communityVersionId\":\"v-7\",\"profileJson\":" + recipe + "}}";
    }

private slots:
    void init()
    {
        QFile::remove(m_dir.path() + QStringLiteral("/profile-sync.json"));
        const auto fresh = freshState();
        QVERIFY(fresh);
        m_identity = SigningIdentity{QStringLiteral("aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"),
                                     QStringLiteral("44444444-4444-4444-8444-444444444444"),
                                     QStringLiteral("22222222-2222-4222-8222-222222222222"), 3, fresh->privateSeed, m_now};
        m_machine = {{QStringLiteral("slot-1"), kRecipe}};
        m_poll = "{\"enabled\":true,\"delivery\":null}";
        m_tokenStatus = 200;
        m_saveStatus = 200;
        http_saved = 0;
    }

    void checksumMatchesCommunityVectors()
    {
        QFile file(QStringLiteral(DIAL_TEST_VECTORS_DIR "/profile-checksum-v1.json"));
        QVERIFY(file.open(QIODevice::ReadOnly));
        const JsonValue vectors = json(file.readAll());
        const JsonValue &cases = vectors[QStringLiteral("cases")];
        QVERIFY(cases.size() >= 9);
        for (int i = 0; i < cases.size(); ++i) {
            const JsonValue &entry = cases.at(i);
            const auto text = entry[QStringLiteral("json")].asString();
            QVERIFY(text);
            QCOMPARE(profileChecksum(json(text->toUtf8())), *entry[QStringLiteral("checksum")].asString());
        }
    }

    void numbersFollowJavaScript()
    {
        QCOMPARE(javascriptNumber(9.0), QByteArray("9"));
        QCOMPARE(javascriptNumber(0.1), QByteArray("0.1"));
        QCOMPARE(javascriptNumber(1e-7), QByteArray("1e-7"));
        QCOMPARE(javascriptNumber(1e21), QByteArray("1e+21"));
        QCOMPARE(javascriptNumber(123456789012.0), QByteArray("123456789012"));
        QCOMPARE(javascriptNumber(-0.0), QByteArray("0"));
        QCOMPARE(javascriptNumber(0.000001), QByteArray("0.000001"));
    }

    void firstScanRecordsBaselineAndUploadsNothing()
    {
        auto sync = make();
        FakeHttp http;
        http.handler = [this](const Recorded &r) { return route(r); };
        tickDue(*sync, http);
        QVERIFY(http.matching(QLatin1String(kProfileSyncChangesPath)).isEmpty());
        const ProfileSyncState state = sync->stateSnapshot();
        QVERIFY(state.baselined);
        QCOMPARE(state.profiles.value(QStringLiteral("slot-1")).checksum, profileChecksum(json(kRecipe)));
    }

    void machineEditUploadsWithItsBase()
    {
        auto sync = make();
        FakeHttp http;
        http.handler = [this](const Recorded &r) { return route(r); };
        tickDue(*sync, http);
        ProfileSyncState state = sync->stateSnapshot();
        state.profiles[QStringLiteral("slot-1")].communityVersionId = QStringLiteral("v-1");
        sync->setStateForTests(state);
        m_machine[QStringLiteral("slot-1")] = kEdited;
        tickDue(*sync, http);
        const auto uploads = http.matching(QLatin1String(kProfileSyncChangesPath));
        QCOMPARE(uploads.size(), 1);
        const JsonValue body = json(uploads.first().body);
        QCOMPARE(*body[QStringLiteral("baseCommunityVersionId")].asString(), QStringLiteral("v-1"));
        QCOMPARE(uploads.first().headers.value("x-meticulous-idempotency-key"),
                 profileChangeIdempotencyKey(m_identity->installationId, QStringLiteral("slot-1"),
                                             profileChecksum(json(kEdited))).toLatin1());
        QVERIFY(uploads.first().headers.contains("x-meticulous-signature"));
        QCOMPARE(*sync->stateSnapshot().profiles.value(QStringLiteral("slot-1")).communityVersionId, QStringLiteral("v-new"));
    }

    void deliveryInstallsReadsBackAndDoesNotEcho()
    {
        auto sync = make();
        FakeHttp http;
        http.handler = [this](const Recorded &r) { return route(r); };
        tickDue(*sync, http);   // baseline
        m_poll = delivery("update");
        tickDue(*sync, http);
        const auto saves = http.matching(QStringLiteral("/api/v1/profile/save"));
        QCOMPARE(saves.size(), 1);
        QCOMPARE(saves.first().headers.value("x-change-id"), QByteArray("community-sync:11111111-2222-4333-8444-555555555555"));
        // The picture the delivery lacked came from the machine's copy, not a random default.
        QCOMPARE(*json(saves.first().body)[QStringLiteral("display")][QStringLiteral("image")].asString(),
                 QStringLiteral("/api/v1/profile/image/a.png"));
        const auto reports = http.matching(QLatin1String(kProfileSyncDeliveriesPath));
        QCOMPARE(reports.size(), 1);
        QVERIFY(reports.first().path.endsWith(QStringLiteral("/11111111-2222-4333-8444-555555555555")));
        const JsonValue report = json(reports.first().body);
        QCOMPARE(*report[QStringLiteral("status")].asString(), QStringLiteral("delivered"));
        // The baseline is what the machine stored (with its own accent colour), not what was sent.
        const QString stored = profileChecksum(json(m_machine.value(QStringLiteral("slot-1"))));
        QCOMPARE(*report[QStringLiteral("machineChecksum")].asString(), stored);
        QCOMPARE(sync->stateSnapshot().profiles.value(QStringLiteral("slot-1")).checksum, stored);

        m_poll = "{\"enabled\":true,\"delivery\":null}";
        http.requests.clear();
        tickDue(*sync, http);
        QVERIFY(http.matching(QLatin1String(kProfileSyncChangesPath)).isEmpty());
    }

    void machineChangedSinceSyncIsAConflictNotAnOverwrite()
    {
        auto sync = make();
        FakeHttp http;
        http.handler = [this](const Recorded &r) { return route(r); };
        tickDue(*sync, http);   // baseline
        // The member edits on the Dial between the scan and the delivery: the list still shows the
        // synced copy, the pre-save read sees the edit.
        const QByteArray mine = "{\"id\":\"slot-1\",\"name\":\"Bloom\",\"stages\":[{\"name\":\"Mine\"}]}";
        int lists = 0;
        http.handler = [this, mine, &lists](const Recorded &r) {
            // First list read (the scan) shows the synced copy; the pre-save read sees the edit.
            if (r.path.startsWith(QLatin1String("/api/v1/profile/list")) && ++lists >= 2)
                return FakeHttp::reply(200, "[" + mine + "]");
            return route(r);
        };
        m_poll = delivery("update");
        tickDue(*sync, http);
        QVERIFY(http.matching(QStringLiteral("/api/v1/profile/save")).isEmpty());
        const auto reports = http.matching(QLatin1String(kProfileSyncDeliveriesPath));
        QCOMPARE(reports.size(), 1);
        QCOMPARE(*json(reports.first().body)[QStringLiteral("status")].asString(), QStringLiteral("conflict"));
    }

    void forcedDeliveryReplacesTheMachineCopy()
    {
        auto sync = make();
        FakeHttp http;
        http.handler = [this](const Recorded &r) { return route(r); };
        tickDue(*sync, http);
        const QByteArray mine = "{\"id\":\"slot-1\",\"name\":\"Bloom\",\"stages\":[{\"name\":\"Mine\"}]}";
        int lists = 0;
        http.handler = [this, mine, &lists](const Recorded &r) {
            if (r.path.startsWith(QLatin1String("/api/v1/profile/list")) && ++lists == 2 && http_saved == 0)
                return FakeHttp::reply(200, "[" + mine + "]");
            if (r.path == QLatin1String("/api/v1/profile/save"))
                ++http_saved;
            return route(r);
        };
        m_poll = delivery("update", true);
        tickDue(*sync, http);
        QCOMPARE(http.matching(QStringLiteral("/api/v1/profile/save")).size(), 1);
    }

    void updateNeverInstalls()
    {
        auto sync = make();
        FakeHttp http;
        http.handler = [this](const Recorded &r) { return route(r); };
        tickDue(*sync, http);
        m_machine.clear();
        ProfileSyncState state = sync->stateSnapshot();
        state.profiles.clear();
        sync->setStateForTests(state);
        m_poll = delivery("update");
        tickDue(*sync, http);
        QVERIFY(http.matching(QStringLiteral("/api/v1/profile/save")).isEmpty());
        const auto reports = http.matching(QLatin1String(kProfileSyncDeliveriesPath));
        QCOMPARE(reports.size(), 1);
        QCOMPARE(*json(reports.first().body)[QStringLiteral("status")].asString(), QStringLiteral("not_installed"));
    }

    void installCreatesAMissingProfile()
    {
        auto sync = make();
        FakeHttp http;
        http.handler = [this](const Recorded &r) { return route(r); };
        tickDue(*sync, http);
        m_machine.clear();
        ProfileSyncState state = sync->stateSnapshot();
        state.profiles.clear();
        sync->setStateForTests(state);
        m_poll = delivery("install");
        tickDue(*sync, http);
        QCOMPARE(http.matching(QStringLiteral("/api/v1/profile/save")).size(), 1);
    }

    void neverWritesWhileBrewing()
    {
        auto sync = make();
        FakeHttp http;
        http.handler = [this](const Recorded &r) { return route(r); };
        tickDue(*sync, http);
        sync->setExtracting(true);
        m_poll = delivery("update");
        tickDue(*sync, http);
        QVERIFY(http.matching(QStringLiteral("/api/v1/profile/save")).isEmpty());
        QVERIFY(http.matching(QLatin1String(kProfileSyncDeliveriesPath)).isEmpty());
        sync->setExtracting(false);
        tickDue(*sync, http);
        QCOMPARE(http.matching(QStringLiteral("/api/v1/profile/save")).size(), 1);
    }

    void refusedByTheMachineKeepsItsReason()
    {
        auto sync = make();
        FakeHttp http;
        http.handler = [this](const Recorded &r) { return route(r); };
        tickDue(*sync, http);
        m_saveStatus = 400;
        m_poll = delivery("update");
        tickDue(*sync, http);
        const auto reports = http.matching(QLatin1String(kProfileSyncDeliveriesPath));
        QCOMPARE(reports.size(), 1);
        const JsonValue report = json(reports.first().body);
        QCOMPARE(*report[QStringLiteral("status")].asString(), QStringLiteral("refused"));
        QCOMPARE(*report[QStringLiteral("reason")].asString(), QStringLiteral("Invalid profile: stage 1"));
    }

    void syncOffBacksOffWithoutTouchingTheMachine()
    {
        auto sync = make();
        FakeHttp http;
        http.handler = [this](const Recorded &r) { return route(r); };
        m_tokenStatus = 403;
        const qint64 start = m_now;
        tickDue(*sync, http);
        QCOMPARE(http.requests.size(), 1);   // the pass request only
        QCOMPARE(sync->notBefore(), start + kProfileSyncOffRecheckSeconds);
    }

    void notPairedDoesNothing()
    {
        auto sync = make();
        FakeHttp http;
        http.handler = [this](const Recorded &r) { return route(r); };
        m_identity.reset();
        tickDue(*sync, http);
        QVERIFY(http.requests.isEmpty());
    }

    void newPairingStartsFromAFreshBaseline()
    {
        auto sync = make();
        FakeHttp http;
        http.handler = [this](const Recorded &r) { return route(r); };
        tickDue(*sync, http);
        m_machine[QStringLiteral("slot-1")] = kEdited;
        m_identity->authorizationId = QStringLiteral("99999999-9999-4999-8999-999999999999");
        tickDue(*sync, http);
        QVERIFY(http.matching(QLatin1String(kProfileSyncChangesPath)).isEmpty());
        QCOMPARE(*sync->stateSnapshot().authorizationId, QStringLiteral("99999999-9999-4999-8999-999999999999"));
    }

    void communityFailureBacksOffOnItsOwn()
    {
        auto sync = make();
        FakeHttp http;
        http.handler = [](const Recorded &) { return FakeHttp::reply(503, "{\"error\":\"profile_sync_unavailable\"}"); };
        const qint64 start = m_now;
        tickDue(*sync, http);
        QVERIFY(sync->notBefore() > start);
        QCOMPARE(*sync->status().lastError, QStringLiteral("profile_sync_pass_failed"));
    }

    // Backend fact (meticulous-backend crates/profile/src/profiles.rs normalize_loaded_profile): at boot
    // the machine adds author "", the zero author_id and a key on every stage, then re-saves.
    void aRebootDoesNotTurnADeliveryIntoAMachineEdit()
    {
        auto sync = make();
        FakeHttp http;
        http.handler = [this](const Recorded &r) { return route(r); };
        tickDue(*sync, http);   // baseline
        m_poll = delivery("update", false, "{\"id\":\"slot-1\",\"name\":\"Bloom\",\"stages\":[{\"name\":\"Brew\"}]}");
        tickDue(*sync, http);
        QCOMPARE(http.matching(QStringLiteral("/api/v1/profile/save")).size(), 1);
        // Reboot: apply the backend's normalisation to what it stored.
        JsonValue stored = json(m_machine.value(QStringLiteral("slot-1")));
        QVERIFY(stored.get(QStringLiteral("author")));
        QCOMPARE(*stored[QStringLiteral("author_id")].asString(), QString::fromLatin1(kZeroAuthorId));
        QVERIFY(stored[QStringLiteral("stages")].at(0).get(QStringLiteral("key")));
        const QByteArray before = m_machine.value(QStringLiteral("slot-1"));
        m_machine[QStringLiteral("slot-1")] = withMachineBootDefaults(stored).toJson(false);
        QCOMPARE(profileChecksum(json(m_machine.value(QStringLiteral("slot-1")))), profileChecksum(json(before)));
        m_poll = "{\"enabled\":true,\"delivery\":null}";
        http.requests.clear();
        tickDue(*sync, http);
        QVERIFY(http.matching(QLatin1String(kProfileSyncChangesPath)).isEmpty());
    }

    void turningSyncOffAndOnTakesAFreshBaseline()
    {
        auto sync = make();
        FakeHttp http;
        http.handler = [this](const Recorded &r) { return route(r); };
        tickDue(*sync, http);   // baseline
        m_poll = "{\"enabled\":false,\"delivery\":null}";
        tickDue(*sync, http);   // the member turned sync off
        QVERIFY(!sync->stateSnapshot().baselined);
        m_machine[QStringLiteral("slot-1")] = kEdited;   // edited while off
        m_poll = "{\"enabled\":true,\"delivery\":null}";
        http.requests.clear();
        tickDue(*sync, http);   // back on: baseline again, upload nothing
        QVERIFY(http.matching(QLatin1String(kProfileSyncChangesPath)).isEmpty());
        QVERIFY(sync->stateSnapshot().baselined);
    }

    void anUninstallableDeliveryIsReportedNotRetriedForever()
    {
        auto sync = make();
        FakeHttp http;
        http.handler = [this](const Recorded &r) { return route(r); };
        tickDue(*sync, http);
        m_poll = "{\"enabled\":true,\"delivery\":{\"id\":\"11111111-2222-4333-8444-555555555555\",\"op\":\"upsert\",\"mode\":\"update\",\"machineProfileId\":\"slot-1\",\"profileJson\":{\"id\":\"other\"}}}";
        tickDue(*sync, http);
        const auto reports = http.matching(QLatin1String(kProfileSyncDeliveriesPath));
        QCOMPARE(reports.size(), 1);
        QCOMPARE(*json(reports.first().body)[QStringLiteral("status")].asString(), QStringLiteral("refused"));
    }

    void aReplayedEditIsRetriedNotDropped()
    {
        auto sync = make();
        FakeHttp http;
        http.handler = [this](const Recorded &r) { return route(r); };
        tickDue(*sync, http);
        m_machine[QStringLiteral("slot-1")] = kEdited;
        http.handler = [this](const Recorded &r) {
            if (r.path == QLatin1String(kProfileSyncChangesPath))
                return FakeHttp::reply(409, "{\"error\":\"replayed_request\"}");
            return route(r);
        };
        tickDue(*sync, http);
        // Not recorded as synced: the next tick sends it again.
        QCOMPARE(sync->stateSnapshot().profiles.value(QStringLiteral("slot-1")).checksum, profileChecksum(json(kRecipe)));
    }

    void stateSurvivesARestart()
    {
        {
            auto sync = make();
            FakeHttp http;
            http.handler = [this](const Recorded &r) { return route(r); };
            tickDue(*sync, http);
        }
        auto again = make();
        QVERIFY(again->stateSnapshot().baselined);
        QCOMPARE(again->stateSnapshot().profiles.size(), 1);
    }
};

QTEST_GUILESS_MAIN(TestProfileSync)
#include "tst_profile_sync.moc"
