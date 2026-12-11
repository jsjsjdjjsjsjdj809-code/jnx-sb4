/// JNX SB4 — License + Catalog API (PocketBase JSVM hooks)
/// All business logic runs server-side. Keys never leave the server.
/// Client (iOS apps) → /v1/activate, /v1/refresh, /v1/catalog
/// Admin (iOS admin app / web panel) → /v1/admin/* with X-Admin-Token

// ---------------------------------------------------------------- helpers

function nowISO() { return new Date().toISOString(); }

function isoInDays(days) {
  return new Date(Date.now() + days * 86400000).toISOString();
}

function parseDate(v) {
  if (!v) return null;
  const s = String(v);
  if (!s || s === "<nil>" || s === "null") return null;
  const d = new Date(s.replace(" ", "T"));
  return isNaN(d.getTime()) ? null : d;
}

function body(c) {
  try {
    const info = $apis.requestInfo(c);
    if (info && info.data && typeof info.data === "object") return info.data;
  } catch (e) {}
  try { return JSON.parse(readerToString(c.request().body) || "{}"); } catch (e) {}
  return {};
}

function header(c, name) {
  try { return (c.request().header.get(name) || "").trim(); } catch (e) { return ""; }
}

function clientIP(c) {
  const fwd = header(c, "X-Forwarded-For");
  if (fwd) return fwd.split(",")[0].trim();
  try { return c.realIP(); } catch (e) { return ""; }
}

function hash(s) { return $security.sha256(String(s || "")); }

function coll(name) { return $app.findCollectionByNameOrId(name); }

function setting(name, fallback) {
  try {
    const r = $app.findFirstRecordByFilter("jnx_settings", "name = {:n}", { n: name });
    return r.getString("value");
  } catch (e) { return fallback; }
}

function putSetting(name, value) {
  try {
    const r = $app.findFirstRecordByFilter("jnx_settings", "name = {:n}", { n: name });
    r.set("value", String(value));
    $app.save(r);
  } catch (e) {
    const rec = new Record(coll("jnx_settings"));
    rec.set("name", name);
    rec.set("value", String(value));
    $app.save(rec);
  }
}

function adminPassword() {
  let p = "";
  try { p = $os.getenv("JNX_ADMIN_PASSWORD") || ""; } catch (e) {}
  return p || setting("admin_password", "JNX2026");
}

function logEvent(kind, detail, keyId) {
  try {
    const rec = new Record(coll("jnx_events"));
    rec.set("kind", kind);
    rec.set("detail", detail || {});
    if (keyId) rec.set("key_ref", keyId);
    $app.save(rec);
  } catch (e) {}
}

function fail(c, code, message) { return c.json(code, { ok: false, error: message }); }

function requireAdmin(c) {
  const token = header(c, "X-Admin-Token");
  if (!token) return null;
  try {
    const rec = $app.findFirstRecordByFilter("jnx_admins", "token = {:t}", { t: token });
    const exp = parseDate(rec.getString("expires_at"));
    if (exp && exp.getTime() < Date.now()) return null;
    return rec;
  } catch (e) { return null; }
}

function keyByValue(value) {
  try {
    return $app.findFirstRecordByFilter("jnx_keys", "key = {:k}", { k: String(value || "").trim().toUpperCase() });
  } catch (e) { return null; }
}

function keyStatus(rec) {
  if (rec.getString("status") !== "active") return "revoked";
  const exp = parseDate(rec.getString("expires_at"));
  if (exp && exp.getTime() < Date.now()) return "expired";
  return "active";
}

function publicKey(rec) {
  return {
    id: rec.id,
    key: rec.getString("key"),
    plan: rec.getString("plan") || "basic",
    max_devices: rec.getInt("max_devices") || 1,
    device_count: rec.getInt("device_count") || 0,
    expires_at: rec.getString("expires_at"),
    status: keyStatus(rec),
    note: rec.getString("note"),
    batch: rec.getString("batch"),
    last_used_at: rec.getString("last_used_at"),
    created: rec.getString("created")
  };
}

const ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";

function randomBlock(n) {
  let raw = "";
  try { raw = $security.randomString(n * 2); } catch (e) { raw = String(Math.random()).slice(2); }
  let out = "";
  for (let i = 0; i < raw.length && out.length < n; i++) {
    const code = raw.charCodeAt(i);
    if (code >= 48 && code <= 57) out += ALPHABET[code % ALPHABET.length];
    else out += ALPHABET[(code * 7) % ALPHABET.length];
  }
  while (out.length < n) out += ALPHABET[(Date.now() + out.length) % ALPHABET.length];
  return out;
}

function genKey(prefix) {
  const p = (prefix || "JNX").toUpperCase().replace(/[^A-Z0-9]/g, "").slice(0, 6) || "JNX";
  const blocks = [];
  for (let i = 0; i < 4; i++) blocks.push(randomBlock(4));
  return p + "-" + blocks.join("-");
}

function createSession(c, keyRec, deviceRec, deviceId) {
  const token = "";
  let t = "";
  try { t = $security.randomString(48); } catch (e) { t = hash(Date.now() + keyRec.id + deviceId); }
  const rec = new Record(coll("jnx_sessions"));
  rec.set("token", t);
  rec.set("key_ref", keyRec.id);
  rec.set("device_ref", deviceRec.id);
  rec.set("device_id", deviceId);
  rec.set("expires_at", isoInDays(30));
  $app.save(rec);
  return t;
}

// ---------------------------------------------------------------- health

routerAdd("GET", "/api/jnx/health", (c) => {
  return c.json(200, { ok: true, service: "jnx-sb4-license", time: nowISO(), version: 1 });
});

// ---------------------------------------------------------------- activate

routerAdd("POST", "/api/jnx/activate", (c) => {
  const b = body(c);
  const deviceId = String(b.deviceId || "").trim();
  const keyValue = String(b.key || "").trim().toUpperCase();
  if (!deviceId) return fail(c, 400, "missing_device_id");
  if (!keyValue) return fail(c, 400, "missing_key");

  const keyRec = keyByValue(keyValue);
  if (!keyRec) return fail(c, 404, "key_not_found");

  const st = keyStatus(keyRec);
  if (st === "revoked") return fail(c, 403, "key_revoked");
  if (st === "expired") return fail(c, 403, "key_expired");

  const maxDev = keyRec.getInt("max_devices") || 1;
  const ipHash = hash(clientIP(c));

  let deviceRec = null;
  try {
    deviceRec = $app.findFirstRecordByFilter(
      "jnx_devices", "key_ref = {:k} && device_id = {:d}",
      { k: keyRec.id, d: deviceId }
    );
  } catch (e) { deviceRec = null; }

  if (deviceRec && deviceRec.getString("status") === "blocked") return fail(c, 403, "device_blocked");

  if (!deviceRec) {
    let count = 0;
    try {
      count = $app.countRecords("jnx_devices", $dbx.exp("key_ref = {:k}", { k: keyRec.id }));
    } catch (e) { count = keyRec.getInt("device_count") || 0; }
    if (count >= maxDev) return fail(c, 403, "device_limit_reached");

    deviceRec = new Record(coll("jnx_devices"));
    deviceRec.set("key_ref", keyRec.id);
    deviceRec.set("device_id", deviceId);
    deviceRec.set("device_name", String(b.deviceName || "iPhone").slice(0, 100));
    deviceRec.set("platform", String(b.platform || "iOS"));
    deviceRec.set("app_version", String(b.appVersion || ""));
    deviceRec.set("status", "active");
    deviceRec.set("ip_hash", ipHash);
    deviceRec.set("first_seen", nowISO());
    deviceRec.set("last_seen", nowISO());
    $app.save(deviceRec);
    logEvent("device.bind", { deviceId: hash(deviceId).slice(0, 12) }, keyRec.id);
  } else {
    deviceRec.set("last_seen", nowISO());
    deviceRec.set("app_version", String(b.appVersion || deviceRec.getString("app_version")));
    deviceRec.set("ip_hash", ipHash);
    $app.save(deviceRec);
  }

  const total = $app.countRecords("jnx_devices", $dbx.exp("key_ref = {:k}", { k: keyRec.id }));
  keyRec.set("device_count", total);
  keyRec.set("last_used_at", nowISO());
  $app.save(keyRec);

  const token = createSession(c, keyRec, deviceRec, deviceId);
  logEvent("license.activate", { plan: keyRec.getString("plan") }, keyRec.id);

  return c.json(200, {
    ok: true,
    token: token,
    session_days: 30,
    license: {
      plan: keyRec.getString("plan") || "basic",
      expires_at: keyRec.getString("expires_at"),
      max_devices: maxDev,
      devices_used: total,
      key_masked: keyValue.slice(0, 4) + "-****-" + keyValue.slice(-4)
    }
  });
});

// ---------------------------------------------------------------- refresh

routerAdd("POST", "/api/jnx/refresh", (c) => {
  const b = body(c);
  const token = String(b.token || "").trim();
  const deviceId = String(b.deviceId || "").trim();
  if (!token) return fail(c, 400, "missing_token");

  let sess = null;
  try { sess = $app.findFirstRecordByFilter("jnx_sessions", "token = {:t}", { t: token }); }
  catch (e) { return fail(c, 401, "session_invalid"); }
  if (!sess || sess.getBool("revoked")) return fail(c, 401, "session_revoked");
  if (deviceId && sess.getString("device_id") !== deviceId) return fail(c, 401, "session_device_mismatch");

  const exp = parseDate(sess.getString("expires_at"));
  if (exp && exp.getTime() < Date.now()) return fail(c, 401, "session_expired");

  let keyRec = null;
  try { keyRec = $app.findRecordById("jnx_keys", sess.getString("key_ref")); }
  catch (e) { return fail(c, 401, "key_missing"); }

  const st = keyStatus(keyRec);
  if (st !== "active") return fail(c, 403, st === "revoked" ? "key_revoked" : "key_expired");

  // sliding session
  sess.set("expires_at", isoInDays(30));
  $app.save(sess);

  return c.json(200, {
    ok: true,
    license: {
      plan: keyRec.getString("plan") || "basic",
      expires_at: keyRec.getString("expires_at"),
      max_devices: keyRec.getInt("max_devices") || 1,
      devices_used: keyRec.getInt("device_count") || 0
    }
  });
});

// ---------------------------------------------------------------- catalog

function latestCatalog(game) {
  try {
    const list = $app.findRecordsByFilter(
      "jnx_catalog", "game = {:g} && status = 'published'", "-version", 1, 0, { g: game }
    );
    return list.length ? list[0] : null;
  } catch (e) { return null; }
}

routerAdd("GET", "/api/jnx/catalog", (c) => {
  const info = $apis.requestInfo(c);
  const q = info.query || {};
  const game = String(q.game || "freefire");
  const token = String(q.token || "").trim();

  // license required to pull the catalog
  if (!token) return fail(c, 401, "missing_token");
  try {
    const sess = $app.findFirstRecordByFilter("jnx_sessions", "token = {:t}", { t: token });
    if (sess.getBool("revoked")) return fail(c, 401, "session_revoked");
    const exp = parseDate(sess.getString("expires_at"));
    if (exp && exp.getTime() < Date.now()) return fail(c, 401, "session_expired");
  } catch (e) { return fail(c, 401, "session_invalid"); }

  const rec = latestCatalog(game);
  if (!rec) return c.json(200, { ok: true, version: 0, game: game, rules: [], notes: "no catalog published" });

  let rules = [];
  try { rules = rec.get("rules") || []; } catch (e) { rules = []; }
  return c.json(200, {
    ok: true,
    version: rec.getInt("version") || 1,
    game: rec.getString("game"),
    game_build: rec.getString("game_build"),
    rules: rules,
    notes: rec.getString("notes"),
    etag: hash(rec.id + ":" + rec.getInt("version"))
  });
});

// ---------------------------------------------------------------- admin: login

routerAdd("POST", "/api/jnx/admin/login", (c) => {
  const b = body(c);
  const pass = String(b.password || "");
  if (!pass || pass !== adminPassword()) return fail(c, 401, "bad_password");

  let token = "";
  try { token = $security.randomString(56); } catch (e) { token = hash(Date.now() + pass); }
  const rec = new Record(coll("jnx_admins"));
  rec.set("token", token);
  rec.set("label", String(b.label || "admin"));
  rec.set("expires_at", isoInDays(30));
  $app.save(rec);
  logEvent("admin.login", { label: rec.getString("label") }, null);
  return c.json(200, { ok: true, token: token, expires_in_days: 30 });
});

routerAdd("POST", "/api/jnx/admin/password", (c) => {
  const auth = requireAdmin(c);
  if (!auth) return fail(c, 401, "unauthorized");
  const b = body(c);
  const next = String(b.newPassword || "");
  if (next.length < 6) return fail(c, 400, "password_too_short");
  putSetting("admin_password", next);
  try {
    const rows = $app.findRecordsByFilter("jnx_admins", "id != ''", "-created", 200, 0);
    for (const r of rows) $app.delete(r);
  } catch (e) {}
  return c.json(200, { ok: true, note: "password changed, re-login required" });
});

// ---------------------------------------------------------------- admin: stats

routerAdd("GET", "/api/jnx/admin/stats", (c) => {
  if (!requireAdmin(c)) return fail(c, 401, "unauthorized");
  const totalKeys = $app.countRecords("jnx_keys");
  const totalDevices = $app.countRecords("jnx_devices");
  let active = 0, revoked = 0, expired = 0;
  try {
    const rows = $app.findRecordsByFilter("jnx_keys", "id != ''", "-created", 500, 0);
    for (const r of rows) {
      const s = keyStatus(r);
      if (s === "active") active++; else if (s === "revoked") revoked++; else expired++;
    }
  } catch (e) {}
  let catalogVersion = 0, gameBuild = "";
  const cat = latestCatalog("freefire");
  if (cat) { catalogVersion = cat.getInt("version") || 0; gameBuild = cat.getString("game_build"); }
  return c.json(200, {
    ok: true, total_keys: totalKeys, active_keys: active, revoked_keys: revoked,
    expired_keys: expired, total_devices: totalDevices,
    catalog_version: catalogVersion, catalog_build: gameBuild
  });
});

// ---------------------------------------------------------------- admin: keys

routerAdd("GET", "/api/jnx/admin/keys", (c) => {
  if (!requireAdmin(c)) return fail(c, 401, "unauthorized");
  const info = $apis.requestInfo(c);
  const q = info.query || {};
  const perPage = Math.min(parseInt(q.perPage || "50", 10) || 50, 100);
  const page = Math.max(parseInt(q.page || "1", 10) || 1, 1);
  const search = String(q.q || "").trim().toUpperCase();

  let filter = "id != ''";
  const params = {};
  if (search) { filter += " && key ~ {:q}"; params.q = search; }

  const rows = $app.findRecordsByFilter("jnx_keys", filter, "-created", perPage, (page - 1) * perPage, params);
  return c.json(200, { ok: true, page: page, perPage: perPage, items: rows.map(publicKey) });
});

routerAdd("POST", "/api/jnx/admin/keys", (c) => {
  if (!requireAdmin(c)) return fail(c, 401, "unauthorized");
  const b = body(c);
  const count = Math.min(Math.max(parseInt(b.count || "1", 10) || 1, 1), 200);
  const days = Math.max(parseInt(b.days || "30", 10) || 30, 1);
  const maxDevices = Math.min(Math.max(parseInt(b.devices || "1", 10) || 1, 1), 20);
  const plan = ["basic", "pro", "lifetime"].indexOf(String(b.plan)) >= 0 ? String(b.plan) : "basic";
  const prefix = String(b.prefix || "JNX");
  const note = String(b.note || "");
  const batch = String(b.batch || ("B" + Date.now().toString(36).toUpperCase()));
  const expiresAt = plan === "lifetime" ? "" : isoInDays(days);

  const created = [];
  for (let i = 0; i < count; i++) {
    let value = genKey(prefix);
    let guard = 0;
    while (keyByValue(value) && guard < 5) { value = genKey(prefix); guard++; }
    const rec = new Record(coll("jnx_keys"));
    rec.set("key", value);
    rec.set("plan", plan);
    rec.set("max_devices", maxDevices);
    rec.set("expires_at", expiresAt);
    rec.set("status", "active");
    rec.set("note", note);
    rec.set("batch", batch);
    rec.set("device_count", 0);
    $app.save(rec);
    created.push(publicKey(rec));
  }
  logEvent("keys.create", { count: created.length, days: days, plan: plan, batch: batch }, null);
  return c.json(200, { ok: true, batch: batch, items: created });
});

routerAdd("POST", "/api/jnx/admin/keys/revoke", (c) => {
  if (!requireAdmin(c)) return fail(c, 401, "unauthorized");
  const b = body(c);
  const rec = keyByValue(b.key);
  if (!rec) return fail(c, 404, "key_not_found");
  rec.set("status", "revoked");
  $app.save(rec);
  try {
    const sess = $app.findRecordsByFilter("jnx_sessions", "key_ref = {:k}", "", 500, 0, { k: rec.id });
    for (const s of sess) { s.set("revoked", true); $app.save(s); }
  } catch (e) {}
  logEvent("keys.revoke", { key: rec.getString("key") }, rec.id);
  return c.json(200, { ok: true, key: publicKey(rec) });
});

routerAdd("POST", "/api/jnx/admin/keys/restore", (c) => {
  if (!requireAdmin(c)) return fail(c, 401, "unauthorized");
  const b = body(c);
  const rec = keyByValue(b.key);
  if (!rec) return fail(c, 404, "key_not_found");
  rec.set("status", "active");
  $app.save(rec);
  logEvent("keys.restore", { key: rec.getString("key") }, rec.id);
  return c.json(200, { ok: true, key: publicKey(rec) });
});

routerAdd("POST", "/api/jnx/admin/keys/extend", (c) => {
  if (!requireAdmin(c)) return fail(c, 401, "unauthorized");
  const b = body(c);
  const rec = keyByValue(b.key);
  if (!rec) return fail(c, 404, "key_not_found");
  const days = Math.max(parseInt(b.days || "30", 10) || 30, 1);
  const cur = parseDate(rec.getString("expires_at"));
  const base = cur && cur.getTime() > Date.now() ? cur.getTime() : Date.now();
  rec.set("expires_at", new Date(base + days * 86400000).toISOString());
  rec.set("status", "active");
  $app.save(rec);
  logEvent("keys.extend", { days: days }, rec.id);
  return c.json(200, { ok: true, key: publicKey(rec) });
});

// ---------------------------------------------------------------- admin: devices

routerAdd("GET", "/api/jnx/admin/devices", (c) => {
  if (!requireAdmin(c)) return fail(c, 401, "unauthorized");
  const info = $apis.requestInfo(c);
  const q = info.query || {};
  const keyValue = String(q.key || "").trim().toUpperCase();
  let filter = "id != ''";
  const params = {};
  if (keyValue) {
    const keyRec = keyByValue(keyValue);
    if (!keyRec) return c.json(200, { ok: true, items: [] });
    filter += " && key_ref = {:k}";
    params.k = keyRec.id;
  }
  const rows = $app.findRecordsByFilter("jnx_devices", filter, "-last_seen", 100, 0, params);
  return c.json(200, {
    ok: true,
    items: rows.map((r) => ({
      id: r.id, key_id: r.getString("key_ref"), device_id: r.getString("device_id"),
      device_name: r.getString("device_name"), platform: r.getString("platform"),
      app_version: r.getString("app_version"), status: r.getString("status"),
      first_seen: r.getString("first_seen"), last_seen: r.getString("last_seen")
    }))
  });
});

routerAdd("POST", "/api/jnx/admin/devices/unbind", (c) => {
  if (!requireAdmin(c)) return fail(c, 401, "unauthorized");
  const b = body(c);
  const id = String(b.deviceRecordId || "");
  if (!id) return fail(c, 400, "missing_id");
  let rec = null;
  try { rec = $app.findRecordById("jnx_devices", id); } catch (e) { return fail(c, 404, "device_not_found"); }
  const keyId = rec.getString("key_ref");
  $app.delete(rec);
  try {
    const keyRec = $app.findRecordById("jnx_keys", keyId);
    const total = $app.countRecords("jnx_devices", $dbx.exp("key_ref = {:k}", { k: keyId }));
    keyRec.set("device_count", total);
    $app.save(keyRec);
  } catch (e) {}
  logEvent("device.unbind", { deviceRecordId: id }, null);
  return c.json(200, { ok: true });
});

// ---------------------------------------------------------------- admin: catalog

routerAdd("GET", "/api/jnx/admin/catalog", (c) => {
  if (!requireAdmin(c)) return fail(c, 401, "unauthorized");
  const rows = $app.findRecordsByFilter("jnx_catalog", "id != ''", "-version", 50, 0);
  return c.json(200, {
    ok: true,
    items: rows.map((r) => ({
      id: r.id, game: r.getString("game"), game_build: r.getString("game_build"),
      version: r.getInt("version"), status: r.getString("status"),
      notes: r.getString("notes"), updated: r.getString("updated"),
      rule_count: (function () { try { const x = r.get("rules"); return (x && x.length) || 0; } catch (e) { return 0; } })()
    }))
  });
});

routerAdd("POST", "/api/jnx/admin/catalog", (c) => {
  if (!requireAdmin(c)) return fail(c, 401, "unauthorized");
  const b = body(c);
  const game = String(b.game || "freefire");
  const build = String(b.game_build || "");
  const notes = String(b.notes || "");
  let rules = b.rules;
  if (typeof rules === "string") {
    try { rules = JSON.parse(rules); } catch (e) { return fail(c, 400, "rules_not_json"); }
  }
  if (!rules || !rules.length) return fail(c, 400, "empty_rules");

  const prev = latestCatalog(game);
  const version = prev ? (prev.getInt("version") || 1) + 1 : 1;

  if (prev) { prev.set("status", "archived"); $app.save(prev); }

  const rec = new Record(coll("jnx_catalog"));
  rec.set("game", game);
  rec.set("game_build", build);
  rec.set("version", version);
  rec.set("rules", rules);
  rec.set("status", "published");
  rec.set("notes", notes);
  $app.save(rec);
  logEvent("catalog.publish", { version: version, build: build, count: rules.length }, null);
  return c.json(200, { ok: true, version: version, etag: hash(rec.id + ":" + version) });
});

routerAdd("POST", "/api/jnx/admin/catalog/rollback", (c) => {
  if (!requireAdmin(c)) return fail(c, 401, "unauthorized");
  const b = body(c);
  const game = String(b.game || "freefire");
  const rows = $app.findRecordsByFilter("jnx_catalog", "game = {:g}", "-version", 50, 0, { g: game });
  if (rows.length < 2) return fail(c, 400, "nothing_to_rollback");
  const cur = rows[0];
  const prev = rows[1];
  cur.set("status", "archived");
  $app.save(cur);
  prev.set("status", "published");
  $app.save(prev);
  return c.json(200, { ok: true, version: prev.getInt("version") });
});

// ---------------------------------------------------------------- admin: events

routerAdd("GET", "/api/jnx/admin/events", (c) => {
  if (!requireAdmin(c)) return fail(c, 401, "unauthorized");
  const rows = $app.findRecordsByFilter("jnx_events", "id != ''", "-created", 50, 0);
  return c.json(200, {
    ok: true,
    items: rows.map((r) => ({
      id: r.id, kind: r.getString("kind"), detail: (function () { try { return r.get("detail"); } catch (e) { return null; } })(),
      created: r.getString("created")
    }))
  });
});
