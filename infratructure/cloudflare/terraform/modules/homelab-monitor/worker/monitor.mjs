// Homelab monitor (Cloudflare Worker): probes the public hosts on a cron trigger, watches
// Alertmanager's heartbeat, and forwards Alertmanager notifications, all by email.
// This file is the logic, tested with node --test. entry.mjs is appended to it at upload and
// adds EmailMessage from cloudflare:email, which exists only in Workers.

const MINUTE = 60_000;
const PROBE_TIMEOUT = 10_000;
// Each KV key is written only when its content changes (free KV allows 1000 writes a day).
export const TARGETS_KEY = "targets";
export const HEARTBEAT_KEY = "heartbeat";
// A heartbeat that changes nothing else is stored at most this often.
export const HEARTBEAT_WRITE_INTERVAL = 5 * MINUTE;

export function settings(env) {
  return {
    targets: typeof env.TARGETS === "string" ? JSON.parse(env.TARGETS) : env.TARGETS || [],
    downAfter: Number(env.DOWN_AFTER_MINUTES || 30) * MINUTE,
    from: env.MAIL_FROM,
    to: env.MAIL_TO,
  };
}

// Compares in time independent of where the strings differ, so timing does not reveal the token.
export function safeEqual(a, b) {
  const x = new TextEncoder().encode(a);
  const y = new TextEncoder().encode(b);
  let diff = x.length ^ y.length;
  for (let i = 0; i < Math.max(x.length, y.length); i++) diff |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return diff === 0;
}

export function authorized(request, token) {
  return Boolean(token) && safeEqual(request.headers.get("Authorization") || "", `Bearer ${token}`);
}

// One request per target. Only 2xx is up. Redirects are not followed: a 302 to the Access login
// means the service token was refused. The token goes only to hosts in the domain.
export async function probe(target, env, fetchFn) {
  const headers = { "User-Agent": "homelab-monitor" };
  const host = new URL(target.url).hostname;
  if (env.ACCESS_CLIENT_ID && (host === env.DOMAIN || host.endsWith(`.${env.DOMAIN}`))) {
    headers["CF-Access-Client-Id"] = env.ACCESS_CLIENT_ID;
    headers["CF-Access-Client-Secret"] = env.ACCESS_CLIENT_SECRET;
  }
  try {
    const response = await fetchFn(target.url, {
      headers,
      redirect: "manual",
      signal: AbortSignal.timeout(PROBE_TIMEOUT),
    });
    await response.body?.cancel();
    const location = response.headers.get("Location");
    return {
      name: target.name,
      url: target.url,
      up: response.status >= 200 && response.status < 300,
      detail: `HTTP ${response.status}${location ? ` to ${location}` : ""}`,
    };
  } catch (error) {
    return { name: target.name, url: target.url, up: false, detail: String(error?.message || error) };
  }
}

function minutes(ms) {
  return Math.round(ms / MINUTE);
}

// Applies probe results to the stored state, which lists only the targets that are down.
// Returns the new state, whether it changed (only then it is written), and the emails to send.
export function evaluateTargets(previous, results, now, downAfter) {
  const state = {};
  const mails = [];
  for (const result of results) {
    const before = previous[result.name];
    if (result.up) {
      if (before?.notified) {
        mails.push({
          subject: `[homelab] RECOVERED: ${result.name}`,
          text: `${result.name} (${result.url}) is up again after ${minutes(now - before.downSince)} minutes (${result.detail}).`,
        });
      }
      continue;
    }
    const entry = before ? { ...before } : { downSince: now, notified: false, detail: result.detail };
    if (!entry.notified && now - entry.downSince >= downAfter) {
      entry.notified = true;
      mails.push({
        subject: `[homelab] DOWN: ${result.name}`,
        text: [
          `${result.name} (${result.url}) has been down for ${minutes(now - entry.downSince)} minutes, since ${new Date(entry.downSince).toISOString()}.`,
          `First failure: ${entry.detail}`,
          `Last check: ${result.detail}`,
        ].join("\n"),
      });
    }
    state[result.name] = entry;
  }
  return { state, changed: JSON.stringify(state) !== JSON.stringify(previous), mails };
}

// Run by the cron trigger. Without any heartbeat yet, the clock starts now.
export function checkHeartbeat(heartbeat, now, downAfter) {
  if (!heartbeat) return { heartbeat: { last: now, notified: false }, changed: true, mails: [] };
  if (heartbeat.notified || now - heartbeat.last < downAfter) return { heartbeat, changed: false, mails: [] };
  return {
    heartbeat: { ...heartbeat, notified: true },
    changed: true,
    mails: [
      {
        subject: "[homelab] Cluster monitoring lost",
        text: [
          `No heartbeat from Alertmanager for ${minutes(now - heartbeat.last)} minutes, since ${new Date(heartbeat.last).toISOString()}.`,
          "The cluster, Prometheus, Alertmanager, or the cluster's connection to the internet is down.",
          "Alerts from inside the cluster cannot reach you until it is back.",
        ].join("\n"),
      },
    ],
  };
}

// Run for each heartbeat from Alertmanager.
export function receiveHeartbeat(heartbeat, now) {
  if (heartbeat?.notified) {
    return {
      heartbeat: { last: now, notified: false },
      changed: true,
      mails: [
        {
          subject: "[homelab] Cluster monitoring restored",
          text: `Alertmanager's heartbeat is back after ${minutes(now - heartbeat.last)} minutes.`,
        },
      ],
    };
  }
  const changed = !heartbeat || now - heartbeat.last >= HEARTBEAT_WRITE_INTERVAL;
  return { heartbeat: changed ? { last: now, notified: false } : heartbeat, changed, mails: [] };
}

// One email per Alertmanager notification (webhook payload version 4).
export function alertmanagerMail(payload) {
  const alerts = Array.isArray(payload.alerts) ? payload.alerts : [];
  const name = payload.commonLabels?.alertname || payload.groupLabels?.alertname || "alerts";
  const blocks = alerts.map((alert) => {
    const labels = alert.labels || {};
    const annotations = alert.annotations || {};
    return [
      `${String(alert.status || "").toUpperCase()} ${labels.alertname} (severity ${labels.severity || "none"}${labels.namespace ? `, namespace ${labels.namespace}` : ""})`,
      annotations.summary && `  ${annotations.summary}`,
      annotations.description && `  ${annotations.description}`,
      `  Since ${alert.startsAt}`,
      alert.status === "resolved" && alert.endsAt && `  Resolved ${alert.endsAt}`,
    ]
      .filter(Boolean)
      .join("\n");
  });
  return {
    subject: `[homelab] ${String(payload.status || "unknown").toUpperCase()}: ${name} (${alerts.length})`,
    text: blocks.join("\n\n") + (payload.externalURL ? `\n\nAlertmanager: ${payload.externalURL}` : ""),
  };
}

function base64(text) {
  return btoa(String.fromCharCode(...new TextEncoder().encode(text)));
}

// A plain text message for EmailMessage. Line breaks in the subject are removed (no header
// injection through alert labels); a non-ASCII subject is encoded (RFC 2047).
export function buildMessage({ from, to, subject, text, date = new Date(), id = crypto.randomUUID() }) {
  const line = subject.replace(/[\r\n]+/g, " ");
  return [
    `From: Homelab monitor <${from}>`,
    `To: ${to}`,
    `Subject: ${/^[\x20-\x7e]*$/.test(line) ? line : `=?UTF-8?B?${base64(line)}?=`}`,
    `Date: ${date.toUTCString()}`,
    `Message-ID: <${id}@${from.split("@")[1]}>`,
    "MIME-Version: 1.0",
    "Content-Type: text/plain; charset=utf-8",
    "Content-Transfer-Encoding: 8bit",
    "",
    text.replace(/\r?\n/g, "\r\n"),
    "",
  ].join("\r\n");
}

async function readJson(env, key) {
  return (await env.STATE.get(key, "json")) ?? null;
}

// Emails go out before the state is written: if sending fails, the next run tries again.
export function createWorker(EmailMessage, fetchFn = (...args) => fetch(...args)) {
  async function send(env, mails) {
    const { from, to } = settings(env);
    for (const mail of mails) {
      await env.EMAIL.send(new EmailMessage(from, to, buildMessage({ from, to, ...mail })));
    }
  }

  return {
    async fetch(request, env) {
      const { pathname } = new URL(request.url);
      if (request.method !== "POST" || (pathname !== "/heartbeat" && pathname !== "/alertmanager")) {
        return new Response("Not found\n", { status: 404 });
      }
      if (!authorized(request, env.WEBHOOK_TOKEN)) return new Response("Unauthorized\n", { status: 401 });
      let payload;
      try {
        payload = await request.json();
      } catch {
        return new Response("Invalid JSON\n", { status: 400 });
      }
      if (pathname === "/alertmanager") {
        await send(env, [alertmanagerMail(payload)]);
        return new Response("OK\n");
      }
      // A resolved Watchdog means Prometheus stopped sending it: not a heartbeat.
      if (payload.status !== "firing") return new Response("Ignored: not firing\n");
      const result = receiveHeartbeat(await readJson(env, HEARTBEAT_KEY), Date.now());
      await send(env, result.mails);
      if (result.changed) await env.STATE.put(HEARTBEAT_KEY, JSON.stringify(result.heartbeat));
      return new Response("OK\n");
    },

    async scheduled(event, env) {
      const { targets, downAfter } = settings(env);
      const now = event.scheduledTime ?? Date.now();
      const results = await Promise.all(targets.map((target) => probe(target, env, fetchFn)));
      const checked = evaluateTargets((await readJson(env, TARGETS_KEY)) ?? {}, results, now, downAfter);
      const heartbeat = checkHeartbeat(await readJson(env, HEARTBEAT_KEY), now, downAfter);
      await send(env, [...checked.mails, ...heartbeat.mails]);
      if (checked.changed) await env.STATE.put(TARGETS_KEY, JSON.stringify(checked.state));
      if (heartbeat.changed) await env.STATE.put(HEARTBEAT_KEY, JSON.stringify(heartbeat.heartbeat));
    },
  };
}
