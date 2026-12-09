#!/usr/bin/env node
// Runs a Luau script on Roblox servers against a specific place version using the
// Open Cloud Luau Execution API, waits for it to finish, prints the logs and exits
// non-zero when the script fails (unhandled error()) or the task does not complete.
//
// Usage:
//   ROBLOX_API_KEY=... ROBLOX_UNIVERSE_ID=... ROBLOX_PLACE_ID=... ROBLOX_PLACE_VERSION=12 \
//     node tools/opencloud/run-luau.mjs tools/opencloud/tests/cloud-smoke.luau [options]
//
// Options:
//   --version N               Place version (default: $ROBLOX_PLACE_VERSION). Without a version the
//                             un-versioned endpoint is used (docs do not say which version that is).
//   --timeout SECONDS         Script time limit sent to Roblox (default 120; Roblox's own max is 5 min).
//   --poll-timeout SECONDS    How long this tool waits for the task to finish (default 600).
//   --rewrite-repo-requires   Rewrite string requires such as require("../src/shared/X") into
//                             instance requires, using the Rojo project tree (used for tests/run.luau).
//   --project FILE            Rojo project used by --rewrite-repo-requires (default default.project.json).
//   --title TEXT              Heading used in the GitHub job summary.
//
// Endpoints (docs/CLOUD.md lists the doc files they were verified against):
//   POST /cloud/v2/universes/{u}/places/{p}/versions/{v}/luau-execution-session-tasks   (scope universe.place.luau-execution-session:write)
//   GET  /cloud/v2/{task.path}                                                          (scope ...:read or :write)
//   GET  /cloud/v2/{task.path}/logs?view=STRUCTURED                                     (scope ...:read or :write)

import { readFile } from "node:fs/promises";
import {
  BASE_URL,
  HttpError,
  appendSummary,
  describeErrorBody,
  fetchWithRetry,
  isMain,
  parseArgs,
  redact,
  requireEnv,
  requireId,
  sleep,
} from "./lib.mjs";

export const MAX_SCRIPT_BYTES = 4 * 1024 * 1024; // "Scripts can be up to 4 MB" (openapi.json, LuauExecutionSessionTask)
const TERMINAL_STATES = new Set(["COMPLETE", "FAILED", "CANCELLED"]);

/** Maps each Rojo `$path` in a project file to its Roblox instance path, e.g. src/shared -> ["ReplicatedStorage","Shared"]. */
export function buildPathMap(project) {
  const map = new Map();
  const walk = (node, trail) => {
    for (const [key, value] of Object.entries(node)) {
      if (key.startsWith("$") || typeof value !== "object" || value === null) continue;
      const next = [...trail, key];
      if (typeof value.$path === "string")
        map.set(value.$path.replace(/\\/g, "/").replace(/\/$/, ""), next);
      walk(value, next);
    }
  };
  walk(project.tree ?? {}, []);
  return map;
}

/**
 * Rewrites require("../src/<dir>/<Module>") (string requires used by the Luau CLI test runner)
 * into instance requires that work inside a place built from the same Rojo project.
 * Throws when a path cannot be mapped so a rename never silently skips tests.
 */
export function rewriteRepoRequires(source, project) {
  const map = buildPathMap(project);
  return source.replace(
    /require\(\s*(["'])((?:\.\.\/)+|\.\/)?src\/([A-Za-z0-9_./-]+)\1\s*\)/g,
    (_m, _q, _rel, rest) => {
      const full = `src/${rest}`;
      // Longest mapped prefix wins (src/server/Services -> ... if it ever gets its own $path).
      const prefixes = [...map.keys()]
        .filter((p) => full === p || full.startsWith(`${p}/`))
        .sort((a, b) => b.length - a.length);
      if (!prefixes.length)
        throw new Error(`Cannot map require path "${full}" to the Rojo project tree.`);
      const [service, ...names] = map.get(prefixes[0]);
      const tail = full.slice(prefixes[0].length).split("/").filter(Boolean);
      let expr = `game:GetService("${service}")`;
      for (const name of [...names, ...tail]) {
        if (!/^[A-Za-z0-9_]+$/.test(name))
          throw new Error(`Unsupported instance name "${name}" in ${full}.`);
        expr += `.${name}`;
      }
      return `require(${expr})`;
    },
  );
}

function parseDurationSeconds(text, name) {
  const n = Number(text);
  if (!Number.isFinite(n) || n <= 0)
    throw new Error(`${name} must be a positive number of seconds, got "${text}".`);
  return n;
}

function taskUrl(universeId, placeId, version) {
  const root = `${BASE_URL}/cloud/v2/universes/${universeId}/places/${placeId}`;
  return version
    ? `${root}/versions/${version}/luau-execution-session-tasks`
    : `${root}/luau-execution-session-tasks`;
}

/** Validates the resource path returned by Roblox before it is spliced into a URL. */
export function safeTaskPath(taskPath) {
  if (
    typeof taskPath !== "string" ||
    !/^universes\/[0-9]+\/places\/[0-9]+\/[A-Za-z0-9_\-/]+$/.test(taskPath) ||
    taskPath.includes("..")
  ) {
    throw new Error(`Unexpected task path in the response: ${String(taskPath).slice(0, 120)}`);
  }
  return taskPath;
}

export function explainStatus(status) {
  switch (status) {
    case 400:
      return "Bad request (script too large or invalid timeout?).";
    case 401:
      return "API key not valid. It needs universe.place.luau-execution-session:write (and :read) for this experience; check expiry and IP restrictions.";
    case 403:
      return "Forbidden. The key owner lacks permission on this experience.";
    case 404:
      return "Not found. Check the universe, place and place VERSION number (the version must exist).";
    case 429:
      return "Too many requests (5 task creations/minute, at most 10 unfinished tasks per place).";
    case 503:
      return "Luau Execution is temporarily unavailable.";
    default:
      return "Unexpected response.";
  }
}

async function bodyText(res) {
  try {
    return await res.text();
  } catch {
    return "";
  }
}

/** Collects all log lines of a finished task: [{ type, message }]. */
export async function fetchLogs({ apiKey, taskPath, fetchImpl, sleepImpl, log }) {
  const lines = [];
  let pageToken = "";
  for (let page = 0; page < 20; page++) {
    const qs = new URLSearchParams({ view: "STRUCTURED", maxPageSize: "10000" });
    if (pageToken) qs.set("pageToken", pageToken);
    const res = await fetchWithRetry(
      `${BASE_URL}/cloud/v2/${taskPath}/logs?${qs}`,
      { method: "GET", headers: { "x-api-key": apiKey } },
      { fetchImpl, sleepImpl, onRetry: (r) => log(`Logs: retrying (${r.reason}).`) },
    );
    const text = await bodyText(res);
    if (!res.ok)
      throw new HttpError(
        `HTTP ${res.status} while reading logs. ${describeErrorBody(text)}`.trim(),
        { status: res.status, body: text },
      );
    const json = JSON.parse(text);
    for (const chunk of json.luauExecutionSessionTaskLogs ?? []) {
      for (const m of chunk.structuredMessages ?? [])
        lines.push({ type: m.messageType ?? "OUTPUT", message: m.message ?? "" });
      for (const m of chunk.messages ?? []) lines.push({ type: "OUTPUT", message: m });
    }
    pageToken = json.nextPageToken ?? "";
    if (!pageToken) break;
  }
  return lines;
}

/**
 * Creates the task, polls until it reaches a terminal state and returns
 * { state, ok, task, logs }. Never throws for a failed script (ok=false);
 * throws for transport/auth problems and polling timeouts.
 */
export async function runLuau(opts) {
  const {
    env = process.env,
    script,
    version = env.ROBLOX_PLACE_VERSION,
    timeoutSeconds = 120,
    pollTimeoutSeconds = 600,
    fetchImpl = globalThis.fetch,
    sleepImpl = sleep,
    log = console.log,
    pollStartMs = 2000,
    pollMaxMs = 10_000,
    notFoundRetries = 4,
    notFoundDelayMs = 5000,
  } = opts;
  const apiKey = requireEnv(env, "ROBLOX_API_KEY", "GitHub secret ROBLOX_API_KEY");
  const universeId = requireId(requireEnv(env, "ROBLOX_UNIVERSE_ID"), "ROBLOX_UNIVERSE_ID");
  const placeId = requireId(requireEnv(env, "ROBLOX_PLACE_ID"), "ROBLOX_PLACE_ID");
  const versionId = version ? requireId(version, "place version") : null;
  if (Buffer.byteLength(script, "utf8") > MAX_SCRIPT_BYTES)
    throw new Error("Script exceeds the 4 MB limit.");

  const retry = {
    fetchImpl,
    sleepImpl,
    onRetry: (r) =>
      log(`Retrying in ${Math.round(r.delay / 1000)}s (${r.reason}, attempt ${r.attempt})...`),
  };
  try {
    log(
      `Creating Luau execution task on universe ${universeId}, place ${placeId}${versionId ? `, version ${versionId}` : " (no version given: un-versioned endpoint)"}...`,
    );
    // A place version that was uploaded seconds ago may not be visible to Luau Execution yet:
    // retry a few times on 404 (only when a version was requested) before reporting an error.
    let created;
    for (let attempt = 0; ; attempt++) {
      created = await fetchWithRetry(
        taskUrl(universeId, placeId, versionId),
        {
          method: "POST",
          headers: { "x-api-key": apiKey, "Content-Type": "application/json" },
          body: JSON.stringify({ script, timeout: `${timeoutSeconds}s` }),
        },
        retry,
      );
      if (created.status !== 404 || !versionId || attempt >= notFoundRetries) break;
      log(
        `Place version ${versionId} not found yet; waiting ${notFoundDelayMs / 1000}s (attempt ${attempt + 1}/${notFoundRetries})...`,
      );
      await sleepImpl(notFoundDelayMs);
    }
    const createdText = await bodyText(created);
    if (!created.ok)
      throw new HttpError(
        `HTTP ${created.status} ${explainStatus(created.status)} ${describeErrorBody(createdText)}`.trim(),
        { status: created.status, body: createdText },
      );
    let task = JSON.parse(createdText);
    const taskPath = safeTaskPath(task.path);
    log(`Task created: ${taskPath} (state ${task.state ?? "unknown"}).`);

    const deadline = Date.now() + pollTimeoutSeconds * 1000;
    let delay = pollStartMs;
    while (!TERMINAL_STATES.has(task.state)) {
      if (Date.now() > deadline)
        throw new Error(
          `Task did not finish within ${pollTimeoutSeconds}s (last state ${task.state}).`,
        );
      await sleepImpl(delay);
      delay = Math.min(Math.round(delay * 1.5), pollMaxMs);
      const res = await fetchWithRetry(
        `${BASE_URL}/cloud/v2/${taskPath}`,
        { method: "GET", headers: { "x-api-key": apiKey } },
        retry,
      );
      const text = await bodyText(res);
      if (!res.ok)
        throw new HttpError(
          `HTTP ${res.status} while polling the task. ${explainStatus(res.status)} ${describeErrorBody(text)}`.trim(),
          { status: res.status, body: text },
        );
      task = JSON.parse(text);
      log(`  state: ${task.state}`);
    }

    // Logs are available once the task has completed; give them a moment if the first read is empty.
    let logs = await fetchLogs({ apiKey, taskPath, fetchImpl, sleepImpl, log });
    if (logs.length === 0) {
      await sleepImpl(2000);
      logs = await fetchLogs({ apiKey, taskPath, fetchImpl, sleepImpl, log });
    }

    const result = task.output?.results?.[0];
    const scriptSaidNotOk = result && typeof result === "object" && result.ok === false;
    return { state: task.state, ok: task.state === "COMPLETE" && !scriptSaidNotOk, task, logs };
  } catch (err) {
    err.message = redact(err.message, [apiKey]);
    throw err;
  }
}

function formatLogs(logs) {
  return logs
    .map((l) =>
      l.type === "OUTPUT" || l.type === "MESSAGE_TYPE_UNSPECIFIED"
        ? l.message
        : `[${l.type}] ${l.message}`,
    )
    .join("\n");
}

async function main() {
  const { positional, options } = parseArgs(process.argv.slice(2), {
    booleans: ["rewrite-repo-requires"],
  });
  const file = positional[0];
  if (!file) {
    console.error(
      "Usage: node tools/opencloud/run-luau.mjs <script.luau> [--version N] [--timeout S] [--poll-timeout S] [--rewrite-repo-requires]",
    );
    process.exit(2);
  }
  try {
    let script = await readFile(file, "utf8");
    if (options["rewrite-repo-requires"]) {
      const project = JSON.parse(await readFile(options.project ?? "default.project.json", "utf8"));
      script = rewriteRepoRequires(script, project);
    }
    const result = await runLuau({
      script,
      version: options.version ?? process.env.ROBLOX_PLACE_VERSION,
      timeoutSeconds: options.timeout ? parseDurationSeconds(options.timeout, "--timeout") : 120,
      pollTimeoutSeconds: options["poll-timeout"]
        ? parseDurationSeconds(options["poll-timeout"], "--poll-timeout")
        : 600,
    });
    const text = formatLogs(result.logs);
    console.log(`\n----- Luau output (${file}) -----\n${text || "(no output)"}\n----- end -----`);
    if (result.task.output?.results?.length)
      console.log(`Return values: ${JSON.stringify(result.task.output.results)}`);
    if (result.task.error)
      console.log(`Task error: ${result.task.error.code}: ${result.task.error.message}`);

    const title = options.title ?? file;
    const shown = text.length > 20_000 ? `${text.slice(0, 20_000)}\n... (truncated)` : text;
    await appendSummary(
      process.env,
      `### ${result.ok ? "PASS" : "FAIL"}: ${title}\n\nState: \`${result.state}\`${result.task.error ? ` - ${result.task.error.code}: ${result.task.error.message}` : ""}\n\n\`\`\`text\n${shown || "(no output)"}\n\`\`\``,
    );
    if (!result.ok) {
      console.error(
        `::error title=Luau run failed::${title}: state ${result.state}${result.task.error ? ` (${result.task.error.code})` : ""}`,
      );
      process.exit(1);
    }
    console.log(`OK: ${title}`);
  } catch (err) {
    console.error(
      `::error title=Luau execution error::${String(err.message).replace(/\r?\n/g, " ")}`,
    );
    console.error(`ERROR: ${err.message}`);
    process.exit(1);
  }
}

if (await isMain(import.meta.url)) await main();
