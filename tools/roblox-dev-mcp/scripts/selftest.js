#!/usr/bin/env node
// Starts the MCP server over stdio with the official SDK client and calls each
// tool once. Exit code != 0 if a call fails or the scan finds problems.
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StdioClientTransport } from "@modelcontextprotocol/sdk/client/stdio.js";

const here = dirname(fileURLToPath(import.meta.url));
const transport = new StdioClientTransport({
  command: process.execPath,
  args: [join(here, "..", "src", "server.js")],
  env: { ...process.env },
});
const client = new Client({ name: "selftest", version: "1.0.0" });
await client.connect(transport);

const tools = await client.listTools();
console.log("tools:", tools.tools.map((t) => t.name).join(", "));

let failures = 0;
async function call(name, args = {}) {
  const res = await client.callTool({ name, arguments: args });
  const body = res.content?.[0]?.text ?? "";
  console.log(`\n=== ${name} ${JSON.stringify(args)}\n${body.slice(0, 1500)}`);
  if (res.isError) failures++;
  return body;
}

await call("roblox_api_lookup", { name: "AvatarEditorService", member: "SearchCatalog" });
await call("roblox_api_lookup", { name: "MarketplaceService", member: "PromptBulkPurchase" });
await call("roblox_api_lookup", { name: "CatalogSortType" });
await call("roblox_api_search", { query: "HumanoidDescription", limit: 5 });
const scan = JSON.parse(await call("check_deprecated_apis"));
if (scan.count > 0) failures++;
const tests = JSON.parse(await call("run_unit_tests"));
if (!tests.ok) failures++;
const build = JSON.parse(await call("rojo_build", { target: "model" }));
if (!build.ok) failures++;
await call("publish_checklist");

await client.close();
console.log(`\nselftest finished with ${failures} failure(s)`);
process.exit(failures ? 1 : 0);
