import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { execFileSync } from "node:child_process";

const htmlPath = path.resolve("site/index.html");
if (!fs.existsSync(htmlPath)) throw new Error("site/index.html is missing");
const html = fs.readFileSync(htmlPath, "utf8");
const ids = [...html.matchAll(/\bid=["']([^"']+)["']/g)].map((m) => m[1]);
const seen = new Set();
const duplicates = new Set();
for (const id of ids) {
  if (seen.has(id)) duplicates.add(id);
  seen.add(id);
}
if (duplicates.size) throw new Error("Duplicate HTML ids: " + [...duplicates].join(", "));

const referenced = new Set([...html.matchAll(/\$\(["']([^"']+)["']\)/g)].map((m) => m[1]));
const missing = [...referenced].filter((id) => !seen.has(id));
if (missing.length) throw new Error("Missing DOM ids referenced by $(): " + missing.join(", "));

if (!/<html\b[^>]*lang=["']fa["'][^>]*dir=["']rtl["']/i.test(html)) {
  throw new Error("The site must declare Persian language and RTL direction.");
}
if (!/<meta\s+name=["']viewport["']/i.test(html)) {
  throw new Error("Responsive viewport meta tag is missing.");
}
if (/href=["']javascript:/i.test(html)) {
  throw new Error("Unsafe javascript: URL found in markup.");
}
if (!/id=["']networkStatus["']/.test(html) || !/aria-live=["']polite["']/.test(html)) {
  throw new Error("Accessible live network status is missing.");
}
if (!/id=["']installAppBtn["']/.test(html) || !/beforeinstallprompt/.test(html) || !/appinstalled/.test(html)) {
  throw new Error("PWA installation flow is incomplete.");
}
if (!/varnix-accent-theme/.test(html) || !/varnix-chat-density/.test(html)) {
  throw new Error("Saved display preferences are missing.");
}

const scripts = [...html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)];
const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "varnix-site-check-"));
let checked = 0;
try {
  for (const [index, match] of scripts.entries()) {
    const attrs = match[1] || "";
    const source = match[2] || "";
    if (/application\/ld\+json/i.test(attrs) || !source.trim()) continue;
    const file = path.join(tempDir, "inline-" + index + ".js");
    fs.writeFileSync(file, source, "utf8");
    execFileSync(process.execPath, ["--check", file], { stdio: "pipe" });
    checked++;
  }
} finally {
  fs.rmSync(tempDir, { recursive: true, force: true });
}

console.log("Varnix site smoke checks passed: " + ids.length + " ids, no duplicates, all " + referenced.size + " static $() references resolve, " + checked + " inline scripts parse.");
