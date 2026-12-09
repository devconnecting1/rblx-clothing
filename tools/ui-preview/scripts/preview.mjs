#!/usr/bin/env node
// UI preview pipeline: renders the REAL Roblox UI code (src/client) to PNGs
// without Roblox Studio.
//
//   1. Bundle: walk default.project.json (Rojo) and write .gen/sources.luau
//      (every script's source + its Instance path).
//   2. Mock:   run mock/main.luau with the Luau CLI (LUAU_BIN or `luau`). It
//      boots a fake DataModel, runs src/client/init.client.luau, clicks real
//      buttons and prints each GUI tree as JSON. Any runtime error in the UI
//      code fails this script (exit 1) -> CI signal.
//   3. Render: render/index.html lays the trees out (UDim2, AnchorPoint, list/
//      grid layouts, padding, UIScale, AutomaticSize...) with real font metrics
//      and draws the avatar ViewportFrame with three.js.
//   4. Shoot:  Playwright screenshots every scene into out/, plus
//      out/index.html (contact sheet) and out/summary.md (job summary).
//
// Usage: npm run preview [-- --scale 1] [-- --only phone-portrait] [-- --mock-only]
// Env:   LUAU_BIN=/path/to/luau  REAL_THUMBNAILS=1 (fetch thumbnails.roblox.com; off by default)

/* global window -- used inside page.evaluate() callbacks, which run in the browser */
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import http from "node:http";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { markdown } from "./summary.mjs";

const HERE = path.dirname(fileURLToPath(import.meta.url));
const TOOL = path.resolve(HERE, "..");
const REPO = path.resolve(TOOL, "../..");
const GEN = path.join(TOOL, ".gen");
const OUT = path.join(TOOL, "out");

const args = process.argv.slice(2);
const argValue = (name, fallback) => {
  const i = args.indexOf(name);
  return i >= 0 && args[i + 1] ? args[i + 1] : fallback;
};
const SCALE = Number(argValue("--scale", process.env.PREVIEW_SCALE || "2"));
const ONLY = argValue("--only", process.env.PREVIEW_ONLY || "");
const MOCK_ONLY = args.includes("--mock-only");

// Screen sizes in Roblox UI points. `insets` approximates CoreUISafeInsets:
// the Roblox top bar (58) plus device safe areas (notch / home indicator).
const VIEWPORTS = [
  {
    name: "desktop",
    label: "Desktop 1920×1080",
    w: 1920,
    h: 1080,
    insets: { top: 58, bottom: 0, left: 0, right: 0 },
  },
  {
    name: "laptop",
    label: "Laptop 1366×768",
    w: 1366,
    h: 768,
    insets: { top: 58, bottom: 0, left: 0, right: 0 },
  },
  {
    name: "tablet-portrait",
    label: "Tablet retrato 1024×1366",
    w: 1024,
    h: 1366,
    insets: { top: 58 + 24, bottom: 20, left: 0, right: 0 },
  },
  {
    name: "phone-landscape",
    label: "Celular paisagem 844×390",
    w: 844,
    h: 390,
    insets: { top: 58, bottom: 21, left: 47, right: 47 },
  },
  {
    name: "phone-portrait",
    label: "Celular retrato 390×844",
    w: 390,
    h: 844,
    insets: { top: 58 + 47, bottom: 34, left: 0, right: 0 },
  },
].filter((v) => !ONLY || ONLY.split(",").includes(v.name));

const fail = (msg) => {
  console.error(`\n✖ ${msg}`);
  process.exit(1);
};

// ---------------------------------------------------------------------------
// 1. Bundle sources following the Rojo project file
// ---------------------------------------------------------------------------
function scriptClass(file) {
  if (/\.server\.luau?$/.test(file)) return "Script";
  if (/\.client\.luau?$/.test(file)) return "LocalScript";
  if (/\.luau?$/.test(file)) return "ModuleScript";
  return null;
}
const scriptName = (file) => file.replace(/(\.server|\.client)?\.luau?$/, "");

function walkPath(fsPath, instPath, nodes) {
  const abs = path.join(REPO, fsPath);
  const stat = fs.statSync(abs);
  if (stat.isFile()) {
    const cls = scriptClass(fsPath);
    if (cls)
      nodes.push({
        path: instPath,
        class: cls,
        file: fsPath,
        source: fs.readFileSync(abs, "utf8"),
      });
    return;
  }
  const entries = fs.readdirSync(abs).sort();
  const init = entries.find((e) => /^init(\.server|\.client)?\.luau?$/.test(e));
  if (init) {
    const f = path.posix.join(fsPath, init);
    nodes.push({
      path: instPath,
      class: scriptClass(f),
      file: f,
      source: fs.readFileSync(path.join(REPO, f), "utf8"),
    });
  } else {
    nodes.push({ path: instPath, class: "Folder" });
  }
  for (const e of entries) {
    if (e === init) continue;
    const child = path.posix.join(fsPath, e);
    if (fs.statSync(path.join(REPO, child)).isDirectory()) walkPath(child, [...instPath, e], nodes);
    else if (scriptClass(e)) walkPath(child, [...instPath, scriptName(e)], nodes);
  }
}

function walkTree(tree, instPath, nodes) {
  if (tree.$path) walkPath(tree.$path, instPath, nodes);
  for (const [key, child] of Object.entries(tree)) {
    if (!key.startsWith("$")) walkTree(child, [...instPath, key], nodes);
  }
}

function luaString(s) {
  let eq = "";
  while (s.includes(`]${eq}]`)) eq += "=";
  return `[${eq}[\n${s}]${eq}]`; // the newline after [[ is skipped by Lua
}

function bundle() {
  const project = JSON.parse(fs.readFileSync(path.join(REPO, "default.project.json"), "utf8"));
  const nodes = [];
  for (const [key, child] of Object.entries(project.tree)) {
    if (!key.startsWith("$")) walkTree(child, [key], nodes);
  }
  // The server never runs in the preview (the mock server answers remotes).
  const used = nodes.filter((n) => n.path[0] !== "ServerScriptService");
  const lua = [
    "-- GENERATED by tools/ui-preview/scripts/preview.mjs. Do not edit.",
    "return {",
    "  viewports = {",
    ...VIEWPORTS.map(
      (v) =>
        `    { name = ${JSON.stringify(v.name)}, w = ${v.w}, h = ${v.h}, ` +
        `insets = { top = ${v.insets.top}, bottom = ${v.insets.bottom}, left = ${v.insets.left}, right = ${v.insets.right} } },`,
    ),
    "  },",
    "  nodes = {",
    ...used.map(
      (n) =>
        `    { path = { ${n.path.map((p) => JSON.stringify(p)).join(", ")} }, class = ${JSON.stringify(n.class)}` +
        (n.source != null
          ? `, file = ${JSON.stringify(n.file)}, source = ${luaString(n.source)}`
          : "") +
        " },",
    ),
    "  },",
    "}",
    "",
  ].join("\n");
  fs.mkdirSync(GEN, { recursive: true });
  fs.writeFileSync(path.join(GEN, "sources.luau"), lua);
  return used.length;
}

// ---------------------------------------------------------------------------
// 2. Run the Luau mock
// ---------------------------------------------------------------------------
function runMock() {
  const luau = process.env.LUAU_BIN || "luau";
  const res = spawnSync(luau, [path.join(TOOL, "mock", "main.luau")], {
    cwd: REPO,
    encoding: "utf8",
    maxBuffer: 512 * 1024 * 1024,
  });
  if (res.error) fail(`could not run Luau CLI "${luau}" (${res.error.message}). Set LUAU_BIN.`);
  const marker = "@@PREVIEW_JSON@@";
  const line = (res.stdout || "").split("\n").find((l) => l.startsWith(marker));
  if (res.status !== 0 || !line) {
    console.error(res.stdout?.slice(-4000));
    console.error(res.stderr?.slice(-4000));
    fail("the Luau mock crashed before producing output (see above)");
  }
  return JSON.parse(line.slice(marker.length));
}

// ---------------------------------------------------------------------------
// Optional: real thumbnails (off by default: CI must not depend on Roblox web)
// ---------------------------------------------------------------------------
async function fetchThumbnails(scenes) {
  if (process.env.REAL_THUMBNAILS !== "1") return {};
  const ids = { Asset: new Set(), Bundle: new Set() };
  const visit = (n) => {
    const m = /^rbxthumb:\/\/type=(Asset|BundleThumbnail)&id=(\d+)/.exec(n.p?.Image || "");
    if (m) ids[m[1] === "Asset" ? "Asset" : "Bundle"].add(m[2]);
    (n.k || []).forEach(visit);
  };
  scenes.forEach((s) => s.guis.forEach(visit));
  const map = {};
  const get = async (url, kind) => {
    try {
      const r = await fetch(url);
      const j = await r.json();
      for (const d of j.data || []) if (d.imageUrl) map[`${kind}:${d.targetId}`] = d.imageUrl;
    } catch (e) {
      console.warn(`thumbnail fetch failed (${e.message}); using placeholders`);
    }
  };
  if (ids.Asset.size)
    await get(
      `https://thumbnails.roblox.com/v1/assets?assetIds=${[...ids.Asset].join(",")}&size=150x150&format=Png`,
      "Asset",
    );
  if (ids.Bundle.size)
    await get(
      `https://thumbnails.roblox.com/v1/bundles/thumbnails?bundleIds=${[...ids.Bundle].join(",")}&size=150x150&format=Png`,
      "Bundle",
    );
  return map;
}

// ---------------------------------------------------------------------------
// 3/4. Render + screenshot
// ---------------------------------------------------------------------------
const MIME = {
  ".html": "text/html",
  ".js": "text/javascript",
  ".mjs": "text/javascript",
  ".json": "application/json",
  ".css": "text/css",
  ".woff2": "font/woff2",
  ".png": "image/png",
};

function serve(root) {
  const server = http.createServer((req, res) => {
    const url = decodeURIComponent(new URL(req.url, "http://x").pathname);
    const file = path.join(root, url);
    if (!file.startsWith(root) || !fs.existsSync(file) || fs.statSync(file).isDirectory()) {
      res.writeHead(404).end();
      return;
    }
    res.writeHead(200, { "content-type": MIME[path.extname(file)] || "application/octet-stream" });
    fs.createReadStream(file).pipe(res);
  });
  return new Promise((resolve) => server.listen(0, "127.0.0.1", () => resolve(server)));
}

async function shoot(data, thumbs) {
  const { chromium } = await import("playwright");
  const server = await serve(TOOL);
  const base = `http://127.0.0.1:${server.address().port}`;
  const browser = await chromium.launch();
  const shots = [];
  fs.mkdirSync(path.join(OUT, "web"), { recursive: true });
  try {
    for (const vp of VIEWPORTS) {
      const page = await browser.newPage({
        viewport: { width: vp.w, height: vp.h },
        deviceScaleFactor: SCALE,
      });
      const pageErrors = [];
      page.on("pageerror", (e) => pageErrors.push(e.message));
      page.on("console", (m) => m.type() === "error" && pageErrors.push(m.text()));
      await page.goto(`${base}/render/index.html`);
      await page.waitForFunction(() => window.previewReady === true);
      for (const scene of data.scenes.filter((s) => s.viewport === vp.name)) {
        await page.evaluate(({ scene, vp, thumbs }) => window.renderScene(scene, vp, thumbs), {
          scene,
          vp,
          thumbs,
        });
        await page.waitForFunction(() => window.sceneDone === true);
        const file = `${scene.id}.png`;
        const web = `web/${scene.id}.jpg`; // smaller copy for PR comments / job summary
        await page.screenshot({ path: path.join(OUT, file) });
        await page.screenshot({ path: path.join(OUT, web), type: "jpeg", quality: 80 });
        const warnings = await page.evaluate(() => window.sceneWarnings);
        const meta = { ...scene };
        delete meta.guis;
        shots.push({ ...meta, file, web, vpLabel: vp.label, warnings });
        console.log(
          `  ✓ ${file}${warnings.length ? ` (${warnings.length} layout warning(s))` : ""}`,
        );
        for (const w of warnings) console.log(`      ⚠ ${w}`);
      }
      if (pageErrors.length) fail(`renderer errors on ${vp.name}:\n${pageErrors.join("\n")}`);
      await page.close();
    }
  } finally {
    await browser.close();
    server.close();
  }
  return shots;
}

function writeReports(shots, data) {
  const report = {
    shots,
    errors: data.errors,
    logs: data.logs,
    viewports: VIEWPORTS.map((v) => v.label),
  };
  fs.writeFileSync(path.join(OUT, "shots.json"), JSON.stringify(report, null, 2));
  fs.writeFileSync(path.join(OUT, "summary.md"), markdown(report, {}));

  const esc = (s) => String(s).replace(/[&<>"]/g, (c) => `&#${c.charCodeAt(0)};`);
  const byState = {};
  for (const s of shots) (byState[s.state] ||= []).push(s);
  const html = `<!doctype html><meta charset="utf-8"><title>UI preview</title>
<style>body{font:14px system-ui,sans-serif;background:#0b0c12;color:#e5e7eb;margin:24px}
h2{margin:28px 0 8px}.row{display:flex;gap:16px;flex-wrap:wrap;align-items:flex-start}
figure{margin:0;background:#151722;padding:8px;border-radius:8px;max-width:min(90vw,760px)}figcaption{margin-top:6px;color:#9aa3b2}
figcaption ul{margin:4px 0 0;padding-left:18px;color:#fbbf24;font-size:12px}
img{display:block;max-height:420px;max-width:100%;border-radius:4px}pre{white-space:pre-wrap;color:#f87171}</style>
<h1>UI preview — gerado do código real (src/client)</h1>
<p>Layout, cores e textos vêm do código Luau executado num runtime simulado. Avatar 3D, miniaturas, fonte (Inter no lugar de Builder Sans) e a barra do Roblox são aproximações.</p>
${data.errors.length ? `<h2>Erros de execução</h2><pre>${esc(data.errors.join("\n\n"))}</pre>` : ""}
${Object.values(byState)
  .map(
    (list) =>
      `<h2>${esc(list[0].title)}</h2><div class="row">${list
        .map(
          (s) =>
            `<figure><a href="${s.file}"><img src="${s.web}" loading="lazy"></a><figcaption>${esc(s.vpLabel)}${
              s.warnings.length
                ? `<ul>${s.warnings.map((w) => `<li>${esc(w)}</li>`).join("")}</ul>`
                : ""
            }</figcaption></figure>`,
        )
        .join("")}</div>`,
  )
  .join("\n")}
${data.logs.length ? `<h2>Logs</h2><pre style="color:#9aa3b2">${esc(data.logs.join("\n"))}</pre>` : ""}`;
  fs.writeFileSync(path.join(OUT, "index.html"), html);
}

// ---------------------------------------------------------------------------
async function main() {
  fs.rmSync(OUT, { recursive: true, force: true });
  fs.mkdirSync(OUT, { recursive: true });

  const count = bundle();
  console.log(`• bundled ${count} Instances from default.project.json`);
  const data = runMock();
  fs.writeFileSync(path.join(OUT, "scenes.json"), JSON.stringify(data));
  console.log(
    `• Luau mock: ${data.scenes.length} scenes, ${data.errors.length} error(s), ${data.logs.length} log line(s)`,
  );
  for (const l of data.logs) console.log(`  ${l}`);
  for (const e of data.errors) console.error(`\n✖ ${e}`);

  if (!MOCK_ONLY) {
    const thumbs = await fetchThumbnails(data.scenes);
    const shots = await shoot(data, thumbs);
    writeReports(shots, data);
    console.log(
      `• wrote ${shots.length} PNGs (+ web/*.jpg, index.html, summary.md, shots.json) to ${path.relative(REPO, OUT)}/`,
    );
  }
  if (data.errors.length) fail(`${data.errors.length} runtime error(s) in the UI code (see above)`);
}

main().catch((e) => fail(e.stack || String(e)));
