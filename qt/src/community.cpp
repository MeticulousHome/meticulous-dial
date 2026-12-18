#include "community.h"

#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkReply>
#include <QNetworkRequest>

namespace {
constexpr int kRequestTimeoutMs = 10000;
constexpr int kFallbackPollIntervalMs = 5000;
constexpr const char *kUnavailableMessage =
    "Community sync is unavailable. The Dial can still brew normally.";
constexpr const char *kBackendUpgradeMessage =
    "Update the machine software to use Community sync.";

QVariant nullableNumber(const QVariant &value)
{
    if (!value.isValid() || value.isNull())
        return QVariant::fromValue(nullptr);
    bool ok = false;
    const double number = value.toDouble(&ok);
    return ok ? QVariant::fromValue(static_cast<qint64>(number)) : QVariant::fromValue(nullptr);
}

QVariant nullableString(const QVariant &value)
{
    if (!value.isValid() || value.isNull())
        return QVariant::fromValue(nullptr);
    const QString text = value.toString();
    return text.isEmpty() ? QVariant::fromValue(nullptr) : QVariant(text);
}

QString extractErrorMessage(const QByteArray &body, const QString &fallback)
{
    const QJsonDocument doc = QJsonDocument::fromJson(body);
    if (doc.isObject()) {
        const QJsonObject obj = doc.object();
        const QString error = obj.value(QStringLiteral("error")).toString();
        if (!error.isEmpty())
            return error;
        const QString status = obj.value(QStringLiteral("status")).toString();
        if (!status.isEmpty())
            return status;
    }
    return fallback;
}
}   // namespace

Community::Community(const QUrl &defaultMachineBase, QObject *parent)
    : QObject(parent)
{
    if (qEnvironmentVariableIsSet("MACHINE_API_BASE"))
        m_machineBase = QUrl(qEnvironmentVariable("MACHINE_API_BASE"));
    else if (defaultMachineBase.isValid() && !defaultMachineBase.isEmpty())
        m_machineBase = defaultMachineBase;
    else
        m_machineBase = QUrl(QStringLiteral("http://127.0.0.1:8080"));

    m_status = defaultStatus(QStringLiteral("not_connected"));

    // Real-time updates arrive via `community_status` Socket.IO events from
    // Backend.qml; this slow timer is only a lightweight safety net on boot or
    // Socket.IO reconnect gaps.
    m_pollTimer.setInterval(kFallbackPollIntervalMs);
    connect(&m_pollTimer, &QTimer::timeout, this, &Community::refreshStatus);
    m_pollTimer.start();

    refreshStatus();
}

QUrl Community::endpointUrl(const QString &path) const
{
    QUrl url = m_machineBase;
    QString basePath = url.path();
    while (basePath.endsWith(QLatin1Char('/')))
        basePath.chop(1);
    url.setPath(basePath + path);
    return url;
}

QVariantMap Community::defaultStatus(const QString &state, const QString &lastError)
{
    return {
        {QStringLiteral("state"), state},
        {QStringLiteral("connected"), state == QLatin1String("connected") || state == QLatin1String("upload_paused")},
        {QStringLiteral("paused"), state == QLatin1String("upload_paused")},
        {QStringLiteral("pendingCount"), 0},
        {QStringLiteral("lastSuccessAt"), QVariant::fromValue(nullptr)},
        {QStringLiteral("lastError"), lastError.isEmpty() ? QVariant::fromValue(nullptr) : QVariant(lastError)},
        {QStringLiteral("lastRetryAt"), QVariant::fromValue(nullptr)},
        {QStringLiteral("enrollmentExpiresAt"), QVariant::fromValue(nullptr)},
    };
}

QVariantMap Community::normalizeStatus(const QVariantMap &raw)
{
    QString state = raw.value(QStringLiteral("state")).toString();
    if (state != QLatin1String("not_connected") && state != QLatin1String("connected")
        && state != QLatin1String("upload_paused") && state != QLatin1String("unavailable")) {
        state = QStringLiteral("not_connected");
    }
    const bool connected = raw.contains(QStringLiteral("connected"))
        ? raw.value(QStringLiteral("connected")).toBool()
        : (state == QLatin1String("connected") || state == QLatin1String("upload_paused"));
    const bool paused = raw.contains(QStringLiteral("paused"))
        ? raw.value(QStringLiteral("paused")).toBool()
        : (state == QLatin1String("upload_paused"));
    const int pendingCount = qMax(0, raw.value(QStringLiteral("pendingCount")).toInt());

    return {
        {QStringLiteral("state"), state},
        {QStringLiteral("connected"), connected},
        {QStringLiteral("paused"), paused},
        {QStringLiteral("pendingCount"), pendingCount},
        {QStringLiteral("lastSuccessAt"), nullableNumber(raw.value(QStringLiteral("lastSuccessAt")))},
        {QStringLiteral("lastError"), nullableString(raw.value(QStringLiteral("lastError")))},
        {QStringLiteral("lastRetryAt"), nullableNumber(raw.value(QStringLiteral("lastRetryAt")))},
        {QStringLiteral("enrollmentExpiresAt"), nullableNumber(raw.value(QStringLiteral("enrollmentExpiresAt")))},
    };
}

void Community::applyNormalizedStatus(const QVariantMap &raw)
{
    const QVariantMap normalized = normalizeStatus(raw);
    if (m_status == normalized)
        return;
    m_status = normalized;
    emit statusChanged();
}

void Community::applyStatusFromBackend(const QVariantMap &payload)
{
    applyNormalizedStatus(payload);
}

void Community::setSocketConnected(bool connected)
{
    if (connected) {
        m_pollTimer.stop();
    } else if (!m_pollTimer.isActive()) {
        m_pollTimer.start();
    }
}

void Community::refreshStatus()
{
    if (m_statusRequestInFlight)
        return;
    m_statusRequestInFlight = true;

    QNetworkRequest request(endpointUrl(QStringLiteral("/api/v2/community/status")));
    request.setTransferTimeout(kRequestTimeoutMs);
    QNetworkReply *reply = m_nam.get(request);
    connect(reply, &QNetworkReply::finished, this, [this, reply] {
        m_statusRequestInFlight = false;
        const QByteArray body = reply->readAll();
        const int httpStatus = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        const bool ok = reply->error() == QNetworkReply::NoError && httpStatus >= 200 && httpStatus < 300;
        reply->deleteLater();
        if (!ok) {
            if (httpStatus == 404) {
                applyNormalizedStatus(defaultStatus(
                    QStringLiteral("unavailable"),
                    QString::fromLatin1(kBackendUpgradeMessage)));
            }
            return;
        }
        const QJsonDocument doc = QJsonDocument::fromJson(body);
        if (doc.isObject())
            applyNormalizedStatus(doc.object().toVariantMap());
    });
}

void Community::beginEnrollment(const QString &machineSerial)
{
    QJsonObject payload;
    if (!machineSerial.isEmpty())
        payload.insert(QStringLiteral("machineSerial"), machineSerial);

    QNetworkRequest request(endpointUrl(QStringLiteral("/api/v2/community/enroll")));
    request.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));
    request.setTransferTimeout(kRequestTimeoutMs);
    QNetworkReply *reply = m_nam.post(request, QJsonDocument(payload).toJson(QJsonDocument::Compact));
    connect(reply, &QNetworkReply::finished, this, [this, reply] {
        const QByteArray body = reply->readAll();
        const int httpStatus = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        const QString netError = reply->errorString();
        const bool ok = reply->error() == QNetworkReply::NoError && httpStatus >= 200 && httpStatus < 300;
        reply->deleteLater();

        QVariantMap result;
        const QJsonDocument doc = QJsonDocument::fromJson(body);
        if (ok && doc.isObject()) {
            const QJsonObject obj = doc.object();
            const QString qrUrl = obj.value(QStringLiteral("qrUrl")).toString();
            const qint64 expiresAt = static_cast<qint64>(obj.value(QStringLiteral("expiresAt")).toDouble());
            if (!qrUrl.isEmpty()) {
                result.insert(QStringLiteral("qrUrl"), qrUrl);
                result.insert(QStringLiteral("expiresAt"), QVariant::fromValue(expiresAt));
            } else {
                result.insert(QStringLiteral("error"), extractErrorMessage(body, QStringLiteral("Could not create a secure code")));
            }
        } else if (httpStatus == 404) {
            result.insert(QStringLiteral("error"), QString::fromLatin1(kBackendUpgradeMessage));
        } else {
            result.insert(QStringLiteral("error"),
                          extractErrorMessage(body, netError.isEmpty() ? QString::fromLatin1(kUnavailableMessage) : netError));
        }
        refreshStatus();
        emit enrollmentResult(result);
    });
}

void Community::setUploadPaused(bool paused)
{
    QJsonObject payload;
    payload.insert(QStringLiteral("paused"), paused);

    QNetworkRequest request(endpointUrl(QStringLiteral("/api/v2/community/pause")));
    request.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));
    request.setTransferTimeout(kRequestTimeoutMs);
    QNetworkReply *reply = m_nam.post(request, QJsonDocument(payload).toJson(QJsonDocument::Compact));
    connect(reply, &QNetworkReply::finished, this, [this, reply] {
        const QByteArray body = reply->readAll();
        const int httpStatus = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        const QString netError = reply->errorString();
        const bool ok = reply->error() == QNetworkReply::NoError && httpStatus >= 200 && httpStatus < 300;
        reply->deleteLater();

        const QJsonDocument doc = QJsonDocument::fromJson(body);
        if (ok && doc.isObject()) {
            applyNormalizedStatus(doc.object().toVariantMap());
            emit operationFinished(QStringLiteral("setUploadPaused"), QString());
        } else {
            refreshStatus();
            const QString message = httpStatus == 404
                ? QString::fromLatin1(kBackendUpgradeMessage)
                : extractErrorMessage(body, netError.isEmpty() ? QString::fromLatin1(kUnavailableMessage) : netError);
            emit operationFinished(QStringLiteral("setUploadPaused"), message);
        }
    });
}

void Community::disconnect()
{
    QNetworkRequest request(endpointUrl(QStringLiteral("/api/v2/community/disconnect")));
    request.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));
    request.setTransferTimeout(kRequestTimeoutMs);
    QNetworkReply *reply = m_nam.post(request, QByteArrayLiteral("{}"));
    connect(reply, &QNetworkReply::finished, this, [this, reply] {
        const QByteArray body = reply->readAll();
        const int httpStatus = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        const QString netError = reply->errorString();
        const bool ok = reply->error() == QNetworkReply::NoError && httpStatus >= 200 && httpStatus < 300;
        reply->deleteLater();

        const QJsonDocument doc = QJsonDocument::fromJson(body);
        if (ok && doc.isObject()) {
            applyNormalizedStatus(doc.object().toVariantMap());
            emit operationFinished(QStringLiteral("disconnect"), QString());
        } else {
            refreshStatus();
            const QString message = httpStatus == 404
                ? QString::fromLatin1(kBackendUpgradeMessage)
                : extractErrorMessage(body, netError.isEmpty() ? QString::fromLatin1(kUnavailableMessage) : netError);
            emit operationFinished(QStringLiteral("disconnect"), message);
        }
    });
}

QString Community::factoryResetLocal()
{
    // Backend's `/api/v1/machine/factory_reset` atomically wipes Community state
    // on disk; reset the cached UI status immediately so the UI reflects it.
    applyNormalizedStatus(defaultStatus(QStringLiteral("not_connected")));
    return QString();
}

QString Community::scanHistory()
{
    if (m_status.value(QStringLiteral("state")).toString() == QLatin1String("unavailable"))
        return QString::fromLatin1(kUnavailableMessage);

    QNetworkRequest request(endpointUrl(QStringLiteral("/api/v2/community/sync-now")));
    request.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));
    request.setTransferTimeout(kRequestTimeoutMs);
    QNetworkReply *reply = m_nam.post(request, QByteArrayLiteral("{}"));
    connect(reply, &QNetworkReply::finished, reply, &QObject::deleteLater);
    return QString();
}
