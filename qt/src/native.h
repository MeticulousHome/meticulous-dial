#pragma once

#include <QElapsedTimer>
#include <QJSValue>
#include <QJsonObject>
#include <QObject>
#include <QUrl>
#include <QVariant>

class QNetworkAccessManager;

// What the React Dial got from Tauri (its lib.rs) and the browser: the OS local time, the
// "ready" markers, persistent storage (localStorage / IndexedDB), logging to the journal, files, and the
// launch options. Exposed to QML as the `Native` singleton.
class Native : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QUrl apiUrl READ apiUrl CONSTANT)
    Q_PROPERTY(int rotation READ rotation CONSTANT)
    Q_PROPERTY(int testPort READ testPort CONSTANT)
    Q_PROPERTY(QString startScreen READ startScreen CONSTANT)
    Q_PROPERTY(QString version READ version CONSTANT)
    Q_PROPERTY(bool showCircle READ showCircle CONSTANT)
    // DIAL_EXTERNAL_SERVICES=1: real external services (support tickets, Sentry, Community) may be reached.
    Q_PROPERTY(bool externalServices READ externalServices CONSTANT)
    Q_PROPERTY(QString platformName READ platformName CONSTANT)

public:
    struct Options {
        QUrl apiUrl{QStringLiteral("http://127.0.0.1:8080")};
        int rotation = -90;
        int testPort = 0;
        QString startScreen;
        QString storagePath;
        bool showCircle = false;
    };

    explicit Native(const Options &options, QObject *parent = nullptr);

    QUrl apiUrl() const { return m_options.apiUrl; }
    int rotation() const { return m_options.rotation; }
    int testPort() const { return m_options.testPort; }
    QString startScreen() const { return m_options.startScreen; }
    QString version() const;
    bool showCircle() const { return m_options.showCircle; }
    bool externalServices() const { return qEnvironmentVariable("DIAL_EXTERNAL_SERVICES") == QLatin1String("1"); }
    QString platformName() const;

    // get_os_local_time: {year, month, day, hour, minute, second, millisecond} in the OS time zone,
    // read again on every call so a time zone change shows without a restart.
    Q_INVOKABLE QVariantMap localTime() const;
    Q_INVOKABLE double monotonicMs() const { return m_clock.nsecsElapsed() / 1e6; }
    Q_INVOKABLE QString newWifiConfigTraceId() const;

    Q_INVOKABLE void requestBackendWithTimeout(const QString &method, const QString &path,
                                               const QString &json, int timeoutMs, bool noReplay,
                                               const QJSValue &complete, const QString &wifiTraceId = QString());
    // Dedicated timed HTTP/1.1 pool for general backend GETs (Wi-Fi settings, profiles, settings,
    // OS status) so a stalled response cannot spin forever or wedge QML's shared XHR pool, while
    // keeping `m_backendRequests` strictly isolated for idle Wi-Fi and hold-to-start.
    Q_INVOKABLE void requestGeneralWithTimeout(const QString &method, const QString &path,
                                               const QString &json, int timeoutMs,
                                               const QJSValue &complete, const QString &wifiTraceId = QString());

    // ready / home_ready: the markers other services wait for.
    Q_INVOKABLE void ready();
    Q_INVOKABLE void homeReady();

    // Persistent key/value storage (JSON values), kept in one file written atomically.
    Q_INVOKABLE QVariant storageGet(const QString &key, const QVariant &fallback = QVariant()) const;
    Q_INVOKABLE void storageSet(const QString &key, const QVariant &value);
    Q_INVOKABLE void storageRemove(const QString &key);

    Q_INVOKABLE QString readTextFile(const QString &path) const;
    Q_INVOKABLE bool writeTextFile(const QString &path, const QString &text) const;
    Q_INVOKABLE bool fileExists(const QString &path) const;
    Q_INVOKABLE QString env(const QString &name, const QString &fallback = QString()) const;

    // console.* reaches the journal through the message handler; this tags the source.
    Q_INVOKABLE void log(const QString &level, const QString &message) const;

    // get_dial_resource_snapshot: memory and CPU of this process and the system, from /proc.
    Q_INVOKABLE QVariantMap resourceSnapshot();

    Q_INVOKABLE void quit(int code = 0);

private:
    void loadStorage();
    void saveStorage() const;
    void sendTimedRequest(QNetworkAccessManager *manager, const QString &method, const QString &path,
                          const QString &json, int timeoutMs, bool noReplay, const QJSValue &complete,
                          const QString &wifiTraceId, bool logTimeout);

    Options m_options;
    QJsonObject m_storage;
    QElapsedTimer m_clock;
    QNetworkAccessManager *m_backendRequests;
    QNetworkAccessManager *m_generalRequests;
    quint64 m_lastCpuTicks = 0;
    quint64 m_lastTotalTicks = 0;
};
