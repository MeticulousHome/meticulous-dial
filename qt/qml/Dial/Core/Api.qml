pragma Singleton
// The machine's REST API: what @meticulous-home/espresso-api 0.15 (src/api/*.ts) calls, over XMLHttpRequest.
// Every call returns a Promise that resolves with the parsed body of a 2xx answer and rejects otherwise
// with { status, data, message } (status 0: no answer), as axios does. Local deadlines add timedOut: true.
import QtQuick
import Dial.Native

QtObject {
    id: api

    readonly property string base: String(Native.apiUrl).replace(/\/$/, "")
    readonly property string v: "/api/v1"
    readonly property string v2: "/api/v2"
    property var _idleWiFiRequest: null
    property bool _idleWiFiTimeoutReported: false

    function url(path) { return base + path }

    // A request; options: { timeout (ms), raw (resolve with the response text), headers, isolated, pool }.
    // The isolated pool handles bounded backend GETs and JSON POSTs for the sleep clock and home start.
    // The general pool handles bounded background/UI GETs on a separate QNetworkAccessManager so they
    // neither wedge QML's shared XHR pool nor contend with hold-to-start.
    // Its noReplay option makes a POST's upload non-rewindable.
    function request(method, path, body, options) {
        options = options || {}
        if (method === "GET" && path === v + "/wifi/config")
            options = Object.assign({}, options, { traceWifiConfigDispatch: api.traceWifiConfigDispatch })
        return new Promise((resolve, reject) => {
            const timeout = () => reject({
                status: 0,
                data: null,
                timedOut: true,
                message: "timeout of " + options.timeout + "ms exceeded"
            })
            const complete = (status, text) => {
                let data = text
                if (!options.raw && data && data.length) {
                    try { data = JSON.parse(data) } catch (e) { /* not JSON: keep the text */ }
                }
                if (status >= 200 && status < 300) {
                    resolve(options.withStatus ? { status: status, data: data } : data)
                } else {
                    reject({ status: status, data: data,
                             message: (data && data.error) || (data && data.message) || ("HTTP " + status + " " + method + " " + path) })
                }
            }
            if (options.isolated || options.pool === "general") {
                const traceId = options.traceWifiConfigDispatch ? options.traceWifiConfigDispatch() : ""
                const onDone = (status, text, timedOut) => timedOut ? timeout() : complete(status, text)
                if (options.isolated) {
                    Native.requestBackendWithTimeout(method, path, body == null ? "" : JSON.stringify(body), options.timeout,
                                                     !!options.noReplay, onDone, traceId)
                } else {
                    Native.requestGeneralWithTimeout(method, path, body == null ? "" : JSON.stringify(body), options.timeout,
                                                     onDone, traceId)
                }
                return
            }
            const xhr = new XMLHttpRequest()
            let done = false
            let timer = null
            if (options.timeout) {
                timer = Qt.createQmlObject("import QtQml; Timer { repeat: false }", api)
                timer.interval = options.timeout
                timer.triggered.connect(() => {
                    if (done) return
                    done = true
                    xhr.abort()
                    timer.destroy()
                    timeout()
                })
                timer.start()
            }
            xhr.onreadystatechange = () => {
                if (xhr.readyState !== XMLHttpRequest.DONE || done) return
                done = true
                if (timer) { timer.stop(); timer.destroy() }
                complete(xhr.status, xhr.responseText)
            }
            xhr.open(method, path.startsWith("http") ? path : url(path))
            const headers = options.headers || {}
            for (const k in headers) xhr.setRequestHeader(k, headers[k])
            if (options.traceWifiConfigDispatch)
                xhr.setRequestHeader("X-Meticulous-Wifi-Trace", options.traceWifiConfigDispatch())
            if (body !== undefined && body !== null && typeof body !== "string") {
                xhr.setRequestHeader("Content-Type", "application/json")
                xhr.send(JSON.stringify(body))
            } else if (typeof body === "string") {
                xhr.send(body)
            } else {
                xhr.send()
            }
        })
    }
    function get(path, options) { return request("GET", path, null, options) }
    function post(path, body, options) { return request("POST", path, body === undefined ? null : body, options) }
    function put(path, body, options) { return request("PUT", path, body, options) }
    function del(path, options) { return request("DELETE", path, null, options) }

    function query(params) {
        const parts = []
        for (const k in params) {
            if (params[k] === undefined || params[k] === null) continue
            parts.push(encodeURIComponent(k) + "=" + encodeURIComponent(params[k]))
        }
        return parts.length ? "?" + parts.join("&") : ""
    }

    function traceWifiConfigDispatch() {
        const traceId = Native.newWifiConfigTraceId()
        // Qt can queue the request after this hand-off.
        console.info("wifi_config dispatch trace_id=" + traceId
                     + " dial_mono_ms=" + Math.floor(Native.monotonicMs()))
        return traceId
    }

    // ---- actions and profiles
    function executeAction(action) { return get(v + "/action/" + action) }
    function startProfile(timeout) {
        return post(v + "/action/start", {}, { timeout: timeout, isolated: true, noReplay: true })
    }
    function listProfiles(options) { return get(v + "/profile/list", options) }
    function fetchAllProfiles(options) { return get(v + "/profile/list?full=true", options) }
    function saveProfile(profile) { return post(v + "/profile/save", profile) }
    function loadProfileFromJSON(profile, options) { return post(v + "/profile/load", profile, options) }
    function loadProfileByID(id) { return get(v + "/profile/load/" + id) }
    function getProfile(id) { return get(v + "/profile/get/" + id) }
    function deleteProfile(id) { return del(v + "/profile/delete/" + id) }
    function getLastProfile(options) { return get(v + "/profile/last", options) }
    function getProfileDefaultImages() { return get(v + "/profile/image") }
    function getDefaultProfiles() { return get(v + "/profile/defaults") }
    // A profile's image: the backend's own path ("/api/v1/profile/image/x.png") or a bare image name.
    function profileImageUrl(image) {
        if (!image) return ""
        if (image.startsWith("http") || image.startsWith("file:") || image.startsWith("qrc:") || image.startsWith("data:")) return image
        if (image.startsWith("/")) return base + image
        return base + v + "/profile/image/" + image
    }

    // ---- notifications
    function getNotifications(acknowledged) { return get(v + "/notifications?acknowledged=" + (acknowledged ? "true" : "false")) }
    function acknowledgeNotification(data) { return post(v + "/notifications/acknowledge", data) }

    // ---- settings and machine
    function getSettings(name, options) { return get(v + "/settings/" + (name || ""), options) }
    function updateSetting(setting) { return post(v + "/settings/", setting) }
    function getManufacturingMenuItems() { return request("GET", v + "/manufacturing", null, { withStatus: true }) }
    function updateManufacturingSettings(setting) { return post(v + "/manufacturing", setting) }
    function getDeviceInfo() { return get(v + "/machine") }
    function setBrightness(brightness) { return post(v + "/machine/backlight", brightness) }
    function getOSStatus(options) { return get(v + "/machine/OS_update_status", options) }
    function getRootPassword() { return get(v + "/machine/root-password") }
    // setTime(Date): the backend takes the date as an ISO string.
    function setTime(date) { return post(v + "/machine/time", { date: date.toISOString() }) }
    function factoryReset() { return get(v + "/machine/factory_reset?confirm=true") }
    function getTimezoneRegion(regionType, filter) { return get(v + "/timezones/" + regionType + query({ filter: filter })) }

    // ---- wifi
    function getWiFiStatus(options) { return get(v + "/wifi/config", options) }
    function getIdleWiFiStatus() {
        // Clock changes can remount the poller while the original request is still queued.
        if (!_idleWiFiRequest) {
            const timeoutMs = 5000
            _idleWiFiRequest = getWiFiStatus({ timeout: timeoutMs, isolated: true })
            _idleWiFiRequest.then(value => {
                api._idleWiFiRequest = null
                if (value && !value.error && value.status && typeof value.status.connected === "boolean")
                    api._idleWiFiTimeoutReported = false
            }, error => {
                api._idleWiFiRequest = null
                if (!error || !error.timedOut || api._idleWiFiTimeoutReported) return
                api._idleWiFiTimeoutReported = true
                const message = "Dial idle Wi-Fi status request timed out after " + timeoutMs + " ms"
                console.info(message)
                Sentry.captureMessage(message, {
                    level: "warning",
                    fingerprint: ["dial-idle-wifi-status-timeout"]
                })
            })
        }
        return _idleWiFiRequest
    }
    function setWiFiConfig(config) { return post(v + "/wifi/config", config) }
    function wifiQrUrl() { return base + v + "/wifi/config/qr.png" }
    function listAvailableWiFi() { return get(v + "/wifi/list") }
    function connectToWiFi(credentials) { return post(v + "/wifi/connect", credentials) }
    function deleteWifi(ssid) { return post(v + "/wifi/delete", { ssid: ssid }) }

    // ---- sounds and tests
    function playSound(sound) { return get(v + "/sounds/play/" + sound) }
    function listSounds() { return get(v + "/sounds/list") }
    function listSoundThemes() { return get(v + "/sounds/theme/list") }
    function getSoundTheme() { return get(v + "/sounds/theme/get") }
    function setSoundTheme(theme) { return post(v + "/sounds/theme/set/" + theme) }
    function requestTest(test) { return get(v + "/test/" + test) }

    // ---- history
    function getHistoryShortListing() { return get(v + "/history") }
    function searchHistory(q) { return post(v + "/history", q) }
    function searchHistoricalProfiles(q) { return get(v + "/history/search?query=" + encodeURIComponent(q)) }
    function getCurrentShot() { return get(v + "/history/current") }
    function getLastShot() { return get(v + "/history/last") }
    function getHistoryStatistics() { return get(v + "/history/stats") }
    function rateShot(shotId, rating) { return post(v + "/history/rating/" + shotId, { rating: rating }) }
    function getShotRating(shotId) { return get(v + "/history/rating/" + shotId) }

    // ---- reports (bug report flow); 15 s timeouts like espresso-api's reportRequestConfig defaults
    function createReport(req, options) { return post(v + "/reports/create", req || {}, options) }
    function requestReport(options) { return post(v + "/reports/request", null, options || { timeout: 15000 }) }
    function dispatchReport(dispatch, options) { return post(v + "/reports/dispatch", dispatch, options || { timeout: 15000 }) }
    function getPendingReportDispatches(options) { return get(v + "/reports/dispatch", options || { timeout: 15000 }) }
    function getReportPreflight(probes, options) {
        const q = (probes || []).map(p => "probe=" + encodeURIComponent(p)).join("&")
        return get(v + "/reports/preflight" + (q ? "?" + q : ""), options || { timeout: 15000 })
    }
    function getReports(pageParams, options) { return get(v + "/reports/list" + query(pageParams || {}), options) }
    function getDraftReport(localID, options) { return get(v + "/reports/draft/" + encodeURIComponent(localID), options) }
    function deleteDraftReport(localID, options) { return del(v + "/reports/draft/" + encodeURIComponent(localID), options) }
    function updateReport(id, patch, options) { return put(v + "/reports/draft/" + encodeURIComponent(id), patch, options) }
    function markSubmittedReport(info, options) { return post(v + "/reports/submit", info, options) }

    // ---- pour over v2 (backend-owned live session + synced equipment weights)
    function getPourOverEquipment() { return get(v2 + "/pour-over/equipment") }
    function getPourOverSession() { return get(v2 + "/pour-over/session") }
    function startPourOverSession(payload) { return post(v2 + "/pour-over/session/start", payload || {}) }
    function updatePourOverSession(payload) { return put(v2 + "/pour-over/session", payload || {}) }
    function finishPourOverSession(payload) { return post(v2 + "/pour-over/session/finish", payload || {}) }
    function abortPourOverSession() { return post(v2 + "/pour-over/session/abort", {}) }
}
