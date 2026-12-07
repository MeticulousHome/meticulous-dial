// Which screen a notification, or its dismissal, sends the Dial to (qt/qml/Dial/Core/NotificationRoute.js,
// called by main.qml's syncNotifications).
//
// Regression a user at the machine would see without it: a Dial that restarts while a notification is
// pending (an update that restarts it, a crash) shows the notification over the boot animation and never
// reports its home as ready (Native.homeReady, called only when ReadyAnimation ends), so what waits for
// that report after the restart takes a working Dial for a broken one. And the everyday rule must hold:
// any notification takes the screen, and the last one gone gives the screen back.
// Expected values come from the Dial: Nav.qml starts on "ready"; ReadyAnimation.finishReady2 reports the
// home and then sets "profileHome" (or "shotDataSharingPrompt"); Routes.qml marks "ready", "notifications"
// and "idle" as ignoreAsPrevious, and the home for those is "profileHome" (main.qml before this library).
// The suite missed it: the end-to-end tests post their notifications once the home is up, and the route
// smoke test has no backend, so nothing is pending while the boot animation plays.
import assert from 'node:assert/strict';
import test from 'node:test';

import { nextScreen } from '../../qml/Dial/Core/NotificationRoute.js';

// Routes.qml: the routes the Dial never goes back to.
const IGNORED_AS_PREVIOUS = new Set(['ready', 'notifications', 'idle', 'reportContactEmail', 'unlock']);

// Nav.qml's screen and prev with main.qml's syncNotifications on every change, as the two Connections do.
function dial(count = 0) {
  const d = {
    count,
    screen: 'ready',
    prev: '',
    history: ['ready'],
    sync() {
      const next = nextScreen(d.count, d.screen, d.prev, IGNORED_AS_PREVIOUS.has(d.prev));
      if (next) d.setScreen(next);
    },
    setScreen(name: string) {
      d.prev = d.screen;
      d.screen = name;
      d.history.push(name);
      d.sync();
    },
    setCount(n: number) {
      d.count = n;
      d.sync();
    }
  };
  return d;
}

test('a notification takes the screen from any route but the boot screen', () => {
  for (const screen of ['profileHome', 'barometer', 'settings', 'idle', 'shotDataSharingPrompt']) {
    assert.equal(nextScreen(1, screen, 'profileHome', false), 'notifications', screen);
    assert.equal(nextScreen(3, screen, '', false), 'notifications', screen);
  }
  assert.equal(nextScreen(1, 'ready', '', false), '');
  assert.equal(nextScreen(3, 'ready', 'profileHome', false), '');
});

test('nothing moves while there is nothing to show or the notification is already up', () => {
  assert.equal(nextScreen(0, 'ready', '', false), '');
  assert.equal(nextScreen(0, 'profileHome', 'ready', true), '');
  assert.equal(nextScreen(0, 'barometer', 'profileHome', false), '');
  assert.equal(nextScreen(1, 'notifications', 'profileHome', false), '');
  assert.equal(nextScreen(2, 'notifications', 'ready', true), '');
});

test('the last notification gone gives the screen back, or the home when there is no way back', () => {
  assert.equal(nextScreen(0, 'notifications', 'barometer', false), 'barometer');
  assert.equal(nextScreen(0, 'notifications', 'settings', false), 'settings');
  assert.equal(nextScreen(0, 'notifications', 'idle', true), 'profileHome');
  assert.equal(nextScreen(0, 'notifications', 'ready', true), 'profileHome');
  assert.equal(nextScreen(0, 'notifications', '', false), 'profileHome');
});

test('a notification pending at start waits for the boot screen to finish', () => {
  const d = dial();
  d.setCount(1);                 // Notifications.load() answers while the animation plays
  assert.deepEqual(d.history, ['ready']);
  d.setCount(2);                 // and another one arrives over the socket
  assert.deepEqual(d.history, ['ready']);

  d.setScreen('profileHome');    // ReadyAnimation.finishReady2, after Native.homeReady()
  assert.deepEqual(d.history, ['ready', 'profileHome', 'notifications']);

  d.setCount(1);
  assert.equal(d.screen, 'notifications');
  d.setCount(0);                 // both acknowledged: back to where the boot screen sent the Dial
  assert.deepEqual(d.history, ['ready', 'profileHome', 'notifications', 'profileHome']);
});

test('the shot data sharing prompt after the boot screen comes back once the notification is answered', () => {
  const d = dial(1);
  d.setScreen('shotDataSharingPrompt');
  assert.deepEqual(d.history, ['ready', 'shotDataSharingPrompt', 'notifications']);
  d.setCount(0);
  assert.equal(d.screen, 'shotDataSharingPrompt');
});

test('a start without notifications goes home and a later one still takes the screen', () => {
  const d = dial();
  d.setScreen('profileHome');
  assert.deepEqual(d.history, ['ready', 'profileHome']);
  d.setScreen('barometer');
  d.setCount(1);
  assert.equal(d.screen, 'notifications');
  d.setCount(0);
  assert.equal(d.screen, 'barometer');
});
