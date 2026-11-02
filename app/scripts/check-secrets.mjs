import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const appDirectory = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const repositoryRoot = path.resolve(appDirectory, "..");
const paths = execFileSync(
  "git",
  ["ls-files", "-z", "--cached", "--others", "--exclude-standard"],
  { cwd: repositoryRoot, encoding: "utf8" },
)
  .split("\0")
  .filter(Boolean);

const supportedExtensions = new Set([
  ".cjs", ".css", ".html", ".js", ".json", ".key", ".md", ".mjs",
  ".example", ".pem", ".sh", ".sql", ".toml", ".ts", ".tsx", ".yaml", ".yml",
]);
const ignoredSegments = new Set([".git", ".expo", "coverage", "dist", "node_modules"]);
const environmentTemplates = new Set([
  ".env.example",
  ".env.sample",
  ".env.template",
]);
const secretPatterns = [
  /(?:sk_(?:live|test)_|rk_(?:live|test)_|whsec_|sb_secret_)[A-Za-z0-9_-]{16,}/,
  /-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----/,
];
const findings = [];
let scannedFiles = 0;

for (const relativePath of paths) {
  const segments = relativePath.split("/");
  if (segments.some((segment) => ignoredSegments.has(segment))) continue;

  const basename = path.posix.basename(relativePath);
  const isEnvironmentFile = basename === ".env" || basename.startsWith(".env.");
  if (isEnvironmentFile && !environmentTemplates.has(basename)) {
    findings.push(`${relativePath}: environment file is tracked`);
    continue;
  }
  if (
    !environmentTemplates.has(basename) &&
    !supportedExtensions.has(path.posix.extname(relativePath).toLowerCase())
  ) continue;

  scannedFiles += 1;
  const contents = readFileSync(path.join(repositoryRoot, relativePath), "utf8")
    .replaceAll("whsec_local_test_secret", "");
  if (secretPatterns.some((pattern) => pattern.test(contents))) {
    findings.push(`${relativePath}: credential-like value detected`);
  }
}

if (findings.length) {
  console.error("Potential secret exposure detected (values are intentionally not displayed):");
  for (const finding of findings) console.error(`- ${finding}`);
  process.exitCode = 1;
} else {
  console.log(
    `Secret exposure scan passed for ${scannedFiles} source/config/doc files (${paths.length} tracked/unignored paths enumerated).`,
  );
}
