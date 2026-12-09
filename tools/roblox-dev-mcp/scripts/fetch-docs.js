#!/usr/bin/env node
// Downloads (sparse, shallow) the official Roblox engine API reference from the
// public GitHub repository Roblox/creator-docs into .cache/creator-docs.
// Re-run any time to update to the latest docs.
import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const cacheDir = join(root, ".cache");
const target = join(cacheDir, "creator-docs");
const SPARSE = [
  "content/en-us/reference/engine",
  "content/en-us/marketplace",
  "content/en-us/players",
];

mkdirSync(cacheDir, { recursive: true });
const git = (args, cwd) => execFileSync("git", args, { cwd, stdio: "inherit" });

if (existsSync(join(target, ".git"))) {
  git(["sparse-checkout", "set", ...SPARSE], target);
  git(["pull", "--depth", "1", "--ff-only"], target);
} else {
  git([
    "clone",
    "--depth",
    "1",
    "--filter=blob:none",
    "--sparse",
    "https://github.com/Roblox/creator-docs.git",
    target,
  ]);
  git(["sparse-checkout", "set", ...SPARSE], target);
}
console.log(`Roblox docs ready at ${target}`);
