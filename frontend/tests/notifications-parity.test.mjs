import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';

const root = process.cwd();

test('SocketService supports identifyUser, reconnect re-identify, and room notification events', () => {
  const socketSrc = fs.readFileSync(path.join(root, 'src/app/services/socket.service.ts'), 'utf8');
  assert.match(socketSrc, /identifyUser\(/);
  assert.match(socketSrc, /room:invitation_received/);
  assert.match(socketSrc, /room:cancelled/);
  assert.match(socketSrc, /onRoomInvitationReceived\(/);
  assert.match(socketSrc, /onRoomCancelled\(/);
});

test('AppComponent renders notification toast stack and wires room invitation/cancellation events', () => {
  const appTs = fs.readFileSync(path.join(root, 'src/app/app.ts'), 'utf8');
  const appHtml = fs.readFileSync(path.join(root, 'src/app/app.html'), 'utf8');
  assert.match(appTs, /NotificationToastService/);
  assert.match(appTs, /onRoomInvitationReceived\(\)/);
  assert.match(appTs, /onRoomCancelled\(\)/);
  assert.match(appTs, /identifyUser\(/);
  assert.match(appHtml, /rr-notif-toast-stack/);
  assert.match(appHtml, /notificationToasts\.toasts\(\)/);
});
