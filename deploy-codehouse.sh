#!/usr/bin/env bash
set -euo pipefail

ARCHIVE_B64="the-code-house-platform-deploy.tar.gz.b64"
ARCHIVE="the-code-house-platform-deploy.tar.gz"
PROJECT_ROOT="the-code-house-platform"

if [[ "${1:-}" == "build" ]]; then
  if [[ ! -f "$ARCHIVE_B64" ]]; then
    echo "Missing $ARCHIVE_B64 in repository root." >&2
    exit 1
  fi

  base64 -d "$ARCHIVE_B64" > "$ARCHIVE"
  tar -xzf "$ARCHIVE" -C .
  rm -f "$ARCHIVE" "$ARCHIVE_B64"

  if [[ ! -f "$PROJECT_ROOT/package.json" || ! -f "$PROJECT_ROOT/backend/src/server.ts" || ! -f "$PROJECT_ROOT/frontend/package.json" ]]; then
    echo "The full-stack archive does not contain the expected React/Express project structure." >&2
    exit 1
  fi

  # Switch Prisma to the managed PostgreSQL database for cloud deployment.
  sed -i 's/provider = "sqlite"/provider = "postgresql"/' "$PROJECT_ROOT/backend/prisma/schema.prisma"

  # Serve the built React SPA and the API from one origin.
  node --input-type=module <<'NODE'
import fs from 'node:fs';
const file = 'the-code-house-platform/backend/src/server.ts';
let source = fs.readFileSync(file, 'utf8');
const expressImport = "import express, { NextFunction, Request, Response } from 'express';";
if (!source.includes("import path from 'node:path';")) {
  if (!source.includes(expressImport)) throw new Error('Could not locate Express import in backend/src/server.ts');
  source = source.replace(expressImport, expressImport + "\nimport path from 'node:path';");
}
const marker = 'app.use((err: unknown';
if (!source.includes(marker)) throw new Error('Could not locate API error handler to insert frontend serving.');
if (!source.includes('const frontendDist = path.resolve(process.cwd(), \'frontend/dist\');')) {
  const at = source.lastIndexOf(marker);
  const serving = `// Serve the compiled React application and support client-side routes.
const frontendDist = path.resolve(process.cwd(), 'frontend/dist');
app.use(express.static(frontendDist));
app.get('*', (req, res, next) => {
  if (req.path.startsWith('/api/')) return next();
  res.sendFile(path.join(frontendDist, 'index.html'), (error) => {
    if (error) next(error);
  });
});

`;
  source = source.slice(0, at) + serving + source.slice(at);
}
source = source.replaceAll('resources[req.params.resource]', 'resources[String(req.params.resource)]');
fs.writeFileSync(file, source);

// Keep seed setting tuples typed under the backend's strict TypeScript settings.
const seedFile = 'the-code-house-platform/backend/prisma/seed.ts';
let seedSource = fs.readFileSync(seedFile, 'utf8');
seedSource = seedSource.replace('const settings = [', 'const settings: Array<[string, string]> = [');
fs.writeFileSync(seedFile, seedSource);
NODE

  cd "$PROJECT_ROOT"
  npm install --include=dev
  npx prisma generate --schema backend/prisma/schema.prisma
  npm run build --workspace backend
  npm run build --workspace frontend
  exit 0
fi

if [[ "${1:-}" == "start" ]]; then
  if [[ -z "${ADMIN_PASSWORD:-}" ]]; then
    echo "ADMIN_PASSWORD must be generated or set in Render before starting the application." >&2
    exit 1
  fi
  cd "$PROJECT_ROOT"
  npm run db:push --workspace backend
  npm run db:seed --workspace backend
  node backend/dist/src/server.js
  exit 0
fi

echo "Usage: bash deploy-codehouse.sh {build|start}" >&2
exit 2
