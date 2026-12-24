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

// Add authenticated password rotation with current-password verification and strength rules.
const authMeMarker = "app.get('/api/auth/me', auth, (req: AuthRequest, res) => res.json({ user: req.user }));";
const passwordRoute = `
// Admin password rotation: a valid session and the current password are both required.
app.post('/api/auth/change-password', auth, asyncRoute(async (req: AuthRequest, res) => {
  const parsed = z.object({
    currentPassword: z.string().min(1),
    newPassword: z.string().min(12).max(128)
      .regex(/[a-z]/, 'Include a lowercase letter.')
      .regex(/[A-Z]/, 'Include an uppercase letter.')
      .regex(/[0-9]/, 'Include a number.')
      .regex(/[^A-Za-z0-9]/, 'Include a symbol.')
  }).safeParse(req.body);
  if (!parsed.success) return res.status(400).json({ error: 'Use 12+ characters with uppercase, lowercase, a number and a symbol.' });
  const userId = req.user?.id;
  if (!userId) return res.status(401).json({ error: 'Please sign in again.' });
  const user = await prisma.user.findUnique({ where: { id: userId } });
  if (!user || !(await bcrypt.compare(parsed.data.currentPassword, user.passwordHash))) {
    return res.status(400).json({ error: 'Your current password is incorrect.' });
  }
  const passwordHash = await bcrypt.hash(parsed.data.newPassword, 12);
  await prisma.user.update({ where: { id: userId }, data: { passwordHash } });
  res.json({ message: 'Your password has been changed successfully.' });
}));
`;
if (!source.includes("app.post('/api/auth/change-password'")) {
  if (!source.includes(authMeMarker)) throw new Error('Could not locate auth session route for password change endpoint.');
  source = source.replace(authMeMarker, authMeMarker + passwordRoute);
}
fs.writeFileSync(file, source);

// Keep seed setting tuples typed under the backend's strict TypeScript settings.
const seedFile = 'the-code-house-platform/backend/prisma/seed.ts';
let seedSource = fs.readFileSync(seedFile, 'utf8');
seedSource = seedSource.replace('const settings = [', 'const settings: Array<[string, string]> = [');
fs.writeFileSync(seedFile, seedSource);

// Add a password-change dialog to the admin workspace.
const appFile = 'the-code-house-platform/frontend/src/App.tsx';
let appSource = fs.readFileSync(appFile, 'utf8');
const requireAuthMarker = "function RequireAuth({children}:{children:React.ReactNode}){return localStorage.getItem('codehouse_token')?<>{children}</>:<Navigate to=\"/admin/login\" replace/>;}";
const passwordComponent = `
function PasswordChange({onClose}:{onClose:()=>void}) {
  const [currentPassword,setCurrentPassword] = useState('');
  const [newPassword,setNewPassword] = useState('');
  const [confirmPassword,setConfirmPassword] = useState('');
  const [error,setError] = useState('');
  const [success,setSuccess] = useState('');
  const [busy,setBusy] = useState(false);
  async function submit(e:React.FormEvent<HTMLFormElement>) {
    e.preventDefault();
    setError('');
    setSuccess('');
    if (newPassword !== confirmPassword) { setError('The new passwords do not match.'); return; }
    setBusy(true);
    try {
      const result = await api('/auth/change-password', { method:'POST', body:JSON.stringify({ currentPassword, newPassword }) });
      setSuccess(result.message || 'Password changed successfully.');
      setCurrentPassword('');
      setNewPassword('');
      setConfirmPassword('');
    } catch (err) {
      setError(err instanceof Error ? err.message : 'Could not change the password.');
    } finally {
      setBusy(false);
    }
  }
  return <div className="modal-backdrop" onMouseDown={e=>{if(e.target===e.currentTarget)onClose();}}>
    <form className="edit-modal password-modal" onSubmit={submit}>
      <div className="modal-head">
        <div><span className="eyebrow">ACCOUNT SECURITY</span><h2>Change password</h2></div>
        <button type="button" className="modal-close" onClick={onClose} aria-label="Close"><X size={18}/></button>
      </div>
      <div className="modal-fields">
        <label className="field-wide">Current password<input type="password" autoComplete="current-password" value={currentPassword} onChange={e=>setCurrentPassword(e.target.value)} required/></label>
        <label className="field-wide">New password<input type="password" autoComplete="new-password" value={newPassword} onChange={e=>setNewPassword(e.target.value)} minLength={12} maxLength={128} required/></label>
        <label className="field-wide">Confirm new password<input type="password" autoComplete="new-password" value={confirmPassword} onChange={e=>setConfirmPassword(e.target.value)} minLength={12} maxLength={128} required/></label>
      </div>
      <p className="password-guidance">Use at least 12 characters with an uppercase letter, a lowercase letter, a number and a symbol.</p>
      {error&&<p className="form-error">{error}</p>}
      {success&&<p className="form-success">{success}</p>}
      <div className="modal-actions">
        <button type="button" className="admin-outline-btn" onClick={onClose}>Close</button>
        <button className="admin-primary-btn" disabled={busy}>{busy?'Updating...':'Update password'}</button>
      </div>
    </form>
  </div>;
}
`;
if (!appSource.includes("function PasswordChange(")) {
  if (!appSource.includes(requireAuthMarker)) throw new Error('Could not locate RequireAuth component.');
  appSource = appSource.replace(requireAuthMarker, requireAuthMarker + passwordComponent);
}
appSource = appSource.replace(
  "function AdminApp(){const nav=useNavigate(),location=useLocation();",
  "function AdminApp(){const nav=useNavigate(),location=useLocation();const [passwordOpen,setPasswordOpen]=useState(false);"
);
appSource = appSource.replace(
  '<div className="admin-user"><span className="admin-user-avatar">',
  '<div className="admin-user"><button type="button" className="admin-password-btn" title="Change password" onClick={()=>setPasswordOpen(true)}><ShieldCheck size={15}/><span>Change password</span></button><span className="admin-user-avatar">'
);
const adminCloseMarker = '</div></main></div></RequireAuth>;}' ;
if (appSource.includes(adminCloseMarker)) {
  appSource = appSource.replace(adminCloseMarker, '</div></main></div>{passwordOpen&&<PasswordChange onClose={()=>setPasswordOpen(false)}/>}</RequireAuth>;}');
}
if (!appSource.includes('onClick={()=>setPasswordOpen(true)}') || !appSource.includes('<PasswordChange onClose=')) {
  throw new Error('Could not wire the password-change dialog into the admin header.');
}
fs.writeFileSync(appFile, appSource);

// Add responsive styling for the Security control and dialog guidance.
const cssFile = 'the-code-house-platform/frontend/src/styles.css';
let css = fs.readFileSync(cssFile, 'utf8');
if (!css.includes('.admin-password-btn{')) {
  css += `
.admin-password-btn{display:inline-flex;align-items:center;justify-content:center;gap:6px;padding:8px 10px;border:1px solid #e1e9e1;border-radius:4px;background:#fff;color:#52685a;font-size:9px;font-weight:700;cursor:pointer;white-space:nowrap}
.admin-password-btn:hover{border-color:#9dddb6;color:#12864f;background:#f7fcf8}
.password-guidance{font-size:10px;line-height:1.6;color:#829087;margin:14px 0 0}
.password-modal{width:min(480px,100%)}
@media(max-width:680px){.admin-password-btn{width:32px;height:32px;padding:0}.admin-password-btn span{display:none}}
`;
}
fs.writeFileSync(cssFile, css);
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
