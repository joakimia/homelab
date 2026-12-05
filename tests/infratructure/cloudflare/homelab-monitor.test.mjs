// Tests of the homelab monitor Worker's logic with Node's test runner, with stubs for KV,
// send_email, and fetch. tests/check.sh terraform runs them: node --test <this file>.
import assert from "node:assert/strict";
import { test } from "node:test";
import {
  HEARTBEAT_KEY,
  TARGETS_KEY,
  alertmanagerMail,
  buildMessage,
  checkHeartbeat,
  createWorker,
  evaluateTargets,
  receiveHeartbeat,
  safeEqual,
} from "../../../infratructure/cloudflare/terraform/modules/homelab-monitor/worker/monitor.mjs";

const MINUTE = 60_000;
const DOWN_AFTER = 30 * MINUTE;

class FakeEmailMessage {
  constructor(from, to, raw) {
    Object.assign(this, { from, to, raw });
  }
}

function fakeEnv(stored = {}) {
  const kv = new Map(Object.entries(stored).map(([key, value]) => [key, JSON.stringify(value)]));
  const sent = [];
  const writes = [];
  return {
    sent,
    writes,
    kv,
    TARGETS: JSON.stringify([
      { name: "homepage", url: "https://example.dev/" },
      { name: "grafana", url: "https://grafana.example.dev/api/health" },
    ]),
    DOWN_AFTER_MINUTES: "30",
    DOMAIN: "example.dev",
    MAIL_FROM: "alerts@example.dev",
    MAIL_TO: "owner@example.net",
    WEBHOOK_TOKEN: "secret-token",
    ACCESS_CLIENT_ID: "client-id",
    ACCESS_CLIENT_SECRET: "client-secret",
    STATE: {
      async get(key, type) {
        assert.equal(type, "json");
        return kv.has(key) ? JSON.parse(kv.get(key)) : null;
      },
      async put(key, value) {
        writes.push(key);
        kv.set(key, value);
      },
    },
    EMAIL: {
      async send(message) {
        sent.push(message);
      },
    },
  };
}

function webhook(path, body, token = "secret-token") {
  return new Request(`https://monitor.example.dev${path}`, {
    method: "POST",
    headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
}

test("a target is reported once after being down for 30 minutes, and once when it recovers", () => {
  const down = [{ name: "grafana", url: "https://grafana.example.dev/", up: false, detail: "HTTP 502" }];
  const first = evaluateTargets({}, down, 0, DOWN_AFTER);
  assert.equal(first.changed, true);
  assert.equal(first.mails.length, 0);

  const still = evaluateTargets(first.state, down, 29 * MINUTE, DOWN_AFTER);
  assert.equal(still.changed, false, "no write while nothing changes");
  assert.equal(still.mails.length, 0);

  const late = evaluateTargets(still.state, down, 30 * MINUTE, DOWN_AFTER);
  assert.equal(late.changed, true);
  assert.equal(late.mails.length, 1);
  assert.match(late.mails[0].subject, /DOWN: grafana/);
  assert.match(late.mails[0].text, /First failure: HTTP 502/);

  const again = evaluateTargets(late.state, down, 60 * MINUTE, DOWN_AFTER);
  assert.equal(again.mails.length, 0, "only one email per outage");
  assert.equal(again.changed, false);

  const up = evaluateTargets(again.state, [{ ...down[0], up: true, detail: "HTTP 200" }], 65 * MINUTE, DOWN_AFTER);
  assert.deepEqual(up.state, {});
  assert.equal(up.changed, true);
  assert.match(up.mails[0].subject, /RECOVERED: grafana/);
  assert.match(up.mails[0].text, /after 65 minutes/);
});

test("a short outage sends nothing", () => {
  const down = [{ name: "homepage", url: "https://example.dev/", up: false, detail: "HTTP 502" }];
  const first = evaluateTargets({}, down, 0, DOWN_AFTER);
  const up = evaluateTargets(first.state, [{ ...down[0], up: true }], 10 * MINUTE, DOWN_AFTER);
  assert.equal(up.mails.length, 0);
  assert.equal(up.changed, true);
});

test("the heartbeat clock starts on the first run, and a lost heartbeat is reported once", () => {
  const start = checkHeartbeat(null, 0, DOWN_AFTER);
  assert.equal(start.changed, true);
  assert.equal(start.mails.length, 0);
  assert.equal(checkHeartbeat(start.heartbeat, 29 * MINUTE, DOWN_AFTER).changed, false);
  const lost = checkHeartbeat(start.heartbeat, 30 * MINUTE, DOWN_AFTER);
  assert.match(lost.mails[0].subject, /monitoring lost/);
  assert.equal(checkHeartbeat(lost.heartbeat, 60 * MINUTE, DOWN_AFTER).mails.length, 0);
  const back = receiveHeartbeat(lost.heartbeat, 61 * MINUTE);
  assert.match(back.mails[0].subject, /monitoring restored/);
  assert.equal(back.heartbeat.notified, false);
});

test("frequent heartbeats are written at most every 5 minutes", () => {
  const first = receiveHeartbeat(null, 0);
  assert.equal(first.changed, true);
  assert.equal(receiveHeartbeat(first.heartbeat, 4 * MINUTE).changed, false);
  assert.equal(receiveHeartbeat(first.heartbeat, 5 * MINUTE).changed, true);
});

test("Alertmanager notifications become one readable email", () => {
  const mail = alertmanagerMail({
    version: "4",
    status: "firing",
    commonLabels: { alertname: "HomelabWorkloadDown" },
    externalURL: "http://alertmanager:9093",
    alerts: [
      {
        status: "firing",
        labels: { alertname: "HomelabWorkloadDown", severity: "critical", namespace: "hlab-frontend-apps" },
        annotations: { summary: "homepage has no ready pods", description: "For 30 minutes." },
        startsAt: "2026-12-05T10:00:00Z",
      },
    ],
  });
  assert.equal(mail.subject, "[homelab] FIRING: HomelabWorkloadDown (1)");
  assert.match(mail.text, /FIRING HomelabWorkloadDown \(severity critical, namespace hlab-frontend-apps\)/);
  assert.match(mail.text, /homepage has no ready pods/);
  assert.match(mail.text, /Alertmanager: http:\/\/alertmanager:9093/);
});

test("messages have the headers EmailMessage needs and no header injection", () => {
  const raw = buildMessage({
    from: "alerts@example.dev",
    to: "owner@example.net",
    subject: "[homelab] FIRING: x\r\nBcc: someone@example.com",
    text: "line 1\nline 2",
    date: new Date("2026-12-05T10:00:00Z"),
    id: "id-1",
  });
  assert.match(raw, /^From: Homelab monitor <alerts@example\.dev>\r\n/);
  assert.match(raw, /\r\nMessage-ID: <id-1@example\.dev>\r\n/);
  assert.match(raw, /\r\nDate: Sat, 05 Dec 2026 10:00:00 GMT\r\n/);
  assert.match(raw, /\r\nSubject: \[homelab\] FIRING: x Bcc: someone@example\.com\r\n/);
  assert.doesNotMatch(raw, /\r\nBcc:/);
  assert.match(raw, /\r\n\r\nline 1\r\nline 2\r\n$/);
  assert.match(buildMessage({ from: "a@example.dev", to: "b@example.net", subject: "Nede: grafana – ø", text: "" }), /Subject: =\?UTF-8\?B\?/);
});

test("token comparison", () => {
  assert.equal(safeEqual("Bearer abc", "Bearer abc"), true);
  assert.equal(safeEqual("Bearer abd", "Bearer abc"), false);
  assert.equal(safeEqual("Bearer ab", "Bearer abc"), false);
});

test("webhook routes: 404 for other paths, 401 without the token, mail for Alertmanager", async () => {
  const worker = createWorker(FakeEmailMessage);
  const env = fakeEnv();
  assert.equal((await worker.fetch(new Request("https://monitor.example.dev/"), env)).status, 404);
  assert.equal((await worker.fetch(webhook("/other", {}), env)).status, 404);
  assert.equal((await worker.fetch(webhook("/alertmanager", {}, "wrong"), env)).status, 401);
  const response = await worker.fetch(webhook("/alertmanager", { status: "firing", alerts: [] }), env);
  assert.equal(response.status, 200);
  assert.equal(env.sent.length, 1);
  assert.equal(env.sent[0].to, "owner@example.net");
  assert.match(env.sent[0].raw, /Subject: \[homelab\] FIRING: alerts \(0\)/);
});

test("only a firing Watchdog counts as a heartbeat", async () => {
  const worker = createWorker(FakeEmailMessage);
  const env = fakeEnv();
  await worker.fetch(webhook("/heartbeat", { status: "resolved", alerts: [] }), env);
  assert.equal(env.kv.has(HEARTBEAT_KEY), false);
  await worker.fetch(webhook("/heartbeat", { status: "firing", alerts: [] }), env);
  assert.equal(JSON.parse(env.kv.get(HEARTBEAT_KEY)).notified, false);
});

test("the cron run probes with the Access service token, without following redirects", async () => {
  const calls = [];
  const fetchStub = async (url, init) => {
    calls.push({ url, init });
    return url.includes("grafana")
      ? new Response(null, { status: 302, headers: { Location: "https://team.cloudflareaccess.com/login" } })
      : new Response("ok", { status: 200 });
  };
  const worker = createWorker(FakeEmailMessage, fetchStub);
  const env = fakeEnv({ [HEARTBEAT_KEY]: { last: Date.now(), notified: false } });
  await worker.scheduled({ scheduledTime: Date.now() }, env);
  assert.equal(calls.length, 2);
  for (const call of calls) {
    assert.equal(call.init.redirect, "manual");
    assert.equal(call.init.headers["CF-Access-Client-Id"], "client-id");
  }
  const state = JSON.parse(env.kv.get(TARGETS_KEY));
  assert.deepEqual(Object.keys(state), ["grafana"]);
  assert.match(state.grafana.detail, /HTTP 302 to https:\/\/team\.cloudflareaccess\.com/);
  assert.deepEqual(env.writes, [TARGETS_KEY], "the fresh heartbeat is not rewritten");
  assert.equal(env.sent.length, 0);
});

test("the Access token is not sent to hosts outside the domain", async () => {
  const calls = [];
  const worker = createWorker(FakeEmailMessage, async (url, init) => {
    calls.push(init.headers);
    return new Response("ok");
  });
  const env = fakeEnv();
  env.TARGETS = JSON.stringify([{ name: "other", url: "https://example.dev.attacker.test/" }]);
  await worker.scheduled({ scheduledTime: 0 }, env);
  assert.equal(calls[0]["CF-Access-Client-Id"], undefined);
});
