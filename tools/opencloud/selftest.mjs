#!/usr/bin/env node
// Offline self-test for the Open Cloud scripts. Stubs fetch (no network, no real key) and asserts
// the URLs, headers, bodies, retry/polling behavior and error handling.
//   node tools/opencloud/selftest.mjs

import assert from "node:assert/strict";
import { mkdtemp, readFile, writeFile } from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { parseArgs, redact, retryAfterMs } from "./lib.mjs";
import { VERSIONS_API_MAX_BYTES, contentTypeFor, publishPlace } from "./publish-place.mjs";
import {
  buildPathMap,
  fetchLogs,
  rewriteRepoRequires,
  runLuau,
  safeTaskPath,
} from "./run-luau.mjs";

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const KEY = "rbx-test-key-0123456789-SECRET";
const ENV = { ROBLOX_API_KEY: KEY, ROBLOX_UNIVERSE_ID: "111", ROBLOX_PLACE_ID: "222" };

let passed = 0;
let failed = 0;
async function test(name, fn) {
  try {
    await fn();
    passed++;
    console.log(`PASS  ${name}`);
  } catch (err) {
    failed++;
    console.log(`FAIL  ${name}\n      ${err.stack?.split("\n").slice(0, 4).join("\n      ")}`);
  }
}

/** Builds a fetch stub from a list of responders consumed in order. Records every call. */
function stubFetch(responders) {
  const calls = [];
  const queue = [...responders];
  const impl = async (url, init = {}) => {
    calls.push({ url: String(url), init });
    const next = queue.shift();
    assert.ok(next, `unexpected extra request: ${init.method} ${url}`);
    return typeof next === "function" ? next(String(url), init) : next;
  };
  impl.calls = calls;
  return impl;
}
const json = (status, body, headers = {}) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json", ...headers },
  });
const text = (status, body, headers = {}) => new Response(body, { status, headers });
const noSleep = async () => {};
const quiet = () => {};

const dir = await mkdtemp(path.join(os.tmpdir(), "opencloud-selftest-"));
const rbxl = path.join(dir, "place.rbxl");
const rbxlx = path.join(dir, "place.rbxlx");
await writeFile(rbxl, Buffer.from([0x3c, 0x72, 0x6f, 0x62, 0x6c, 0x6f, 0x78, 0x21, 1, 2, 3]));
await writeFile(rbxlx, "<roblox></roblox>");

// ---------------------------------------------------------------- lib
await test("lib: parseArgs handles positionals, --k v, --k=v and booleans", () => {
  const { positional, options } = parseArgs(
    ["a.luau", "--version", "5", "--timeout=30", "--rewrite-repo-requires"],
    { booleans: ["rewrite-repo-requires"] },
  );
  assert.deepEqual(positional, ["a.luau"]);
  assert.deepEqual(options, { version: "5", timeout: "30", "rewrite-repo-requires": true });
  assert.throws(() => parseArgs(["--version"]), /needs a value/);
});
await test("lib: redact removes the secret", () => {
  assert.equal(redact(`oops ${KEY} again ${KEY}`, [KEY]), "oops *** again ***");
});
await test("lib: retryAfterMs reads seconds", () => {
  assert.equal(retryAfterMs(new Headers({ "retry-after": "3" })), 3000);
  assert.equal(retryAfterMs(new Headers()), null);
});

// ---------------------------------------------------------------- publish-place
await test("publish: content types per extension", () => {
  assert.equal(contentTypeFor("x.rbxl"), "application/octet-stream");
  assert.equal(contentTypeFor("x.RBXLX"), "application/xml");
  assert.throws(() => contentTypeFor("x.zip"), /Unsupported file extension/);
});

await test("publish: versions API request shape (Saved, .rbxl)", async () => {
  const f = stubFetch([json(200, { versionNumber: 7 })]);
  const result = await publishPlace({
    env: ENV,
    file: rbxl,
    versionType: "Saved",
    fetchImpl: f,
    sleepImpl: noSleep,
    log: quiet,
  });
  assert.deepEqual(result, { versionNumber: 7, published: false });
  const [call] = f.calls;
  assert.equal(
    call.url,
    "https://apis.roblox.com/universes/v1/111/places/222/versions?versionType=Saved",
  );
  assert.equal(call.init.method, "POST");
  assert.equal(call.init.headers["x-api-key"], KEY);
  assert.equal(call.init.headers["Content-Type"], "application/octet-stream");
  assert.deepEqual(Buffer.from(call.init.body), await readFile(rbxl));
});

await test("publish: versions API Published + XML content type", async () => {
  const f = stubFetch([text(200, '{"versionNumber":12}')]);
  const result = await publishPlace({
    env: ENV,
    file: rbxlx,
    versionType: "Published",
    fetchImpl: f,
    sleepImpl: noSleep,
    log: quiet,
  });
  assert.deepEqual(result, { versionNumber: 12, published: true });
  assert.match(f.calls[0].url, /versionType=Published$/);
  assert.equal(f.calls[0].init.headers["Content-Type"], "application/xml");
});

for (const [status, pattern] of [
  [400, /invalid file content/i],
  [401, /API key not valid/],
  [403, /not allowed/],
  [404, /does not exist/],
  [409, /does not belong/],
  [500, /internal error/],
]) {
  await test(`publish: HTTP ${status} gives a clear message and never leaks the key`, async () => {
    const f = stubFetch([text(status, `server echoed ${KEY} by mistake`)]);
    await assert.rejects(
      publishPlace({ env: ENV, file: rbxl, fetchImpl: f, sleepImpl: noSleep, log: quiet }),
      (err) => {
        assert.match(err.message, new RegExp(`HTTP ${status}`));
        assert.match(err.message, pattern);
        assert.ok(!err.message.includes(KEY), "key leaked into the error message");
        assert.equal(err.status, status);
        return true;
      },
    );
  });
}

await test("publish: 429 honors Retry-After and then succeeds", async () => {
  const delays = [];
  const f = stubFetch([
    text(429, "slow down", { "retry-after": "4" }),
    json(200, { versionNumber: 3 }),
  ]);
  const result = await publishPlace({
    env: ENV,
    file: rbxl,
    fetchImpl: f,
    sleepImpl: async (ms) => delays.push(ms),
    log: quiet,
  });
  assert.equal(result.versionNumber, 3);
  assert.deepEqual(delays, [4000]);
  assert.equal(f.calls.length, 2);
});

await test("publish: gives up after the retry budget on persistent 503", async () => {
  const f = stubFetch([text(503, "x"), text(503, "x"), text(503, "x"), text(503, "x")]);
  await assert.rejects(
    publishPlace({ env: ENV, file: rbxl, fetchImpl: f, sleepImpl: noSleep, log: quiet }),
    /HTTP 503/,
  );
  assert.equal(f.calls.length, 4);
});

await test("publish: validates input before any request", async () => {
  const f = stubFetch([]);
  const base = { fetchImpl: f, sleepImpl: noSleep, log: quiet };
  await assert.rejects(
    publishPlace({ ...base, env: { ...ENV, ROBLOX_API_KEY: "" }, file: rbxl }),
    /Missing ROBLOX_API_KEY/,
  );
  await assert.rejects(
    publishPlace({ ...base, env: { ...ENV, ROBLOX_UNIVERSE_ID: "12abc" }, file: rbxl }),
    /must be a positive integer/,
  );
  await assert.rejects(
    publishPlace({ ...base, env: { ...ENV, ROBLOX_PLACE_ID: "../x" }, file: rbxl }),
    /must be a positive integer/,
  );
  await assert.rejects(
    publishPlace({ ...base, env: ENV, file: rbxl, versionType: "Live" }),
    /Version type must be/,
  );
  await assert.rejects(
    publishPlace({ ...base, env: ENV, file: path.join(dir, "missing.rbxl") }),
    /not found/,
  );
  await assert.rejects(publishPlace({ ...base, env: ENV, file: undefined }), /No place file/);
  assert.equal(f.calls.length, 0);
});

await test("publish: rejects files over the documented 10 MiB limit of the versions API", async () => {
  const big = path.join(dir, "big.rbxl");
  await writeFile(big, Buffer.alloc(VERSIONS_API_MAX_BYTES + 1));
  const f = stubFetch([]);
  await assert.rejects(
    publishPlace({ env: ENV, file: big, fetchImpl: f, sleepImpl: noSleep, log: quiet }),
    /10 MiB/,
  );
  assert.equal(f.calls.length, 0);
});

await test("publish: assets API sends multipart PATCH then polls the operation", async () => {
  const f = stubFetch([
    json(200, { path: "operations/op-1", operationId: "op-1", done: false }),
    json(200, { path: "operations/op-1", operationId: "op-1", done: false }),
    json(200, {
      path: "operations/op-1",
      operationId: "op-1",
      done: true,
      response: { path: "assets/222", revisionId: "9", isPublished: true },
    }),
  ]);
  const result = await publishPlace({
    env: ENV,
    file: rbxl,
    versionType: "Published",
    api: "assets",
    fetchImpl: f,
    sleepImpl: noSleep,
    log: quiet,
  });
  assert.deepEqual(result, { versionNumber: 9, published: true });
  const [patch, poll1, poll2] = f.calls;
  assert.equal(patch.url, "https://apis.roblox.com/assets/v1/assets/222");
  assert.equal(patch.init.method, "PATCH");
  assert.equal(patch.init.headers["x-api-key"], KEY);
  assert.ok(patch.init.body instanceof FormData);
  assert.deepEqual(JSON.parse(patch.init.body.get("request")), {
    assetId: 222,
    assetType: "Place",
    published: true,
  });
  const file = patch.init.body.get("fileContent");
  assert.equal(file.type, "application/octet-stream");
  assert.equal(file.size, (await readFile(rbxl)).length);
  for (const poll of [poll1, poll2]) {
    assert.equal(poll.url, "https://apis.roblox.com/assets/v1/operations/op-1");
    assert.equal(poll.init.method, "GET");
    assert.equal(poll.init.headers["x-api-key"], KEY);
  }
});

await test("publish: assets API Saved sends published=false and surfaces operation errors", async () => {
  const f = stubFetch([
    json(200, {
      path: "operations/op-2",
      operationId: "op-2",
      done: true,
      error: { code: "INVALID_ARGUMENT", message: "bad place file" },
    }),
  ]);
  await assert.rejects(
    publishPlace({
      env: ENV,
      file: rbxl,
      versionType: "Saved",
      api: "assets",
      fetchImpl: f,
      sleepImpl: noSleep,
      log: quiet,
    }),
    /INVALID_ARGUMENT bad place file/,
  );
  assert.equal(JSON.parse(f.calls[0].init.body.get("request")).published, false);
});

// ---------------------------------------------------------------- run-luau
const TASK_PATH = "universes/111/places/222/versions/5/luau-execution-sessions/sess-1/tasks/task-1";
const created = (state = "QUEUED") => json(200, { path: TASK_PATH, state });
const logsBody = (...msgs) =>
  json(200, {
    luauExecutionSessionTaskLogs: [
      { structuredMessages: msgs.map((m) => ({ message: m, messageType: "OUTPUT" })) },
    ],
  });

await test("luau: creates a versioned task, polls with backoff, reads logs", async () => {
  const delays = [];
  const f = stubFetch([
    created("QUEUED"),
    json(200, { path: TASK_PATH, state: "PROCESSING" }),
    json(200, { path: TASK_PATH, state: "COMPLETE", output: { results: [{ ok: true }] } }),
    logsBody("PASS a", "RESULT: PASS"),
  ]);
  const res = await runLuau({
    env: ENV,
    script: "print('hi')",
    version: "5",
    timeoutSeconds: 90,
    fetchImpl: f,
    sleepImpl: async (ms) => delays.push(ms),
    log: quiet,
  });
  assert.equal(res.ok, true);
  assert.equal(res.state, "COMPLETE");
  assert.deepEqual(
    res.logs.map((l) => l.message),
    ["PASS a", "RESULT: PASS"],
  );
  const [create, poll1, poll2, logs] = f.calls;
  assert.equal(
    create.url,
    "https://apis.roblox.com/cloud/v2/universes/111/places/222/versions/5/luau-execution-session-tasks",
  );
  assert.equal(create.init.method, "POST");
  assert.equal(create.init.headers["x-api-key"], KEY);
  assert.equal(create.init.headers["Content-Type"], "application/json");
  assert.deepEqual(JSON.parse(create.init.body), { script: "print('hi')", timeout: "90s" });
  assert.equal(poll1.url, `https://apis.roblox.com/cloud/v2/${TASK_PATH}`);
  assert.equal(poll2.url, `https://apis.roblox.com/cloud/v2/${TASK_PATH}`);
  assert.match(
    logs.url,
    new RegExp(
      `^https://apis.roblox.com/cloud/v2/${TASK_PATH}/logs\\?view=STRUCTURED&maxPageSize=10000$`,
    ),
  );
  assert.deepEqual(delays, [2000, 3000]); // exponential backoff
});

await test("luau: un-versioned endpoint when no version is given", async () => {
  const f = stubFetch([created("COMPLETE"), logsBody("x")]);
  await runLuau({ env: ENV, script: "return 1", fetchImpl: f, sleepImpl: noSleep, log: quiet });
  assert.equal(
    f.calls[0].url,
    "https://apis.roblox.com/cloud/v2/universes/111/places/222/luau-execution-session-tasks",
  );
});

await test("luau: failed script gives ok=false with error details and logs", async () => {
  const f = stubFetch([
    created(),
    json(200, {
      path: TASK_PATH,
      state: "FAILED",
      error: { code: "SCRIPT_ERROR", message: "cloud-smoke: 2 check(s) failed" },
    }),
    logsBody("FAIL something"),
  ]);
  const res = await runLuau({
    env: ENV,
    script: "error('x')",
    version: "5",
    fetchImpl: f,
    sleepImpl: noSleep,
    log: quiet,
  });
  assert.equal(res.ok, false);
  assert.equal(res.state, "FAILED");
  assert.equal(res.task.error.code, "SCRIPT_ERROR");
  assert.equal(res.logs[0].message, "FAIL something");
});

await test("luau: a returned { ok = false } counts as failure even when the task completes", async () => {
  const done = json(200, {
    path: TASK_PATH,
    state: "COMPLETE",
    output: { results: [{ ok: false }] },
  });
  const g = stubFetch([done, logsBody("x")]);
  const res = await runLuau({
    env: ENV,
    script: "return {ok=false}",
    version: "5",
    fetchImpl: g,
    sleepImpl: noSleep,
    log: quiet,
  });
  assert.equal(res.ok, false);
});

await test("luau: structured and flat log formats and pagination", async () => {
  const f = stubFetch([
    json(200, {
      luauExecutionSessionTaskLogs: [
        {
          structuredMessages: [
            { message: "a", messageType: "OUTPUT" },
            { message: "b", messageType: "WARNING" },
          ],
        },
      ],
      nextPageToken: "tok",
    }),
    json(200, { luauExecutionSessionTaskLogs: [{ messages: ["c"] }] }),
  ]);
  const lines = await fetchLogs({
    apiKey: KEY,
    taskPath: TASK_PATH,
    fetchImpl: f,
    sleepImpl: noSleep,
    log: quiet,
  });
  assert.deepEqual(lines, [
    { type: "OUTPUT", message: "a" },
    { type: "WARNING", message: "b" },
    { type: "OUTPUT", message: "c" },
  ]);
  assert.match(f.calls[1].url, /pageToken=tok/);
});

for (const [status, pattern] of [
  [401, /luau-execution-session:write/],
  [404, /version/i],
  [429, /5 task creations/],
]) {
  await test(`luau: create returns HTTP ${status} -> explained error, key redacted`, async () => {
    const stubs = {
      429: [text(429, "x"), text(429, "x"), text(429, "x"), text(429, `echo ${KEY}`)],
      404: Array.from({ length: 5 }, () => text(404, `echo ${KEY}`)), // first try + 4 "not visible yet" retries
    };
    const f = stubFetch(stubs[status] ?? [text(status, `echo ${KEY}`)]);
    await assert.rejects(
      runLuau({
        env: ENV,
        script: "x",
        version: "5",
        fetchImpl: f,
        sleepImpl: noSleep,
        log: quiet,
      }),
      (err) => {
        assert.match(err.message, new RegExp(`HTTP ${status}`));
        assert.match(err.message, pattern);
        assert.ok(!err.message.includes(KEY));
        return true;
      },
    );
  });
}

await test("luau: a just-uploaded version that is not visible yet (404) is retried", async () => {
  const delays = [];
  const f = stubFetch([
    text(404, "not found"),
    text(404, "not found"),
    created("COMPLETE"),
    logsBody("x"),
  ]);
  const res = await runLuau({
    env: ENV,
    script: "x",
    version: "5",
    fetchImpl: f,
    sleepImpl: async (ms) => delays.push(ms),
    log: quiet,
  });
  assert.equal(res.ok, true);
  assert.deepEqual(delays, [5000, 5000]);
});

await test("luau: 404 is not retried without a version number", async () => {
  const f = stubFetch([text(404, "nope")]);
  await assert.rejects(
    runLuau({ env: ENV, script: "x", fetchImpl: f, sleepImpl: noSleep, log: quiet }),
    /HTTP 404/,
  );
  assert.equal(f.calls.length, 1);
});

await test("luau: gives up when the task never finishes", async () => {
  let now = 0;
  const realNow = Date.now;
  Date.now = () => now;
  try {
    const f = stubFetch([
      created("QUEUED"),
      ...Array.from({ length: 50 }, () => json(200, { path: TASK_PATH, state: "PROCESSING" })),
    ]);
    await assert.rejects(
      runLuau({
        env: ENV,
        script: "x",
        version: "5",
        pollTimeoutSeconds: 20,
        fetchImpl: f,
        sleepImpl: async (ms) => {
          now += ms;
        },
        log: quiet,
      }),
      /did not finish within 20s/,
    );
  } finally {
    Date.now = realNow;
  }
});

await test("luau: rejects suspicious task paths and bad ids", async () => {
  assert.throws(() => safeTaskPath("https://evil.example/x"), /Unexpected task path/);
  assert.throws(() => safeTaskPath("universes/1/places/2/../../x"), /Unexpected task path/);
  assert.equal(safeTaskPath(TASK_PATH), TASK_PATH);
  await assert.rejects(
    runLuau({ env: ENV, script: "x", version: "5; rm", fetchImpl: stubFetch([]), log: quiet }),
    /must be a positive integer/,
  );
  await assert.rejects(
    runLuau({
      env: { ...ENV, ROBLOX_API_KEY: "" },
      script: "x",
      fetchImpl: stubFetch([]),
      log: quiet,
    }),
    /Missing ROBLOX_API_KEY/,
  );
});

// ---------------------------------------------------------------- require rewriting
const project = JSON.parse(await readFile(path.join(repoRoot, "default.project.json"), "utf8"));

await test("rewrite: Rojo project tree maps src folders to instance paths", () => {
  const map = buildPathMap(project);
  assert.deepEqual(map.get("src/shared"), ["ReplicatedStorage", "Shared"]);
  assert.deepEqual(map.get("src/server"), ["ServerScriptService", "CatalogServer"]);
});

await test("rewrite: string requires become instance requires", () => {
  const src = [
    'local A = require("../src/shared/ItemNormalizer")',
    "local B = require('../src/server/Validation/Validate')",
    'local C = require("./other")', // untouched: not a repo path
  ].join("\n");
  const out = rewriteRepoRequires(src, project);
  assert.ok(
    out.includes('local A = require(game:GetService("ReplicatedStorage").Shared.ItemNormalizer)'),
  );
  assert.ok(
    out.includes(
      'local B = require(game:GetService("ServerScriptService").CatalogServer.Validation.Validate)',
    ),
  );
  assert.ok(out.includes('local C = require("./other")'));
  assert.throws(() => rewriteRepoRequires('require("../src/unknown/X")', project), /Cannot map/);
});

await test("rewrite: tests/run.luau has no string repo requires left after rewriting", async () => {
  const source = await readFile(path.join(repoRoot, "tests/run.luau"), "utf8");
  const before = (source.match(/require\("\.\.\/src\//g) ?? []).length;
  assert.ok(before > 0, "expected string requires in tests/run.luau");
  const out = rewriteRepoRequires(source, project);
  assert.ok(!/require\(\s*["']\.\.\/src\//.test(out), "string requires remain");
  assert.equal((out.match(/require\(game:GetService\(/g) ?? []).length, before);
});

console.log(`\n${passed} passed, ${failed} failed`);
process.exit(failed > 0 ? 1 : 0);
