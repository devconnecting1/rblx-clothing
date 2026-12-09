// Scans Luau sources for uses of deprecated or non-existent Roblox APIs,
// using the official API reference as the source of truth.
import { readdirSync, readFileSync, statSync } from "node:fs";
import { join, relative } from "node:path";

function* luauFiles(dir) {
  for (const entry of readdirSync(dir)) {
    const p = join(dir, entry);
    const st = statSync(p);
    if (st.isDirectory()) yield* luauFiles(p);
    else if (/\.(luau|lua)$/.test(entry)) yield p;
  }
}

// Well-known variable naming used in this project -> class, for precise checks
// on non-service objects.
const VARIABLE_HINTS = {
  humanoid: "Humanoid",
  player: "Player",
  character: "Model",
  desc: "HumanoidDescription",
  description: "HumanoidDescription",
  original: "HumanoidDescription",
  pages: "CatalogPages",
};

export function scanDeprecated(api, projectRoot, srcDir = "src") {
  api.requireAvailable();
  const index = api.memberIndex();
  const findings = [];
  const base = join(projectRoot, srcDir);

  for (const file of luauFiles(base)) {
    const text = readFileSync(file, "utf8");
    const lines = text.split("\n");
    const vars = { ...VARIABLE_HINTS };
    for (const m of text.matchAll(/local\s+(\w+)\s*=\s*game:GetService\("(\w+)"\)/g))
      vars[m[1]] = m[2];
    vars.game = "DataModel";
    vars.workspace = "Workspace";

    lines.forEach((line, i) => {
      const code = line.replace(/--.*$/, "");
      const where = `${relative(projectRoot, file)}:${i + 1}`;

      // Calls: obj:Method(
      for (const m of code.matchAll(/(\w+):(\w+)\s*\(/g)) {
        const [, obj, method] = m;
        const cls = vars[obj];
        if (cls && api.find(cls)?.kind === "classes") {
          const info = api.memberInfo(cls, method);
          const isService = !(obj in VARIABLE_HINTS) || vars[obj] !== VARIABLE_HINTS[obj];
          if (!info) {
            // Services come from game:GetService, so an unknown method is a real
            // error. Hint-based variables may hold other objects: skip those.
            if (isService) {
              findings.push({
                where,
                severity: "error",
                message: `${cls}:${method} does not exist in the API reference`,
              });
            }
          } else if (info.deprecated) {
            const repl = api.replacementFor(cls, method);
            findings.push({
              where,
              severity: "warning",
              message: `${cls}:${method} is DEPRECATED${repl ? ` -> use ${cls}:${repl}` : ""}${info.deprecationMessage ? ` (${info.deprecationMessage.trim()})` : ""}`,
            });
          }
          continue;
        }
        // Unknown receiver: flag names that only exist as deprecated members.
        const entry = index.get(method);
        if (entry && entry.active.size === 0 && entry.deprecated.size > 0) {
          findings.push({
            where,
            severity: "warning",
            message: `${method} exists only as a deprecated member (${[...entry.deprecated].slice(0, 3).join(", ")})`,
          });
        }
      }

      // Enums: Enum.Name.Item
      for (const m of code.matchAll(/Enum\.(\w+)\.(\w+)/g)) {
        const [, enumName, item] = m;
        const res = api.enumItem(enumName, item);
        if (res === null)
          findings.push({ where, severity: "error", message: `Enum.${enumName} does not exist` });
        else if (!res.exists)
          findings.push({
            where,
            severity: "error",
            message: `Enum.${enumName}.${item} does not exist`,
          });
        else if (res.deprecated)
          findings.push({
            where,
            severity: "warning",
            message: `Enum.${enumName}.${item} is DEPRECATED ${res.message.trim()}`,
          });
      }
    });
  }
  return findings;
}
