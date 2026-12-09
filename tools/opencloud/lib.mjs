// Shared helpers for the Open Cloud scripts. Dependency-free (Node >= 20, global fetch).
// Every endpoint used by these scripts is documented in docs/CLOUD.md with the
// Roblox/creator-docs file it was verified against.

export const BASE_URL = "https://apis.roblox.com";

/** Error that carries the HTTP status so callers can build friendly messages. */
export class HttpError extends Error {
  constructor(message, { status, body } = {}) {
    super(message);
    this.name = "HttpError";
    this.status = status;
    this.body = body;
  }
}

export const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

/** Removes the API key (and anything that looks like it) from text that may be printed. */
export function redact(text, secrets = []) {
  let out = String(text ?? "");
  for (const secret of secrets) {
    if (secret && secret.length >= 6) out = out.split(secret).join("***");
  }
  return out;
}

/** Reads a required environment variable, failing with a clear message that never prints values. */
export function requireEnv(env, name, hint) {
  const value = (env[name] ?? "").trim();
  if (!value) {
    throw new Error(
      `Missing ${name}${hint ? ` (${hint})` : ""}. Set it as an environment variable.`,
    );
  }
  return value;
}

/** Roblox IDs are positive integers. Rejecting anything else also keeps URLs safe. */
export function requireId(value, name) {
  if (!/^[1-9][0-9]{0,18}$/.test(String(value))) {
    throw new Error(`${name} must be a positive integer, got "${redact(value)}".`);
  }
  return String(value);
}

/** Tiny argv parser: positional args plus --flag, --key value and --key=value. */
export function parseArgs(argv, { booleans = [] } = {}) {
  const positional = [];
  const options = {};
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    if (!arg.startsWith("--")) {
      positional.push(arg);
      continue;
    }
    const eq = arg.indexOf("=");
    const key = (eq === -1 ? arg.slice(2) : arg.slice(2, eq)).trim();
    if (eq !== -1) {
      options[key] = arg.slice(eq + 1);
    } else if (booleans.includes(key)) {
      options[key] = true;
    } else {
      const next = argv[i + 1];
      if (next === undefined || next.startsWith("--"))
        throw new Error(`Option --${key} needs a value.`);
      options[key] = next;
      i++;
    }
  }
  return { positional, options };
}

/** Seconds to wait from a Retry-After header (seconds or HTTP date). Returns null when absent. */
export function retryAfterMs(headers) {
  const raw = headers?.get?.("retry-after");
  if (!raw) return null;
  const secs = Number(raw);
  if (Number.isFinite(secs)) return Math.max(0, secs) * 1000;
  const date = Date.parse(raw);
  return Number.isNaN(date) ? null : Math.max(0, date - Date.now());
}

/**
 * fetch() with bounded retries for the transient statuses Roblox documents
 * (429 "Too Many Requests" and 502/503/504). Honors Retry-After, otherwise
 * exponential backoff. Returns the final Response (it may be an error status;
 * the caller decides what to do with it).
 */
export async function fetchWithRetry(
  url,
  init,
  {
    fetchImpl = globalThis.fetch,
    retries = 3,
    baseDelayMs = 2000,
    sleepImpl = sleep,
    onRetry,
  } = {},
) {
  let attempt = 0;
  for (;;) {
    let res;
    try {
      res = await fetchImpl(url, init);
    } catch (err) {
      // Network-level failure (DNS, reset, ...). Retry a few times, then surface it.
      if (attempt >= retries)
        throw new Error(
          `Network error calling ${new URL(url).pathname}: ${err?.cause?.code ?? err?.message ?? err}`,
        );
      const delay = baseDelayMs * 2 ** attempt;
      onRetry?.({ attempt: attempt + 1, reason: "network error", delay });
      await sleepImpl(delay);
      attempt++;
      continue;
    }
    if ([429, 502, 503, 504].includes(res.status) && attempt < retries) {
      const delay = retryAfterMs(res.headers) ?? baseDelayMs * 2 ** attempt;
      onRetry?.({ attempt: attempt + 1, reason: `HTTP ${res.status}`, delay });
      await sleepImpl(Math.min(delay, 60_000));
      attempt++;
      continue;
    }
    return res;
  }
}

/** Best-effort extraction of a readable message from an Open Cloud error body. */
export function describeErrorBody(text) {
  if (!text) return "";
  try {
    const json = JSON.parse(text);
    // Gateway errors: { errors: [{ code, message }] }. v2 errors: { code, message }.
    if (Array.isArray(json.errors) && json.errors.length) {
      return json.errors.map((e) => e.message ?? JSON.stringify(e)).join("; ");
    }
    if (json.message) return json.code ? `${json.code}: ${json.message}` : String(json.message);
  } catch {
    // not JSON, fall through
  }
  return text.length > 300 ? `${text.slice(0, 300)}...` : text;
}

/** Appends Markdown to the GitHub job summary when running inside GitHub Actions. */
export async function appendSummary(env, markdown) {
  const file = env.GITHUB_STEP_SUMMARY;
  if (!file) return;
  const { appendFile } = await import("node:fs/promises");
  await appendFile(file, `${markdown}\n`);
}

/** Writes a "key=value" line to $GITHUB_OUTPUT when available. */
export async function setOutput(env, key, value) {
  const file = env.GITHUB_OUTPUT;
  if (!file) return;
  const { appendFile } = await import("node:fs/promises");
  await appendFile(file, `${key}=${value}\n`);
}

/** True when this module is the program entry point (so scripts can export functions for tests). */
export async function isMain(importMetaUrl) {
  const { pathToFileURL } = await import("node:url");
  return process.argv[1] && importMetaUrl === pathToFileURL(process.argv[1]).href;
}
