#!/usr/bin/env node
// roblox-dev-mcp — MCP (Model Context Protocol) server used while developing the
// Atelier catalog experience. Tools:
//   roblox_api_lookup      member/class/enum details from the OFFICIAL API reference
//   roblox_api_search      search class/enum/member names
//   check_deprecated_apis  scan src/ for deprecated or non-existent engine APIs
//   run_unit_tests         run the Luau unit tests (tests/run.luau)
//   rojo_build             build the .rbxm model / .rbxl place with Rojo
//   luau_analyze           type-check with luau-lsp (if installed)
//   publish_checklist      manual Studio / Creator Dashboard steps + config review
import { execFile } from "node:child_process";
import { existsSync, readFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";

import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";
import { z } from "zod";

import { ApiIndex, docsRoot } from "./docs.js";
import { scanDeprecated } from "./scan.js";

const run = promisify(execFile);
const PROJECT_ROOT = resolve(
  process.env.PROJECT_ROOT || join(dirname(fileURLToPath(import.meta.url)), "..", "..", ".."),
);
const api = new ApiIndex(docsRoot(PROJECT_ROOT));

const text = (value) => ({
  content: [
    { type: "text", text: typeof value === "string" ? value : JSON.stringify(value, null, 2) },
  ],
});

async function exec(bin, args, timeoutMs = 120000) {
  try {
    const { stdout, stderr } = await run(bin, args, {
      cwd: PROJECT_ROOT,
      timeout: timeoutMs,
      maxBuffer: 8 * 1024 * 1024,
    });
    return { ok: true, output: `${stdout}${stderr}`.trim() };
  } catch (err) {
    return {
      ok: false,
      output:
        `${err.stdout || ""}${err.stderr || ""}${err.code === "ENOENT" ? `\n${bin} not found (set the env var or add it to PATH)` : ""}`.trim() ||
        String(err),
    };
  }
}

const server = new McpServer({ name: "roblox-dev-mcp", version: "1.0.0" });

server.tool(
  "roblox_api_lookup",
  "Look up a Roblox engine class, datatype, enum or a specific member in the official API reference (Roblox/creator-docs). Reports signature, tags (Yields/Deprecated), security and the non-deprecated replacement. Use before writing any engine call.",
  {
    name: z
      .string()
      .describe(
        "Class, datatype or enum name, e.g. AvatarEditorService, CatalogSearchParams, CatalogSortType",
      ),
    member: z.string().optional().describe("Optional member, e.g. SearchCatalogAsync"),
  },
  async ({ name, member }) => {
    api.requireAvailable();
    const found = api.find(name);
    if (!found) {
      const suggestions = api.search(name, 10);
      return text({ found: false, suggestions });
    }
    const { kind, doc } = found;
    if (member) {
      const info =
        kind === "classes"
          ? api.memberInfo(name, member)
          : (() => {
              const list = [
                ...(doc.properties || []),
                ...(doc.methods || []),
                ...(doc.items || []),
              ];
              const m = list.find((x) => x.name.split(/[.:]/).pop() === member);
              return m
                ? {
                    name: m.name,
                    tags: m.tags || [],
                    deprecated: (m.tags || []).includes("Deprecated"),
                    summary: (m.summary || "").trim(),
                    type: m.type,
                    value: m.value,
                  }
                : null;
            })();
      if (!info)
        return text({
          found: false,
          message: `${name}.${member} does not exist in the API reference`,
        });
      const replacement =
        kind === "classes" && info.deprecated ? api.replacementFor(name, member) : null;
      return text({ ...info, replacement });
    }
    const summarize = (list) =>
      (list || []).map(
        (m) =>
          `${m.name}${(m.tags || []).includes("Deprecated") ? "  [DEPRECATED]" : ""}${(m.tags || []).includes("Yields") ? "  [Yields]" : ""}`,
      );
    return text({
      kind,
      name: doc.name,
      inherits: doc.inherits || [],
      summary: (doc.summary || "").trim(),
      properties: summarize(doc.properties),
      methods: summarize(doc.methods),
      events: summarize(doc.events),
      items:
        kind === "enums"
          ? (doc.items || []).map(
              (i) =>
                `${i.name} = ${i.value}${(i.tags || []).includes("Deprecated") ? "  [DEPRECATED]" : ""}`,
            )
          : undefined,
    });
  },
);

server.tool(
  "roblox_api_search",
  "Search class/enum/datatype and member names in the official Roblox API reference.",
  { query: z.string(), limit: z.number().int().min(1).max(100).optional() },
  async ({ query, limit }) => text(api.search(query, limit || 25)),
);

server.tool(
  "check_deprecated_apis",
  "Scan the project's Luau sources for deprecated or non-existent Roblox APIs and enum items, using the official API reference.",
  { srcDir: z.string().optional().describe("Relative source directory (default: src)") },
  async ({ srcDir }) => {
    if (srcDir && (srcDir.includes("..") || srcDir.startsWith("/"))) {
      return text({ ok: false, message: "srcDir must be a relative path inside the project" });
    }
    const findings = scanDeprecated(api, PROJECT_ROOT, srcDir || "src");
    return text({ count: findings.length, findings });
  },
);

server.tool(
  "run_unit_tests",
  "Run the Luau unit tests of the pure modules (tests/run.luau) with the Luau CLI (env LUAU_BIN or `luau` on PATH).",
  {},
  async () => {
    const res = await exec(process.env.LUAU_BIN || "luau", ["tests/run.luau"]);
    return text(res);
  },
);

server.tool(
  "rojo_build",
  "Build the project with Rojo. target=model builds build/AtelierCatalog.rbxm (insert into any place); target=place builds build/AtelierCatalog.rbxl (Baseplate + scripts).",
  { target: z.enum(["model", "place"]).optional() },
  async ({ target }) => {
    const t = target || "model";
    const project = t === "place" ? "place.project.json" : "default.project.json";
    const out = t === "place" ? "build/AtelierCatalog.rbxl" : "build/AtelierCatalog.rbxm";
    const res = await exec(process.env.ROJO_BIN || "rojo", ["build", project, "-o", out]);
    return text({ ...res, artifact: out });
  },
);

server.tool(
  "luau_analyze",
  "Type-check all sources with luau-lsp (env LUAU_LSP_BIN or `luau-lsp` on PATH) using Roblox definitions and a Rojo sourcemap.",
  {},
  async () => {
    const rojo = process.env.ROJO_BIN || "rojo";
    const sm = await exec(rojo, [
      "sourcemap",
      "default.project.json",
      "-o",
      "build/sourcemap.json",
    ]);
    if (!sm.ok) return text({ step: "sourcemap", ...sm });
    const defs = process.env.ROBLOX_DEFINITIONS || "tools/roblox-dev-mcp/.cache/globalTypes.d.luau";
    if (!existsSync(join(PROJECT_ROOT, defs)) && !existsSync(defs)) {
      return text({
        ok: false,
        output: `Roblox type definitions not found at ${defs}. See tools/roblox-dev-mcp/README.md`,
      });
    }
    const res = await exec(
      process.env.LUAU_LSP_BIN || "luau-lsp",
      [
        "analyze",
        `--definitions=${defs}`,
        "--sourcemap=build/sourcemap.json",
        "--no-strict-dm-types",
        "src",
      ],
      300000,
    );
    return text(res);
  },
);

server.tool(
  "publish_checklist",
  "Return the manual configuration steps (Studio + Creator Dashboard) and review the catalog settings in src/shared/Config.luau.",
  {},
  async () => {
    const cfgPath = join(PROJECT_ROOT, "src", "shared", "Config.luau");
    const cfg = existsSync(cfgPath) ? readFileSync(cfgPath, "utf8") : "";
    const pick = (re) => (cfg.match(re) || [])[1];
    const creatorName = pick(/Config\.DEFAULT_CREATOR_NAME\s*=\s*"([^"]*)"/);
    const fetchCreator = pick(/Config\.FETCH_CREATOR_NAME\s*=\s*(true|false)/);
    const notes = [];
    if (fetchCreator === "true")
      notes.push("FETCH_CREATOR_NAME=true: only the experience owner's items are listed.");
    else if (creatorName === "")
      notes.push(
        "DEFAULT_CREATOR_NAME is empty: the whole Marketplace (all creators) is listed. Requires 'Allow Third Party Sales'.",
      );
    else notes.push(`Catalog limited to creator "${creatorName}".`);
    const checklistPath = join(PROJECT_ROOT, "docs", "PUBLISH_CHECKLIST.md");
    return text({
      configReview: { DEFAULT_CREATOR_NAME: creatorName, FETCH_CREATOR_NAME: fetchCreator, notes },
      checklist: existsSync(checklistPath)
        ? readFileSync(checklistPath, "utf8")
        : "docs/PUBLISH_CHECKLIST.md not found",
    });
  },
);

const transport = new StdioServerTransport();
await server.connect(transport);
