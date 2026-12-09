// Index over the official Roblox engine API reference (YAML files from the
// Roblox/creator-docs repository). Loaded lazily, cached in memory.
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import YAML from "yaml";

export function docsRoot(projectRoot) {
  const fromEnv = process.env.ROBLOX_DOCS_DIR;
  if (fromEnv) return fromEnv;
  return join(projectRoot, "tools", "roblox-dev-mcp", ".cache", "creator-docs");
}

const KINDS = ["classes", "datatypes", "enums", "globals"];

export class ApiIndex {
  constructor(root) {
    this.root = root;
    this.engineDir = join(root, "content", "en-us", "reference", "engine");
    this.cache = new Map(); // "classes/Foo" -> parsed yaml
    this.names = null; // kind -> [names]
  }

  available() {
    return existsSync(this.engineDir);
  }

  requireAvailable() {
    if (!this.available()) {
      throw new Error(
        `Roblox API docs not found at ${this.engineDir}. Run: npm --prefix tools/roblox-dev-mcp run fetch-docs`,
      );
    }
  }

  listNames() {
    this.requireAvailable();
    if (!this.names) {
      this.names = {};
      for (const kind of KINDS) {
        const dir = join(this.engineDir, kind);
        this.names[kind] = existsSync(dir)
          ? readdirSync(dir)
              .filter((f) => f.endsWith(".yaml"))
              .map((f) => f.slice(0, -5))
          : [];
      }
    }
    return this.names;
  }

  load(kind, name) {
    const key = `${kind}/${name}`;
    if (this.cache.has(key)) return this.cache.get(key);
    const file = join(this.engineDir, kind, `${name}.yaml`);
    if (!existsSync(file)) return null;
    const doc = YAML.parse(readFileSync(file, "utf8"));
    this.cache.set(key, doc);
    return doc;
  }

  find(name) {
    for (const kind of KINDS) {
      const doc = this.load(kind, name);
      if (doc) return { kind, doc };
    }
    return null;
  }

  // Walks the inheritance chain (classes only).
  *members(className) {
    let current = className;
    const seen = new Set();
    while (current && !seen.has(current)) {
      seen.add(current);
      const doc = this.load("classes", current);
      if (!doc) return;
      for (const section of ["properties", "methods", "events", "callbacks"]) {
        for (const m of doc[section] || []) yield { section, owner: current, member: m };
      }
      current = doc.inherits && doc.inherits[0];
    }
  }

  memberInfo(className, memberName) {
    for (const { section, owner, member } of this.members(className)) {
      const short = member.name.split(/[.:]/).pop();
      if (short === memberName) return formatMember(section, owner, member);
    }
    return null;
  }

  isDeprecated(className, memberName) {
    const info = this.memberInfo(className, memberName);
    return info ? info.deprecated : null;
  }

  // Suggest a non-deprecated replacement (e.g. Foo -> FooAsync) when one exists.
  replacementFor(className, memberName) {
    const candidate = `${memberName}Async`;
    const info = this.memberInfo(className, candidate);
    return info && !info.deprecated ? candidate : null;
  }

  // memberName -> { active: Set<class>, deprecated: Set<class> } over all classes.
  memberIndex() {
    if (this._memberIndex) return this._memberIndex;
    const idx = new Map();
    for (const n of this.listNames().classes) {
      const doc = this.load("classes", n);
      for (const section of ["properties", "methods", "events", "callbacks"]) {
        for (const m of doc?.[section] || []) {
          const short = m.name.split(/[.:]/).pop();
          if (!idx.has(short)) idx.set(short, { active: new Set(), deprecated: new Set() });
          const entry = idx.get(short);
          ((m.tags || []).includes("Deprecated") ? entry.deprecated : entry.active).add(n);
        }
      }
    }
    this._memberIndex = idx;
    return idx;
  }

  enumItem(enumName, itemName) {
    const doc = this.load("enums", enumName);
    if (!doc) return null;
    const item = (doc.items || []).find((i) => i.name === itemName);
    if (!item) return { exists: false };
    return {
      exists: true,
      deprecated: (item.tags || []).includes("Deprecated"),
      message: item.deprecation_message || "",
    };
  }

  search(query, limit = 25) {
    const q = query.toLowerCase();
    const out = [];
    const names = this.listNames();
    for (const kind of KINDS) {
      for (const n of names[kind]) {
        if (n.toLowerCase().includes(q)) out.push({ kind, name: n });
      }
    }
    if (out.length < limit) {
      for (const n of names.classes) {
        const doc = this.load("classes", n);
        for (const section of ["properties", "methods", "events"]) {
          for (const m of doc?.[section] || []) {
            if (m.name.toLowerCase().includes(q)) {
              out.push({
                kind: section,
                name: m.name,
                deprecated: (m.tags || []).includes("Deprecated"),
              });
              if (out.length >= limit * 3) break;
            }
          }
        }
        if (out.length >= limit * 3) break;
      }
    }
    return out.slice(0, limit);
  }
}

function typeName(t) {
  if (!t) return "any";
  if (typeof t === "string") return t;
  return t.name || "any";
}

function formatMember(section, owner, m) {
  const tags = m.tags || [];
  return {
    name: m.name,
    kind: section,
    definedIn: owner,
    signature:
      section === "methods" || section === "callbacks"
        ? `${m.name}(${(m.parameters || [])
            .map(
              (p) =>
                `${p.name}: ${typeName(p.type)}${p.default !== undefined && p.default !== null ? ` = ${p.default}` : ""}`,
            )
            .join(", ")}) -> ${(m.returns || []).map((r) => typeName(r.type)).join(", ") || "()"}`
        : section === "events"
          ? `${m.name}(${(m.parameters || []).map((p) => `${p.name}: ${typeName(p.type)}`).join(", ")})`
          : `${m.name}: ${typeName(m.type)}`,
    tags,
    deprecated: tags.includes("Deprecated"),
    deprecationMessage: m.deprecation_message || "",
    security: m.security ?? null,
    threadSafety: m.thread_safety ?? null,
    summary: (m.summary || "").trim(),
    description: (m.description || "").trim().slice(0, 4000),
  };
}
