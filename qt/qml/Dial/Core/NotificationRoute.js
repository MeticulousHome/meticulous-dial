.pragma library
// Where a change in the notifications, or in the screen, sends the Dial (main.qml's syncNotifications).
//
// A notification takes the screen from every route but the boot screen: ReadyAnimation reports the home as
// ready (Native.homeReady) only when its animation ends, and the router destroys a route shortly after it
// is left, so a notification pending when the Dial starts would end the animation before that report. What
// watches the report after a restart of the Dial would then never see it. ReadyAnimation sets the next
// screen when it is done, and that change shows what is pending.
// Tested by qt/tests/js/notificationRoute.test.mts.

// The screen to go to, or "" to stay. count: the pending notifications; screen and prev: Nav's;
// prevIgnored: whether prev's route is one the Dial never goes back to (ignoreAsPrevious).
function nextScreen(count, screen, prev, prevIgnored) {
    if (screen === "ready") return ""
    if (count > 0 && screen !== "notifications") return "notifications"
    if (count === 0 && screen === "notifications") return (!prev || prevIgnored) ? "profileHome" : prev
    return ""
}
