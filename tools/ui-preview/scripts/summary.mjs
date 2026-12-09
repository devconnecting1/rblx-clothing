#!/usr/bin/env node
// Builds the Markdown used for the GitHub job summary and the PR comment from
// out/shots.json. Images are embedded only when IMAGE_BASE is given (URL of a
// folder holding the out/web/*.jpg copies, e.g. on the `ui-previews` branch);
// otherwise the report points to the workflow artifact.
//
//   IMAGE_BASE=https://github.com/o/r/blob/<sha>/pr-12 ARTIFACT_URL=... node scripts/summary.mjs

import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

export const MARKER = "<!-- ui-preview-report -->";

export function markdown(report, { imageBase, artifactUrl } = {}) {
  const { shots, errors, logs } = report;
  const img = (s, w) =>
    `<a href="${imageBase}/${s.id}.jpg"><img src="${imageBase}/${s.id}.jpg?raw=true" width="${w}" alt="${s.id}"></a>`;
  const byState = {};
  for (const s of shots) (byState[s.state] ||= []).push(s);
  const warnings = [...new Set(shots.flatMap((s) => s.warnings.map((w) => `${s.viewport}: ${w}`)))];
  const out = [
    MARKER,
    "## 🖼️ UI preview — gerado do código real em `src/client`",
    "",
    errors.length
      ? `**❌ ${errors.length} erro(s) de execução no código de UI:**\n\n\`\`\`\n${errors.join("\n\n").slice(0, 6000)}\n\`\`\``
      : "✅ O código de UI rodou sem erros no runtime simulado.",
    "",
    `${shots.length} capturas · ${report.viewports.join(" · ")}` +
      (artifactUrl
        ? ` · [baixar todas em alta resolução (artifact)](${artifactUrl})`
        : " · PNGs em alta resolução no artifact `ui-preview` desta execução"),
    "",
    "> Avatar 3D, miniaturas, fonte (Inter ≈ Builder Sans) e a barra do Roblox são aproximações; layout, cores e textos vêm do código.",
    "",
  ];
  for (const list of Object.values(byState)) {
    out.push(`### ${list[0].title}`, "");
    if (imageBase) {
      out.push(list.map((s) => img(s, s.id.includes("portrait") ? 130 : 280)).join(" "), "");
      out.push(`<sub>${list.map((s) => s.vpLabel).join(" · ")}</sub>`, "");
    } else {
      out.push(list.map((s) => `\`${s.file}\``).join(" · "), "");
    }
  }
  if (warnings.length) {
    out.push(
      `<details><summary>⚠️ ${warnings.length} aviso(s) de layout (texto vazando, sobreposição, fora da tela)</summary>`,
      "",
      ...warnings.slice(0, 80).map((w) => `- ${w.replace(/\|/g, "\\|")}`),
      "",
      "</details>",
      "",
    );
  }
  if (logs.length) {
    out.push(
      "<details><summary>Logs do runtime simulado</summary>",
      "",
      "```",
      ...logs.slice(0, 80),
      "```",
      "",
      "</details>",
      "",
    );
  }
  return out.join("\n");
}

// CLI
if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const outDir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../out");
  const report = JSON.parse(fs.readFileSync(path.join(outDir, "shots.json"), "utf8"));
  process.stdout.write(
    markdown(report, {
      imageBase: process.env.IMAGE_BASE || "",
      artifactUrl: process.env.ARTIFACT_URL || "",
    }),
  );
}
