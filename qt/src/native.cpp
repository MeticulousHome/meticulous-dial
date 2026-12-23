#include "native.h"

#include <QUuid>
#include <QCoreApplication>
#include <QDebug>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QGuiApplication>
#include <QJsonDocument>
#include <QLoggingCategory>
#include <QNetworkAccessManager>
#include <QNetworkProxy>
#include <QNetworkReply>
#include <QSaveFile>
#include <QStandardPaths>
#include <QTimer>

#include <cstring>
#include <ctime>
#include <sys/time.h>
#include <unistd.h>

Q_LOGGING_CATEGORY(lcDial, "dial")

static const char *kReadyMarker = "/run/meticulous-dial-ready";
static const char *kHomeReadyMarker = "/run/meticulous-dial-home-ready";

namespace {

// Qt may resend a request if the peer closes before replying. A sequential, unbuffered upload that
// refuses to rewind lets Qt fail the request before a second send.
class NonReplayableUpload final : public QIODevice
{
public:
    explicit NonReplayableUpload(const QByteArray &data) : m_data(data) { open(ReadOnly | Unbuffered); }
    bool isSequential() const override { return true; }
    bool reset() override { return false; }
    qint64 bytesAvailable() const override { return m_data.size() - m_offset + QIODevice::bytesAvailable(); }

protected:
    qint64 readData(char *data, qint64 maxSize) override
    {
        if (m_offset == m_data.size())
            return -1;
        const qint64 size = qMin<qint64>(maxSize, m_data.size() - m_offset);
        std::memcpy(data, m_data.constData() + m_offset, size);
        m_offset += size;
        return size;
    }
    qint64 writeData(const char *, qint64) override { return -1; }

private:
    QByteArray m_data;
    qint64 m_offset = 0;
};

bool isHttpStatusError(int status, QNetworkReply::NetworkError error)
{
    // QHttpThreadDelegate reports completed HTTP errors through QNetworkReply::error() too.
    return status >= 400 && (error == QNetworkReply::ProtocolInvalidOperationError
                            || error == QNetworkReply::ProxyAuthenticationRequiredError
                            || (error >= QNetworkReply::ContentAccessDenied && error <= QNetworkReply::UnknownContentError
                                && error != QNetworkReply::ContentReSendError)
                            || (error >= QNetworkReply::InternalServerError && error <= QNetworkReply::UnknownServerError));
}

} // namespace

Native::Native(const Options &options, QObject *parent)
    : QObject(parent),
      m_options(options),
      m_backendRequests(new QNetworkAccessManager(this)),
      m_generalRequests(new QNetworkAccessManager(this))
{
    m_backendRequests->setProxy(QNetworkProxy::NoProxy);
    m_generalRequests->setProxy(QNetworkProxy::NoProxy);
    m_clock.start();
    if (m_options.storagePath.isEmpty()) {
        const QString dir = QStandardPaths::writableLocation(QStandardPaths::AppDataLocation);
        m_options.storagePath = dir + QStringLiteral("/storage.json");
    }
    loadStorage();
}

QString Native::version() const
{
    return QStringLiteral(DIAL_QT_VERSION);
}

QString Native::platformName() const
{
    return QGuiApplication::platformName();
}

void Native::requestBackendWithTimeout(const QString &method, const QString &path, const QString &json,
                                       int timeoutMs, bool noReplay, const QJSValue &complete,
                                       const QString &wifiTraceId)
{
    sendTimedRequest(m_backendRequests, method, path, json, timeoutMs, noReplay, complete, wifiTraceId, false);
}

void Native::requestGeneralWithTimeout(const QString &method, const QString &path, const QString &json,
                                       int timeoutMs, const QJSValue &complete, const QString &wifiTraceId)
{
    sendTimedRequest(m_generalRequests, method, path, json, timeoutMs, false, complete, wifiTraceId, true);
}

void Native::sendTimedRequest(QNetworkAccessManager *manager, const QString &method, const QString &path,
                              const QString &json, int timeoutMs, bool noReplay, const QJSValue &complete,
                              const QString &wifiTraceId, bool logTimeout)
{
    // QML XMLHttpRequest.abort() can leave work in its HTTP pool. Keep these
    // requests separate and abort the QNetworkReply itself at the deadline.
    QUrl url = m_options.apiUrl;
    QString prefix = url.path();
    if (prefix.endsWith(QLatin1Char('/')))
        prefix.chop(1);
    const QUrl resource(path);
    const QString resourcePath = resource.path();
    url.setPath(prefix + resourcePath);
    url.setQuery(resource.query());
    QNetworkRequest request(url);
    request.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::ManualRedirectPolicy);
    // Use HTTP/1.1 for timed backend requests, including the non-rewindable start.
    request.setAttribute(QNetworkRequest::Http2AllowedAttribute, false);
    QNetworkReply *reply;
    if (method == QLatin1String("GET")) {
        if (!wifiTraceId.isEmpty() && resourcePath == QLatin1String("/api/v1/wifi/config"))
            request.setRawHeader("X-Meticulous-Wifi-Trace", wifiTraceId.toLatin1());
        reply = manager->get(request);
    } else if (method == QLatin1String("POST")) {
        request.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));
        const QByteArray data = json.toUtf8();
        if (noReplay) {
            request.setAttribute(QNetworkRequest::DoNotBufferUploadDataAttribute, true);
            request.setHeader(QNetworkRequest::ContentLengthHeader, data.size());
            auto *upload = new NonReplayableUpload(data);
            reply = manager->post(request, upload);
            upload->setParent(reply);
        } else {
            reply = manager->post(request, data);
        }
    } else {
        complete.call({0, QString(), false});
        return;
    }

    auto *timer = new QTimer(reply);
    timer->setSingleShot(true);
    timer->setTimerType(Qt::PreciseTimer);
    connect(timer, &QTimer::timeout, reply, &QNetworkReply::abort);
    connect(reply, &QNetworkReply::finished, this, [reply, timer, complete, logTimeout, resourcePath, timeoutMs] {
        const bool deadlineElapsed = !timer->isActive();
        timer->stop();
        const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        const QString body = reply->isOpen() ? QString::fromUtf8(reply->readAll()) : QString();
        const auto error = reply->error();
        const bool timedOut = deadlineElapsed && error == QNetworkReply::OperationCanceledError;
        if (timedOut && logTimeout) {
            qCWarning(lcDial) << "backend general request timed out path=" << resourcePath
                              << "timeout_ms=" << timeoutMs;
        }
        const bool httpResponse = error == QNetworkReply::NoError || isHttpStatusError(status, error);
        reply->deleteLater();
        complete.call({httpResponse ? status : 0, httpResponse ? body : QString(), timedOut});
    });
    timer->start(timeoutMs);
}

QVariantMap Native::localTime() const
{
    struct timeval tv;
    gettimeofday(&tv, nullptr);
    tzset();
    struct tm local;
    localtime_r(&tv.tv_sec, &local);
    return {
        {QStringLiteral("year"), local.tm_year + 1900},
        {QStringLiteral("month"), local.tm_mon + 1},
        {QStringLiteral("day"), local.tm_mday},
        {QStringLiteral("hour"), local.tm_hour},
        {QStringLiteral("minute"), local.tm_min},
        {QStringLiteral("second"), local.tm_sec},
        {QStringLiteral("millisecond"), int(tv.tv_usec / 1000)},
    };
}

void Native::ready()
{
    qCInfo(lcDial) << "QML is reporting ready!";
    QFile::remove(QString::fromLatin1(kHomeReadyMarker));
    writeTextFile(QString::fromLatin1(kReadyMarker), QStringLiteral("ready\n"));
}

void Native::homeReady()
{
    qCInfo(lcDial) << "QML profile home screen is reporting ready!";
    writeTextFile(QString::fromLatin1(kHomeReadyMarker), QStringLiteral("ready\n"));
}

void Native::loadStorage()
{
    QFile file(m_options.storagePath);
    if (!file.open(QIODevice::ReadOnly))
        return;
    const QJsonDocument doc = QJsonDocument::fromJson(file.readAll());
    if (doc.isObject())
        m_storage = doc.object();
}

void Native::saveStorage() const
{
    QDir().mkpath(QFileInfo(m_options.storagePath).absolutePath());
    QSaveFile file(m_options.storagePath);
    if (!file.open(QIODevice::WriteOnly)) {
        qCWarning(lcDial) << "cannot write storage" << m_options.storagePath;
        return;
    }
    file.write(QJsonDocument(m_storage).toJson(QJsonDocument::Compact));
    file.commit();
}

QVariant Native::storageGet(const QString &key, const QVariant &fallback) const
{
    const auto it = m_storage.constFind(key);
    return it == m_storage.constEnd() ? fallback : it->toVariant();
}

void Native::storageSet(const QString &key, const QVariant &value)
{
    // A JavaScript object or array arrives wrapped in a QJSValue, which QJsonValue reads as null.
    const QVariant plain = value.canConvert<QJSValue>() ? value.value<QJSValue>().toVariant() : value;
    m_storage.insert(key, QJsonValue::fromVariant(plain));
    saveStorage();
}

void Native::storageRemove(const QString &key)
{
    if (!m_storage.contains(key))
        return;
    m_storage.remove(key);
    saveStorage();
}

QString Native::readTextFile(const QString &path) const
{
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly))
        return QString();
    return QString::fromUtf8(file.readAll());
}

bool Native::writeTextFile(const QString &path, const QString &text) const
{
    QFile file(path);
    if (!file.open(QIODevice::WriteOnly | QIODevice::Truncate)) {
        qCWarning(lcDial) << "cannot write" << path << file.errorString();
        return false;
    }
    file.write(text.toUtf8());
    return true;
}

bool Native::fileExists(const QString &path) const
{
    return QFileInfo::exists(path);
}

QString Native::env(const QString &name, const QString &fallback) const
{
    const QByteArray value = qgetenv(name.toLocal8Bit().constData());
    return value.isNull() ? fallback : QString::fromLocal8Bit(value);
}

void Native::log(const QString &level, const QString &message) const
{
    if (level == QLatin1String("error"))
        qCCritical(lcDial).noquote() << message;
    else if (level == QLatin1String("warn"))
        qCWarning(lcDial).noquote() << message;
    else if (level == QLatin1String("debug"))
        qCDebug(lcDial).noquote() << message;
    else
        qCInfo(lcDial).noquote() << message;
}

static quint64 readSelfCpuTicks()
{
    QFile file(QStringLiteral("/proc/self/stat"));
    if (!file.open(QIODevice::ReadOnly))
        return 0;
    const QByteArray stat = file.readAll();
    // Fields after the command's closing parenthesis; utime and stime are the 14th and 15th.
    const int close = stat.lastIndexOf(')');
    const QList<QByteArray> fields = stat.mid(close + 2).split(' ');
    if (fields.size() < 13)
        return 0;
    return fields.at(11).toULongLong() + fields.at(12).toULongLong();
}

static quint64 readTotalTicks()
{
    QFile file(QStringLiteral("/proc/stat"));
    if (!file.open(QIODevice::ReadOnly))
        return 0;
    const QList<QByteArray> fields = file.readLine().simplified().split(' ');
    quint64 total = 0;
    for (int i = 1; i < fields.size(); ++i)
        total += fields.at(i).toULongLong();
    return total;
}

QVariantMap Native::resourceSnapshot()
{
    QVariantMap snapshot;
    QFile status(QStringLiteral("/proc/self/status"));
    if (status.open(QIODevice::ReadOnly)) {
        for (const QByteArray &line : status.readAll().split('\n')) {
            if (line.startsWith("VmRSS:"))
                snapshot.insert(QStringLiteral("dialMemoryMb"), line.mid(6).trimmed().split(' ').first().toDouble() / 1024.0);
        }
    }
    QFile meminfo(QStringLiteral("/proc/meminfo"));
    if (meminfo.open(QIODevice::ReadOnly)) {
        double total = 0, available = 0;
        for (const QByteArray &line : meminfo.readAll().split('\n')) {
            if (line.startsWith("MemTotal:"))
                total = line.mid(9).trimmed().split(' ').first().toDouble();
            else if (line.startsWith("MemAvailable:"))
                available = line.mid(13).trimmed().split(' ').first().toDouble();
        }
        snapshot.insert(QStringLiteral("systemMemoryUsedMb"), (total - available) / 1024.0);
        snapshot.insert(QStringLiteral("systemMemoryTotalMb"), total / 1024.0);
    }
    const quint64 cpu = readSelfCpuTicks();
    const quint64 total = readTotalTicks();
    if (m_lastTotalTicks && total > m_lastTotalTicks) {
        const long cores = sysconf(_SC_NPROCESSORS_ONLN);
        snapshot.insert(QStringLiteral("dialCpuPercent"),
                        100.0 * double(cpu - m_lastCpuTicks) * double(cores) / double(total - m_lastTotalTicks));
    }
    m_lastCpuTicks = cpu;
    m_lastTotalTicks = total;
    double load[3] = {0, 0, 0};
    if (getloadavg(load, 3) > 0)
        snapshot.insert(QStringLiteral("loadAverage1m"), load[0]);
    return snapshot;
}

QString Native::newWifiConfigTraceId() const
{
    return QUuid::createUuid().toString(QUuid::Id128);
}

void Native::quit(int code)
{
    QCoreApplication::exit(code);
}
