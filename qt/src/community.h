#pragma once

// Thin QML proxy for the backend-owned Community sync service
// (`meticulous-backend` `/api/v2/community/*` + `community_status` Socket.IO
// event), exposed to QML as the `Community` singleton of `Dial.Native`.
//
// All Ed25519 keys, durable state.json / profile-sync.json storage, shot/brew
// auto-upload, and bidirectional Espresso + Pour-Over profile sync live in
// `meticulous-backend`. Dial only renders status and forwards user actions:
//
//   status                  QVariantMap, camelCase: state ("not_connected" | "connected" |
//                           "upload_paused" | "unavailable"), connected, paused, pendingCount,
//                           lastSuccessAt, lastError, lastRetryAt, enrollmentExpiresAt.
//   beginEnrollment(serial) -> enrollmentResult({qrUrl, expiresAt}) or enrollmentResult({error})
//   setUploadPaused(paused) -> operationFinished("setUploadPaused", error)   ("" = ok)
//   disconnect()            -> operationFinished("disconnect", error)
//   factoryResetLocal()     "" (backend's factory_reset route wipes local Community state)
//   scanHistory()           "" or error (triggers POST /api/v2/community/sync-now)
//   refreshStatus()         async GET /api/v2/community/status
//   applyStatusFromBackend(payload) applies a `community_status` Socket.IO event

#include <QNetworkAccessManager>
#include <QObject>
#include <QTimer>
#include <QUrl>
#include <QVariantMap>

class Community : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QVariantMap status READ status NOTIFY statusChanged)

public:
    explicit Community(const QUrl &defaultMachineBase, QObject *parent = nullptr);
    ~Community() override = default;

    QVariantMap status() const { return m_status; }

    Q_INVOKABLE void beginEnrollment(const QString &machineSerial);
    Q_INVOKABLE void setUploadPaused(bool paused);
    Q_INVOKABLE void disconnect();
    Q_INVOKABLE QString factoryResetLocal();
    Q_INVOKABLE QString scanHistory();
    Q_INVOKABLE void refreshStatus();
    Q_INVOKABLE void applyStatusFromBackend(const QVariantMap &payload);
    Q_INVOKABLE void setSocketConnected(bool connected);

signals:
    void statusChanged();
    void enrollmentResult(const QVariantMap &result);
    void operationFinished(const QString &op, const QString &error);

private:
    QUrl endpointUrl(const QString &path) const;
    void applyNormalizedStatus(const QVariantMap &raw);
    static QVariantMap normalizeStatus(const QVariantMap &raw);
    static QVariantMap defaultStatus(const QString &state, const QString &lastError = QString());

    QUrl m_machineBase;
    QNetworkAccessManager m_nam;
    QVariantMap m_status;
    QTimer m_pollTimer;
    bool m_statusRequestInFlight = false;
};
