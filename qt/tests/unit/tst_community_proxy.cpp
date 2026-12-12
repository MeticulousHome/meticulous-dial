// Community proxy unit tests (qt/src/community.cpp).
//
// 1. Regression prevented: a user at the Dial cannot pair, pause, sync, or
//    disconnect Community uploads, or sees raw HTML 404 errors when paired
//    temporarily with an older backend during an OTA update or rollback.
// 2. Expected-value source: the `/api/v2/community/*` contract in
//    meticulous-backend (`tests/contracts/http_routes.json` and
//    `crates/backend/src/api/v2.rs`) and `qt/src/community.cpp`.
// 3. Bug caught: broken HTTP proxy routing, Socket.IO status normalization
//    drift, or unhandled 404 responses on backend rollback.

#include <QJsonDocument>
#include <QJsonObject>
#include <QSignalSpy>
#include <QtTest>

#include "community.h"
#include "mockhttpserver.h"

class TestCommunityProxy : public QObject
{
    Q_OBJECT

private slots:
    void proxiesStatusEnrollPauseSyncAndDisconnect()
    {
        MockHttpServer server;
        QByteArray currentState =
            R"({"state":"not_connected","connected":false,"paused":false,"pendingCount":0,"lastSuccessAt":null,"lastError":null,"lastRetryAt":null,"enrollmentExpiresAt":null})";

        server.handler = [&](const MockRequest &req) -> MockReply {
            MockReply reply;
            reply.headers.emplaceBack(QByteArrayLiteral("Content-Type"), QByteArrayLiteral("application/json"));
            if (req.method == "GET" && req.target == "/api/v2/community/status") {
                reply.body = currentState;
                return reply;
            }
            if (req.method == "POST" && req.target == "/api/v2/community/enroll") {
                const QJsonObject body = QJsonDocument::fromJson(req.body).object();
                if (body.value(QStringLiteral("machineSerial")).toString() != QLatin1String("001234")) {
                    reply.status = 400;
                    reply.body = R"({"error":"bad_serial"})";
                    return reply;
                }
                reply.body = R"({"qrUrl":"https://community.meticuloushome.com/connect?t=abc","expiresAt":1800000000})";
                return reply;
            }
            if (req.method == "POST" && req.target == "/api/v2/community/pause") {
                currentState =
                    R"({"state":"upload_paused","connected":true,"paused":true,"pendingCount":2,"lastSuccessAt":1700000000,"lastError":null,"lastRetryAt":null,"enrollmentExpiresAt":null})";
                reply.body = currentState;
                return reply;
            }
            if (req.method == "POST" && req.target == "/api/v2/community/sync-now") {
                reply.body = R"({"ok":true})";
                return reply;
            }
            if (req.method == "POST" && req.target == "/api/v2/community/disconnect") {
                currentState =
                    R"({"state":"not_connected","connected":false,"paused":false,"pendingCount":0,"lastSuccessAt":null,"lastError":null,"lastRetryAt":null,"enrollmentExpiresAt":null})";
                reply.body = currentState;
                return reply;
            }
            reply.status = 404;
            reply.body = R"({"error":"not_found"})";
            return reply;
        };

        Community community(QUrl(QString::fromUtf8(server.base())));

        // Enroll
        QSignalSpy enrollSpy(&community, &Community::enrollmentResult);
        community.beginEnrollment(QStringLiteral("001234"));
        QVERIFY(enrollSpy.wait(3000));
        const QVariantMap enrollRes = enrollSpy.takeFirst().at(0).toMap();
        QCOMPARE(enrollRes.value(QStringLiteral("qrUrl")).toString(),
                 QStringLiteral("https://community.meticuloushome.com/connect?t=abc"));
        QCOMPARE(enrollRes.value(QStringLiteral("expiresAt")).toLongLong(), 1800000000LL);

        // Apply live Socket.IO status event from backend
        QSignalSpy statusSpy(&community, &Community::statusChanged);
        community.applyStatusFromBackend({
            {QStringLiteral("state"), QStringLiteral("connected")},
            {QStringLiteral("connected"), true},
            {QStringLiteral("paused"), false},
            {QStringLiteral("pendingCount"), 1},
        });
        QCOMPARE(statusSpy.count(), 1);
        QCOMPARE(community.status().value(QStringLiteral("state")).toString(), QStringLiteral("connected"));
        QCOMPARE(community.status().value(QStringLiteral("pendingCount")).toInt(), 1);

        // Pause
        QSignalSpy opSpy(&community, &Community::operationFinished);
        community.setUploadPaused(true);
        QVERIFY(opSpy.wait(3000));
        QCOMPARE(opSpy.last().at(0).toString(), QStringLiteral("setUploadPaused"));
        QCOMPARE(opSpy.last().at(1).toString(), QString());
        QCOMPARE(community.status().value(QStringLiteral("paused")).toBool(), true);

        // Sync now
        QCOMPARE(community.scanHistory(), QString());

        // Disconnect
        opSpy.clear();
        community.disconnect();
        QVERIFY(opSpy.wait(3000));
        QCOMPARE(opSpy.last().at(0).toString(), QStringLiteral("disconnect"));
        QCOMPARE(opSpy.last().at(1).toString(), QString());
        QCOMPARE(community.status().value(QStringLiteral("connected")).toBool(), false);
    }

    void handlesOlderBackend404Gracefully()
    {
        MockHttpServer server;
        server.handler = [&](const MockRequest &) -> MockReply {
            MockReply reply;
            reply.status = 404;
            reply.headers.emplaceBack(QByteArrayLiteral("Content-Type"), QByteArrayLiteral("text/html"));
            reply.body = "<html><title>404: Not Found</title><body>404: Not Found</body></html>";
            return reply;
        };

        Community community(QUrl(QString::fromUtf8(server.base())));
        QTRY_COMPARE_WITH_TIMEOUT(
            community.status().value(QStringLiteral("state")).toString(),
            QStringLiteral("unavailable"),
            3000);
        QCOMPARE(
            community.status().value(QStringLiteral("lastError")).toString(),
            QStringLiteral("Update the machine software to use Community sync."));

        QSignalSpy enrollSpy(&community, &Community::enrollmentResult);
        community.beginEnrollment(QStringLiteral("001234"));
        QVERIFY(enrollSpy.wait(3000));
        const QVariantMap enrollRes = enrollSpy.takeFirst().at(0).toMap();
        QCOMPARE(
            enrollRes.value(QStringLiteral("error")).toString(),
            QStringLiteral("Update the machine software to use Community sync."));
    }
};

QTEST_MAIN(TestCommunityProxy)
#include "tst_community_proxy.moc"
