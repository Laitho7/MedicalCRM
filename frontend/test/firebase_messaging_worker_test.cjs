const assert = require('node:assert/strict');
const fs = require('node:fs');
const test = require('node:test');
const vm = require('node:vm');

function workerHarness() {
  const listeners = new Map();
  const shown = [];
  const firebase = {
    initializeApp() {},
    messaging() {
      return {
        onBackgroundMessage(callback) {
          firebase.backgroundCallback = callback;
        },
      };
    },
  };
  const clients = {
    async matchAll() { return []; },
    async openWindow(url) { return {url, focus: async () => {}}; },
    claim: async () => {},
  };
  const registration = {
    scope: 'https://phi-plus-pwa.onrender.com/',
    async getNotifications({tag}) {
      return shown.filter((item) => item.options.tag === tag);
    },
    async showNotification(title, options) {
      shown.push({title, options});
    },
  };
  const context = {
    URL,
    console,
    firebase,
    importScripts() {},
    self: {
      registration,
      clients,
      addEventListener(type, callback) {
        listeners.set(type, callback);
      },
      skipWaiting: async () => {},
    },
  };
  vm.runInNewContext(
    fs.readFileSync('web/firebase-messaging-sw.js.template', 'utf8'),
    context,
  );
  return {listeners, firebase, shown};
}

test('notification payloads use FCM automatic display only', async () => {
  const {firebase, shown} = workerHarness();
  await firebase.backgroundCallback({
    notification: {title: 'Reminder'},
    data: {notification_id: '543', notification_title: 'Reminder'},
  });
  assert.equal(shown.length, 0);
});

test('data-only and foreground displays are serialized and deduplicated', async () => {
  const {listeners, firebase, shown} = workerHarness();
  const data = {notification_id: '543', notification_title: 'Reminder'};
  await firebase.backgroundCallback({data});
  await firebase.backgroundCallback({data});
  const messageEvent = {data: {
    type: 'MEDICALCRM_FOREGROUND_NOTIFICATION',
    data,
  }, waitUntil(promise) { this.promise = promise; }};
  listeners.get('message')(messageEvent);
  await messageEvent.promise;
  assert.equal(shown.length, 1);
  assert.equal(shown[0].options.tag, '543');
  assert.equal(shown[0].options.renotify, false);
});

test('notification tap navigates to the inbox through the worker scope', async () => {
  const {listeners} = workerHarness();
  let waited;
  const event = {
    notification: {data: {FCM_MSG: {data: {
      notification_id: '543', notification_type: 'gift',
    }}}, close() { this.closed = true; }},
    stopImmediatePropagation() { this.stopped = true; },
    waitUntil(promise) { waited = promise; },
  };
  listeners.get('notificationclick')(event);
  await waited;
  assert.equal(event.notification.closed, true);
  assert.equal(event.stopped, true);
});
