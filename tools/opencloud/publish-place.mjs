#!/usr/bin/env node
// Uploads a place file (.rbxl / .rbxlx) to Roblox through Open Cloud.
//
// Usage:
//   ROBLOX_API_KEY=... ROBLOX_UNIVERSE_ID=... ROBLOX_PLACE_ID=... \
//     node tools/opencloud/publish-place.mjs build/AtelierCatalog.rbxl [--type Saved|Published] [--api versions|assets]
//
// Environment (the API key is only ever sent in the x-api-key header and is never printed):
//   ROBLOX_API_KEY        Open Cloud API key (secret)
//   ROBLOX_UNIVERSE_ID    Experience (universe) ID
//   ROBLOX_PLACE_ID       Place ID to update
//   ROBLOX_PLACE_FILE     Optional, used when no file argument is given
//   ROBLOX_VERSION_TYPE   Optional, "Saved" (default) or "Published"
//   ROBLOX_PUBLISH_API    Optional, "versions" (default) or "assets"
//
// Two documented endpoints are supported (see docs/CLOUD.md for sources):
//   versions (default)  POST /universes/v1/{universeId}/places/{placeId}/versions?versionType=Saved|Published
//                       Body = raw file. Synchronous: answers { "versionNumber": N }. Scope: universe-places:write.
//   assets              PATCH /assets/v1/assets/{placeId}  (multipart: request + fileContent) and then
//                       polls GET /assets/v1/operations/{operationId}. Scopes: universe-places:write (save)
//                       or universe:publish (publish).
//
// On success prints "versionNumber=<N>" and, in GitHub Actions, sets the step output `version_number`.

import { readFile, stat } from "node:fs/promises";
import path from "node:path";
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
  setOutput,
  sleep,
} from "./lib.mjs";

/** Documented limit of the "Publish a Place" endpoint: 10 MiB (x-roblox-size-limit: 10485760). */
export const VERSIONS_API_MAX_BYTES = 10 * 1024 * 1024;

const VERSION_TYPES = ["Saved", "Published"];

export function contentTypeFor(file) {
  const ext = path.extname(file).toLowerCase();
  if (ext === ".rbxl") return "application/octet-stream"; // binary place
  if (ext === ".rbxlx") return "application/xml"; // XML place
  throw new Error(
    `Unsupported file extension "${ext}". Use a .rbxl (binary) or .rbxlx (XML) place file.`,
  );
}

/** Friendly explanation for each status code listed in the official reference. */
export function explainStatus(status, versionType) {
  switch (status) {
    case 400:
      return "Invalid request or invalid file content (is it a valid .rbxl/.rbxlx place file?).";
    case 401:
      return (
        "API key not valid for this operation. Check that the key is correct and enabled, has the " +
        (versionType === "Published"
          ? "universe-places:write (and universe:publish)"
          : "universe-places:write") +
        " permission for THIS experience, has not expired (keys auto-expire after 60 days of no use) and that its " +
        "IP restriction (if any) allows GitHub Actions."
      );
    case 403:
      return "Publish not allowed on this place (the key owner needs edit permission on the experience; group-owned keys cannot be granted publish).";
    case 404:
      return "Place or universe does not exist. Re-check ROBLOX_UNIVERSE_ID and ROBLOX_PLACE_ID.";
    case 409:
      return "The place does not belong to that universe. Re-check that the Place ID is a place of the Universe ID.";
    case 429:
      return "Rate limited (30 requests/minute per key owner). Try again in a minute.";
    case 500:
      return "Roblox internal error. Try again later.";
    default:
      return "Unexpected response.";
  }
}

async function readBody(res) {
  try {
    return await res.text();
  } catch {
    return "";
  }
}

/** versions endpoint: one synchronous POST with the raw file as the body. */
export async function publishViaVersions({
  apiKey,
  universeId,
  placeId,
  bytes,
  contentType,
  versionType,
  fetchImpl,
  sleepImpl,
  log,
}) {
  const url = `${BASE_URL}/universes/v1/${universeId}/places/${placeId}/versions?versionType=${encodeURIComponent(versionType)}`;
  const res = await fetchWithRetry(
    url,
    { method: "POST", headers: { "x-api-key": apiKey, "Content-Type": contentType }, body: bytes },
    {
      fetchImpl,
      sleepImpl,
      onRetry: (r) =>
        log(`Retrying in ${Math.round(r.delay / 1000)}s (${r.reason}, attempt ${r.attempt})...`),
    },
  );
  const text = await readBody(res);
  if (!res.ok) {
    throw new HttpError(
      `HTTP ${res.status} ${explainStatus(res.status, versionType)} ${describeErrorBody(text)}`.trim(),
      {
        status: res.status,
        body: text,
      },
    );
  }
  let json;
  try {
    json = JSON.parse(text);
  } catch {
    throw new Error(`Unexpected (non-JSON) success response: ${text.slice(0, 200)}`);
  }
  if (!Number.isInteger(json.versionNumber)) {
    throw new Error(`Response did not contain a versionNumber: ${text.slice(0, 200)}`);
  }
  return { versionNumber: json.versionNumber, published: versionType === "Published" };
}

/** assets endpoint: multipart PATCH, then poll the returned operation until done. */
export async function publishViaAssets({
  apiKey,
  placeId,
  bytes,
  contentType,
  versionType,
  fetchImpl,
  sleepImpl = sleep,
  log,
  pollIntervalMs = 2000,
  pollTimeoutMs = 5 * 60_000,
}) {
  const published = versionType === "Published";
  const form = new FormData();
  form.append(
    "request",
    JSON.stringify({ assetId: Number(placeId), assetType: "Place", published }),
  );
  form.append(
    "fileContent",
    new Blob([bytes], { type: contentType }),
    `place${contentType === "application/xml" ? ".rbxlx" : ".rbxl"}`,
  );

  const retryOpts = {
    fetchImpl,
    sleepImpl,
    onRetry: (r) =>
      log(`Retrying in ${Math.round(r.delay / 1000)}s (${r.reason}, attempt ${r.attempt})...`),
  };
  const res = await fetchWithRetry(
    `${BASE_URL}/assets/v1/assets/${placeId}`,
    { method: "PATCH", headers: { "x-api-key": apiKey }, body: form },
    retryOpts,
  );
  const text = await readBody(res);
  if (!res.ok) {
    throw new HttpError(
      `HTTP ${res.status} ${explainStatus(res.status, versionType)} ${describeErrorBody(text)}`.trim(),
      { status: res.status, body: text },
    );
  }
  let op = JSON.parse(text);
  const operationId = op.operationId ?? String(op.path ?? "").replace(/^operations\//, "");
  if (!operationId) throw new Error(`No operation ID in response: ${text.slice(0, 200)}`);

  const deadline = Date.now() + pollTimeoutMs;
  let delay = pollIntervalMs;
  while (!op.done) {
    if (Date.now() > deadline) throw new Error(`Timed out waiting for operation ${operationId}.`);
    await sleepImpl(delay);
    delay = Math.min(delay * 1.5, 10_000);
    const poll = await fetchWithRetry(
      `${BASE_URL}/assets/v1/operations/${encodeURIComponent(operationId)}`,
      { method: "GET", headers: { "x-api-key": apiKey } },
      retryOpts,
    );
    const pollText = await readBody(poll);
    if (!poll.ok) {
      throw new HttpError(
        `HTTP ${poll.status} while polling operation ${operationId}. ${describeErrorBody(pollText)}`.trim(),
        { status: poll.status, body: pollText },
      );
    }
    op = JSON.parse(pollText);
  }
  if (op.error) {
    throw new Error(
      `Roblox rejected the upload: ${op.error.code ?? ""} ${op.error.message ?? JSON.stringify(op.error)}`.trim(),
    );
  }
  const revision = Number(op.response?.revisionId);
  if (!Number.isInteger(revision))
    throw new Error(`Operation finished without a revisionId: ${JSON.stringify(op).slice(0, 200)}`);
  return { versionNumber: revision, published: op.response?.isPublished === true };
}

/** Programmatic entry point (also used by selftest.mjs with a stubbed fetch). */
export async function publishPlace(opts) {
  const {
    env = process.env,
    file,
    versionType = "Saved",
    api = "versions",
    fetchImpl = globalThis.fetch,
    sleepImpl = sleep,
    log = console.log,
  } = opts;
  const apiKey = requireEnv(env, "ROBLOX_API_KEY", "GitHub secret ROBLOX_API_KEY");
  const universeId = requireId(
    requireEnv(env, "ROBLOX_UNIVERSE_ID", "GitHub variable ROBLOX_UNIVERSE_ID"),
    "ROBLOX_UNIVERSE_ID",
  );
  const placeId = requireId(
    requireEnv(env, "ROBLOX_PLACE_ID", "GitHub variable ROBLOX_PLACE_ID"),
    "ROBLOX_PLACE_ID",
  );
  if (!VERSION_TYPES.includes(versionType))
    throw new Error(
      `Version type must be one of ${VERSION_TYPES.join(", ")}, got "${versionType}".`,
    );
  if (!["versions", "assets"].includes(api))
    throw new Error(`API must be "versions" or "assets", got "${api}".`);
  if (!file)
    throw new Error("No place file given. Pass it as the first argument or set ROBLOX_PLACE_FILE.");

  const contentType = contentTypeFor(file);
  const info = await stat(file).catch(() => null);
  if (!info?.isFile()) throw new Error(`Place file not found: ${file}`);
  if (info.size === 0) throw new Error(`Place file is empty: ${file}`);
  if (api === "versions" && info.size > VERSIONS_API_MAX_BYTES) {
    throw new Error(
      `Place file is ${info.size} bytes; the "versions" endpoint accepts at most ${VERSIONS_API_MAX_BYTES} bytes (10 MiB). Try --api assets.`,
    );
  }
  const bytes = await readFile(file);

  log(
    `Uploading ${path.basename(file)} (${info.size} bytes) to universe ${universeId}, place ${placeId} as "${versionType}" via the "${api}" API...`,
  );
  const args = {
    apiKey,
    universeId,
    placeId,
    bytes,
    contentType,
    versionType,
    fetchImpl,
    sleepImpl,
    log,
  };
  try {
    return api === "versions" ? await publishViaVersions(args) : await publishViaAssets(args);
  } catch (err) {
    // Defense in depth: the key must never reach the logs, whatever the server echoed back.
    err.message = redact(err.message, [apiKey]);
    throw err;
  }
}

async function main() {
  const { positional, options } = parseArgs(process.argv.slice(2));
  const file = positional[0] ?? process.env.ROBLOX_PLACE_FILE;
  const versionType = options.type ?? process.env.ROBLOX_VERSION_TYPE ?? "Saved";
  const api = options.api ?? process.env.ROBLOX_PUBLISH_API ?? "versions";
  try {
    const result = await publishPlace({ file, versionType, api });
    console.log(
      `Done. ${result.published ? "Published" : "Saved"} place version ${result.versionNumber}.`,
    );
    console.log(`versionNumber=${result.versionNumber}`);
    await setOutput(process.env, "version_number", String(result.versionNumber));
    await appendSummary(
      process.env,
      `### Roblox upload\n\n| | |\n|---|---|\n| Version number | **${result.versionNumber}** |\n| Type | ${result.published ? "Published (live)" : "Saved (not live)"} |\n| API | ${api} |`,
    );
  } catch (err) {
    console.error(
      `::error title=Roblox upload failed::${String(err.message).replace(/\r?\n/g, " ")}`,
    );
    console.error(`ERROR: ${err.message}`);
    process.exit(1);
  }
}

if (await isMain(import.meta.url)) await main();
